# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Config-and-scripts repo (bash + python, plus one Gradle-built Java mod) that provisions and operates a
private, LAN-only, modded (NeoForge + Create) Minecraft 1.21.1 server on a shared M1 Mac mini for a small
family game (whitelist enforced, `max-players=5`). No tests anywhere; nearly everything is infra: install
script, launchd jobs, mod pin list, backup/admin tooling, and the Windows-client setup scripts. The one
exception is `mod/` — `wishwell`, a NeoForge mod we build ourselves. Design rationale lives in
`docs/superpowers/specs/2026-08-17-minecraft-server-design.md` (server) and
`docs/superpowers/specs/2026-08-28-wishing-well-design.md` (the mod).

`server/`, `backups/`, `jdk/`, `mod/build/`, `mod/.gradle/`, `diag-reports.txt`, `*.jar.log` and
`.claude/settings.local.json` are gitignored — generated/runtime state on the mini, never commit into them.
The built mod jar in `client/mods/` is the deliberate exception: generated, but tracked (see below).

## Where work happens

**The mini (`homeserver.local`, ssh alias `mini`, `~/Developer/mineCraft`) is the deploy target and is
authoritative for `client/graham-family.mrpack` and `scripts/build-mrpack.py`** — it runs the server and
serves the pack, and its builder embeds the LAN server addresses. Mod updates are made and run there.
Both the mini and the laptop track the bare repo `mini:repos/mineCraft.git` as `origin`. **A push to
`main` auto-deploys**: the bare repo's post-receive hook fast-forwards the mini's checkout (`pull
--ff-only` — it refuses, telling the pusher to pull by hand, rather than clobber local work on the mini),
so :8123 serves pushed files immediately; it deliberately does NOT run `install.sh` — a server
restart stays a by-hand step after a `mods.txt` change. If a `git pull` prints the "set-upstream-to" hint instead of fast-forwarding, tracking was lost — restore it rather than
editing the two checkouts separately, which is how they silently diverged for weeks before 2026-08-21.

## Commands

```bash
scripts/install.sh                          # one-shot, idempotent: Java 21, NeoForge, mods, launchd jobs
scripts/add-player.sh <username> [--op]      # whitelist (+ optionally op) a player; works server up or down
scripts/backup.sh                            # manual world backup (nightly via launchd at 03:00 normally)
python3 scripts/build-mrpack.py              # rebuild client/graham-family.mrpack from config/mods.txt
(cd mod && ./gradlew build)                  # build the wishwell jar by hand (install.sh does it when stale)
python3 scripts/rcon.py 25575 "$(cat server/.rcon-pass)" "<command>"   # run any server console command

tail -f server/logs/latest.log                                          # watch server log
launchctl bootout gui/$(id -u)/com.graham.minecraft.server              # stop
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.graham.minecraft.server.plist  # start
```

There's no test suite or linter — verify changes by running `install.sh` on the mini and checking
`server/logs/latest.log` for `Done (…s)!` with no missing-dependency errors.

## Architecture

**Single source of truth is `config/mods.txt`**, a `|`-delimited pinned mod list:
`slug|side|version|version_id|filename|sha512|url`. `side` determines where a mod goes:
- `server` → server/mods only
- `client` → client/graham-family.mrpack only
- `both` → both

A url of `local:<repo-relative path>` marks a mod we build ourselves rather than download; `version_id`
and `sha512` are `-`, because a private build has no Modrinth version and its hash changes on every
rebuild — the committed jar at that path is the pin. `wishwell` is the only such row today.

Two scripts consume it independently: `install.sh` downloads `server`+`both` mods into `server/mods/`
verifying sha512 against the pin, and for `local:` rows builds the jar and copies it in; `build-mrpack.py`
calls the Modrinth API for the remaining `client`+`both` mods to build the `.mrpack` client pack, and
writes each `local:` jar into it at `overrides/mods/<filename>` instead of a `files[]` entry — a private
jar has no public download URL, and the Modrinth App unpacks `overrides/` on import. **Updating a mod means
editing `mods.txt` once**, then re-running both downstream steps (see README "Updating mods"). Keep MC
version at 1.21.1 unless Create's NeoForge port moves. Check a mod's Modrinth `client_side`/`server_side`
before picking a side, and pull in its required dependencies as their own pins — nothing resolves
transitively here.

**`install.sh` is fully idempotent** — safe to re-run any time (e.g. after editing `mods.txt`). It
preserves existing world/whitelist/RCON password, only re-downloads mods whose sha512 no longer matches
what's cached, and re-bootstraps the launchd jobs (bootout-then-retry-bootstrap, since bootout is async).
Java resolution order: repo-local `jdk/` (self-downloaded Temurin 21, no brew/sudo needed) before
`/opt/homebrew/opt/openjdk@21`. `start.sh` mirrors the same Java lookup — keep both in sync if it changes.

**`mod/` is the only thing here that compiles.** `wishwell` builds with ModDevGradle through the committed
Gradle wrapper (`mod/gradlew`) — neither machine has `gradle` installed and none is needed. `install.sh`
runs it with `JAVA_HOME` from the same Java lookup, so the repo-local `jdk/` is the only JDK required, and
it rebuilds only when a mod source file is newer than the committed jar; the jar task is byte-reproducible
(`preserveFileTimestamps=false`, `reproducibleFileOrder=true`), so an unchanged rebuild is a no-op
downstream. **A rebuilt jar makes `client/graham-family.mrpack` stale** — the pack carries a copy of the
jar, so re-run `build-mrpack.py` or every client keeps running the old one. Bumping `mod_version` in
`mod/gradle.properties` renames the jar: update `version` and `filename` in the `mods.txt` row to match and
delete the superseded jar from `client/mods/`. The mod registers two things: the unbreakable
**Wishing Terminal** block (an inert stub — right-click reports which tier the interaction *would*
get; its fate is undecided) and **Claude the dog** (`wishwell:claude`, summoned once by an op), a
companion entity that hears chat spoken within 16 blocks and answers via `scripts/wish-daemon.py`
on 127.0.0.1:8126 — see `docs/superpowers/specs/2026-09-04-claude-dog-companion.md`. The daemon is
talk-only by capability (`claude -p --tools ""`, empty scratch cwd); persona, rate limits and model
live in the daemon and `config/wish.json`, so tuning them never needs a jar rebuild.

**Runtime split**: four launchd LaunchAgents, all templated from `launchd/*.plist` with `@REPO@` substituted
by `install.sh` into `~/Library/LaunchAgents/` (it loops over `server backup pack wishdaemon` — a new job
means adding both a template and a loop entry).
- `com.graham.minecraft.server` — `KeepAlive`, runs `start.sh` (`caffeinate -s` wrapper so the shared mini
  doesn't sleep mid-session, then `exec java @user_jvm_args.txt @<neoforge-unix-args> nogui`).
- `com.graham.minecraft.backup` — `StartCalendarInterval` 03:00 daily, runs `backup.sh`.
- `com.graham.minecraft.pack` — `KeepAlive`, `python3 -m http.server 8123 --directory client/`, so clients
  install the current pack from `http://homeserver.local:8123/graham-family.mrpack` over the LAN.
- `com.graham.minecraft.wishdaemon` — `KeepAlive`, runs `wish-daemon.py` (Claude-the-dog's brain,
  localhost:8126; logs conversations to `server/logs/wish.jsonl`, daemon stderr to
  `server/logs/wish-daemon.log`).

**RCON is the integration point** between admin scripts and a running server (`scripts/rcon.py`, a
dependency-free raw-socket client). `add-player.sh` and `backup.sh` both use RCON when the server is up and
fall back to direct file edits (whitelist.json/ops.json) or plain tar when it's down. **`rcon.py` exits 0
whenever the server answered at all** — including when it answered with a refusal like "That player does not
exist" — so a return code only proves the server is up, never that the command worked. Match the reply text
when the outcome matters; `add-player.sh` does this and is the pattern to copy.

**Secrets/generated state**: RCON password is generated once (`openssl rand -hex 16` → `server/.rcon-pass`,
chmod 600) and templated into `server/server.properties` via `sed 's/@RCON_PASSWORD@/.../''` against the
`config/server.properties` template — never hardcode it.

**Client distribution is committed build artifacts, not generated at install time** — both the `.mrpack`
and the `wishwell` jar it bundles. After changing client-facing mods in `mods.txt`, `build-mrpack.py` must
be re-run on the mini and the pack re-installed on every machine that plays — there's no auto-sync to
players, and any mod whose `client_side` is `required` locks players out until they do it (check `list`
over RCON for who is online before restarting). **Bump `PACK_VERSION` whenever the Modrinth side of the
pack changes**: the App keys instances on `versionId` and will skip the new mods otherwise. A `local:` jar
needs no bump — the builder appends a short hash of the bundled jars to `versionId`, so a rebuilt jar is
automatically its own pack version. The builder also writes `overrides/servers.dat` so the server list is
preloaded; `SERVER_ADDRESS` / `SERVER_BACKUP_ADDRESS` env vars override the baked-in `homeserver.local` and
IP fallback.

Clients install it three ways. **This laptop runs Prism Launcher, not the Modrinth App**, driven by
`client/play-mac.sh` — it builds the Prism instance from the pack, re-syncs it whenever the pack's
`versionId` changed, and launches straight into the server; `--sync-only` updates without playing, and
because it probes :8123 and :25565 separately a down game server never blocks a mod sync. Its instance is
`~/Library/Application Support/PrismLauncher/instances/graham-family`. Other Macs use the Modrinth App;
Windows runs `client/setup.bat` or fetches `client/setup-pc.ps1` from :8123, and updates in place with
`update-pc-mods.ps1` — either by hand, or automatically via `auto-update-pc.ps1 -Install`, which registers
a per-user logon Scheduled Task that checks the pack's `versionId` against the mini on the first logon each
day and runs the updater (fetched fresh from :8123) only when it changed. On any machine that already has an instance, updating in place is the rule —
re-importing creates a second instance and leaves the stale one to be launched by mistake. `client/diag-pc.ps1`, `fix-pc.ps1` and
`reset-pc.ps1` troubleshoot a broken Windows install and POST their reports to `scripts/diag-receiver.py`
(:8124 on the mini, started by hand, not a launchd job).
