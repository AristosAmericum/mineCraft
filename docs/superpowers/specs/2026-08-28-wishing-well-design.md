# Wishing Well — in-game Claude terminal

## Context

The family server (see `2026-08-17-minecraft-server-design.md`) is a private LAN NeoForge 1.21.1
world for Sam and his son. This adds a place inside that world you can walk to and talk to Claude:
a **Wishing Terminal** block that opens a screen. Claude runs headless on the mini off Sam's own
Claude Code account, builds things in the world, and — for Sam — changes the server itself.

The constraint that shapes everything: **survival play stays unassisted**. Claude may talk in
survival, but must be *incapable* of writing to the world there.

## Decisions

| Question | Decision |
|---|---|
| What gates wish-granting | The requester's **gamemode**. Creative → world writes. Survival → talk only. |
| Front end | A **custom NeoForge mod** with a native screen, not chat or signs |
| Server-modify reach | **Full repo access, live** — no human approval step |
| Tiering | By **op status** (`server/ops.json`) — op gets repo tools, non-op gets build wishes |
| Survival behaviour | Answers anything, including progression questions. Zero world writes. |
| Naming | Block **Wishing Terminal**, mod id `wishwell`, refusals written as lore |

`/gamemode` is op-level and the son is not an op, so he cannot put himself in creative. Sam decides
when he gets wish time by flipping his gamemode. The parental gate falls out of the design rather
than being bolted on.

## Architecture

```
 in-game                      mini (localhost only)
┌──────────────────┐   HTTP   ┌───────────────────┐  subprocess  ┌──────────────┐
│ wishwell mod     │ :8125    │ wish-daemon.py    │─────────────▶│ claude -p    │
│ block + GUI      │─────────▶│ tier policy       │              │ (tiered)     │
│ (thin client)    │◀─────────│ rate limit, log   │◀─────────────│              │
└──────────────────┘  NDJSON  └───────────────────┘  stream-json └──────┬───────┘
                                                                        │ Bash
                                                                 ┌──────▼───────┐
                                                                 │ wish-exec.py │──▶ rcon.py
                                                                 └──────────────┘
```

The split is the point. A jar change costs a Gradle build, a `PACK_VERSION` bump, a pack rebuild
and an update run on every client. Policy and prompts will change constantly; the jar should not.
So the mod owns only the block, the screen and four network payloads — it never runs a shell
command and never touches a file — while every decision about what a wish may do lives in Python
on the mini, where iteration is free.

### The mod (`mod/`, side `both`)

ModDevGradle 2.0.91, NeoForge 21.1.248, Gradle wrapper committed (neither machine has `gradle`, and
none is needed). Builds against the repo-local Temurin 21 already in `jdk/`.

`WishingTerminalBlock` is unbreakable and op-placed. Right-click reads the player's gamemode on the
server: survival and creative both open the screen, spectator and adventure are ignored. The screen
is an `EditBox` plus a scrolling pane; text streams in as it arrives. Payloads are `OpenWishScreen`,
`WishRequest`, `WishChunk`, `WishDone`. HTTP runs on a background executor and results return to the
server thread via `server.execute(...)` — the tick thread never blocks.

### The daemon (`scripts/wish-daemon.py`)

Stdlib `http.server`, shaped like the existing `diag-receiver.py`. Bound to **127.0.0.1:8125**: mod
and daemon share a host, so nothing on the LAN can reach it. Runs as a fourth LaunchAgent.

It resolves the tier, spawns `claude -p --output-format stream-json --include-partial-messages`,
and relays text deltas back as NDJSON. Conversations persist per player by `--session-id`. Rate
limits come from `config/wish.json`. Every request, tier and executed command is appended to
`server/logs/wish.jsonl`.

### Tiers — the safety mechanism

The tier is chosen by the daemon and passed as **argv**. Player text only ever lands in the prompt
body, never in a flag, so nothing typed in-game can change its own tier.

| Tier | Who | cwd | Tools |
|---|---|---|---|
| survival | anyone in survival | empty scratch dir | none |
| creative, non-op | son in creative | repo | `Bash(python3 scripts/wish-exec.py:*)` only |
| creative, op | Sam in creative | repo | full toolset, `--permission-mode bypassPermissions` |

The survival tier cannot write to the world because it holds no tool that can — a capability it
lacks, not a rule it follows. It also runs with cwd outside the repo and no setting sources, so
even a tool leak reaches nothing. The non-op tier carries an explicit `permissions.deny` for
`Edit`/`Write`/`Read`; deny beats allow in Claude Code, so it holds even if the allow list is
misread. `wish-exec.py` re-checks gamemode over RCON immediately before every mutation, so a wish
issued in creative cannot land after a switch back to survival.

`rcon.py` exits 0 whenever the server answered *at all*, including refusals. `wish-exec.py` matches
reply text to decide success — the pattern `add-player.sh` already uses.

### Prompt-injection posture

Sam's tier is a live shell agent. His son cannot reach it, but content his son authors — sign text,
renamed items, chat — could if it entered Sam's context. So world context goes into the user message
inside a delimited untrusted-data fence, sessions are strictly per-player, and nothing scrapes chat,
signs or books.

## Distribution

`config/mods.txt` stays the single source of truth. A locally built jar is expressed by a `local:`
prefix in the url field, with `-` for the fields a private build cannot have:

```
wishwell|both|0.1.0|-|wishwell-0.1.0.jar|-|local:client/mods/wishwell-0.1.0.jar
```

`install.sh` builds the jar when stale and copies it into `server/mods/`. `build-mrpack.py` packs
it at `overrides/mods/` inside the `.mrpack` rather than emitting a `files[]` entry, because a
private jar has no public download URL and overrides do not depend on Modrinth's download-domain
policy. `update-pc-mods.ps1` had to learn about overrides: it previously read only `index.files`,
so it would have skipped the jar *and* then listed it under "not in the pack — delete them",
breaking the player twice.

## Risks

- **Client churn is the real cost.** Every jar change is a rebuild plus a Windows update run. The
  phasing exists to prove that loop before anything depends on it; after that, changes stay in the
  daemon.
- **launchd and auth.** A long-lived token in `server/.claude-token` rather than the keychain, which
  a LaunchAgent cannot reach reliably across reboots and lock states.
- **A wish that re-runs `install.sh` restarts the server** and kicks whoever is online. The op prompt
  must check `list` over RCON first.
- **Runaway cost.** A tween with a text box and no rate limit is an unbounded token budget. The
  limits in `config/wish.json` are load-bearing.
