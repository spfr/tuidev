# tuidev

**Keep your agent machines cool, safe, and clean.**

Workstation care, security guardrails, headless server ergonomics, and an optional clean shell baseline for machines running Claude Code, Codex, Antigravity, or Cursor. Pick only the bundle you need — non-`core` bundles (`care`, `guard`, `server`) never touch your `~/.zshrc`, Starship prompt, git defaults, `tuidev-sh`, `compaudit`, or login shell. Built on open tools; it adds to them and replaces none.

```bash
# Mac / workstation care: Apple Silicon fans, audits, memory guard, reaper, mcp-lazy
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/care.sh | bash

# Security guardrails: sbx, secret, credential deny-list, release-age, ci
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/guard.sh | bash

# Headless / always-on server: Tailscale, mosh, SSH, sbx, tmux, monitoring
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/server.sh | bash

# Clean shell baseline (opt-in): core CLI tools, Ghostty, zsh, Starship, fnm
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/shell.sh | bash
```

Or run the interactive chooser:

```bash
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/get.sh | bash
```

It asks once before changing anything; answer `p` to preview every change first. Add or remove bundles and packs anytime with `tuidev add <bundle|pack>` and `tuidev remove <bundle|pack>`. `tuidev uninstall` removes everything tuidev recorded.

[![CI](https://github.com/spfr/tuidev/actions/workflows/ci.yml/badge.svg)](https://github.com/spfr/tuidev/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/spfr/tuidev?sort=semver)](https://github.com/spfr/tuidev/releases/latest)
![macOS](https://img.shields.io/badge/macOS-000000?style=flat&logo=apple)
![Linux](https://img.shields.io/badge/Linux-FCC624?style=flat&logo=linux&logoColor=black)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

![A short terminal tour in three scenes. First, the Starship prompt in a repo, ll listing files with a git status column, and git diff through delta. Second, the agents command: a blocked Claude Code session first, a finished Codex session to review, a working one, a polling loop flagged stuck, and a line each for stale processes and hogs. Third, cat reading an SSH key without a sandbox, then sbx refusing the same read and a write to ~/.zshrc with "Operation not permitted" while make test still runs and passes.](docs/assets/tour.gif)

<sub>What to look at: the shell shows the repo's state, `agents` puts the blocked session first, and `sbx` refuses a read of an SSH key.</sub>

## Bundles

Every bundle is a standalone set of packs over an invisible base runtime (`~/.local/bin/tuidev`, `~/.local/bin/notify.sh`, and `~/.config/tuidev/{profile,env,manifest,version}`). All 13 packs live in `scripts/install/packs/<name>.sh`.

| Bundle | Packs | One-line install |
|--------|-------|------------------|
| `care` | `monitoring cooling` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/care.sh \| bash` |
| `guard` | `sandbox secret ai-clis release-age ci` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/guard.sh \| bash` |
| `server` | `remote sandbox tmux monitoring` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/server.sh \| bash` |
| `shell` | `core ui fnm` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/shell.sh \| bash` |

Each release publishes and attests 7 assets: `tuidev.tar.gz`, `tuidev.tar.gz.sha256`, `get.sh`, `care.sh`, `guard.sh`, `server.sh`, and `shell.sh`. Manage what is installed later:

```bash
tuidev bundles                                 # list the 4 bundles and mark active ones
tuidev add guard                               # add a bundle or pack (accepts --dry-run, --yes)
tuidev remove care --dry-run                   # preview removal; keeps shared packs unless --force
tuidev install --list-bundles                  # list bundles and packs
tuidev install --pack sandbox-container        # add any single pack
```

On a fresh Mac, the installer checks for Homebrew and Xcode Command Line Tools upfront and offers to install them interactively after asking, then finishes the install and runs a brief `tuidev check` in one pass. In CI or a container build, pass flags and `--yes`.

What each bundle and pack installs is in [Bundles and packs](docs/profiles.md); the first ten minutes are in the [Quick start](docs/QUICK_START_GUIDE.md).

## What you get

### Workstation care (`--bundle care`)

Whether you live in Claude Desktop, Codex App, Antigravity, Cursor, or a terminal, agents heat up laptops, bloat caches, leak orphaned dev servers, and burn RAM. `--bundle care` installs `monitoring` and `cooling` without touching your shell:

- **Apple Silicon fan control** (`--pack cooling`): a small Swift daemon built from [one readable file](lib/fan/tuidev-fan.swift) that raises fans with sustained SoC temperature before macOS would, and hands them back on any error. [Fans](docs/agent-workflows.md#fans---pack-cooling)
- **Audits with safe fixes**: `tuidev spotlight` (Search Privacy exclusions), `tuidev disk` (tool and agent caches), `tuidev perf` (Spotlight, Time Machine, limits, git), `tuidev mem` (memory guard and leftovers), and `tuidev tune` (all three). `--fix` asks per fix; `--yes` covers only reversible ones. [Performance](docs/performance.md#fixes)
- **Memory guard and orphan/dev-server reaper**: `agents` (`--pack monitoring`) lists each session (including desktop apps) with what it runs, its ports, and what was left behind, giving every flagged process a verdict with evidence (`agents why PID`). `agents reap` stops only what is safe to stop. A memory guard warns on runaway processes and stops one in an agent tree at half the RAM, on macOS and Linux. [What runs](docs/agent-workflows.md#local-processes-agents---pack-monitoring) · [Memory guard](docs/agent-workflows.md#memory-guard-agents-mem)
- **Lazy MCP relays and desktop telemetry**: `agents mcp lazy NAME` keeps idle stdio MCP servers from holding memory until their first tool call (`bin/mcp-lazy`). `agents limits` shows CLI usage limits, and `agents report` shows CPU by project/job and tokens at API list prices. On macOS, a SwiftBar menu puts it all in the menu bar. [Tokens](docs/agent-workflows.md#tokens-and-denials) · [Menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)

<img src="docs/assets/cleanup.gif" width="800" alt="Three commands in a terminal. agents says who needs you; under the Claude Code session in api, a polling loop has waited 5h10m and is flagged stuck, safe to stop. agents why 2120 explains it: verdict, safe to stop, because what it waits for already finished ([exited with code 0], 5h0m ago), with high confidence; the evidence is its owner, its age, the file it watches, that file's last line and how long it has been quiet, then how to look and how to stop it. agents report opens with its top insights (Explore subagents left 3 polling loops running for 7.7 hours; api's CPU is up 147 percent on the day before, mostly its build; myapp's tests ran 4 duplicates), then shows the CPU-hours of agent work in the last 24 hours by job, with tests first, by project and session, the busiest hours, the tokens (17.6M, 94% cache hits, 2% polling), one denial, and the cleanups by reason.">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/menu-dark.webp">
  <img src="docs/assets/menu-light.webp" width="800" alt="The agents menu open under its menu-bar item, which shows a red alert with 1 and a blue check with 1 for what needs you, and a cup for keep-awake. Needs you (1): a Claude Code session in api, permission, 6 minutes. To review (1): a Codex session in web, done 12 minutes. Running (3): myapp with its tests at 3m12s, 2.2 cores and 1.8G; a polling loop in api stuck for 5h10m, safe to stop; pnpm dev in web running 45 minutes, check first. Then one row each: Claude&apos;s weekly limit as a gauge at 83% with a marker for the time gone and +2 more windows; Today, 3.4 h blocked, 17.4 CPU-hours, tests 46%; Stale (2), server-memory and vite; Hogs (1); Awake, while agents run; CPU 27%, memory 59%, thermal nominal; Open agents watch; Refresh. The stuck loop&apos;s submenu is open: its command, Jump to session, then safe to stop, what it waits for already finished ([exited with code 0], 5h0m ago), its owner, how long it has waited, the file it watches and that file&apos;s last line, then Stop command…, Copy details, Show session, Peek and Details.">
</picture>

### Security guardrails (`--bundle guard`)

`--bundle guard` installs `sandbox`, `secret`, `ai-clis`, `release-age`, and `ci` — with zero changes to your shell:

- **Native sandboxes and `sbx`**: `--pack ai-clis` turns on Claude Code's and Codex's own sandbox settings and gates git and gh writes behind a prompt. Claude Code's commands and `Read` tool are denied `~/.ssh`, `~/.aws`, and the rest of one [credential deny-list](configs/sandbox/credential-paths.txt): CLI tokens, shell history, and browser profiles. Exported publish, cloud, and model-provider tokens (`GITHUB_TOKEN`, `AWS_SECRET_ACCESS_KEY`, `ANTHROPIC_API_KEY`, and others) are unset in agent commands. Plain Codex's `workspace-write` limits writes and network but not reads; run it under `sbx` (macOS Seatbelt) for the same protection. [Sandboxing](docs/sandboxing.md)
- **OS-keychain secrets**: `--pack secret` puts `secret` in `~/.local/bin/secret` without needing `core`. Keep API tokens in your Keychain, libsecret, or `pass`, and hand one to a single command with `secret run -n NAME -- CMD`. [Secrets](docs/secrets.md#what-an-agent-can-reach)
- **Supply-chain and CI checks**: `--pack release-age` makes npm, bun, and uv outside project lockfiles wait 3 days before installing a newly published version. `--pack ci` installs `actionlint`, `zizmor`, and `betterleaks`.
- **Optional container sandbox**: add `--pack sandbox-container` for Tier 2 container isolation (Apple `container` on macOS 26+, else podman or docker; never Docker Desktop or OrbStack).

<img src="docs/assets/clips/keys.gif" width="800" alt="Three commands in a terminal, captioned: Agents run your tests, never read your keys. Under sbx, cat of the demo ssh key fails with Operation not permitted; sbx -- make test still runs and 12 tests pass; secret scan names a DEMO_TOKEN exported on line 3 of ~/.zshrc without printing its value, and says secret import --remove moves it into the store.">

### Headless servers (`--bundle server`)

`--bundle server` bundles `remote`, `sandbox`, `tmux`, and `monitoring` for Tailscale boxes, VMs, and remote dev machines over plain SSH:

- **Tailscale, mosh, SSH**: installs Tailscale, mosh (plus Eternal Terminal docs), SSH client config with fast dead-link recovery, and sshd hardening snippets. [Remote and mobile](docs/remote.md)
- **Durable sessions**: `tmux` keeps work alive across laptop lid closes.
- **Cross-machine visibility**: `agents map` lists what runs where across machines configured in `AGENTS_REMOTE_HOSTS`, and `agents ports` / `agents forward` open previews over on-demand SSH tunnels with nothing listening publicly. [Remote and mobile](docs/remote.md#remote-hosts-ports-and-forwards)

### Clean shell baseline (`--bundle shell`)

`--bundle shell` installs `core`, `ui`, and `fnm`:

- **Modern CLI tools and zsh**: `rg`, `fd`, `bat`, `eza`, `zoxide`, `fzf`, `delta`, `gh`, `jq`, zsh with autosuggestions, and a Starship prompt showing repo state and runtime version pins. An agent's `cat`, `ls`, and `top` stay the real commands. [Toolbox](docs/toolbox.md)
- **Ghostty config**: `--pack ui` installs Ghostty config (`tuidev-ghostty` managed block) in one matching palette. [Theming](docs/theming.md)
- **Node version management**: `--pack fnm` installs `fnm` cleanly without touching existing projects.

<img src="docs/assets/cli.gif" width="800" alt="The shipped zsh in a repo under the Starship prompt. z ap jumps to ~/api; lt draws the repo as a tree with file icons; cat src/routes.py shows the file through bat with syntax highlighting and git change marks; Ctrl-T opens fzf, and typing cach narrows the files to src/cache.py with a highlighted preview; rg cache src searches the repo; git diff renders through delta.">

### Install, update, and remove cleanly

Every install is recorded, and `tuidev remove` or `tuidev uninstall` removes only what it recorded. `tuidev update` fetches the latest release and keeps your edits; `tuidev update --rollback` goes back to the release before. `tuidev check` probes only the bundles and packs you installed (never nagging about shell configs on a non-`core` machine), and `tuidev check --fix` repairs what it safely can. Nothing updates itself, and tuidev sends no telemetry: its only request of its own is a daily check for the latest release tag, which `tuidev latest off` stops. [Updating](docs/updating.md)

<img src="docs/assets/clips/install.gif" width="800" alt="The one-line install in a terminal, captioned: You see every change before it is made. curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/get.sh | bash downloads and unpacks the release, shows the interactive bundle menu (Mac / Workstation care, Security & sandbox guard, Clean shell baseline, Always-on / headless server, Custom), opens the toggle wizard with 1+ and adds secret alongside monitoring and cooling, then previews every change with p (--dry-run) and asks again before writing anything.">

<details>
<summary>Or hand it to your agent</summary>

Paste this into Claude Code or Codex. It drives the same installer, shows you the plan and waits for your yes:

```text
Set up tuidev (https://github.com/spfr/tuidev) on this machine.

1. Download https://github.com/spfr/tuidev/releases/latest/download/get.sh and run
   `bash get.sh --fetch`. It prints the directory the release is in. Read README.md and AGENTS.md there.
2. Tell me the OS, and which bundle fits: `--bundle care` (Mac/workstation care, untouched shell),
   `--bundle guard` (security guardrails, untouched shell), `--bundle server` (headless/SSH box),
   or `--bundle shell` (Ghostty, zsh, Starship, fnm). Recommend one and ask me once.
3. Run `<that directory>/install.sh <my choice> --dry-run < /dev/null` and summarise what it
   would install and which files in my home it would change. Wait for my yes.
4. Run the same command without `--dry-run`. Use only install.sh: no edits to my dotfiles by
   hand. If it needs sudo, a password, or a path your sandbox denies, stop and give me the
   exact command to run myself.
5. Run `~/.local/bin/tuidev check` and `~/.local/bin/tuidev perf` (this shell may not have
   ~/.local/bin on PATH yet), and report what failed or warned, with the fix each one prints. Change nothing else. Remind me that `tuidev remove <bundle>` or `tuidev uninstall` undoes it.
```

</details>

## What it changes on your machine

Every install places `~/.local/bin/tuidev`, `~/.local/bin/notify.sh`, and state in `~/.config/tuidev/{profile,env,manifest,version}`. Beyond that, only what your bundle or pack includes:

- **Non-`core` bundles (`care`, `guard`, `server`)** never touch `~/.zshrc`, `~/.config/starship.toml`, git defaults, `~/.local/bin/tuidev-sh`, `compaudit`, or `chsh`.
- **With `shell` (`core`, `ui`, `fnm`):** `~/.zshrc`, `~/.config/starship.toml`, and, on a Mac, `~/.config/ghostty/config` get `# >>> tuidev managed (...) >>>` blocks. Everything outside the markers is yours, and before it writes `~/.zshrc` the installer lists what clashes with its block and which wins ([docs/profiles.md](docs/profiles.md#an-existing-zshrc)). Global git config gets defaults only while unset (each recorded for uninstall: [the list](docs/profiles.md#git-defaults)). Your login shell becomes zsh via `chsh` at a terminal, with your previous shell recorded so `tuidev uninstall` prints how to restore it.
- **Pack configs:** packs with their own config (SSH, tmux, release-age) add managed blocks the same way ([docs/profiles.md](docs/profiles.md#packs)). AI CLI settings (`~/.claude/settings.json`, `~/.codex/config.toml`) are placed only where absent or unmodified; an edited `~/.claude/settings.json` gets new shipped settings merged in, and your values win ([docs/updating.md](docs/updating.md#shipped-configs-you-may-have-edited)).
- Anything tuidev replaces is backed up to `~/.config/tuidev/backups/` first.
- `~/.config/tuidev/manifest` records what was installed. `tuidev remove` and `tuidev uninstall` remove only those records: a `ripgrep` you already had survives, and so do CLI logins and session state.
- What runs in the background is listed with its trigger and its off switch in [docs/performance.md](docs/performance.md#what-tuidev-runs-in-the-background).

## Who it's for

**For you if** you run coding agents (in Claude Desktop, Codex App, Antigravity, Cursor, or a terminal) on a Mac or an always-on Linux box, and want workstation care, security guardrails, headless server ergonomics, and a setup you can add piece by piece, preview, and remove cleanly.

**Not for you if** you want a session inbox, terminal multiplexer UI, phone app, terminal IDE, personal dotfiles dump, agents running unsandboxed by default, Docker Desktop or OrbStack (never installed), or third-party installers piped into a shell for you. The reasoning is in [VISION.md](VISION.md).

## Everyday commands

```bash
tuidev                                   # the palette: everything, searchable
tuidev bundles | add NAME | remove NAME  # list, add, or remove bundles and packs
tuidev perf | mem | disk | spotlight | tune  # workstation audits (add --fix to repair)
agents [why PID | report | map | ports]  # sessions, verdicts, CPU, tokens, ports (--pack monitoring)
agents cool [cool|auto|quiet|max|off]    # Apple Silicon fan curve (--pack cooling)
secret run -n NAME -- CMD                # a token from the OS store, in one command's environment
sbx -- CMD                               # any command under the strict Seatbelt profile (macOS)
tuidev check | update | uninstall        # health check; the latest release; remove what was installed
```

Every command and key binding is in [docs/CHEATSHEET.md](docs/CHEATSHEET.md).

## Documentation

| Doc | Covers |
|-----|--------|
| [Quick start](docs/QUICK_START_GUIDE.md) | One path, about ten minutes: install a bundle, check agents, review leftovers, test the sandbox |
| [Cheatsheet](docs/CHEATSHEET.md) | Every command and key binding: `tuidev`, `agents`, remote hosts, tmux, the shell, `sbx`, `secret` |
| [FAQ](docs/FAQ.md) | How tuidev fits alongside desktop agent apps and the CLIs' own features, then troubleshooting |
| [Bundles and packs](docs/profiles.md) | The 4 bundles and all 13 packs |
| [Toolbox](docs/toolbox.md) | Every tool: what it replaces, why, who uses it, and how agents come to use the right one |
| [Performance](docs/performance.md) | What macOS and Linux do behind your agents, measured, and what to change; Spotlight and disk audits; background jobs |
| [Sandboxing](docs/sandboxing.md) | Native CLI sandboxes, `sbx`, Seatbelt profiles, credential deny list |
| [Secrets](docs/secrets.md) | API tokens in the Keychain, libsecret or `pass` with `secret`, not in dotfiles; what agents can reach |
| [Agent workflows](docs/agent-workflows.md) | Local processes, desktop telemetry, cleanup, the memory guard, fans, history and reports, hooks, notifications, settings |
| [Remote and mobile](docs/remote.md) | Tailscale, SSH, mosh, always-on nodes, `agents map`, `ports`/`forward`, iOS SSH clients |
| [Theming](docs/theming.md) | Palette contract and `theme.sh` (tmux, Ghostty, Starship, fzf + glow) |
| [Updating](docs/updating.md) | Updates, migrations, the install manifest, `tuidev remove`, uninstall |
| [Engineering](docs/engineering.md) | Architecture, shared libs, pack contract, verification, screenshots |
| [Roadmap](docs/roadmap.md) | What is done, what is next, what is not planned, and the watch-list |
| [VISION.md](VISION.md) | Why tuidev exists, its principles, and what it will not become |
| [AGENTS.md](AGENTS.md) / [CLAUDE.md](CLAUDE.md) | Instructions for AI agents working on this repo |
| [AGENTS template](templates/AGENTS_TEMPLATE.md) | Starter `AGENTS.md` for your own projects |
| [Migrations](scripts/migrations/README.md) | Script-level contract for one-shot migrations |
| [Screenshot tapes](docs/assets/tapes/README.md) | Demo fixtures, VHS tapes, and the menu renderer behind the README images |
| [CONTRIBUTING.md](CONTRIBUTING.md) / [SECURITY.md](SECURITY.md) / [Code of Conduct](CODE_OF_CONDUCT.md) | Contributing and reporting |
| [CHANGELOG.md](CHANGELOG.md) | Release history |

## Contributing

Issues and PRs are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and [VISION.md](VISION.md) first, and run `make ci-test` before you push.

## License

[MIT](LICENSE). Sponsored by [SpiceFactory](https://spfr.co).
