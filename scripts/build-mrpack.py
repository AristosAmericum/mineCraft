#!/usr/bin/env python3
"""Build client/graham-family.mrpack from config/mods.txt (sides: client + both).
Fetches sha1 hashes + file sizes from the Modrinth API, so run with network up.
Import the resulting file into the Modrinth App on each machine that plays.

Rows whose url is "local:<repo-relative path>" are our own builds — no Modrinth
version to look up, no public URL to download from. Their jar is written into
the zip at overrides/mods/<filename> instead of getting a files[] entry: the
Modrinth App unpacks overrides/ into the instance on import, so a fresh import
gets the mod with no network fetch. (A LAN http:// URL in files[] would be at
the mercy of Modrinth's download-domain allowlist; overrides are not.)

The pack ships an overrides/servers.dat so the family server is already in the
Multiplayer list on first launch — nobody has to type an IP. Two entries are
baked in: the mDNS name (survives DHCP changes; resolves natively on macOS and
Windows 10+) and a plain-IP backup for clients whose mDNS is blocked. Set
SERVER_ADDRESS / SERVER_BACKUP_ADDRESS (env vars) if either changes."""
import hashlib
import json
import os
import struct
import urllib.request
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MC_VERSION = "1.21.1"
NEOFORGE_VERSION = "21.1.248"
PACK_VERSION = "1.3.0"  # human-edited base; a bundled-jar hash is appended below

SERVER_ENTRIES = [
    (os.environ.get("SERVER_NAME", "Graham Family"),
     os.environ.get("SERVER_ADDRESS", "homeserver.local")),
    (os.environ.get("SERVER_BACKUP_NAME", "Graham Family (backup IP)"),
     os.environ.get("SERVER_BACKUP_ADDRESS", "192.0.2.238")),
]


def nbt_string(text):
    raw = text.encode("utf-8")
    return struct.pack(">H", len(raw)) + raw


def servers_dat(entries):
    """Uncompressed NBT holding the server entries, matching what
    ServerList.save() writes: root compound { servers: list of compound
    { name, ip } }."""
    body = b""
    for name, address in entries:
        body += b"\x08" + nbt_string("name") + nbt_string(name)
        body += b"\x08" + nbt_string("ip") + nbt_string(address)
        body += b"\x00"  # TAG_End closing the entry compound
    servers = (b"\x09" + nbt_string("servers") + b"\x0a"
               + struct.pack(">i", len(entries)) + body)
    return b"\x0a" + nbt_string("") + servers + b"\x00"


files = []
bundled = []  # (path in zip, jar on disk) for local: rows
bundled_hash = hashlib.sha256()  # running hash of every bundled jar, in mods.txt order
with open(f"{REPO}/config/mods.txt") as f:
    for line in f:
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        slug, side, ver, vid, filename, sha512, url = line.split("|")
        if side == "server":
            continue
        if url.startswith("local:"):
            # our own build: no version to fetch, and its sha512 changes every
            # rebuild, so mods.txt pins neither — ship the jar itself.
            jar = f"{REPO}/{url.removeprefix('local:')}"
            if not os.path.exists(jar):
                raise SystemExit(
                    f"{slug}: {jar} is missing — build it with "
                    f"(cd mod && ./gradlew build), then copy build/libs/{filename} "
                    f"there. install.sh does that for you, but only for side "
                    f"server/both — it skips client rows before it ever looks at "
                    f"local:, so a client-side local mod is yours to build.")
            with open(jar, "rb") as jf:
                data = jf.read()
            # mods.txt pins no sha512 for a local row, so this is the only check
            # this jar ever gets. An interrupted gradle build or a half-finished
            # scp leaves a 0-byte or truncated file, which sails through
            # os.path.exists and turns into an FML crash on every client instead
            # of a build error here.
            if not data or not zipfile.is_zipfile(jar):
                raise SystemExit(
                    f"{slug}: {jar} is {len(data)} bytes and not a readable jar — "
                    f"an interrupted build or a partial copy. Rebuild it with "
                    f"(cd mod && ./gradlew build) and copy it there again.")
            bundled_hash.update(data)
            bundled.append((f"overrides/mods/{filename}", jar))
            # The short hash says which jar shipped — match it against the pack
            # version printed at the end.
            print(f"  {slug} {ver} ({side}, bundled, "
                  f"{hashlib.sha256(data).hexdigest()[:8]})")
            continue
        with urllib.request.urlopen(
                f"https://api.modrinth.com/v2/version/{vid}", timeout=30) as r:
            v = json.load(r)
        vf = next((x for x in v["files"] if x["primary"]), v["files"][0])
        if vf["hashes"]["sha512"] != sha512:
            raise SystemExit(
                f"{slug}: mods.txt sha512 does not match the API file for version "
                f"{vid} — the row is stale or the vid is wrong")
        files.append({
            "path": f"mods/{filename}",
            "hashes": {"sha1": vf["hashes"]["sha1"], "sha512": vf["hashes"]["sha512"]},
            "env": {"client": "required", "server": "unsupported" if side == "client" else "required"},
            "downloads": [vf["url"]],
            "fileSize": vf["size"],
        })
        print(f"  {slug} {ver} ({side})")

# The Modrinth App keys an instance on versionId and skips a pack whose id it
# already holds. A Modrinth mod cannot change without a mods.txt edit (new
# version_id + sha512), and that edit is the human cue to bump PACK_VERSION —
# but a local: row is byte-identical across every rebuild, so new jar bytes
# would otherwise ship inside a pack still stamped "1.2.0" and every client
# would silently keep the old mod. Appending a hash of the bundled jars makes a
# rebuilt mod its own pack version with no human step. Do not simplify this
# away. With one local mod (today's case) the suffix is exactly that jar's own
# short hash from the line above, so a pack names its jar at a glance; with
# nothing bundled the id is the bare PACK_VERSION, as it always was.
version_id = PACK_VERSION
if bundled:
    version_id += "+" + bundled_hash.hexdigest()[:8]

index = {
    "formatVersion": 1,
    "game": "minecraft",
    "versionId": version_id,
    "name": "Graham Family",
    "summary": "Create machines + exploration on the family server",
    "files": files,
    "dependencies": {"minecraft": MC_VERSION, "neoforge": NEOFORGE_VERSION},
}

out = f"{REPO}/client/graham-family.mrpack"
os.makedirs(os.path.dirname(out), exist_ok=True)
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("modrinth.index.json", json.dumps(index, indent=2))
    z.writestr("overrides/servers.dat", servers_dat(SERVER_ENTRIES))
    for path, jar in bundled:
        z.write(jar, path)
print(f"wrote {out} ({version_id}, {len(files)} mods, {len(bundled)} bundled, "
      "servers: " + ", ".join(a for _, a in SERVER_ENTRIES) + ")")
