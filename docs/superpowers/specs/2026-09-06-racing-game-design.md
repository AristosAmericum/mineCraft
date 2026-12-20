# Racing Game Design — NASCAR Track, Colosseum, Ghost Opponent

**Date:** 2026-09-06
**Status:** Approved (design review in chat, 2026-09-06)

## Goal

A NASCAR-style racing experience on the family server: an oval asphalt track inside a
spectator colosseum, plus a "racing game" — countdown starts, lap counting, timing,
leaderboards — where Sam and Kid race each other head-to-head, or Kid races a
ghost opponent replayed from a recorded lap.

Everything is **server-side only**: a build script and a datapack. No mod changes, no
`mods.txt` edits, no client pack rebuild, no client reinstalls.

## Non-goals

- No AI driver mod code. The "NPC" is a ghost replay, not an autonomous agent.
- No changes to the wishwell mod or its in-flight WIP.
- No new launchd jobs.

## Components

### 1. Track + colosseum builder — `scripts/build-track.py`

Python 3, stdlib only, imports `scripts/rcon.py` and drives WorldEdit (already a
server-side mod) plus vanilla commands over RCON. Same invocation pattern as other
admin scripts: reads `server/.rcon-pass`, targets port 25575.

CLI:

```
python3 scripts/build-track.py --center X Z --y Y [--size full|compact] [--wipe]
```

- `--center X Z` — track center; operator stands at the desired spot in-game and reads
  F3 coordinates.
- `--y` — ground level for the track surface.
- `--size` — `full` (default): outer oval ~260×140. `compact`: ~180×100. Ultimate Car
  Mod cars are fast on asphalt; `full` is the intended experience.
- `--wipe` — clear the previously built region (script prints and records claimed
  bounds) before rebuilding.

Build order (each phase is a batch of WorldEdit `//pos1`/`//pos2`/`//set`-style
commands or `setblock`/`fill`/`summon` where WorldEdit doesn't fit):

1. **Pad**: flatten the claimed region, grass base.
2. **Oval track**: 9-wide asphalt racing surface (Ultimate Car Mod asphalt block — its
   cars get a speed boost on it; exact block ID resolved from the jar during
   implementation), white line edging, gentle 2-block stepped banking in the two turns.
3. **Start/finish**: checkered line across the track, overhead arch with three lamp
   positions used as start lights (red/red/green, switched by the datapack).
4. **Infield**: grass, pit-lane spur off the front straight.
5. **Colosseum**: ring enclosing the oval — 5-tier grandstands (stairs + slabs), outer
   wall, 4 entrance gates aligned to compass points, glowstone floodlight towers.
6. **Spectators**: ~80 armor stands in the stands wearing varied colored leather
   tunics; ~10 villagers penned behind barriers near the front straight for ambient
   crowd noise. Entity counts deliberately modest — the M1 mini is a shared machine.

The script is re-runnable: `--wipe` + rebuild is the update path. It prints the region
bounds it claimed so the operator can screenshot/record them.

### 2. Race game datapack — `config/datapacks/racing/`

Source of truth lives in the repo. `install.sh` gains one idempotent step: copy
`config/datapacks/racing/` into `server/world/datapacks/racing/` (rsync-style replace;
the world directory itself remains gitignored). When the server is up, the operator
runs `/reload` via `scripts/rcon.py`; when down, the datapack loads at next boot.

Vanilla mcfunctions + scoreboards only. Player-facing controls are `/trigger`s, so no
op permissions needed for the kids:

- `trigger race.start` — 3-2-1 countdown with title overlays and note-block tones;
  arch lights step red → red → green; timer starts on green. Any players who triggered
  within the arm window race together — head-to-head needs nothing extra.
- **Checkpoints**: 4 ordered invisible markers around the oval (placed by
  `build-track.py` at known offsets from center). A lap only counts if checkpoints are
  hit in order — no infield cutting.
- **Laps**: default 3, configurable via a scoreboard the operator can set.
- **Timing**: live lap timer on the actionbar; per-player best lap and best race
  persisted on scoreboards; a leaderboard display on the colosseum wall
  (scoreboard sidebar or sign updates).
- **Finish**: fireworks launched from the colosseum rim, crowd cheer (villager sounds
  + note blocks), winner title broadcast to all players.

### 3. Ghost opponent — record & replay

- `trigger race.record` — while driving, the datapack samples the rider's position and
  rotation every 2 ticks into data storage. Crossing the finish line ends and names
  the recording.
- `trigger race.ghost` — summons a driverless Ultimate Car Mod car entity (fallback:
  armor-stand rig dressed as a car, if the mod's entity resists `summon`/`tp`
  control) and replays the stored path in real time, integrated with the countdown.
  First across the line — ghost or human — wins.
- Difficulty tiers are just pre-recorded laps: Sam records cruise / medium / flat-out
  laps once; Kid picks which ghost to race. Racing a parent's actual best lap is
  the same feature.

Storage note: ghost paths live in vanilla data storage (`data modify storage ...`),
which persists in the world save — recordings survive restarts and are captured by
nightly backups automatically.

### 4. Ops & repo layout

New/changed files:

| Path | Change |
|------|--------|
| `scripts/build-track.py` | new — track/colosseum builder over RCON+WorldEdit |
| `config/datapacks/racing/**` | new — race game datapack source |
| `scripts/install.sh` | +copy step for the datapack |
| `README.md` | new section: building the track, running races |
| `docs/superpowers/specs/2026-09-06-racing-game-design.md` | this spec |

Deploy target is the mini (authoritative for serving); the script can be run from
either machine since RCON is reachable on the LAN.

**Verification** (no test suite in this repo): run `install.sh` on the mini, `/reload`,
build the track on a scratch area, drive a lap with the car mod, run one full race and
one ghost race, and check `server/logs/latest.log` for errors.

## Implementation-time unknowns

1. Exact Ultimate Car Mod block IDs (asphalt, slope) and car entity ID — inspect
   `server/mods/car-neoforge-1.21.1-1.0.46.jar` registry names on the mini.
2. Whether a summoned driverless car entity tolerates per-tick `tp` (physics may
   fight it). Armor-stand ghost rig is the committed fallback, decided during
   implementation, not blocking.
3. Checkpoint marker placement offsets depend on final oval geometry — computed by
   `build-track.py` and passed to the datapack via a generated `race_config`
   mcfunction (single generated file inside the datapack copy step).
