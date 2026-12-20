#!/bin/bash
# Nightly world backup. Quiesces saves over RCON when the server is up;
# plain tar when it's down. Keeps the 14 newest archives.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="$REPO/server"
BACKUPS="$REPO/backups"
STAMP="$(date +%Y-%m-%d-%H%M)"

cd "$SERVER"
mkdir -p "$BACKUPS"

# bsdtar on modern macOS has zstd; fall back to gzip if not
if tar --zstd -cf /dev/null /dev/null 2>/dev/null; then
  TAR_FLAG="--zstd"; EXT="tar.zst"
else
  TAR_FLAG="-z"; EXT="tar.gz"
fi

RCON_PORT=25575
RCON_PASS="$(cat "$SERVER/.rcon-pass" 2>/dev/null || true)"
rcon() { python3 "$REPO/scripts/rcon.py" "$RCON_PORT" "$RCON_PASS" "$@"; }

SERVER_UP=0
if [ -n "$RCON_PASS" ] && rcon "save-off" >/dev/null 2>&1; then
  SERVER_UP=1
  rcon "save-all flush" >/dev/null
  sleep 3
fi

tar $TAR_FLAG -cf "$BACKUPS/world-$STAMP.$EXT" world server.properties whitelist.json ops.json user_jvm_args.txt 2>/dev/null || {
  [ "$SERVER_UP" = 1 ] && rcon "save-on" >/dev/null 2>&1
  echo "backup: tar failed" >&2
  exit 1
}

[ "$SERVER_UP" = 1 ] && rcon "save-on" >/dev/null

# prune: keep 14 newest
ls -t "$BACKUPS"/world-*.tar.* 2>/dev/null | tail -n +15 | while read -r old; do rm -f "$old"; done

echo "backup: $BACKUPS/world-$STAMP.$EXT ($(du -h "$BACKUPS/world-$STAMP.$EXT" | cut -f1))"
