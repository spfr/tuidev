# Bundles and packs

Give each machine only what it needs: workstation care on a Mac whose shell you already love, security guardrails for Claude Desktop or Codex App, durable headless ergonomics on a Linux box, or a clean shell baseline. A **pack** is one install script in `scripts/install/packs/<name>.sh`; a **bundle** is a standalone, task-focused set of packs over the invisible base runtime.

## Bundles

All four bundles have a dedicated one-line `curl` installer (a copy of `get.sh` with `TUIDEV_DEFAULT_ARGS` set to `--bundle NAME`), published and attested alongside `tuidev.tar.gz`, `tuidev.tar.gz.sha256`, and `get.sh` (7 release assets in total):

| Bundle | Packs | Install |
|--------|-------|---------|
| `care` | `monitoring cooling` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/care.sh \| bash` |
| `guard` | `sandbox secret ai-clis release-age ci` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/guard.sh \| bash` |
| `server` | `remote sandbox tmux monitoring` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/server.sh \| bash` |
| `shell` | `core ui fnm` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/shell.sh \| bash` |

**Non-`core` guarantee.** Bundles without `core` (`care`, `guard`, `server`) never touch `~/.zshrc`, `~/.config/starship.toml`, git defaults, `~/.local/bin/tuidev-sh`, `compaudit`, or `chsh`. They still install the base runtime: `~/.local/bin/tuidev`, `~/.local/bin/notify.sh`, and `~/.config/tuidev/{profile,env,manifest,version}`. If `~/.local/bin` is not yet on your `PATH`, the installer prints the one line to add yourself.

```bash
tuidev install --list-bundles                          # list bundles and packs
tuidev install --bundle care                           # install Mac / workstation care only
tuidev install --bundle guard --bundle care            # repeatable: combine multiple bundles
tuidev install --bundle server --yes                   # non-interactive headless box setup
```

`--bundle NAME` (or `--bundle=NAME`) is repeatable and rejects unknown names before anything runs. Active bundles are recorded as `bundles=` in `~/.config/tuidev/profile` (`version=4`) and `bundle <name>` in `~/.config/tuidev/manifest`.

## Managing bundles and packs

```bash
tuidev bundles                                         # list the 4 bundles and mark active ones
tuidev add guard                                       # add a bundle or pack
tuidev add secret tmux --dry-run                       # preview adding packs
tuidev remove care --dry-run                           # preview removing a bundle or pack
tuidev remove care --yes                               # remove without prompting (keeps shared packs)
tuidev remove care --force                             # remove even packs shared with another active bundle
```

`tuidev add` maps bundle names (`care`, `guard`, `server`, `shell`) to `--bundle NAME` and pack names to `--pack NAME`, forwarding `--dry-run`, `--yes`, `-y`, `--no-check`, and `--without`.

`tuidev remove` runs `scripts/remove.sh`: it removes pack-owned managed blocks, unloads pack-owned jobs and daemons, deletes manifest-recorded helpers, updates `~/.config/tuidev/profile` and `manifest`, and lists Homebrew packages belonging to the removed packs for you to remove by hand. Shared packs still required by another active bundle are kept unless `--force` is passed.

## Interactive chooser and flags

The one-line install (`get.sh`) and bare `tuidev install` lead with the four bundles (`care` is default on macOS, `server` on Linux):

| Choice | Runs |
|--------|------|
| 1) Mac / Workstation care | `--bundle care` |
| 2) Security & sandbox guard | `--bundle guard` |
| 3) Clean shell baseline | `--bundle shell` |
| 4) Always-on / headless server | `--bundle server` |
| 5) Custom | Toggle wizard over all 13 packs |
| 6) Add to current install | Shown when already installed |

Append `+` (`1+`–`4+`) to open the toggle wizard pre-seeded from that bundle. Any pack, including `core`, can be toggled off in the wizard.

To skip the question, put flags after `bash -s --` on the one-liner, or pass them to `tuidev install` (or `./install.sh` in a clone):

```bash
tuidev install --list-packs                            # list bundles and all 13 packs
tuidev install --bundle care --pack sandbox-container  # a bundle plus an extra pack
tuidev install --bundle guard --without ci             # a bundle, opting out of ci
tuidev install --pack secret                           # install secret without core
tuidev docs profiles                                   # read this doc from any terminal
```

With no flags on a terminal, the installer asks the question above (and on an already-installed machine shows your active bundles and packs, what was left out, and offers to add missing packs). With no flags and no terminal, it re-runs the bundles, packs, and exclusions recorded in `~/.config/tuidev/profile`; a new machine gets `care` on macOS and `server` on Linux. Unknown `--bundle`, `--pack`, or `--without` names are rejected before anything runs. Re-running is safe. On an existing install, pending [migrations](updating.md#migrations) run before any pack.

**The v4 profile file** (`~/.config/tuidev/profile`):

```ini
version=4
bundles=care guard
packs=monitoring cooling sandbox secret ai-clis release-age ci
excluded_packs=cooling      # omitted when empty
suggest_key=right           # omitted when unset
installed_at=2026-12-28T00:00:00Z
repo=/path/to/tuidev
```

**The toggle wizard.** Lists all 13 packs with category tag, one-line explanation, and checkmark. A pack already on this machine carries a `[detected]` badge. The prompt takes a number or name to flip a pack (`3 5` or `tmux`), `-NAME` to turn one off, `+NAME` to turn one on, `a` for all, `r` to reset to the preset, `? NAME` for details, Enter to confirm, and `q` to cancel. Unchecking a pack leaves it out of this run; use `tuidev remove` or `tuidev uninstall` to remove an already-installed pack.

**`--without NAME`** leaves any valid pack out of a bundle or run (repeatable; `--without=NAME`, `--bundle=NAME`, and `--pack=NAME` work too). An unknown name is an error. `--pack X --without X` with nothing left stops with `nothing left to install after --without X`. The exclusion is recorded in `excluded_packs=` in `~/.config/tuidev/profile` and stays in force until `--pack NAME` names it again or you re-enable it in the wizard. `tuidev check` and `tuidev update` skip excluded packs (`tuidev check` prints `NAME: excluded on this machine (--without NAME); not checked`).

**`--suggest-key right|tab`** picks the key that accepts zsh's grey inline suggestion (only relevant when `core` is selected): `right` (default: Right-arrow accepts, Tab completes) or `tab` (Tab accepts a suggestion and completes when none shows; Right-arrow still works). `--suggest-key=VALUE` works too. Without the flag, a `core` run at a terminal asks once after confirming what to install. A non-`core` run, `--yes`, `--dry-run`, or non-interactive run never asks. The choice is recorded as `suggest_key=` in `~/.config/tuidev/profile` and exported as `TUIDEV_SUGGEST_KEY` in `~/.config/tuidev/env`.

**What a run ends with.** Packs keep going after a failed step: a pack that warned or failed is reported as finished with warnings, and the run moves on. The summary reads "What happened" (installed, `Already installed — kept`, configs created, updated or kept, backups, and `Packs with warnings`), "What to expect", and "Next (Quick-Start Guide)". A dry run words all of these as a plan ("What would happen (dry run)").

**Prerequisites & package managers.** On macOS, the installer automatically detects Homebrew on disk (`/opt/homebrew/bin` or `/usr/local/bin`) even if your current shell hasn't loaded `brew shellenv` yet. If Homebrew or Xcode Command Line Tools are missing in an interactive terminal, the installer explains what they provide and offers to bootstrap them after explicit confirmation (running the official `brew.sh` installer or Apple's `xcode-select --install`), then loads `brew shellenv` and finishes the install in one pass. In non-interactive or `--dry-run` mode, missing prerequisites are only reported. On Linux, packs use Homebrew when installed, and otherwise `apt-get`, `dnf`, or `pacman` (`scripts/lib/pkg.sh`). System package managers run only as root or through passwordless `sudo`; otherwise the exact command is printed.

## Packs

All 13 packs live in one flat directory: `scripts/install/packs/<name>.sh`. The canonical list is `TUIDEV_VALID_PACKS` in `scripts/lib/profile.sh`. Adding a pack is covered in [engineering.md](engineering.md#the-pack-contract).

| Pack | Tag | Bundles | Installs |
|------|-----|---------|----------|
| `--pack monitoring` | care | `care`, `server` | `bottom` (`btm`, aliased as `top`), `agents` in `~/.local/bin` (modules and theme palettes in `~/.local/lib/tuidev/agents/`), `bin/mcp-lazy`, memory guard (`dev.tuidev.memguard` / `tuidev-memguard.service`), minute sampler (`dev.tuidev.sample` / `tuidev-sample.timer`), keep-awake, thermal pressure, cross-machine `agents map`/`ports`/`forward`, and `~/.config/agents.conf`. On macOS, also SwiftBar (`dev.tuidev.swiftbar`) and `terminal-notifier`. See [agent-workflows.md](agent-workflows.md#local-processes-agents---pack-monitoring). |
| `--pack cooling` | care | `care` | Apple Silicon only. `tuidev-fan` (`lib/fan/tuidev-fan.swift`), built with `swiftc`, runs as the root LaunchDaemon `dev.tuidev.fan` and raises fans with sustained SoC temperature (default 60 °C min to 95 °C max). One `sudo` prompt installs it, and again only when its source changes. `agents cool` switches between `cool`, `auto`, `quiet`, `max`, and `off`. See [agent-workflows.md](agent-workflows.md#fans---pack-cooling). |
| `--pack sandbox` | security | `guard`, `server` | macOS only. `sbx` in `~/.local/bin` and Seatbelt profiles (`strict`, `standard`, `off`) in `~/.config/tuidev/sandbox/`. See [sandboxing.md](sandboxing.md). |
| `--pack secret` | security | `guard` | Standalone `secret` CLI in `~/.local/bin/secret` (OS Keychain, libsecret, or `pass`) without requiring `core`. See [secrets.md](secrets.md). |
| `--pack ai-clis` | security | `guard` | Adopts/upgrades `~/.claude/settings.json` and `~/.codex/config.toml`, turning on Claude Code's and Codex's native sandboxes and git/gh write gates. Does not install the CLIs, which update themselves. See [agent-workflows.md](agent-workflows.md) and [sandboxing.md](sandboxing.md). |
| `--pack release-age` | security | `guard` | Minimum release age (`TUIDEV_RELEASE_AGE_DAYS`, default 3) for npm, bun, and uv outside project lockfiles. Managed blocks in `~/.npmrc`, `~/.bunfig.toml`, and uv's `uv.toml` (`[pip]` only), plus a `shell.d` fragment for `uvx` and `uv tool`. See [sandboxing.md](sandboxing.md#minimum-release-age). |
| `--pack ci` | security | `guard` | `actionlint` (lints GitHub Actions workflows), `zizmor` (audits them for security problems), and `betterleaks` (secret scanner reading `.gitleaks.toml`). Nothing is written to `$HOME`. |
| `--pack sandbox-container` | security | — | Tier 2 container sandboxing: finds a container runtime (Apple `container`, then Podman, then Docker), installs Podman only when none exists, and starts it (`tuidev update` does not start a stopped runtime). See [sandboxing.md](sandboxing.md#tier-2-containers). |
| `--pack remote` | server | `server` | Tailscale (Homebrew cask on macOS; link to official installer on Linux), `mosh`, SSH client config as a managed block (`tuidev-remote`), and sshd hardening snippets (copied only when `/etc/ssh/sshd_config.d` is writable, otherwise printed as `sudo` commands). See [remote.md](remote.md). |
| `--pack tmux` | server | `server` | `tmux`, the `tuidev-tmux` managed block in `~/.config/tmux/tmux.conf`, and TPM (`tmux-resurrect`, `tmux-continuum`). |
| `--pack core` | shell | `shell` | `bat`, `eza`, `fd`, `fzf`, `gh`, `git`, `git-delta`, `jq`, `ripgrep`, `shellcheck`, `starship`, `yq`, `zoxide`, and zsh plugins (`zsh-autosuggestions`, `zsh-completions`, `zsh-syntax-highlighting`). On macOS also installs Ghostty. Installs `secret` idempotently. Writes `~/.zshrc` and `~/.config/starship.toml` managed blocks, secures zsh completion dirs (`compaudit`), installs `~/.local/bin/tuidev-sh`, sets [git defaults](#git-defaults), and offers `chsh` to zsh. See [toolbox.md](toolbox.md). |
| `--pack ui` | shell | `shell` | macOS only. Ghostty config (`tuidev-ghostty` managed block in `~/.config/ghostty/config`) only. For CPU, memory, battery, and thermal readings in the menu bar, use `--pack monitoring`. |
| `--pack fnm` | shell | `shell` | `fnm` (Fast Node Manager): the only way the shipped `.zshrc` puts Node on `PATH`. `tuidev update --packages` keeps each installed Node major on its latest patch ([updating.md](updating.md#node-fnm)). |

What each tool replaces, and why it was picked, is in [toolbox.md](toolbox.md).

## An existing zshrc

This section applies only when `core` is selected (for example `--bundle shell`). Non-`core` bundles never read or write `~/.zshrc`.

The block is appended to the `~/.zshrc` you already have (later runs rewrite it where it stands), and your own lines are never edited. Before it writes, the installer reads your zsh startup files and lists what in them clashes with the block: the file, the line, and which of the two wins. `--dry-run` prints the same list and `tuidev check` prints it again afterwards ([updating.md](updating.md#checking-the-install-tuidev-check)).

It reads `~/.zshenv`, `.zprofile`, `.zshrc` (outside tuidev's markers), and `~/.zshrc.local`, plus one level of plain-path files sourced under your home. Lines between tuidev's markers are never read as yours. It reads them with `awk`: no line of yours is sourced or run, and none is printed. A sourced file whose path below your home contains `secret`, `token`, `credential`, `passw`, `private`, `history`, or `.env`, or lies in `~/.ssh`, `~/.aws`, or `~/.gnupg`, is not opened.

**Later wins.** zsh reads the file top to bottom. Lines above the block lose to it where both set the same thing. Lines below it win, and so does `~/.zshrc.local`, which the block sources last. To keep a line of yours, move it to `~/.zshrc.local`.

| In your files | What happens | To settle it |
|---------------|--------------|--------------|
| A framework: oh-my-zsh, prezto, zinit, antidote, antigen, zplug, znap, zgenom, zim, sheldon | Both run. Above the block, tuidev's prompt, aliases, and keys replace the framework's where they overlap; below it, the framework's replace tuidev's | Nothing has to change. The rows below name what is then done twice |
| A second `compinit` | 20 to 100 ms more per new shell. tuidev's own has to run: it first adds Homebrew's completion directories | Remove yours |
| A prompt set once: `ZSH_THEME=`, `PROMPT=`, `prompt NAME` | Above the block, Starship replaces it. Below it, or in `~/.zshrc.local`, yours shows and Starship still runs | Nothing, or remove it |
| A prompt that redraws itself: powerlevel10k, pure, oh-my-posh, spaceship | It draws again before every command line, so it and Starship fight over the prompt | Keep one. Remove its lines for Starship |
| `starship init` | The block starts Starship once per shell and leaves a start of yours alone | Remove yours, to get the cached start |
| `zoxide init`, `fzf --zsh` or `~/.fzf.zsh`, `fnm env`, oh-my-zsh's `fzf` or `zoxide` in `plugins=(...)` | Set up twice, a few ms each. Above the block, tuidev's zoxide (`z`, `zi`) is the one in use. Below the block, fzf takes Ctrl-R and Tab back | Remove yours |
| `alias cd=…`, `zoxide init … --cmd cd`, or a `cd` function that runs `z`, above the block | **Warnings.** The block removes them: under it `cd` is the shell's own and never jumps | To keep zoxide as `cd`, move the line to `~/.zshrc.local` |
| `zsh-autosuggestions`, `zsh-syntax-highlighting` | Loaded twice: harmless, slower | Remove yours (from `plugins=(...)` too) |
| An alias or function named like one of the block's (`ll`, `gs`, `gl`, `cat`, `ls`, `mkcd`, …), above the block | tuidev's runs. Where the block defines a function, it removes an alias of that name first | Move yours to `~/.zshrc.local` |
| A function named like one of the block's aliases (`gc() { … }`), below the block or in `~/.zshrc.local` | **A warning.** zsh stops reading that file at the line, or the alias keeps running instead | Put `unalias gc 2>/dev/null` above it |
| `bindkey -v`, or a binding for Ctrl-R, Up, Down, or Tab, above the block | The block selects emacs keys and binds those keys again | Move yours to `~/.zshrc.local` |
| `unsetopt` or `setopt NO_…` for an option the block sets, or `HISTFILE=`, above the block | The block sets it again (`HISTFILE` to `~/.zsh_history`). `HISTSIZE` and `SAVEHIST` are raised to 50000 and never lowered | Move yours to `~/.zshrc.local` |
| pyenv, rbenv, nodenv, jenv, asdf, mise, nvm, volta, sdkman, conda, rvm, above the block or in `.zprofile` | The block puts `~/.local/bin`, `~/.cargo/bin`, and Homebrew first on `PATH` | Set it up in `~/.zshrc.local` |
| A top-level `return`, `exit`, or `exec` above the block | The block loads only when zsh gets past that line | Yours to judge |

**The file itself.**

- **A symlink** (stow, a dotfiles repo): the block is written into the file it points at. The link stays a link and the file keeps its mode.
- **Read-only, or a link to a missing file:** tuidev writes nothing and prints `source "…/configs/zsh/.zshrc"` to add yourself.
- **`ZDOTDIR`**: zsh reads `$ZDOTDIR/.zshrc`, not `~/.zshrc`. The block still goes to `~/.zshrc`, and the run ends with `source ~/.zshrc` to add to `$ZDOTDIR/.zshrc`.
- **chezmoi**: run `chezmoi re-add ~/.zshrc` after applying.
- A `~/.zshrc` that changes is copied to `~/.config/tuidev/backups/` first. `--adopt-existing` leaves an existing one untouched.

**`--agent-merge`** is opt-in: writes a prompt to `~/.config/tuidev/handoff/shell-merge-DATE-TIME.md` (mode 600, in a 700 folder) containing only the clash findings (never file contents or values) and prints the command for Claude Code or Codex on your `PATH`.

## Git defaults

When `core` is selected and `git` is installed, the installer sets these global keys, only where unset (including values from `[include]`d files), recording each one so `tuidev uninstall` and `tuidev remove core` can unset exactly what it set:

`init.defaultBranch main`, `column.ui auto`, `branch.sort -committerdate`, `tag.sort version:refname`, `help.autocorrect prompt`, `commit.verbose`, `diff.algorithm histogram`, `diff.colorMoved default`, `diff.renames`, `merge.conflictStyle zdiff3` (git 2.35 or later), `rerere.enabled`, `rebase.autoSquash`, `rebase.autoStash`, `push.autoSetupRemote`, `fetch.prune`, `core.untrackedCache` (faster `status` on a large tree; never `core.fsmonitor`), and, when delta is installed, delta as the pager (`core.pager`, `interactive.diffFilter`) with navigation and line numbers. Delta is **not** set to side-by-side so agent panes stay readable at 80 columns. Toggle per run with `git -c delta.side-by-side=true diff` or `delta -s`.

`push.followTags` and `rebase.updateRefs` are intentionally **not** set.
