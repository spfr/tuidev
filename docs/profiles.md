# Profiles and packs

Give each machine only what it needs: workstation care on a Mac whose shell you already love, security guardrails for Claude Desktop or Codex App, durable headless ergonomics on a Linux box, or a full terminal stack. A **pack** is one install script; a **bundle** is a standalone, task-focused set of packs; a **profile** is a traditional shell-first preset. All three compose cleanly over the same pack scripts.

## Bundles

The four primary bundles each have a dedicated one-line `curl` installer (a copy of `get.sh` with `TUIDEV_DEFAULT_ARGS` set to `--bundle NAME`), published and attested alongside `get.sh`. `fleet` is opt-in and uses `get.sh` or `tuidev add`:

| Bundle | Packs | Install |
|--------|-------|---------|
| `care` | `monitoring cooling` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/care.sh \| bash` |
| `guard` | `sandbox secret ai-clis release-age ci` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/guard.sh \| bash` |
| `server` | `remote sandbox tmux monitoring` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/server.sh \| bash` |
| `shell` | `core ui` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/shell.sh \| bash` |
| `fleet` (opt-in) | `monitoring herdr herdr-core orchestration` | `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/get.sh \| bash -s -- --bundle fleet` |

**Standalone non-`core` guarantee.** Non-`shell` bundles (`care`, `guard`, `server`, `fleet`) never touch `~/.zshrc`, `~/.config/starship.toml`, git defaults, `~/.local/bin/tuidev-sh`, `compaudit`, or `chsh`. They still install the invisible base runtime: `~/.local/bin/tuidev`, `~/.local/bin/notify.sh`, and `~/.config/tuidev/{profile,env,manifest,version}`. If `~/.local/bin` is not yet on your `PATH`, the installer prints the one line to add yourself.

```bash
tuidev install --list-bundles                          # list bundles, profiles, and packs
tuidev install --bundle care                           # install Mac / workstation care only
tuidev install --bundle guard --bundle care            # repeatable: combine multiple bundles
tuidev install --bundle server --yes                   # non-interactive headless box setup
```

`--bundle NAME` (or `--bundle=NAME`) is repeatable and rejects unknown names before anything runs. Active bundles are recorded as `bundles=` in `~/.config/tuidev/profile` and `bundle <name>` in `~/.config/tuidev/manifest`.

## Managing bundles and packs

```bash
tuidev bundles                                         # list available bundles and mark active ones
tuidev add guard                                       # add a bundle or pack (translates built-in/optional flags)
tuidev add secret tmux --dry-run                       # preview adding packs
tuidev remove care --dry-run                           # preview removing a bundle or pack
tuidev remove care --yes                               # remove without prompting (keeps shared packs)
tuidev remove care --force                             # remove even packs shared with another active bundle
```

`tuidev add` translates bundle names to `--bundle NAME`, built-in pack names (`core`, `remote`, `sandbox`, `ui`, `extras`) to `--NAME`, and other names to `--pack NAME`, forwarding `--dry-run`, `--yes`, `-y`, `--no-check`, and `--without`.

`tuidev remove` runs `scripts/remove.sh`: it removes pack-owned managed blocks, unloads pack-owned jobs and daemons, deletes manifest-recorded helpers, updates `~/.config/tuidev/profile` and `manifest`, and lists Homebrew packages belonging to the removed packs for you to remove by hand. Shared packs still required by another active bundle are kept unless `--force` is passed.

## Interactive chooser and flags

The one-line install (`get.sh`) and bare `tuidev install` lead with the clean bundles (`care` is default on macOS, `server` on Linux):

| Choice | Runs |
|--------|------|
| 1) Mac / Workstation care | `--bundle care` |
| 2) Security & sandbox guard | `--bundle guard` |
| 3) Modern shell + desktop | `--bundle shell` |
| 4) Always-on / headless server | `--bundle server` |
| 5) Full workstation | `--profile full` |
| 6) Custom | Toggle bundles & packs wizard |
| 7) Add packs or bundles to current install | Shown when already installed |

Append `+` (`1+`–`5+`) to open the toggle wizard pre-seeded from that choice. When the base is a non-`core` bundle, `core` can be toggled off in the wizard.

To skip the question, put flags after `bash -s --` on the one-liner, or pass them to `tuidev install` (or `./install.sh` in a clone):

```bash
tuidev install --list-packs                            # list bundles, profiles, and packs
tuidev install --profile full                          # complete setup in one pass
tuidev install --profile full --without herdr          # complete setup, opting out of Herdr
tuidev install --profile desktop --pack ai-clis        # a profile plus an optional pack
tuidev install --core --sandbox --pack herdr           # no profile: built-in packs by flag
tuidev install --pack secret                           # install secret without core
tuidev docs profiles                                   # read this doc from any terminal
```

With no flags on a terminal, the installer asks the question above (and on an already-installed machine shows your active profile, what it left out, and offers to add missing optional packs). With no flags and no terminal, it re-runs the profile and exclusions this machine recorded; a new machine gets the default, `desktop` on macOS and `minimal` on Linux. Unknown `--pack` or `--without` names are rejected before anything runs. Re-running is safe. On an existing install, pending [migrations](updating.md#migrations) run before any pack. Every run is merged into `~/.config/tuidev/profile`, so a later `--pack` run keeps what you picked before.

**The toggle wizard.** It lists every pack with its category tag, a one-line explanation and a checkmark (`core` is shown as always on). A pack already on this machine, installed by tuidev or by you, carries a `[detected]` badge. The prompt takes a number or a name to flip a pack (`3 5` or `herdr`), `-NAME` to turn one off, `+NAME` to turn one on, `a` for all, `r` to reset to the preset, `? NAME` for a pack's details, Enter to confirm and `q` to cancel. Unchecking a pack leaves it out of this run; it does not uninstall one that is already installed (`tuidev uninstall` does).

**`--without NAME`** leaves a pack out of a profile (repeatable; `--without=NAME`, `--profile=NAME` and `--pack=NAME` work too). `core` cannot be excluded, and an unknown name is an error. `--pack X --without X` with nothing else left to install stops with `nothing left to install after --without X`. The exclusion is recorded as `excluded_packs=` in `~/.config/tuidev/profile` and stays in force on later runs of the same profile, including a run with no flags, until `--pack NAME` (or the built-in flag, such as `--ui` or `--remote`) names the pack again or you check it in the wizard. A `--without` for a pack the run does not select (`--pack nvim --without tmux`) leaves nothing out and is not recorded. It does not carry over to a different profile: switching profiles keeps only the exclusions of packs the new profile has, and those that keep a pack the record still lists out of `tuidev check` and `tuidev update`. `tuidev check` and `tuidev update` skip an excluded pack (`tuidev check` prints `NAME: excluded on this machine (--without NAME); not checked`), so neither nags about it.

**`--suggest-key right|tab`** picks the key that accepts zsh's grey inline suggestion: `right` (the default: Right-arrow accepts, Tab completes) or `tab` (Tab accepts a suggestion and completes when none shows; Right-arrow still works). `--suggest-key=VALUE` works too, and any other value is an error. Without the flag, a run at a terminal asks once, after you have confirmed what to install: `[1] Right arrow` (Enter) or `[2] Tab`. A run with no terminal, `--yes` or `--dry-run` never asks, and uses the recorded key or `right`. The choice is recorded as `suggest_key=` in `~/.config/tuidev/profile` and exported as `TUIDEV_SUGGEST_KEY` in `~/.config/tuidev/env`; later runs, a profile switch and `tuidev update` keep it. `tuidev install --suggest-key tab` on its own changes only that: it re-runs what this machine recorded without asking what to install. The Quick-Start at the end of every run names the active key. What the key does in the shell is in the [cheatsheet](CHEATSHEET.md#shell).

**What a run ends with.** Packs keep going after a failed step: a pack that warned or failed is reported as finished with warnings, and the run moves on to the next one. `monitoring` runs before `herdr-core`, whatever the order of the flags. The summary then reads "What happened" (installed, `Already installed — kept` for tools and apps that were there before, configs created, updated or kept, backups, and a `Packs with warnings` row naming the packs to look at) and "What to expect", and ends with "Next (Quick-Start Guide)". A dry run words all of these as a plan ("What would happen (dry run)").

**Prerequisites & package managers.** On macOS, the installer automatically detects Homebrew on disk (`/opt/homebrew/bin` or `/usr/local/bin`) even if your current shell hasn't loaded `brew shellenv` yet. If Homebrew or Xcode Command Line Tools are missing in an interactive terminal, the installer explains what they provide and offers to bootstrap them after explicit confirmation (running the official `brew.sh` installer or Apple's `xcode-select --install`), then loads `brew shellenv` and finishes the install in one pass. In non-interactive or `--dry-run` mode, missing prerequisites are only reported. On Linux, packs use Homebrew when it is installed, and otherwise `apt-get`, `dnf` or `pacman`, in that order (`scripts/lib/pkg.sh`). System package managers run only as root or through passwordless `sudo`. Otherwise the exact command is printed. A tool the distro doesn't package is skipped with a link to its upstream installer.

## Profiles

| Profile   | Equivalent to                              | For |
|-----------|---------------------------------------------|-----|
| `minimal` | `--core`                                    | Servers, VMs, CI runners, anyone who wants only the terminal layer |
| `desktop` | `--core --ui --sandbox`                     | A Mac with a display, without the agent packs (add `--pack ai-clis` for sandboxed agents) |
| `remote`  | `--core --remote --sandbox --pack tmux`     | A headless machine or Tailscale node you SSH into |
| `full`    | `--core --ui --sandbox --remote --extras --pack ai-clis --pack orchestration --pack monitoring --pack cooling --pack herdr --pack herdr-core --pack tmux --pack nvim --pack vim --pack hunk --pack fnm --pack release-age --pack ci --pack sandbox-container` | The complete agent workstation on a Mac, in one command: every pack tuidev ships |

| Component | minimal | desktop | remote | full |
|-----------|:-------:|:-------:|:------:|:----:|
| Shell, prompt, CLI tools (core) | ✓ | ✓ | ✓ | ✓ |
| Ghostty config, Rectangle (ui) | | ✓ | | ✓ |
| `sbx` + Seatbelt profiles (sandbox, macOS) | | ✓ | ✓ | ✓ |
| lazygit, uv, atuin and the other extras (`--extras`) | | | | ✓ |
| Tailscale, mosh, SSH client and sshd config (remote) | | | ✓ | ✓ |
| tmux, the `tuidev-tmux` block, TPM (`--pack tmux`) | | | ✓ | ✓ |
| fnm + latest LTS Node (`--pack fnm`) | | | | ✓ |
| Claude Code and Codex settings, tiered subagents (`ai-clis`, `orchestration`) | | | | ✓ |
| `agents`, its menu bar, cooling fans, Herdr (`monitoring`, `cooling`, `herdr`) | | | | ✓ |
| A 3-day minimum release age for npm, bun and uv (`release-age`) | | | | ✓ |
| `actionlint`, `zizmor`, `betterleaks` (`ci`) | | | | ✓ |
| Neovim, LazyVim config (`--pack nvim`) | | | | ✓ |
| Vim, zero-plugin vimrc (`--pack vim`) | | | | ✓ |
| Herdr phone app daemon (`--pack herdr-core`) | | | | ✓ |
| hunk diff viewer (`--pack hunk`) | | | | ✓ |
| Container sandbox (`--pack sandbox-container`) | | | | ✓ |
| Optional packs (`--pack NAME`) | + | + | + | + |

Neither `desktop` nor `minimal` installs tmux or Neovim by default — add `--pack tmux` and/or `--pack nvim` yourself. An existing install that already had them keeps them: see [updating.md](updating.md#migrations) for the migration that carries them into your profile. A `full` install gets the packs a later release adds to `full` on its next `tuidev update`, except those you left out with `--without` ([updating.md](updating.md#checking-the-install-tuidev-check)).

## Built-in packs

What each tool replaces, and why it was picked, is in [toolbox.md](toolbox.md).

**`--core`** (`scripts/install/core.sh`)
: `bat`, `eza`, `fd`, `fzf`, `gh`, `git`, `git-delta`, `jq`, `ripgrep`, `shellcheck`, `starship`, `yq`, `zoxide`, and the zsh plugins `zsh-autosuggestions`, `zsh-completions` and `zsh-syntax-highlighting`. On macOS it also installs the Ghostty app. It also puts `secret` in `~/.local/bin`, which keeps API tokens in the Keychain, libsecret or `pass` instead of dotfiles ([secrets.md](secrets.md)). The installer then writes the managed blocks for `~/.zshrc` and `~/.config/starship.toml`, secures the zsh completion dirs `compaudit` reports (compinit skips those; group and other write come off yours, and off root's only through a `sudo` that can ask at a terminal or needs no password, else a to-do names the command; another user's are never changed, only noted; [updating.md](updating.md#checking-the-install-tuidev-check)), and sets [git defaults](#git-defaults).

**`--ui`** (macOS only)
: The Ghostty config (as a managed block), and the Rectangle cask. The block binds no global key and no key that types another program's prefix: Ghostty's quick terminal is yours to bind, and `Cmd+P` for the palette comes with `--pack herdr`. Menu-bar items are hidden natively in System Settings. For CPU, memory, battery and thermal readings in the menu bar, add `--pack monitoring` (its SwiftBar menu replaces a stats app). The hotkeys are in the [cheatsheet](CHEATSHEET.md#macos-hotkeys-desktop-profile).

**`--sandbox`** (macOS only)
: `sbx` in `~/.local/bin` and the Seatbelt profiles in `~/.config/tuidev/sandbox/`. See [sandboxing.md](sandboxing.md).

**`--remote`**
: Tailscale (a Homebrew cask on macOS; on Linux, a link to the official installer), mosh, the SSH client config as a managed block, and sshd hardening snippets (these are copied only when `/etc/ssh/sshd_config.d` is writable, and otherwise printed as `sudo` commands). See [remote.md](remote.md).

**`--extras`**
: `atuin`, `broot`, `dust`, `glow`, `hyperfine`, `lazygit`, `procs`, `tealdeer`, `tokei`, `uv` (Python versions, venvs and tools), `xh` (HTTP client). Every one is optional: whatever the package manager lacks is skipped.

## Optional packs

| Pack | Installs |
|------|----------|
| `--pack secret` | Standalone `secret` CLI in `~/.local/bin/secret` (OS keychain, libsecret, or `pass`) without requiring `core`. Included in `--bundle guard` and `--profile full`; `core` also installs it idempotently. See [secrets.md](secrets.md). |
| `--pack ai-clis` | Adopts/upgrades `~/.claude/settings.json` and `~/.codex/config.toml`, which turn on Claude Code's and Codex's native sandboxes. Does not install the CLIs, which update themselves. See [agent-workflows.md](agent-workflows.md) and [sandboxing.md](sandboxing.md). |
| `--pack orchestration` | The multi-agent policy for Claude Code and Codex: a rule file in `~/.claude/rules/`, a managed block in `~/.codex/AGENTS.md`, tiered subagents, and the `delegation` skill. Pair it with `ai-clis`, which holds the git and gh write gates. Also runs on its own, without the rest of tuidev. See [orchestration.md](orchestration.md). |
| `--pack nvim` | `neovim` (on Linux, when the package is missing or older than 0.11.2, the upstream release is unpacked into `~/.local/share/tuidev/nvim` and linked as `~/.local/bin/nvim`, sha256 checked; a newer nvim of yours is left alone; `tuidev update` does not move it, and the tree counts as installed whatever comes first on `PATH`), and the LazyVim config in `configs/nvim/`, deployed file by file with `--upgrade-shipped`, only while tuidev owns the tree. See [nvim.md](nvim.md). |
| `--pack vim` | `vim` (on macOS the system Vim is used), and a zero-plugin vimrc deployed as `~/.vim/vimrc` with `--upgrade-shipped`. A `~/.vimrc` of your own wins. The light alternative to `nvim` for servers and small boxes. See [vim.md](vim.md). |
| `--pack tmux` | `tmux`, the `tuidev-tmux` managed block in `~/.config/tmux/tmux.conf`, and TPM (tmux-resurrect, tmux-continuum). Included by the `remote` profile. |
| `--pack herdr` | [Herdr](https://herdr.dev/), an agent-aware runtime for fleet attention: its release binary in `~/.local/bin/herdr` (macOS and Linux), checked against the sha256 its GitHub release lists, so `herdr update --handoff` can upgrade a running server without stopping its panes. `TUIDEV_HERDR_VERSION` pins a release. A herdr installed another way (mise, Nix) is left alone. Adopts a Tokyo Night `~/.config/herdr/config.toml`, and links the `tuidev.link` plugin (in `~/.local/lib/tuidev/herdr-plugins/`): a Ctrl-click on a `localhost` or file link in a pane of another machine opens on the machine you sit at, and the map and ports popups on prefix+m and prefix+shift+o ([remote.md](remote.md#remote-feels-local-ports-links-and-files); needs `--pack monitoring`). Where tuidev manages the Ghostty config (the ui pack), it also binds `Cmd+P` to the palette, in a managed block of its own ([how to turn it off](agent-workflows.md#herdr-which-agent-needs-you---pack-herdr)). |
| `--pack herdr-core` | Your agents on your phone, through [herdr-core](https://herdr.dev/core/) and Herdr's phone app. A job runs `agents hc up -q` at login and every 5 minutes, so herdr-core is started again if it stops: on macOS a LaunchAgent (`dev.tuidev.hc`) that starts it in your desktop login, so the core the phone finds can reach the Keychain; on Linux a systemd user timer (`tuidev-hc.timer`), for an always-on box, with the `loginctl enable-linger` command printed when lingering is off. It also installs a `shell.d` fragment (`hc-auto.zsh`) that hosts a `claude` or `codex` typed in a Herdr pane in herdr-core by itself once you opt in with `AGENTS_HC_AUTO=1` (it defines nothing until then). Pair it with `--pack monitoring`, which brings `agents hc run CMD`. With no herdr-core installed, the pack installs the latest release from `releases.herdr.dev` the way herdr-core's own installer does, without piping that script into a shell: the archive is checked against the sha256 in the release manifest, and on macOS the app bundle must pass `codesign` for Herdr's signing identity before it installs itself (`~/.local/bin/herdr-core` links into `~/.local/share/herdr-core`); on Linux the binary is copied to `~/.local/bin/herdr-core`. An `hc` link is added where no `hc` exists. Installing starts no core (the job does). A herdr-core already there (Herdr's installer or app, a package manager) is left alone, and a re-run downloads nothing; `tuidev update --packages` runs `herdr-core update` for a release one in `~/.local/bin`, the pack's or Herdr's installer's ([updating.md](updating.md#herdr-core)). See [remote.md](remote.md#herdrs-phone-app-agents-hc). |
| `--pack sandbox-container` | Tier 2 sandboxing: finds a container runtime (Apple `container`, then Podman, then Docker), installs Podman only when none exists, and starts it. `tuidev update` re-runs the pack without starting it, so a runtime you stopped stays stopped. Included in `full`. See [sandboxing.md](sandboxing.md#tier-2-containers). |
| `--pack fnm` | fnm (Fast Node Manager): the only way the shipped `.zshrc` puts Node on `PATH`. `tuidev update --packages` keeps each installed Node major on its latest patch ([updating.md](updating.md#node-fnm)). |
| `--pack hunk` | [hunk](https://hunk.dev), a review-first diff viewer for agent-written changesets (`hunk diff --watch`, `hunk show`). Homebrew; on Linux without it (or when it fails) the upstream release is unpacked into `~/.local/share/tuidev/hunk` and linked as `~/.local/bin/hunk`, sha256 checked; a `hunk` already on PATH, or that link wherever `PATH` puts it, is left alone. Included in `full`. Nothing else is written to `$HOME`: to page git through it, run `git config --global core.pager "hunk pager"`. |
| `--pack ci` | `actionlint` (lints GitHub Actions workflows), `zizmor` (audits them for security problems) and `betterleaks` (a secret scanner that reads `.gitleaks.toml`), for the checks an agent runs before it commits. Homebrew first; on Linux whatever the package manager lacks is skipped with an install pointer. Nothing is written to `$HOME`. Included in `full`. |
| `--pack monitoring` | `bottom` (`btm`, aliased as `top`), and `agents` in `~/.local/bin` (its modules and the theme palettes in `~/.local/lib/tuidev/agents/`): agent sessions, orphaned MCP and dev servers, CPU and memory hogs, a memory guard that stops a runaway agent process before the machine runs out of memory (`agents mem`; a LaunchAgent on macOS, a systemd user service on Linux), a sampler that keeps the history, tokens, waits and usage limits current once a minute with or without the menu bar (`agents sample --scheduled`: a LaunchAgent on macOS, a systemd user timer on Linux, with the `loginctl enable-linger` command printed when lingering is off), keep-awake and thermal pressure, and your other machines over ssh (`agents ports`, `agents forward`, `agents push`, `agents open`, and the link watcher, a LaunchAgent on macOS: [remote.md](remote.md#remote-feels-local-ports-links-and-files)), with settings in `~/.config/agents.conf` (placed once, yours to edit). On macOS, also SwiftBar and an `agents` menu-bar plugin that doubles as a CPU, memory, battery and thermal readout, with Settings, a guide and a health line in its menu; a LaunchAgent that starts SwiftBar at login (`AGENTS_BAR_LOGIN=0` turns that off); and `terminal-notifier`, which makes an agent's notification clickable: a click jumps to its session ([Notifications](agent-workflows.md#notifications)). See [agent-workflows.md](agent-workflows.md#local-processes-agents---pack-monitoring). |
| `--pack release-age` | A minimum release age (`TUIDEV_RELEASE_AGE_DAYS`, default 3) for npm, bun and uv, so a hijacked release is pulled before it can install here. Managed blocks in `~/.npmrc`, `~/.bunfig.toml` and uv's `uv.toml` (`[pip]` only), plus a `shell.d` fragment for `uvx` and `uv tool`; never project lockfiles. pnpm keeps its own 1-day default. Included in `full`. See [sandboxing.md](sandboxing.md#minimum-release-age). |
| `--pack cooling` | Apple Silicon only. `tuidev-fan` (`lib/fan/tuidev-fan.swift`), built with the Command Line Tools' `swiftc`, runs as the root LaunchDaemon `dev.tuidev.fan` and raises the fans with the SoC's sustained temperature (what the palm rest feels), from their minimum at 60 °C to their maximum at 95 °C by default, long before macOS would, so a MacBook stays cool to the touch under agent workloads. One `sudo` prompt installs it, and again only when its source changes. `agents cool` and the menu switch between cool (palms first), balanced, quiet, max and off. See [agent-workflows.md](agent-workflows.md#fans---pack-cooling). |

The canonical list of pack names is `TUIDEV_VALID_PACKS` in `scripts/lib/profile.sh`. Adding a pack is covered in [engineering.md](engineering.md#the-pack-contract).

## An existing zshrc

The block is appended to the `~/.zshrc` you already have (later runs rewrite it where it stands), and your own lines are never edited. Before it writes, the installer reads your zsh startup files and lists what in them clashes with the block: the file, the line, and which of the two wins. `--dry-run` prints the same list and `tuidev check` prints it again afterwards ([updating.md](updating.md#checking-the-install-tuidev-check)). Nothing is asked, so a run without a terminal does the same.

It reads `~/.zshenv`, `.zprofile`, `.zshrc` (outside tuidev's markers) and `~/.zshrc.local`, plus one level of the files those `source` by a plain path under your home (a link, as stow makes, is followed to its target under your home, which the finding then names). Lines between tuidev's markers are never read as yours, even where the markers do not pair up. It reads them with `awk`: no line of yours is sourced or run, and none is printed. A finding is the file, the line number and what was recognised there: a framework, tool, key or option from tuidev's own lists, or one of the block's own alias and function names. Never the rest of the line, and never a value on it (which theme or prompt, what an alias runs). Three things of yours are printed as they are: where a linked `~/.zshrc` points, the `ZDOTDIR` directory, and the name of chezmoi's source file for `~/.zshrc`. A sourced file whose path below your home contains `secret`, `token`, `credential`, `passw`, `private`, `history` or `.env`, or lies in `~/.ssh`, `~/.aws` or `~/.gnupg`, is not opened (where your home itself is, `/private/...` or a user called `token`, does not count).

**Later wins.** zsh reads the file top to bottom. Lines above the block lose to it where both set the same thing. Lines below it win, and so does `~/.zshrc.local`, which the block sources last. To keep a line of yours, move it to `~/.zshrc.local`.

| In your files | What happens | To settle it |
|---------------|--------------|--------------|
| A framework: oh-my-zsh, prezto, zinit, antidote, antigen, zplug, znap, zgenom, zim, sheldon | Both run. Above the block, tuidev's prompt, aliases and keys replace the framework's where they overlap; below it, the framework's replace tuidev's | Nothing has to change. The rows below name what is then done twice |
| A second `compinit` | 20 to 100 ms more per new shell. tuidev's own has to run: it first adds Homebrew's completion directories | Remove yours |
| A prompt set once: `ZSH_THEME=`, `PROMPT=`, `prompt NAME` | Above the block, Starship replaces it. Below it, or in `~/.zshrc.local`, yours shows and Starship still runs | Nothing, or remove it |
| A prompt that redraws itself: powerlevel10k, pure, oh-my-posh, spaceship | It draws again before every command line, so it and Starship fight over the prompt | Keep one. Remove its lines for Starship |
| `starship init` | The block starts Starship once per shell and leaves a start of yours alone: a third start makes Starship's keymap widget call itself | Remove yours, to get the cached start |
| `zoxide init`, `atuin init`, `fzf --zsh` or `~/.fzf.zsh`, `fnm env`, oh-my-zsh's `fzf` or `zoxide` in `plugins=(...)` | Set up twice, a few ms each. Above the block, tuidev's zoxide (`z`, `zi`) is the one in use. Below the block, atuin takes Up and fzf takes Ctrl-R and Tab back | Remove yours |
| `alias cd=…`, `zoxide init … --cmd cd`, or a `cd` function that runs `z`, above the block | **The first two are warnings**, so `tuidev update` shows them. The block removes them: under it `cd` is the shell's own and never jumps. Another `cd` function of yours stays | To keep zoxide as `cd`, move the line to `~/.zshrc.local` |
| `zsh-autosuggestions`, `zsh-syntax-highlighting` | Loaded twice: harmless, slower | Remove yours (from `plugins=(...)` too) |
| An alias or function named like one of the block's (`ll`, `gs`, `gl`, `cat`, `ls`, `mkcd`, …), above the block | tuidev's runs. Where the block defines a function, it removes an alias of that name first: zsh refuses `name() {` over an alias and would read no further in `~/.zshrc` | Move yours to `~/.zshrc.local` |
| A function named like one of the block's aliases (`gc() { … }`), below the block or in `~/.zshrc.local` | **A warning.** zsh stops reading that file at the line (`defining function based on alias`), or the alias keeps running instead | Put `unalias gc 2>/dev/null` above it |
| `bindkey -v`, or a binding for Ctrl-R, Up, Down or Tab, above the block | The block selects emacs keys and binds those keys again | Move yours to `~/.zshrc.local` |
| `unsetopt` or `setopt NO_…` for an option the block sets, or `HISTFILE=`, above the block | The block sets it again (`HISTFILE` to `~/.zsh_history`). `HISTSIZE` and `SAVEHIST` are raised to 50000 and never lowered | Move yours to `~/.zshrc.local` |
| pyenv, rbenv, nodenv, jenv, asdf, mise, nvm, volta, sdkman, conda, rvm, above the block or in `.zprofile` | The block then puts `~/.local/bin`, `~/.cargo/bin` and Homebrew first on `PATH`, so a command both have (`python`, `node`, `ruby`, `java`) is Homebrew's | Set it up in `~/.zshrc.local` |
| A top-level `return`, `exit` or `exec` above the block | The block loads only when zsh gets past that line | Yours to judge |

**The file itself.**

- **A symlink** (stow, a dotfiles repo): the block is written into the file it points at. The link stays a link and the file keeps its mode.
- **Read-only, or a link to a file that is missing** (a Nix store path): tuidev writes nothing. The run ends with the one line to add yourself, `source "…/configs/zsh/.zshrc"`, which loads the same content. A read-only `~/.zshrc` that already has the block, or that line, is kept as it is: a note says the block is not refreshed, with no warning and nothing to add. `tuidev update --configs` leaves a read-only file alone too, with a warning. This holds for every file tuidev writes a managed block into, also where it would remove an old block (the uninstall then says to remove it by hand), and under `sudo`: read-only means the owner's write bit is off, not only that you may not write the file.
- **`ZDOTDIR`** (in the environment, or a plain `ZDOTDIR=` line in `~/.zshenv`, which is read, not run): zsh then reads `$ZDOTDIR/.zshrc`, not `~/.zshrc`. The block still goes to `~/.zshrc`, and the run ends with the line the other file needs: `source ~/.zshrc`. `tuidev check` warns until it is there. Lines of that file below its `source ~/.zshrc` come after the block, and win. When `$ZDOTDIR/.zshrc` and `~/.zshrc` are one file (one links to the other), there is nothing to add. A `ZDOTDIR` in the environment is passed over for what `~/.zshenv` sets (else your home) when it is under a temporary directory (`$TMPDIR`, `/tmp`, `/var/folders`), as VS Code's and Cursor's terminals leave it, or when it has no `.zshrc` and `~/.zshenv` does not set it.
- **chezmoi** managing `~/.zshrc`: its next `chezmoi apply` would write its own copy back without the block, so the run says to `chezmoi re-add ~/.zshrc`.
- A `~/.zshrc` that changes is copied to `~/.config/tuidev/backups/` first. `--adopt-existing` leaves an existing one untouched, as before, and lists nothing; `tuidev check` then does not ask for the block either (it names a missing block only where tuidev wrote one before).

**`--agent-merge`** is opt-in, for when you would rather settle those lines with an agent than by hand. The install runs as usual first, so tuidev's own result is in place whatever happens next. Then it hands the lines over the way `tuidev perf --agent` does ([performance.md](performance.md#hand-off-to-an-agent)): it writes a prompt to `~/.config/tuidev/handoff/shell-merge-DATE-TIME.md` (mode 600, in a 700 folder) and prints the command for each agent CLI on your `PATH`, Claude Code first:

```bash
claude "$(cat ~/.config/tuidev/handoff/shell-merge-DATE-TIME.md)"
codex "$(cat ~/.config/tuidev/handoff/shell-merge-DATE-TIME.md)"
```

The prompt holds the findings as listed above (file, line and what clashes; never a line of your files or a value on one, and a line that names a credential, history or `.env` path is left out) and the rules: edit only your own lines outside tuidev's markers, and `~/.zshrc.local`; copy a file before its first edit; comment a line out instead of deleting it; leave secrets alone; show each change as a diff and wait for a yes. The command adds no flag, so the agent starts in its usual mode and follows its own permission settings, which may let it edit files in the folder it starts in without asking (Codex's `workspace-write` does); the prompt is what has it show each diff and wait for your yes. The installer only prints: it starts nothing and sends nothing, and what the agent reads goes to its provider once you run the command. With neither CLI on `PATH` the prompt is still written and its path printed, to paste into the agent you use. With nothing clashing it says so and writes nothing, and `--dry-run` writes nothing. `tuidev install --agent-merge` on its own re-runs what this machine recorded.

## Git defaults

When `git` is installed, the installer sets these global keys, but only the ones you haven't already set — including values from `[include]`d files. It records each one so that `uninstall.sh` can unset exactly what it set:

`init.defaultBranch main`, `column.ui auto`, `branch.sort -committerdate`, `tag.sort version:refname`, `help.autocorrect prompt`, `commit.verbose`, `diff.algorithm histogram`, `diff.colorMoved default`, `diff.renames`, `merge.conflictStyle zdiff3` (git 2.35 or later), `rerere.enabled`, `rebase.autoSquash`, `rebase.autoStash`, `push.autoSetupRemote`, `fetch.prune`, `core.untrackedCache` (faster `status` on a large tree; never `core.fsmonitor`, which starts a daemon per worktree), and, when delta is installed, delta as the pager (`core.pager`, `interactive.diffFilter`) with navigation and line numbers. Delta is **not** set to side-by-side: agent panes are often around 80 columns wide. Toggle it per run with `git -c delta.side-by-side=true diff` or `delta -s`. For a large repo, run `git maintenance start` yourself: the installer only prints it as a tip.

`push.followTags` is not set: with it, a plain `git push` also pushes annotated tags, and where a pushed tag is a release that releases by accident. Earlier installs set it; `tuidev update` unsets it once where the manifest shows tuidev set it, in `~/.gitconfig` and in `~/.config/git/config` alike, wherever every value it has in that file is still `true` (a value you set or changed stays). To have it anyway: `git config --global push.followTags true`, or `git push --follow-tags` for one push.

`rebase.updateRefs` is not set either: with it, every `git rebase` also moves the other branches that point into the rebased range, which standard `rebase` does not do. Earlier installs set it; `tuidev update` unsets it once, on the same terms as `push.followTags` (the manifest shows tuidev set it and it is still `true`; a value you set or changed stays). To have it: `git config --global rebase.updateRefs true`, or `git rebase --update-refs` for one rebase.

## Picking a bundle or profile

- Workstation care only (fan control, audits, memory guard, reaper) without touching your shell: `--bundle care` (`care.sh`).
- Security guardrails only (`sbx`, `secret`, native CLI sandboxes, `release-age`, `ci`) without touching your shell: `--bundle guard` (`guard.sh`).
- An always-on or headless box you SSH into: `--bundle server` (`server.sh`).
- Just the modern shell, Starship, Ghostty, and Rectangle: `--bundle shell` (`shell.sh`).
- Terminal-native Herdr TUI, `herdr-core`, and tiered subagents (opt-in): `--bundle fleet` (`tuidev add fleet`).
- A Mac you want everything on in one command: `--profile full`.
- A Mac where you want the shell and sandboxed agents, without the rest: `--profile desktop --pack ai-clis`.
- A constrained server, VM or CI runner: `--profile minimal`.
- A terminal editor or a durable local tmux session: add `--pack nvim` / `--pack tmux`.
