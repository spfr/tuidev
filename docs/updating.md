# Updating an installed tuidev

Keep every machine current with one command, check that what is installed actually runs, roll an update back, or remove bundles or tuidev entirely. This page covers how an existing install moves forward and what the installer records so it can be undone. For what each bundle and pack installs, see [profiles.md](profiles.md).

## The short version

```bash
tuidev bundles             # list the 4 bundles and which are active
tuidev add NAME...         # add a bundle or pack (accepts --dry-run, --yes, --no-check, --without)
tuidev remove NAME...      # remove a bundle or pack (--dry-run, --yes, --force)
tuidev update              # tuidev itself: the latest release, its migrations, its configs
tuidev update --check      # preview: packages, migrations, config drift, the latest release, performance
tuidev update --ask        # say what is installed and what is out, then ask
tuidev update --packages   # the packages of your active packs
tuidev update --all        # all of it, non-interactive
tuidev update --rollback   # back to the release before this one
tuidev whatsnew [FROM]     # this release's changelog, or everything since FROM
tuidev docs [TOPIC]        # list the docs, or read one (profiles, sandboxing, remote, ...)
tuidev md [FILE]           # read Markdown in the pager
```

`tuidev` is installed into `~/.local/bin` by every install and finds tuidev's files through the path the installer recorded (`repo=` in `~/.config/tuidev/profile`). On its own it opens the palette, a searchable list of everything it and `agents` can do (the `agents` rows only where `agents` is installed). In a clone the Makefile has the same actions as targets (`make update-check`, `make check`, `make perf`, `make disk`; `make help` lists them), and `./install.sh`, `./uninstall.sh`, and `./scripts/update.sh` are what `tuidev install`, `uninstall`, and `update` run.

## Installed with get.sh, or from a clone

Both run the same `install.sh`. They differ in where tuidev's files live and how the next version arrives.

| | `get.sh` (the one-line install) | A git clone |
|---|---|---|
| Files | `~/.local/share/tuidev/versions/X.Y.Z`, with `current` pointing at the one in use | Wherever you cloned it |
| Needs | `curl`, `tar`, `shasum` or `sha256sum` | `git` |
| `tuidev update` | Asks which release is the latest and, when it is newer, downloads it, checks it and moves `current` to it | `git pull --ff-only` |
| Version | A tagged release | Whatever you checked out |
| Rollback | `tuidev update --rollback` | `git checkout` a tag, then `./install.sh` |

[`get.sh`](../get.sh) is short, standalone, and the only code that fetches tuidev. Releases publish and attest **7 assets**: `tuidev.tar.gz`, `tuidev.tar.gz.sha256`, `get.sh`, and four per-bundle scripts (`care.sh`, `guard.sh`, `server.sh`, `shell.sh`), each identical to `get.sh` except for `TUIDEV_DEFAULT_ARGS` set to `--bundle <name>` (passing explicit CLI flags overrides the default). It downloads `tuidev.tar.gz` and `tuidev.tar.gz.sha256` from the release, refuses the archive unless the sha256 matches, every path in it sits under one `tuidev-X.Y.Z/` directory, and none is a symlink or a hard link. It unpacks the archive, asks what to install when no flags are given (or goes straight to the chosen bundle for per-bundle scripts), and asks before running `install.sh` (answer `p` for a `--dry-run` first; with no terminal, it installs only with `--yes`). `TUIDEV_VERSION=v4.0.0` picks a specific release, and `bash get.sh --fetch` only downloads.

An update hands over to the new release's own `update.sh` before it runs migrations or writes configs, so those always come from the version you are moving to. If the update cannot fetch the new files, it changes nothing and exits 1. One update, install, or remove runs at a time, guarded by `~/.config/tuidev/update.lock` (`--check` and `--dry-run` take no lock).

## Checking the install: `tuidev check`

`tuidev check` runs `scripts/health_check.sh` against the v4 profile in `~/.config/tuidev/profile`:

- `tuidev check` probes the **base runtime** (`tuidev` on `PATH`) plus only the bundles and packs active on this machine.
- `tuidev check --bundle NAME` forces checking a specific bundle (`care`, `guard`, `server`, `shell`, or `auto`).
- `tuidev check --brief` shows only warnings, failures, and the summary (run automatically at the end of `tuidev install` and `tuidev update`, unless `--no-check` is passed).
- `tuidev check --fix` repairs what it safely can (`--fix --dry-run` previews without changing anything).

**Non-`core` guarantee.** On installs without `core` (`care`, `guard`, `server`), `tuidev check` never checks or nags about `~/.zshrc`, `~/.config/starship.toml`, git defaults, `~/.local/bin/tuidev-sh`, or `compaudit`.

| Group | What it probes |
|-------|----------------|
| Runtime base | `tuidev` on `PATH`, `~/.config/tuidev/version` |
| Core (`core` active) | Core tools on `PATH`, `compaudit` clean for zsh, `secret`, `starship` >= 1.14.0, `~/.local/bin/tuidev-sh`, pin mark rendered, zsh startup clashes |
| UI (`ui` active, macOS) | Ghostty app and `~/.config/ghostty/config` managed block |
| Sandbox (`sandbox` active, macOS) | `sandbox-exec` runs (skipped when already inside a sandbox), strict profile, and `sbx` |
| Remote (`remote` active) | `tailscale`, `mosh`, and SSH client config block |
| Active packs | Every active pack's `<pack>_check` function (or declared packages) |
| Jobs | Declared LaunchAgents (`dev.tuidev.sample`, `.memguard`, `.swiftbar`; root `dev.tuidev.fan`) and systemd user units (`tuidev-sample.timer`, `tuidev-memguard.service`) |
| Hooks & Versions | Programs referenced by `~/.claude/settings.json` / `~/.codex/hooks.json` exist and are executable; installed helpers in `~/.local/bin/` match repo bytes |
| Manifest | Every `file`, `dir`, `tool`, and `block` record exists on disk; shipped job files are recorded |
| `agents doctor` (`monitoring` active) | `ps` readable, sampler's last sample, memory guard, hooks, writable data/run dirs, SwiftBar plugin and login agent (macOS) |

**`tuidev check --fix`** takes the install lock, never runs `sudo`, never edits user files or third-party hooks, repairs missing tuidev helpers/jobs, removes stale manifest records, fixes group/other write permissions on zsh completion dirs you own (when `core` is active), and runs `tuidev update --configs` with `TUIDEV_CONFIGS_ONLY=1` when configs are behind (never installing packages or running root steps).

**Exit codes.** `0`: no required or runtime probe failed. `1`: at least one failed. `2`: invalid `--bundle` or unknown argument.

## Hearing about a new release

Once a day, `tuidev latest --if-due` asks `https://github.com/spfr/tuidev/releases/latest` where it redirects to, writing the answer into `~/.cache/tuidev/latest`. Nothing starts a timer: a menu refresh or a run of `agents` checks the due time and runs it only then. When a newer release is out:

- the menu bar shows a row for it (macOS, `--pack monitoring`);
- `agents` ends with one line, and so does `tuidev latest`;
- the palette's first row is "Update tuidev to X".

Nothing updates automatically. `tuidev latest off` disables the daily check (`tuidev latest on` re-enables it). `TUIDEV_UPDATE_CHECK=0` does the same for scripts inheriting it.

## The three kinds of change

| Change | Handled by | Runs |
|--------|-----------|------|
| A package got a new version | `tuidev update --packages` | every time |
| A repo-owned config changed | `tuidev update --configs` (managed blocks) | every time |
| A past release left an artifact behind | `tuidev update --migrations` | once per machine |

## Migrations

```bash
tuidev update --check       # lists pending migrations, runs nothing
tuidev update --migrations  # runs them
tuidev update --configs     # runs pending migrations first, then configs
tuidev update --all         # repo/release first, then packages, migrations, and configs
```

Each migration is a script in `scripts/migrations/`, named `YYYYMMDDHHMM_short_slug.sh`. The id (filename without `.sh`) is recorded in `~/.config/tuidev/migrations` once it succeeds and never runs again.

- Historical pre-v4 migration scripts were removed in 4.0.0; the runner and [scripts/migrations/README.md](../scripts/migrations/README.md) remain for v4+ changes.
- `--dry-run` and `--check` list pending migrations and never run them.
- A failure stops the run without recording the id, so the next update retries it.
- Fresh installs mark any existing migrations applied without running them; existing installs run pending migrations before packs write configs.

## The install manifest

`~/.config/tuidev/profile` uses the v4 format (`version=4`, `bundles=`, `packs=`, optional `excluded_packs=`, optional `suggest_key=`, `installed_at=`, `repo=`). `~/.config/tuidev/manifest` records *what was actually put on the machine*:

```
# tuidev install manifest — one record per line: <kind> <value>
bundle guard
pack sandbox
pack secret
pack ai-clis
pack release-age
pack ci
formula ripgrep
cask ghostty
block tuidev-zshrc /Users/NAME/.zshrc
file /Users/NAME/.local/bin/notify.sh
gitconfig fetch.prune true
shell /bin/bash
```

The file is line-oriented and greppable (`grep '^formula ' ~/.config/tuidev/manifest`). Only what tuidev installed is recorded: a package that was already present is skipped, so `tuidev uninstall` will not remove tools you had before.

## Removing a bundle or pack: `tuidev remove`

```bash
tuidev remove care --dry-run   # preview what would be removed and what stays shared
tuidev remove care             # interactive confirmation
tuidev remove care --yes       # skip the prompt
tuidev remove care --force     # also remove packs shared with another active bundle
```

`tuidev remove` delegates to `scripts/remove.sh`, takes the install lock (`~/.config/tuidev/update.lock`, skipped under `--dry-run`), and removes only what belongs to the target bundles or packs:

- **Shared-pack protection:** if another remaining active bundle in `bundles=` still needs a pack (for example, `monitoring` shared between `care` and `server`), that pack is kept unless `--force` is passed.
- **Managed blocks:** removes pack-owned blocks (`core`, `ui`, `remote`, `tmux`, `release-age`), leaving user edits outside the markers untouched.
- **Jobs, daemons, and helpers:** unloads LaunchAgents / systemd units (`cooling`, `monitoring`), removes manifest-recorded helper binaries and lib dirs (`sbx`, `secret` only if `core` is not remaining, `agents`, `mcp-lazy`, `tuidev-sh`), and unsets manifest-recorded `gitconfig` keys still holding tuidev values when removing `core`.
- **State and packages:** updates `~/.config/tuidev/profile` (`bundles=`, `packs=`) and drops removed records from `~/.config/tuidev/manifest`. Homebrew formulae/casks recorded for those packs are listed with a `brew uninstall ...` hint and never removed silently.

## Uninstall

```bash
tuidev uninstall --dry-run         # preview
tuidev uninstall                   # interactive: asks before each step
tuidev uninstall --all             # yes to every step (keeps the agents history)
tuidev uninstall --purge-history   # also delete the agents history, without asking
```

It removes only what the manifest records:

- managed blocks, including `tuidev-theme` blocks (content outside the markers stays);
- helpers in `~/.local/bin`, and the `agents` modules in `~/.local/lib/tuidev`;
- LaunchAgents / systemd units (`dev.tuidev.sample`, `dev.tuidev.memguard`, `dev.tuidev.swiftbar`, `dev.tuidev.fan`, `tuidev-sample.timer`, `tuidev-memguard.service`);
- global git keys tuidev set, while they still hold tuidev's value;
- optionally, config files tuidev created (backed up first; adopted files and CLI auth/session state survive);
- optionally, Homebrew formulae and casks tuidev installed (apt/dnf/pacman packages are listed for you to remove by hand);
- tuidev's state dir except `backups/`, the releases `get.sh` downloaded (`~/.local/share/tuidev/{versions,current}`), and the update check's cache (`latest`, `lock`, `notified`);
- the agents history (`~/.local/state/tuidev/agents`), only when you confirm or pass `--purge-history`.

If `core`'s `chsh` changed your login shell to zsh, uninstall prints the `chsh -s ...` command to restore the shell you had before.

## Everything else `update.sh` does

```bash
tuidev update --check          # preview: packages, migrations, drift, repo, performance
tuidev update --packages       # upgrade the packages of your active packs only
tuidev update --configs        # migrations, then re-apply managed blocks + pack configs
tuidev update --all            # non-interactive: repo first, then packages + configs
tuidev update --security       # audit Tailscale, SSH permissions, Seatbelt profile drift
tuidev perf                    # performance audit: Spotlight, Time Machine, limits, git
tuidev perf --fix              # the same, then each fix, one question each (--yes: SAFE only); never sudo
tuidev spotlight [--fix]       # macOS: Spotlight status, Search Privacy exclusions, and --fix / pick
```

`tuidev update --configs` handles only the active packs (`tuidev_active_packs`): `tuidev-zshrc`, `tuidev-starship`, `tuidev-git` defaults, and `tuidev-sh` run only when `core` is active (or a managed block is already present). `MANAGED_BLOCKS` tracks `tuidev-zshrc`, `tuidev-starship`, and `tuidev-tmux`.

Every mode honors `--dry-run`. `update.sh` runs under macOS's stock bash 3.2.

### Packages on Linux

`--packages` uses the same manager the installer did: Homebrew when on `PATH`, otherwise `apt-get`, `dnf`, or `pacman`. It checks pack packages installed through that manager, upgrades outdated packages in one batch (`apt-get install --only-upgrade` or `dnf upgrade`), never asks for a sudo password, and prints the exact command when sudo is needed (on Arch, always `sudo pacman -Syu`).

### Node (`fnm`)

Whenever `fnm` is installed, `--packages` lists Node releases from nodejs.org and, for each major you have, installs its latest patch when yours is behind (after asking), then offers to move `default` to the newest patch of that major. It never installs a major you don't have and never removes older patches a project pins exactly.

### Shipped configs you may have edited

Whole files the user may edit — Seatbelt profiles in `~/.config/tuidev/sandbox/` and (`--pack ai-clis`) `~/.claude/settings.json` and `~/.codex/config.toml` — are installed with `install_config --upgrade-shipped`:

- absent: placed;
- byte-identical to any version tuidev ever shipped (fingerprinted in `shipped.sha256` beside the source): backed up and replaced;
- edited: kept, with a `diff` command to compare. The exception is `~/.claude/settings.json`, which uses a three-way JSON merge (`--upgrade-shipped --merge-json`) preserving your edits while adding new shipped settings and removing ones tuidev dropped.
