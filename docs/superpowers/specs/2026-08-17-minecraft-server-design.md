# Home Private Minecraft Server — M1 Mac mini

## Context

Sam + son (tween, adventurer play style) want a private two-player Minecraft server at home. Both play **Java Edition on Macs**. Server runs on an **M1 Mac mini, 16 GB RAM, shared-use** machine on the home LAN. **LAN-only** — no port forwarding, no internet exposure.

Two headline gameplay requirements:
1. **Import custom structures downloaded from the internet** (schematics) → WorldEdit on the server.
2. **Working machine models** — build large-scale cars/engines with actually-moving parts (visible combustion mechanics) → **Create mod**.

Decisions made during brainstorming:
- Java Edition; LAN only + whitelist (defense in depth)
- **NeoForge loader** — Create 6 is native there and current; the Fabric port lags versions behind
- **Full modpack on both clients** (Create requires client install) — distributed as a Modrinth App `.mrpack`, so son's Mac is one import click
- Native ARM Java + `launchd` (no Docker — avoids VM overhead on macOS)
- 5 GB heap (Create is heavier; 2 players on a shared 16 GB machine is comfortable)

## Repo layout (`~/Developer/mineCraft/`)

```
mineCraft/
├── README.md                      # start/stop/backup/add-player/import-schematic/client-setup
├── .gitignore                     # server/, backups/ excluded
├── docs/superpowers/specs/
│   └── 2026-08-17-minecraft-server-design.md   # this design, committed
├── scripts/
│   ├── install.sh                 # one-shot server setup (idempotent)
│   ├── start.sh                   # launchd entrypoint (caffeinate + java)
│   └── backup.sh                  # nightly world backup
├── launchd/
│   ├── com.graham.minecraft.server.plist
│   └── com.graham.minecraft.backup.plist
├── config/
│   ├── server.properties          # template, copied on install
│   └── mods.txt                   # pinned Modrinth project+version list (server + client columns)
├── client/
│   └── graham-family.mrpack       # exported Modrinth App pack for both Macs
├── server/                        # gitignored — jar, world, logs, mods/
└── backups/                       # gitignored — world-YYYY-MM-DD.tar.zst
```

Git: `git init` as first implementation step (dir currently empty, not a repo).

## Components

### 1. Java + NeoForge server
- **Java 21 ARM** via Homebrew cask `temurin@21` (native M1, no Rosetta).
- **NeoForge server** on the newest Minecraft version Create 6 supports (verify at install time — likely 1.21.1).
- Heap: `-Xms5G -Xmx5G` + Aikar's GC flags scaled for 5 GB.
- `eula.txt` accepted by install script.

### 2. Mod set (pin exact versions in `config/mods.txt`; verify NeoForge builds on Modrinth at install)

Server + client (must match):
| Mod | Purpose |
|-----|---------|
| **Create 6** | working machines — gears, pistons, drivetrains, engines |
| **WorldEdit** | paste downloaded `.schem` structures |
| **Terralith** | worldgen overhaul (adventurer exploration) |
| **Structory** | ruins/structures variety |
| **Towns & Towers** | villages/towers variety |
| Corpse | death drops kept in a corpse — no lost loot for a tween |
| Lithium (NeoForge build) | tick perf |
| FerriteCore | RAM reduction |
| ModernFix | load-time + memory fixes |
| spark | TPS/profiling |

Client-only additions in the pack:
| Mod | Purpose |
|-----|---------|
| Sodium (NeoForge) | FPS on the Macs |
| JEI | recipe browser — essential for learning Create recipes |
| Xaero's Minimap + World Map | navigation for exploring |

Rule: if a chosen mod lacks a maintained NeoForge build for the target MC version, substitute an equivalent rather than shifting the MC version (note substitution in `mods.txt`).

### 3. Client distribution
- Build the pack once in **Modrinth App** on Sam's Mac (NeoForge + list above), export as `client/graham-family.mrpack`, commit.
- Son's Mac: install Modrinth App → import `.mrpack` → play. Every pack update = re-export + re-import; README documents the 3 steps.

### 4. server.properties (key values)
- `white-list=true`, `enforce-whitelist=true` — install script prompts for both Minecraft usernames
- `online-mode=true`
- `difficulty=normal`, `view-distance=10`, `simulation-distance=8` (Create contraptions tick-heavy; start conservative)
- `enable-rcon=true`, `rcon.port=25575`, strong generated password (LAN-only network; used by backup script)
- `motd=Graham Family Server`

### 5. launchd auto-start (`com.graham.minecraft.server.plist`)
- LaunchAgent in `~/Library/LaunchAgents/` — starts at login, `KeepAlive` restarts on crash.
- Runs `scripts/start.sh`: `caffeinate -s` wrapper (mini can't sleep while server runs — no global pmset change on a shared machine) → `exec java ...`.
- launchd SIGTERM on shutdown → server saves cleanly.
- Logs to `server/logs/` + launchd stdout/err files.

### 6. Nightly backups (`com.graham.minecraft.backup.plist`)
- 03:00 daily: `backup.sh` → RCON `save-off` + `save-all flush` → `tar --zstd` of `world/` + configs → `save-on`.
- Keep 14 most recent; prune older.
- Restore = stop server, untar into `server/`, start.

### 7. Structure imports & machine builds (README how-to)
- Downloaded `.schem`/`.schematic` files → `server/config/worldedit/schematics/` → in-game `//schem load <name>` + `//paste` (op only).
- Vanilla structure blocks also work for `.nbt` files (48³ tiles).
- Engine/car builds: Create handles rotation/pistons natively; README links Create's in-game ponder system (built-in animated tutorials — ideal for the combustion lesson).
- Ops: Sam only; son gets creative mode via Sam's `/gamemode` when building models.

### 8. Connecting
- Son adds server as `<mini-hostname>.local:25565` (mDNS — survives DHCP changes, no static IP needed).

## Implementation order

1. `git init`, `.gitignore`, README skeleton, commit design doc to `docs/superpowers/specs/`
2. `config/` templates (`server.properties`, `mods.txt` — versions verified live via Modrinth API for the Create-6-supported MC version)
3. `scripts/install.sh` — brew Java, fetch NeoForge installer + pinned server mods, EULA, properties, whitelist prompt, install + load launchd plists
4. `scripts/start.sh`, `scripts/backup.sh`, both plists
5. Run install, verify server-side (below)
6. Build + export `client/graham-family.mrpack` in Modrinth App; document client setup in README
7. Final verification with real client; commit

## Verification

1. `install.sh` completes; `launchctl list | grep minecraft` shows job running
2. `server/logs/latest.log` shows `Done (…s)!`, all server mods loaded, no missing-dependency errors
3. From Sam's Mac with the `.mrpack` profile: connect via `<hostname>.local:25565` — joins, Terralith terrain visible
4. Place a Create water wheel + cogwheel — rotates; `//schem` commands respond for op
5. Non-whitelisted account is refused
6. Run `backup.sh` manually → archive appears in `backups/`, server stays up, `save-on` restored
7. `launchctl kickstart -k` (crash sim) → server auto-restarts
8. Reboot mini → server back without manual action
9. `spark tps` via RCON shows 20 TPS with both players + a running contraption

## Out of scope (explicitly)
- Remote access (Tailscale) — revisit if son wants to play from elsewhere
- Web admin panel, friend access, port forwarding
- Big kitchen-sink modpacks — start with this focused set, grow deliberately
