# Graham Family Minecraft Server

Private, LAN-only, modded (NeoForge + Create) Minecraft **1.21.1** server for two players, running on the M1 Mac mini. No port forwarding, whitelist enforced.

## What's on it

- **Create 6** — working machines: gears, drivetrains, pistons. In-game **ponder** system (hold `W` over any Create item) plays animated tutorials — great for engine/combustion lessons.
- **WorldEdit** — paste structures downloaded from the internet (ops only).
- **Terralith + Structory + Towns & Towers** — dramatically better terrain and things to find.
- **Corpse** — death puts your items in a corpse at the spot; nothing burns or despawns.
- **Waystones** — craft and place waystones, then teleport between them. Fast travel across the map.
- **Immersive Aircraft** — craftable biplanes, airships, gyrodynes, quadrotors. Fuel them and fly.
- **Traveler's Backpack** — wearable backpack with fluid tanks, crafting grid and sleeping bag (storage, not movement).
- **Wishing Well** — ours, and only half-built. An op places a **Wishing Terminal** block (unbreakable); right-click it and it says who you are and what kind of wish you'd get. That is all it does so far — the screen behind it isn't written yet.
- Perf mods (Lithium, FerriteCore, ModernFix) + spark profiler.

Pinned versions: `config/mods.txt`.

## First-time setup (server, on the mini)

```bash
scripts/install.sh                      # Java 21, NeoForge, mods, launchd — idempotent
scripts/add-player.sh <SamUsername> --op
scripts/add-player.sh <SonUsername>
```

The server autostarts at login and restarts if it crashes.

## First-time setup (each Mac that plays)

**This laptop uses Prism Launcher and `client/play-mac.sh`** — one command that
builds the instance from the pack the mini serves, keeps it in sync on every run,
and drops you straight into the world with no menus:

```bash
brew install --cask prismlauncher    # once
client/play-mac.sh                   # first run builds the instance, then plays
client/play-mac.sh --sync-only       # just update the mods, do not launch
```

Sign in once in the window that opens (*Accounts → Add Microsoft account*), then
re-run. Java is the repo-local Temurin 21 in `jdk/`, pinned on the instance, so no
system Java is needed. Syncing and joining are independent: the pack comes off
`:8123` and the game joins on `:25565`, so a server that is down or restarting
does not stop you updating. Overridable by env var, the same names
`build-mrpack.py` uses: `MC_ACCOUNT`, `SERVER_ADDRESS`, `SERVER_BACKUP_ADDRESS`,
`SERVER_PORT`, `PACK_URL`, `INSTANCE_NAME`.

On a Mac with the Modrinth App instead:

1. Install the [Modrinth App](https://modrinth.com/app).
2. Drag `client/graham-family.mrpack` into it (or ⊕ → *Import from file*).
   Not on the mini? Grab the current pack off the LAN instead:
   `curl -O http://homeserver.local:8123/graham-family.mrpack`
3. Play — *Multiplayer* already lists **Graham Family** (`homeserver.local:25565`)
   plus a backup-IP entry; both are baked into the pack.

## First-time setup (Windows PC)

Two ways; both end with the family server preloaded in the Multiplayer list.
The setup is safe to re-run and also *repairs* existing installs (merges the
current server entries into their lists without deleting anything).

**USB / shared folder:** copy the whole `client/` folder to the PC, then
double-click `setup.bat` inside the copy.

**Over the LAN** (mini must be on — it serves `client/` on port 8123): in
PowerShell on the PC:

```powershell
iwr http://homeserver.local:8123/setup-pc.ps1 -OutFile "$env:TEMP\setup-pc.ps1"; powershell -ExecutionPolicy Bypass -File "$env:TEMP\setup-pc.ps1"
```

(If `homeserver.local` doesn't resolve, use the mini's IP — see `ipconfig getifaddr en1` on the mini.)

The vanilla launcher cannot join (wrong version, no mods) — play the
"Graham Family" instance in the Modrinth App.

**Already set up, but the game says a mod is "missing on the client side"?**
The server gained mods and the PC hasn't caught up. Don't re-import — that makes
a second instance and leaves the stale one to be launched by mistake. Update in
place (mini must be on):

```powershell
iwr http://homeserver.local:8123/update-pc-mods.ps1 -OutFile "$env:TEMP\update-pc-mods.ps1"; powershell -ExecutionPolicy Bypass -File "$env:TEMP\update-pc-mods.ps1"
```

It reads the mod list out of the pack the mini serves, so it stays correct
without editing whenever mods change.

**Never want to run that by hand again?** Install the auto-updater once, in
PowerShell on the PC, logged in as the player's own Windows account:

```powershell
iwr http://homeserver.local:8123/auto-update-pc.ps1 -OutFile "$env:TEMP\auto-update-pc.ps1"; powershell -ExecutionPolicy Bypass -File "$env:TEMP\auto-update-pc.ps1" -Install
```

That registers a Scheduled Task ("Graham Family Minecraft Update") that runs
hidden at every logon of that account; the first logon each day downloads the
pack from the mini, compares its version number, and runs `update-pc-mods.ps1`
only when it changed. A logon that can't reach the mini (Wi-Fi still coming up,
mini off) doesn't count as the day's check — the next logon retries. It logs to
`%LOCALAPPDATA%\graham-family\auto-update.log`; test right after installing
with `-ForceCheck`, remove with `-Uninstall`.

## Daily driving

| Do | How |
|----|-----|
| Watch the log | `tail -f server/logs/latest.log` |
| Stop server | `launchctl bootout gui/$(id -u)/com.graham.minecraft.server` |
| Start server | `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.graham.minecraft.server.plist` |
| Add a player | `scripts/add-player.sh <username>` |
| Manual backup | `scripts/backup.sh` |
| Check TPS | `python3 scripts/rcon.py 25575 "$(cat server/.rcon-pass)" "spark tps"` |

Backups run nightly at 03:00 → `backups/`, newest 14 kept.
**Restore:** stop server, `tar -xf backups/world-<date>.tar.zst -C server/`, start server.

## Importing downloaded structures

1. Download a `.schem` (or legacy `.schematic`) file — e.g. from Minecraft-Schematics or Abfielder.
2. Drop it in `server/config/worldedit/schematics/` (created on first server run).
3. In game (op only): stand where it should go, then
   `//schem load <filename-without-extension>` and `//paste`.
   Wrong spot? `//undo`.

Vanilla structure blocks also work for `.nbt` files (48-block cubes, tile for bigger).

## Building big machine models

Create is the toolkit: kinetic networks (water wheels → shafts → cogs), mechanical
pistons/bearings for moving assemblies, and ponder for the physics lesson. For a giant
cutaway car: build the shell in creative (`/gamemode creative <name>`, op grants it),
use Create for the running engine internals, WorldEdit to copy/mirror repeated parts.

## Updating mods (later, deliberately)

Do this **on the mini** — it is the machine that serves the pack, and
`scripts/install.sh` only has a server to restart there.

1. Edit `config/mods.txt` pins (keep MC 1.21.1 unless Create moves).
2. `scripts/install.sh` (re-downloads changed jars) and restart the server.
3. Bump `PACK_VERSION` in `scripts/build-mrpack.py` — the Modrinth App keys
   instances on it and will skip new mods if the version is unchanged.
4. `python3 scripts/build-mrpack.py`, then re-import the pack on every machine
   that plays (Macs: drag into the Modrinth App; Windows: re-run `setup.bat`).
5. Commit and `git push`; pull on the other machines.

Adding a mod that is client-required means nobody can reconnect until they
re-import — check `list` over RCON for who is online before restarting.

If the mini's LAN IP changes, rebuild the pack with the new backup address
(`SERVER_BACKUP_ADDRESS=<ip> python3 scripts/build-mrpack.py`) and update the
`$ServerIp`/`$PackUrls` defaults in `client/setup-pc.ps1`; the
`homeserver.local` entries keep working regardless. Better: give the mini a
DHCP reservation in the router so the IP stops moving.

### When the Wishing Well mod itself changes

`wishwell` is the one mod we build ourselves, so there is no download and no
version to look up: the built jar is committed at `client/mods/wishwell-0.1.0.jar`
and that file *is* the pin. On the mini:

1. Change the sources under `mod/`.
2. `scripts/install.sh` — it rebuilds the jar whenever anything in `mod/` is newer
   than the committed one (Gradle wrapper + the repo's own Java; nothing to
   install), copies it to the server and restarts.
3. `python3 scripts/build-mrpack.py`. The pack carries a copy of the jar, so
   **skipping this leaves every machine playing the old mod.** No `PACK_VERSION`
   bump needed here — the builder stamps the pack with a hash of the jar, so the
   Modrinth App already sees a new version.
4. Update the machines that play. This Mac: `client/play-mac.sh` (it syncs before
   launching), or `client/play-mac.sh --sync-only` to update without playing.
   Windows re-runs `update-pc-mods.ps1` (command further up). Never re-import on a
   machine that already has an instance — that makes a *second* one and leaves the
   stale one to be launched by mistake.
5. Commit — the new jar and the new pack are both tracked files.

Renaming the jar (changing `mod_version` in `mod/gradle.properties`) means also
editing the version and filename in the `wishwell` row of `config/mods.txt`, and
deleting the old jar from `client/mods/` so only one is committed.
