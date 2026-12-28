# FAQ

Short answers: first to what people ask before they install, then to what they hit afterwards. Each topic's full reference is in its own doc: [profiles](profiles.md), [sandboxing](sandboxing.md), [secrets](secrets.md), [agent workflows](agent-workflows.md), [remote](remote.md), [updating](updating.md).

## Before you install

**Can I install just fan control / Mac care without touching my `.zshrc`?** Yes. Run the standalone `care` bundle:

```bash
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/care.sh | bash
```

It installs `monitoring` and `cooling` (`agents`, memory guard, orphan reaper, SwiftBar menu, and Apple Silicon fan control) plus the base runtime (`~/.local/bin/tuidev`, `~/.local/bin/notify.sh`, and `~/.config/tuidev/{profile,env,manifest,version}`). It never touches `~/.zshrc`, `~/.config/starship.toml`, git defaults, `~/.local/bin/tuidev-sh`, `compaudit`, or `chsh`. The same guarantee holds for `guard` and `server` ([Bundles](profiles.md#bundles)).

**What if I live in Claude Desktop, Codex App, Antigravity, or Cursor and only want security guardrails?** Install the `guard` bundle (`guard.sh` or `tuidev add guard`). It installs `sandbox` (`sbx`), standalone `--pack secret`, `ai-clis`, `release-age`, and `ci` — leaving your shell and terminal setup untouched.

**What happened to `--profile` and `fleet` / Herdr / `nvim` / `vim` / `hunk` / `extras` / Rectangle?** tuidev v4.0.0 is a clean redesign focused on workstation care, security guardrails, headless servers, and a clean shell baseline. Those features, historical pre-v4 migrations, and legacy `--profile` / `--core` flags were removed. Use `--bundle care|guard|server|shell` or `--pack NAME` ([Bundles and packs](profiles.md)).

**How does tuidev differ from Rex?** Rex, Superlogical's terminal, has been in public testing since October 2026 (macOS, by invitation). tuidev does not build on it. It knows how to take you to a session that runs in a Rex terminal (`agents jump`, a clicked notification, the menu) and lists sessions on Rex hosts in `agents map` ([Rex hosts](remote.md#rex-hosts)). It stays on the [watch-list](roadmap.md#watch-list) until a stable release has held up in daily use.

**And from what Claude Code and Codex do themselves?** The CLIs keep adding their own parts: sandboxes, background sessions (`claude --bg`, `claude agents`), and remote control. tuidev turns those on and configures them; it doesn't wrap or replace them ([background sessions](agent-workflows.md#background-sessions)). What it adds is the machine layer: workstation care, process verdicts and cleanup, CPU/token/limit reporting, one credential deny-list for both sandboxes and `sbx`, `secret`, and an install you can preview and undo.

**Does it install Claude Code or Codex?** No. They update themselves, so install them with their own instructions ([Claude Code](https://code.claude.com/docs/en/setup), [Codex](https://github.com/openai/codex)). `--pack ai-clis` writes their settings, which turn their sandboxes on. If `claude` or `codex` is not found after installing it, open a new shell.

**Do I need a Mac?** No, but the Mac gets the most. On Linux, `server`, `guard`, and `shell` (`core`, `fnm`) install with packages from Homebrew when present and otherwise `apt-get`, `dnf`, or `pacman`; Debian and Ubuntu (including arm64 boards such as a Raspberry Pi) are the tested path. `agents` works there, and its memory guard and sampler run as systemd user units. The `ui` pack (Ghostty config), SwiftBar menu bar, fan control (`cooling`), and `sbx` (Seatbelt) are macOS only. Intel Macs work: Homebrew's prefix (`/opt/homebrew` or `/usr/local`) is found at shell start.

**Do I need git?** No. The one-line install (`get.sh`, or the per-bundle `care.sh`, `guard.sh`, `server.sh`, `shell.sh`) downloads a release, checks it and runs the installer; `tuidev update` gets the next one the same way. A clone works too and updates with `git pull`. [How they differ](updating.md#installed-with-getsh-or-from-a-clone).

**Is piping curl into bash safe here?** It runs one script, [`get.sh`](../get.sh) (or a per-bundle copy: `care.sh`, `guard.sh`, `server.sh`, `shell.sh`, identical except for one default-args line): it downloads the release archive, refuses it unless its sha256 matches or if it holds a symlink, a hard link or a path outside its one directory, and asks before it installs (answer `p` to preview every change; with no terminal it installs only with `--yes`). The checksum catches a broken download, not a hostile release: what you trust is HTTPS to github.com and whoever can publish a tuidev release. If you would rather read first, download it and run `bash get.sh` (or `bash care.sh`), or clone the repo.

**Does it send anything anywhere?** No telemetry. Its only request of its own is a daily check for the latest release tag, which `tuidev latest off` stops. A phone push goes to an [ntfy](https://ntfy.sh) topic only if you set `NTFY_URL`. `agents` reads local files, and `agents map`, `ports`, and `forward` reach your other machines over plain SSH.

**Can my agents keep running with the laptop shut?** On a machine that stays on, yes. Install `--bundle server` (`server.sh`) on a Linux box or VM, keep sessions alive in `tmux`, and reach it from a terminal SSH client (Blink, Moshi, Termius) over Tailscale or mosh. See [remote.md](remote.md).

## Install and update

**How do I know there is a new release?** The menu bar gets a row, `agents` ends with a line, and the palette's first row is the update. Nothing updates on its own; `tuidev update` applies it. [Hearing about a new release](updating.md#hearing-about-a-new-release).

**An update broke something.** Run `tuidev check` (`tuidev check --fix` repairs what it safely can), then `tuidev update --check` for config drift and pending migrations. To go back, `tuidev update --rollback` puts the release before it back and re-applies its configs.

**apt wants a password and the installer didn't prompt.** By design: system package managers run only as root or through `sudo -n`. The installer prints the exact command to run yourself. Anything the distro doesn't package is skipped with a link to the upstream install page; on Debian, `fdfind` and `batcat` are linked as `fd` and `bat` in `~/.local/bin`.

**`--pack foo` fails immediately.** `--pack` names are checked before anything runs. All 13 valid pack names live in `scripts/install/packs/<name>.sh` and are listed in [profiles.md](profiles.md#packs).

**The installer stopped halfway. How do I retry?** Re-run the same command. Every step is idempotent, and `--dry-run` shows what it would do. A pack that fails to install a tool warns and continues.

**Where are my backups?** `~/.config/tuidev/backups/` (or `$XDG_CONFIG_HOME/tuidev/backups/`). tuidev backs up a file there before it overwrites or removes it.

**How do I undo one bundle or everything?** Run `tuidev remove NAME` (e.g. `tuidev remove care`, `--dry-run` to preview) to remove a single bundle or pack while keeping shared packs other active bundles need (`--force` overrides). To remove everything, run `tuidev uninstall`, or `tuidev uninstall --dry-run` to see first. It removes only what `~/.config/tuidev/manifest` records. CLI auth and session state are never touched. If tuidev changed your login shell to zsh (`shell` bundle / `core`), uninstall prints the `chsh` command that puts back the one you had. See [updating.md](updating.md#uninstall).

## Shell and terminal

**I already have a `~/.zshrc` (oh-my-zsh, powerlevel10k, my own aliases). What happens to it?** Only `--bundle shell` (or `--pack core`) touches `~/.zshrc`. Non-`core` bundles (`care`, `guard`, `server`) never read or write it. When `core` runs, your lines stay: tuidev appends its block and lists clashes before writing. `tuidev install --dry-run` shows the list without changing anything, and `tuidev install --agent-merge` writes a prompt for Claude Code or Codex to settle the lines with you. See [profiles.md](profiles.md#an-existing-zshrc).

**`cd foo` used to jump to another `foo`, and now it fails.** By design: `cd` goes into `foo` from where you are or prints an error, and when zoxide knows a `foo` elsewhere a second line names the jump (`cd: z foo would go to ~/work/foo`). `z foo` is the jump, and it prints where it went.

**`z` takes me to the wrong directory.** `zoxide query -ls WORDS` shows the candidates and their scores, `zi WORDS` lets you pick, `zoxide remove PATH` forgets one, and `zoxide edit` opens the whole list.

**The shell is slow to start.** Measure it with `time zsh -i -c exit`. Tool init scripts (starship, zoxide, fzf) are cached in `~/.cache/zsh/init-*.zsh` and regenerate when the tool's binary changes. Look in `~/.zshrc.local` for anything that sources `nvm.sh` or runs `eval "$(tool init)"` eagerly.

**Word jumps, Home or End print garbage.** In Ghostty, Option acts as Alt (`macos-option-as-alt = true`), so `Alt+b` / `Alt+f` move by word. In iTerm2, set Preferences → Profiles → Keys → Left/Right Option key to `Esc+`. To see what a key actually sends, run `cat -v` and press it.

**Where do my own aliases and SSH hosts go?** In `~/.zshrc.local` and `~/.ssh/config.local`. Both are sourced or included, and never overwritten. Keep personal hosts out of the repo.

## tmux

tmux is `--pack tmux` (included in `--bundle server`).

**Keys work in plain zsh but not inside tmux.** Check `echo $TERM`: it should be `tmux-256color` inside tmux and `xterm-ghostty` (or `xterm-*`) outside. Shift+Enter and modified keys depend on `extended-keys`: run `tmux show -s extended-keys`. Reload with `Ctrl+a r`, or restart the tmux server after a tmux upgrade.

**The theme didn't apply to tmux.** Themes live in `~/.config/tmux/theme.conf`, which the shipped `tmux.conf` sources. Run `tuidev update --configs`, then `tuidev theme NAME` again.

**Links agents print aren't clickable inside tmux.** tmux passes OSC 8 links through only with the `hyperlinks` terminal feature (tmux 3.4+), which the shipped `tmux.conf` turns on. Claude Code also stops emitting links when `TERM_PROGRAM=tmux`, so the shipped `.zshrc` exports `FORCE_HYPERLINK=1` in tmux panes.

**Agent-team teammates don't open as panes.** Teams are off in the shipped settings. Split panes need `claude` to run inside tmux (`teammateMode: "auto"`), which means `--pack tmux` installed and a session already attached.

## Sandbox

**Do I still need `sbx` if I run plain `claude` or `codex`?** Usually not: their own sandboxes are on by default (`sandbox.enabled` in `~/.claude/settings.json`, `sandbox_mode = "workspace-write"` in `~/.codex/config.toml`). Claude Code's denies the credential paths to its commands, while Codex's `workspace-write` limits writes and network but not reads, so plain Codex can still read `~/.ssh`. For credential-sensitive Codex work, use `sbx -- codex -s danger-full-access -a on-request`. `sbx` is also the general-purpose wrapper for anything else you want confined.

**Codex or Claude Code reports `sandbox_apply: Operation not permitted`.** Seatbelt profiles don't nest. Pass `-s danger-full-access -a on-request` to Codex, or `--settings '{"sandbox":{"enabled":false}}'` to Claude Code, so `sbx` is the only sandbox. Otherwise run plain `codex` or `claude`, without `sbx`.

**Claude Code asks me to log in.** Under its own sandbox (the shipped default) the Keychain works normally. Under `sbx` the Keychain is denied: run `claude setup-token` once and export the result as `CLAUDE_CODE_OAUTH_TOKEN` in `~/.zshrc.local`.

**`gh` says I'm not logged in.** `~/.config/gh` is on the credential deny list under every `sbx` profile, and `--profile standard` does not change that. Under Claude Code's sandbox, `gh *` is in `excludedCommands`, so it runs outside the sandbox and just needs your normal permission approval. Under `sbx`, run `sbx --profile off -- gh ...`.

**`npm install`, `pip install` or `git push` over ssh fails under `sbx`.** `strict` allows only TCP 443. Use `sbx --profile standard -- CMD`, which adds ports 80, 22 and 9418.

**The sandbox blocks something legitimate.** For `sbx`, edit the installed profile in `~/.config/tuidev/sandbox/<name>.sb`: an edited profile is kept on update. For the CLIs' own sandboxes, adjust `excludedCommands` / `allowedDomains` in `~/.claude/settings.json`, or `[sandbox_workspace_write]` (`writable_roots`, `network_access`) in `~/.codex/config.toml`. Don't punch holes in the credential deny list.

**How do I turn the sandbox off?** For `claude`, set `sandbox.enabled: false` in `~/.claude/settings.json`; for `codex`, `sandbox_mode = "danger-full-access"` in `~/.codex/config.toml`. For `sbx`: `sbx --profile off -- CMD`, or `tuidev remove sandbox`.

**`secret get` or `secret run` fails inside an agent session.** That is the sandbox and the deny rules doing their job: Claude Code refuses `secret get`, `secret export` and `secret run`, and under `sbx` the Keychain read fails. Run it from your own shell. If a token has to reach an agent, start it as `secret run -n NAME -- claude`. See [secrets.md](secrets.md#what-an-agent-can-reach).

**A test that calls the model API lost its key.** The shipped settings unset `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` and `OPENAI_API_KEY` in the commands an agent runs; the CLI keeps its own login. Give the key to that one command (`secret run -n ANTHROPIC_API_KEY -- npm run eval`, run by you). See [secrets.md](secrets.md#what-an-agent-can-reach).

## Remote and monitoring

**Which instruction file does each CLI read?** See the table in [agent-workflows.md](agent-workflows.md#instruction-files).

**Is anything running at all?** `agents doctor` says whether the sampler is sampling, the memory guard is looking, and the hooks call this `agents`; `agents doctor --fix` starts what stopped. `tuidev check` runs the same rows among its own. See [agent-workflows.md](agent-workflows.md#is-it-running-agents-doctor).

## Getting help

Open an issue that includes your tuidev version (`tuidev version`), your OS version, your bundles and packs (`cat ~/.config/tuidev/profile`), and the output of `tuidev check`. Report security issues through [SECURITY.md](../SECURITY.md).
