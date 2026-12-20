#!/bin/bash
# Launch the family pack in Prism Launcher and join the server — one step, no menus.
# macOS. Self-provisioning: on a machine with only Prism installed, the first run
# builds the instance from the pack the mini serves; every run after that re-syncs
# it if the pack changed, so a new server-side mod never locks you out.
#
#   client/play-mac.sh                          # play
#   client/play-mac.sh --sync-only              # update the mods, don't launch
#   MC_ACCOUNT=Dfranco2016 client/play-mac.sh   # someone else at this keyboard
#   SKIP_SYNC=1 client/play-mac.sh              # launch offline-ish, don't touch mods
#
# Syncing and joining are separate: the pack comes off the mini's :8123 and the
# game joins on :25565. A server that is down or restarting therefore no longer
# stops you updating -- which is exactly when a new mod needs installing.
#
# Every setting below can be overridden by an env var of the same name — the same
# names build-mrpack.py uses for the addresses it bakes into the pack.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTANCE_NAME="${INSTANCE_NAME:-Graham Family}"
INSTANCE_ID="${INSTANCE_ID:-graham-family}"
MC_ACCOUNT="${MC_ACCOUNT:-elasticKing}"
SERVER_ADDRESS="${SERVER_ADDRESS:-homeserver.local}"
SERVER_BACKUP_ADDRESS="${SERVER_BACKUP_ADDRESS:-192.0.2.238}"
SERVER_PORT="${SERVER_PORT:-25565}"
PACK_PORT="${PACK_PORT:-8123}"
PRISM_DATA="${PRISM_DATA:-$HOME/Library/Application Support/PrismLauncher}"
MAX_MEM="${MAX_MEM:-4096}"

die() { echo "$*" >&2; exit 1; }

SYNC_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --sync-only) SYNC_ONLY=1 ;;
    -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
    *) die "unknown option: $arg (try --help)" ;;
  esac
done

# --- Prism ---
PRISM=""
for p in /opt/homebrew/bin/prismlauncher "/Applications/Prism Launcher.app/Contents/MacOS/prismlauncher"; do
  [ -x "$p" ] && { PRISM="$p"; break; }
done
[ -n "$PRISM" ] || die "Prism Launcher is not installed. Run:  brew install --cask prismlauncher"

# --- Java 21: repo-local first, same order install.sh uses ---
JAVA=""
for j in "$REPO"/jdk/jdk-21*/Contents/Home/bin/java /opt/homebrew/opt/openjdk@21/bin/java; do
  [ -x "$j" ] && { JAVA="$j"; break; }
done

# --- reachable addresses: the same two the pack bakes into servers.dat ---
# Asked per port, not once. The pack server (:8123) and the game server (:25565)
# are separate launchd jobs and either can be down on its own; tying the mod sync
# to the game port is how "the server is restarting" used to mean "you cannot
# update", which is the one moment you most need to.
first_reachable() {  # <port>
  local a
  for a in "$SERVER_ADDRESS" "$SERVER_BACKUP_ADDRESS"; do
    [ -n "$a" ] && nc -z -G 2 "$a" "$1" 2>/dev/null && { echo "$a"; return 0; }
  done
  return 1
}
PACK_HOST="$(first_reachable "$PACK_PORT" || true)"
GAME_HOST="$(first_reachable "$SERVER_PORT" || true)"

INSTANCE_DIR="$PRISM_DATA/instances/$INSTANCE_ID"
PACK_URL="${PACK_URL:-http://${PACK_HOST:-$SERVER_ADDRESS}:$PACK_PORT/graham-family.mrpack}"

# Nothing to sync from and nothing already here means there is nothing to launch.
if [ -z "$PACK_HOST" ] && [ ! -f "$INSTANCE_DIR/instance.cfg" ]; then
  die "Cannot reach the mini on $SERVER_ADDRESS:$PACK_PORT or $SERVER_BACKUP_ADDRESS:$PACK_PORT,
and there is no instance here yet, so there is nothing to play. Start the mini,
get on the home Wi-Fi, and run this again."
fi
if [ -z "$PACK_HOST" ]; then
  echo "note: the mini is not serving the pack right now — playing with the mods already here."
  SKIP_SYNC=1
fi

# --- build or re-sync the instance from the pack the mini serves ---
# Skipped only if you ask; the whole point is that a mod added server-side shows
# up here before it becomes a "missing on the client side" disconnect.
if [ "${SKIP_SYNC:-0}" != "1" ]; then
  python3 - "$PACK_URL" "$INSTANCE_DIR" "$INSTANCE_NAME" "$JAVA" "$MAX_MEM" "$SYNC_ONLY" <<'PY' || die "pack sync failed — launch anyway with SKIP_SYNC=1 $0"
import hashlib, io, json, os, sys, urllib.request, zipfile

url, inst, name, java, max_mem, force = sys.argv[1:7]
mc = os.path.join(inst, ".minecraft")
stamp = os.path.join(inst, ".pack-version")

try:
    with urllib.request.urlopen(url, timeout=30) as r:
        blob = r.read()
except Exception as e:
    sys.exit(f"could not fetch {url}: {e}")
z = zipfile.ZipFile(io.BytesIO(blob))
index = json.loads(z.read("modrinth.index.json"))
version = index["versionId"]

have = open(stamp).read().strip() if os.path.exists(stamp) else ""
fresh = not os.path.exists(os.path.join(inst, "instance.cfg"))
os.makedirs(os.path.join(mc, "mods"), exist_ok=True)

# Prism instance metadata. Minecraft/NeoForge versions come from the pack, so a
# server-side loader bump travels with it.
deps = index["dependencies"]
components = [{"important": True, "uid": "net.minecraft", "version": deps["minecraft"]}]
if "neoforge" in deps:
    components.append({"uid": "net.neoforged", "version": deps["neoforge"]})
with open(os.path.join(inst, "mmc-pack.json"), "w") as f:
    json.dump({"components": components, "formatVersion": 1}, f, indent=4)

cfg = [f"InstanceType=OneSix", f"name={name}", "iconKey=default",
       f"notes=Built by client/play-mac.sh from {url} (pack {version})",
       "OverrideMemory=true", "MinMemAlloc=1024", f"MaxMemAlloc={max_mem}"]
if java:
    cfg += ["OverrideJavaLocation=true", f"JavaPath={java}"]
open(os.path.join(inst, "instance.cfg"), "w").write("\n".join(cfg) + "\n")

# instance.cfg is rewritten every run (it is cheap, and it is how a moved Java or
# a changed memory setting takes effect); the mod sync below is the expensive part
# and normally only runs when the pack the mini serves actually changed.
#
# --sync-only skips that shortcut on purpose. The stamp only records which pack
# was last installed, not whether the files survived -- so a deleted or corrupted
# jar would sail past it and the run would report success while the game stays
# broken. Someone asking to check their mods gets them checked.
if have == version and not fresh and force != "1":
    print(f"pack {version}: instance up to date")
    raise SystemExit(0)
print(f"pack {version}" + (" — building instance" if fresh else f" — updating from {have or 'unknown'}"))

# Mods listed in the pack, verified against the sha512 the pack carries.
expected = set()
for f in index["files"]:
    dest = os.path.join(mc, f["path"])
    expected.add(os.path.normpath(dest))
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    want = f["hashes"]["sha512"]
    if os.path.exists(dest) and hashlib.sha512(open(dest, "rb").read()).hexdigest() == want:
        continue
    with urllib.request.urlopen(f["downloads"][0], timeout=120) as r:
        data = r.read()
    if hashlib.sha512(data).hexdigest() != want:
        sys.exit(f"sha512 mismatch on {f['path']} — refusing to install it")
    open(dest, "wb").write(data)
    print(f"  + {os.path.basename(dest)}")

# overrides/: mods we build ourselves (no public URL) plus servers.dat. An
# existing servers.dat is left alone so a hand-added server survives an update.
for entry in z.namelist():
    if not entry.startswith("overrides/") or entry.endswith("/"):
        continue
    rel = entry[len("overrides/"):]
    dest = os.path.join(mc, rel)
    expected.add(os.path.normpath(dest))
    if rel == "servers.dat" and os.path.exists(dest):
        continue
    blob = z.read(entry)
    # Unlike the files[] mods these carry no hash in the index, so compare the
    # bytes: a rebuilt wishwell-0.1.0.jar keeps its name and changes its contents,
    # and reporting "+" on an unchanged file makes every run look like a change.
    if os.path.exists(dest) and open(dest, "rb").read() == blob:
        continue
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    open(dest, "wb").write(blob)
    print(f"  + {rel}")

# Anything left in mods/ is a mod the pack dropped: the server no longer has it,
# so keeping it is how you get an "unexpected mod" disconnect.
moddir = os.path.join(mc, "mods")
for jar in sorted(os.listdir(moddir)):
    path = os.path.normpath(os.path.join(moddir, jar))
    if jar.endswith(".jar") and path not in expected:
        os.remove(path)
        print(f"  - {jar} (no longer in the pack)")

open(stamp, "w").write(version + "\n")
PY
fi

# --- sync-only stops here: the mods are current, nothing is launched ---
if [ "$SYNC_ONLY" = "1" ]; then
  # Do not claim a sync that never ran -- the whole point of --sync-only is to be
  # told whether the mods are actually current.
  if [ "${SKIP_SYNC:-0}" = "1" ]; then
    echo "Nothing was synced: the pack was not fetched this run." >&2
    exit 1
  fi
  echo "Mods are up to date. Not launching (--sync-only)."
  exit 0
fi

# --- account: pass it only if it is signed in, else let Prism ask ---
ACCOUNT_ARGS=()
if [ -f "$PRISM_DATA/accounts.json" ] && grep -q "\"$MC_ACCOUNT\"" "$PRISM_DATA/accounts.json"; then
  ACCOUNT_ARGS=(--profile "$MC_ACCOUNT")
else
  echo "note: $MC_ACCOUNT is not signed in to Prism yet."
  echo "      In the window that opens: Accounts -> Add Microsoft account, then re-run this script."
fi

# --server only when the game server is actually answering. Passing a dead address
# drops you on a connection-failed screen with no way back to the menu; without it
# Prism opens the instance normally and the pack's preloaded Multiplayer entry is
# one click away once the server is back.
SERVER_ARGS=()
if [ -n "$GAME_HOST" ]; then
  SERVER_ARGS=(--server "$GAME_HOST:$SERVER_PORT")
  echo "Launching \"$INSTANCE_NAME\" -> $GAME_HOST:$SERVER_PORT"
else
  echo "Launching \"$INSTANCE_NAME\" — but the server is not answering on port $SERVER_PORT."
  echo "  Start it:  ssh mini 'launchctl bootstrap gui/\$(id -u) ~/Library/LaunchAgents/com.graham.minecraft.server.plist'"
  echo "  Then pick \"Graham Family\" from the Multiplayer list."
fi
exec "$PRISM" --launch "$INSTANCE_ID" ${SERVER_ARGS[@]+"${SERVER_ARGS[@]}"} ${ACCOUNT_ARGS[@]+"${ACCOUNT_ARGS[@]}"}
