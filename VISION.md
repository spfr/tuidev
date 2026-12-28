# Vision

tuidev is the OS, hardware, security, and headless server layer for machines that run coding agents. It keeps workstations cool, clean, and quiet, keeps agents away from your credentials and supply-chain surprises, and keeps always-on Linux boxes reachable over plain SSH — whether you live in Claude Desktop, Codex App, Antigravity, Cursor, or a terminal. It is how one team runs agents every day, shared in the open. What it does today and what comes next are in [docs/roadmap.md](docs/roadmap.md).

## Why it exists

The agent UI layer has moved fast: Claude Desktop, Codex App, Antigravity, and Herdr App/Core now ship rich session inboxes, background runs, and mobile handoff directly. tuidev does not compete with them. What none of those apps owns is the machine underneath:

- Apple Silicon thermal and fan control, Spotlight/disk/performance audits, a runaway-memory guard, orphan and dev-server reaping, and lazy MCP relays;
- one credential deny-list, native CLI sandbox configs, `sbx`, `secret` in the OS keychain, a 3-day package release age, and CI security checks;
- reproducible headless server ergonomics over plain SSH, tmux, and Tailscale;
- an install you can pick piece by piece, preview, verify, and remove cleanly.

Priorities, in order:

1. **Workstation care.** Keep the laptop cool, fast, and free of runaway or orphaned agent processes.
2. **Safe by default.** Confine agents and keep them away from your keys, tokens, and fresh supply-chain releases — without touching your shell if you don't ask.
3. **Headless server ergonomics.** Always-on boxes reachable over plain SSH, durable when your laptop closes.
4. **Composable and reversible.** Pick a standalone bundle (`care`, `guard`, `server`, `shell`, or opt-in `fleet`), preview every change, record everything, and remove cleanly.

## Principles

**Composable bundles over an invisible base.** Every capability ships as a standalone bundle (`care`, `guard`, `server`, `shell`, and opt-in `fleet`) composed from packs. Non-`shell` bundles never touch `~/.zshrc`, Starship, git defaults, or your login shell — they install only the tools you asked for plus `tuidev`, `notify.sh`, and state in `~/.config/tuidev/`.

**Built on open tools, replacing none.** Claude Desktop, Codex App, Antigravity, Cursor, Ghostty, tmux, and Herdr own the UI, panes, and phone inbox. tuidev handles the machine layer underneath and keeps host integrations thin: `agents` holds the process/cost/guard logic, so when a desktop or mobile app handles attention better, tuidev's glue can stay opt-in (`fleet`) or go away.

**Local, and plain ssh.** Everything `agents` shows comes from local files and from your own machines over ssh; tuidev runs no service for anything to connect to, and sends nothing to a server you did not name (an [ntfy](https://ntfy.sh) topic for phone pushes is yours to set). No telemetry, ever: the one request tuidev makes of its own is a daily look at which release is the latest, and `tuidev latest off` stops it.

**Native sandboxes first, `sbx` for everything else.** Claude Code and Codex each ship a sandbox good enough to run unwrapped, so tuidev turns those on (`sandbox.enabled`, `sandbox_mode = "workspace-write"`) instead of routing every run through a wrapper. Where one falls short, tuidev says so: Codex's `workspace-write` does not block reads, so for credential-sensitive work Codex runs under `sbx`, a thin `sandbox-exec` wrapper that also confines any other command. The two never nest.

**Your editor and session inbox are yours.** VS Code, Cursor, Claude Desktop, Codex App, and Antigravity already do review, debugging, and session inboxes well. tuidev works underneath them without requiring you to adopt its shell or terminal multiplexer. For terminal-native workflows, `shell`, `fleet`, Neovim, and Vim remain available.

**Durability where it matters.** A laptop session survives a reboot because the CLIs and desktop apps save their own state. Durability earns its keep on a machine that has to outlive your laptop lid — an always-on node you reach over Tailscale or SSH, where `server` bundles `remote`, `sandbox`, `tmux`, and `monitoring`.

**Layered and reversible.** Bundles and profiles are shortcuts over packs, and every optional tool is a pack. Config is written as managed blocks or adopted, never clobbered. Every install is recorded, so `tuidev remove` and `tuidev uninstall` remove only what tuidev installed, and migrations repair the past once per machine.

**CLI-agnostic core.** Neither the workstation care layer nor the shell layer depends on any single AI CLI. Agent configs live in opt-in packs (`ai-clis`, `orchestration`), so when a CLI is deprecated or a new desktop app appears, the rest doesn't move.

**Public means generic.** The repo ships best practices only. Hosts, IPs, usernames and hardware stay in gitignored `*.local` files.

## What we take, and what we refuse

From [Omarchy](https://omarchy.org) and [Omacosy](https://github.com/paulsp94/omacosy) we take a small core with explicit packs, one palette applied everywhere (one `palette.toml` renders tmux, Ghostty and Starship: [docs/theming.md](docs/theming.md)), no telemetry, and idempotent installs with a manifest-driven uninstall.

We refuse Omarchy as a product (Hyprland, an Arch desktop and a distro installer are the wrong OS and the wrong layer), desktop-environment experiments (tiling window managers, Super-key remaps, Karabiner as root; the `ui` pack stays Ghostty and Rectangle), and executable theme or plugin systems: code that runs at theme-switch time is a supply-chain surface ([basecamp/omarchy#5946](https://github.com/basecamp/omarchy/discussions/5946)). Themes here are static files that ship with the repo.

## What tuidev will not become

- **A session inbox, terminal, multiplexer, or phone app.** Claude Desktop, Codex App, Antigravity, Herdr App/Core, Ghostty, and tmux do that.
- **An agent, or an installer for one.** Claude Code and Codex update themselves.
- **A hosted service.** No accounts, no server, no telemetry.
- **A forced shell overhaul.** Adopting fan control, audits, or sandboxing never requires replacing your `~/.zshrc`, prompt, or git config.
- **A terminal IDE.** Prebuilt tmux layouts and a heavy Neovim config were once the most expensive thing this repo maintained, and they went unused.
- **A dotfiles dump, a kitchen-sink installer or a showcase of every modern CLI.** Speed comes from a short core and a runtime that knows agent state, not from another `ls` replacement.
- **Agents unsandboxed by default.**
- **In-editor agents (ACP) shipped by default.** You can add them; the repo won't ship them.
- **A team or deployment secret manager.** `secret` is one person's tokens on one machine ([docs/secrets.md](docs/secrets.md#when-to-use-something-else)).
- **Non-FOSS defaults.** Docker Desktop and OrbStack are never installed.
- **Silent third-party install scripts.** Tools outside the package manager print their official install command. On macOS, the installer may offer to bootstrap Homebrew (and Apple's Xcode Command Line Tools) only after showing the exact official command and getting explicit confirmation. tuidev's own `get.sh` and per-bundle scripts (`care.sh`, `guard.sh`, `server.sh`, `shell.sh`) are short enough to read first.
