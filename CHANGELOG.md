# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [4.0.0] - 2026-12-28

Clean v4 redesign focused on workstation care, security guardrails, headless servers, and a minimal opt-in shell baseline. Backward compatibility for dropped profiles, terminal-native fleet glue, and editor packs is removed.

### Breaking

- **Bundle-first CLI replaces `--profile` and built-in pack flags**: `install.sh` and `tuidev install` accept `--bundle care|guard|server|shell`, `--pack NAME`, `--without NAME`, `--list-bundles`, and `--list-packs` instead of `--profile minimal|desktop|remote|full` or `--core`/`--ui`/`--sandbox`/`--remote`/`--extras` ([Bundles and packs](docs/profiles.md)).
- **Flat pack layout and v4 profile format**: all 13 packs (`monitoring`, `cooling`, `sandbox`, `secret`, `ai-clis`, `release-age`, `ci`, `sandbox-container`, `remote`, `tmux`, `core`, `ui`, `fnm`) live under `scripts/install/packs/<name>.sh`; `~/.config/tuidev/profile` uses `version=4`, `bundles=`, and `packs=` ([Bundles and packs](docs/profiles.md), [Engineering](docs/engineering.md)).
- **Non-`core` guarantee**: `care`, `guard`, and `server` never touch `~/.zshrc`, `~/.config/starship.toml`, git defaults, `~/.local/bin/tuidev-sh`, `compaudit`, or `chsh` ([Bundles and packs](docs/profiles.md)).

### Removed

- **Dropped `fleet`, Herdr, `herdr-core`, `board`, and `link` watcher**: removed `herdr`, `herdr-core`, and `orchestration` packs, `agents board`/`link`/`herdr`/`hc`, `dev.tuidev.link`, `dev.tuidev.hc`, `sbx --allow-herdr`, `tuidev-ghostty-herdr`, and Herdr theme rendering ([VISION.md](VISION.md), [Roadmap](docs/roadmap.md)).
- **Dropped editor and window-manager extras**: removed `nvim`, `vim`, `hunk`, and `extras` packs, `docs/nvim.md`, `docs/vim.md`, `docs/orchestration.md`, and Rectangle from `ui` (`ui` now installs Ghostty config only) ([Bundles and packs](docs/profiles.md)).
- **Dropped pre-v4 migration scripts**: removed historical `scripts/migrations/2026*.sh` scripts while keeping the migration runner, `scripts/migrations/README.md`, and the single v3→v4 cleanup migration below ([Updating](docs/updating.md)).

### Changed

- **Slimmer `agents` CLI and SwiftBar menu**: focused on desktop and terminal agent processes, verdicts (`agents why`), reaping, memory guard, CPU/token reports, usage limits, `mcp-lazy`, awake, thermal/fan control, and cross-machine `agents map` / `ports` / `forward` ([Agent workflows](docs/agent-workflows.md), [Remote and mobile](docs/remote.md)).
- **Four-snippet theming**: `scripts/theme.sh` renders `tmux`, `ghostty`, `starship`, and `fzf + glow` from one `palette.toml` ([Theming](docs/theming.md)).
- **Leaner shell baseline**: `--bundle shell` installs `core`, `ui` (Ghostty config), and `fnm` ([Bundles and packs](docs/profiles.md)).

### Added

- **Seven attested release assets**: `tuidev.tar.gz`, `tuidev.tar.gz.sha256`, `get.sh`, and standalone per-bundle installers `care.sh`, `guard.sh`, `server.sh`, and `shell.sh` ([Updating](docs/updating.md#installed-with-getsh-or-from-a-clone)).
- **Bundle lifecycle commands**: `tuidev bundles`, `tuidev add <bundle|pack>...`, and `tuidev remove <bundle|pack>... [--dry-run] [--yes] [--force]` manage installed bundles and packs cleanly with shared-pack protection ([Updating](docs/updating.md#removing-a-bundle-or-pack-tuidev-remove)).
- **v3 → v4 cleanup migration**: `scripts/migrations/202612280000_v4_cleanup_retired.sh` unloads retired `dev.tuidev.{link,hc}` LaunchAgents (`tuidev-hc.{timer,service}` on Linux) and removes stale v3 runtime files while leaving user-owned configs untouched ([Updating](docs/updating.md)).

## [3.35.0] - 2026-12-28

### Added

- **Composable standalone bundles (`--bundle care|guard|server|shell|fleet`) over an invisible base runtime**: pick only what a machine needs without buying into the shell stack. Non-`shell` bundles (`care`, `guard`, `server`, `fleet`) never touch `~/.zshrc`, `~/.config/starship.toml`, git defaults, `~/.local/bin/tuidev-sh`, `compaudit`, or `chsh`, while still installing `tuidev`, `notify.sh`, and `~/.config/tuidev/{profile,env,manifest,version}` ([Profiles and packs](docs/profiles.md#bundles)).
- **Dedicated per-bundle `curl` installers**: `care.sh`, `guard.sh`, `server.sh`, and `shell.sh` are generated from `get.sh`, published, and attested alongside `tuidev.tar.gz`, `tuidev.tar.gz.sha256`, and `get.sh` — 7 release assets in total ([Updating](docs/updating.md#installed-with-getsh-or-from-a-clone)).
- **`tuidev add`, `tuidev remove`, and `tuidev bundles`** for incremental bundle and pack management, backed by `scripts/remove.sh` with shared-pack protection (`--force` overrides) and `--dry-run` / `--yes` ([Profiles and packs](docs/profiles.md#managing-bundles-and-packs), [Updating](docs/updating.md#removing-a-bundle-or-pack-tuidev-remove)).
- **Standalone `--pack secret`**: extracted as an optional pack so `--bundle guard` installs `~/.local/bin/secret` without pulling in `core` ([Profiles and packs](docs/profiles.md#optional-packs), [Secrets](docs/secrets.md)).
- **`--list-bundles` and bundle-first interactive chooser**: `install.sh` and `tuidev install` list bundles before profiles and packs and default to `care` on macOS and `server` on Linux ([Profiles and packs](docs/profiles.md#bundles)).

### Changed

- **Refocused vision and roadmap**: as AI desktop and mobile apps (Claude Desktop, Codex App, Antigravity, Herdr App/Core) take over session inboxes and phone handoff, tuidev doubles down on workstation care, security guardrails, and headless server ergonomics, keeping `fleet` (Herdr TUI, `herdr-core`, orchestration) opt-in ([VISION.md](VISION.md), [Roadmap](docs/roadmap.md)).
- **Non-`core` health checks and updates**: `tuidev check` and `tuidev update --configs` respect `core=false` installs and never force shell, Starship, git defaults, `tuidev-sh`, or `compaudit` onto standalone bundle machines ([Updating](docs/updating.md#checking-the-install-tuidev-check)).

## [3.34.9] - 2026-12-21

### Changed

- **Codex complex and review subagents updated to `gpt-6.3-astra`**: `implementor-complex` and `reviewer` now pin `gpt-6.3-astra` at `medium` (replacing `gpt-6.2-astra`), and `lib/agents/prices.tsv` adds `gpt-6.3-astra` ($8/$40) for `agents report` (`docs/orchestration.md` (removed in 4.0.0)).

## [3.34.8] - 2026-12-21

### Changed

- **Faster, cheaper orchestration subagent tiers**: Claude's `implementor-complex` moves from `fable` · `high` to `opus` · `medium` (leaving Fable for the main orchestrator at `medium`), `reviewer` moves to `opus` · `medium`, and `executor` (`low`) and `Explore` (`medium`) pin Haiku 5.5 efforts explicitly so they never inherit an escalated session effort; Codex's `implementor-complex` and `reviewer` move from `gpt-6.2-astra` · `high` to `medium` (`docs/orchestration.md` (removed in 4.0.0)).

## [3.34.7] - 2026-12-15

### Fixed

- **Multi-model usage limits in the SwiftBar menu and `agents limits`**: Antigravity windows with separate model pools (such as `Claude and GPT` at 100% and `Gemini` at 53%) now show the least-spent pool's gauge bar (remaining headroom) and the range across models (`53–100%`), carry per-model pace in the submenu, and keep the menu-bar warning icon and top-level pick aligned with remaining headroom; 100%-spent windows read `over pace, at the limit` even early in the window ([Usage limits](docs/agent-workflows.md#usage-limits-agents-limits)).
- **Antigravity quota probing and SwiftBar idle performance**: `agy -p /quota` now probes after either `agy` CLI or Antigravity Desktop IDE activity (with a bounded `find` depth and idle-sampler wake-up), static `>=95%` limits no longer disable SwiftBar's idle fast path, and machine `cpu_pct` is clamped to `0–100` in both `agents tsv` and `agents --json` ([Menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)).

## [3.34.6] - 2026-12-14

### Changed

- **Shared SSH multiplexing and faster dead-link recovery**: `agents link watch`, `agents map`, `agents board`, `agents ports`, `agents push` and `agents open` now share one multiplexed SSH connection per machine with 15 s keepalives (45 s dead-link detection), matching the tightened `ServerAliveInterval 15` / `ServerAliveCountMax 3` defaults in the shipped `~/.ssh/config` block ([Remote and Mobile](docs/remote.md#remote-feels-local-ports-links-and-files)).
- **Faster `agents map` recent-file scans**: Claude Code transcript scans pre-filter with `grep` before `jq` and cache per-transcript candidates by path, mtime and size ([The map](docs/remote.md#the-map-what-runs-where-and-one-key-to-stop-it)).
- **Documented Eternal Terminal (`et`) alongside mosh** for TCP-only networks and native scrollback ([Remote and Mobile](docs/remote.md#mosh-for-flaky-networks)).

### Fixed

- **`agents map` no longer lists internal tool or test ports as preview servers**: nested agent CLIs and daemons (such as `agy` run under Claude Code), test runners (`vitest`, `jest`, `pytest`, `playwright test`, `npm`/`bun` `test` and their children), lint/format daemons, language servers, build daemons, MCP servers and headless browsers stay out of Previews and dev servers (while remaining in `agents ports`, and real dev servers spawned by nested agents still appear) ([The map](docs/remote.md#the-map-what-runs-where-and-one-key-to-stop-it)).

## [3.34.5] - 2026-12-10

### Added

- **Default Spotlight exclusions for caches, package managers, agent dirs, and companion apps + `tuidev spotlight --fix`**: detects raw `mds_stores` entries inside dot-folders (`kMDItemFSName == '*'`), covers `~/Library/Caches`, `~/.cache`, coding-agent data dirs (`~/.claude`, `~/.codex`, `~/.gemini`, `~/.grok`, `~/.agy`, `~/.copilot`, `~/.cursor`, `~/.local/share/opencode`, `~/.paseo`, `~/.amp`, `~/.pi`), agent desktop app dirs, and extra package/version-manager caches (`~/.rbenv`, `~/.asdf`, `~/.sdkman`, `~/.volta`, `~/.sbt`, `~/.ivy2/cache`, `~/.nuget/packages`, `~/.pub-cache`, `~/.composer/cache`, `~/.gem`) with parent deduplication, and adds `tuidev spotlight --fix` ([Performance](docs/performance.md#1-spotlight)).

## [3.34.4] - 2026-12-10

### Added

- **`tuidev spotlight` and Spotlight exclusions in `tuidev perf --fix` (macOS)**: inspect Search Privacy exclusions, interactively pick indexed hotspots (`tuidev spotlight pick`), and add or remove folders from the command line (`tuidev spotlight add|remove|list`) via macOS's built-in JXA bridge over CoreServices `_MDCopyExclusionList` / `_MDSetExclusion` with readback verification and automatic System Settings fallback ([Performance](docs/performance.md#1-spotlight)).

## [3.34.3] - 2026-12-09

3.34.2 was tagged but never released: CI's shellcheck failed on its tests. This release carries its fix.

### Fixed

- The memory guard no longer reads as stalled for a moment after the Mac wakes from sleep: its heartbeat's age counts from the last wake. A `ps` snapshot that hangs under heavy memory pressure is now cut off after 5 s, so a look can't stall the guard ([agent-workflows.md](docs/agent-workflows.md#memory-guard-agents-mem)).

## [3.34.1] - 2026-12-09

### Added

- **`tuidev perf` expands macOS Spotlight and Time Machine coverage, discovers Spotlight hotspots, guides Search Privacy exclusions, and catches active daemon CPU spikes**: checks build caches (`GOCACHE`, Yarn, Deno, CocoaPods), Xcode/Simulator/Playwright/Cypress caches, container VM disks, version managers, worktree folders, and unexpected `~` Spotlight hotspots (`TUIDEV_PERF_HOTSPOT_MIN`); `tuidev perf --fix` offers a guided clipboard/Finder walkthrough with live `mdfind` verification, `.noindex` tips, and active `%CPU` spike detection (`>= 50%`, after the first hour). Leaving a worktrees folder, a container VM disk or Xcode's simulators out of Time Machine is a CONFIRM fix; stores and caches are SAFE. [Performance](docs/performance.md#let-tuidev-check)
- **`tuidev perf` finds the app data Spotlight keeps importing**: app folders in `~/Library/Application Support` with 1,000 or more indexed files changed in a week (browser profiles, Electron caches; from two apps it suggests the whole folder), toolchains outside `~`, and how many files changed beside every Spotlight finding; `corespotlightd` and `spotlightknowledged` count as Spotlight's CPU. [Performance](docs/performance.md#let-tuidev-check)

## [3.34.0] - 2026-12-09

### Changed

- **The prompt's pin marks run in dash where there is one** (`~/.local/bin/tuidev-sh`, a link every install and update points at `/bin/dash`, else `/bin/sh`): a repo subfolder's prompt drops from 17.6 to 10.3 ms on a Mac, about what it took without the marks. Starship falls back to `sh` where the link is missing. [Version pins in the prompt](docs/toolbox.md#version-pins-in-the-prompt)

### Added

- **`tuidev check` checks the prompt**: Starship 1.14 or later, the pin marks' shell link, and one mark drawn in a scratch project; `--fix` points the link again. [Checking the install](docs/updating.md#checking-the-install-tuidev-check)

## [3.33.0] - 2026-12-09

### Added

- **The prompt marks whether a project pins its runtime version.** After the Node, Ruby, Python (also under `uv run`, with its icon) and Java versions,  when a version file such as `.nvmrc` or `mise.toml` picks it,  when none does; Ruby's version is now shown, and Java's, Go's and Rust's only in a project's folder. [Version pins in the prompt](docs/toolbox.md#version-pins-in-the-prompt)

## [3.32.6] - 2026-12-09

### Fixed

- **`tuidev update` lists what its packs left for you to do by hand at the end**, as an install does; the packs it re-ran or added printed those steps only in passing. [Updating](docs/updating.md#everything-else-updatesh-does)
- **On macOS a plain `herdr-core` file in `~/.local/bin` is taken for your own build and left alone**, not updated as Herdr's release; on Linux, where the two can't be told apart, the update question says Herdr's release replaces it. [herdr-core](docs/updating.md#herdr-core)
- **`tuidev uninstall` removes a tool tree recorded under another `XDG_DATA_HOME`** instead of passing over it without a word. [Uninstall](docs/updating.md#uninstall)
- **herdr-core's Linux install no longer hands its report pipe to the binary it runs.**
- **A fresh Linux install no longer ends with "no sampler has run yet"**: the monitoring pack takes one sample as it enables the timer, as the LaunchAgent does on macOS, so the install's own check finds it. [Memory guard](docs/agent-workflows.md#memory-guard-agents-mem)
- **`tuidev uninstall` with no Herdr server running says how to unlink the `tuidev.link` plugin later**, instead of printing Herdr's JSON error. [Uninstall](docs/updating.md#uninstall)

### Changed

- **A full install was run for real on Linux**, on a Raspberry Pi 5 (Debian 13, with systemd) and in an Ubuntu 24.04 container: the herdr, herdr-core, Neovim and hunk releases installed with their sha256 checked, herdr-core's timer started a real core, `tuidev check` passed, `tuidev update` re-ran clean and `tuidev uninstall` removed them. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)

## [3.32.5] - 2026-12-08

### Fixed

- **`tuidev check --fix` no longer downloads missing tmux plugins**; with configs one release behind it re-applies configs only, as documented. [Updating](docs/updating.md)
- **`tuidev uninstall` keeps a file you put where tuidev's link was** (an nvim AppImage over `~/.local/bin/nvim`, say) and says so, instead of removing it in the tools step. [Updating](docs/updating.md)
- **A pack that `tuidev update` adds to a full install no longer starts a container runtime**; it installs it and prints how to start it, as an update does for the packs you had. [Profiles](docs/profiles.md)
- **herdr-core's install checks the signature of the binary it runs as well as `Herdr Core.app`'s.** [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)

### Changed

- **The pack's first install of herdr-core is checked against the real release** on a Mac. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)

## [3.32.4] - 2026-12-08

### Changed

- **herdr-core's update through tuidev is checked on a real Mac.** `tuidev update` from 3.32.1 to 3.32.3 left `tuidev check` with no warnings, and `tuidev update --packages` updated a herdr-core from Herdr's installer from 0.1.21 to 0.1.23 and restarted its core. The pack's first install on a clean machine is still open. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)

## [3.32.3] - 2026-12-08

### Added

- **`--pack herdr-core` installs herdr-core.** It follows Herdr's own install steps without piping its script into a shell: the release manifest from `releases.herdr.dev`, the archive checked against its sha256, and on a Mac only `Herdr Core.app` after `codesign` accepts Herdr's signature. `tuidev update --packages` runs `herdr-core update`, and `tuidev uninstall` never removes one a core runs from. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)
- **Neovim and hunk on Linux.** Where the package manager has no hunk or only an nvim older than 0.11.2, the packs install the upstream release, checked against its GitHub digest and swapped in whole. `docs/nvim.md` (removed in 4.0.0)

### Fixed

- **`tuidev check` no longer says the configs are a release behind after an update.** An update that stops before its configs (`--repo`, a pull by hand, a failed step) now says so and how to finish, and `tuidev check --fix` runs `tuidev update --configs` for you, configs only: no package step, release download or sudo. [Updating](docs/updating.md)
- **Herdr's checks heal themselves.** The sampler rebuilds a detection override Herdr's newer manifests left behind, `tuidev check --fix` hands a Herdr server on an old binary over (and attests a herdr it installed), and an update re-syncs both. [Agent detection overrides](docs/agent-workflows.md#agent-detection-overrides)
- **A full install picks up packs added to `--profile full`.** `tuidev update` installs them, except those you left out with `--without`. [Profiles](docs/profiles.md)
- **A failed `notify.sh` install is reported again**, and copying `tuidev` or `notify.sh` can no longer stop an update before it records its version. [Updating](docs/updating.md)

## [3.32.2] - 2026-12-08

### Changed

- **`--profile full` installs every pack.** Herdr's phone app (`herdr-core`), Neovim, Vim, hunk and the container sandbox join it; `tuidev update --check` offers them to an existing full install, and `--without NAME` still leaves one out. A full install now starts a container runtime (Podman's VM when no runtime is there), which `tuidev update` no longer restarts once you stop it, and herdr-core's login job; herdr-core itself still comes from Herdr's installer. [Profiles](docs/profiles.md)
- **The orchestration policy's approval rule is narrower.** Dependencies, public interfaces, module boundaries and business rules stay your call; design inside the task's scope is the agent's. `docs/orchestration.md` (removed in 4.0.0)
- **The Sonnet implementor drops its stop-early line.** Sonnet 5.5 checks in early at `low` effort, and this agent runs at `medium`; its stay-in-scope line stays. `docs/orchestration.md#why-it-looks-like-this` (removed in 4.0.0)

### Fixed

- **A dropped file that gets no answer is no longer silent.** When the watcher's machine doesn't answer in time, the session is told the file may be there and how to ask for it. [Drop a file](docs/remote.md#drop-a-file-onto-a-session-on-another-machine)

## [3.32.1] - 2026-12-08

### Fixed

- **The agy detection override reaches named Herdr sessions and XDG folders.** Every running session reloads it, not only `default`, and its paths follow `XDG_CONFIG_HOME` and `XDG_STATE_HOME` as Herdr's do. [Agent detection overrides](docs/agent-workflows.md#agent-detection-overrides)

## [3.32.0] - 2026-12-08

### Added

- **Herdr reads agy 1.5's swarm approvals and compact permission dialogs as blocked.** The herdr pack keeps an agy detection override, built from Herdr's remote manifest plus tuidev's rules. It rebuilds the file when the remote changes and drops it once the remote covers the shipped screen captures. [Agent detection overrides](docs/agent-workflows.md#agent-detection-overrides)

## [3.31.5] - 2026-12-07

### Fixed

- **Menu bar views and clicks, Herdr's plugin, `tuidev palette`, and `agents` background jobs include `~/.local/bin` and Homebrew on `PATH`.** SwiftBar, Herdr launched by launchd/systemd, and non-login SSH inherit minimal `PATH`s, breaking post-update health checks, `Jump to session` (`tmux`/`herdr`/`jq`), and `fzf`/`glow` views. [Menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)

## [3.31.4] - 2026-12-05

### Fixed

- **Notifications skip the banner where there is no desktop session.** On a Mac account with no desktop login, `notify.sh` waited 5 s for terminal-notifier and counted the timeout as a banner, so ntfy never pushed; a headless Linux box tried `notify-send` the same way. Both now go straight to ntfy ([Notifications](docs/agent-workflows.md#notifications)).

## [3.31.3] - 2026-12-04

### Fixed

- **`tuidev theme NAME` no longer leaves its staging folder in the temp directory.** The cleanup ran after the folder's name was gone. [Themes](docs/CHEATSHEET.md)

## [3.31.2] - 2026-12-04

### Fixed

- **Fans: an update with no terminal to ask for the password names `tuidev install --pack cooling`** instead of a raw sudo line, and a daemon installed by hand from the same build counts as current in `tuidev check`. [Fans](docs/agent-workflows.md#fans---pack-cooling)
- **Completion dirs: `tuidev check --fix` no longer reports a failed repair when the only dirs left are root's**; their `sudo chmod go-w` stays as the Fix. [Checking the install](docs/updating.md#checking-the-install-tuidev-check)
- **A missing `tuidev`, `secret` or `sbx` is one failure in `tuidev check`, not two.** When the file this install put in `~/.local/bin` is gone, Runtime reports it with its repair and the group's "on PATH" row becomes a note. [Checking the install](docs/updating.md#checking-the-install-tuidev-check)
- **`tuidev check` notes a Ghostty `theme = NAME` of yours that tuidev's colours override.** tuidev's block sets the colours itself, and Ghostty lets those win over a theme; the note is not counted. [Checking the install](docs/updating.md#checking-the-install-tuidev-check)

### Changed

- The menu-bar pictures and clip (`docs/assets/menu*.webp`, `menu.gif`, `clips/menu.*`) are re-rendered from the current menu.

## [3.31.1] - 2026-12-04

### Fixed

- **`tuidev check` and `agents doctor` on an SSH-only account no longer fail the sampler on newer macOS.** launchd there answers "is there a desktop session" with error 125 ("Domain does not support specified action"), which was not read as "no desktop login"; the sampler, memory guard and LaunchAgent rows now skip with that reason. [Health checks](docs/updating.md)

## [3.31.0] - 2026-12-04

### Added

- **`agents mem mute NAME`: no size warning about a program you know about.** It names a program, not a process, acknowledges the size it holds now and stays quiet only up to the larger of 1.5 times that and 2 GB more; the stop size, fast growth and critical memory pressure are never muted, and a mute ends 30 days after it last applied (`--for 7d`, `--forever`; `agents mem mutes`, `unmute`; `AGENTS_MEM_IGNORE` for a settings file). [Muting a program](docs/agent-workflows.md#muting-a-program-you-know-about)
- **The menu is the front door.** Settings… is always at the top level, with the switches people flip (memory guard, desktop apps, auto-reap, start at login) and a commented `agents.conf` written when there is none; Guide explains the menu and checks the install; one line says `tuidev X.Y.Z · all good` or the first problem, repaired by a click. [Menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)
- **SwiftBar starts by itself**, at the end of the install and at every login, through the pack's own LaunchAgent (`dev.tuidev.swiftbar`); `AGENTS_BAR_LOGIN=0` turns it off and `tuidev uninstall` removes it. [Menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)
- **`agents config set KEY VALUE`** changes one validated line of `agents.conf` and keeps the rest; `agents config get KEY`, `--template`; `agents doctor` adds the menu plugin and SwiftBar-at-login rows on macOS. [Settings](docs/agent-workflows.md#settings-configagentsconf)
- **One fix flow for the audits: `--fix`, `--fix --yes`, `--dry-run`, `--agent`** on `tuidev perf`, `tuidev disk`, the new `tuidev mem` (memory guard, leftover processes) and `tuidev tune` (all three). Every fix is SAFE (`--yes` may run it), CONFIRM (a yes typed at a terminal, one at a time) or NEVER (printed with the reason); each is logged with its undo and measured again. [Performance](docs/performance.md#fixes)
- **`--agent` hands the findings to your agent CLI, when you say so.** It writes a prompt (paths, sizes and commands; no file contents) and prints `claude "$(cat FILE)"`; it starts the CLI only after a yes at a terminal, in its usual asking mode, never with a bypass flag. `TUIDEV_DISK_AGENT` is replaced by `AGENT_HANDOFF_CLI`. [Performance](docs/performance.md#hand-off-to-an-agent)
- **The installer says what in your own zshrc clashes with its block**: before it writes `~/.zshrc` it reads your zsh startup files (never runs them) and lists each clash with its file, line and which of the two wins; `--dry-run` and `tuidev check` show the same list. [An existing zshrc](docs/profiles.md#an-existing-zshrc)
- **`tuidev install --agent-merge`**: after the normal install, writes a prompt with those findings and prints the command that hands it to Claude Code or Codex, with no mode flags, the way `tuidev perf --agent` does; tuidev starts nothing and sends nothing. [An existing zshrc](docs/profiles.md#an-existing-zshrc)
- **Herdr: `Ctrl+b Ctrl+b` sends a literal `Ctrl+b`** to the program in the pane (Claude Code's "run in the background"), now in the [cheatsheet](docs/CHEATSHEET.md#herdr---pack-herdr).
- **Notifications name their project and can be quietened.** A banner reads "Permission in billing"; `AGENTS_NOTIFY_QUIET="22:00-07:00"` and `AGENTS_NOTIFY_OFF="idle teammate"` silence hours or kinds, and a stop by the memory guard and critical memory pressure always show. One table lists every banner and its off switch ([every banner](docs/agent-workflows.md#every-banner), [volume](docs/agent-workflows.md#volume-quiet-hours-and-kinds)).
- **Menu: "Mute warnings for NAME"** on a memory warning, and Settings lists the muted programs with Unmute; `agents tsv` gains `mutes` and `mute` rows ([muting](docs/agent-workflows.md#muting-a-program-you-know-about)).
- **`agents CMD --help`, `agents --version`, `agents mem status`.** Every command prints its part of the help, and refuses an option or argument it does not take with one line and exit 2 ([agent-workflows.md](docs/agent-workflows.md#what-runs-agents---pack-monitoring)).
- **`tuidev remote-status`** shows SSH, Tailscale and tmux without sudo ([remote.md](docs/remote.md)).
- **`tuidev theme` also themes fzf and glow**, through a tuidev-owned `shell.d/theme.zsh` fragment and no change to your `.zshrc` ([theming.md](docs/theming.md#fzf-and-glow-a-shell-fragment)).
- **The palette lists the newer commands** (`agents mem mutes`, `agents config`, `agents bar guide`, `tuidev remote-status`), and a test checks every row's command exists ([updating.md](docs/updating.md)).

### Changed

- **`cd` is the shell's own and never jumps; `z` says where it went**, and a failed `cd` names where `z` would go. To keep zoxide as `cd`, put `zoxide init --cmd cd` or `alias cd=z` in `~/.zshrc.local`. [Moving between directories](docs/CHEATSHEET.md#moving-between-directories)
- **The grey suggestion skips a history `cd` only when its directory can be read off the line and is not there**; anything it can't read is offered, and the walk back through history is bounded. [Moving between directories](docs/CHEATSHEET.md#moving-between-directories)
- **`--fix --yes` runs less, and nothing runs `sudo`.** `brew cleanup`, `go clean -modcache`, `playwright uninstall`, `fnm uninstall` and `uv python uninstall` now need a typed yes; `sudo pmset` and the inotify drop-in are printed, not run. `--all` and `--heavy` still parse and mean `--fix`. [Performance](docs/performance.md#what---fix-runs)
- **Spotlight exclusions are listed to paste, not automated.** macOS has no command for the Search Privacy list, so `tuidev perf` prints the Settings path and the folders, one per line. [Performance](docs/performance.md#1-spotlight)
- **Ghostty: `Cmd+P` now comes with `--pack herdr`, and the global quick-terminal key is no longer bound.** `Cmd+P` types Herdr's prefix (a literal `Ctrl+b` in any other program), and a global ``Ctrl+` `` is taken from every app. To get a key back, add it to `~/.config/ghostty/config` outside tuidev's blocks: `keybind = cmd+p=text:\x02a` or `keybind = global:ctrl+grave_accent=toggle_quick_terminal`. [Cheatsheet](docs/CHEATSHEET.md#macos-hotkeys-desktop-profile)
- **git: tuidev no longer sets `push.followTags`.** A plain `git push` pushed annotated tags too, and a pushed tag can be a release. The update unsets it where tuidev set it and it is still `true`; to keep it: `git config --global push.followTags true`. [git defaults](docs/profiles.md#git-defaults)
- **The login shell change can be undone.** The installer records the shell its `chsh` replaces, and `tuidev uninstall` prints the command that puts it back; the README's "What it changes on your machine" now lists the Ghostty block, the global git keys and the login shell. [Uninstall](docs/updating.md#uninstall)
- **Menu: one click stops only what is safe to stop.** Anything `agents reap` classes as "check first", and every session, hog or duplicate stop, opens `agents kill|term|reap --all` in your terminal, which asks first ([menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)).
- **Menu: rows that only refreshed now open their view** (`agents stale`, `hogs`, `why`, `watch`, `map`, `mcp`…) or are plain text ([menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)).
- **`agents config --edit` opens `$VISUAL`, then `$EDITOR`**, then the system editor ([settings](docs/agent-workflows.md#settings-configagentsconf)).
- **Shell defaults no longer change what standard commands do.** `cat` at a terminal is plain `bat` with no pager, `tree` with arguments or in a pipe is the real `tree`, `$EDITOR` and `$VISUAL` are set only while empty, and open shells no longer share history live (`INC_APPEND_HISTORY_TIME` replaces `SHARE_HISTORY`; add `setopt SHARE_HISTORY` to `~/.zshrc.local` to keep it). Every option the block sets is listed in [docs/CHEATSHEET.md](docs/CHEATSHEET.md#shell).
- **git: tuidev no longer sets `rebase.updateRefs`.** `tuidev update` unsets it where the manifest shows tuidev set it and it is still `true` ([docs/profiles.md](docs/profiles.md#git-defaults)).
- **`tui-check` runs `tuidev check`**, the health check of what is installed; it used to run `tuidev update --check`. `remote-status` in the shell is `tuidev remote-status` and no longer asks for sudo ([docs/CHEATSHEET.md](docs/CHEATSHEET.md#shell)).

### Fixed

- **The zsh block loads beside lines that used to break it**: an alias named like one of its functions (`mkcd`, `bench`) no longer stops zsh reading `~/.zshrc`, Starship and fnm start once per shell, and a larger `HISTSIZE` or `SAVEHIST` is never lowered. [An existing zshrc](docs/profiles.md#an-existing-zshrc)
- **A read-only `~/.zshrc`, and a `ZDOTDIR`, are respected**: a read-only file with a managed block is never rewritten (install and `tuidev update --configs`), a `ZDOTDIR` setup is detected, and an editor terminal's temporary `ZDOTDIR` is ignored; each ends the run with the one line to add yourself. [An existing zshrc](docs/profiles.md#an-existing-zshrc)
- **A read-only file keeps its block when tuidev would remove one too, and under sudo**: read-only is the owner's write bit, and uninstall says to remove the block by hand ([an existing zshrc](docs/profiles.md#an-existing-zshrc)).
- **`tuidev update --configs` removes only the old copy of a block's lines outside it**: your lines around it stay, a link stays a link, and a read-only file or `--dry-run` writes nothing ([updating.md](docs/updating.md#everything-else-updatesh-does)).
- **The zshrc probe reads tuidev's own lines as tuidev's** even with broken markers, knows what follows a `ZDOTDIR` file's `source ~/.zshrc`, and follows linked sourced files and oh-my-zsh's fzf and zoxide plugins. A read-only zshrc that already loads tuidev gets a note, not a to-do, and an `alias cd` or `zoxide init --cmd cd` above the block is a warning, so an update shows it ([an existing zshrc](docs/profiles.md#an-existing-zshrc)).
- **git defaults see a key in `~/.config/git/config`** beside a `~/.gitconfig`, so a default is no longer written over a value of yours there; the two unset migrations and uninstall read both files ([git defaults](docs/profiles.md#git-defaults)).
- **An update over SSH no longer reports the background jobs as failed**: with no desktop login for the account, the sampler, memory guard, link watcher and menu job are put in place and one line says they start at the next login. [Updating](docs/updating.md)
- **`_ZO_ECHO` goes only to `zoxide init`** and is no longer exported to child shells. [Moving between directories](docs/CHEATSHEET.md#moving-between-directories)
- **`agents` views say when they cannot read the process table** and exit 1, instead of printing nothing and exiting 0 ([agent-workflows.md](docs/agent-workflows.md#what-runs-agents---pack-monitoring)).
- **Keys typed while an audit, an update or an uninstall works no longer answer its next question**, so a stray `y` cannot start an agent or a fix ([fixes](docs/performance.md#fixes)).
- **The agent hand-off starts the agent from the handoff folder and no longer promises that it asks before each change**: that is up to the agent's own permission settings, and the prompt tells it to ask. Prompts fence the findings as data and write control characters in names found on disk as `?` ([hand-off to an agent](docs/performance.md#hand-off-to-an-agent)).
- **A fix that fails is counted and logged as failed**: a git setting that could not be written is no longer "applied", a dry run no longer says Time Machine skips a store, and an audit's exit status no longer depends on the hand-off ([fixes](docs/performance.md#fixes)).
- **`tuidev mem --fix` shows the whole list of leftovers and stops nothing when that list changed after you saw it** ([memory](docs/performance.md#memory)).
- **`tuidev disk` removes only CocoaPods' public `master` and `trunk` spec repos**; one added with `pod repo add` is never touched. Unsetting a global `core.fsmonitor` now asks, since it undoes a setting you chose ([disk](docs/performance.md#disk)).
- **Inside `tuidev update --perf` the open-files fix is advice for after the run**, not a second update started against the first one's lock, and a fix that asks is offered even when there is no safe one ([fixes](docs/performance.md#fixes)).
- **`tuidev check` says what does not apply here**: packs the install never chose, and, on a Mac account with no desktop login, GUI apps, LaunchAgents and the sampler or guard waiting for the next login, print one `not applicable here` line, counted apart and never a warning or failure. Rectangle is optional ([checking the install](docs/updating.md#checking-the-install-tuidev-check)).
- **A failed line in `tuidev check` names a `Fix:` you can paste**, once per section (also in `--brief`), with the command that puts `tuidev` back on PATH first when it is missing ([checking the install](docs/updating.md#checking-the-install-tuidev-check)).
- **Insecure zsh completion directories repair themselves**: `tuidev install` and `tuidev check --fix` take group and other write off the ones you own, and off root's only through a sudo that can ask, else a to-do; a directory another user owns is only noted. The completion cache is then removed, so a new terminal loads the skipped completions ([checking the install](docs/updating.md#checking-the-install-tuidev-check)).
- **Herdr: a failed install says why once** (download, checksum, platform, plugin link) and leaves one `tuidev install --pack herdr` to-do; `tuidev check` says why herdr is unusable and whether `ctrl+b a` and Ghostty's Cmd+P open the palette ([herdr](docs/agent-workflows.md#herdr-which-agent-needs-you---pack-herdr)).
- **Fans: a fan the daemon has just taken shows as `starting (target N rpm)`** in `agents cool` and the menu instead of 0 rpm, and a held fan that reads stopped for 30 s in a row is given back to macOS, with the reason, and retried after 5 minutes. The fan daemon is rebuilt for this, which asks for your password once ([fans](docs/agent-workflows.md#fans---pack-cooling)).
- **Prompt: Starship shows the Node version only inside a Node project** (`package.json`, `.nvmrc` or `.node-version`), not for a loose `.js` file nor in a Bun or Deno project ([toolbox.md](docs/toolbox.md)).
- **`agents doctor` no longer reports the sampler and memory guard as failed on a Mac account with no desktop login**; they are skipped with "launchd starts it at your next login" ([agents doctor](docs/agent-workflows.md#is-it-running-agents-doctor)).
- **`tuidev mem` reads the memory guard when another `agents doctor` row failed**, and with no guard installed it names `tuidev install --pack monitoring` ([memory](docs/performance.md#memory)).
- **Each command's `--help` names the command you typed**: `tuidev perf|disk|mem|tune|check|update --help` no longer print script paths, and `tuidev update --help` says that no mode updates tuidev itself ([updating.md](docs/updating.md)).
- **An install's `--dry-run` no longer runs the performance check on the machine before its plan**, and a real run no longer counts performance findings as the install's warnings ([performance.md](docs/performance.md#let-tuidev-check)).
- **`tuidev update --check` and `--dry-run` end with "nothing was changed"**, not "Update Complete"; `get.sh` without a terminal prints the full command to copy for `--yes` ([updating.md](docs/updating.md#installed-with-getsh-or-from-a-clone)).
- **An update no longer reopens a SwiftBar you quit**: it rewrites the login job's file instead of reloading it, and over SSH the pack no longer says SwiftBar starts now ([menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)).
- **`agents config set`: two at once no longer lose one**; a value the file already has is not rewritten, and a trailing `# comment` on the line is kept ([settings](docs/agent-workflows.md#settings-configagentsconf)).
- **On a shared Mac, another user's SwiftBar no longer keeps yours from starting**, and with `AGENTS_BAR_LOGIN=0` the menu and `agents doctor` say tuidev does not start it at login, not that nothing does ([menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)).
- **Memory guard: a program re-muted at a lower size is warned about once past that ceiling**, and `agents mem mute` says how many running processes the mute covers ([muting](docs/agent-workflows.md#muting-a-program-you-know-about)).
- **A Settings switch in the menu that fails says why** in a notification (a read-only `agents.conf`, or the environment overriding it), and "Reap safe to stop (N)" and the one-click "Kill tree" check each tree again at the click and leave alone what is no longer safe ([menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)).

## [3.30.1] - 2026-12-04

### Fixed

- **A fan daemon that could not be reinstalled**: `tuidev-fan install` started the new daemon while the old one was still stopping, and `launchctl` refused it; it now waits for the old one. The next `tuidev update` rebuilds the root daemon and asks for your password once ([docs/agent-workflows.md](docs/agent-workflows.md#fans---pack-cooling)).
- **A false "can't hand the fans back"**: a fan macOS already runs can read mode 3, and the daemon's hand-back wrote to it and reported the SMC's refusal; only a fan that reads manual is written now.

## [3.30.0] - 2026-12-04

### Added

- **A host Rex knows is one of your machines**: `agents map`, `agents board`, `agents ports` and the menu list it like a Herdr machine (once, when it is both), `enter` on a session there shows its pane in Rex on this Mac, and `agents map --rex MACHINE PID` prints the join key with its `rex_host`. `AGENTS_REX_HOSTS=0` turns it off; the link watcher follows a Rex host only when Herdr or `AGENTS_REMOTE_HOSTS` names it too. [Rex hosts](docs/remote.md#rex-hosts)
- **A Rex join key in `agents json` and `agents tsv`**: each agent carries `rex_session` and `rex_block`, the ids Rex gives the terminal it runs in (null outside Rex), next to `herdr_pane` and `session_id`; the `ident` record gains the same two fields. [The JSON schema](docs/agent-workflows.md#json-schema)

### Changed

- **A click on a session in the menu goes to the session**: a session's row, and its share of a job, ran Open in Finder; it now runs Jump to session. The folder stays in the submenu (Copy path, Open in Finder). [The menu bar](docs/agent-workflows.md#what-runs-agents---pack-monitoring)

### Fixed

- **A test's port is not a preview**: `agents map` and the menu's Machines row listed what a test run listens on (the `httptest` servers of a `go test -race ./...`, six rows of `PKG.test` on ports that live for seconds) under Previews and dev servers. A listener that belongs to a test run (`go test`'s and `cargo test`'s binaries, `node --test`, what they start) is no longer one; `agents ports` still lists it. [What counts as a preview](docs/remote.md#the-map-what-runs-where-and-one-key-to-stop-it).
- **No "waiting for your input" while a session waits for its own command**: Claude Code sends its idle notification a minute after every turn end, also while a background command the session started still runs and will wake it. New `Stop` and `StopFailure` hooks (`notify.sh --turn-end`) note those commands, and the banner, the toast and the `done` wait are held back for up to 10 minutes of a command's run (`TUIDEV_NOTIFY_BG_WAIT`; `0` for the old behaviour); permission prompts and questions always show. A held notification is not lost: it shows a few minutes later when no command's end woke the session (a dev server never ends). [A session that waits for its own command](docs/agent-workflows.md#a-session-that-waits-for-its-own-command)

- **Fan modes that did nothing on an M1 Mac under macOS 27**: there the SMC has no `Ftst` flag and hands a fan over only after repeated mode writes, and the daemon gave up after one. It now repeats the write on every Mac, and when macOS still keeps the fans (or the daemon can't read the temperature, or can't hand the fans back), `agents cool` (exit 1) and the menu's Fans line say so and why, where they showed the mode as if it applied. Switching the mode retries at once, and a takeover that gives up hands every fan back whatever it reads. The fix needs the root daemon rebuilt, so the next `tuidev update` asks for your password once; without it the old daemon keeps running, and `agents cool` says so. [Fans](docs/agent-workflows.md#fans---pack-cooling)

## [3.29.3] - 2026-12-04

3.29.2 was tagged but never published (a test failed on Linux); this is that release.

### Fixed

- **A memory warning is said once per process**: the guard forgot a process whose RSS fell out of its view (a VM or JVM whose memory is mostly compressed) and warned about it again each time it came back, and again at every crossing for one sitting at the warning size. It now keeps what it said while the process lives. [The memory guard](docs/agent-workflows.md#memory-guard-agents-mem)
- **A click goes to a session in Rex**: `agents jump` (a clicked notification, the menu's rows) took a session in a Rex terminal for one in an app called "Rex Server" and opened nothing. It now selects the session's tab and pane with `rex focus` and brings Rex forward on that session. [One process in detail](docs/agent-workflows.md#one-process-in-detail-show-jump-peek-pick)

## [3.29.1] - 2026-12-02

### Added

- **Desktop app monitoring in `agents` and SwiftBar**: watches active and recently finished local Codex Desktop and Antigravity Desktop conversations by default (`AGENTS_DESKTOP=1`, never cluttering `Parked`), surfacing them across `agents watch`, `agents ls`, `agents json` (`desktop`), and the SwiftBar menu with app-focus jump (`agents jump --app`) and directory actions (`Copy path`, `Open in Finder`). A stale server whose program lives in a temp directory (`temp-orphan`, a leaked test fixture) is `safe to stop`: `agents reap` stops it, auto-reap never does. [Agent workflows](docs/agent-workflows.md)
- **`--suggest-key right|tab`: Tab can accept zsh's grey suggestion.** The installer asks once at a terminal (default: Right-arrow, as before), records `suggest_key=` in the profile and names the active key in its Quick-Start; with `tab`, Tab completes when no suggestion shows. Shift-Tab now goes back in the completion menu. [Cheatsheet](docs/CHEATSHEET.md#shell) · [Profiles](docs/profiles.md)

### Changed

- **No banner when auto mode denies a tool call**: the shipped Claude Code settings drop the `PermissionDenied` `notify.sh` hook (nothing to act on; the approval and input banners stay), and a migration removes it from an edited `~/.claude/settings.json`. [Notifications](docs/agent-workflows.md#notifications)
- **An app that only holds memory is no longer flagged**: a process past `AGENTS_MEM_WARN` outside every agent tree (an IDE, a browser, a system service) is listed last and plainly among the hogs: nothing red, not counted in `agents`, no board warning, no memory-guard notification or incident, and the menu still idles. `agents json`'s hogs gain `agent_pid` and `quiet`; in an agent tree nothing changes. [Agent workflows](docs/agent-workflows.md#what-runs-agents---pack-monitoring)

### Fixed

- **A phone mirror's follower ends with its terminal under bash 5.3.0 to 5.3.9**: its hangup trap waits for `herdr agent wait` by pid, where a bare `wait` could spin forever and leave the pane's file. [Phone](docs/remote.md#herdrs-phone-app-agents-hc)
- **No Script Editor banner on top of a Herdr toast, and a failing terminal-notifier is reported**: `notify.sh` falls back to `osascript` only when nothing else showed the notification, and records a terminal-notifier that fails (macOS has its notifications turned off) for `tuidev check`, which warns with the fix. [Notifications](docs/agent-workflows.md#notifications)

## [3.29.0] - 2026-12-01

### Added

- **Toggle wizard and `--without NAME`**: `tuidev install` shows a checklist of packs (detected ones badged) and `--without NAME` leaves one out; the exclusions persist per profile in `~/.config/tuidev/profile` and `tuidev check` and `tuidev update` honor them. [Profiles](docs/profiles.md)
- **End-of-run summary and Quick-Start guide**: every install ends with what was installed, found and kept, and a guide for the packs it ran. [Profiles](docs/profiles.md) · [Quick start](docs/QUICK_START_GUIDE.md)
- **`tuidev docs [TOPIC]`**: reads the shipped docs without a clone, and is in the palette. [Updating](docs/updating.md)
- **Two-tier `tuidev disk --fix`** (`--all`, `--pick`): Tier 1 runs each tool's own cache command; Tier 2 adds Homebrew, the Go module cache, dangling container images, caches with no cleanup command, idle repos' ignored build folders, fnm's dead links and clean worktrees. What cannot be undone runs only after a yes typed at a terminal, which `--yes` never gives; no tier uses `sudo`. [Performance & Disk](docs/performance.md#what---fix-runs)
- **Two-tier `tuidev perf --fix`** (`--all`; no `--pick`): Tier 1 needs no `sudo`; Tier 2 adds `sudo pmset`, the Linux inotify drop-in, `tuidev update --configs` for the open-files limit and snapshot thinning, the last two only after a typed yes. [Performance & Disk](docs/performance.md#let-tuidev-check)
- **`tuidev disk --json` gained `tier`, `heavy_offered` and `needs_terminal`** per item. [Performance & Disk](docs/performance.md#disk)

### Changed

- **A no-flag `tuidev install` with no terminal on an existing install re-runs the recorded profile** instead of the default. [Profiles](docs/profiles.md)
- **A pack that fails no longer stops the install**: packs run to completion and the summary reports them "with warnings". [Profiles](docs/profiles.md)
- **`tuidev disk --fix` can remove worktrees and ignored build folders** in Tier 2 (both were report-only), only when clean, idle and ignored by git, and checked again right before. [Performance & Disk](docs/performance.md#disk)

### Fixed

- **Pre-existing apps and tools are detected and kept**: `.app` bundles in `/Applications` and `~/Applications` and binaries already on `PATH` (Linux packages) are no longer reinstalled or reported as failures. [Profiles](docs/profiles.md)
- **The GitHub token used for release lookups stays out of the process list**: it reaches curl on stdin, and a call GitHub rejects with it (HTTP 401 or 403) is retried once without. [Updating](docs/updating.md)
- **A Python `yq` on `PATH` is no longer taken for mikefarah's** under any package manager, and pacman installs `go-yq`. [Profiles](docs/profiles.md)
- **Herdr install diagnostics, and `tuidev check` without GNU `timeout`.** [Profiles](docs/profiles.md)
- **A dry run or plain audit no longer creates `~/.npm`**: npm is asked for its cache folder only when it exists. [Performance & Disk](docs/performance.md#disk)

## [3.28.0] - 2026-11-28

### Added

- **Interactive macOS prerequisite bootstrap and upfront checks**: `install.sh` activates on-disk Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`) and `~/.local/bin` automatically, and interactively offers to install missing Homebrew and Xcode Command Line Tools after explicit confirmation so a fresh Mac finishes in one pass. [Profiles](docs/profiles.md) · [Quick start](docs/QUICK_START_GUIDE.md)
- **Rich interactive installer menu, details view, and pack customization**: `tuidev install` explains what each profile brings, shows active packs on existing installs, adds `?` for full pack details, `1+`–`4+` / `5` to toggle optional add-ons (`nvim`, `vim`, `herdr-core`, `hunk`, `sandbox-container`), `--list-packs`, and a direct-run preview/confirm prompt. [Profiles](docs/profiles.md)
- **Automatic post-install and post-update health verification**: `tuidev check --brief` runs automatically at the end of `tuidev install` and `tuidev update` (opt out with `--no-check`), and `tuidev update` surfaces newly added profile packs plus a visible `tuidev whatsnew` reminder after upgrades. [Updating](docs/updating.md)

### Changed

- **`--profile full` now includes `remote` (Tailscale, mosh, SSH) and `fnm` (Node)** in addition to desktop, extras, and the agent packs. [Profiles](docs/profiles.md)

## [3.27.2] - 2026-11-19

### Changed

- **The docs tell one story and claim only what ships**: the vision, roadmap (done, next, not planned) and FAQ (how tuidev differs from Herdr, Rex and the CLIs' own features) are rewritten; the README, quick start and profiles are corrected. [Vision](VISION.md) · [Roadmap](docs/roadmap.md) · [FAQ](docs/FAQ.md)
- **The agent docs read in the order you need them**: agent workflows is about 40% shorter, remote opens with "anywhere", the cheatsheet is one line per key or command. [Agent workflows](docs/agent-workflows.md) · [Remote](docs/remote.md) · [Cheatsheet](docs/CHEATSHEET.md)
- **Reference docs checked against the code**: module and lib tables, sandbox settings and CI jobs are current. [Engineering](docs/engineering.md)
- **`agents --help` points at `agents config` for the settings keys**, which prints all of them; the help listed only some.

### Fixed

- **`agents config --edit` works on Linux**: it opens the file in `$VISUAL` or `$EDITOR`.

## [3.27.1] - 2026-11-19

### Changed

- **Claude's complex tier runs on Fable**; review stays on Opus, so a hard change is checked by a different model. `docs/orchestration.md#tiers` (removed in 4.0.0)

### Fixed

- **The docs record two checks on the real thing**: the five Codex roles each started on their pinned model on a paid plan, and a pane the phone app was still showing went back to full width when focused. `docs/orchestration.md#tiers` (removed in 4.0.0) · [Phone](docs/remote.md#herdrs-phone-app-agents-hc)

## [3.27.0] - 2026-11-19

### Changed

- **Agents' sandboxed commands (on Codex, every command) no longer see `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` or `OPENAI_API_KEY`**; the CLIs keep their own login. [Secrets](docs/secrets.md#what-an-agent-can-reach)
- **The palette always starts with the update**: "Check for a new release" asks now and offers it; the preview that changes nothing is "Preview an update". [Updating](docs/updating.md)
- **A dry run of the installer ends with "Dry run complete: nothing was changed"**, not "Installation Complete".
- **The install clip shows the one-line `curl … | bash` install**: both questions and the `p` preview, served offline from this checkout. [Tapes](docs/assets/tapes/README.md#the-clips)
- **Codex tiers follow OpenAI's current models**: GPT-6.2 Astra for complex changes and review, GPT-6.2 Sol for routine implementation, GPT-6 Luna for command runs and a new `explorer`. They need a paid plan that lists the 6.2 models. `docs/orchestration.md#tiers` (removed in 4.0.0)
- **Leaner agent instructions, checked by the tests**: `Explore`'s frontmatter is valid YAML now, Claude's read-only agents can't spawn editors, and every pin must be on one allow-list. `docs/orchestration.md#choosing-other-models` (removed in 4.0.0)

### Fixed

- **`agents hc` says whether a phone is connected now**, so an empty inbox points at the network, not the mirrors. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)
- **A pane the phone app still shows takes your desk's size back when you focus it** (`agents hc mirror fit`; `AGENTS_HC_MIRROR_FIT=0` turns it off). Tested with a stand-in viewer, not yet with the app. [Phone](docs/remote.md#herdrs-phone-app-agents-hc)

## [3.26.0] - 2026-11-19

### Added

- **`tuidev check` sees what runs, not only what is installed**: background jobs loaded, version drift, hooks that point at missing scripts, a stale manifest. `tuidev check --fix` repairs what it safely can. [Updating](docs/updating.md#checking-the-install-tuidev-check)
- **`agents doctor [--fix]`**: is the sampler sampling, the memory guard looking, the hooks calling this `agents`. [Agent workflows](docs/agent-workflows.md#is-it-running-agents-doctor)
- **A sampler of its own, with or without the menu bar**, and the views say when their data is old. [History](docs/agent-workflows.md#history-and-agents-report)
- **The memory guard runs on Linux too**, as a systemd user service. [Memory guard](docs/agent-workflows.md#memory-guard-agents-mem)
- **Short captioned clips**, rendered like the screenshots. [Tapes](docs/assets/tapes/README.md#the-clips)

### Changed

- **`agents reap` stops only what its verdict calls safe to stop**; `--all` takes the rest. [Flagged](docs/agent-workflows.md#flagged-is-it-safe-to-stop)
- **The credential list covers about 50 more paths** (CLI tokens, shell and REPL history, browser profiles), and more token variables are unset in agents' commands. [Sandboxing](docs/sandboxing.md#credentials-denied-under-strict-and-standard) · [Secrets](docs/secrets.md#what-an-agent-can-reach)
- **The memory guard warns before it stops on every Mac**, and stops a runner that keeps restarting a runaway worker. [Memory guard](docs/agent-workflows.md#memory-guard-agents-mem)
- **The installer ends with the steps your packs left to you**, numbered, and a warning count. [Quick start](docs/QUICK_START_GUIDE.md)
- **The README leads with the outcome**, and the quick start is one path from install to a waiting agent. [Quick start](docs/QUICK_START_GUIDE.md)
- **`agents statusline`, `bar poke` and the wait hooks start about twice as fast** (17 ms, was 32 ms). [Engineering](docs/engineering.md)

### Fixed

- **`tuidev update` says "not updated" and exits 1 when a download, pull or migration failed**, and only one update or install runs at a time. [Updating](docs/updating.md)
- **`tuidev update` in a clone no longer fails when a file disappears while it lists untracked files.**
- **`tuidev check` no longer fails inside an agent's sandbox**, and probes each pack for real. [Updating](docs/updating.md#checking-the-install-tuidev-check)
- **`agents report` prices Claude Fable 5.2, Mythos 5.2 and the new GPT-6 Codex models**, and says when a cost leaves tokens out. [API-equivalent cost](docs/agent-workflows.md#tokens-and-denials)
- **`agents why` names the memory a memory hog holds**, and `agents mem` no longer stalls on a hung probe. [Memory guard](docs/agent-workflows.md#memory-guard-agents-mem)
- **A phone mirror keeps reporting after Herdr was slow or restarted.** [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)
- **The docs claim only what ships**: plain Codex can read `~/.ssh` (`sbx` closes it), cleanup hooks act in auto mode, the Node heap limit does not stop a runaway. [Sandboxing](docs/sandboxing.md)

## [3.25.0] - 2026-11-18

### Added

- **See what your phone reaches, and keep a pane off it.** `agents hc ls` lists what Herdr's phone app lists from this machine: each herdr-core terminal with its name, whether it is hosted (and in which pane) or a mirror of a pane, its state as the core has it (`working`, `needs you`, `idle`, `finished`…) and its directory, then one line counting the agent panes of this machine's Herdr the phone cannot reach and why (opted out, mirrors off, not mirrored yet). It never starts a core and changes nothing; with no core running, or one that does not answer within 5 s, it says so in one line and exits 1. On the board, a session the phone reaches has a `☏` before its name (`@` without UTF-8; `phone=` in `AGENTS_GLYPHS` picks another) and its card says `on the phone: hosted in herdr-core as NAME` or `mirrored as NAME`; the board reads the menu bar's 30 s cache, so drawing it asks the core nothing, and without herdr-core or with nothing reachable it looks as before. `agents hc mirror off [PANE]` (this pane by default) ends a pane's mirror and keeps syncs from starting another until `agents hc mirror on [PANE]`; the board's `ctrl-p` has the same switch, and `agents hc mirror status` lists the opted-out panes. The list lives in the run dir and a sync drops panes Herdr no longer has, because a pane id does not outlive a Herdr restart. The palette's `Phone: status` row now runs `agents hc; agents hc ls`. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)
- **Herdr's phone app shows in the palette and the menu bar.** With herdr-core installed, `tuidev` lists `Phone: status`, `Phone: mirrors` and `Phone: start an agent here`, and the menu has one line: that herdr-core is up or, with mirrors on, how many agents are mirrored or that herdr-core is not running (a click opens `agents hc up`). A core that runs outside your desktop login on a Mac is a warning that names `agents hc up --restart`, which the menu never runs. Neither starts a core to look: the menu asks a running one one local question in the background, at most every 30 s.
- **herdr-core on an always-on Linux box.** `--pack herdr-core` on Linux installs a systemd user timer and service (`tuidev-hc.timer`, `tuidev-hc.service` in `~/.config/systemd/user`), enables the timer, and records both; `tuidev uninstall` disables the timer and removes them. The timer runs `agents hc up -q` shortly after your user manager starts and every 5 minutes, so you can start agents on a Raspberry Pi or a VM and pick them up from the phone with the laptop shut. herdr-core puts its server in a unit of its own, so the job ending, or the timer being stopped, never ends the core or its agents. A user manager runs without a login only with lingering on: when it is off, the pack prints `sudo loginctl enable-linger USER` (it never runs sudo). Without systemd (a container) it warns and says what to run by hand. On Linux the pack's last lines say to log Claude Code in with `claude` and `/login`, since there is no Keychain and a token exported in a shell does not reach a hosted agent. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)
- **herdr-core is started again if it stops, on macOS too.** The LaunchAgent `dev.tuidev.hc` now also runs every 5 minutes (`StartInterval`), not only at login. With a core running a run takes about 40 ms and changes nothing; with none, it starts one, so a core that crashed, or that you stopped with `herdr-core server stop`, is back within 5 minutes. `agents hc up` still never stops a core. A problem the job cannot fix, such as a core started over SSH on a Mac, is written to its log once and again only when it changes, not every 5 minutes. `AGENTS_HC_UP=0` in `agents.conf` turns the job off and keeps a core you stopped down; `agents hc up` by hand is not affected. `tuidev update` reloads the LaunchAgent with the new interval; no migration is needed.
- **Type `claude` in a Herdr pane and the phone picks it up (opt-in).** With `AGENTS_HC_AUTO=1` in `agents.conf`, a `claude` or `codex` typed in a Herdr pane is hosted in herdr-core by itself, as `agents hc run` would host it: it is in the pane, in Herdr's sidebar and in the phone's inbox, and outlives the pane. The herdr-core pack installs a shell fragment (`shell.d/hc-auto.zsh`) that defines the two functions only in an interactive shell in a Herdr pane with the setting on, so an agent's own shell keeps the real commands. `agents hc auto` hosts only an interactive start (no arguments, or options such a session takes) typed at the terminal, when herdr-core already runs and, on macOS, runs in your desktop login; anything else (`claude -p`, `--help`, a prompt, a subcommand, no core, a pane that sets its own API key, provider or proxy) runs as typed, with its exit status, about 20 ms later. A hosted agent gets the pane's directory and `PATH`, and only a few named variables besides (the locale, the editor, `CLAUDE_CONFIG_DIR`, `CODEX_HOME`): a token exported in the shell is not handed to a long-lived core terminal. `agents hc` says whether it is on. Off by default. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)

### Changed

- **An agent hosted in herdr-core finds its tools.** `agents hc run` now passes the pane's `PATH`, locale, editor, `CLAUDE_CONFIG_DIR` and `CODEX_HOME` to the agent, as automatic hosting does: a core that launchd or systemd started has their short `PATH`, where `node` or the agent itself may be missing. A core tuidev starts no longer inherits the `AGENTS_*` patterns that loading `agents` exports. Still never passed: any other variable of the shell, such as a token.
- **The palette renders its Markdown.** Cheatsheet and What's new open through the new `tuidev md [FILE]`: with `glow` installed (`--extras`) the page is rendered at the pane's width, tables and all, inside your pager; without it you get the file as written, as before.
- **A phone mirror is three processes, not four.** A mirror's shell stayed alive only to wait for its `herdr agent attach` and then end the follower that reports the agent's state. The attach now takes the shell's place, and the follower ends by itself: when the terminal hangs up, when the attach is gone, or when the terminal takes no more reports. Measured with `ps` on one mirror of an idle agent: 24 MB instead of 36 MB. A pane still gets its own size back when the phone stops looking. Mirrors stay experimental and off by default (`AGENTS_HC_MIRROR=1`). [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)

### Fixed

- **A notification never carries bash's own note.** Under load bash writes "child setpgid ...: Operation not permitted" when it starts a timed command; `notify.sh`'s time limit let that line through as if the command had said it (3.24.3 fixed the same in `agents`).
- **An update that changes Ghostty's config says to reload it.** Ghostty reads its config at start, so an open one kept its old keys (Cmd+P typed a `p` instead of opening the palette). When the `ui` pack changes the file while Ghostty runs, it now names the key: Cmd+Shift+, in Ghostty.

## [3.24.3] - 2026-11-18

### Fixed

- **A mirrored pane gets its size back when the phone stops looking.** When the last viewer of a mirror left, herdr-core gave the mirror's terminal its default size (200x120), the pane took it, and the agent's input ended up out of view; that was the fault behind 3.24.2's switch to opt-in. The mirror now notices its terminal back at the core's size and sets the pane's size again, from the pane's place in the layout as it is then. A mirror also starts at the size the pane's own terminal has, which can be a column less than its place. Mirrors stay experimental and off by default (`AGENTS_HC_MIRROR=1`). [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)
- **A busy machine no longer makes `agents` say "child setpgid".** Under load bash can print `child setpgid (N to N): Operation not permitted` when it starts a job, and the helper that puts a time limit on a command let that line through as if the command had said it (a quiet `agents hc mirror sync -q` then printed, which failed its own test now and then). The helper's own stderr is closed; the command's is untouched.
- **The phone tells your sessions apart.** A mirror in herdr-core was named after its directory, so three sessions in one project read as the same name three times in Herdr's phone app. A mirror is now named after its session's task title (`fix-login-redirect`), the directory only when there is none, and its terminal's title is set to the session's and follows it. The name is given when a mirror starts: one already running keeps its name until it is started again.

## [3.24.2] - 2026-11-18

### Fixed

- **Phone mirrors are off unless you turn them on.** 3.24.0 mirrored every agent pane of this machine's Herdr into herdr-core by default. A pane takes its mirror's size, and Herdr's phone app sets that size when it shows a terminal: after the phone looked at a session, the pane at the desk could stay at the phone's size (or herdr-core's 200x120), with the agent's input out of view. `AGENTS_HC_MIRROR` now defaults to `0` and the feature is marked experimental; the first sync after the update ends the mirrors the earlier default started, and the panes take their own size again. `agents hc mirror end` ends them by hand. `agents hc run` is not affected. [Herdr's phone app](docs/remote.md#herdrs-phone-app-agents-hc)

## [3.24.1] - 2026-11-18

### Fixed

- **Locks hold on Ubuntu 25.10 and later.** tuidev's locks trusted `mkdir` to succeed for one process only. The `mkdir` of uutils coreutils, which Ubuntu ships from 25.10, checks first and creates after, so two processes racing for a lock could both get it (measured: 459 of 3000 races). That is what let two update checks ask at once and two notices go out on CI's runner; the two fixes for those in 3.24.0 changed code that was not at fault. The update check's lock and its "already told you" record are now files that bash itself creates with noclobber (`O_EXCL`), and `agents`' own locks (history samples, events, Herdr tab names, the board, link watchers) are held by an exclusively created `holder` file. Stressed on Ubuntu 25.10 under load: 0 double holders in 400 races for each. A lock or record left by 3.23.0 or 3.24.0 is recognised and cleaned up.
- **`tuidev update --yes` updates.** With only `--yes` or `--dry-run` it opened the update menu, which a script cannot answer; found by the first real update from one release to the next (3.23.0 to 3.24.0, in a Linux container). Those two flags say how, not what: alone they now mean tuidev itself, as plain `tuidev update` does.
- **A Ctrl-click on a file link that can't open says why.** A link to a file that is gone, or of a kind a click doesn't open, used to do nothing you could see: the reason went to the plugin's stderr. It is now a notification ("that file is gone: board.gif").
- **The board names a busy app by its name.** Its warning line cut a command line at the first space, so a helper of an app whose name has one read as half of it ("Google at 98% CPU"). An app's process is now named after its bundle ("Google Chrome at 98% CPU").

## [3.24.0] - 2026-11-18

### Added

- **Pick up an agent from your phone: `agents hc run claude`.** Herdr's phone app lists what runs in herdr-core (`hc`), not what a Herdr TUI pane owns. `agents hc run CMD` starts the agent in herdr-core and puts the pane on it, so the same agent is in the pane, in the phone's inbox, and still running after the pane closes (`agents hc attach NAME` comes back to it). While a Herdr pane is on it, each status the agent reports to herdr-core reaches Herdr too, so the sidebar and tab names still say working, blocked and done.
- **The agents you already run show up on the phone by themselves.** While herdr-core is up, every agent pane of this machine's Herdr is mirrored into it (`agents hc mirror`): the phone lists it, typing there reaches the agent in the pane, and the inbox has its state. Herdr's events start and end the mirrors; `AGENTS_HC_MIRROR=0` turns it off.
- **`agents hc` and `agents hc up` keep herdr-core in your desktop login.** On macOS a core the phone starts over SSH runs outside it, and Claude Code there says "Not logged in" because it cannot reach the Keychain. `agents hc` says so, `agents hc up --restart` fixes it at the Mac, and `--pack herdr-core` starts the core at login (LaunchAgent `dev.tuidev.hc`) so the phone finds a good one. herdr-core itself comes from its own installer or Herdr's desktop app.

### Changed

- **The README and the workflows doc show the board.** `docs/assets/board.gif` (and `board.png`) is `agents board` over the demo's three made-up sessions, rendered by `make screenshots TAPES=board` from `docs/assets/tapes/board.tape`. For it the demo's Herdr stub can answer `herdr pane read` with made-up screens (`DEMO_PANES=1`), and the demo `agents` restarts itself, not the real one, for what a view reloads.

### Fixed

- **The board has its colors, and reads cleanly.** What fzf shows of `agents board` was printed without color (its list, header and right-hand side reach fzf through a pipe), so no tab looked active and a warning looked like any other line. Now the active lens and view are filled chips, a group's heading has its group's color, and the warning stands apart in the warning color. The lens tabs moved into the header, level with the right-hand side's, so there is no rule across half the window.
- **The board's pane preview is the session's output.** The end of a pane no longer shows the agent's own input box, prompt and status lines, the rules around them or the line naming the pane; a long line breaks between words where fzf can, and a rule is cut to the width instead of wrapping.
- **The board's list is laid out tighter.** Headings and rows share one left edge with an empty line between groups, the name and "what it does" columns are as wide as their widest entry, the folded parked line says `press . to show`, and the right-hand side takes 55% of the window (it was 46%), with as much of the pane as fits. The count of what runs under a session shows whenever the name still fits beside it, not only in a wide list.
- **One update notice per release, by construction.** `tuidev latest --notify` recorded what it had told you in a file it read, wrote and read again under a short claim; on CI's Linux runner three checks finishing together once notified twice. The record is now a directory, `~/.cache/tuidev/notified.X.Y.Z`: making it is the decision, and `mkdir` succeeds for one process only. A newer release's record replaces older ones, 3.23.0's `notified` file is honoured once and removed, and `tuidev uninstall` removes the new records too.
- **A slow machine no longer lets two update checks run at once.** A check that found the lock without a time in it waited a second and then took it over, assuming its holder had died. On a loaded CI runner the holder was only slow, and both asked GitHub. Such a lock is now left to its holder; one that has sat without a time for two minutes is removed for the next check.

## [3.23.0] - 2026-11-18

### Added

- **A board of every session, to glance at or to leave open.** `agents board` (**prefix+space** in Herdr, a popup over the pane you work in; prefix+shift+space for a tab) lists every session on this machine and your others by what you would do about it: Needs you with the longest wait first, To review, Working, the parked folded into a line. Each line is a name that stays, a word for what the session does now, since when, and a count of the sub-agents and commands under it. The right-hand side follows the cursor: why it waits, what runs under it, the end of its pane, its model, tokens and cost; → turns it to the Trace, what a Claude Code session did in order (prompts, edited files, commands with their exit code, sub-agents, questions), read from the end of its transcript. enter goes there and `-` comes back, to any pane; tab changes the lens (Attention, Tree, Machines), ctrl-p lists everything you can do with the row and beyond, `?` shows the keys, and the mouse works throughout. The board reloads when Herdr reports a change (through its own Unix socket, never a network port), with a 15-second timer behind it, and prefix+shift+space goes back to the board tab that is open instead of opening another. [The board](docs/agent-workflows.md#the-board-every-session-one-screen)
- **Cmd+P opens the palette, in Ghostty.** Inside Herdr, Cmd+P sends prefix+a (`keybind = cmd+p=text:\x02a`). Outside Herdr the keys go to whatever is in front: a shell moves the cursor and types `a`, and Claude Code takes `ctrl+b` as "run this in the background". To turn it off, add `keybind = cmd+p=unbind` below tuidev's block in Ghostty's config.
- **A one-line install, without git.** `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/get.sh | bash` downloads the latest release, refuses it unless its sha256 matches, every path stays inside one directory and it holds no symlink or hard link, asks what this machine should get, and asks once more before it changes anything; answer `p` for a dry run first. Flags after `bash -s --` skip the first question, and with no terminal it installs only with `--yes`. `get.sh` is about 230 lines and the only code that fetches tuidev. The release lives in `~/.local/share/tuidev`, the one before it beside it. A clone and `./install.sh` work as before. [Installed with get.sh, or from a clone](docs/updating.md#installed-with-getsh-or-from-a-clone)
- **The installer asks what this machine should get.** `./install.sh` with no flags on a terminal offers four choices (everything for agent work, shell and sandboxed agents, a headless box, just the shell) in place of a silent default; `./install.sh --choose` only asks and prints the flags. With no terminal the default is unchanged.
- **A `tuidev` command, on every install.** `tuidev update` gets the latest release (a download for a `get.sh` install, `git pull` in a clone), runs its migrations and re-applies its configs; `--check`, `--packages` and `--all` are the updater's other modes, `--rollback` goes back to the release before, and `tuidev whatsnew` prints what changed. `tuidev install --pack NAME`, `tuidev check`, `perf`, `disk`, `theme` and `uninstall` replace `cd` to the clone and `make`.
- **A palette of everything you can do.** `tuidev` on its own, or **prefix+a** in Herdr, opens a searchable list (who needs you, the map, the reports, limits, memory, the fans, the audits, themes, the cheatsheet), each row with the command it runs. It lists only what is installed.
- **You hear about a new release where you already look,** once per release: a row in the menu bar with Update now… and What changed, one Herdr toast, a line under `agents`, and **prefix+u** in Herdr, which shows the installed and the latest version and asks before it updates. Nothing updates itself. The check is one request a day to github.com for the latest release's tag, started only by something that already runs (a menu refresh, a Herdr event, `agents`), and `tuidev latest off` or `TUIDEV_UPDATE_CHECK=0` turns it off. [Hearing about a new release](docs/updating.md#hearing-about-a-new-release)
- **`make dist`** builds a release's three assets (`tuidev.tar.gz`, its sha256, `get.sh`), and a `VERSION` file names the release. [Releasing](docs/engineering.md#releasing)
- **A pushed tag makes the release, with a signed provenance.** `.github/workflows/release.yml` runs all of CI on the tagged commit, refuses a tag that is not on `main` or disagrees with `VERSION` or the changelog, builds the three assets, signs a build provenance for them (GitHub artifact attestations) and publishes the release with the changelog section as its notes. A release that exists is never changed. Check a download with `gh attestation verify tuidev.tar.gz --repo spfr/tuidev`. [Releasing](docs/engineering.md#releasing)
- **`get.sh` is careful about half-done states.** `current` switches with one rename and a `current` that is a real directory is refused; a re-download that is interrupted puts the earlier files back; each download is capped at 5 minutes and 64 MB; and an installer that stops partway is reported as an incomplete install, with `tuidev update --rollback` named when an earlier release is kept. `tuidev uninstall` removes the downloaded releases of the home it runs from.
- **`scripts/check_paths.sh` scans `lib/`, `get.sh` and `VERSION` too,** catches a home path at the end of a line and tailnet names, and reads your own list of private terms from the gitignored `.local/private-terms`.
- **`scripts/lib/version.sh`** holds the version comparison and "is this a downloaded release" checks the scripts share. `get.sh`, `bin/tuidev` and `lib/agents/release.sh` stay standalone, and `test_contract.sh` runs their copies against it.

### Changed

- **The README opens with the install.** One line, the four choices it offers, and the four `tuidev` commands come before the feature tour. A table sets each problem beside what tuidev does about it; the tour is a picture each, then a short list for the rest. The opening says what you get in plain statements, and the social card says the same.
- **The docs lead with `tuidev` commands** (`tuidev check`, `tuidev update --check`, `tuidev install --pack …`) and name the `make` target or script for a clone. `VISION.md` and `SECURITY.md` say what the daily update check sends.
- **`./install.sh --help` lists the `release-age` pack.**
- **"No `curl | sh`" now says what it meant.** tuidev never pipes a third-party installer into a shell for you; its own `get.sh` is the one script it asks you to pipe, and `SECURITY.md` says what that script checks and what it does not.
- **The installer's closing lines and the docs name `tuidev` commands** (`tuidev check`, `tuidev install --pack …`), with the `make` target beside them for a clone.
- **The link watcher's minute starts one process fewer for each forward that answers:** it no longer runs `rm` for a miss mark that is not there.

## [3.22.2] - 2026-11-17

### Added

- **A forward has three states: active, nothing answers, dead.** `agents forward ls` and `agents map` show them. "Nothing answers" means the ssh is up but no server holds the port on the other machine. The check is a bare TCP connect through the tunnel, so nothing appears in the dev server's log. [Remote feels local](docs/remote.md#remote-feels-local-ports-links-and-files)

### Changed

- **Forwards a click made close themselves.** The link watcher checks each forward every 60 s and closes a click-made one after two checks in a row, at least 50 s apart, found nothing behind it, so about one to two minutes after the server stopped; a restart does not break the tab. One whose ssh died is cleared too. Forwards you opened yourself with `agents forward open` stay, marked "nothing answers".
- **Stopping a server from the map closes its forward at once.** `ctrl-k` on a port row of another machine stops the process and closes any forward to that port. After a sweep (`ctrl-s`) or a stop, click-made forwards to that machine with nothing behind them are closed right away. A cancelled or failed stop leaves every forward alone.
- **`agents forward close --dead` now also closes forwards of your own where nothing answers,** not only the dead ones. At the cap of eight click-made forwards a machine, stale ones are cleared before a click is refused.
- **The cap of eight forwards a machine counts click-made ones only.** Forwards you opened yourself with `agents forward open` to that machine no longer count against it.
- **A click on a port you already forwarded yourself reuses your forward,** and it stays yours. A click-made forward you then open yourself with `agents forward open` becomes yours, so it is no longer closed automatically.
- **The menu bar marks a forward "nothing answers".** A click still opens it, and a `Close localhost:PORT` item under it closes it; a dead one closes on a click. It never probes: it shows that only from a watcher check under 150 s old, so with no watcher running live forwards show as active.
- **Restart the link watcher after upgrading.** One that is already running keeps the old code until `agents link restart` (macOS; elsewhere, restart `agents link watch`).
- **README captions say what you are looking at,** not how the picture was made.
- **The README tells the 3.22 story in the order you meet the problems.** It opens with the outcome ("Run many AI coding agents, on more than one machine, and stay in control"), and every section title says what you get: "Know which agent needs you" (Herdr's tab names and sidebar rows), "Keep your tokens to yourself", "No background tax" (what changed in the background, as a table). Remote, cleanup, the menu bar and the fans are a screen each, with their detail in the owning docs. The social card says the same.
- **New pictures.** The Herdr GIF runs tuidev on all three demo machines, so it shows named tabs, each workspace's branch and roll-up, a red `blocked` and since when an agent waits; the menu picture is the glance menu.
- **Docs.** [performance.md](docs/performance.md#what-tuidev-runs-in-the-background) lists everything tuidev runs in the background, with its trigger, how often and its off switch; [remote.md](docs/remote.md#remote-feels-local-ports-links-and-files) adds "Use just this", "What leaves my machine" and "When another tool is better", and every key of the map; [secrets.md](docs/secrets.md#when-to-use-something-else) says when another tool is the better choice; one table of the marks by kind of session; three FAQ entries; `SECURITY.md` describes `secret` and the link watcher's trust model.

### Fixed

- **A forward whose server had stopped still said active and was never closed.**
- **`SECURITY.md` still told you to keep tokens in `~/.zshrc.local`.** It points at `secret` now.
- **The README counted 25 credential paths.** The list has 33.

## [3.22.1] - 2026-11-17

### Changed

- **The Herdr sidebar gives the name the line, and the session's name the agent row.** A workspace row keeps its name on the whole first line (`web-dashboard`, not `web-dash…`) with the branch and the `✳3 ❯1` roll-up below it; a workspace with no branch shows the roll-up alone. An agent row now leads with the tab's name, which `agents herdr sync` sets to what the session is doing (`✳ Fix login redirect`), then the machine only when it is not `Local`; its second line is the agent and the workspace. Both layouts are one `tuidev-sidebar` block that `update --configs` rewrites, and it is skipped while your config has its own `[ui.sidebar.spaces]` or `[ui.sidebar.agents]` (a block an older tuidev wrote stays as it is beside your own agent rows). [Tabs named after what runs in them](docs/agent-workflows.md#tabs-named-after-what-runs-in-them)
- **The Herdr sidebar says who waits on you and since when, and says each thing once.** A workspace row adds, in red after its name, how many of its agents are blocked on you (`api · 2 blocked`, the `$tuidev_need` token, gone at none). An agent row reads like a mail list: the tab's name and the time a state that waits on you began (`✳ Fix login redirect · 16:32`, `$tuidev_since`: blocked, done or idle, never a ticking age), then the state in words (`blocked` in red, `done` in blue, the rest dim) and the workspace. The mark is no longer shown twice: Herdr's agent name appears only where no mark names the kind already. A tab you named, or a second session in a tab another leads, shows the session's own task title after the tab's name (`release · ✳ Ship the release`, `$tuidev_session`). The rows are laid out for Herdr's default 26 columns, where it shortens every value on a line that runs over, so the state word and the workspace stay whole. Each value changes only when what it says does, so a sync with nothing new still writes nothing, and `agents herdr reset` clears them all. The tokens are named `tuidev_agents`, `tuidev_need`, `tuidev_since` and `tuidev_session`, so another tool's tokens on the same pane or workspace are never overwritten or cleared by a sync or a reset, and a sync clears the old bare names (`agents`, `need`, `since`, `session`) once where it finds them. Rows of your own that used `"$agents"` (3.22.0) need `"$tuidev_agents"` now; the shipped block updates itself. The docs list each token and how to restyle or drop one in rows of your own. [Tabs named after what runs in them](docs/agent-workflows.md#tabs-named-after-what-runs-in-them)

## [3.22.0] - 2026-11-17

### Added

- **Remote feels local: a click on another machine's `localhost` opens here.** Ctrl-click `http://localhost:5173` in a Herdr pane of another machine and it opens in the browser of the machine you sit at, through an ssh tunnel made on the spot; Ctrl-click a file link (Markdown, HTML, an image, a PDF) and the file is fetched and opened here. A Herdr plugin (`tuidev.link`, linked by `--pack herdr`) hands the click to `agents link click` on the machine that owns the pane; a watcher on your machine (`agents link watch`, a LaunchAgent on macOS) keeps one ssh to each saved machine and reads requests from it. Nothing listens anywhere, and the watcher decides what a request may do: only loopback `http(s)` URLs, on a local port of its own choosing (47000 up, eight a machine), only files a viewer shows (up to 50 MB, capped on your machine), five a machine in ten seconds. `AGENTS_LINK=0` turns it off. [Remote and mobile](docs/remote.md#remote-feels-local-ports-links-and-files)
- **`agents map`: what runs where, and one key to stop it.** One list for this machine and your others, grouped by what you would do: previews and dev servers first (port, command, project, whether a session still owns it, where it opens), the files sessions just wrote (a report or a page an agent on another machine produced opens here with enter, fetched for you), then what was left behind, the sessions (one line each, `ctrl-e` for what they run) and the machines with their CPU and memory. Enter opens a server in your browser (forwarding it first when it is remote) or goes to a session, ctrl-k stops what is under the cursor on the machine that runs it (`agents kill`, asked first), ctrl-s sweeps a machine (`agents reap`). In Herdr it is a popup on prefix+m, bound by `--pack herdr` with prefix+shift+o for the ports. No `pkill`, and no remembering where a dev server was started.
- **`agents ports`: what listens where.** Every TCP port of yours on this machine and on your others (Herdr's saved machines, plus `AGENTS_REMOTE_HOSTS`), with its command, working directory and where it opens. `--pick` is the same in fzf, and the plugin's Ports popup inside Herdr: enter opens the port in your browser, forwarding it first when it is remote.
- **`agents forward open MACHINE PORT|URL`**, with `ls` and `close`. One `ssh -N -L` per forward, loopback to loopback, on the same port number when it is free here, so the URL a program printed works as it stands. A forward is tracked by its ssh control socket, not a pid, so `agents forward` always says whether it still answers. ssh never prompts (a machine that needs a password is reported) and never forwards your ssh agent.
- **Drop a file onto a session on another machine.** Drag a file from Finder onto a pane where Claude Code runs elsewhere: the terminal pastes a path that exists only on your Mac, the session's prompt hook asks your machine for it, and your Mac asks you once, naming the machine and the file. On Send it is copied into that machine's drop folder and the session is told where to read it. Nothing is sent without that click; files with a hidden folder or a `Library` on their path, behind symlinks, outside your home, the temp folders and mounted volumes, or over 50 MB are never offered; and a machine you did not answer with Send is not asked about again for five minutes. The hook is a second `UserPromptSubmit` entry in the shipped Claude Code settings; it starts `agents` only while a watcher is attached.
- **`agents push` and `agents open`.** `push` copies files into a machine's `~/.cache/tuidev/drop` and prints the remote paths (on macOS it also copies them), to paste into a pane there; `open` fetches one file and opens it here.
- **The menu bar's Machines row, loaded when you open the menu.** One row, `Machines (3) · 1 dev server · 1 left behind`, for your other machines and every dev server and preview (this machine's too); its submenu has each server (a click opens it in your browser, through a forward when it runs elsewhere), a row per machine that opens `agents map` on it, the forwards open here (a dead one with Close), and when it was checked. Nothing remote is polled: the menu's timer reads this machine only. Opening the menu shows its last output at once, then `agents map --cache` asks the machines (at most every 20 s) and a refresh fills the open menu a moment later. `machines` is a new name in `AGENTS_BAR_SECTIONS`; a list you set yourself needs it added. [Agent workflows](docs/agent-workflows.md#menu-bar-swiftbar-macos)
- **One mark per kind of session, the same everywhere.** `✳` Claude Code, `⬡` Codex, `✕` Grok, `▲` Antigravity, `◈` Cursor Agent, `❯` a shell, `◆` any other agent. `agents map` puts it in front of each session's kind, the menu bar in front of each session's row, and Herdr in its tab names and sidebar. `AGENTS_GLYPHS` replaces single marks (`AGENTS_GLYPHS="codex=C shell=$"`) or turns them all off (`off`). The marks are plain Unicode: no icon font to install. [Agent workflows](docs/agent-workflows.md#settings-configagentsconf)
- **Herdr tabs named after what runs in them.** With `--pack monitoring` beside `--pack herdr`, a tab bar of `1 2 3` reads `✳ API docs`, `✳ Fix login redirect`, `❯ mactui_setup`: the tab's mark, then the session's task title, else the pane's directory. Each workspace row in the sidebar ends with what runs in it, one mark and count per kind (`✳2 ❯1`, the `$agents` token, added by the pack as a `tuidev-sidebar` block in `~/.config/herdr/config.toml` unless your config sets those rows itself), and agent rows show `✳ claude`. A tab you rename (or another tool renames through Herdr) is never touched again, until `agents herdr reset TAB_ID` hands it back to auto-naming: named now as a sync would, else its number, with every other tab, the roll-ups and the marks left as they are. The `tuidev.link` plugin (now 0.4.0) runs `agents herdr sync` on Herdr's tab, pane and agent events, with no daemon of its own; `agents herdr` shows each tab's label and whose it is, `agents herdr sync -n` what a sync would change, `agents herdr reset` gives every tab its number back. `AGENTS_HERDR_NAMES=0` leaves Herdr's labels alone. [Tabs named after what runs in them](docs/agent-workflows.md#tabs-named-after-what-runs-in-them)
- **The menu bar refreshes when something changes, not on a short timer.** Claude Code's prompts, turn ends and session ends, Herdr's agent events, Codex's `notify` (the shipped example pokes it) and opening the menu each ask for a refresh through `agents bar poke` (`agents bar` says what a poke would do now). At most one goes out every 2 s, with a last one at the end of the window so no event is lost, and only where SwiftBar runs the plugin; anywhere else a poke does nothing. The Claude Code hooks decide that with two file tests in `sh` before `agents` starts, and never on a tool call. While a command runs, or a session works that nothing else reports on, a refresh asks for the next one in 10 s; when nothing is going on, a timed refresh reuses the last output and skips its reading for up to 5 minutes. `AGENTS_BAR_REFRESH` is now a `1m` backstop (it was `10s`), so idle the menu runs 12 refreshes an hour instead of 360, and `./install.sh --pack monitoring` (or `./scripts/update.sh --configs`) replaces an installed `agents.10s.sh` with `agents.1m.sh`. The once-a-minute jobs (`agents sample`, auto-reap) are due at 55 s, so a 60 s timer runs them every minute. [Menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)
- **`secret`: API tokens in the OS secret store, not in dotfiles.** The core pack puts it in `~/.local/bin` on every profile. It keeps tokens in the macOS login Keychain (each item listed in Keychain Access under its own name), libsecret (`secret-tool`) or `pass`, and with none of them it says what to install instead of writing a file (`TUIDEV_SECRET_BACKEND` picks one). A value is typed at a hidden prompt or piped in, never given as an argument, and never passes through another command's argv, a temp file or `eval`; every write is read back. `secret run -n NAME -- CMD` hands a secret to one command only (`--optional` runs it anyway when the secret can't be read), `secret export` prints `export` lines for a shell that needs them, `secret scan` lists token-looking `export` lines in your shell files by name and line, never by value, and `secret import --remove FILE` moves them into the store after showing what it will move (`--dry-run` stops there), keeping a backup without the values. [Secrets](docs/secrets.md)
- **`make check` and the shell warn about two slow or risky startup habits.** `make check` warns when a shell startup file holds a token (`secret scan`'s findings, by name and line, never the value, with the `secret import --dry-run --remove FILE` that moves them), and when `~/.zshrc` and `~/.zshrc.local` run `compinit` more than once, which costs 20 to 100 ms on every new shell and which installers add after tuidev's own call; it never edits the file. A new shell prints a warning when `~/.config/zsh/secrets.zsh`, the plaintext stopgap, is readable by others.

### Changed

- **The menu bar is a glance: about ten rows that say whether anything needs you, everything else one hover away.** What needs an action stays flat and first (Needs you, To review, Running while it is four rows or fewer, a flagged command or two). What only informs is one row that says it out loud, its detail in its submenu: `Running (7) · 2 flagged`, `No signal (3)`, the limit window closest to its limit (`Claude wk ████▏░░░░│░░ 41% +2`, every window and swap in its submenu), `Stale (3) · web.test, vite, server-memory` (Reap all stale in its submenu; a stale row reads as what it is, not where it lives), `Hogs (2) · Messages, yes`, `Machines (3) · 1 dev server · 1 left behind` (yellow while something is left behind or a machine does not answer) and Awake with End lid mode now… in its submenu. A section of one row has no header. SwiftBar's own items are hidden: Option-click the menu-bar item to see them. [Menu bar](docs/agent-workflows.md#menu-bar-swiftbar-macos)
- **`agents map`: one copy of the checks for what other machines send, and paths that keep their recognisable end.** The list and the menu bar's board now take a row from another machine through the same awk library (`lib/agents/awk/lib_maprows.awk`), so both accept or refuse it identically; where they had disagreed the stricter check won. The bidi and line-separator characters (U+202A to U+202E, U+2066 to U+2069, U+2028, U+2029) become spaces like the control characters. A long path is shortened so its recognisable part stays: a temp-directory binary shows its name first, and a file's path is cut in the middle. [Remote and mobile](docs/remote.md#remote-feels-local-ports-links-and-files)
- **Agents are denied the secret stores and the commands that read them.** The credential list adds `~/.local/share/keyrings` (GNOME Keyring) and `~/.config/zsh/secrets.zsh` for `sbx`, Claude Code and the docs. Claude Code's shipped settings refuse `secret get`, `secret export` and `secret run`; `security find-generic-password`, `find-internet-password` and `dump-keychain`; `secret-tool lookup` and `search`; and `pass show`. Codex gets the same as `forbidden` rules, the only thing between a `workspace-write` Codex and the store, since its sandbox doesn't limit reads. Like the git rules, they match the plain command. `./scripts/update.sh --configs` merges them into a `settings.json` you edited. [What an agent can reach](docs/secrets.md#what-an-agent-can-reach)
- **A quieter machine when nothing is going on.** The memory guard looks every `AGENTS_MEM_IDLE` seconds (20) instead of every `AGENTS_MEM_POLL` (5) unless a process is past half the warning size, memory pressure is up, or free memory is falling fast; the interval is clamped so a runaway growing at four times `AGENTS_MEM_RATE` still cannot get from half the warning to the stop size between two looks. `agents sample` with no agent, stale tree, command or changed transcript writes its stamp and skips the scan. `lsof` leaves out processes whose ports no record can show (a virtual machine's tens of thousands of descriptors), checked again whenever one may matter now, so no answer changes. A session's Herdr pane is remembered per `PID@START` instead of a `ps -E` on every refresh, and clock times and the Herdr cache stamp come from bash's own `strftime`, not a `date` process each. [Memory guard](docs/agent-workflows.md#memory-guard-agents-mem)
- **Two things that run on every shell and every tmux tick got cheaper.** `brew shellenv` is cached like the other `.zshrc` inits (about 25 ms off each new shell; it runs again when brew updates itself), and tmux redraws its status line every 15 s instead of 5, since only the clock changes with time and events such as bells and window changes redraw at once.
- **`uninstall.sh`** closes the forwards, removes the watcher's LaunchAgent and unlinks the plugin.

### Fixed

- **The status line could stall a render.** It takes the limits file's lock once instead of waiting up to a second for it; a held lock or an unwritable directory costs nothing, and the next render writes the reading.
- **`docs/remote.md` named a `tunnel` function that never shipped.** It points at `agents forward` now.
- **The Herdr GIF showed the home directory of the machine that rendered it.** For its first second, before Herdr starts, the prompt printed that path. The tape's prompt has no path now, and the GIF is rendered again.
- **`make screenshots TAPES=herdr` could not start its fleet.** It looked for `herdr` only where Homebrew puts it, and its "server is up" check failed whatever the server said (`grep -q` ending the pipe under `pipefail`).
- **A lock whose holder was killed while taking it stayed held for ever.** The half-written holder file kept the lock directory from being removed; it is cleared with a takeover now (`agents`' own locks, every command that uses one).

## [3.21.4] - 2026-11-13

### Fixed

- **A starship warning in any repo with a stash.** The stash symbol was a bare `$`, which starship reads as the start of a variable, so entering a repo with stashes printed `Error parsing format string git_status.stashed` and dropped the symbol. It is escaped now. `./scripts/update.sh --configs` brings the fix to an installed prompt.

## [3.21.3] - 2026-11-12

### Added

- **`make disk` finds more of what is left behind.** The npx cache (where npx-started MCP servers run from), pnpm's metadata cache, Yarn's caches, node-gyp's headers, Maven's repository, Gradle's distributions and JDKs, Cargo's git checkouts, Deno's cache and CocoaPods' spec repos, each with its command and what clearing it costs: 11 GB more on the machine it was built on. Versions installed by RVM, rbenv, pyenv, nvm, rustup, SDKMAN, asdf and mise are listed with that manager's uninstall command, and never offered.

### Fixed

- **`--fix` offered a Node version that projects pin.** A superseded Node version is now held back when a `.nvmrc` or `.node-version` in your code folders names exactly that version, and the reason names the files. A file that names a major (`24`) follows the newest and pins nothing. `--quick`, which reads no version files, holds every superseded Node back. Found by `make disk-agent`.
- **The summary's columns.** A held-back reason is cut at its first clause instead of mid-word, and an item listed for its count (fnm's dead shell links) shows a dash, not "0 B".

## [3.21.2] - 2026-11-12

### Added

- **An install prompt for your agent.** The README's quick start has a block to paste into Claude Code or Codex: it clones tuidev, recommends a profile, shows the dry run, waits for your yes, runs the same `install.sh`, then `make check` and `make perf`. It stops and hands you the command when something needs sudo or a path its sandbox denies.
- **`make disk-agent` (`disk.sh --agent`): a second opinion from your agent.** It hands the audit as JSON to Claude Code (plan mode) or Codex (read-only sandbox) with rules: delete nothing, look to confirm, use only the audit's commands. On the machine it was built on, the agent found eight projects pinning Node versions the audit called superseded. The audit's paths and sizes go to that CLI's provider, said before it starts; nothing is sent without the flag.

### Fixed

- **A hung `terminal-notifier` could show the banner twice.** When the 5 s cut-off fired, its timer could still be alive for an instant, so the notifier was read as failed rather than timed out and `osascript` showed the banner again. A command ended by the cut-off's signal is now always a timeout (the same helper in `agents` too). For the same reason `agents open-term` could start a second Ghostty instance after its AppleScript ran out of time; it now waits for the window that may still come. Found by running the tests in parallel.
- **`agents why` could print "Broken pipe" where the parent process ignores that signal** (CI runners, some launchers). Eleven lookups that stop at the first match now read their input directly instead of through a pipe.

### Changed

- **`make disk` leads with what to do.** A run printed about 360 lines: every place looked at, then four lines per item. It now prints one line per stage while it looks and a summary of about 45 lines: items grouped into ready to clear (`--fix` offers them), safe by hand, held back right now, another tool's storage, and yours, each with its command or reason, dozens of build folders and worktrees folded into one line each, and the next command to run. `--details` is the full report, `--verbose` the full list of places and how each was found.
- **The disk audit's tests run as two files at once.** `test_disk.sh` (what a read finds) and `test_disk_fix.sh` (what `--fix` does) share `disk_fixture.sh`. The slowest harness set the pace of the whole gate; it is now half as long. CI's unit-test jobs use the parallel runner too (`TUIDEV_TEST_BASH=/bin/bash` for the bash 3.2 job).

## [3.21.1] - 2026-11-12

### Changed

- **The local gate runs on every core.** `make test-lib` ran 34 harnesses one after another; `scripts/test_lib.sh` now runs them in parallel (`-j N` or `TUIDEV_TEST_JOBS`, 1 for the old serial run), prints their output in name order and names the slowest. `make lint` splits shellcheck across cores too. On a 14-core Mac `make ci-test` went from about 5.5 minutes to under 2.
- **`glow` uses the pane's width.** It wrapped at 80 columns whatever the terminal; at a terminal `glow`, `md` and `mdp` now pass the current width (your own `-w` still wins).

### Fixed

- **The inotify drop-in `make perf` prints lost to any `99-*.conf`.** sysctl applies drop-ins in name order, so `60-inotify.conf` was overridden by a later file that set the same key. The file is now `zz-tuidev-inotify.conf`, and the finding names the files that set the limit today. If you created the old one: `sudo mv /etc/sysctl.d/60-inotify.conf /etc/sysctl.d/zz-tuidev-inotify.conf && sudo sysctl --system`.
- **The disk test failed where the system ships `go`,** and `release-age` no longer sets `IFS` to split a path list.

## [3.21.0] - 2026-11-12

A security and precision release, from an audit of the whole repo: two sandbox escapes closed, a data-loss bug in the config writer fixed, the memory guard six times cheaper, and everything optional or stale either removed or moved to where it is needed.

### Security

- **`sbx` (strict and standard) no longer lets a sandboxed command write what a later, unsandboxed session loads.** Newly read-only under `~/.claude`: `rules/`, `output-styles/`, `agent-memory/`, auto memory (`projects/*/memory/`), `workflows/`, `routines/`, `scheduled_tasks.json`, `launch.json`, `dev-mods/`, `cowork_plugins/`, `chrome/`, `local/`, `downloads/`, and top-level `*.md` and script files. Under `~/.codex`: `AGENTS.md` and other top-level `*.md`, every top-level `*.toml`, `.env`, `hooks.json`, `hooks/`, top-level scripts, `agents/`, `prompts/`, `skills/`, `plugins/`, `memories/`, `automations/` and `computer-use/`. A project's folder under `~/.claude/projects/` can no longer be moved away or replaced by a symlink. Sessions, transcripts, logs, caches and auth stay writable. Saving Claude's auto memory or Codex's memories now needs a plain shell.
- **`sbx` refuses a project directory of `$HOME`, above it, or `/`** (symlinks and `..` resolved), including the current directory when there is no `--project`: it made `~/.zshrc`, `~/.local/bin` and `~/Library/LaunchAgents` writable. `--allow-home` overrides it. `sbx` also passes the profiles `$HOME` with symlinks resolved, so the home rules hold when `$HOME` has a symlink in it.
- **Claude Code's sandboxed commands no longer see your publish and account tokens.** The shipped settings unset `GITHUB_TOKEN`, `GH_TOKEN`, `HOMEBREW_GITHUB_API_TOKEN`, `NPM_TOKEN`, `NODE_AUTH_TOKEN`, `UV_PUBLISH_TOKEN`, `CARGO_REGISTRY_TOKEN`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` and `CLAUDE_CODE_OAUTH_TOKEN` before each one (`sandbox.credentials`). Checked on Claude Code 2.1.322: the same command read `GITHUB_TOKEN` under the 3.20.0 settings and not under these. Model API keys are left alone, since the app under test needs them. `gh`, which runs outside the sandbox, keeps its token.
- **Claude Code fails closed.** With `sandbox.failIfUnavailable`, it exits at startup when the sandbox cannot start instead of running commands unsandboxed. On Linux that means `bubblewrap` and `socat` must be installed; `--pack ai-clis` says so, with the command, when they are missing.

### Added

- **`make disk`: what your tools and agents left on disk, explained.** Tool caches, package stores, superseded Node and Python patches, container storage, agent transcripts, build output in repos you have not touched, merged or idle worktrees. Each item has its size, a verdict (`regenerable`, `stale`, `managed`, `yours`), what it is, why, what reclaiming costs you and the exact command, and it says what it looks at and how as it works. `--json` carries the same for an agent you ask to plan a cleanup; `--explain ID` gives the long form. `make disk-fix` prints the whole plan, then asks once per command, default No. It only ever runs a tool's own cache or version command (`go clean -cache`, `npm cache clean --force`, `pnpm store prune`, `bun pm cache rm`, `uv cache prune`, `pip3 cache purge`, `pod cache clean --all`, `fnm uninstall`, `uv python uninstall`), never `rm`, never anything outside your home; worktrees, Homebrew and the Go module cache are report-only, shown with the command to run by hand; never touches `yours` or `managed` items; never reads `~/.npmrc`; skips anything in use and says why; needs `--yes` without a terminal; and logs every command to `~/.config/tuidev/disk.log` with the bytes before and after.
- **`make perf` measures, too.** Background daemons' CPU since boot (Spotlight, `fseventsd`, `syspolicyd`), memory pressure and swap, free disk and local snapshots, a corporate endpoint agent, and on Linux load, swap in use and a tmpfs `/tmp`. Every line says how it was measured and against what threshold, every fix its undo. `--fix` prints the plan first, needs `--yes` without a terminal and logs each change with its undo.
- **`--pack ci`** (in `--profile full`): `actionlint` (lints GitHub Actions workflows), `zizmor` (audits them for security problems) and `betterleaks` (a secret scanner that reads `.gitleaks.toml`). Agents write workflows and commit code, and nothing else in the set checked either. Nothing is written to `$HOME`.

### Changed

- **The shipped `.zshrc` no longer sets up personal toolchains.** Homebrew's keg-only Ruby, jenv, Yarn's global bin, RVM, the Android SDK, a Google Cloud SDK under `~/tools` and iTerm2's shell integration are gone from the `tuidev-zshrc` block. They are not part of an agent terminal, and Ruby's block exported `LDFLAGS` and `CPPFLAGS` into every shell, which leaked into unrelated native builds. On an upgrade, a migration moves the ones it finds on the machine into one marked section of `~/.zshrc.local`, backs that file up first and skips any you already set up yourself, so `java`, `adb`, `gcloud`, `rvm` and Yarn's bins still resolve. Ruby keeps only its `PATH` line.
- **`cd` is zoxide only for a person.** Like `ls`, `cat` and `top` in 3.20.0, it is now a function that hands over to the real `cd` when stdout is not a terminal or a flag is passed, so an agent's `cd -P` works.
- **`update.sh --all` pulls first.** It ran migrations and configs from the old checkout and pulled last, so every fix landed one run late. It now pulls, and when the pull brought a new tuidev, continues with that version.
- **`make validate-configs` parses every script with macOS's bash 3.2 too,** when the bash on `PATH` is newer.

### Fixed

- **The `agents` test suite could raise an administrator password dialog.** Its keep-awake tests read the machine's real lid setting and tried to restore it. They now run against stubs, and under test `agents` can no longer reach `osascript` at all.
- **A managed block with a missing end marker cost you the rest of the file.** If a begin marker had lost its end marker (deleted by hand, mangled by a merge), the next install, update or theme change dropped every line after it without a backup, and uninstall could delete the file. tuidev now checks the markers first: unless the block's begin and end lines pair up exactly once and in order, it leaves the file untouched and tells you which file to fix and how. A file a block write changes is backed up first.
- **Writing a managed block replaced a dotfiles symlink with a private copy.** Blocks went through a temp file in `$TMPDIR` that was moved over the file, so a link into your dotfiles repo became a regular 0600 file and the repo copy went stale (and on Linux the move was not atomic). Block writes, `--overwrite` and the JSON merge now follow the link, write next to the real file, keep its mode and rename it into place.
- **`uninstall.sh` ignored a failed backup.** It now keeps the config file and says so instead of deleting it unsaved, and an unpaired block no longer stops the uninstall.
- **Backups of `config` could rotate away backups of `config.toml`,** and two backups of one file in the same second overwrote each other. Each now keeps its own.
- **The memory guard used 12 to 16% of a core whenever any large process ran.** Each look ran `top -l 1`, which samples every process on the Mac for about half a second of CPU; a 6 GB VM or app it could never stop made that happen every 5 seconds. Footprints of your own processes now come from `footprint`, which matches top to the megabyte for 0.02 to 0.09 s each. A process the guard could stop is still sampled on every look; anything else once, then when its RSS moves by an eighth or after 5 minutes; everything on every look while memory pressure is up or free memory falls fast. With a 6 GB VM running, the guard uses about 2% of a core, down from 13%.
- **`fnm env` failed to infer the shell** under launchd, a sandbox or an agent's shell. The shipped `.zshrc` now names it.
- **One test file did not parse under bash 3.2** and silently skipped most of its checks there.

### Removed

- **`duf` and `sd` from the extras, `lazydocker` and its `lzd` alias from the monitoring pack.** `duf` has had no release in over a year and `df -h` does the job; agents never called `sd` (they use `sed`); `lazydocker` assumes Docker, while the container path here is Apple `container` and Podman. Installed copies stay; `uninstall.sh` still removes what the manifest recorded.
- **From the shipped `.zshrc`:** `tunnel` (it opened a public tunnel to port 22 by default), `pstats`, `mde`, `cleanup`, `serve`, the `bottom` alias and zsh's spelling correction. Keep any you use in `~/.zshrc.local`.
- **Makefile:** `quick-lazygit` and `quick-sysinfo`. The last Zellij leftovers.

## [3.20.0] - 2026-11-12

`make perf` checks what the OS does behind your agents and fixes what is safe. An agent's `ls -lt` works again. Two new docs: every tool and why it is here, and the performance guide the audit follows.

### Added

- **`make perf`: a performance audit.** It asks Spotlight how many files it holds in your package stores and repo folders, checks Time Machine, Low Power Mode, iCloud-synced repos, the open-files limit and git, and on Linux inotify, swap and `updatedb`. `make perf-fix` (or `update.sh --perf`) offers each fix that needs no root: Time Machine exclusions and `core.untrackedCache`. Everything else is printed as the setting or the command, for you. The report also closes every install, `update.sh --check` and `--all`. It never runs `sudo` and never edits Spotlight's files: macOS has no supported command for the Search Privacy list.
- **An open-files limit of 65,536 in the shipped `.zshrc`.** macOS starts every process at 256; watchers and test runners started from the shell inherit the raised limit. Only ever upward.
- **`core.untrackedCache` joins the git defaults** (unset keys only): faster `status` on a large tree. Not `core.fsmonitor`, which starts a daemon per worktree.
- **[docs/toolbox.md](docs/toolbox.md):** each tool, what it replaces, why, whether it is for you, for agents or both, and the five ways an agent comes to use the right one.
- **[docs/performance.md](docs/performance.md):** what macOS and Linux do in the background that competes with agents (Spotlight, XProtect, Time Machine, inotify, oomd and more), in order of effect, each with its command, cost and undo, and each claim marked measured or sourced. On the test Mac, 77% of the home Spotlight index was pnpm's and Go's package caches.

### Fixed

- **`ls`, `cat` and `top` broke for agents.** Claude Code captures your aliases into the shell its commands run in, so an agent's `ls -lt`, `cat -v` and `top -l 1` ran under eza, bat and btm and failed on the flags; six weeks of local transcripts showed 46 sessions that lost a turn to `ls -t` alone. The shipped `.zshrc` now makes the three functions that use the modern tool only when stdout is a terminal and the real command otherwise. At your prompt nothing changes. `ls` no longer fails where eza is not installed.

## [3.19.2] - 2026-11-04

Herdr joins the triage: blocked agents first, a shape for each state, and a sidebar in your palette.

### Changed

- **Herdr's shipped defaults.** `agent_panel_sort = "priority"` and `status_indicators = "symbols"`, so the agent panel answers "who needs me?" as `agents` and the menu do. They reach new installs only, since `config.toml` is yours once placed: add the two lines under `[ui]` to take them.
- **`scripts/theme.sh` sets Herdr's `sidebar_bg`** from the palette's `bg_dark`, so the sidebar sits apart from the panes.

## [3.19.1] - 2026-11-04

`agents report` runs on Debian again.

### Fixed

- **Every `agents report` view failed on mawk,** Debian's and the Raspberry Pi's awk: a new function in the waits report had a parameter named like another function, which gawk and BSD awk accept and mawk refuses. A contract test now catches that on every platform.

## [3.19.0] - 2026-11-04

Nineteen days of your own logs asked one question of the monitor: who needs me? `agents` and the menu now answer it first. A blocked session is impossible to miss, the hours of finished work you parked stop looking like an emergency, and everything wears one palette.

### Added

- **Four states, each with its own shape.** `▲` needs you, `◆` to review, `●` running, `○` parked, in `agents`, the menu and the waits report, so they read the same under `NO_COLOR`. Blocked and done come from Herdr, or Claude Code's hooks outside it; a session you looked at and left idle is parked at once, and one finished over `AGENTS_PARKED_MIN` minutes ago (60) is parked too. A session nothing says anything about is running while it runs a command or uses the CPU; otherwise it gets a `?` row of its own, since no signal is not parked. A session whose age can't be established shows none and stays to review: Herdr's own state-change number says whether a record is still the latest stretch, across a night asleep or a minute's work.
- **`agents` opens with the answer.** A summary line, then Needs you, To review and Running, one line for what is parked and one for the system, in 80 columns, folding at about 52. The table with PIDs, ports and MCP servers lost nothing: it is `agents ls`, and `agents watch` follows the new view.
- **The waits report stops summing the unsummable.** "34.4 h waited in 24 h" was mostly parked. `agents report --view waits` now keeps blocked, fresh and parked apart, draws a lane per project with a cell per hour, and names the longest block. The insight counts only blocked and fresh. `--json` adds `fresh_s`, `parked_s` and `longest_blocked`.
- **One palette.** `need`, `done`, `run`, `warn`, `dim` and `accent`, as truecolor, 256 or 16 colors by what the terminal says. `AGENTS_THEME` (`auto`, `ansi`, `none`, a palette) and `AGENTS_COLOR_*` (a palette key or `#rrggbb`) change them, and with nothing set they follow the theme you applied, or the terminal's own. The Needs-you row gets a tint on a truecolor terminal.
- **`scripts/theme.sh` reaches Herdr.** A `[theme.custom]` table in `~/.config/herdr/config.toml`, so the sidebar and `agents` agree. A `[theme]` of your own is left alone, with a hint. `catppuccin-latte` joins the shipped palettes, proving the tokens on a light terminal.
- **Gauges where a threshold matters.** The status line's `ctx` is a bar that turns yellow at 70% and red at 90%, with a narrow form. `agents limits` and the menu mark the time gone in each window, so 41% reads as fine or not, and over pace says how long the rest lasts. `agents mem` draws memory, swap and each process against the guard's warning and stop sizes. Swap shows in the summary and the menu only past 80%.

### Changed

- **The menu counts only what needs you.** About 30 rows become about 17. The title is the blocked count, then the to-review count, then the cup, and calm otherwise; stale processes, hogs and flagged commands no longer tint it. Needs you, To review, Running; Parked as one row; Limits and memory; one Today row that holds the job breakdown, tokens, denials, compactions and the insight; Awake; one CPU row that holds the rest of the system. Every action is still there, one submenu down. `AGENTS_BAR_TITLE` gains `triage`, its new default, and `count` still works. `AGENTS_BAR_SECTIONS` gains `review`, `running`, `parked`, `limits` and `today`; `agents`, `usage` and `jobs` still work, and the old default reads as the new layout.
- **A permission prompt outranks an open `done`.** A background task can wake a finished session outside Herdr; when it then asks for something, that session now reads blocked.
- **Blocked is red.** It was yellow in `agents` and red in Herdr, where yellow means working: the same hue with opposite urgency, on one screen, all day.
- **The menu's tints follow your palette** where it suits the appearance: a dark palette's pastels keep to Apple's hues on a light menu.

### Removed

- **The session row's `(tools 102%)` hint and its kind.** The row says what the session runs now, and the submenu has both.

## [3.18.1] - 2026-11-04

The menu is fast again.

### Fixed

- **A 15-second refresh.** 3.18.0 cut its hog streaks off the process records with a bash pattern match, which took about 14 seconds on a Mac with a thousand processes, longer than the menu's 10-second refresh. `agents`, `agents tsv` and the menu are back under a second.

## [3.18.0] - 2026-11-04

The menu warns about what lasts. A daemon's moment at 120% during a build no longer comes and goes as a hog.

### Changed

- **A CPU hog has to last.** One reading of 90% was enough, so `mds_stores`, `opendirectoryd` and friends flickered through Hogs and tinted the icon on every build. A reading now starts a streak, checked from the CPU time really used every 30 seconds or so, and 3 minutes of it makes a hog (`AGENTS_HOG_SUSTAIN`; 0 brings back one reading). It clears once it falls below half of that. The lifetime average still catches an app stuck for days, as long as it is still busy: on macOS, one that worked hard an hour ago and now idles is no hog.
- **Duplicates have to last too.** The same quick command twice in one directory is normal for an agent. It counts once two copies have run a minute, so it stops blinking through Needs you. The run ledger and the waste view follow: copies that overlap for under a minute are no longer duplicates there.

### Fixed

- **No kill advice for system services.** A background service (under `/usr/libexec`, `/usr/sbin`, `/sbin`, or macOS's CoreServices and PrivateFrameworks) offered Terminate, which `agents term` refuses, or `sudo kill`, which only restarts it. The menu and `agents why` now say what it is and that it usually settles on its own.

### Security

- **More out of the sandbox's reach.** `sbx` and Claude Code's deny rules now cover atuin's data, shell histories and browser profiles and cookies. HOME is readable and port 443 is open, so anything readable could leave.
- **`sbx` stops `open` and Apple Events,** which handed work to apps outside the sandbox, and `strict.sb` no longer claims a host allowlist it doesn't have.
- **Herdr's provenance.** With a logged-in `gh`, the release binary and what `herdr update` installs are checked against GitHub's attestation. A failing one refuses the download, or warns after `herdr update`.
- **Slower automatic updates.** Dependabot waits a week on a new release and now tracks the pinned images. The scan moves to gitleaks 8.30.1 and semgrep 1.183.0, and no longer leaves a token in the checkout it mounts.

### Removed

- **Maccy.** Nobody here used it, and it carries an old Sparkle updater. The `ui` pack no longer installs it. An existing copy stays until you run `brew uninstall --cask maccy`.

## [3.17.1] - 2026-10-30

Re-running the monitoring pack no longer leaves the memory guard stopped.

### Fixed

- **The memory guard after an update.** The pack unloaded the running LaunchAgent and loaded the new one at once, but launchd unloads it after the call returns, so the load failed (`Bootstrap failed: 5: Input/output error`) and the guard stayed down until `agents mem restart`. The pack now waits for the old one to go first.

## [3.17.0] - 2026-10-30

A runaway test can no longer take the Mac's memory: a guard stops it and says what it was.

### Added

- **A memory guard: `agents mem guard`, a LaunchAgent from the monitoring pack (macOS).** One node test an agent started grew to 16 GB in 55 seconds, macOS killed dozens of its own daemons, and its out-of-memory dialog blamed Chrome, because it lists only apps. Every 5 seconds the guard reads `ps`, and asks `top` for the footprint of the few big processes (RSS falls as the compressor squeezes a runaway; the footprint doesn't). Past 8 GB, and at each doubling, or growing faster than 200 MB/s, a notification names the process, its script, project and session, and a click jumps there. A process in an agent tree past half the RAM, or the largest past the warning while memory pressure is critical, is stopped through the `agents kill` engine; an agent itself, your apps and other users' processes are only warned about. Incidents go to `memory.tsv` (`AGENTS_MEM_GUARD`, `AGENTS_MEM_WARN`, `AGENTS_MEM_KILL`, `AGENTS_MEM_RATE`, `AGENTS_MEM_POLL`; [agent-workflows.md](docs/agent-workflows.md#memory-guard-agents-mem)).
- **`agents mem`:** free memory, pressure and swap, the guard's state, the ten processes holding the most by footprint with their session and project, and the last incidents; `agents mem check -n` shows what the guard would do.
- **Memory hogs.** A process past `AGENTS_MEM_WARN` leads the hogs in `agents`, `agents hogs` and the menu, by its memory. The menu's System section shows the guard and its last incident, and an incident in the last 15 minutes turns the icon orange.
- **A 4 GB Node heap cap for agents.** The shipped Claude Code settings set `NODE_OPTIONS=--max-old-space-size=4096` (Codex: `shell_environment_policy.set`), so a runaway Node test fails fast with `JavaScript heap out of memory`. Raise it for one command with `NODE_OPTIONS=--max-old-space-size=8192 CMD`.

## [3.16.1] - 2026-10-22

The release-age pack finds tools a short `PATH` hides, and says which it skipped.

### Fixed

- **release-age over a non-login ssh session.** The pack looked for npm, bun and uv on `PATH` only, so over plain `ssh` (no `/usr/local/bin`) it wrote nothing and still reported success. It now also looks where their installers put them (`/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin`, `~/.bun/bin`, fnm's default alias), and prints `skipped TOOL: not installed` for each one it really can't find.

## [3.16.0] - 2026-10-22

A hijacked release waits three days before it can install, and Node stays on `PATH` for agents and git hooks.

### Added

- **`--pack release-age`: a minimum release age for npm, bun and uv, in `--profile full`.** Hijacked releases are usually pulled within hours (LiteLLM 1.107.0 was live for about two), so versions younger than `TUIDEV_RELEASE_AGE_DAYS` (default 3) wait. Managed blocks go in `~/.npmrc`, `~/.bunfig.toml` and uv's `uv.toml`, only for tools on `PATH` and never over a setting of your own. Lockfiles still install: `npm ci` and `bun install --frozen-lockfile` take a locked version of any age. pnpm keeps its own 1-day default, because its frozen installs check the age too and a longer one would block teammates' fresh dependencies. uv covers `uv pip`, `uvx` and `uv tool` only: a user-level `exclude-newer` is recorded in each project's `uv.lock`, and `uv sync --locked` then fails for teammates and CI without it ([sandboxing.md](docs/sandboxing.md#minimum-release-age)).

### Fixed

- **`node: not found` in agents, git hooks and long-running jobs.** fnm puts Node on `PATH` through a per-shell symlink, which long-lived children inherit and which can be deleted under them. `.zshrc` now puts fnm's default alias right after it, so `node` falls back to the default version when the link is gone; while it exists, the project's version still wins.

## [3.15.0] - 2026-10-22

Security releases now reach the Node versions fnm installed, uv, and the Pythons uv manages.

### Added

- **`update.sh --packages` keeps Node patched.** Homebrew upgraded fnm but never the Node versions it installed, so the October 21 Node security release (TLS hostname bypasses, a Brotli RCE) reached them only by hand. Whenever fnm is installed, `--packages` now installs the latest patch of each Node major you have, then offers to move fnm's `default` to the newest patch of its major. It never adds a major, changes the default's major, or removes a version a project may pin; `--check` lists the superseded patches to `fnm uninstall` ([updating.md](docs/updating.md#node-fnm)). The helpers live in the new `scripts/lib/fnm.sh`, which the fnm pack now uses too.
- **`update.sh --packages` updates uv and its Pythons.** A uv from Astral's standalone installer was never Homebrew's to upgrade, so it stayed behind (0.13.4 drops the emSign root CA after the eMudhra intermediate compromise), and so did the Pythons it manages. `--packages` now runs `uv self update` for it, then `uv python upgrade`, in that order because uv learns of new Python builds only from its own release. Homebrew's uv still upgrades with the extras ([updating.md](docs/updating.md#uv-and-its-pythons)). The helpers are in the new `scripts/lib/uv.sh`.

## [3.14.1] - 2026-10-22

Links agents print are clickable inside tmux too.

### Fixed

- **Clickable links inside tmux.** tmux dropped the OSC 8 links agents print, and Claude Code stopped sending them under `TERM_PROGRAM=tmux`. The shipped `tmux.conf` now sets the `hyperlinks` terminal feature (tmux 3.4+), and `.zshrc` exports `FORCE_HYPERLINK=1` in tmux panes as it already did in Herdr ([FAQ](docs/FAQ.md#tmux)).

## [3.14.0] - 2026-10-20

One command installs the whole agent setup on a Mac: `./install.sh --profile full`.

### Added

- **`--profile full`: the whole setup on a Mac in one command.** `./install.sh --profile full` is `desktop` plus `--extras` and the agent packs (`ai-clis`, `orchestration`, `monitoring`, `cooling`, `herdr`, `tmux`; `TUIDEV_FULL_PACKS` in `scripts/lib/profile.sh`). Each pack skips what its platform lacks. `make check` treats it like `desktop`, and CI dry-runs it on macOS's bash 3.2 ([profiles.md](docs/profiles.md#profiles)).

## [3.13.1] - 2026-10-20

The menu marks the active fan mode with a checkmark, and the README leads with one command for the whole setup on a Mac.

### Changed

- **One command for everything.** The README's quick start and the Quick Start guide now show the full Mac setup in one line: `./install.sh --profile desktop --extras --pack ai-clis --pack orchestration --pack monitoring --pack cooling --pack herdr --pack tmux`.

### Fixed

- **The menu's fan modes show a checkmark.** The active mode under Fans read `Balanced (from 60 °C) checked=true` instead of carrying a checkmark: the flag sat in the item's text, not among its SwiftBar parameters.

## [3.13.0] - 2026-10-20

A MacBook running agents all day no longer cooks your palms. The new
`cooling` pack gives Apple Silicon Macs the fan curve macOS leaves out: it
follows the chip's temperature the way the palm rest feels it, settles the
fans at a steady speed, and lets you pick Cool, Balanced or Quiet from the
menu.

### Added

- **Fans that keep a MacBook cool to the touch (`--pack cooling`, Apple Silicon).** macOS holds the fans near their minimum while agent workloads keep the SoC at 75–85 °C, so the palm rest takes the heat. `tuidev-fan` ([`lib/fan/tuidev-fan.swift`](lib/fan/tuidev-fan.swift)), built at install with the Command Line Tools, runs as the root LaunchDaemon `dev.tuidev.fan` and raises the fans with the hottest CPU or GPU core averaged over minutes, the way the palm rest and keyboard take the heat in, from their minimum at 60 °C to their maximum at 95 °C, switching to a prompt average when the chip itself needs air, full speed at heavy thermal pressure. It takes a fan only for more air than macOS gives it, changes speed in steady steps rather than surges, polls every 2 s only while it matters (10 s otherwise; mode changes and thermal pressure are events), and hands the fans back to macOS on any error, exit and system sleep. One `sudo` prompt installs it, and again only when its source changes. `agents cool [cool|auto|quiet|max|off]` shows and switches it without a password (cool starts the fans at 55 °C for palms first, quiet at 70 °C), the menu's System section gets a Fans line with those modes, and a `temp` title token shows the SoC's °C ([agent-workflows.md](docs/agent-workflows.md#fans---pack-cooling)).

## [3.12.1] - 2026-10-16

A Herdr server that systemd runs now upgrades live through its unit's own reload and never through `herdr update --handoff`, which can stop every pane.

### Changed

- **systemd units hand Herdr over through their reload.** On Linux, when a systemd user unit runs a Herdr server (`herdr.service`, `herdr-session@NAME.service`, or any unit a server's cgroup names), `update.sh --packages` installs the new release binary itself (sha256 checked, renamed into place, no `herdr update`). It then runs `systemctl --user reload` (300 s at most) for each unit whose server is on an older binary and whose `ExecReload` runs a `herdr-handoff` wrapper with `NotifyAccess=exec` (or `all`). A failed reload is a warning with the `journalctl` command, and the next unit still goes. A unit without that reload is skipped with a hint. `update.sh --check`, the herdr pack and `make check` point at the reload on such hosts. macOS and hosts without systemd units behave as before.
- **No more `KillMode=process` advice.** It keeps the panes but leaves the new server unsupervised in a unit systemd thinks has stopped. The docs and the service-file notes recommend an `ExecReload` that hands over and reports the new `MAINPID` instead ([agent-workflows.md](docs/agent-workflows.md#fleet-attention--herdr---pack-herdr), practice 5).

### Fixed

- **`herdr update --handoff` never runs against a systemd-supervised server.** Every systemd unit now blocks it. Before, a unit with `KillMode=process` (and `Restart` other than `always`) let it through.

## [3.12.0] - 2026-10-16

Upgrade Herdr without stopping a single agent, and read the menu at a glance.
Herdr now installs as its own verified release binary and upgrades live with
a handoff, so running agents keep their context. The menu shows one line per
CLI for usage, alerts only for the pane you aren't looking at, and keeps Herdr
upkeep out of the way. Waits are measured for every Claude session, in Herdr
or not, from the moment the dialog appears, and tools that run agents get a
key to match them.

### Added

- **A join key for fleet tools.** `agents json` gives each agent `herdr_pane` and `session_id`, and `agents tsv` adds one `ident PID PANE SESSION` record per agent, so tools that run agents can match their own records to ours. The session id comes from Claude Code's own record, Herdr, or a resume on the command line.
- **Waits outside Herdr.** `agents report --view waits` now counts Claude Code sessions in tmux or a plain tab too: new shipped hooks time each permission and idle prompt until your next prompt, turn end or the approved tool's start (its `duration_ms` taken off, so a long `make test` you approved doesn't count as waiting). A permission wait starts the moment the dialog shows (a `PermissionRequest` hook that prints nothing, so it never answers the dialog), not when the notification comes about six seconds later; calls approved without you count nothing. The hooks start `agents` only when a wait could open or end for that session. A session Herdr shows is counted once, by Herdr.
- **Usage limits per Claude account.** A second `CLAUDE_CONFIG_DIR` (work and personal) no longer overwrites the first: each account's 5h and weekly limits are kept under its directory's name (`.claude-work` is `work`), and `agents limits`, `--json` and the menu list them side by side, the plain `~/.claude` account first. A directory named just `claude` (`/work/.claude`) takes its parent's name and a short checksum of its path (`work-87c58`), so it never shares a row with `.claude-work`. Existing `limits.tsv` files keep working; their old shared reading leaves the menu once an account's own reading of that window supersedes it.
- **`make check` watches Herdr's logs.** Herdr doesn't rotate them and its server keeps its log open, so the health check warns once the server or client log passes 50 MB (`HERDR_LOG_WARN_MB`) and gives the command that trims them, to run the next time the server is stopped anyway (never a reason to restart it).

### Changed

- **A calmer, denser menu.** Usage is one line per CLI with its windows side by side (`Claude: 5h 57% · wk 27%`); each Claude account gets its own line, Antigravity's models collapse to each window's highest, and a gauge turns orange at 80% and red at 95%, with the reset time inline only then. Resets, per-model rows and the reading's age move to the line's submenu. Today's tokens, denials and compactions share one `Today:` line, and CPU shows as whole percents.
- **Herdr upkeep is no longer an alarm.** A newer Herdr waiting for the next server restart leaves Needs you, the icon and the title; a gray Maintenance line names the versions and offers the restart commands only while no Herdr session is working.
- **Alerts know which Herdr pane you're looking at.** Inside Herdr the banner is skipped only when Herdr's focused pane is the agent's own; a session in another pane or tab still alerts you. When Herdr can't answer, the banner shows.
- **Herdr installs directly and upgrades live.** The herdr pack installs Herdr's release binary in `~/.local/bin` (macOS and Linux), checked against the sha256 its GitHub release lists (`scripts/lib/release.sh`), instead of Homebrew's, which refuses to update itself. `update.sh --packages` runs `herdr update --handoff` while a server runs, so a new release reaches the server without stopping its panes, and never upgrades Herdr through brew; a Homebrew herdr it switches to the release binary, retrying on every run until that succeeds. It skips the handoff, and says what to change, when launchd's `KeepAlive` or systemd's default `KillMode` supervises the server, since either would fight the old server's exit. `make check` no longer advises a restart: a stale server is handed over or picks up the new binary at its next start, and large logs are trimmed the next time it is down anyway. `uninstall.sh` removes the binary only in an optional step of its own, and never while a Herdr server runs from it.
- **Migration from Homebrew's Herdr** (`202610161843_herdr_direct_install`): on machines with the herdr pack it installs the release binary, then prints what is left: a LaunchAgent or systemd unit that names Homebrew's binary or would upset a handoff (the file is yours, so it is never edited), and `brew uninstall herdr` once no server runs Homebrew's binary. It never stops a server or uninstalls anything.

### Fixed

- **Herdr status goes to the right session when two CLIs share a pane.** The agent Herdr sees in a pane now matches only the session of its own kind, so a `codex` started beside `claude` never takes its status. A kind agents doesn't know, or one of your own `AGENTS_NAMES`, still matches the pane's only session.
- **Herdr notices clear themselves.** A stale-server or outdated-integration item is rechecked every minute, and at once after the server restarts, instead of lingering up to an hour.
- **The Herdr screenshot renders with podman.** `make screenshots` and its Herdr demo fleet run on Apple `container` or podman (`TUIDEV_CONTAINER_RUNTIME=podman`), so a Mac whose Apple container VMs have no network can still render it.
- **Tests no longer flake on a busy machine.** The agents hook and needs tests wait for the outcome they check, with generous ceilings, instead of a tight wall-clock bound.

## [3.11.0] - 2026-10-16

Know where every agent stands, and how much plan you have left. The menu
matches each session to its exact Herdr pane and names it by its task,
lists finished work beside the questions waiting for you, shows every CLI's
usage limits, and measures how long agents wait on you. And when you're at
your desk, an agent that needs you rings once, not twice.

### Added

- **Usage limits for every CLI.** A new Usage section in the menu and a
  new `agents limits` command show how much of each plan window is used and
  when it resets: Claude Code's 5-hour and weekly limits, Codex's plan
  windows, and Antigravity's quotas per model group. A window turns orange
  at 80% and red at 95%, which also tints the icon. The section also shows
  today's tokens, denials (with the top reason) and compactions, and a
  `limit` title token can show the highest share.
  - Claude Code reports its limits only to its status line, so the shipped
    settings run `agents statusline`, which records them and prints a
    compact line (`Opus 5.5 · ctx 42% · 5h 24% · wk 41%`). A status line of
    your own is kept; set `AGENTS_STATUSLINE_CMD` to run it behind ours.
  - Codex readings come from its logs, and Antigravity's from
    `agy -p /quota` (no tokens), at most every 10 minutes and only after
    you used Antigravity. Grok and
    Cursor's CLIs don't expose their limits locally.
- **More CLIs.** Antigravity (`agy`), Grok and Cursor's CLI sessions count
  in `agents` and the menu, and Grok's tokens join the token report.
- **How long agents wait on you.** `agents report --view waits` shows how
  long sessions in Herdr panes waited for your answer (blocked) or sat
  finished and unseen (done), by project, beside the notifications they
  sent and the banners skipped. Half an hour or more of waiting becomes an
  insight the menu can show: "Agents waited on you 47 min today (top:
  billing 20 min; 12 notifications)". `notify.sh` logs each notification
  to `notify.tsv` (session, project, kind and channels, never the message).
  Both files are private, pruned with the history, and off with
  `AGENTS_HISTORY=0`.

### Changed

- **Every session in its exact Herdr pane.** An agent started in Herdr
  carries `HERDR_PANE_ID`, which `agents` reads in one `ps` (or from
  `/proc` on Linux), so two sessions in one directory no longer swap
  statuses, and `agents jump` and `peek` go straight to the pane. Rows show
  Herdr's task title ("Fix the login flow · app · claude · working").
- **Finished sessions in Needs you.** Sessions Herdr marks done ("finished,
  to review") follow the blocked ones, with `· N done` in the title. They
  never tint the icon.
- **The menu keeps up with Herdr.** It asks Herdr again when its 10-second
  cache is stale, waiting at most a second, instead of showing what Herdr
  said a minute ago.
- **The banner waits until you're away.** Inside Herdr on a Mac,
  `notify.sh` skips the macOS banner while you're at the Mac looking at the
  session's terminal: the screen is unlocked, a key or the mouse moved in
  the last 2 minutes, and the terminal app the session's Herdr client runs
  in is in front. The toast and Herdr's own sound are the one alert. Checks
  run once, when the hook fires (`ioreg`, `lsappinfo`: no daemon, no
  permission prompt); one that fails counts as away, so the banner shows as
  before. `TUIDEV_NOTIFY_PRESENT_IDLE` sets the idle limit and
  `TUIDEV_NOTIFY_BANNER=always` keeps the old behavior. A detached Herdr
  session, tmux and a plain terminal tab keep the banner.
- **Notifications say what they are about.** With `jq` installed, the
  toast and banner show Claude Code's own message ("Claude needs your
  permission to use Bash") instead of the hook's fixed text.
- **Herdr upgrades are followed through.** `make check` and the menu (an
  hourly background check) name the integrations `herdr integration
  status` reports as outdated, with the command for each, and a running
  server older than its client. Herdr 0.9.5 needs both: it no longer
  installs Codex turn hooks, and until you reinstall, Codex sessions start
  with a "clamping Interrupt hook timeout" warning.
- **Herdr 0.9.4 and 0.9.5 in the docs.** Closing the shell that started
  Herdr no longer stops its server (stop it with `herdr server stop` or
  `SIGTERM`, not `SIGHUP`), and a Mac restart keeps your agents' sessions.
  A Ghostty `text:` keybind can send the prefix and a key in one press:
  `keybind = cmd+shift+o=text:\x02o` opens the last notification's pane.
- **Phone pushes are an escalation.** ntfy fires only when nothing on the
  machine could show the notification. If another service already pushes
  to your phone when an agent waits, leave `NTFY_URL` unset.
- MCP servers whose copies are all idle `mcp-lazy` proxies read "4 lazy
  proxies · server not started", not "4 copies".
- Codex 0.163: `/daemon` can restart the background server.

### Fixed

- **`update.sh --configs` refreshes `notify.sh`.** Only `install.sh` wrote
  `~/.local/bin/notify.sh`, so machines that only updated kept an old one
  and missed notification changes.

## [3.10.1] - 2026-10-15

Numbers you can quote: token costs that match the official price list, a
menu whose report shows the same day as its lines, and insights that say
where to look.

### Fixed

- **API-equivalent costs.** Claude Haiku 5.5 is priced (it showed as
  "unpriced", so Explore and other Haiku subagents were left out of the
  total), and Claude Sonnet 5.5's cache reads cost $0.10 per million tokens,
  not $0.20 (its cache-read multiplier is 0.05x). Prices checked against the
  official page on 2026-10-15. Haiku 5.5's long-prompt tier (prompts over
  100,000 tokens cost 5x) is not modeled, because costs are summed per model:
  its cost is a floor.
- **"Sessions of unknown type" is now "Commands with no known agent"**, and
  says where they ran: `Commands with no known agent spent 1.4 h in 18
  polling loops today (12 in sandbox-vms)`. These are foreground commands:
  only a background task's output or a subagent's worktree names the agent
  that ran one. The agents view calls them `(no agent)` and says why, and
  the insight points to `agents runs`.
- **The menu's Open report, and a click on its insight, show today**, like
  the menu lines above them.
  `agents report` alone covers the last 24 hours, which is why its totals
  (4.5B tokens) did not match the menu's (2.9B today).

## [3.10.0] - 2026-10-15

MCP servers that start when a session first uses them. Every Claude Code and
Codex session starts every server you configured, so five sessions with a
browser MCP hold five copies of it whether or not one opens a page.

### Added

- **`mcp-lazy` and `agents mcp lazy NAME`.** The `monitoring` pack installs
  `mcp-lazy` beside `agents`: a stand-in for a stdio MCP server, about
  10 MB of Perl (macOS's own `/usr/bin/perl`, core modules only) where an idle
  chrome-devtools server holds 60 MB, or about 120 MB through npx. It answers
  what a session asks first (`server/discover`, `initialize`, `tools/list`,
  the prompts and resources lists, `ping`) from a cache of the server's own
  answers, and starts the server on the first request it cannot answer,
  usually a tool call, replaying the session's `initialize` to it; then every
  message passes through unchanged. The cache follows the server: a new
  version, another working directory (for relative args) or other values of
  its own env variables start a new one; it keeps each kind of client's
  answers (protocol version and capabilities: Claude Code and Codex differ,
  so both stay lazy); and once the server starts, a changed tool list
  updates it and tells the session (`notifications/tools/list_changed`), a
  changed `initialize` answer replaces the cached one. A session that closes
  stdin still gets its answers. A server that crashes fails
  only its pending requests and starts again on the next; when the session
  ends, its process group is stopped. `agents mcp lazy NAME|--all` rewrites
  the server's command in `~/.claude.json` (user and local scope) and Codex's
  `config.toml`, never a project's `.mcp.json` or a plugin's, with a backup
  of each file first; `agents mcp eager` puts it back, and `uninstall.sh`
  does that for all of them. Verified on a Mac with Claude Code 2.1.300,
  Codex and chrome-devtools-mcp 1.11.0: an idle session of either holds
  mcp-lazy alone (4 to 11 MB) and starts no server, and a `list_pages` call
  from either starts it and gets its answer.
- **`agents mcp` and the menu show lazy servers.** `(lazy)` after the
  command, a hint with the copies not started yet, and `via mcp-lazy: not
  started, starts on its first tool call` in the menu. The hint for a server
  running in many sessions now names `agents mcp lazy` too.

### Fixed

- **Codex `args` over several lines with a comment on one.** The inventory
  read nothing after the comment, so a server could lose the word that names
  its process; each line is now read on its own.

## [3.9.1] - 2026-10-15

Verified end to end on a Mac: a click on an agent's banner lands in its
Herdr pane in the running Ghostty, and the menu's windows open there too.

### Fixed

- **Docs:** turning notifications back on after a "Don't Allow" goes
  through System Settings › Notifications › terminal-notifier; on macOS 27
  `tccutil reset UserNotification` fails, so the docs no longer offer it.

## [3.9.0] - 2026-10-15

A fully linked loop. When an agent needs you, the banner is a door: click it
and you land in that session's Herdr pane, tmux pane or Ghostty tab, in the
Ghostty you already run. And the menu now says what the memory behind your
MCP servers is: which server, who configured it, how many copies run (one
per session) and what to do about it. This release also carries 3.8.1's CI
fix, which was never tagged on its own.

### Added

- **`agents mcp` says what runs.** A RUNNING column gives each server's
  copies now (every session starts its own, and stale trees keep theirs) and
  their memory in use (RSS), from one `ps` and the classify pass. A Claude
  Code server at user scope running in several sessions gets a hint
  (`chrome-devtools: 5 copies · 851M — user scope starts one per session;
  scope it to the projects that use it`), and so do stale copies.
- **Click a notification to jump to its session.** On a Mac, `notify.sh`
  posts its banner through terminal-notifier, which the `monitoring` pack now
  installs (macOS only: `pkg_install` skips it on Linux). When the hook runs
  under a `claude` or `codex` process, `agents root-of` pins that session as
  `PID@START` when the hook runs, and a click runs `agents jump PID@START`:
  the Herdr pane, the tmux pane, or the Ghostty (1.3+), iTerm2 or Terminal
  tab, worked out at the click and refused if the pid has been reused. The
  banner also brings the session's terminal app forward (`-activate`, by its
  bundle id), and a newer notification from the same session replaces the
  older one. What a click runs is only `agents` by its absolute path, the
  hook's `PATH` and the checked token, built and quoted in one place
  (`agents`) and handed to `notify.sh`; titles and messages reach
  terminal-notifier as arguments, never a shell, escaped where it would
  misread them (a leading `[`, `(`, `{`, `<`, quote or `-`). The first click
  asks to let terminal-notifier control the terminal app; declined, a click
  still selects the pane but only brings the app forward. Without
  terminal-notifier, the banner is `osascript`'s as before; when
  terminal-notifier times out, it is not repeated through `osascript`.
- **`agents root-of PID`**: the agent session a process runs under, as
  `PID@START`, with its terminal app, that app's bundle id (for tmux and
  Herdr, the app their clients run in) and the command a click on its
  notification runs. It takes one `ps` and calls neither tmux nor Herdr.
- **The menu's notifications** (`--notify`) use terminal-notifier too, and
  the cleanup hooks' "Stopped N background commands" notification jumps to
  its session, in a group of its own, so it never replaces that session's
  "Needs your approval" banner.

### Changed

- **The menu's MCP servers group by server.** Where the CPU goes › MCP
  servers opens with a gray line saying its size is memory in use now (RSS),
  not data sent. A server in several sessions is one line
  (`chrome-devtools · 5 copies · 0% · 851M`, `, 2 stale` when some outlived
  their session) whose submenu says who configured it and what that means
  (`user scope (~/.claude.json) — starts in every session`, a project's
  `.mcp.json`, local scope, a plugin, Codex's config), how it starts when its
  command line shows a launcher (`via npx (adds an npm wrapper process)`,
  uvx, docker), then each copy with its Jump, Peek and Details as before. A
  server running once keeps its single line, with those lines in its
  submenu. Only scopes and paths are shown, never a command line. `agents
  tsv` adds `mcpcfg` rows (while an MCP server runs) and a launcher column on
  MCP job rows; the inventory's cache is read once a refresh, as before.
- **On a Mac, the banner also fires inside Herdr and tmux**, next to the
  toast or status line, which can't be seen from another app. Over ssh the
  toast or status line is still the only channel, unless `agents root-of`
  finds the session in a terminal app on the Mac (a tmux server started
  over ssh and attached locally keeps a stale `SSH_CONNECTION`). Linux is
  unchanged.
- **`notify.sh` bounds the commands it waits on** (the Herdr toast, tmux,
  `agents root-of`, terminal-notifier, `osascript`, `notify-send`; the ntfy
  push has `curl --max-time`) with a timeout, so a hung notifier can't hold
  a hook, and passes the `osascript` banner's text as arguments instead of
  escaping it into the script.

### Fixed

- **A timeout stops everything the command started.** `agents` (tmux,
  Herdr, `lsof`, AppleScript) and `notify.sh` killed only the command
  itself: a process it had started kept a `$( )` waiting past the timeout,
  and the timer's own `sleep` was left behind when the command finished
  first. The command and the timer now run in process groups of their own.
- **`agents open-term` no longer starts a second Ghostty.** With Ghostty
  1.3 or later it opens a new window of the instance you run, through
  Ghostty's AppleScript, and brings it forward; the menu's Show session,
  Peek, Details, reports and Open agents watch go there too, and Ghostty
  keeps each such window until a key is pressed once its command ends. A
  second instance (`open -na Ghostty`) answered AppleScript in place of
  yours while it lived, so `agents jump` could miss your tab and a
  notification's click could raise the wrong Ghostty. `open -na` is still
  what starts Ghostty when none runs, and the fallback for Ghostty 1.2 or when AppleScript fails
  (scripting off, Automation permission refused). The command reaches
  Ghostty as an argument of the script, quoted word by word for `/bin/sh`,
  never inside AppleScript source.
- **Tests (3.8.1, untagged):** `agents pick`'s "without fzf" test no
  longer finds the Alpine image's fzf (a test names a missing one through `AGENTS_FZF`, read only
  under `AGENTS_TESTING`), and the MCP and show tests are clean under
  shellcheck 0.9 (stubs marked, no `A && B || C`).

## [3.8.0] - 2026-10-15

Every process the menu lists now has a detail view and one click to the session
it belongs to (Herdr, tmux or the terminal tab), MCP servers go by the names you
gave them, and the token report learns what the tokens would cost at API list
prices, who drove them, and which MCP servers, skills and plugins your sessions
load but never use. The menu refreshes in half the time, and the
minute-by-minute sample stays cheap on a heavy machine.

### Added

- **`agents show PID`**: one process in detail, like Activity Monitor's
  inspector: what and whose it is, its verdict and evidence (as `agents why`),
  its session (id, name, model, version, from Claude Code's
  `sessions/PID.json` or Codex's open rollout file), what that session is
  doing now (the last tool call and its target, the last line it wrote, read
  from the transcript's last 256 KiB), where it lives, its runtime, CPU, CPU
  time, memory, threads, ports, open files and children. `--watch` redraws it
  every 2 s; `--json` gives a versioned object.
- **`agents jump PID`** goes to where a process runs so you can answer it: its
  Herdr pane (by session id or processes, else by directory; `herdr agent focus`) or
  tmux pane, then the terminal tab that shows it (Ghostty 1.3+, iTerm2 and
  Terminal by tty; any other app is brought forward). **`agents peek PID`**
  prints the last lines of its tmux or Herdr pane.
- **`agents pick`**: everything in fzf, with `agents show` as the preview;
  enter jumps, ctrl-p peeks, ctrl-d opens the details live, ctrl-k kills. The
  list reloads every 2 s where fzf has `every()` (0.70+).
- **MCP servers by name.** `agents mcp [DIR]` lists the servers Claude Code
  (user, local, project and plugin scope) and Codex are configured with, and
  every MCP-server process goes by its configured name in `agents ls`, `ps`,
  `json`, `tsv` and the menu (`playwright · api · 0% · 211M` under MCP
  servers), else by its package (`@playwright/mcp` → `playwright`). Only names,
  scopes, sources and the word that starts each server are kept: never args,
  env, headers or URLs, and never a flag's value (`node --token VALUE x.js`
  keeps `x.js`). A configured server whose command line does not say `mcp`
  now counts as an MCP server; it is matched by a whole word of the command
  line, never part of one, and a word too common to name one (`ssh`,
  `cargo`, `dist/index.js`) is not used.
- **Menu:** every session and Needs-you submenu starts with **Jump to
  session**, and sessions, Needs-you items, stale processes and every row under
  Where the CPU goes get a summary (status, where it lives, busiest command)
  with Peek and Details.
- **API-equivalent cost.** `agents report` (the summary's Tokens line, the
  tokens view and their JSON) shows what the tokens would cost at API list
  prices, which now ship with `agents` (`lib/agents/prices.tsv`, Anthropic's
  and OpenAI's list prices as of 2026-09-29, with their sources). One-hour
  cache writes cost their own price, apart from 5-minute ones. A model takes
  the longest price prefix that names it up to a version boundary, so
  `claude-opus-4-8` never takes `claude-opus-4`'s price; a model without a
  price shows as `unpriced`, never `$0`. `AGENTS_PRICES` now changes or adds
  prices over the shipped ones (its old five-column lines still work), and
  `AGENTS_PRICES=off` hides costs. Costs never appear in the menu bar.
- **Tokens by session and by origin.** The tokens view adds a session table
  and splits sessions and tokens by who drove them: `you` (the CLI, desktop
  app or an IDE), `headless` (the Agent SDK, `claude -p`, `codex exec`),
  `subagent` or `fork`. `tokens.tsv` rows gain two columns,
  `cache_write_1h` and `origin`; rows written before stay valid.
- **`agents report --view context`**: per window (default 7d), the MCP
  servers sessions call and the ones their deferred tool lists load (with
  how many tools each lists, a proxy for the context it takes), skills and
  subagent types used, the enabled Claude Code plugins with what each brings
  (skills, agents, commands, MCP servers, hook events), every configured MCP
  server (Claude Code's user, local, project and plugin ones, Codex's, all
  from `mcp.sh`'s inventory) with its calls, and cleanup candidates: what is
  loaded or enabled but unused, with where to remove it. Names and
  counts only; no config value is ever printed or stored. The scan records
  what it needs in `uses.tsv`.
- `agents_session_tokens` (`lib/agents/report.sh`): one session's origin,
  CLI, project, model, calls, tokens, API-equivalent cost and the tokens no
  price names, for a view of a single session. `agents show` says
  `$3.40 API-equivalent (part unpriced)` when some of them have no price.

### Changed

- **The menu refreshes in about 0.15 s instead of 0.3 s** on a Mac with 900
  processes: the plugin forks 3 times instead of about 60, and `agents tsv`
  runs `lsof`, `launchctl`, tmux and the machine's probes alongside `ps`,
  looks up the cwds the last refresh asked about early, and classifies with
  `index()` where it used regexes.
- MCP servers' names lose their `-mcp` suffix when no config names them
  (`chrome-devtools-mcp` → `chrome-devtools`), in `agents json` too. `agents
  ls` shows the names on each session's `mcp:` line.
- **The run ledger no longer searches transcripts.** Finding which agent
  started a background command used to `grep` the session's whole main and
  subagent transcripts each time commands ended (10 s on a 395 MB session).
  The token scan, which reads every new line anyway, now notes each task id
  and whose transcript named it (`tasks.idx`), and runs before the ledger:
  the lookup takes 25 ms, with the same answers. An id not indexed yet is
  searched for only in the transcripts changed since the run started, in
  their last 8 MiB.
- **The scan state stays put.** `tokens.state` (800 KB on a heavy machine)
  was rewritten every minute. A sample now rewrites only `tokens.hot`, the
  few transcripts active within the hour, and only when it changed; the cold
  majority is rewritten when 64 lines have gone cold and once a day. A
  sample also lists only the transcripts changed since the last one and the
  hot ones; every hour it lists them all, and so does every sample while a
  first catch-up still has transcripts to read.
- **A month of tokens reads in a fraction of the time.** Once a day, the
  token rows from before yesterday become one row per day and name, at the
  top of `tokens.tsv` (some fortyfold fewer rows). `agents report --view
  tokens --since 30d` goes from 1.3 s to 0.2 s on 123,000 rows; windows of
  up to 24 hours still count each row by its time, and longer ones count
  their first day whole (the view says from when).

### Migration

- **`AGENTS_PRICES` prefixes now match only at a version boundary.** A line
  from 3.7.1 such as `claude-sonnet` no longer applies to
  `claude-sonnet-4-5`, which then takes the price that ships with `agents`,
  or shows as `unpriced` when none does: write full model ids
  (`claude-sonnet-4-5`), or end a prefix in `-` to name a whole family
  (`claude-sonnet-`). Your file only needs what the shipped prices leave
  out or what you price differently. Models whose list
  price could not be checked (such as `gpt-5-codex`, `gpt-5.1-codex`,
  `gpt-5.2-codex`) are left out on purpose: add them to your file to price
  them.

## [3.7.1] - 2026-10-15

A process that has exited is gone, even before its parent reaps it.

### Fixed

- `agents` treats a zombie (a process that has exited but whose parent has
  not reaped it yet) as gone. In a container whose init reaps late, `agents
  kill` used to wait out the whole grace period and send a pointless SIGKILL,
  and a lock or keep-awake holder that had died could look alive. This was
  also the cause of the occasional live kill test failure in containers.

## [3.7.0] - 2026-10-14

`agents` now shows where your tokens go: by model, CLI, subagent type and
project, how much the prompt cache saves, what polling and compactions cost,
and which commands you or auto mode keep denying. It reads the transcripts
Claude Code and Codex already write. Nothing is sent anywhere, and nothing
needs setting up.

### Added
- **Token telemetry.** Each `agents sample` reads what is new in the Claude
  Code transcripts (`~/.claude/projects`, subagents included) and the Codex
  session logs (`~/.codex/sessions`). It records one row per model call in
  `tokens.tsv`: model, CLI, project, session, agent type, input, cache write,
  cache read, output, and whether the call only waited on something
  (polling). It also records context compactions (`compacts.tsv`), denied
  tool calls (`denials.tsv`) and the Codex plan's rate-limit window
  (`limits.tsv`).
  - Each message counts once: the repeated lines of one message, forks'
    copies of their parent's history, and resumed or rewound sessions are
    skipped.
  - The scan reads at most 64 MiB per sample and resumes where it stopped,
    newest files first. Today's numbers arrive within minutes; a heavy
    month's history fills in over the first hour or two.
  - It works with BSD, GNU and BusyBox tools. Rows are kept for
    `AGENTS_HISTORY_DAYS` like the rest of the history; `AGENTS_HISTORY=0`
    turns it off.
- **`agents report --view tokens`.**
  - Totals and the cache hit rate, then the same columns by model, by CLI, by
    agent type (`main`, `Explore`, `implementor-complex`, `fork`…) and by
    project. Subagent worktrees count toward their repo.
  - Tokens spent polling, by agent; compactions, auto and manual; the Codex
    plan's used share and when it resets.
  - `--json`, with `schema_version` 1.
- **`agents report --view denials`.** Tool calls denied by you, by Claude
  Code's auto-mode classifier (with its reason) or by a safety check, grouped
  by command, agent and project. For a command that keeps being denied, a
  hint says what to change: an allow rule, an instruction, or nothing, when
  the classifier is holding it for you on purpose.
  - A command is recorded by its program and a known subcommand only
    (`git push`, `kubectl apply`), never an argument or option value. In a
    compound command it is the program that acts, not the `cd` or `grep`
    around it. A web fetch is recorded by host only.
- **Insights for tokens and denials.** The report's Top insights (and the
  menu's) now also flag:
  - a CLI below 70% cache hits on 1M+ input tokens;
  - polling above 5% of tokens;
  - a session that filled its context and compacted automatically 3 or more
    times;
  - a command you denied 3 or more times.
- **The menu shows today's tokens:** `12.4M tokens today · 94% cached`, under
  today's CPU. A click opens the tokens view.
- **An optional cost estimate.** Copy
  `configs/agents/agents-prices.example.tsv` to
  `~/.config/tuidev/agents-prices.tsv` (or set `AGENTS_PRICES`) and fill in
  your prices per million tokens. The tokens view and the summary then show
  an estimated dollar figure, labelled as an estimate. tuidev ships no
  prices: without the file, you see tokens only.

### Changed
- The summary report gains a Tokens line (total, cache hits, polling share,
  compactions, and the estimate when priced) and a Denials line.

## [3.6.0] - 2026-10-14

`agents` now remembers every command your agents run and tells you what to
change: a run ledger, report views with top insights (in the menu too), on a
modular codebase. And the README finally shows it: Herdr across machines,
cleanup with evidence, the menu bar and the shell, each with a picture.

### Added
- **Run ledger and `agents runs`.** Every finished command (a tool shell and
  everything under it, or a stale tree) gets one row in `runs.tsv`: when, how
  long, CPU, peak memory, exit code (from Claude Code's task output), project,
  session, the agent type that started it (`main`, `Explore`, a named
  subagent, `fork`), and whether it was a duplicate or stopped by agents. The
  menu's 10 s refresh feeds the ledger from the snapshot it already takes, so
  runs shorter than a minute count too, and `history.tsv` no longer loses a
  command's last minute. Names only, never arguments. `agents runs [--since
  24h|7d|30d|today] [--json]` lists them, newest first.
- **`agents report --view runs|waste|trends|agents`.** The most repeated and
  slowest commands (median, p90, failure rate); waste (duplicate runs, runs
  left running until a cleanup, polling time, failed runs re-run at once);
  trends against the window before, with regressions flagged; and all of it
  per agent type. `--json` for each (additive, `schema_version` 1); the
  summary adds `insights` and `runs` (`count`, `failed`, `dup`, `cleaned`).
- **Top insights.** The report opens with the three findings worth acting
  on, ranked by the CPU at stake, each saying what to do: "sandbox-vms: `go`
  test runs ×281 in 7d, 50 duplicates (9.5 CPU-h) — consider a shared test
  cache or serializing them". Each sample refreshes today's top one, and the
  menu shows it under Today (the full sentence as its tooltip); a click opens
  that view.
- **`./uninstall.sh --purge-history`** deletes the agents history; in a
  terminal uninstall asks (default: keep), `--all` keeps it.
- **`AGENTS_HOOK_LOG=1`** logs each cleanup-hook run (event, agent id,
  handback seen, tasks, matches; no command lines) to a private `hooks.log`,
  with a "Verify the cleanup hooks" guide.
- **The README tells the story, with proof:** `herdr.gif` (a real Herdr
  driving three machines, with scripted agent stand-ins), `cleanup.gif` (a
  loop stuck on a finished task, `agents why`, the report's Top insights),
  `cli.gif` (the shipped zsh and tools), and the menu bar in light and dark,
  drawn from the plugin's real output by `scripts/render_menu.sh`. All of it
  regenerates with `make screenshots`, on demo data only.

### Changed
- **`agents` is modular:** a thin `bin/agents` and `lib/agents/*.sh` plus
  `lib/agents/awk/*.awk`, one responsibility each, shared helpers in one
  place (map in docs/engineering.md). The monitoring pack installs the
  modules to `~/.local/lib/tuidev/agents`, each recorded for `uninstall.sh`;
  the health check catches a missing one. Output is byte-identical to 3.5.1
  (checked by 73 golden files under BSD awk, gawk, mawk and BusyBox), except
  durations, which now read the same everywhere: `42s`, `7m03s`, `1h05m`.
- The menu refresh forks less: one clock per refresh, and the run feed is
  skipped when nothing runs.

### Security
- Names that come from transcripts (agent types) or directories (projects)
  are reduced to plain text before they are stored or shown: no control
  characters reach your terminal, the menu or a notification.
- Locks record their holder and are taken over only when it is gone, and a
  run releases only its own lock. A sample commits its history before the run
  ledger, so a ledger failure can't make the next sample count CPU twice.
- `agents` started through a symlink to a checkout loads that checkout's
  modules, even next to an older install, and checks every awk program is
  present before it runs anything.
- `AGENTS_NOW` is honored only under `AGENTS_TESTING`, so a stray export can't
  freeze the caches.
- The screenshot tapes run in a clean environment and can't pick up the
  renderer's shell history, zoxide database or zsh config.

### Fixed
- A bad `AGENTS_JOB_*` pattern no longer prints bash's regex error.
- A sample with nothing running no longer prints an `mv` error.
- `agents report` pairs failed runs with their re-runs in the order the runs
  ended, not the order `runs.tsv` stored them.
- `uninstall.sh`: a prompt that gets no answer counts as no instead of
  aborting.
- Tests no longer depend on the length of `$TMPDIR` or its trailing slash.
- `make screenshots`: demo homes live under `/tmp`, so the demo Herdr
  socket fits the 104-byte limit.

## [3.5.1] - 2026-10-14

### Fixed
- **`agents json` and `agents report --json` on Debian and Ubuntu.** Their
  default awk (mawk) caps a single `sprintf` at 8 KiB, so a busy machine
  (many flagged commands, each with its verdict and evidence) aborted the
  JSON. Lists are now joined, not formatted.
- **Ties sort the same everywhere.** Job, project and cleanup lists that
  tie on CPU or count are ordered by name, so BSD, GNU, mawk and BusyBox
  agree (`today.tsv`, the menu and `agents report`).
- No `/proc/PID/cgroup` noise on Linux when a process exits mid-scan.
- CI: the new test harnesses are clean under the runner's shellcheck.

## [3.5.0] - 2026-10-14

Needs you now explains itself, agents stop leaving processes behind, and
`agents` shows where your CPU goes, today and over time.

### Added
- **`agents why PID`: is a Needs-you item safe to stop?** Every stale tree and
  every command flagged `stuck`, `long` or `dup` comes with its evidence and a
  verdict. The evidence: who owns it (or that its session ended), its age,
  CPU and ports, and for a polling loop the file it watches, that file's last
  line and how long ago it changed. The verdicts: **safe to stop** (a helper of
  an ended session; a loop whose file already says `[exited with code 0]`,
  `ok`, `FAIL`, `--- FAIL`…, or stayed quiet), **check first** (anything
  listening on a port; a loop judged by its age alone), **leave it** (its file
  is still changing) and **informational** (a long build or server of a live
  session). One function makes the verdict for `why`, `agents json`
  (additive `verdict` and `evidence` fields, schema 1) and the menu.
- **Menu: each Needs-you item shows its verdict** (`· safe to stop`,
  `· check first`, `· informational`) and, in its submenu, the evidence, then
  Stop command…, Copy details and Show session. Stale items get the same.
- **Claude Code cleanup hooks.** The shipped settings run `agents hook` on
  `SubagentStop` and on `SessionEnd` (`/clear`, `/resume`). Once a subagent
  hands back its final report, the background commands it left running (test
  runs, dev servers, `until …; do sleep; done` loops) are stopped; on `/clear`
  or `/resume`, the session's own polling loops and its finished subagents'
  leftovers are. Each command is matched to its process by its
  `tasks/<id>.output` file, only under the
  `claude` that ran the hook, and stopped through the usual start-time-pinned
  kill. Never another subagent's or session's work, the main conversation's
  servers, or anything under tmux or Herdr. The hook always exits 0, is a
  no-op without the `monitoring` pack, logs and notifies each stop;
  `AGENTS_HOOK_REAP=0` turns it off and `agents hook … -n` shows what it would
  stop. Even on 80 MB transcripts a hook takes about 2 s. Existing installs get the hooks with `make update-configs` (the
  settings are three-way merged). Codex isn't covered: its hook transcripts
  aren't a stable interface yet.
- **Opt-in auto-reap (`AGENTS_AUTO_REAP=1`)** stops, without asking, only the
  leftovers of ended sessions that listen on no port and polling loops stuck
  on a file quiet for twice `AGENTS_WAIT_STUCK`; never a server, a long
  command or a loop stuck by age alone. The menu runs it in the background at
  most once a minute; `agents reap --auto` does the same from cron (`-n` shows
  what it would stop). One notification sums up each run.
- **Where the CPU goes: job types.** Every process in an agent's tree (and in
  a stale one) counts toward one job: `test`, `build`, `server`, `browser`,
  `mcp`, `agent`, `wait` or `other`. A command and everything it starts share
  its job (a `go test` and the binaries it compiles are `test`); agents and
  browsers keep their own. The built-in patterns cover go, cargo, pytest,
  jest/vitest, npm/pnpm/yarn scripts, make, tsc, webpack/vite/next, dev
  servers, headless Chrome and Playwright; `AGENTS_JOB_TEST`, `_BUILD`,
  `_SERVER`, `_BROWSER` and `_MCP` add your own. `agents json` gives each
  entry its `job` and adds a `jobs` list. The menu's new Where the CPU goes
  section (`jobs` in `AGENTS_BAR_SECTIONS`) lists CPU by job, busiest first,
  each with the sessions behind it, then `Today: 3.4 CPU-h · tests 40%` and
  Open report.
- **Local history and `agents report`.** With `AGENTS_HISTORY=1` (the default)
  `agents sample` records, once a minute, the CPU time each job used per
  project and session (from per-process CPU time keyed by pid and start time)
  in `~/.local/state/tuidev/agents/history.tsv`, and every cleanup (`kill`,
  `reap`, `auto`, `hook`) in `events.tsv`. Names only, never command lines;
  nothing leaves the machine; kept `AGENTS_HISTORY_DAYS` (30). The menu starts
  the sample in the background; `agents watch` does too, and elsewhere a cron
  line does. `agents report [--since 24h|7d|30d|today] [--json]` shows
  CPU-hours by job, the top projects, CPU by session kind, the busiest hours,
  and the cleanups with the projects that leave things behind most.
- **A new orchestration rule against leaked background processes:** run tests
  and builds in the foreground or as a background task the harness reports
  on, never poll in a `sleep` loop, keep wanted servers in tmux, and stop
  everything else you started before reporting done. AGENTS.md says the same.

### Security
- **Every automatic stop needs proof, not a guess.** The cleanup hooks match
  a task to a process only by its `tasks/<id>.output` file; if that can't be
  read, nothing is stopped. Auto-reap stops a stale tree only if `agents
  sample` saw it under an agent before its session ended, only when the port
  check worked, never a `caffeinate` without `-t`, and never a loop that only
  tests that a file exists (`while [ -f lock ]`). Overlapping menu refreshes
  can't start two reaps.
- **History is private**: `~/.local/state/tuidev/agents` is 700 and its files
  600. `agents why` and the menu never show the last line of a symlink or of
  a file under the sandbox credential paths (`~/.ssh`, `~/.netrc`, …);
  `test_contract.sh` keeps that list in step with `credential-paths.txt`.
- `AGENTS_JOB_*` patterns are rejected unless both the shell and awk accept
  them.

### Fixed
- `test_agents.sh` runs the live lid tests on macOS only, so the Alpine CI
  job passes again (3.4.0's CI run failed there; the release itself was
  unaffected).

## [3.4.0] - 2026-10-14

### Added
- **`agents reap --stuck`** also stops the polling loops flagged `stuck`
  (dry run with `-n`; the same start-time checks as every kill). Plain
  `reap` still kills stale trees only.
- **`AGENTS_WAIT_STUCK`** (minutes, default 60; `0` turns it off) in
  `~/.config/agents.conf`. A bad value for it, or for the `AGENTS_LID*` keys,
  set in the environment falls back to the default with one warning, as one
  in the file is ignored.
- **Keep awake with the lid closed (macOS): Awake › Lid closed too… in the
  menu, or `agents awake lid 3h`.**
  `caffeinate` can't keep a closed lid awake, so this runs `pmset -a
  disablesleep 1` after macOS's own admin dialog, every time. No sudo rights
  are stored. It is always time-boxed (`AGENTS_LID_MAX`, default 8h). The
  same root command starts a small root-owned guard in a session of its own
  (perl's `setsid`), which turns lid sleep back on when the time is up, below `AGENTS_LID_MIN_BATTERY` (20%) off AC, or
  when thermal pressure reaches heavy. The usual `caffeinate -di` holder
  runs alongside for the same time. `agents awake off` ends it early (one more
  dialog), and `agents awake restore` turns lid sleep back on whatever
  disabled it; `awake on` and `awake agents` replace only the `caffeinate`
  holder and leave lid mode running. The dialog comes from
  `/usr/bin/osascript` started with an empty environment, and the root
  command uses absolute paths only. A guard is signalled, or counted as
  running, only while it is root's (real uid) and named `agents-lid-guard`.
  Lid mode is never left without a guard: the root command checks the guard
  two seconds after starting it and restores sleep itself if it is gone, and
  `agents` checks again after the dialog returns ("lid mode failed to start;
  sleep restored"). macOS keeps the setting across a reboot that kills the
  guard, so `agents`, `agents awake status`, the menu (a red Restore lid
  sleep…) and `make check` warn: "lid sleep is disabled and nothing will
  restore it"; `awake off` then restores it too. The menu's Lid closed too…
  group (1h, 3h, 8h) shows by default (`AGENTS_LID=0` hides it), End lid mode
  now… appears while it is on, and its results come back as notifications.
  Linux reports it as unsupported. `agents json` gains a `lid` object, and
  `awake.mode` can be `lid` (still `schema_version` 1).

### Changed
- **The README presents tuidev as a terminal dev environment for AI coding
  agents, not a process monitor.** It opens with a short GIF tour (the shell,
  `agents`, `sbx`) and seven pillars: the modern terminal and its tools (with
  a table by category), sandboxed agents, tiered orchestration, agent
  workflow support (worktrees, notifications, Herdr, `hunk`), `agents` and the
  menu bar, remote sessions, and an undoable install. VISION, the quick start
  and CONTRIBUTING open with the same description, and the social preview
  card's subtitle is no longer monitoring-centric.
- **New images:** `docs/assets/tour.gif` (the hero) and `shell.png` (the real
  Starship prompt with the shipped config and palette, `ll src` with icons
  and a git column, `rg`, and `git diff` through delta, in a demo repo), from
  `tour.tape` and `shell.tape`. The tapes' font falls back to the Symbols
  Nerd Font so the icons render; `make screenshots` warns when it is missing
  (`brew install --cask font-symbols-only-nerd-font`).
- **The `sbx` screenshot tells a before/after story.** It reads a made-up key
  without a sandbox, then shows `sbx` refusing that read, the AWS credentials
  and a write to `~/.zshrc`, while `make test` still runs. Its demo home is
  now `/Users/Shared/NAME` (strict lets `sbx` write to `$TMPDIR`, which would
  have made the write denial false).
- **`make screenshots` is stricter.** It deletes each tape's old images first
  and fails if one is not written: VHS can drop a `Screenshot` that is a
  tape's last command, so the tapes now end with a `Sleep`.
- **`make check-paths`, and `make ci-test` runs it.** CI's "no hardcoded
  paths" scan moved into `scripts/check_paths.sh`, which the workflow and the
  new target both call, so the local gate catches what CI would. The
  screenshot demo's home, `/Users/Shared/NAME`, is an accepted placeholder.

### Fixed
- **A polling loop that never ends no longer reads as a calm "waiting".**
  Claude Code ends a background task's `.output` with `[exited with code N]`,
  so a subagent's `until tail -1 $F | grep -q ok; do sleep 5; done` spins
  forever, and `agents` showed it as a gray hourglass for hours. A `wait`
  loop is now also flagged `stuck` once it has run `AGENTS_WAIT_STUCK`
  minutes, unless the file it watches changed within that time (a long
  build's log: the producer is alive). The watched file is the first absolute
  path its condition gives to `tail`, `head`, `grep`, `cat`, `test`, `[` or
  `[[`, directly or through `F=/path` before the loop; one `find -mmin`
  checks every such file.
  `agents ps` shows `stuck`, `agents json` adds it to the tool's `flags`
  (still `schema_version` 1: the flag is added next to `wait`), and the menu
  shows an orange hourglass with Stop command… under Needs you, which tints
  the icon but doesn't count as blocked. `docs/agent-workflows.md` tells
  agent authors to match the exit line or cap their tries.
- **The Starship prompt shows its Nerd Font icons again.** The shipped
  `starship.toml` had lost every glyph in the Unicode private-use area: the
  git branch, Python, Node, Rust, Go, Java and Docker symbols were plain
  spaces; `~/Downloads`, `Music`, `Pictures`, `workspace` and `projects`
  showed as a blank instead of an icon; and the conflicted, stashed, renamed
  and deleted git states were empty, so they never showed. They are glyphs
  again (the branch is U+F418), and the four git states use Starship's
  defaults (`=`, `$`, `»`, `✘`). `./install.sh` or `make update-configs`
  refreshes the managed block.

## [3.3.3] - 2026-10-14

### Added
- **Reproducible screenshots: `make screenshots` (macOS).**
  `docs/assets/agents.png`, `sbx.png` and the 1280×640 `social-preview.png`
  are rendered with VHS from tapes in `docs/assets/tapes/`, in the Tokyo
  Night palette and the Ghostty font. The `agents` and `sbx` tapes run in a
  throwaway home, and `agents` reads fixture process tables and working
  directories through stubbed `ps`, `lsof` and friends (and never signals),
  so no image shows the machine that rendered it. The SwiftBar menu can't be
  recorded headlessly; `docs/assets/tapes/README.md` has a by-hand recipe
  over the same fixtures. How and when to re-render is in
  `docs/engineering.md`.

### Changed
- **A README for newcomers.** One-line value proposition, a screenshot of
  `agents` up top, "Why tuidev" as outcomes (credentials kept from agents,
  agent processes in view, tiered subagents, an install you can undo,
  durable remote sessions, one palette, Linux), who it is and isn't for,
  and a packs-at-a-glance table. The docs index is unchanged, plus a row
  for the screenshot tapes; a release badge joins CI and license.
- **The quick start says to install Claude Code and Codex first** (tuidev
  configures them, it doesn't install them) **and installs `--pack ai-clis`
  in step 1**, so `claude` and `codex` are sandboxed in step 2 as the guide
  says. VISION, the quick start and CONTRIBUTING open with the same
  positioning as the README.

### Fixed
- **`agents` uses the full width of a wide terminal.** It asked `tput cols`
  for the width inside `$( )` with stderr silenced, where `tput` sees no
  terminal and answers 80, so the CWD column and long commands were cut
  unless `COLUMNS` was exported. It now reads the size from the tty.

## [3.3.2] - 2026-10-14

### Changed
- **The `ui` pack no longer installs Stats.** The `monitoring` pack's
  SwiftBar menu shows CPU, memory, load, battery, thermal pressure and the
  energy mode, so a second stats app only duplicated it, and the health
  check stops requiring `Stats.app`. Stats stays installed where it is;
  remove it with `brew uninstall --cask stats` if you use the agents menu.

## [3.3.1] - 2026-10-14

### Fixed
- **Duplicate counts in the agents menu read `2×` again.** Under macOS's
  `/bin/bash` 3.2, which SwiftBar runs the plugin with, "Stop duplicates"
  and the Needs you line showed a garbled character instead of the count.
- **CI is green on macOS again.** The apt package-update test now runs on a
  Mac too, and the shellcheck job accepts the runner's older shellcheck.

## [3.3.0] - 2026-10-14

### Added
- **`agents`: see and clean up agent processes (`--pack monitoring`).**
  Every `claude` session starts its own MCP servers, and a session that dies
  badly leaves them running under launchd. `agents` lists each `claude` and
  `codex` tree (CPU, memory, cwd, ports, Herdr status; the Codex app-server
  daemon gets its own row), flags orphaned MCP servers, npx helpers,
  `caffeinate` and dev servers as stale, and shows CPU hogs of any owner.
  `agents kill`/`reap`/`term` signal descendants first, re-check each
  process's start time before every signal, and refuse pid 1, their own
  parents, other users' processes, system and session processes (Finder,
  loginwindow, your terminal, `/System/Library`) and running as root. Nothing
  that hosts a session (a shell, tmux, screen, zellij, Herdr, an agent), no
  launchd job and no systemd service is ever called stale. `agents awake`
  keeps the Mac awake with `caffeinate -di` (for a duration, or while agents run), and `agents thermal`
  shows thermal pressure and the energy mode. `agents watch` redraws live;
  `agents json`/`tsv` are machine-readable. Standalone bash 3.2, no sudo.
- **SwiftBar menu for agents and the system (macOS).** The `monitoring` pack
  installs SwiftBar and an `agents` plugin that also covers a stats app. The
  title is an SF Symbol, the session count and `· N blocked` when sessions
  wait for you, tinted only when something needs a look. The menu leads
  with what needs you (blocked sessions), then one line per session
  (project, status dot, CPU, memory; path, Copy path, Open in Finder and a
  dialog-confirmed Kill session… in its submenu), stale processes and hogs
  only when there are any, keep-awake with the active choice checked, and a
  two-line system view (CPU, memory, load with the busiest processes;
  battery, thermal pressure, energy mode). Actions report their result as a
  notification, and windows open in your terminal (`agents open-term`,
  `AGENTS_TERMINAL`: Ghostty, iTerm, WezTerm, kitty or Terminal) rather than
  SwiftBar's Terminal.app. A refresh takes 0.2–0.6 s depending on load;
  Herdr's answer is cached and never waited on. A plugin folder you already
  set is kept.
- **What each agent session runs.** `agents ls` and `watch` list under each
  session its MCP servers on one line and its busiest commands: the real
  command of each tool shell (`go test -race ./internal/web`, not the
  `zsh -c … eval` wrapper), how long it has run, its CPU and the worktree
  subagent it runs for. Commands running twice are flagged `dup`, over 20
  minutes `long`, and a full core or more `hot` (polling loops agents
  wait on are marked `wait` instead). `agents ps PID` lists
  everything. In the menu, a session shows how much of its CPU its commands
  use, lists them under Running with Stop command…, and duplicates and
  long-running commands appear under Needs you with Stop duplicates (keep
  newest)…. `agents json` gains `schema_version` 1 and an `activity` object
  per session, documented as a stable contract.
- **`~/.config/agents.conf`.** Thresholds, the menu-bar title tokens and
  icon, which sections show and in what order, and the refresh interval, in
  a commented file placed once and never overwritten. It is read as
  `KEY=value`, never sourced: unknown keys and bad values are reported and
  ignored. `agents config` prints the settings in effect.
- **Package updates on Linux.** `update.sh --packages` (and `make update`)
  stopped at "brew not found" on apt, dnf and pacman machines. It now checks
  the pack packages the native manager installed and upgrades the outdated
  ones in one batch, never installing anything new. Without root or
  passwordless sudo it reports from the cached lists and prints the
  `sudo` command instead of prompting. A failed probe reads "status
  unknown", apt keeps auto/manual marks, and pacman gets `sudo pacman -Syu`
  rather than a partial upgrade.

### Changed
- **Tailscale installs as the `tailscale-app` cask.** Homebrew renamed the
  cask and moves existing installs itself; a migration renames the record in
  `~/.config/tuidev/manifest` so uninstall uses the new name.
- **CI's macOS job runs on `macos-26`, and the Linux test image on Alpine
  3.24.**

### Fixed
- **Repo check no longer claims "up to date" after a failed fetch.**
  `update.sh --check` compared against the stale upstream when `git fetch`
  failed (or under `--dry-run`) and reported success. It now says the status
  is unknown, fetches the branch's own remote, reports a missing upstream,
  and tells ahead from behind.
- **A moved checkout's old path no longer sticks.** Re-running `install.sh`
  read the profile's old `repo=` path over its own location and wrote it back
  to the profile and `~/.config/tuidev/env`, so repo sync kept skipping a
  directory that no longer existed. The installer now records where it runs
  from, and `update.sh` falls back to its own checkout when the recorded path
  isn't one.
- **`dust` and `bottom` install on Debian.** apt ships them as `du-dust` and
  `btm`; `pkg_install` reported both as unavailable. apt probes also run
  under `LC_ALL=C` and ignore removed-but-configured packages.

## [3.2.8] - 2026-10-07

### Fixed
- **No install hint for packages the distribution lacks.** Without
  passwordless sudo, `pkg_install` put every missing package in its
  `sudo apt-get install` hint, including ones apt can't supply (Debian has no
  `zsh-completions`). It now probes the cached lists first and reports those
  as unavailable.

## [3.2.7] - 2026-10-07

### Fixed
- **No sudo warning for packages already present.** Without passwordless
  sudo, `pkg_install` warned and printed an install command before checking
  what was installed, so packs on such Linux boxes flagged tools they had
  (`vim not installed`). It now asks for root only for missing packages.

### Changed
- **Clickable file paths.** The orchestration policy asks agents to write
  file paths as Markdown links to absolute `file://` URLs, which Claude Code
  emits as OSC 8 links: Ctrl-click in Herdr or Cmd-click in Ghostty opens the
  exact file, where plain-path matching grabs stray dots and words.
- **Herdr link clicks documented.** `agent-workflows.md` says Herdr opens pane
  links on Ctrl-click (Cmd-click never reaches it), Shift-Cmd-click hands the
  click to Ghostty, which also opens plain file paths, panes from before the
  `FORCE_HYPERLINK` fix need `exec zsh`, and OSC 8 clicks on saved-machine
  panes don't work yet (herdr#4447).

## [3.2.6] - 2026-10-02

### Changed
- **Herdr docs cover sessions and devices.** `agent-workflows.md` explains
  one session per machine versus named sessions, which session a saved
  machine joins, the `HERDR_SOCKET_PATH`-wins-in-a-pane pitfall, and a
  systemd user unit plus linger for always-on nodes. The cheatsheet gains
  `session list/attach/stop` and `machine status`; `remote.md` shows joining
  Herdr from a phone and a phone-friendly second prefix (Herdr 0.9.2).
  `machine add` examples drop the now-optional `--label`, and the docs note
  that `herdr update` must run outside Herdr.

## [3.2.5] - 2026-10-02

### Fixed
- **Clickable links in Herdr panes.** Herdr 0.9.2 sets `TERM_PROGRAM=herdr`,
  so Claude Code stopped emitting OSC 8 links; `.zshrc` now exports
  `FORCE_HYPERLINK=1` inside Herdr panes unless it is already set.

### Changed
- **`update.sh --packages` names Apple `container`.** It is pkg-installed, so
  no pack tracks it; the run now prints its version and Apple's
  `update-container.sh` path (checked against container 1.5.0 and Podman 6.1.3,
  neither of which changes a command tuidev uses).

## [3.2.4] - 2026-09-29

### Added
- **`uv` and `xh` in `--extras`.** uv for Python versions, venvs and tools;
  xh replaces httpie.
- **One credential list.** `configs/sandbox/credential-paths.txt` is the
  canonical deny set; `test_contract.sh` fails when `bin/sbx`, the `.sb`
  profiles, the Claude deny rules or the docs drift from it.

### Changed
- **`.zshrc` loads Node only through fnm.** The nvm fallback is gone; a
  migration warns machines still on nvm and leaves `~/.nvm` alone.
- **`--pack monitoring` is `lazydocker` and `bottom`;** `k9s` is out.
- **`health_check.sh` recognizes `--pack orchestration`** by its rule file.
- **`test_theme.sh` skips the live tmux check** when a sandbox denies the
  socket, instead of failing the gate.

### Removed
- **`--pack cmux`** (tmux is the multiplexer) and **`--pack mosh`**
  (`--remote` already installs it). Migrations drop both from your recorded
  packs; the apps stay installed.
- **Hidden Bar** from `--ui`; macOS hides menu-bar items natively.
- **`ncdu`, `bandwhich`, `fastfetch`, `httpie`** from `--extras`, with the
  `sys` and `http` aliases, and the pyenv shims line from `.zshrc`.
- **`scripts/setup_agent_configs.sh`.** Claude Code and Codex read
  `AGENTS.md` natively.

## [3.2.3] - 2026-09-28

### Added
- **`--pack hunk`.** Installs [hunk](https://hunk.dev), a review-first diff
  viewer for agent-written changesets (`hunk diff --watch`, `hunk show`), from
  Homebrew. Opt-in because upstream is 0.x; it writes nothing to `$HOME` and
  prints the `git config --global core.pager "hunk pager"` opt-in.
- **Background sessions in `docs/agent-workflows.md`:** `claude --bg`,
  `claude agents`, `attach|logs|stop|respawn|rm`, `/bg` and `/fork` (each in
  its own worktree), Codex's worktrees-by-default, and how background
  sessions treat git and the `ask` rules.
- **Recent sandbox behavior in `docs/sandboxing.md`:** `!` commands run
  outside Claude Code's sandbox, `sandbox.network.strictAllowlist` for
  unattended runs, `sandbox.ripgrep` and `excludedCommands` scope, and
  Codex's background server relative to `sbx`.

### Changed
- **tmux: the current window keeps its plain style on tmux 3.8+,** which
  underlines it by default. `window-status-current-style` is pinned to
  `default` in `tmux.conf` and the generated `theme.conf`.
- **`implementor-standard` finishes what it starts and stays in scope.** On
  Sonnet 5.5 at `medium`, Anthropic notes it can stop to check in before a
  task is done and add unrequested tests or docs; one body line covers both.
  `docs/orchestration.md` also names the env vars to set where the model
  aliases lag (Amazon Bedrock, Google Cloud, Claude Platform on AWS).

### Removed
- **The `opencode` pack.** tuidev supports Claude Code and Codex only. A
  migration drops `opencode` from your recorded packs and removes the `oc`
  wrapper fragment (backup first); `~/.config/opencode` and the `opencode`
  binary are yours and stay. The `strict` and `standard` Seatbelt profiles
  no longer make OpenCode's state dirs writable, so `sbx -- opencode` now
  fails on start.

## [3.2.2] - 2026-09-28

### Fixed
- **Settings merges keep a symlinked `~/.claude/settings.json` a symlink on
  BusyBox systems (Alpine).** BusyBox `cp` replaced the link with a plain
  file; the merge now writes through it with a redirect.
- **CI is green again.** The hardcoded-path check allows Homebrew's Linux
  prefix `/home/linuxbrew/`, which the vim pack's fzf lookup names.

## [3.2.1] - 2026-09-28

### Changed
- **Leaner orchestration policy for Opus 5.5 and GPT-6.** Both vendors now
  say leftover scaffolding hurts, and Anthropic says Claude over-delegates.
  The always-on text drops its delegation guidance, which Claude Code's
  harness and the agent descriptions already give, and keeps only the rules
  neither CLI applies by default (uncommitted work, commit style, `.env`,
  your decisions). Implementor bodies keep only the uncommitted-work rule,
  and the reviewer only its verdict format: the method and report templates
  are gone. The `delegation` skill is cut to worktree parallelism and the
  harvest. The Codex block, where delegation stays opt-in, sends high-output
  runs to `executor`.
- **Agent teams are off in the shipped Claude Code settings.** While teams
  are on, every subagent Claude names launches as a full teammate session,
  unasked. Turn them on with `CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1`;
  `teammateMode: "auto"` stays. The settings merge drops the old value from
  an edited `~/.claude/settings.json` unless you changed it.

### Removed
- **The `verification` skill.** Current models check their own work, and
  verification reminders now cause over-verification. A migration backs up
  and removes `~/.claude/skills/verification/` and
  `~/.agents/skills/verification/`.

## [3.2.0] - 2026-09-25

### Added
- **Updates now merge into an edited `~/.claude/settings.json`.**
  `--pack ai-clis` (and `update.sh --configs`) used to leave a file you'd
  edited alone, so shipped policy changes never reached it. Now it does a
  three-way merge with `jq` against the version it last applied, stored in
  `~/.config/tuidev/shipped/settings.json`:
  - values you never changed follow the release;
  - your values, keys and deletions stay;
  - lists keep your entries, drop the ones a release removed, and gain new
    ones.
  
  When both sides changed a value, yours is kept and reported. The file is
  backed up before any write, and `--dry-run` only previews. The first merge
  on an existing install only adds. Your own sandbox exceptions (such as
  `"git *"` in `sandbox.excludedCommands`) now belong in that file and
  survive updates. Codex's `config.toml` still keeps your copy and shows a
  diff.

### Fixed
- **Backups of symlinked configs are real copies.** A dotfiles symlink used
  to be backed up as a link, which then pointed at the rewritten file. A
  failed backup now stops the write instead of going ahead.
- **Test harnesses honor `TMPDIR`**, so `make test-lib` runs inside Claude
  Code's and Codex's sandboxes.

### Changed
- **No attribution, brief commits.** The shipped Claude Code settings add
  `attribution.sessionUrl: false`, so cloud and Remote Control commits don't
  carry a claude.ai session link either. The orchestration instructions
  (Claude rules file and Codex `AGENTS.md` block) ask for a punchy
  conventional-commit subject, a body only when the why isn't obvious, and
  no `Co-Authored-By`, "Generated with" or session-link lines. A link to
  the session, when wanted, goes in `git notes` instead.

## [3.1.4] - 2026-09-25

### Fixed
- **Claude Code on Linux stalled on large repos.** Linux installs of
  `--pack ai-clis` now get `configs/claude/settings.linux.json`. It's
  `settings.json` with the `**/.env` deny rules written as literal paths
  (`./.env`, `./.env.local`, `./.env.production`, …). Claude Code's
  bubblewrap sandbox can't enforce a pattern, so it walked the whole project,
  including `node_modules` and `.git`, again and again while the model
  worked. That kept one core busy and made typing lag. An unmodified earlier
  copy upgrades on `./scripts/update.sh --configs`. For a copy you edited,
  the pack warns when it still has `**/.env` rules. On Linux, `.env` files
  in subdirectories are no longer denied. macOS keeps the patterns. See
  docs/sandboxing.md.

## [3.1.3] - 2026-09-24

### Changed
- **`delegation` skill:** the `reviewer` is now offered as a fresh-context
  check for changes where a plausible-but-wrong result would be costly, not
  prescribed for every risky or large change. Anthropic's Claude 5 guidance
  says instructions to verify through a subagent cause over-verification.

## [3.1.2] - 2026-09-23

### Added
- **`--pack vim`**: plain Vim with a zero-plugin vimrc, the lightweight
  alternative to `--pack nvim` for servers and small boxes. It uses only Vim
  9.1's built-in packages (`comment`, `editorconfig`, `matchit`, `hlyank`,
  `nohlsearch`), fzf's own Vim plugin, ripgrep as `:grep`, persistent undo
  under `~/.local/state/vim`, and OSC 52 yanks over SSH. Deployed as
  `~/.vim/vimrc` with `--upgrade-shipped`, so a `~/.vimrc` of your own wins.
  On macOS the system Vim is used. See docs/vim.md.

## [3.1.1] - 2026-09-23

### Fixed
- **Claude Code settings:** `Read(~/.cargo/credentials*)` is now two literal
  rules, `~/.cargo/credentials` and `~/.cargo/credentials.toml`, the same pair
  `sbx` denies. Claude Code's Linux sandbox warned about the glob. The
  remaining warning about the `.env` rules is expected and is explained in
  docs/sandboxing.md. `test_contract.sh` now fails if any other Read/Edit
  rule uses a glob the Linux sandbox can't enforce.

## [3.1.0] - 2026-09-23

### Added
- **`--pack orchestration`**: one multi-agent policy for Claude Code and
  Codex, merged in from an earlier standalone installer. The
  always-on policy as `~/.claude/rules/tuidev-orchestration.md` (your
  `~/.claude/CLAUDE.md` is left alone) and a managed block
  `tuidev-orchestration` in `~/.codex/AGENTS.md`; tiered subagents in
  `~/.claude/agents/` and `~/.codex/agents/` (Codex tiers on `gpt-6-sol` and
  `gpt-6-luna`); the `delegation` and `verification` skills in
  `~/.claude/skills/` and `~/.agents/skills/`. Installs on its own, for teams
  and CI runners that don't use the rest of tuidev
  (`bash scripts/install/packs/orchestration.sh`), and `./uninstall.sh` then
  removes just that. It removes the symlinks that earlier
  installer left, and restores the files that installer set aside. See
  `docs/orchestration.md` (removed in 4.0.0).
- The policy, agents and skills were re-audited against current Anthropic and
  OpenAI guidance (current models need less direction, and leftover
  scaffolding hurts), which cut them to under half their earlier
  length. The Codex standard implementor runs `gpt-6-luna` at `high`, OpenAI's
  starting point for Luna.
- `--pack ai-clis` installs `~/.codex/rules/tuidev.rules`: Codex prompts
  before git and gh writes, matching Claude Code's `ask` rules.

### Changed
- Managed blocks in Markdown files use HTML-comment markers
  (`<!-- >>> tuidev managed (ID) >>> -->`): a `#` marker line is a heading
  the agent reads.
- The shipped Claude Code settings also ask before `git add`, `git commit`,
  `git merge`, `git tag`, `gh pr create` and `gh release`, so agents stop
  review-ready. In headless `claude -p` these deny.

## [3.0.1] - 2026-09-23

### Fixed
- CI's Linux container job: `scripts/lib/profile.sh` passes the profile name
  to `tuidev_extra_packs` explicitly (shellcheck 0.10 flagged SC2120), and
  `test_theme.sh` skips its starship TOML check when `python3` is absent, as it
  already did without `tomllib`. No change to installed behavior.

## [3.0.0] - 2026-09-23

A repositioning release. Five months of shell history showed the real
workflow: `claude` and `codex` in a terminal tab, a GUI editor for review,
and tmux durability used only on always-on remote nodes — never the ten
layout wrappers. 3.0 moves tmux and Neovim from core to optional packs,
deletes the `cc`/`cx` wrappers and every tmux layout script, and turns on
the AI CLIs' own native sandboxes by default so plain `claude` and `codex`
are safe without a wrapper. `sbx` stays as a general-purpose Seatbelt tool.
The correctness and hardening work queued for 2.4.0 ships in this release
too (folded into the sections below).

### Breaking
- **tmux and Neovim are optional packs now**, not part of core:
  `--pack tmux` (formulae, the `tuidev-tmux` managed block, TPM bootstrap)
  and `--pack nvim` (formula, the LazyVim config, `--upgrade-shipped` per
  file). `minimal` no longer installs either. `remote` still gets tmux
  (`core + remote + sandbox + --pack tmux`); `desktop` gets neither by
  default — add `--pack nvim --pack tmux` yourself, or let migration
  `202609231200_v3_optional_nvim_tmux` carry over a tree tuidev already
  owns.
- **Every tmux layout is gone**: `work`, `dev`, `ai`, `ai-single`,
  `ai-triple`, `fullstack`, `multi`, `remote`, `agents`, `worktrees`, plus
  `tk`/`tka`, `scripts/tmux/`, and the `test-layouts` / `quick-dev` /
  `quick-ai` / `quick-agents` / `quick-worktrees` Make targets. `.zshrc`
  keeps a plain `t [NAME]` (attach-or-create) and `tls` (list). For
  parallel agents, use `claude -w NAME` (worktrees under
  `.claude/worktrees/`) or a subagent with `isolation: worktree`.
- **The `cc` and `cx` wrappers are gone**, along with
  `configs/zsh/ai-clis.zsh`. Plain `claude` and `codex` are sandboxed by
  their own **native** sandboxes: `configs/claude/settings.json` now ships
  `sandbox.enabled = true` (with `autoAllowBashIfSandboxed`,
  `excludedCommands` for `docker`/`gh`, and `filesystem.denyRead` for the
  CLIs' own token files), and `configs/codex/config.toml` keeps
  `sandbox_mode = "workspace-write"` with `approval_policy = "on-request"`.
  `sbx` remains, unchanged in spirit, as a general Seatbelt wrapper for
  anything (`sbx -- ./script.sh`), including an optional kernel-level mode
  for Codex (`sbx -- codex -s danger-full-access -a on-request`). Codex's
  `workspace-write` limits writes and network but not reads, so use that
  mode for credential-sensitive Codex work. An unmodified 2.x
  `~/.claude/settings.json` is upgraded by `./scripts/update.sh --configs`;
  a user-edited one is left as-is (`--upgrade-shipped` keeps your edits):
  merge the sandbox block yourself, see
  [docs/sandboxing.md](docs/sandboxing.md). Until one of those happens,
  plain `claude` runs unsandboxed.
- **`bosun`, `yazi` and `nnn` packs are removed.** Installed binaries are
  left alone. Migration `202609231210_v3_drop_tui_packs` drops them from
  your recorded profile.
- **`EDITOR` no longer defaults to `nvim`.** It now prefers a GUI editor
  locally (`code --wait`, then `cursor --wait`), and otherwise (always over
  SSH) takes the first of `nvim`, `vim`, `vi`, `nano` that exists, leaving
  `EDITOR` alone if none does. Override in `~/.zshrc.local`.
- **`core` no longer installs `tmux`, `neovim`, `lazygit` or `httpie`.**
  `lazygit` and `httpie` moved to `--extras`.
- **Upgrade with `./scripts/update.sh --configs`** (`make
  update-configs`): it runs the three migrations
  (`202609231200_v3_optional_nvim_tmux`, `202609231210_v3_drop_tui_packs`,
  `202609231220_v3_drop_ai_wrappers`, which backs up and removes
  `$TUIDEV_STATE_DIR/shell.d/ai-clis.zsh`) and then re-applies every
  recorded pack's configs: the `tuidev-tmux` block, the Neovim config and
  `nvim.zsh`, the sandboxed Claude settings. `./install.sh` alone runs the
  migrations but only the packs named on its command line. See
  [docs/updating.md](docs/updating.md).

### Fixed
- **Interactive CLIs under `sbx`.** The Seatbelt profiles denied the agent's
  own terminal (`/dev/tty*`, tty ioctls, listing `/dev`), so `sbx -- claude`
  could not enter raw mode: keys
  arrived as literal escape codes and Ctrl+C could not quit. Present since
  2.0. The profiles now allow exactly the terminal devices, plus listening
  on Claude Code's `/tmp/cc-socks/` message socket.
- **Neovim config reaches existing machines.** It was copied once at install
  and never updated, so config fixes (like this release's LazyVim cleanup)
  never arrived. The install now deploys it file by file with
  `--upgrade-shipped` (`configs/nvim/shipped.sha256`, keyed by relative path):
  unmodified files upgrade with a backup, edited ones are kept, your own files
  are untouched. Only a tree tuidev owns is managed (absent, or its `init.lua`
  is ours / recorded): your own Neovim config is never mixed with our specs.
  `lazy.nvim` luarocks support is off (nothing needs it). In 3.0 this
  mechanism moved from `core` into the new `--pack nvim`.
- **fzf key bindings** load only with a terminal, so agent tool shells and
  `ssh host cmd` no longer print `can't change option: zle`.
- **tmux theme vs. tmux-continuum:** `theme.sh` appended its block after TPM's
  `run` line, which reset `status-right` and silently stopped continuum's
  autosave. The theme now goes into `~/.config/tmux/theme.conf`, which
  `tmux.conf` sources above the TPM block. In 3.0 both the managed block and
  the TPM bootstrap moved from `install.sh` into the new `--pack tmux`.
- **`sbx` under the AI CLIs:** `strict` and `standard` now allow writes to the
  CLIs' own state (`~/.claude`, `~/.claude.json*`,
  `~/.local/{share,state}/claude`, `~/.cache/claude`, `~/.codex`,
  `~/.local/share/opencode`, `~/.cache/opencode`) and name resolution through
  the mDNSResponder socket, but not to the files that steer a CLI from
  outside the sandbox (see Security).
- **Shipped configs reach existing installs:** `install_config
  --upgrade-shipped HASHFILE` replaces a Seatbelt profile,
  `~/.claude/settings.json` or `~/.codex/config.toml` only when it is
  byte-identical to a version tuidev shipped (listed in each source dir's
  `shipped.sha256`), after a backup. A file you edited is kept, with a `diff`
  hint. Before, `--adopt-existing` left the tightened Claude settings off
  every existing install.
- **Git defaults** honor `[include]`d files (`git config --global --includes`),
  so tuidev no longer appends a key that overrides one you set in an include.
- **TPM bootstrap can't hang the installer:** the clone and `install_plugins`
  run with `GIT_TERMINAL_PROMPT=0`, stdin from `/dev/null` and a 120 s
  watchdog; any failure only warns.
- The cached shell init scripts are written to a temp file and moved into
  place, so a shell starting in parallel never sources a half-written cache.
- The `.env` deny rules in the shipped Claude settings match at any depth
  (`Read(**/.env)`, `Read(**/.env.*)`, and the same for `Edit`), not only in
  the project root.
- CI's Seatbelt parse step fails on any profile, not just the last, and also
  parses each one with `ALLOW_HERDR=1`.
- **Ghostty:** dropped the `term = ghostty` override (TERM is the default
  `xterm-ghostty` again; tmux gets RGB and extended keys via
  `terminal-features`), and `scrollback-limit` is now in bytes (50 MB).
- **Claude Code hooks** call `$HOME/.local/bin/notify.sh` by absolute path.
- `update.sh` runs under macOS's stock bash 3.2.
- The ssh config sets `IgnoreUnknown UseKeychain`, so the same file works with
  Linux OpenSSH.
- eza aliases use `--icons=auto`; a bare `--icons` swallowed the next word
  (`ls DIR` failed for agents that capture aliases).

### Changed
- **`--pack cmux`** installs the cask from Homebrew's own repository and no
  longer adds the `manaflow-ai/cmux` tap, which Homebrew now ignores unless
  you trust it. Remove an old one with `brew untap manaflow-ai/cmux`.
- **Native sandboxes are the default for the AI CLIs.**
  `configs/claude/settings.json` ships `sandbox.enabled = true`
  (`autoAllowBashIfSandboxed`, `excludedCommands` for `docker`/`gh`,
  `filesystem.denyRead` for the CLIs' own token files); Claude Code's
  `Read`/`Edit` deny rules merge into it automatically.
  `configs/codex/config.toml` keeps `sandbox_mode = "workspace-write"` /
  `approval_policy = "on-request"`, and `file_opener` is now `"vscode"`
  (alternatives in a comment: `cursor`, `vscode-insiders`, `windsurf`,
  `none`). `--pack ai-clis` no longer installs a shell wrapper; it only
  adopts/upgrades the two settings files.
- **`sbx` is now the general-purpose tool, not an AI-CLI wrapper.** Run
  anything under it directly (`sbx -- ./script.sh`), including an optional
  kernel-level mode for Codex (`sbx -- codex -s danger-full-access -a
  on-request`). Never run `sbx` around a CLI whose native sandbox is also
  on — Seatbelt doesn't nest: Claude Code under `sbx` is
  `sbx -- claude --settings '{"sandbox":{"enabled":false}}'`, and still needs `CLAUDE_CODE_OAUTH_TOKEN` (the
  Keychain is denied).
- **`EDITOR` picks a GUI editor first.** Locally: `code --wait` if VS Code's
  `code` is on `PATH`, else `cursor --wait`. Otherwise, and always over SSH,
  the first of `nvim`, `vim`, `vi`, `nano` that exists (Debian minimal and
  Raspberry Pi OS Lite have only `vi`). Override in `~/.zshrc.local`.
- **`oc` (OpenCode) is a plain `command opencode`**, no longer routed through
  `sbx` via the `ai-clis` dispatcher (which no longer exists).
- **`core` formulae:** `bat eza fd fzf gh git git-delta jq ripgrep
  shellcheck starship yq zoxide` plus the zsh plugins, and the Ghostty cask
  on macOS. `tmux`, `neovim`, `lazygit` and `httpie` moved out (to the new
  `nvim`/`tmux` packs and `--extras`).
- **OpenCode is fully optional, split out of `--pack ai-clis` into its own
  `--pack opencode`.** `--pack ai-clis` covers Claude Code (primary) and
  Codex (secondary), adopting `~/.claude/settings.json` and
  `~/.codex/config.toml`. `--pack opencode`
  (`scripts/install/packs/opencode.sh`) installs `configs/zsh/opencode.zsh`,
  which puts `~/.opencode/bin` on `PATH` and defines `oc`, and adopts
  `opencode.json` + `tui.json`. It prints OpenCode's official installer
  instead of running it.
- **One package path:** new `scripts/lib/pkg.sh` (`pkg_install`: Homebrew →
  apt-get → dnf → pacman, with per-distro name mapping; system managers run
  only as root or via `sudo -n`, otherwise the command is printed). Every pack
  uses it, replacing core's apt-only fallback.
- **One pack-discovery path:** new `scripts/lib/packs.sh` (`pack_script`,
  `pack_entrypoint`, `pack_run`, `pack_array`) shared by install, update,
  uninstall, health check and the test suite. Package arrays are only
  `<PACK>_FORMULAE` / `<PACK>_CASKS`; the other historical spellings are gone.
- **One state dir:** `TUIDEV_STATE_DIR` (`${XDG_CONFIG_HOME:-~/.config}/tuidev`),
  defined once in `ui.sh`. New profile helpers `tuidev_profile_write`,
  `tuidev_profile_add_pack` and `tuidev_profile_remove_pack`.
- `--pack NAME` is validated before anything runs. Packs warn and continue on
  failure instead of dying.
- **Uninstall** removes only manifest-recorded paths (plus the git keys tuidev
  set, while they still hold its value), backs up every config it removes,
  and never deletes a whole CLI home, so auth and session state survive.
  Installs that predate the manifest get only the safe subset.
- **Git defaults** (`scripts/lib/gitconfig.sh`), set only where you have no
  value — `[include]`d files count — by install *and* `update.sh --configs`, so
  existing machines get new defaults too: `init.defaultBranch main`,
  `merge.conflictStyle zdiff3` (git 2.35 or later), `diff.algorithm histogram`,
  `diff.colorMoved`, `diff.renames`, `rerere`, `rebase.autoSquash/autoStash/updateRefs`,
  `push.autoSetupRemote`, `push.followTags`, `fetch.prune`, `branch.sort`,
  `tag.sort`, `column.ui`, `commit.verbose`, `help.autocorrect prompt`, and delta
  as pager (not side-by-side: agent panes are narrow). `git maintenance start`
  is printed as a tip.
- **brew packages** whose command is already on PATH from elsewhere (e.g. the
  `tldr` formula for tealdeer) are left alone instead of failing on a conflict;
  macOS system copies (`/usr/bin/git`, `/usr/bin/jq`) don't count.
- **tmux:** `prefix g` opens lazygit in a popup, bell monitoring flags agent
  windows, `detach-on-destroy off`, and Claude Code's documented tmux block
  (`allow-passthrough`, `extended-keys` in csi-u form, `extkeys`). In 3.0
  this config moved from `install.sh` into the new `--pack tmux`.
- **Claude Code settings:** a read-only `allow` list (`gh pr/run view|list`,
  `rg`, `jq`, `shellcheck`); `ask` for `git push`, `gh pr merge` and `gh api`;
  no `Stop` hook; `attribution.pr` is empty too.
- **notify.sh** picks the first channel that works: Herdr toast → tmux status
  line → macOS banner → `notify-send` → ntfy (when `NTFY_URL` is set) →
  silent.
- The wrappers set `HERDR_AGENT` inside a Herdr pane (`HERDR_ENV=1`), so
  Herdr still recognizes a sandboxed agent.
- `setup_agent_configs.sh` creates nothing by default: Claude Code v2.1.277+
  reads `AGENTS.md` when no `CLAUDE.md` exists. `--all` adds the `CLAUDE.md`
  symlink and the legacy per-vendor files.
- `bosun` installed from the `yetidevworks/bosun` Homebrew tap. Removed in
  3.0 (see Breaking above).
- **Shell startup went from about 320 ms to about 70 ms:** tool init scripts
  are cached and regenerate when the binary changes, jenv loads lazily, and
  compinit runs a full check at most once a day. atuin runs with
  `--disable-up-arrow` (Up recalls prefix history; `Ctrl+R` opens atuin).
- **Lean configs:** Ghostty and Starship keep only non-defaults; Ghostty
  prompts before a program reads the clipboard (`clipboard-read = ask`).
  LazyVim drops the telescope and neo-tree overrides (snacks picker and
  explorer; `<leader>gg` is lazygit via snacks).
- **Hammerspoon** uses Hyper (`Ctrl+Alt+Cmd`) for every binding, leaving
  `Ctrl+Alt` to Rectangle: `Hyper+V` opens Maccy, `Hyper+E` opens Ghostty
  running nvim.
- The lazydocker alias is `lzd`; `ld` shadowed the linker.
- **Codex config:** the commented example model pin is `gpt-6-sol`, effort
  levels `low | medium | high | xhigh | max | ultra`, and the `notify`
  example uses a `bash -c` shim. **OpenCode config:** dropped the redundant
  `instructions: ["CLAUDE.md"]`.
- **Docs restructured, one owner per topic:** README is the index;
  `AGENTS.md` is agent-facing (verify commands, engineering rules, sandbox
  boundary); `CLAUDE.md` imports it with `@AGENTS.md`; the terminal-navigation
  guide merged into `CHEATSHEET.md`; the iPhone client guide was cut down into
  `remote.md`; `ARCHITECTURE.md` was replaced by the architecture section of
  `engineering.md`; `inspiration.md` merged into `VISION.md` (now principles
  and non-goals) and `CONTRIBUTING.md`; `agent-primer.md` merged into
  `templates/AGENTS_TEMPLATE.md`.

### Added
- **`--pack nvim`** (`scripts/install/packs/nvim.sh`): `neovim`, plus the
  LazyVim config deployed exactly as `core` used to (per-file
  `--upgrade-shipped`, only while tuidev owns the tree).
- **`--pack tmux`** (`scripts/install/packs/tmux.sh`): `tmux`, the
  `tuidev-tmux` managed block, and the TPM bootstrap (tmux-resurrect,
  tmux-continuum) — moved out of `install.sh`'s cross-cutting section.
  Included by the `remote` profile: `update.sh`, `health_check.sh` and
  `test_suite.sh` treat `profile=remote` as including it even when
  `extra_packs` doesn't list it (`tuidev_extra_packs` in
  `scripts/lib/profile.sh`). Re-run by `update.sh --configs`, it creates
  `tmux.conf` or refreshes the `tuidev-tmux` block but never appends one to
  a `tmux.conf` of your own; `./install.sh --pack tmux` does. `t NAME`
  switches the client when run inside tmux instead of failing to nest.
- Migration `202609231200_v3_optional_nvim_tmux`: adds `nvim` and/or `tmux`
  to `extra_packs` when tuidev already owns the config it finds (and `tmux`
  on every `remote` profile), so an existing install keeps working exactly
  as before.
- Migration `202609231210_v3_drop_tui_packs`: drops `bosun`, `yazi` and
  `nnn` from `extra_packs` (tools stay installed).
- Migration `202609231220_v3_drop_ai_wrappers`: backs up and removes
  `$TUIDEV_STATE_DIR/shell.d/ai-clis.zsh`, so `cc`/`cx` disappear, and says
  whether `~/.claude/settings.json` has the `sandbox` block yet (and if not,
  whether `update.sh --configs` upgrades it or you merge it by hand).
- Migration `202609221800_split_opencode_pack`: on a machine with `ai-clis`
  recorded and OpenCode installed, adds `opencode` to `extra_packs` so the next
  `update.sh --configs` keeps `oc` working. `~/.config/opencode` is never
  touched.
- Migration `202609222000_tmux_theme_file`: moves an existing `tuidev-theme`
  block out of `tmux.conf` into `theme.conf`, after a backup. A `tmux.conf`
  that is your own (no `tuidev-tmux` block) also gets a commented
  `source-file -q ~/.config/tmux/theme.conf` line above TPM's `run` line (or
  at the end), so the theme keeps applying.
- `make test-lib` and `make check-links` (`scripts/check_links.sh` checks
  every relative link in every tracked `.md`); `make ci-test` runs them plus
  lint and validate-configs. `scripts/lib/test_pkg.sh`.
- `sbx --allow-herdr` / `SBX_ALLOW_HERDR=1`.
- `scripts/validate_configs.sh --strict` (a missing validator fails).
- CI: a macOS job (Seatbelt profiles, `sbx` smoke test, lib tests under bash
  3.2, desktop dry-run), plus minimal and remote dry-runs, a
  documentation-links job over all Markdown, and a summary job that fails on
  any failure. The shellcheck file list lives in the Makefile.

### Removed
- **The `cc` / `cx` wrappers, `configs/zsh/ai-clis.zsh`, and every tmux
  layout** (`work`, `dev`, `ai`, `ai-single`, `ai-triple`, `fullstack`,
  `multi`, `remote`, `agents`, `worktrees`, `tk`, `tka`, `scripts/tmux/`,
  and the `test-layouts` / `quick-*` Make targets). See Breaking above for
  the replacements.
- **`bosun`, `yazi` and `nnn` packs.** Binaries already installed are left
  alone.
- **Hammerspoon** is no longer part of the ui pack (cask and `init.lua`).
  Its hotkeys duplicated Spotlight, Ghostty's quick terminal and Rectangle,
  and the config never loaded anyway: since 2.0 it was a managed block whose
  `#` markers are not Lua comments. Existing installs keep the app and
  `~/.hammerspoon/`; remove them with
  `brew uninstall --cask hammerspoon && rm -r ~/.hammerspoon`.
- The `ta` / `tdev` / `tai` / `tai-triple` aliases (deprecated since 2.0).
- `update.sh --sandbox-image` and `make update-sandbox-image`. The
  `sandbox-container` pack provides a runtime only.
- The CI `script-syntax` job (shellcheck already parses every file).
- Hammerspoon's `Ctrl+Alt` window-snapping bindings, which collided with
  Rectangle.
- `docs/ARCHITECTURE.md`, `docs/TERMINAL_NAVIGATION.md`,
  `docs/IPHONE_SSH_CLIENTS.md`, `docs/inspiration.md`,
  `docs/agent-primer.md`, and `docs/screenshots/` (unreferenced images from
  the Zellij era).

### Security
- **The credential deny list** (Seatbelt and Claude `permissions.deny`) now
  also covers `~/.config/gcloud`, `~/.azure`, `~/.npmrc`, `~/.pypirc`,
  `~/.cargo/credentials[.toml]`, `~/.terraform.d`, `~/.git-credentials`,
  `~/.config/op` (1Password CLI), `~/.password-store`, `~/.vault-token`,
  `~/.pgpass`, `~/.config/git/credentials`, `~/.config/containers/auth.json`
  and `~/.gem/credentials`.
- **No persistent escape through the CLIs' state dirs:** under `strict` and
  `standard` a sandboxed agent can't write Claude's `settings.json`,
  `settings.local.json`, `CLAUDE.md`, `keybindings.json`, `hooks/`,
  `commands/`, `agents/`, `skills/` or `plugins/`, Codex's `config.toml`,
  `*.config.toml`, `rules/` or `packages/`, `~/.local/share/claude/versions/`,
  `~/.config/opencode/`, or rename the `~/.claude`, `~/.codex` and
  `~/.local/share/claude` directories. Each of these runs or is loaded
  unsandboxed later. Update and configure the CLIs outside `sbx`.
  `~/.claude.json` stays writable (Claude rewrites it on every start), a
  documented residual risk.
- Claude's native sandbox is controlled only by your user-level
  `~/.claude/settings.json`; a cloned repo's `./.claude/settings*.json` can
  weaken it (see below) but never disable the read-only rules `sbx` also
  enforces. `sandboxing.md` gives the tested native-sandbox block (no
  unsandboxed fallback, token files denied) and the project-level settings
  that can weaken it. In 3.0 this block ships enabled by default (see
  Breaking above), superseding the `cc`-wrapper opt-in described here.
- **The Herdr socket** (which can spawn panes outside the sandbox) is closed
  under `strict` unless `--allow-herdr` is passed. `standard` still opens it.
- Claude Code asks before `git push`, `gh pr merge` and `gh api`, and no
  longer auto-allows `git *`, `gh *`, `make *` or `tmux *`.
- Documented: `gh` can't authenticate under `sbx` under either profile; on
  macOS, Claude Code under `sbx` needs `claude setup-token` +
  `CLAUDE_CODE_OAUTH_TOKEN`, because the Keychain is denied; and
  `CLAUDE_CODE_SUBPROCESS_ENV_SCRUB=1` keeps credentials out of subprocess
  environments.
- GitHub Actions are pinned to commit SHAs and kept current by Dependabot.

---

## [2.3.1] - 2026-09-17

Herdr 0.9.x fleet practices and one zsh fix.

### Changed
- **Herdr docs and pack hints track Herdr 0.9.x.** 0.9.0 moved the TUI into
  each client and 0.9.1 added `herdr --machine <label> <cmd>`, so the
  fleet docs (`agent-workflows.md`, `remote.md`, `CHEATSHEET.md`,
  `agent-primer.md`, `AGENTS.md`) now show `herdr machine add` as the way to
  keep an always-on node in the sidebar and `herdr --machine NODE agent list`
  instead of `ssh node -- herdr agent list`. New practices: upgrade the client
  and leave a compatible server running (`herdr status` reports
  `server_binary_stale`), restart servers only when agents are idle or with
  `--handoff`, keep one `herdr` binary per node, and re-run
  `herdr integration status` after every upgrade. The pack prints the matching
  upgrade path (`brew upgrade herdr` vs `herdr update`) and the integration
  reminder.

### Removed
- zsh: the `alias ssh='TERM=xterm-256color ssh'` "Ghostty SSH fix". It shadowed Ghostty's own `ssh` wrapper (the `ssh-terminfo` shell-integration feature already copies `xterm-ghostty` terminfo to remote hosts), so every hop lost truecolor and the automatic terminfo install.

---

## [2.3.0] - 2026-09-15

Opinionated and current. tmux is the only multiplexer, the AI-CLI configs
match the September 2026 docs, containers prefer Apple's native runtime, and
the Linux parity image builds in seconds instead of tens of minutes.

### Removed

- **The Zellij pack.** tmux is the only multiplexer: Claude Code's agent-team
  split panes, Herdr, bosun and cmux all target or sit beside tmux, and every
  Zellij layout already existed as a tmux script. Gone: `--pack zellij`,
  `configs/zellij/` (config + 7 KDL layouts), the `z*` shell wrappers, the KDL
  validator, `scripts/clean-zellij.sh`, `docs/ZELLIJ_TROUBLESHOOTING.md`,
  `docs/migration.md` and `make migrate` (the 2.0 zellij→tmux guide), and the
  Ghostty `ctrl+p` pass-through that existed for Zellij. Migration
  `202609151300_remove_zellij_pack` backs up and removes `~/.config/zellij`
  only where the manifest shows tuidev installed it, drops `zellij` from the
  recorded `extra_packs`, and leaves the brew formula for you to remove.
- The repo's own tracked copies of the per-vendor instruction symlinks
  (`.cursorrules`, `.windsurfrules`, `.aider.md`, `.clinerules`, Roo, Copilot,
  and the Codex `instructions.md` that Codex never read).

### Changed

- **Ghostty on macOS 27:** shipped `macos-titlebar-style` is now `transparent`.
  The `tabs` style collapses the tab strip on macOS 27 with stable 1.3.1
  (ghostty-org/ghostty#13070; fix #13069 is on the tip channel until 1.4.0).
  Opting back into titlebar tabs via `auto-update-channel = tip` is documented
  in the config and `docs/FAQ.md`.
- **Claude Code settings refreshed against the Sept 2026 docs:** permission
  rules use the canonical `Bash(git *)` form, credential directories and
  `.env*` get `permissions.deny` rules (so `Read`/`Edit` honor the same boundary
  `sbx` enforces in the kernel), `teammateMode = "auto"` (tmux panes per
  teammate when already inside tmux), `attribution.commit = ""` (no
  `Co-Authored-By` trailer), `Notification` hook scoped to
  `permission_prompt|idle_prompt`. Dropped the undocumented `projects`,
  `MCP_CONNECTION_NONBLOCKING`, and the `if` filter on `Stop`.
- **Codex config:** `model` is no longer pinned (`gpt-5-codex` is retired
  upstream; the CLI's own default tracks the current lineup),
  `file_opener = "none"` (`nvim` was never a valid value),
  `disable_response_storage` removed (no such key), `web_search = "cached"`,
  and `[tui]` notifications for turn-complete / approval-requested.
- **OpenCode config:** model `anthropic/claude-sonnet-5`; the deprecated `theme` and
  `tui` keys moved out and the legacy `tools` boolean map folded into `permission` — TUI settings now ship in a sibling
  `configs/opencode/tui.json` the pack installs alongside `opencode.json`;
  `permission` gains `external_directory` / `doom_loop`; `share = "manual"`.
- `cc` steps aside for Claude Code's built-in sandbox: Seatbelt does not nest,
  so when `~/.claude/settings.json` has `sandbox.enabled = true` the wrapper
  calls `claude` directly instead of through `sbx`. `docs/sandboxing.md` gains
  a "pick one" comparison.
- `AGENTS.md` documents which CLI reads which instruction file (Claude Code →
  `CLAUDE.md`; Codex / OpenCode → `AGENTS.md`) and the current agent-teams UX
  (agent panel, `teammateMode`). `setup_agent_configs.sh` no longer creates a
  Codex `instructions.md` symlink — Codex reads `AGENTS.md` natively.
- `setup_agent_configs.sh` now creates only `CLAUDE.md` by default; the legacy
  per-vendor files (Cursor, Windsurf, Aider, Cline, Roo, Copilot) moved behind
  `--all`, and the repo's own copies of those symlinks were removed.

- **Container runtime order: Apple `container` → Podman → Docker.** New
  `scripts/lib/container.sh` picks the first runtime present (override with
  `TUIDEV_CONTAINER_RUNTIME`) and shims the CLI differences; `make
  container-build/test/clean` (the `docker-*` names remain as aliases),
  `make sandbox-up/down`, `make update-sandbox-image`, and the
  `sandbox-container` pack all go through it. The pack no longer installs
  Podman when a runtime already exists, and on macOS 26+ without one it points
  at Apple's signed pkg before falling back to Podman. Unit-tested by
  `scripts/lib/test_container.sh` (CI `lib-tests`).
- **Test image rebuilt for speed: Alpine, one package layer, no compiling.**
  The old `Dockerfile` (Ubuntu 22.04) ran `cargo install` for six Rust tools,
  which took tens of minutes on an arm64 builder. Every tool the core suite
  probes is an Alpine package (neovim, ripgrep, fd, bat, fzf, zoxide, delta,
  eza, starship, zellij, bottom, lazygit, yq-go, gh, shellcheck, httpie), so
  the toolchain is a single cached `apk add` layer; no rustup, no
  build-essential, no GitHub downloads, and lazygit is native for the running
  architecture (the old image always pulled the x86_64 tarball). The repo is
  copied last so edits only rebuild the final layer, the entrypoint is the real
  `scripts/test_suite.sh --tag core` instead of an inline ad-hoc script, and a
  `.dockerignore` keeps `.git` and screenshots out of the context. Apple's
  builder VM is sized to the host (`TUIDEV_BUILDER_CPUS` /
  `TUIDEV_BUILDER_MEMORY`, default half the cores / 4g) instead of its 2-CPU
  default. The Debian/Ubuntu apt installer path is validated on a real Debian
  box, not by this image.

### Fixed

- `--pack ai-clis` installed Claude Code settings to `~/.claude.json`, which is
  the CLI's *state* file (OAuth, onboarding, per-project state), so the shipped
  hooks and permissions were never read. It now targets
  `~/.claude/settings.json`; migration `202609151200_claude_settings_path`
  backs up the legacy keys to `~/.config/tuidev/backups/` on machines that got
  the old path (leaving `~/.claude.json` untouched) and lets the pack install
  the current file, and `uninstall.sh` no longer removes `~/.claude.json`.

- `scripts/lib/migrate.sh` no longer honors `XDG_CONFIG_HOME` for its state
  paths — every other tuidev state file lives literally under
  `~/.config/tuidev`, and the mismatch made an installed machine read as a
  fresh one (baselining away its pending migrations) wherever
  `XDG_CONFIG_HOME` points elsewhere.
- Docker test image builds Rust tools with `cargo install --locked`, so
  transitive crate drift (e.g. `palette`) can't break the build.
- Two `shellcheck disable=SC2119` annotations in `install.sh` for
  optional-arg lib calls (shellcheck 0.9.0 flags them; newer versions don't).

---

## [2.2.0] - 2026-09-01

Elite agent-orchestration layer. tmux stays the durability backbone; **Herdr**
is an opt-in fleet runtime. Personal LAN hosts stay in gitignored `*.local`
overlays.

### Added

- **`--pack herdr`** — [Herdr](https://herdr.dev/) agent-aware runtime (sidebar
  states, CLI + socket API). Homebrew-only install; without brew it prints the
  official installer command rather than piping a remote script to a shell. tmux
  wrappers (`work` / `dev` / `ai`) are unchanged. Prefix `ctrl+b` vs tmux
  `ctrl+a`.
- **`docs/inspiration.md`** — Omarchy/Omacosy practices
  we steal vs desktop systems we refuse; the `.local` split.
- Shipped SSH snippet `Include`s `~/.ssh/config.local*` (glob; missing file is
  ignored). Generic `Host always-on` / `workbox` examples only.
- First-fleet walkthrough and detach/verify practices in
  [`docs/agent-workflows.md`](docs/agent-workflows.md).
- CI `check-paths` also scans docs and fails on mDNS `user@` + hostname forms.
- **Worktree-per-agent layout** — `scripts/tmux/layout-worktrees.sh`, the
  `worktrees` shell wrapper, and `make quick-worktrees`. One git worktree per
  agent under `../<repo>-wt/<branch>` on `agent/N` branches, one tmux window
  each, with window `main` kept on the original repo for review and merging.
  Attach-or-create and idempotent; `--list` reports status; `--clean` removes
  only worktrees that are clean and fully merged (relative to the current or
  `--base` branch), printing what blocks the rest, and warns-and-continues when
  git refuses a branch delete instead of aborting the run. Bare `worktrees`
  defaults to a per-repo `<repo>-wt` session.
- **Palette-driven theming** — `scripts/theme.sh list|show|apply`, a 26-key
  palette contract under `configs/themes/`, and two shipped themes
  (`tokyo-night`, `catppuccin-mocha`). Applying writes `tuidev-theme` managed
  blocks into tmux/Ghostty/Starship configs; user edits outside the blocks
  survive. `apply` skips starship (with the fix to run) until `install.sh` has
  written its own block and a top-level `palette = "tuidev"` selector, rather
  than appending a table that would swallow the rest of the file, and it moves
  the theme block back to the end of any file it is no longer last in so the
  palette actually wins. `make theme NAME=…` / `make theme-list` wrap it.
  See [`docs/theming.md`](docs/theming.md).
- **Versioned one-shot migrations** — `scripts/migrations/` holds timestamped
  scripts run at most once per machine (applied ids in
  `~/.config/tuidev/migrations`); `update.sh --migrations` runs them, and they
  run first in `--configs` / `--all`. A failure stops the run and stays
  unrecorded so the next update retries it. Re-running `install.sh` on an
  existing machine applies pending migrations before the packs run; only a
  machine tuidev has never touched baselines history without running it.
  Inaugural migration prunes orphaned pre-2.0 files
  (`~/.local/bin/ai-workflow.sh`, `~/.config/mcp-env.template`) with backups.
  See [`docs/updating.md`](docs/updating.md).
- **Install manifest** — installs record packs, formulae, casks, managed
  blocks, and files to `~/.config/tuidev/manifest` (opt-in, append-only,
  recorded via the shared libs). `uninstall.sh` consults it when present and
  purges only what *we* installed — a pre-existing `ripgrep` now survives;
  pre-manifest installs fall back to the old behavior with a warning.
- **[`docs/roadmap.md`](docs/roadmap.md)** — 2027/28 readiness groundwork:
  multiplexer landscape (tmux/Herdr/Superlogical posture), Seatbelt →
  Apple-containerization succession, fleet-scale agent horizons, and explicit
  adopt/hold criteria for the watch-list.
- **Linux/apt support** — `minimal` and `remote` install on Debian/Ubuntu
  without Homebrew, including arm64 boards like a Raspberry Pi. See
  [`docs/profiles.md`](docs/profiles.md).
- New Makefile targets: `update-migrations`, `theme`, `theme-list`,
  `quick-worktrees`.
- CI `lib-tests` also runs `test_profile.sh`, `test_contract.sh`,
  `test_theme.sh`, and `test_migrations.sh`.

### Fixed

- Linux install: the core pack no longer hard-requires Homebrew. On apt-only
  systems (Debian/Raspberry Pi — Homebrew has no aarch64 Linux build) it probes
  `apt-cache policy` per tool, installs what the release actually packages,
  shims Debian's renamed binaries (`fdfind`→`fd`, `batcat`→`bat`) into
  `~/.local/bin`, declines Debian's incompatible `yq` v3, and prints official
  install commands for the rest instead of piping remote installers. Extras
  warn-and-skip on brewless Linux instead of aborting. The apt path records the
  `fd`/`bat` compat shims it drops in `~/.local/bin` as manifest `file` records
  (so `uninstall.sh` removes them) and the apt packages it installs under a new
  `apt` manifest kind (recorded but not yet purged — inert until a future
  uninstall step consumes it).
- Login shell: `chsh` needs a TTY for its PAM password prompt, so a piped or
  CI install silently left the shell as bash. The installer now detects the
  cases it cannot win (no TTY, no `chsh`, `zsh` absent from `/etc/shells`) and
  prints the exact command to run by hand instead of failing quietly.
- SSH managed block: prefix the `Include ~/.ssh/config.local*` with
  `Match all` — appended after a user config ending in a `Host` stanza, a bare
  `Include` was scoped to that host and `config.local` was never read.
- Sandbox: `strict.sb` / `standard.sb` now allow outbound AF_UNIX connects
  under `~/.config/herdr` only, so sandboxed agents can use the Herdr socket
  API the docs point them at. Credential paths stay denied.
- Health check: the `ai-clis` probe was a literal `true`; it now checks that at
  least one of claude/codex/opencode is on `PATH`.
- CI `check-paths`: capture matches once instead of piping into `grep -q .`
  (SIGPIPE under `pipefail` silently passed above ~5k matching lines); also
  scan `bin/`, `uninstall.sh`, and `Makefile`.
- `install.sh` now auto-applies the `tokyo-night` theme on a fresh, non-dry-run
  install with no existing `~/.config/tuidev/theme`. Previously the shipped
  `starship.toml` selected `palette = "tuidev"` with no `[palettes.tuidev]`
  table until you ran `make theme` by hand, so every prompt warned `Could not
  find color palette: tuidev`. An already-themed machine is left alone.
- `install.sh`'s profile record is now additive: a pack-only run (e.g.
  `./install.sh --pack herdr`) merges with any existing
  `~/.config/tuidev/profile` instead of rewriting it from scratch — group
  booleans (core/remote/sandbox/ui/extras) only ever flip true, `extra_packs`
  is a set union, and a previously recorded profile name (minimal/desktop/
  remote) survives unless `--profile` is explicitly passed this run.
- `scripts/health_check.sh`: `profile=custom` (recorded by pack-only installs)
  no longer exits 2 with "Invalid profile" — it now checks the minimal
  baseline and prints an info line explaining why.

### Changed

- [`docs/agent-workflows.md`](docs/agent-workflows.md) is a control-plane guide
  (attention queue, machine roles, decision table, verification-as-done).
- Agent primer: Herdr nesting, don't script the Herdr TUI, done means verified.
- `docs/inspiration.md` now distinguishes adopted vs
  watched practices (manifest-driven uninstall, in-progress theming pipeline),
  adds an omarchy executable-theme supply-chain caution, and OpenClaw 2.0
  lessons.
- `uninstall.sh` also strips `tuidev-theme` managed blocks from tmux, Ghostty
  and Starship configs, and removes the theme state file.

---

## [2.1.0] - 2026-06-01

Modernization for the 2026 agentic stack. **The core install is now a pure,
continuously-updatable terminal-tools bundle**; AI CLIs, faster Node, and
parallel-agent tooling are opt-in packs. tmux stays the durable backbone.

> **Heads-up (behavior change):** AI CLI wrappers (`cc`/`cx`/`oc`) moved out of
> the default install into `--pack ai-clis`. If you relied on them, add the pack
> — see [Migration](#migration-20--21).

### Added

- **`--pack ai-clis`** — opt-in AI coding-CLI integration: the `cc`/`cx`/`oc`
  wrappers (sbx auto-routing) + adopt-existing claude/codex/opencode configs.
  Keeps the repo CLI-agnostic as CLIs churn. Pairs with `--pack sandbox`.
- **`--pack fnm`** — fnm (Fast Node Manager, Rust): ~1ms shell init, auto-switch
  Node per project from `.nvmrc`/`.node-version`, Node 24 (LTS) default. The
  shipped `~/.zshrc` prefers fnm when present and falls back to nvm.
- **`--pack cmux`** — native macOS GUI terminal for agents side-by-side
  (notification rings, built-in browser, Claude Teams). A desk-side tmux complement.
- **`--pack bosun`** — tmux-native Rust orchestrator for agent sessions on a
  dedicated `tmux -L bosun` socket; never touches your main tmux state.
- **`shell.d/` loader** — the managed `~/.zshrc` sources opt-in pack fragments
  from `~/.config/tuidev/shell.d/`, so packs can add shell hooks cleanly.
- **New docs:** `agent-workflows.md` (remote control, cmux, bosun),
  `agent-primer.md` (copy-paste brief for any agentic CLI),
  `engineering.md` (shared libs, pack contract, package-array convention).
- TPM (tmux plugin manager) is **bootstrapped on install**.

### Changed

- **Core = terminal tools only.** AI-CLI wrappers/configs no longer install on
  every profile; the cross-cutting installer is "shell + editor", nothing else.
- **Node works from the first prompt in every shell** — the default version's bin
  is on `PATH` immediately, so `node`/`npx` and global Node CLIs resolve on the
  very first command; the heavy manager stays lazy.
- `update.sh --packages` rewritten around one shared discovery path — every
  pack's formulae **and** casks are tracked.
- DRY pass: plural `brew_install_formulae`/`brew_install_casks` helpers; deduped
  install loops across 11 pack scripts.
- `agents` layout is now **claude | codex** (two panes).
- Remote/mobile docs reframed tmux-first; **Moshi** added to the iOS client list.
- opencode model bumped to `anthropic/claude-sonnet-4-6`; CI `seatbelt-profiles`
  pinned to `macos-15`.

### Deprecated

- **Gemini CLI** is no longer shipped (deprecated upstream; succeeded by
  Antigravity, `agy`). The repo stays CLI-agnostic — add your own wrapper in
  `~/.config/tuidev/shell.d/` if you use it.

### Fixed

- `update.sh --packages` silently skipped `fnm`/`cmux` (extra-pack loop ignored
  casks and most array-name conventions).
- `--pack bosun` now actually usable: correct `cargo install --git` + `~/.cargo/bin`
  on `PATH`. Removed dead `collect_active_*` helpers.

### Removed

- `docs/REMOTE_SESSIONS.md` — deprecated stub, superseded by `remote.md` +
  `agent-workflows.md`.

### Migration (2.0 → 2.1)

- Want the `cc`/`cx`/`oc` wrappers back? `./install.sh --pack ai-clis`
  (add `--pack sandbox` for Seatbelt routing).
- Want fnm? `./install.sh --pack fnm` — your existing nvm setup keeps working
  either way.

---

## [2.0.0] - 2026-04-14

Major rewrite. tmux becomes the primary multiplexer; Zellij demoted to an
opt-in pack. Installer is now layered and non-destructive. AI agents run
sandboxed by default on macOS. See [VISION.md](VISION.md) for the full
product rationale, especially the "2026 Amendments" section.

### Added

- **Layered installer** with profiles (`minimal`, `desktop`, `remote`) and
  composable packs (`--core`, `--remote`, `--sandbox`, `--ui`, `--extras`,
  `--pack NAME`). Pack scripts live under `scripts/install/`.
- **macOS Seatbelt sandbox** (Tier 1): `configs/sandbox/profiles/{strict,standard,off}.sb`
  plus `bin/sbx` wrapper. `cc`/`cx`/`gem`/`oc` auto-route through `sbx` when
  both are on `PATH`. Credentials (`~/.ssh`, `~/.aws`, `~/.gnupg`, keychains,
  `~/.config/gh`, `~/.docker`, `~/.kube`, `~/.netrc`) are denied.
- **Podman sandbox-container pack** (Tier 2) for VM-backed isolation
  (`--pack sandbox-container`). Docker Desktop / OrbStack explicitly excluded
  (not FOSS).
- `scripts/lib/ui.sh` — shared shell library (colors, printers, `run_cmd`).
- `scripts/lib/config_write.sh` — non-destructive managed-block writer with
  9-case unit test suite (`scripts/lib/test_config_write.sh`).
- `scripts/tmux/layout-*.sh` — nine reusable tmux layout helpers
  (work / dev / ai / ai-single / ai-triple / fullstack / multi / remote / agents).
- `configs/codex/config.toml` — opinionated Codex defaults
  (`sandbox_mode = "workspace-write"`, `approval_policy = "on-request"`).
- Managed-block config writes: `~/.zshrc`, `~/.config/starship.toml`,
  `~/.config/tmux/tmux.conf` now write under `# >>> tuidev managed (...) >>>`
  markers that preserve user edits outside the block.
- `~/.config/tuidev/profile` manifest + `~/.config/tuidev/env` sourceable
  env file written at install time.
- tmux plugins: `tmux-resurrect` + `tmux-continuum` declared in `tmux.conf`
  for durable session state across reboots.
- New docs: `docs/profiles.md`, `docs/sandboxing.md`, `docs/remote.md`,
  `docs/migration.md`.
- Claude Code hooks refreshed for 2.1.x: `PermissionDenied` event,
  conditional `if` filter on `Stop` hook, `MCP_CONNECTION_NONBLOCKING=true`,
  baseline `permissions.allow` seeded for common tools.
- New Makefile targets: `install-{minimal,desktop,remote}`,
  `check-{minimal,desktop,remote}`, `test-{core,ui,all}`, `sbx-test`,
  `sandbox-up`/`sandbox-down`, `adopt`, `migrate`,
  `update-sandbox-image`, `update-security`.
- Health check and test suite now use profile-aware tag system
  (`core`/`remote`/`sandbox`/`ui`/`extras`/`packs`); missing GUI apps no
  longer fail the suite.
- CI: macOS-runner job validates every Seatbelt profile with
  `sandbox-exec -n`; Linux Docker job narrowed to `--tag core`.

### Changed

- **Default multiplexer: tmux.** The ergonomic commands `work`, `dev`,
  `ai`, `ai-single`, `ai-triple`, `fullstack`, `multi`, `remote`,
  `agents` now launch tmux via the layout helpers. Zellij versions are
  namespaced `zdev`, `zwork`, `zai`, ... and only activate when
  `command -v zellij` succeeds (i.e., after `./install.sh --pack zellij`).
- Installer no longer overwrites `~/.zshrc`, `~/.config/starship.toml`,
  or `~/.config/tmux/tmux.conf` — managed-block writes preserve user edits.
- `~/.config/nvim` is **backed up** (timestamped, under
  `~/.config/tuidev/backups/`) before a new config lands — no more
  `rm -rf` of user state.
- AI CLI configs (`~/.claude.json`, `~/.config/opencode/opencode.json`,
  `~/.codex/config.toml`) use `--adopt-existing` by default: if present,
  tuidev leaves them alone.
- README trimmed from 403 → 154 lines; leads with tmux/sandbox/layered narrative.
- Default package set shrunk: `nnn`, `lazydocker`, `k9s`, `atuin`, `broot`,
  `bandwhich`, `dust`, `duf`, `hyperfine`, `tokei` moved to `--extras`.
- Rectangle/Stats/Maccy/Hidden Bar/Hammerspoon now require
  `--profile desktop` or `--pack ui`.
- `update.sh` is profile-aware: updates only packs the user installed,
  diffs managed blocks instead of blindly copying.

### Fixed

- `update.sh` now detects the **pre-managed-block duplication** foot-gun
  (an older installer wrote the raw source into the file; a newer run
  wrapped the same content in markers, producing TOML duplicate-key
  errors in starship, `parse error near '()'` in zsh when a legacy
  `alias cc=...` collided with the managed-block `cc()` function, and
  redundant `set -g` directives in tmux.conf). `detect_outside_duplication`
  categorizes matches as `exact-*` (safe to auto-clean with backup) or
  `partial-*` (signature match, warn only). Surfaced in both
  `make update-check` and interactive `make update-configs`.
- `configs/zsh/.zshrc`: `unalias cc cx gem oc` is now issued before the
  function definitions, making the managed block robust against stale
  aliases from pre-2.0 installs.
- `scripts/lib/config_write.sh`: `write_managed_block` passes content via
  a sidecar file instead of `awk -v`; BSD awk on macOS rejects literal
  newlines in `-v` values and was silently emptying the destination on
  in-place replacement.

### Deprecated

- `ta`, `tdev`, `tai`, `tai-triple` shell functions — still work, but emit
  a one-time deprecation notice (stamped in `~/.config/tuidev/deprecations`).
  Use `work`, `dev`, `ai`, `ai-triple` instead.

### Removed

- `install.sh.legacy` backup copy (superseded; git history preserves the
  old installer).
- `scripts/ai-workflow.sh` — zellij-only launcher, superseded by
  `scripts/tmux/layout-*.sh`.
- Old README's multi-pane "hero box" framing and Zellij-first command tables.

### Migration

Existing users: on next update, `make update` will show drift on your
shell dotfiles. Run `make adopt` to convert them to managed-block form.
The full cutover guide, `docs/migration.md`, was removed in 2.3.0.

---

## [1.3.0] - 2026-03-26

### Added

#### Multi-Agent CLI Support
- Shell aliases for all AI CLIs: `cc` (Claude), `cx` (Codex), `gem` (Gemini), `oc` (OpenCode)
- **`agents` function** — launches Claude, Codex, and Gemini in 3 tmux panes with one command
- Health checks for Codex CLI and Gemini CLI presence
- No custom configs shipped — all CLIs are self-updating and manage their own configuration

#### Ghostty Modernization
- Enabled font ligatures (`+calt`) for operator readability (`=>`, `!=`, `>=`)
- Added `scrollback-limit = 100000` for AI agent output
- Added `link-url = true` for clickable URLs
- Added `auto-update = check`
- Added quick terminal keybinding (`Ctrl+\``) for system-wide dropdown terminal

### Changed
- AI CLI tool ordering: Claude Code primary, Codex secondary, Gemini optional, OpenCode community
- Updated README, CLAUDE.md, AGENTS.md with 4-CLI architecture and `agents` function
- Updated ASCII diagrams to show 3 agent panes (Claude/Codex/Gemini)
- Documentation across all guides updated for multi-agent workflow

### Fixed
- Cleaned stale permission entries in `.claude/settings.local.json` (removed refs to deleted mcp.json, gemini, ralph)

---

## [1.2.0] - 2026-02-25

### Added

#### Tmux Support (First-Class)
- **`configs/tmux/tmux.conf`** - Full Tokyo Night themed tmux configuration
  - `Ctrl+a` prefix (ergonomic), true color, mouse, base index 1, vi copy mode
  - Pane splits: `|` / `-`, navigation: `h/j/k/l`, resize: `H/J/K/L`
  - Status bar matching Tokyo Night palette (`#1a1b26` bg, `#7aa2f7` accent)
- **Tmux shell functions** in `.zshrc` — mirror Zellij session pattern with `t` prefix:
  - `ta [name]` — attach or create bare session
  - `tdev [name]` — 3-column: nvim (55%) | agent (25%) | runner (20%)
  - `tai [name]` — nvim (60%) + 2 stacked agent panes (40%)
  - `tai-triple [name]` — nvim (55%) + 3 stacked agent panes (45%)
  - `tls`, `tk [name]`, `tka` — session management
- **Health check** (`scripts/health_check.sh`): Tmux Check section (version, config, true color hint)
- **Config validation** (`scripts/validate_configs.sh`): tmux.conf validation + required files
- **Update sync** (`scripts/update.sh`): tmux.conf included in config change detection and apply
- **Install/uninstall**: backup, mkdir, copy, and remove `~/.config/tmux/`

#### Documentation
- `docs/CHEATSHEET.md` — full tmux section (key bindings, session functions, agent teams), tmux in Quick Reference Card, tmux in Config Locations; removed duplicate blocks
- `README.md` — dual session tables, tmux in Core Tools and Theme, `configs/tmux/` in project structure
- `docs/ARCHITECTURE.md` — side-by-side Zellij + tmux in Layer 2, dual orchestrator in Design Philosophy, tmux in Config Flow and File Locations
- `docs/QUICK_START_GUIDE.md` — step 9 "Tmux for Claude Agent Teams" with key bindings and agent teams workflow
- `AGENTS.md` — "Working with Tmux Sessions" section with why tmux, key bindings, session commands, agent teams integration
- `CLAUDE.md` — architecture table, shell functions split into Zellij/tmux subsections, Key Design Decision #6

### Changed
- `CLAUDE.md` and `AGENTS.md` updated to reflect dual-multiplexer architecture
- Zellij positioned as primary for manual workspace layouts; tmux as companion for Claude agent teams

### Context
Claude Code's experimental agent teams feature (`CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1`) requires tmux or iTerm2 for split-pane mode. Zellij is explicitly unsupported. tmux was already installed by `install.sh` but had no config, shell functions, or documentation.

---

## [1.1.0] - 2026-01-29

### Added

#### New CLI Tools
- **sd** - Intuitive find & replace (sed alternative)
- **yazi** - Modern async terminal file manager
- **broot** - Directory navigator for large codebases
- **tealdeer** - Fast tldr pages in Rust

### Changed
- Updated README with new tools
- Enhanced .zshrc with aliases for new tools (y, br, tldr, sd)

---

## [1.0.0] - 2026-01-29

### Added

#### Core Tools
- **Neovim** with LazyVim - Full IDE experience with LSP
- **Zellij** - Terminal multiplexer with 7 pre-built layouts
- **Ghostty** - Fast terminal emulator configuration
- **Starship** - Modern shell prompt with Tokyo Night theme

#### Modern CLI Replacements
- **ripgrep** - Fast grep replacement (10x faster)
- **fd** - Simple find replacement
- **eza** - Modern ls with icons and git status
- **bat** - cat with syntax highlighting
- **zoxide** - Smart cd that learns from usage
- **delta** - Beautiful git diffs

#### TUI Applications
- **lazygit** - Git TUI interface
- **lazydocker** - Docker management TUI
- **nnn** - Fastest TUI file manager
- **k9s** - Kubernetes cluster management
- **ncdu** - Interactive disk usage analyzer
- **bottom** - System monitor

#### System Tools
- **fastfetch** - Fast system info display
- **bandwhich** - Network bandwidth monitor by process
- **fzf** - Fuzzy finder for files and history
- **atuin** - Enhanced shell history

#### macOS Applications
- **Rectangle** - Window snapping and management
- **Hammerspoon** - macOS automation with Lua
- **Stats** - Menu bar system monitor
- **Maccy** - Clipboard history manager
- **Hidden Bar** - Hide menu bar icons

#### AI CLI Tools
- **OpenCode** configuration with MCP servers
- **Claude Code** configuration with MCP servers
- **Gemini CLI** configuration with MCP servers

> Note: Gemini CLI and MCP server configs were removed in the v1.2.0 cleanup. Gemini CLI re-added minimally in v1.3.0. MCP configs are managed separately per-project.

#### MCP Servers (Pre-configured, removed in v1.2.0)
- `filesystem` - File system access
- `git` - Git operations
- `fetch` - HTTP requests
- `memory` - Persistent memory across sessions
- `github` - GitHub API (requires API key)
- `brave-search` - Web search (requires API key)
- `figma` - Design-to-code workflows (requires API key)
- `playwright` - Browser automation
- `postgres` - PostgreSQL access
- `sqlite` - SQLite database access

#### Zellij Layouts
- `dual.kdl` - Editor + 2 AI agents (default)
- `single.kdl` - Editor + 1 AI agent
- `triple.kdl` - Editor + 3 AI agents
- `multi-agent.kdl` - Full workflow with monitoring
- `fullstack.kdl` - 5-tab full-stack development
- `remote.kdl` - Remote access with tunnel
- `dev.kdl` - Classic development layout

#### Documentation
- Quick Start Guide
- Architecture overview
- MCP Servers guide
- Neovim quickstart
- Complete cheatsheet
- Terminal navigation fixes
- Remote sessions guide
- FAQ

#### Infrastructure
- GitHub Actions CI/CD pipeline
- Docker test environment
- Makefile with common commands
- Health check script
- Comprehensive test suite
- Configuration validation
- Dry-run mode for installer

### Changed
- All configurations use `$HOME` variables (no hardcoded paths)
- Consistent Tokyo Night theme across all tools

### Security
- No sensitive data in repository
- API keys stored in environment variables
- MCP servers requiring authentication disabled by default

---

## Pre-release Development

Iterative build-up to 1.0.0 (all folded into the 1.0.0 entry above): the
modern-CLI tool set, macOS automation, the test/CI/Docker harness, the docs set,
and the first AI-CLI + MCP integration.
- Created AGENTS.md for AI assistants
