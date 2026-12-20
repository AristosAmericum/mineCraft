# Claude the Dog — companion NPC (supersedes the terminal-front-end half of 2026-08-28)

## What changed and why

The Wishing Terminal design (2026-08-28) stalled at the block stub. Sam redirected the front end:
instead of a block with a screen, Claude lives in the world as a **companion dog for Kid**.
The 2026-08-28 spec's back half — the daemon split, the tier table, the safety posture — carries
over; its front half (custom screen, network payloads, NDJSON into a GUI) is superseded. The block
stays registered but inert so nothing breaks; its fate is undecided.

## How it works

- **`wishwell:claude`** (`ClaudeEntity extends Wolf`): the wolf model with a warm-orange custom
  texture (`assets/wishwell/textures/entity/claude.png`, generated from the vanilla tame-wolf skin
  by `luminance → rust-to-cream ramp`; regenerate with PIL if the look needs work). No combat, no
  breeding, no taming, no armor — `registerGoals`/`mobInteract` don't call super, so those
  behaviours don't exist rather than being suppressed. Invulnerable except `/kill` (the op escape
  hatch). Never despawns. Self-initializing in the constructor + first tick, NOT `finalizeSpawn` —
  `/summon` with an NBT tag skips `finalizeSpawn`, and vanilla load un-tames an ownerless wolf and
  restores a stale persistence flag, so `readAdditionalSaveData` re-asserts tame + persistent.
- **Follow/stay**: right-click toggles. Clicker becomes the vanilla owner (drives
  `FollowOwnerGoal`, including its catch-up teleport); clicking again releases and re-homes the
  dog where it stands. One follower target at a time; either family member can take over.
  Unclaimed, it wanders within ~16 blocks of home (`restrictTo`).
- **Proximity chat**: `ServerChatEvent` (never cancelled). If a Claude is within 16 blocks of the
  speaker, the mod POSTs `{player, uuid, npc_name, message, gamemode, op}` to
  `127.0.0.1:8126/npc-chat` and
  relays the NDJSON reply (`{"type":"chunk","text":…}`* then `{"type":"done"}`) into chat as gold
  `<Claude>` messages. All off-thread; one request in flight per player; daemon down → a
  rate-limited "...zzz... (Claude is napping right now)".
- **`scripts/wish-daemon.py`** (LaunchAgent `com.graham.minecraft.wishdaemon`, 127.0.0.1:8126 —
  8125 belongs to mini-ops): persona, per-player sessions (`server/wish-sessions.json`, resumed
  across messages so Claude remembers), sliding-window rate limit, sentence-boundary chunking,
  `server/logs/wish.jsonl` audit log. Tunables in `config/wish.json` (model defaults to haiku).

## Safety (unchanged posture from 2026-08-28)

v1 is **talk-only for everyone**: `claude -p --tools "" --setting-sources ""` in an empty scratch
dir (`server/wish-scratch/`) — no capability to touch the world, the repo, or any settings, in any
gamemode. Player text reaches claude only on stdin inside the prompt body, never in argv. The
`{gamemode, op}` fields are transmitted and logged so the creative/op wish tiers from the
2026-08-28 spec can land later purely in the daemon — no jar change.

## Ops notes

- Home is the castle courtyard: summoned at `-282 79 86` (path in front of the keep's grand door;
  plot x -322..-242, z 24..104). Reset: `/kill @e[type=wishwell:claude]`, then
  `/summon wishwell:claude -282 79 86 {CollarColor:1}` (1 = orange collar). Nothing enforces
  exactly-one. With no players nearby the chunk unloads and `@e` won't find him — `forceload add
  -290 78 -275 95` first if commanding him from RCON.
- **Renaming**: a renamed name tag works on him (vanilla handles name tags before `mobInteract`).
  The chat prefix follows the nearest dog's current display name, and the daemon is told the name
  (`npc_name`) so he answers to it in character. The persona identity stays Claude underneath.
- Persona/prompt lives in `wish-daemon.py` (`PERSONA`); limits in `config/wish.json`. Neither
  needs a rebuild — `launchctl kickstart -k gui/$(id -u)/com.graham.minecraft.wishdaemon` reloads.
- Minecraft's font can't render emoji; the persona forbids them. If replies ever look like boxes
  in chat, that rule regressed.
