# AGENTS.md

Instructions for AI coding agents (Claude Code, Codex, and others) working **on this repository**. For the human-facing docs, start at [README.md](README.md).

## What this repo is

tuidev: workstation care, security guardrails, headless server ergonomics, and an optional clean shell baseline for macOS and Linux. It is shell scripts plus configs:

- `install.sh` / `uninstall.sh`: a bundle-first, manifest-recording installer.
- `get.sh`: the one-line install, which downloads a release, checks it and runs `install.sh`. It is standalone (no libs) and the only code that fetches tuidev.
- `bin/tuidev`: the command every install gets (`tuidev bundles`, `add`, `remove`, `update`, `check`, `uninstall`, the palette), a thin front for the scripts below ([docs/updating.md](docs/updating.md)).
- `scripts/`: packs (`scripts/install/packs/`), libs, lifecycle (`remove.sh`, `update.sh`, `health_check.sh`), tests, migrations.
- `configs/`: what gets installed into `$HOME`.
- `bin/sbx`: the Seatbelt wrapper.
- `bin/secret`: API tokens in the OS secret store, installed by the `secret` pack (and `core`) ([docs/secrets.md](docs/secrets.md)).
- `bin/agents` + `lib/agents/`: the agent process monitor the `monitoring` pack installs, a thin entrypoint and its modules (map in [docs/engineering.md](docs/engineering.md#the-agents-modules)), with `bin/mcp-lazy` (Perl), which starts an MCP server on its first tool call.
- `lib/fan/`: the `cooling` pack's fan daemon, one Swift file built at install.

It is a **public** repo that ships best practices only. The architecture map is in [docs/engineering.md](docs/engineering.md).

## Verify

Run the cheapest check that covers your change, then the full local gate before you say you're done:

```bash
make lint              # shellcheck -x over every shell file (list: SHELL_FILES in the Makefile)
make validate-configs  # JSON / TOML / shell syntax
make test-lib          # scripts/lib/test_*.sh unit harnesses
make check-links       # relative links in every tracked .md
make check-paths       # no hardcoded user paths or personal hosts (CI runs it too)
make ci-test           # all of the above: what CI gates on, minus the macOS and container jobs
```

Targeted runs: `bash scripts/lib/test_contract.sh` (cross-file names and documented packs), `bash scripts/lib/test_<name>.sh`, `./install.sh --bundle shell --dry-run < /dev/null`, and `./install.sh --bundle care --dry-run < /dev/null` (also try under `/bin/bash` on macOS, which is 3.2).

**Done means verified.** Don't report a change as finished until the relevant commands above pass. Paste the command and its result, not a claim. If you couldn't run something (no tmux, not on macOS), say so.

## Engineering rules

The full conventions are in [docs/engineering.md](docs/engineering.md). The rules that matter most:

- **Use the shared libs in `scripts/lib/`, and never reimplement them:**
  - `ui.sh`: output, `run_cmd`, platform probes, `tuidev_ensure_path`, `TUIDEV_STATE_DIR`
  - `bootstrap.sh`: upfront prerequisite checks and interactive macOS Homebrew / Xcode CLT bootstrap
  - `pkg.sh`: `pkg_install` over brew → apt → dnf → pacman
  - `gitconfig.sh`: `tuidev_git_defaults` (unset keys only; install and `update --configs`)
  - `perf.sh`: the performance audit (`perf_collect`, `perf_report`, `perf_apply`)
  - `packs.sh`: pack discovery and arrays
  - `config_write.sh`: `install_config`, managed blocks, backups
  - `profile.sh`: the profile file and `TUIDEV_VALID_PACKS`
  - `manifest.sh`: install records
  - `migrate.sh`: the migration runner
  - `lock.sh`: one install or update at a time, and `tuidev_excl` (noclobber, never `mkdir`)
- **Pack contract:**
  - All 13 packs live in one flat directory: `scripts/install/packs/<name>.sh`.
  - One entrypoint, `<name>_install` (hyphens become underscores), and optionally `<name>_check`, the read-only probe `tuidev check` runs (without one it looks for the declared packages).
  - Packages declared only as `<PACK>_FORMULAE` / `<PACK>_CASKS`.
  - The file defines only functions and arrays. It is sourced into the installer's shell.
  - Warn and continue on failure, never `exit`.
  - Register new packs in `TUIDEV_VALID_PACKS` (`scripts/lib/profile.sh`), and document them in `docs/profiles.md`.
- **Writing into `$HOME`:** only through `install_config`:
  - `--managed-block ID` for `#`-comment formats and Markdown (HTML-comment markers there);
  - `--adopt-existing` for JSON and user-owned files;
  - `--upgrade-shipped HASHFILE` for shipped whole files the user may edit (Seatbelt profiles, Claude and Codex settings). When you change such a file, append its new hash to the `shipped.sha256` next to it; `test_contract.sh` fails until you do;
  - `--overwrite` only for files tuidev fully owns.

  Never `cp` over a user file, and never `rm -rf` a config. Wrap mutations in `run_cmd` so `--dry-run` works.
- **Record what you install.** The libs write `~/.config/tuidev/manifest`, and `uninstall.sh` removes only what it records.
- **Removing or renaming an installed artifact needs a migration**, `scripts/migrations/YYYYMMDDHHMM_slug.sh`. See [scripts/migrations/README.md](scripts/migrations/README.md).
- **bash 3.2:** no associative arrays, `mapfile`, `${var,,}` or namerefs. `.zshrc` is zsh (`zsh -n`), not bash.
- **Portable paths:** `$HOME` and `$TUIDEV_STATE_DIR`, never a literal home directory.
- **No third-party `curl | sh`.** If a package manager can't supply a tool, print the official command for the user. tuidev's own `get.sh` is the one script users pipe: keep it short, standalone and verified by `test_get.sh`.
- **A release is a pushed `vX.Y.Z` tag** on a commit on `main` whose `VERSION` and newest `CHANGELOG.md` section say X.Y.Z. `.github/workflows/release.yml` runs CI on it, builds the seven assets (`tuidev.tar.gz`, `tuidev.tar.gz.sha256`, `get.sh`, `care.sh`, `guard.sh`, `server.sh`, `shell.sh`), attests them and publishes the release ([docs/engineering.md](docs/engineering.md#releasing)).
- **Nothing personal:** no real hostnames, IPs, usernames or hardware. Use placeholders (`devbox`, `workbox`, `/Users/NAME`). Personal notes belong in the gitignored `.local/` folder or `CLAUDE.local.md`.
- **Docs:** each topic has one owning doc, listed in the README's documentation index. Update that doc, add a `CHANGELOG.md` entry, and keep `make check-links` green.

## Commits

- Conventional commits (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`, `ci:`), atomic and focused.
- Punchy subject line; a body of a line or two only when the why isn't obvious. A `CHANGELOG.md` entry is one or two lines per change and links to the owning doc, which carries the detail.
- No attribution: no `Co-Authored-By`, "Generated with", or session-link lines. Traceability, if wanted, goes in `git notes`.
- Don't commit, push or open a PR unless you were asked to.

## Sandbox boundary

On a tuidev machine, you usually run under your CLI's own native sandbox now (Claude Code's `sandbox.enabled`, Codex's `sandbox_mode = "workspace-write"`), not `sbx`. `sbx` (macOS Seatbelt, `strict` profile) is still available as a general-purpose wrapper. The boundaries differ: Codex's `workspace-write` limits writes and network but **not reads**.

- **Writes:** only the project directory, `/tmp`, and the AI CLIs' own state dirs (`~/.claude`, `~/.codex`, …), but not what a later session loads from them: settings, hooks, instructions, rules, memory, agents, skills, plugins, scheduled work or binaries (`~/.claude/settings.json`, `~/.claude/rules/`, `~/.codex/AGENTS.md`, `~/.codex/agents/`, …; the full list is in [docs/sandboxing.md](docs/sandboxing.md#profiles)). Ask the human to change those outside `sbx`. `sbx` refuses a project dir of `$HOME`, above it, or `/`.
- **Denied under `sbx` (read and write) and to Claude Code's Bash and `Read` tools; Codex `workspace-write` does not block reading them:** `~/.ssh`, `~/.aws`, `~/.gnupg`, `~/Library/Keychains`, `~/.config/gh`, `~/.config/gcloud`, `~/.config/op`, `~/.azure`, `~/.docker`, `~/.kube`, `~/.terraform.d`, `~/.password-store`, `~/.netrc`, `~/.git-credentials`, `~/.npmrc`, `~/.pypirc`, `~/.cargo/credentials[.toml]`, `~/.vault-token`, `~/.pgpass`, `~/.config/git/credentials`, `~/.config/containers/auth.json`, `~/.gem/credentials`, `~/.yarnrc.yml`, `~/.composer/auth.json`, `~/.config/composer/auth.json`, `~/.config/glab-cli`, `~/.config/rclone`, `~/.config/sops`, `~/.config/doctl`, `~/.config/hcloud`, `~/.config/stripe`, `~/.fly/config.yml`, `~/.supabase`, `~/.oci`, `~/.pulumi/credentials.json`, `~/.cache/huggingface/token`, `~/.cache/huggingface/stored_tokens`, `~/.sentryclirc`, `~/.terraformrc`, `~/.databrickscfg`, `~/.boto`, `~/.s3cfg`, `~/.local/share/keyrings`, `~/.config/zsh/secrets.zsh`, `~/.local/share/atuin`, `~/.zsh_history`, `~/.bash_history`, `~/.zsh_sessions`, `~/.local/share/fish/fish_history`, `~/.python_history`, `~/.node_repl_history`, `~/.psql_history`, `~/.mysql_history`, `~/Library/Cookies`, `~/Library/Safari`, `~/.mozilla`, `~/.config/mozilla`, `~/.zen`, `~/.config/google-chrome`, `~/.config/google-chrome-beta`, `~/.config/google-chrome-unstable`, `~/.config/google-chrome-canary`, `~/.config/chromium`, `~/.config/BraveSoftware`, `~/.config/microsoft-edge`, `~/.config/microsoft-edge-beta`, `~/.config/microsoft-edge-dev`, `~/.config/vivaldi`, `~/.config/opera`, and browser profiles in Application Support. Don't read them under any sandbox, and don't work around a denial.
- **Network:** TCP 443, DNS and loopback only. Package installs over other ports need `sbx --profile standard`. Ask the human rather than escalating yourself.
- **`gh` fails under `sbx`**, because its token is denied. Ask the human to run it outside `sbx`, or (under the native sandbox) rely on its `excludedCommands` entry for `gh *`.
- **Long-running processes** (dev servers, watchers) belong in a tmux pane, not a backgrounded `&` job. Run tests and builds in the foreground, or as a background task the harness reports on when it finishes; never poll in a `sleep` loop, and stop what you started before you report done.
- **Interactive TUIs are for the human.** Don't drive `lazygit`, `btm`, `fzf` or `atuin`. Use `git`, `gh`, `rg`, `fd` and `jq`.

Details: [docs/sandboxing.md](docs/sandboxing.md).
