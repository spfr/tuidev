# Roadmap

*As of 28 December 2026 (3.35.0).*

What already works for workstation care, security guardrails, headless servers, and opt-in terminal orchestration — plus what comes next, what tuidev will deliberately not do, and which outside projects it watches. The why behind these choices is in [VISION.md](../VISION.md).

## Done

**Composable bundles without forcing a shell overhaul.**

- Standalone bundles (`care`, `guard`, `server`, `shell`, and opt-in `fleet`) over an invisible base runtime: non-`shell` bundles never touch `~/.zshrc`, Starship, git defaults, `tuidev-sh`, `compaudit`, or `chsh` ([profiles.md](profiles.md#bundles)).
- Dedicated per-bundle `curl` installers (`care.sh`, `guard.sh`, `server.sh`, `shell.sh`) published and attested alongside `tuidev.tar.gz`, `tuidev.tar.gz.sha256`, and `get.sh` ([updating.md](updating.md#installed-with-getsh-or-from-a-clone)).
- Incremental lifecycle commands: `tuidev add`, `tuidev remove` (with shared-pack protection), and `tuidev bundles`, alongside interactive prerequisite bootstrap (Homebrew and Xcode Command Line Tools on macOS), dry-run preview, manifest tracking, `tuidev update` with rollback, and `tuidev uninstall` ([profiles.md](profiles.md), [updating.md](updating.md)).
- Non-`core` health checks and updates that probe only what you installed and never nag about absent shell configs ([updating.md](updating.md#checking-the-install-tuidev-check)).

**Workstation care (`--bundle care`).**

- Apple Silicon fan control (`cooling`), Spotlight Search Privacy management (`tuidev spotlight`), disk and performance audits (`tuidev perf`, `tuidev disk`, `tuidev tune`), and a runaway-memory guard on macOS and Linux ([performance.md](performance.md), [agent-workflows.md](agent-workflows.md#memory-guard-agents-mem)).
- Process visibility and cleanup across CLI and desktop agent sessions: verdicts with evidence (`agents why PID`), safe reaping (`agents reap`), lazy MCP server relays (`mcp-lazy`), CPU/token/limit reporting (`agents report`, `agents limits`), SwiftBar menu bar, and `agents doctor` ([agent-workflows.md](agent-workflows.md#local-processes-agents---pack-monitoring)).

**Security guardrails (`--bundle guard`).**

- Standalone `--pack secret` extracted so `guard` installs `secret` without `core` ([secrets.md](secrets.md)).
- Native CLI sandbox configs, `sbx` (Seatbelt), one shared credential deny-list, token variables unset in agent commands, a 3-day minimum release age for npm/bun/uv (`release-age`), and local CI security checks (`actionlint`, `zizmor`, `betterleaks`) ([sandboxing.md](sandboxing.md)).

**Headless servers (`--bundle server`) and opt-in terminal orchestration (`--bundle fleet`).**

- Always-on Linux and macOS server ergonomics over plain SSH: Tailscale, mosh, SSH config, `sbx`, `tmux`, and `monitoring` ([remote.md](remote.md)).
- Opt-in `fleet` bundle keeping Herdr TUI glue (`agents board`, tab names, `tuidev.link` port/file opening), `herdr-core` phone bridge, and tiered subagents (`orchestration`) available without making them the default centerpiece ([agent-workflows.md](agent-workflows.md#fleet-attention--herdr---pack-herdr), [orchestration.md](orchestration.md)).

## Next

- **Deeper desktop-app care.** Better cost, memory, and runaway-process visibility for GUI-hosted agent sessions (Claude Desktop, Codex App, Antigravity) where processes run outside traditional terminals.
- **Stronger security guardrails.** Keep credential deny-lists, supply-chain defaults, and sandbox profiles current as native CLI sandboxes evolve; explore a `bubblewrap` backend for `sbx` on Linux.
- **Read the shared status signal.** The Program Status Protocol ([OSC 7501](https://github.com/ghostty-org/ghostty/pull/14560)) lets a program tell its terminal whether it is idle, working, blocked on the user, done or failed. Reading it keeps agent state independent of any single host. No date.
- **Keep `fleet` host glue thin and opt-in.** Maintain existing Herdr TUI and `herdr-core` integrations without competing with Herdr App/Core, Claude Desktop, or Codex App on session inboxes or mobile handoff. Open hardware checks remain listed in [remote.md](remote.md#herdrs-phone-app-agents-hc).

Open to contributions: a `bubblewrap` backend for `sbx` on Linux, and wider `dnf` and `pacman` coverage ([CONTRIBUTING.md](../CONTRIBUTING.md#where-changes-go)).

## Not planned

- **Competing on session inboxes or mobile handoff.** Claude Desktop, Codex App, Antigravity, and Herdr App/Core own that layer.
- **A terminal, a multiplexer or a phone app of its own.** Ghostty, tmux and Herdr do that.
- **Installing the agent CLIs.** Claude Code and Codex update themselves.
- **A hosted service, accounts or telemetry.** Everything reads local files; the one request tuidev makes is the daily release check.
- **Codex cleanup hooks.** Codex says its transcript format is not a stable interface for hooks, and its hook input doesn't list the background commands still running, so a command can't be tied to the subagent that started it ([agent-workflows.md](agent-workflows.md#cleanup-hooks-claude-code)).
- The rest of what tuidev will not become (forcing shell changes, a terminal IDE, in-editor agents, a team secret manager, non-FOSS defaults) is in [VISION.md](../VISION.md#what-tuidev-will-not-become).

## Watch-list

| Project | Status | Adopt when | Hold because |
|---|---|---|---|
| **Desktop & cloud agent apps** (Claude Desktop, Codex App, Antigravity, Herdr App/Core) | Mature and rapidly taking over session inboxes, background runs, and mobile handoff | Already coexist underneath: `care` and `guard` complement them without requiring the shell or `fleet` bundle | Their native UIs own inbox/mobile UX; tuidev focuses on OS/hardware/security/server infrastructure |
| **Superlogical's Rex** | In [public testing](https://www.superlogical.com/updates/public-testing-beginning) since 5 October 2026: a macOS app, by invitation | A stable public release has been usable daily for a real project for about 3 months, and its durable sessions don't require giving up tmux for local work | Testing is invite-only and macOS-only; anything built today would target a moving API |
| **Herdr 1.0** | Opt-in inside `--bundle fleet` (`--pack herdr`, TUI at v0.9.5). The desktop app and phone app, on herdr-core, are a second line; whether the TUI moves onto herdr-core is [still open](https://github.com/herdrdev/herdr-app/issues/63) | Already opt-in. Keep glue thin; treat its socket API as stable once 1.0 has held for about 6 months of point releases without a breaking change | Pre-1.0 software can break its own API; desktop/phone apps are moving onto herdr-core |
| **Apple's containerization as the Tier 1 sandbox** | On macOS 26, a lightweight VM per container. Already the first Tier 2 backend: `--pack sandbox-container` and `make container-test` try Apple's `container`, then Podman, then Docker | It has a stable CLI and a cold start fast enough for a per-command sandbox, and `bin/sbx` can wrap it with the same `strict`/`standard`/`off` contract | A VM boot per command is the wrong latency for sandboxing every agent command; Seatbelt through `sbx` stays |

**Seatbelt.** Apple's `sandbox-exec` has been marked deprecated for years and is still the only kernel-enforced sandbox macOS ships without an install. Codex's sandbox and Anthropic's `sandbox-runtime` for Claude Code both build on it on macOS (`bubblewrap` on Linux). Scripts and docs call `sbx`, never `sandbox-exec`, so a change of backend stays inside `bin/sbx` and `configs/sandbox/profiles/`.

## Why changes stay cheap

- **Everything optional is a pack, and packs compose into bundles:** one file, one entrypoint, found by `install.sh` ([the pack contract](engineering.md#the-pack-contract)). Adopting or dropping a tool is adding or deleting a file.
- **Managed blocks** keep your edits outside tuidev's markers through every update.
- **Migrations** repair what past releases left behind, once per machine, so a change never asks you to edit dotfiles by hand ([updating.md](updating.md#migrations)).
- **The manifest** makes `tuidev remove` and `tuidev uninstall` remove exactly what was installed.
- **The core is CLI-agnostic:** the AI CLIs are one opt-in pack, so the rest of tuidev doesn't move when a CLI is deprecated (as Gemini CLI was) or a new desktop app appears.

This page will be wrong in places. The design above is the bet: it makes being wrong about any one prediction cheap to correct.
