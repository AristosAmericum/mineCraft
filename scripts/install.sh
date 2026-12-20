#!/bin/bash
# One-shot, idempotent server install for the M1 Mac mini.
# Re-running is safe: existing world, whitelist, and RCON password are preserved.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="$REPO/server"
MC_VERSION=1.21.1
NEOFORGE_VERSION=21.1.248
NEOFORGE_URL="https://maven.neoforged.net/releases/net/neoforged/neoforge/${NEOFORGE_VERSION}/neoforge-${NEOFORGE_VERSION}-installer.jar"

mkdir -p "$SERVER" "$REPO/backups"

# --- Java 21 (native ARM) ---
# Priority: repo-local JDK, then brew openjdk@21. Repo-local needs no brew,
# no sudo, no admin — downloaded from Adoptium on first run.
find_java() {
  local j
  for j in "$REPO"/jdk/jdk-21*/Contents/Home/bin/java /opt/homebrew/opt/openjdk@21/bin/java; do
    [ -x "$j" ] && { echo "$j"; return; }
  done
}
JAVA="$(find_java || true)"
if [ -z "$JAVA" ]; then
  echo "==> Downloading OpenJDK 21 (Temurin, aarch64) into $REPO/jdk"
  mkdir -p "$REPO/jdk"
  curl -fL 'https://api.adoptium.net/v3/binary/latest/21/ga/mac/aarch64/jdk/hotspot/normal/eclipse' \
    -o "$REPO/jdk/jdk.tar.gz"
  tar -xzf "$REPO/jdk/jdk.tar.gz" -C "$REPO/jdk"
  rm "$REPO/jdk/jdk.tar.gz"
  JAVA="$(find_java || true)"
fi
[ -n "$JAVA" ] || { echo "no Java 21 found or installable"; exit 1; }
echo "==> Java: $("$JAVA" -version 2>&1 | head -1)"

# --- NeoForge server ---
if [ ! -d "$SERVER/libraries/net/neoforged/neoforge/$NEOFORGE_VERSION" ]; then
  echo "==> Installing NeoForge $NEOFORGE_VERSION server"
  curl -fL "$NEOFORGE_URL" -o "$SERVER/neoforge-installer.jar"
  "$JAVA" -jar "$SERVER/neoforge-installer.jar" --install-server "$SERVER"
  rm -f "$SERVER/neoforge-installer.jar" "$SERVER/neoforge-installer.jar.log"
fi

# --- JVM flags (Aikar, 5G heap) ---
cat > "$SERVER/user_jvm_args.txt" <<'EOF'
-Xms5G
-Xmx5G
-XX:+UseG1GC
-XX:+ParallelRefProcEnabled
-XX:MaxGCPauseMillis=200
-XX:+UnlockExperimentalVMOptions
-XX:+DisableExplicitGC
-XX:+AlwaysPreTouch
-XX:G1NewSizePercent=30
-XX:G1MaxNewSizePercent=40
-XX:G1HeapRegionSize=8M
-XX:G1ReservePercent=20
-XX:G1HeapWastePercent=5
-XX:G1MixedGCCountTarget=4
-XX:InitiatingHeapOccupancyPercent=15
-XX:G1MixedGCLiveThresholdPercent=90
-XX:G1RSetUpdatingPauseTimePercent=5
-XX:SurvivorRatio=32
-XX:+PerfDisableSharedMem
-XX:MaxTenuringThreshold=1
EOF

# --- Server mods (side = server or both) ---
# A url of "local:<repo-relative path>" is a mod we build ourselves: no Modrinth
# version, and its sha512 changes on every rebuild, so the committed jar is the pin.
MOD_SRC="$REPO/mod"
# The `grep | while` loop below runs in a subshell, so a variable set inside it is
# lost on the way out. A marker file carries "a local jar changed" to the closing
# reminder instead.
PACK_STALE="$SERVER/.pack-stale"
rm -f "$PACK_STALE"
# A jar that is empty or not a real zip is worse than a missing one: it installs
# clean, then crashes FML on every client at load. Gradle can produce one (disk
# full, interrupted write), and so can a partial copy.
usable_jar() { [ -s "$1" ] && unzip -tqq "$1" >/dev/null 2>&1; }

build_local_mod() {  # <slug> <absolute path of the committed jar>
  local slug="$1" jar="$2" built want
  # mods.txt names the jar, but mod/gradle.properties is what actually names the
  # build output (archivesName + version in build.gradle). Nothing else notices
  # when the two drift: a stale filename would ship 0.1.0 bytes as 0.2.0, and a
  # bumped mod_version would fail the copy below with a confusing "no such file".
  want="$(sed -n 's/^mod_version=//p' "$MOD_SRC/gradle.properties")"
  if [ "$(basename "$jar")" != "$slug-$want.jar" ]; then
    echo "    $slug: config/mods.txt says $(basename "$jar") but mod/gradle.properties"
    echo "    says mod_version=$want (expected $slug-$want.jar) — fix the row or the version."
    return 1
  fi
  # Idempotent: rebuild only when a source file is newer than the committed jar.
  # gradle.properties (mod_version, neo_version, description) and settings.gradle are
  # baked into the jar too — via generateModMetadata — so they count as sources.
  if [ -f "$jar" ] && [ -z "$(find "$MOD_SRC/src" "$MOD_SRC/build.gradle" \
       "$MOD_SRC/gradle.properties" "$MOD_SRC/settings.gradle" -newer "$jar" -print -quit)" ]; then
    usable_jar "$jar" || { echo "    $slug: committed jar is empty or corrupt: $jar"; return 1; }
    return 0
  fi
  echo "    $slug: sources newer than jar, building mod/"
  # Gradle needs a JAVA_HOME, not just a java binary — strip /bin/java off find_java's answer.
  if ! ( cd "$MOD_SRC" && JAVA_HOME="${JAVA%/bin/java}" ./gradlew --quiet build ); then
    # A build needs the network (Gradle dist, maven.neoforged.net, Parchment, a Minecraft
    # decompile), so offline it can never succeed. Exiting here would abort before
    # server.properties and the launchd restart, leaving the server half-updated and
    # never brought back — worse than a possibly-stale jar. Carry on with the committed
    # one; only a failed build with no jar at all is fatal.
    [ -f "$jar" ] || return 1
    echo
    echo "    ############################################################"
    echo "    ##  $slug: GRADLE BUILD FAILED — carrying on anyway."
    echo "    ##  Using the committed jar, which may be older than mod/src:"
    echo "    ##    $jar"
    echo "    ##  Rebuild online before trusting any change made in mod/."
    echo "    ############################################################"
    echo
    return 0
  fi
  built="$MOD_SRC/build/libs/$(basename "$jar")"
  # Gradle can exit 0 having written nothing usable. Checking before the copy keeps a
  # bad build from destroying the good committed jar it is about to overwrite.
  usable_jar "$built" || { echo "    $slug: build produced no usable jar at $built"; return 1; }
  # client/mods/ is git-TRACKED and the jar task is reproducible (mod/build.gradle sets
  # preserveFileTimestamps=false, reproducibleFileOrder=true), so an unchanged rebuild
  # is byte-identical. Write back only on a real difference, or a redundant rebuild
  # would dirty the working tree.
  if ! cmp -s "$built" "$jar"; then
    mkdir -p "$(dirname "$jar")"
    cp "$built" "$jar" || return 1
    touch "$PACK_STALE"
  fi
}
echo "==> Downloading server mods"
mkdir -p "$SERVER/mods"
grep -v '^#' "$REPO/config/mods.txt" | while IFS='|' read -r slug side ver vid filename sha512 url; do
  [ "$side" = "client" ] && continue
  dest="$SERVER/mods/$filename"
  case "$url" in
    local:*)
      jar="$REPO/${url#local:}"
      build_local_mod "$slug" "$jar" || { echo "build FAILED: $slug $ver"; exit 1; }
      if cmp -s "$jar" "$dest"; then
        echo "    $slug $ver (cached)"
      else
        echo "    $slug $ver (local)"
        cp "$jar" "$dest"
        # Also said at the end, but say it here too: everything between this line and
        # the closing banner can exit non-zero, and the next run starts by clearing the
        # marker — so an abort in between would lose the warning entirely, in exactly
        # the case where the server has a jar the players' pack does not.
        touch "$PACK_STALE"
        echo "    ^ pack is now stale — re-run scripts/build-mrpack.py (see the end of this run)"
      fi
      continue
      ;;
  esac
  if [ -f "$dest" ] && echo "$sha512  $dest" | shasum -a 512 -c - >/dev/null 2>&1; then
    echo "    $slug $ver (cached)"
    continue
  fi
  echo "    $slug $ver"
  curl -fsSL "$url" -o "$dest"
  echo "$sha512  $dest" | shasum -a 512 -c - >/dev/null || { echo "sha512 MISMATCH: $filename"; exit 1; }
done

# --- EULA + server.properties (RCON password generated once) ---
echo "eula=true" > "$SERVER/eula.txt"
if [ ! -f "$SERVER/.rcon-pass" ]; then
  openssl rand -hex 16 > "$SERVER/.rcon-pass"
  chmod 600 "$SERVER/.rcon-pass"
fi
RCON_PASS="$(cat "$SERVER/.rcon-pass")"
sed "s/@RCON_PASSWORD@/$RCON_PASS/" "$REPO/config/server.properties" > "$SERVER/server.properties"

# --- Whitelist ---
if [ ! -f "$SERVER/whitelist.json" ]; then
  echo "[]" > "$SERVER/whitelist.json"
  echo "==> Whitelist empty. Add players with: scripts/add-player.sh <username> [--op]"
fi

# --- launchd ---
echo "==> Installing launchd jobs"
UID_N="$(id -u)"
for job in server backup pack wishdaemon; do
  label="com.graham.minecraft.$job"
  plist="$HOME/Library/LaunchAgents/$label.plist"
  sed "s|@REPO@|$REPO|g" "$REPO/launchd/$label.plist" > "$plist"
  launchctl bootout "gui/$UID_N/$label" 2>/dev/null || true
  # bootout is async; retry bootstrap until the old instance drains
  for attempt in 1 2 3 4 5; do
    launchctl bootstrap "gui/$UID_N" "$plist" 2>/dev/null && break
    [ "$attempt" = 5 ] && { echo "bootstrap failed for $label"; exit 1; }
    sleep 2
  done
done

echo "==> Done. Server starting via launchd; watch: tail -f $SERVER/logs/latest.log"

# A local jar landed, so the committed client pack no longer matches the server.
if [ -f "$PACK_STALE" ]; then
  echo
  echo "################################################################"
  echo "##  A locally built mod changed, so client/graham-family.mrpack"
  echo "##  is now STALE: the server has the new jar and the players do"
  echo "##  not, which locks them out until they update. Still to do:"
  echo "##    1. python3 scripts/build-mrpack.py   (it stamps the pack with the"
  echo "##       jar's hash, so PACK_VERSION needs no hand-editing for this)"
  echo "##    2. re-install the pack on every machine that plays"
  echo "################################################################"
fi
