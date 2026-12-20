#!/bin/bash
# Add a player to the whitelist (and optionally op them).
# Usage: add-player.sh <minecraft-username> [--op]
# Works whether the server is running (RCON) or stopped (edits JSON directly).
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER="$REPO/server"
USERNAME="${1:?usage: add-player.sh <username> [--op]}"
MAKE_OP="${2:-}"

RCON_PORT=25575
RCON_PASS="$(cat "$SERVER/.rcon-pass" 2>/dev/null || true)"
rcon() { python3 "$REPO/scripts/rcon.py" "$RCON_PORT" "$RCON_PASS" "$@"; }

if [ -n "$RCON_PASS" ] && RESPONSE="$(rcon "whitelist add $USERNAME" 2>/dev/null)"; then
  # rcon.py exits 0 whenever the server answered at all, so check what it said:
  # an unknown username comes back "That player does not exist".
  case "$RESPONSE" in
    *"to the whitelist"* | *"already whitelisted"*)
      [ "$MAKE_OP" = "--op" ] && rcon "op $USERNAME"
      echo "added via RCON (server running)"
      exit 0
      ;;
  esac
  echo "server refused '$USERNAME': $RESPONSE" >&2
  exit 1
fi

# Server down: resolve UUID via Mojang and edit JSON files
python3 - "$USERNAME" "$MAKE_OP" "$SERVER" <<'EOF'
import json, sys, urllib.request

username, make_op, server = sys.argv[1], sys.argv[2], sys.argv[3]
with urllib.request.urlopen(f"https://api.mojang.com/users/profiles/minecraft/{username}") as r:
    profile = json.load(r)
raw = profile["id"]
uuid = f"{raw[0:8]}-{raw[8:12]}-{raw[12:16]}-{raw[16:20]}-{raw[20:32]}"
name = profile["name"]

def upsert(path, entry, key="uuid"):
    try:
        data = json.load(open(path))
    except FileNotFoundError:
        data = []
    data = [e for e in data if e.get(key) != entry[key]]
    data.append(entry)
    json.dump(data, open(path, "w"), indent=2)

upsert(f"{server}/whitelist.json", {"uuid": uuid, "name": name})
print(f"whitelisted {name} ({uuid})")
if make_op == "--op":
    upsert(f"{server}/ops.json", {"uuid": uuid, "name": name, "level": 4, "bypassesPlayerLimit": False})
    print(f"opped {name}")
EOF
