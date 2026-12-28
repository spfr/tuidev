# Quick start

One path, about ten minutes: install a bundle, inspect running agents, clean up leftovers, audit your machine, and test the sandbox. Remote boxes come next, in [remote.md](remote.md). For all commands and keys, see [CHEATSHEET.md](CHEATSHEET.md).

## 1. Install a bundle

tuidev configures Claude Code and Codex but doesn't install them, since they update themselves. You need `curl` and `tar`; you don't need git. On a fresh Mac without Homebrew or Xcode Command Line Tools, the installer detects what's missing and offers to bootstrap them interactively after asking.

Pick the bundle you need — non-`core` bundles (`care`, `guard`, `server`) never touch your `~/.zshrc`, Starship prompt, git defaults, or login shell:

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

Or run the interactive chooser with `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/get.sh | bash` (append `+` like `1+` to open the toggle wizard over all 13 packs).

It asks once before changing anything; answer `p` to preview every change first. A brief `tuidev check` runs at the end, and `tuidev remove <bundle>` or `tuidev uninstall` removes what was recorded.

## 2. Check your install

If you installed `shell`, reload your shell first (`exec zsh -l`). On a non-`core` bundle, ensure `~/.local/bin` is on your `PATH` (the installer prints the one line if needed), then run:

```bash
tuidev bundles   # list available and active bundles
tuidev check     # health check against only what you installed
```

`tuidev check --fix` repairs what it safely can ([updating.md](updating.md#checking-the-install-tuidev-check)).

## 3. Menu bar and notifications (macOS, `care`)

The `monitoring` pack installs SwiftBar for the menu bar and `terminal-notifier` for clickable notifications:

1. Click the terminal icon in the menu bar. **Settings…** and **Guide** live at the bottom of the menu ([the menu](agent-workflows.md#menu-bar-swiftbar-macos)).
2. Allow notifications from `terminal-notifier` when macOS asks, or in System Settings > Notifications. If none appear, `terminal-notifier -diagnose` says why.

## 4. Inspect running agents and leftovers

```bash
agents              # every CLI and desktop agent session, what it runs, and its ports
agents stale        # processes whose session ended
agents hogs         # what burns memory or CPU
agents why PID      # verdict with evidence: safe to stop, check first, or leave it
agents reap         # stop only what is safe to stop
```

Act on `agents why`'s verdict, not on the flag alone: a stale dev server may still be open in your browser. In Claude Code, cleanup hooks also stop background commands left behind by finished subagents ([cleanup hooks](agent-workflows.md#cleanup-hooks-claude-code)).

## 5. Audit your workstation

```bash
tuidev perf         # Spotlight, Time Machine, limits, git (changes nothing)
tuidev mem          # memory guard and leftover processes
tuidev disk         # tool and agent caches
tuidev spotlight    # macOS Search Privacy exclusions
tuidev tune         # run perf + mem + disk together
```

Add `--fix` to repair interactively, or `--yes` to apply only safe reversible fixes ([performance.md](performance.md#fixes)).

## 6. Test the sandbox and secrets (`guard`)

`--pack ai-clis` turns on each CLI's own sandbox. Claude Code's commands and `Read` tool are denied `~/.ssh`, `~/.aws`, `~/.gnupg`, the Keychain, and the rest of the [credential list](../configs/sandbox/credential-paths.txt). Exported token variables (`GITHUB_TOKEN`, `ANTHROPIC_API_KEY`, and others) are unset in agent commands. Plain `codex`'s `workspace-write` limits writes and network, not reads; on macOS, run Codex under `sbx` when that matters. Never nest `sbx` around a CLI whose native sandbox is on.

```bash
sbx -- cat ~/.ssh/id_ed25519        # denied: Operation not permitted (macOS)
secret run -n MY_API_KEY -- CMD     # pass one token from the OS store to one command
```

Details are in [sandboxing.md](sandboxing.md) and [secrets.md](secrets.md).

## 7. Stay current and leave

```bash
tuidev add guard        # add another bundle or pack later
tuidev remove care      # remove a bundle (keeps shared packs unless --force)
tuidev update           # fetch the latest release, run migrations, refresh configs
tuidev uninstall        # remove what the manifest records (--dry-run previews)
```

Nothing updates unless you ask: `tuidev update --check` previews, `--rollback` goes back one release. When a new release is out, the menu bar and `agents` mention it once (`tuidev latest off` disables the daily check).

## Where next

- [agent-workflows.md](agent-workflows.md): local processes, desktop telemetry, memory guard, fans, reports, notifications.
- [remote.md](remote.md): Tailscale, SSH, mosh, tmux, `agents map`, `ports`, and `forward`.
- [CHEATSHEET.md](CHEATSHEET.md): every command and key binding.
- [profiles.md](profiles.md) and [toolbox.md](toolbox.md): all 4 bundles, 13 packs, and tools.
- [FAQ.md](FAQ.md): when something breaks.
