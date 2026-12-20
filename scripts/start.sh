#!/bin/bash
# launchd entrypoint: keeps the mini awake while the server runs (caffeinate -s),
# then hands off to the NeoForge server. JVM flags live in server/user_jvm_args.txt.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO/server"

for j in "$REPO"/jdk/jdk-21*/Contents/Home/bin/java /opt/homebrew/opt/openjdk@21/bin/java; do
  [ -x "$j" ] && JAVA="$j" && break
done
[ -n "${JAVA:-}" ] || { echo "no Java 21 found; run scripts/install.sh" >&2; exit 1; }
ARGS_FILE=(libraries/net/neoforged/neoforge/*/unix_args.txt)

exec /usr/bin/caffeinate -s \
  "$JAVA" @user_jvm_args.txt "@${ARGS_FILE[0]}" nogui
