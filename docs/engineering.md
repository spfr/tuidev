# Engineering

Read this before you change tuidev: how the installer, the packs and `agents` fit together, and the rules that keep every change small, composable and non-destructive, whether a human or an agent makes it. The PR process is in [CONTRIBUTING.md](../CONTRIBUTING.md), and the reasons behind the design are in [VISION.md](../VISION.md).

## Architecture

```
install.sh ─┬─ interactive chooser (or CLI flags), validate --pack names, resolve profile
            ├─ preflight: activate PATH, check & optionally bootstrap Homebrew / Xcode CLT
            ├─ migrations: baseline on a fresh machine, run pending ones on an upgrade
            ├─ packs: core → remote → sandbox → ui → extras → each --pack   (scripts/lib/packs.sh)
            ├─ cross-cutting configs: ~/.zshrc, starship.toml (managed blocks)
            ├─ git defaults, notify.sh, tuidev-sh (the prompt's shell link), tuidev CLI
            ├─ default theme (fresh install), then the profile and env state files
            └─ performance brief + post-install verification (health_check.sh --brief)

every mutation → ~/.config/tuidev/manifest   (read by uninstall.sh)
```

| Repo source | Installed to | How |
|-------------|--------------|-----|
| `configs/zsh/.zshrc` | `~/.zshrc` | managed block `tuidev-zshrc` |
| `configs/starship/starship.toml` | `~/.config/starship.toml` | managed block `tuidev-starship` |
| `configs/ghostty/config` | `~/.config/ghostty/config` | managed block `tuidev-ghostty` (ui pack) |
| `configs/ghostty/herdr-keys` | `~/.config/ghostty/config` | managed block `tuidev-ghostty-herdr`, only beside the ui pack's block and while the file has no Cmd+P line of yours (herdr pack) |
| `configs/ssh/config`, `configs/ssh/sshd_config.d/` | `~/.ssh/config`, `/etc/ssh/sshd_config.d/` | managed block / copied when writable (remote pack) |
| `bin/secret` | `~/.local/bin/secret` | overwrite (core pack) |
| `bin/sbx`, `configs/sandbox/profiles/*.sb` | `~/.local/bin/sbx`, `~/.config/tuidev/sandbox/` | overwrite / upgrade-shipped (sandbox pack) |
| `configs/{claude,codex}/` | `~/.claude/settings.json` (`settings.linux.json` on Linux), `~/.codex/config.toml` | upgrade-shipped (ai-clis pack) |
| `configs/codex/rules/tuidev.rules` | `~/.codex/rules/tuidev.rules` | overwrite (ai-clis pack) |
| `configs/orchestration/` | `~/.claude/{rules,agents,skills}`, `~/.codex/{AGENTS.md,agents}`, `~/.agents/skills` | overwrite + managed block `tuidev-orchestration` in `~/.codex/AGENTS.md` (orchestration pack) |
| `configs/herdr/` | `~/.config/herdr/` | adopt-existing |
| `configs/themes/<name>/palette.toml` | `~/.config/tmux/theme.conf` + blocks in the Ghostty, Starship and Herdr configs (`scripts/theme.sh`); copied to `~/.local/lib/tuidev/agents/themes/<name>/` for `agents`' colors | `scripts/theme.sh`; overwrite (`monitoring` pack) |
| `configs/nvim/` | `~/.config/nvim/` | upgrade-shipped per file, only while tuidev owns the tree (`nvim` pack) |
| `configs/tmux/tmux.conf` | `~/.config/tmux/tmux.conf` | managed block `tuidev-tmux` + TPM bootstrap (`tmux` pack) |
| `bin/agents`, `bin/mcp-lazy`, `lib/agents/`, `configs/swiftbar/agents.10s.sh` | `~/.local/bin/agents` and `mcp-lazy` beside it, `~/.local/lib/tuidev/agents/` (`TUIDEV_LIB_DIR`), SwiftBar's plugin folder (default `~/.config/swiftbar/plugins/`, named after `AGENTS_BAR_REFRESH`) | overwrite, file by file (`monitoring` pack; the plugin on macOS only) |
| `configs/agents/agents.conf` | `~/.config/agents.conf` | adopt-existing (`monitoring` pack) |
| (none: a link) | `~/.local/bin/tuidev-sh` → `/bin/dash` where it runs under that name, else `/bin/sh`, else no link (busybox): the shell of the prompt's pin marks | `ln -sfn` (every install, `update --configs` and `check --fix`: `tuidev_install_prompt_shell`); a file of yours there, or a link to another shell, is left alone, and uninstall removes only tuidev's link |
| `bin/tuidev` | `~/.local/bin/tuidev`, and the installed version in `~/.config/tuidev/version` | overwrite (every install and `update --configs`: `tuidev_install_cli`) |
| a release's `tuidev.tar.gz` | `~/.local/share/tuidev/versions/X.Y.Z`, `current` (a symlink to one) and `previous` (`TUIDEV_HOME`) | unpacked and switched by `get.sh`, which keeps the version before; removed by `uninstall.sh` |

tuidev keeps its own state in `TUIDEV_STATE_DIR`, which defaults to `${XDG_CONFIG_HOME:-$HOME/.config}/tuidev`. It is defined once, in `scripts/lib/ui.sh`, and holds `profile`, `manifest`, `env`, `migrations`, `theme`, `version`, `update.lock`, `disk.log`, `backups/`, `shipped/`, `sandbox/`, `shell.d/` and `run/`. Derive every state path from it.

```
get.sh                  the install without git: fetch a release, check its sha256 and layout, unpack, ask, run its install.sh (standalone)
bin/tuidev              one command for the install: palette, install, update (and the daily update check), whatsnew, rollback (standalone)
bin/sbx                 Seatbelt wrapper
bin/secret              API tokens in the OS secret store (core pack); plain bash, runs without the repo
bin/agents              agent process monitor (monitoring pack): the entrypoint, sourceable for tests
bin/mcp-lazy            stands in for a stdio MCP server until its first tool call (Perl, core modules only)
lib/agents/             its modules and awk programs (map below); installed beside it, so it runs without the repo
lib/fan/                tuidev-fan.swift: fan control (cooling pack), built at install, run as a root LaunchDaemon
configs/                everything installed into $HOME (table above)
scripts/lib/            shared libraries + test_*.sh unit harnesses
scripts/install/        built-in packs (core remote sandbox ui extras); packs/ = optional packs (includes nvim.sh, tmux.sh)
scripts/migrations/     timestamped one-shot fixups
scripts/*.sh            update, health_check, test_suite, test_lib, theme, validate_configs,
                        check_links, check_paths, container, notify, fix_completions, herdr_detection, screenshots,
                        perf, spotlight, disk, render_menu; dist (a release's assets) and release (release.yml's steps)
templates/              AGENTS_TEMPLATE.md for downstream projects
docs/assets/            README images; tapes/ holds their VHS sources and demo fixtures
```

### The agents modules

`bin/agents` only finds its modules and sources them: `lib/agents/` next to `bin/` in a checkout, `lib/tuidev/agents/` next to an installed `~/.local/bin/agents`. It looks first beside the file it resolves to (through every symlink, and symlinked directories on the way), so a link to a checkout runs the checkout's modules even next to an older install, and only then beside the path it was run as. It checks that every module and every `awk/` program (`_AGENTS_AWK_FILES`, kept in step with the directory by `test_agents_install.sh`) is there before it sources any, and names what is missing. `config.sh` comes first, because it reads `agents.conf`; every other module only defines functions, so the test harnesses can source `bin/agents` and replace any function. The runs that start often load less, from one table in `bin/agents` (`_AGENTS_FAST_PATHS`: the words a run starts with, its modules, the function it calls): `agents hc auto`, which sits in front of every `claude` and `codex` typed in a Herdr pane once `AGENTS_HC_AUTO=1` (`config util herdrlabel hc`; it also remembers the environment it was given, so a command it runs as typed does not get the variables `config.sh` exports), `agents statusline` after each Claude Code message, `agents bar poke` and `agents hook wait-start|wait-end` at its tool calls, and `agents sample --scheduled`, the monitoring pack's sampler, every minute (`config util bar history`: it mostly finds a sample under 55 s old and exits; a sample or auto-reap it takes is a full run of `agents` of its own). `test_agents_install.sh` checks that each list defines every function its call can reach and every setting those name (read from the full load, so a module left out fails the test); at runtime a list whose call is not defined loads every module instead of failing. Each module starts with what it owns, what it uses and its public functions.

| Module | Owns |
|--------|------|
| `config.sh` | every `AGENTS_*` setting (`agents.conf`, the environment, defaults), the process patterns, the run and data dirs, this process's pid and uid; `agents config` (print, `--edit`, `get`, and `set`, which changes one line of the file under a lock, `run/agents.conf.lock`; the template `--edit` writes when there is no file, kept in step with the key list by `test_agents_config.sh`) |
| `palette.sh` | the six color tokens (`_agents_colors`: `C_NEED`, `C_DONE`, `C_RUN`, `C_WARN`, `C_DIM`, `C_ACC`, and the row tint `C_TINT`), how many colors the terminal shows, reading a theme's palette, `_agents_awk_colored` (an awk program with those in its environment), the menu's palette row |
| `util.sh` | `_agents_awk` (runs the `awk/` programs), the one `PID@START` pattern (`_AGENTS_TOKEN_RE`, `_agents_token`), durations, `--since` windows, clock times, timeouts (the command in a process group of its own, so the kill reaches everything it started), probes started in the background and read later (`_agents_bg`, `_agents_bg_wait`: a process substitution per probe, so a refresh's `lsof`, `launchctl` and `pmset` run while `ps` does), detached jobs, lock directories (each records its holder, `PID START`, and is taken over only once that holder is gone), a state file's holder check, epoch stamps, atomic replace |
| `snapshot.sh` | the `ps` snapshot, start times, listeners, cwds (`/proc` or `lsof`, looked up early for the pids the last run asked about), pids never stale, Herdr's cached view (with each agent's session id), each session's Herdr pane (`HERDR_PANE_ID` in its environment), Herdr's health check (a stale server, outdated integrations: hourly, every minute while it reports a problem, at once when the server's socket is newer than its cache), `agents_collect` |
| `mcp.sh` | the MCP servers Claude Code and Codex are configured with (names, scopes, sources, the word that starts each, whether it is behind `mcp-lazy`; never args, env, headers or URLs), cached in `mcp.tsv`; `agents mcp`, with the copies of each running now; the menu's `mcpcfg` rows |
| `lazy.sh` | `agents mcp lazy\|eager`: puts servers behind `mcp-lazy` and back, in `.claude.json` (jq) and Codex's `config.toml` (`awk/mcp_toml_launch.awk`), never a project's `.mcp.json` or a plugin's; a backup of each file first, one rename, and only if nothing wrote to it meanwhile |
| `where.sh` | where a process lives (tmux pane, Herdr pane, ssh, terminal app) and the one `tmux list-panes`; `agents jump`, `agents peek`, and `agents root-of` (the session a notification's click jumps to); the `rex` command, showing a Rex session, and a pane of Rex on another machine (found in Rex's own listing of that host, shown, read: only when a key asks) |
| `classify.sh` | `agents_classify` and `agents_enrich`: agents, stale, hogs, what each session runs, jobs, flags, project names; which Herdr agent each session is (the one of its kind in its pane, else the only one of its kind in its directory) and the `ident` join key (its Herdr pane and CLI session id: Claude Code's `sessions/PID.json`, checked against the process's start in awk, else Herdr's, else a `--resume` on its command line) |
| `watched.sh` | the files polling loops watch: quiet or fresh, mtime, last line, and the credential files never read |
| `desktop.sh` | watch-only desktop app conversations (`Codex` rollouts under `~/.codex/sessions` with incremental cache, `Antigravity` SQLite WAL temp-snapshots under `~/.gemini/antigravity` via `awk/desktop_codex.awk` and `awk/desktop_agy.awk`), emitting 11-column `desk` rows when `AGENTS_DESKTOP=1` |
| `system.sh` | thermal pressure, energy mode, sleep disabled, load, memory, battery, machine CPU% |
| `awake.sh` | the keep-awake holder and `agents awake` |
| `lid.sh` | `awake lid`: the root guard, the admin dialog, the lid state |
| `release.sh` | is a newer tuidev out: reads the installed version and what `tuidev latest` cached with builtins only, starts that daily check detached when it is due; the tsv's `release` row and the line under `agents` |
| `cool.sh` | `agents cool`: the fan daemon's status file and mode file (`--pack cooling`), the tsv's cool row |
| `remote.sh` | your other machines: the machine list (Herdr's saved machines, `AGENTS_REMOTE_HOSTS`, the hosts Rex knows with an ssh address; one machine known more than one way is one line, by label, address, or what `ssh -G` resolves both names to), the one ssh command line (`BatchMode`, never a prompt), `_agents_ssh_mux` (one multiplexed connection per machine, `run/ssh/%C`, `ControlPersist=120`, 15 s keepalives / 45 s dead-link detection, shared with `map`, `board`, `link`, `ports`, `push` and `open`), `agents ports`, `agents push`, `agents open` |
| `forward.sh` | `agents forward`: one `ssh -N -L` per forward, loopback to loopback, with a control socket and a record per local port (`run/forward/f.PORT`), so no pid is stored |
| `board.sh` | `agents board`: every session on every machine in one fzf list, by what you would do about it (Needs you, To review, Working, the parked folded), with a card that follows the cursor; this machine's rows are `awk/board_rows.awk` (`--rows` is what a machine answers over ssh, kept in the run dir's `board/` and asked again in the background), the list, header and card are `awk/board_view.awk`, the one place a row from another machine is checked; with herdr-core installed, a `phone` row after a session says whether the phone reaches it (`hcphone.sh`'s feed, read from its cache: no core call while drawing), a mark in a column there only while one listed session has it; each key prints its fzf actions (`--key`), a row's fields reaching the commands only as fzf's own placeholders; go and stop are `map.sh`'s actions; the Trace is one bounded `tail -c` of a Claude Code transcript through one jq, laid out by `awk/board_trace.awk`; a board listens on a Unix socket only (never a port) and `--poke`, which the Herdr plugin's event hooks run, reloads it; a board's state, rows and header are its own (`ui.PID.*`), and the start sweeps what gone boards left |
| `map.sh` | `agents map`: every machine's sessions, leftovers and dev servers in one fzf list (`--rows` is what a machine answers over ssh), with go, stop, sweep and peek on the row's own machine (go on a session of a Rex host: its pane, shown in Rex here; `--rex` prints that join key); which listener is a preview or dev server is decided once, in `_agents_map_ports` (never a top-level or nested agent CLI/daemon's own port, an app's, or a test/lint/LSP/build-daemon/MCP/headless-browser tree's: `classify.sh`'s `_agents_non_preview_pids`); recent files per Claude Code transcript (`_agents_map_files`) pre-filter with `grep` before `jq` and cache candidates in `run/map-files/` by path, mtime and size (re-checking existence and 1-day recency on each call); the list and the menu bar's board take a row from another machine only through `awk/lib_maprows.awk`, and the list puts each session's mark (`glyph.sh`'s table) in front of its kind |
| `link.sh` | `agents link`: the fifo a watcher's ssh reads on the far machine (`serve`), what the Herdr plugin runs for a click (`click`), and the watcher that validates and acts on each request (`watch`, over `_agents_ssh_mux` so short remote commands reuse the warm connection) |
| `glyph.sh` | the glyph table: one mark per kind of session (Claude, Codex, a plain shell…), the same in Herdr's tabs, the map and the menu bar; `AGENTS_GLYPHS` |
| `herdrlabel.sh` | `agents herdr`: Herdr's labels say what runs where, from one `herdr api snapshot` and one jq that decides: tab names (mark, task title or directory), each workspace's `$tuidev_agents` roll-up, agent rows' display names; a write only for what differs, never a tab you renamed (`herdr-labels.tsv`), one sync at a time with a mark for the events that came in meanwhile (`herdr-labels.lock`, `.dirty`), and `reset` |
| `hc.sh` | `agents hc`: an agent hosted in herdr-core (`run`, `attach`, and `auto`, the opt-in decision in front of a `claude` or `codex` typed in a Herdr pane, which hosts it or runs it as typed) so Herdr's phone app lists it, each status herdr-core has for it reported to Herdr for the pane it is attached in (one `herdr-core events` stream while attached, no daemon, and a mark in the run dir naming the pane, the terminal and its name), and the core kept in the desktop login (`status`, `up`, which syncs the mirrors once a core runs; `up -q` is the herdr-core pack's job, at login and every 5 minutes, which says a problem once) |
| `hcmirror.sh` | `agents hc mirror`: one core terminal per agent pane of this machine's Herdr (`herdr agent attach`, sized to the pane, labelled `tuidev_mirror`), started and ended by `sync` from one `herdr api snapshot` and one `terminal.list` (every call has a time limit, a missing or invalid answer changes nothing, and a pane's mirror is not started again within 60 s); inside a mirror, Herdr's state for the pane is printed as OSC 7501 (`herdr agent wait`, no polling) by a follower in the background, and the attach takes the mirror's own process (`exec`): three processes a mirror; the follower ends with the terminal's hangup, or when the attach is gone or the terminal takes no report, and asks Herdr again (2 s doubling to 60 s) while the attach runs, its answer in one file a pane (`hc-mirror.wait/`, removed with the pane's start time); syncs coalesce as the label sync's do (`hc-mirror.dirty`), and `agents herdr sync` hands its snapshot to the mirror sync; `off`/`on` keep a pane out (`hc-mirror.off` in the run dir, under the sync's lock; a sync ends an opted-out pane's mirror and drops the ids its snapshot no longer has); `fit` sets a mirror's terminal (the attach's tty, from `terminal.list`'s pid) to the pane's layout rect less the border its `_mirror` argv recorded, the same `_agents_hm_set_size` the follower's WINCH uses, never to a size it has, so the follower (which acts only on the core's own size) never answers it; the plugin's `pane.focused` hook runs it after one file test, and fits coalesce as syncs do (`hc-mirror-fit.dirty`) |
| `hcphone.sh` | what Herdr's phone app reaches here: `agents hc ls` (one `terminal.list` and one snapshot, each with a time limit; never starts a core; a missing answer is one line and exit 1), the menu's `hc` record (`_agents_hc_phone`: down, headless or up with a live-mirror count) and the board's phone lines (`_agents_hc_phone_feed`: each mirror's pane from its label, each hosted pane from `hc.sh`'s marks, the opted-out panes), both read from one cache a background check rewrites at most each 30 s, nothing without herdr-core |
| `memory.sh` | `agents mem`: each process's footprint (`footprint` for the few candidates, `top` only for other users' processes), the machine's memory and swap, the memory guard's look (`agents_mem_tick`), its loop, state and heartbeat (`memguard.state`, `memguard.lock`, `memguard.beat`), `memory.tsv`, the mutes (`agents mem mute`, `memguard.mutes`, `AGENTS_MEM_IGNORE`; from the menu a `PID@START` or `--hex` name, with `--notify`), the tsv's memg, mutes, mute and swap rows |
| `kill.sh` | refusals, PID@START plans, SIGTERM then SIGKILL (`kill`, `term`, and every other stop) |
| `reap.sh` | what `agents reap` stops, by hand or with `--auto`, and the menu's one-click reap (`agents kill --if-safe`: the listed trees still safe to stop at the click) |
| `events.sh` | the private data dir and `events.tsv` |
| `assess.sh` | a flagged item: evidence and a verdict, `agents why` |
| `triage.sh` | who needs you: each session's state (need, review, run, parked: `awk/triage.awk`), what it rests on (`waits.now`, `waits.today`, kept by `awk/waits_state.awk`), the view `agents` opens with and `agents watch` (`awk/triage_view.awk`) |
| `history.sh` | `agents sample`: `history.tsv`, `today.tsv`, `sample.state`, pruning; `agents sample --scheduled` (the pack's sampler), the line that says when no sampler has run, and the Herdr detection heal (file reads every 5 minutes; a stale or missing override runs `scripts/herdr_detection.sh`, once per state a day) |
| `runs.sh` | the run ledger (`runs.state`, `runs.tsv`), the menu's run feed, `agents runs` |
| `tokens.sh` | the token scanner `agents sample` runs: what Claude Code and Codex transcripts say about tokens, read incrementally and within a byte budget (`tokens.state`, the cold majority, and `tokens.hot`, the only one a scan rewrites), into `tokens.tsv` (rolled up by day once a day), `compacts.tsv`, `denials.tsv`, `limits.tsv`, `uses.tsv` (MCP servers, skills and subagents used and listed), `tasks.idx` (which agent named each background task, for the ledger) and the menu's `tokens.today` |
| `grok.sh` | Grok's tokens: the turns of each session's `usage.json` (one `jq` for the files changed since the last scan), into `tokens.tsv` and `tokens.today`, once each (`grok.state`) |
| `limits.sh` | every CLI's usage limits: `limits.tsv` (one line per CLI and window; each source replaces only its own, under a lock), the probes that ask a CLI for its own (`agy -p /quota`, throttled, from the token scan; a new CLI is one `_agents_limits_probe_NAME` and its name in `awk/limits.awk`), `agents limits`, and the menu's `limit`, `denials` and `compacts` records |
| `statusline.sh` | `agents statusline`, Claude Code's `statusLine` command: Claude's 5-hour and weekly limits from its JSON into `limits.tsv` when they change, then your `AGENTS_STATUSLINE_CMD`'s line or a compact one |
| `transcript.sh` | reading Claude Code transcripts: task-id lines, subagent meta and type, which agent started a task (from `tasks.idx`, or a bounded search), which transcripts changed lately and whose session each is (shared by `hooks.sh`, `runs.sh` and `tokens.sh`) |
| `context.sh` | what sessions are set up to load, for `--view context`: enabled Claude Code plugins and what each brings, and the configured MCP servers (from `mcp.sh`'s inventory); names and counts only, never a config value |
| `report.sh` | `agents report` and its views, `insight.txt` (`agents_insight_write`, the menu's top insight), the menu's tokens row (from `tokens.today`), the price files (`prices.tsv`, which ships, then `AGENTS_PRICES`), one session's tokens and cost for another view (`agents_session_tokens`) |
| `render.sh` | the full table (`agents ls`, `ps`, `stale`, `hogs`) and its status lines |
| `json.sh` | `agents json`, a versioned contract |
| `tsv.sh` | `agents tsv`, what the SwiftBar plugin reads |
| `terminal.sh` | `agents open-term`: a window of your terminal (Ghostty 1.3+: of the running instance, through AppleScript) |
| `activity.sh` | which session a process is (Claude Code's `sessions/PID.json`, Codex's open rollout file) and what it is doing, from the last 256 KiB of its transcript |
| `show.sh` | `agents show`: one process in detail, and its JSON |
| `pick.sh` | `agents pick`: the fzf browser, its list and its command line |
| `bar.sh` | `agents bar poke`: the menu bar refreshes when something changed (`open -g swiftbar://refreshplugin`), only while SwiftBar runs the plugin (`bar.alive`, which the plugin writes), at most once every 2 s with the last of a burst kept (`bar.busy`, `bar.dirty` and a keeper for the window); `agents bar status`; and the menu's own commands: `agents bar start [--login]` (SwiftBar started when it is installed and not running: what the pack's `dev.tuidev.swiftbar` LaunchAgent runs at login, a no-op under `AGENTS_BAR_LOGIN=0`), `agents bar guide`, `agents bar check` and `agents bar fix` |
| `hooks.sh` | `agents hook`: what a finished subagent or a cleared session left running; the menu bar's pokes from the wait and cleanup hooks |
| `doctor.sh` | `agents doctor`: is the monitoring pack's runtime working (ps readable, the sampler's last sample by `history.sh`'s rule, the guard's state by `memory.sh`'s, Claude Code's hooks calling this `agents`, the data and run dirs writable, and on macOS the menu plugin being this install's and SwiftBar starting at login), `--fix` through `agents mem restart` and the sampler's own job, the `--tsv` rows `tuidev check` counts as its own, and the menu's health rows in `agents tsv` (`_agents_health_rows`: file tests only, the hooks' answer cached for an hour) |
| `notify.sh` | the y/N prompt, the macOS dialog, notifications (terminal-notifier's, clickable to a session, else `osascript`'s), and which of them the settings silence (`_agents_notify_muted`: a caller names its kind in `_AGENTS_NOTIFY_KIND`; `critical` and the default, the answer to a click, never are) |
| `usage.sh` | `agents --help`, and `agents CMD --help` (`agents_usage_cmd`: that command's entries of the same text, so a command's help is written once) |
| `cli.sh` | `agents_main`: options and the subcommand table; `--help` for every command before anything runs (`_agents_help_asked`), `--version`; `agents cwd`. A command that takes no argument says so with `_agents_no_args` (`util.sh`): exit 2 and one line. `test_agents_cli.sh` runs every command of the table with `--help`, an unknown option and no process table |
| `awk/lib_*.awk` | awk functions shared by several programs: process-table primitives (`lib_proc`), what a tool shell runs and the name it and an MCP server go by, and the launcher an MCP server starts through (`lib_activity`), jobs (`lib_jobs`), where a process lives (`lib_where`), JSON strings (`lib_json`), ordering, heapsorts (`lib_sort`), durations, sizes, cells padded by what the terminal shows, and the block-glyph `gauge` (`lib_fmt`), a session's stretches of waiting (`lib_waits`), API list prices and which line prices a model (`lib_price`), the checks for a row another machine sent to `agents map` (`lib_maprows`: `clean`, `tilde` and one validator per row kind) |
| `awk/*.awk` | one program each (`classify`, `enrich`, `assess`, `triage`, `triage_view`, `waits_state`, `render`, `json`, `report`, `sample`, `runs_obs`, `runs`, `runs_view`, `tokens_plan`, `tokens`, `tokens_state` (the scan state's compaction), `tokens_rollup` (`tokens.tsv` by day), `tokens_session` (one session's tokens), `limits` (`agents limits` and the menu's usage records, with each window's pace), `mem_view` (`agents mem`'s bars), `statusline` (Claude Code's status line JSON), `refusal`, `tree`, `new_members`, `hook_*`, `mcp` and `mcp_toml` (the inventory), `mcp_toml_launch` (`agents mcp lazy\|eager` for Codex), `mcp_view` (`agents mcp`), `where`, `root` (`agents root-of`), `show_tree` and `show`, `pick`, `board_rows`, `board_view`, `board_trace` and `board_pane` (`agents board`)), run by `_agents_awk` after the libraries it names; `report` comes in parts: `report_fmt` (numbers and cells), `report_runs` (reads `runs.tsv` once for every view), `report_tokens` (`tokens.tsv`, `compacts.tsv`, `limits.tsv`, the costs, and the tokens view), `report_context` (`uses.tsv`, the inventory, and the context view), `report_denials` (`denials.tsv` and the denials view), `report_waits` (`waits.tsv`, `notify.tsv` and the waits view), `report_insights`, `report_views` |
| `prices.tsv` | API list prices, USD per million tokens, with the date they were checked and their sources: data, not code (`bin/agents` runs without it, unpriced) |

`bin/mcp-lazy` is the one program that is not shell: a JSON-RPC relay has to parse JSON and juggle two pipes without blocking, which bash 3.2 can't do safely. It is Perl because `/usr/bin/perl` and its core modules (`JSON::PP`, `Digest::SHA`) come with macOS and every mainstream Linux, so it needs no install and nothing to build, and it idles at about 10 MB where a Node server holds 60 MB or more. `make validate-configs` runs `perl -c` on it, and `test_mcp_lazy.sh` drives it against a fake server.

The monitoring pack installs each file with `install_config --overwrite`, so the manifest records it and `uninstall.sh` removes it. Adding a module needs no migration; renaming or removing one does, like any installed file. `scripts/lib/test_agents_golden.sh` compares every view and dry run with recorded output byte for byte, and `test_agents_install.sh` runs the installed command outside the repo.

## Principles

- **DRY:** one behavior lives in one place. Logic two scripts need belongs in `scripts/lib/`.
- **KISS:** don't add an abstraction until it has a second caller.
- **Small functions:** a function does one nameable thing. When it outgrows a screen, extract the steps (see `_fnm_ensure_node` and `_report_brew_group`).
- **Separation of concerns:** packs install tools, and the cross-cutting section of `install.sh` writes shared settings. Discovery, reporting and mutation are separate functions.
- **Non-destructive:** never `cp` over a user's file, and never `rm -rf` a user config. Write through managed blocks or adopt-existing, and back up first.
- **Idempotent:** every step is safe to run twice. Check before you mutate.
- **Fail soft:** a pack that can't install an optional tool warns and continues. Only genuine preconditions `die`, and those are checked up front (as `install.sh` does for unknown `--pack` names).

## Shared libraries

Source these instead of reimplementing them. Each lib is idempotent to source, sources its own dependencies, and is bash 3.2-clean.

| Lib | Provides |
|-----|----------|
| `ui.sh` | `print_header/step/success/warning/error/info`, `print_todo` / `print_todos` (a follow-up for the human, listed once at the end of the install), `TUIDEV_WARNINGS`, `print_usage` (a script's header comment as its `--help`), `run_cmd` (dry-run aware), `command_exists`, `is_macos`/`is_linux`, `tuidev_login_shell` (the login shell the account database has, not `$SHELL`), `tuidev_ensure_path` (adds `~/.local/bin` and, with `--with-brew`, activates on-disk Homebrew), `tuidev_record_outcome KIND [ITEM]` (what a run installed, found or kept, for the end-of-run summary), `tuidev_pretty_path` (`$HOME` shown as `~`), `file_mode`/`file_owner`, `file_sha256`, `die`, `TUIDEV_STATE_DIR`, `TUIDEV_LIB_DIR` |
| `bootstrap.sh` | Upfront prerequisite detection and interactive macOS bootstrap: `tuidev_has_clt`, `tuidev_bootstrap_clt`, `tuidev_bootstrap_brew`, `tuidev_preflight_prereqs` (never runs silently; honors `DRY_RUN` and non-interactive mode) |
| `version.sh` | tuidev's own versions and releases: `version_valid` (X.Y.Z), `version_newer A B` (part by part, as numbers), `tuidev_is_release DIR` (a release `get.sh` unpacked), `tuidev_release_home DIR` (the home a `current` or `versions/X.Y.Z` lives in). `get.sh`, `bin/tuidev` and `lib/agents/release.sh` run without libs and keep copies, which `test_contract.sh` runs against these |
| `pkg.sh` | `pkg_install NAME...`: Homebrew, then `apt-get`, `dnf`, `pacman`, using Homebrew names mapped per distro (macOS-only formulae skipped on Linux). Also `pkg_manager`, `pkg_manual_hint` and `PKG_UNAVAILABLE`, plus the `pkg_native_*` helpers `update.sh --packages` uses to find and upgrade outdated apt/dnf/pacman packages. It fails soft, never prompts for a sudo password, and records what it installs. Under `TUIDEV_CONFIGS_ONLY=1` (`tuidev check --fix`'s configs repair) it installs nothing and returns 0 |
| `gitconfig.sh` | `tuidev_git_defaults`: opinionated global git defaults (histogram, zdiff3, rerere, autoSquash, autoSetupRemote, delta). Sets a key only while it is unset, `[include]`s counted, records each in the manifest; run by install.sh and `update.sh --configs` |
| `fix.sh` | The one fix flow of the audits (`tuidev perf`, `mem`, `disk`, `tune`): three tiers (`safe`, `confirm`, `never`) and five modes (`report`, `plan`, `ask`, `yes`, `dry`) set once by `fix_begin FIX YES` from the flags, `DRY_RUN` and `FIX_TTY` (a script sets it from `[[ -t 0 ]]`; never read from the environment). `fix_allows TIER` is the only gate: `safe` runs on a typed yes or `--yes`, `confirm` only on a yes typed at a terminal, `never` never. `fix_ask TIER QUESTION` (y/N/a/q; `a` covers SAFE fixes only), `fix_skip_hint`, and the hand-off: `fix_handoff NAME TITLE FINDINGS`, `fix_offer_handoff`, `fix_handoff_parts` (tune's one prompt). Held to its table by `test_fix.sh`. Reasons: [performance.md](performance.md#fixes) |
| `agent_handoff.sh` | The opt-in hand-off to an agent CLI, for any feature: `agent_handoff_write NAME TITLE < BODY` (a 0600 prompt file under `$TUIDEV_STATE_DIR/handoff`), `agent_handoff_print FILE [DIR]` (the command to copy, `CLI "$(cat FILE)"`, or `(cd DIR && CLI "$(cat FILE)")`, for `claude` and `codex` on `PATH`, or `AGENT_HANDOFF_CLI`), `agent_handoff_offer FILE` (the commands from the handoff folder, then at a terminal one question, default No, then the CLI in the foreground, from the handoff folder, with the prompt as its only argument: no flag is ever added, and what it does without asking is its own settings' call) `agent_handoff_scrub` (withholds lines naming credential, history or `.env` paths, and drops control characters) and `agent_handoff_clean STRING` (a name found on disk, with each control character as `?`, before it goes into a prompt). `test_agent_handoff.sh` holds the command line to that, the installer's included. Callers: `fix.sh` (`--agent` of the audits, which offers) and `shell_clash.sh` (`install.sh --agent-merge`, which only prints). [performance.md](performance.md#hand-off-to-an-agent) |
| `perf.sh` | The performance audit: `perf_collect` (read-only checks: Spotlight, Time Machine, Low Power Mode and iCloud on macOS; inotify, swap and `updatedb` on Linux; open files, git and store volumes on both; measured: daemon CPU since boot, memory pressure and swap, free disk, endpoint agents, Linux load and tmpfs `/tmp`), each with how it measured (`_perf_how`) and its undo, `perf_report [--brief]`, `perf_spotlight_list`, `perf_plan`, `perf_apply` (the plan first, then one question per fix through `fix.sh`: each finding carries its tier in `PERF_TIER`; SAFE is setting an unset `core.untrackedCache` and Time Machine exclusions, CONFIRM is Spotlight Search Privacy exclusions via `spotlight.sh` when CoreServices is available, unsetting a global `core.fsmonitor` (a setting the person chose), `tuidev update --configs` and snapshot thinning, and what needs `sudo`, such as `pmset` and the inotify drop-in (plus Spotlight when CoreServices is unavailable), is NEVER: printed, with no code that runs it; afterwards it collects again and prints before and after), `perf_findings` and `perf_handoff` (`--agent`), `perf_log` (the action log, `$TUIDEV_STATE_DIR/disk.log`, with the undo, shared with `disk.sh`, `mem.sh` and `spotlight.sh`). `perf_store_dirs` lists the package stores, `perf_code_dirs` the code folders. Reasons and sources: [performance.md](performance.md) |
| `spotlight.sh` | macOS Spotlight Search Privacy management (`spotlight_available`, `spotlight_list`, `spotlight_canonical`, `spotlight_excluded_by`, `spotlight_is_excluded`, `spotlight_add`, `spotlight_remove`), backed by a zero-dependency JXA bridge (`spotlight.jxa`) calling CoreServices `_MDCopyExclusionList` / `_MDSetExclusion` at run time with canonical path resolution, leaf-symlink refusal, readback verification, and `exit 3` fallback when unavailable or sandboxed. Used by `perf.sh` and `scripts/spotlight.sh` (`tuidev spotlight`) |
| `disk.sh` | The disk audit (`tuidev disk`): `disk_collect [--quick]` (caches, stores, runtimes, container storage, transcripts, build trees and worktrees, one `du -sk` each, progress on stderr), `disk_report`, `disk_explain ID`, `disk_json`, `disk_findings` and `disk_handoff` (`--agent`), `disk_apply [CONFIRM_FN]` and `disk_pick` (plan, then one question per command through `fix.sh`; `_disk_class` gives each item its tier. SAFE is a tool's own cache command from `_disk_allowed`. CONFIRM is `fnm uninstall`, `uv python uninstall`, `_disk_allowed_heavy`'s commands and `rm -rf` of named caches, an idle repo's ignored build folders (`_disk_build_risk`), fnm's dead links and `git worktree remove` of a clean worktree (`_disk_wt_risk`, `_disk_wt_hidden`): only after a yes typed at a terminal, never on `--yes`; everything else is NEVER; never a `yours` item, container prunes only for a local engine (`_disk_container_remote`); in-use and path checks in `_disk_busy` and `_disk_unsafe`; each run logged with `perf_log`). Reasons: [performance.md](performance.md#disk) |
| `disk_fixture.sh` | The throwaway machine (HOME, stub tools, repos and worktrees) that `test_disk.sh`, `test_disk_fix.sh` and `test_disk_safety.sh` (what a CONFIRM cleanup must never lose: unignored build folders, worktrees with hidden edits, folders a process works in, `--yes` and the typed yes) source; never run on its own |
| `brew.sh` | `brew_install_formulae` / `brew_install_casks` (and the singular forms), `brew_has_formula` / `brew_has_cask`, `brew_update_once`, and the cask lookups `tuidev_cask_app` (the `.app` a cask installs), `tuidev_cask_find_app` (an existing bundle in `/Applications` or `~/Applications`, so an app you installed yourself is kept) and `tuidev_cask_binary` (the command a cask also puts on `PATH`). Use it for casks and tap formulae. Everything else goes through `pkg_install` |
| `release.sh` | `release_install REPO TAG ASSET DEST`: one GitHub release asset, checked against the sha256 `digest` the release's API record lists (refused without one, or on a mismatch), into a temp file beside DEST and renamed over it. Never piped into a shell; DRY_RUN fetches nothing. `release_json` looks up a release with a token from `GH_TOKEN` or `GITHUB_TOKEN`, else `gh auth token --hostname github.com`, sent through curl's stdin config so it never appears in argv (`ps`), and tries once more without it only when curl reports HTTP 401 or 403 (a timeout, 5xx or 404 is not retried). On a failure `RELEASE_ERROR` holds the reason in one line, also printed as a warning unless `RELEASE_QUIET` is set (a caller that prints the reason in its own warning, as the herdr pack does, so it is said once). Under `TUIDEV_CONFIGS_ONLY=1` it downloads nothing, says so, sets `RELEASE_SKIPPED=true` and returns 0 |
| `reltree.sh` | `reltree_install REPO TAG ASSET NAME LINK:RELPATH...`: a release `.tar.gz` (via `release_install`, so sha256 checked) unpacked as the tree `~/.local/share/tuidev/NAME` (one top-level directory is stripped), swapped in whole (the old tree stays until the new one is in place) and linked into `~/.local/bin` (`?FILE` finds a binary whose path we have not seen). Records the tree and links as `tool`; `uninstall.sh` removes them in its tools step. Used by the hunk pack, and by the nvim pack on a Linux whose package is missing or too old; tested by `test_reltree.sh` |
| `herdr.sh` | Herdr's release binary (`herdr_ensure_direct`, `herdr_install_direct`, `herdr_asset`), which kind of install a machine has (`herdr_install_kind`: direct, brew, other, none), live upgrades (`herdr_self_update`; `herdr_handoff_blocker` for a server launchd or systemd supervises; `herdr_handoff_safe`, whether `tuidev check --fix` may run `herdr update --handoff`, and `herdr_verify_update`, the attestation check of a release that run installed; `herdr_stale_server_note` and `herdr_refresh_manifests` after an update; `herdr_systemd_update`, which installs the release binary and reloads each systemd unit whose `herdr-handoff` reload hands over), tuidev's agent detection overrides (`herdr_detection_sync`, checked with `herdr agent explain --file` against a scratch `XDG_CONFIG_HOME`), and the cutover hints the pack, the migration, `update.sh` and `health_check.sh` share |
| `herdr_core.sh` | herdr-core, the runtime under Herdr's phone app: `herdr_core_install_release` (the release manifest from `releases.herdr.dev` read with jq, the archive checked against its sha256, on macOS only `Herdr Core.app`, checked by `codesign` for Herdr's identity before anything in the archive runs and installed by its own `--hc-install-bundle` (no bundle, root, or a directory outside `$HOME`: refused), elsewhere copied in and renamed into place; https only, a temp dir a trap removes, `TUIDEV_HERDR_CORE_VERSION` pins one, DRY_RUN fetches nothing, nor does `TUIDEV_CONFIGS_ONLY=1` (`HERDR_CORE_SKIPPED`); `HERDR_CORE_INSTALL_ERROR` says why it failed), `herdr_core_install_kind` (tuidev, release, other, none), `herdr_core_self_update` (`herdr-core update`), and uninstall's `herdr_core_remove_tool` (never while `herdr_core_running_from` finds a core, one started by the bare name `herdr-core` or `hc` included). Used by the herdr-core pack, `update.sh --packages` and `uninstall.sh` |
| `fnm.sh` | The Node versions fnm manages: `fnm_bin` (before it is on `PATH`), `fnm_installed`, `fnm_default`, `fnm_newest FNM MAJOR`, `fnm_stale` (installed majors behind nodejs.org) and `fnm_superseded`; the fnm pack and `update.sh --packages` share them |
| `uv.sh` | uv and the Pythons it manages: `uv_install_kind` (brew, standalone, other, none), `uv_self_check`, `uv_python_managed`, `uv_python_stale` (installed minors with a newer patch); `update.sh --packages` uses them |
| `packs.sh` | `pack_script`, `pack_entrypoint`, `pack_run`, `pack_array NAME formulae\|casks\|jobs`, `pack_binaries`, `pack_check` (the health check's probe), `pack_call NAME FN` (one of the pack's functions, in a subshell: `tuidev check --fix`'s repairs), `TUIDEV_BUILTIN_PACKS` |
| `profile.sh` | `load_tuidev_profile`, `tuidev_profile_write`, `tuidev_profile_add_pack` / `tuidev_profile_remove_pack`, `tuidev_active_packs`, `tuidev_profile_missing_packs`, `tuidev_pack_summary` / `tuidev_profile_summary`, `tuidev_is_valid_pack`, `tuidev_is_excludable_pack` and `tuidev_is_excluded` (`--without NAME`, kept in the profile's `excluded_packs`), `tuidev_pack_tag` and `tuidev_pack_blurb` (the toggle wizard's tag and one-line text), `tuidev_is_valid_suggest_key` (`--suggest-key`: `right` or `tab`, kept in the profile's `suggest_key`), `TUIDEV_VALID_PACKS`, `TUIDEV_FULL_PACKS` |
| `config_write.sh` | `install_config DEST SRC --managed-block ID \| --adopt-existing \| --upgrade-shipped HASHFILE \| --overwrite`, `tuidev_is_shipped`, `write_managed_block`, `read_managed_block`, `remove_managed_block`, `tuidev_outside_copy_lines` / `remove_outside_copy` (a copy of a block's lines outside it, from an install before managed blocks: only that copy goes), `tuidev_file_read_only` (the one read-only test every block writer asks first: not writable, or the owner's write bit off, so it holds for root), `tuidev_backup` |
| `shell_clash.sh` | What in the user's own zsh startup files clashes with the `tuidev-zshrc` block: `tuidev_shell_probe SOURCE` (findings as tab-separated lines; the files are read with `awk`, never sourced or run, and the names the block defines are read from SOURCE, the shipped `.zshrc`), `tuidev_shell_report install\|check SOURCE` (the list for a person; who wins is `_tuidev_shell_say`), `tuidev_zsh_dir` (`ZDOTDIR`, from the environment unless an editor terminal left a temporary one, else a plain line in `~/.zshenv`), `tuidev_shell_install SOURCE WRITE_MODE` (install.sh's `~/.zshrc` step: the report, then the block, or the line to add where the file must not be written) and `tuidev_shell_agent_merge` (`--agent-merge`: the prompt through `agent_handoff_write` and the commands through `agent_handoff_print`, nothing started). Classes and resolutions: [profiles.md](profiles.md#an-existing-zshrc) |
| `manifest.sh` | `tuidev_manifest_record KIND VALUE`, `tuidev_manifest_has`, `tuidev_manifest_values`, `tuidev_manifest_drop KIND VALUE` (a record whose file is gone: `tuidev check --fix`), `tuidev_manifest_record_login_shell PREVIOUS NEW` (the `shell` record: the login shell from before install.sh's `chsh`, kept once, for the command uninstall prints) |
| `migrate.sh` | The migration runner, including the baseline and pending lists |
| `lock.sh` | `tuidev_update_lock` / `tuidev_update_unlock`: one install or update at a time (`$TUIDEV_STATE_DIR/update.lock`, holding its holder's pid and start time; a gone holder's is taken over; kept across `update.sh`'s exec hand-over), and `tuidev_excl` (a file made with noclobber, never `mkdir`), bin/tuidev's `_tuidev_excl`'s twin |
| `completions.sh` | The zsh completion dirs compaudit calls insecure (compinit skips them): `completions_audit` (zsh's fpath plus the Homebrew dirs the shipped `.zshrc` adds; absolute paths only), `completions_plan` (the command that clears them: `chmod go-w` for yours, `sudo chmod go-w` for root's; another user's, `/`, `$HOME` and sticky dirs get none, ever), `completions_notes` (another user's paths with their owner, and the paths no command clears, with why), `completions_repair [--no-sudo]` (sudo only as `sudo -n` or with a terminal to ask on, else the command is named; a repair that changed something removes the `.zshrc`'s completion dump), `completions_install_step`; install.sh, `tuidev check --fix` (never sudo) and `scripts/fix_completions.sh` share them |
| `container.sh` | `tuidev_container_runtime` (Apple `container` → podman → docker) and up/down/build/run shims |

Rules of thumb: never call `brew install` or `apt-get` directly in a pack; never `echo` raw status (use `print_*` so `NO_COLOR` and `TUIDEV_NO_COLOR` work); wrap every mutation in `run_cmd` so `--dry-run` previews it.

## The pack contract

A pack is one file. The five built-in packs are `scripts/install/<name>.sh`, and optional packs are `scripts/install/packs/<name>.sh`. A pack must:

1. Start with `#!/bin/bash` and `set -eo pipefail`, resolve `SCRIPT_DIR`, and source the libs it uses.
2. Declare its packages as `<PACK>_FORMULAE=(...)` and `<PACK>_CASKS=(...)`, where the prefix is the pack name in upper snake case (`sandbox-container` → `SANDBOX_CONTAINER_FORMULAE`). These are the only names `pack_array` reads, which is how `update.sh --packages`, `health_check.sh` and `uninstall.sh` discover a pack's packages without running it. A pack that installs with Homebrew but declares no array silently drops out of updates. A formula Homebrew builds for macOS only (terminal-notifier) goes in the same array, with no `if` around it: `_pkg_macos_only` in `pkg.sh` names it, and `pkg_install` skips it on Linux. Tools installed another way (cargo, an official installer the user runs) have no array.
3. Define exactly one entrypoint, `<pack>_install`, with hyphens turned into underscores. `pack_run` sources the file into the installer's shell and calls it, so the file itself may only define functions and arrays.
4. Warn and continue on failure (`pkg_install ... || print_warning "... (continuing)"`) rather than exit. When the human must do something afterwards, also call `print_todo "imperative line with the exact command"`, only for a step this run reached: install.sh lists them at the end.
5. End with `if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then <pack>_install "$@"; fi`, so the file also runs on its own.

A pack may also define `<pack>_check`, the health check's probe: read-only, quiet and cheap (file tests and `command -v`, no network, no sudo, nothing that starts a service), and true where its platform gives it nothing to do. Define one when its declared packages don't say whether it is in place (cooling's daemon, release-age's settings, herdr-core's job); `test_contract.sh` fails for a pack with neither.

A pack that keeps something running declares it in `<PACK>_JOBS`, one `"KIND NAME [FN]"` each: `launchd LABEL` (a LaunchAgent, loaded), `launchd-system LABEL` (a LaunchDaemon), `systemd UNIT` (a user unit, enabled and active), `systemd-enabled UNIT` (enabled; its process may end by choice), `systemd-file UNIT` (a timer's service: only its file is looked for), and FN, the pack's own function that writes and starts it again. `tuidev check` asks launchd or systemd about each job of an active pack (`pack_array NAME jobs`), and `tuidev check --fix` runs FN through `pack_call` for one that is not running. `<pack>_check` stays a quiet yes or no about files; whether something runs is the jobs' row ([updating.md](updating.md#checking-the-install-tuidev-check)).

To add an optional pack, create the file, add its name to `TUIDEV_VALID_PACKS` in `scripts/lib/profile.sh`, and document it in [profiles.md](profiles.md). Install, update, uninstall and `test_contract.sh` all find it from there, and `install.sh` needs no edit. `tuidev check` probes each pack the profile lists with `pack_check`: the pack's own `<pack>_check`, else the commands its formulae put on `PATH` and, on macOS, the apps its casks install.

```bash
#!/bin/bash
# Optional pack: foo — installs the foo TUI.
set -eo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/../../lib/ui.sh"
. "$SCRIPT_DIR/../../lib/pkg.sh"

FOO_FORMULAE=(foo)   # read by pack_array: update, health check, uninstall

foo_install() {
    print_header "Pack: foo"
    pkg_install "${FOO_FORMULAE[@]}" || print_warning "foo not installed (continuing)"
    print_success "foo pack complete"
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then foo_install "$@"; fi
```

## Writing into `$HOME`

`install_config` has four modes, and a modifier for the third:

- `--managed-block ID` writes a fenced region and leaves everything outside it alone. Re-running rewrites only the block, and `update.sh --configs` re-applies it when it drifts. Use this for any file where `#` starts a comment, and for Markdown, where the markers are HTML comments because a `#` line would be a heading the agent reads. A block write follows a symlink to the real file, writes next to it, keeps its mode, and backs the file up before changing it. If the begin and end markers don't pair up exactly once and in order, nothing is written: the lib warns, names the file and returns non-zero, so call it with `|| true` where one bad file must not stop the rest. The same holds for a read-only file (`tuidev_file_read_only`), whether the block would be added, refreshed or removed: a rename replaces a read-only file all the same, so every writer asks first.
  ```
  # >>> tuidev managed (tuidev-zshrc) >>>
  …repo-owned content…
  # <<< tuidev managed (tuidev-zshrc) <<<
  ```
- `--adopt-existing` places the file only when it is absent. Use it for formats without `#` comments (JSON) and for files the user owns once they exist.
- `--upgrade-shipped HASHFILE` is `--adopt-existing`, except that a file byte-identical to any version tuidev shipped is backed up and replaced, so fixes reach existing installs. HASHFILE (`shipped.sha256` next to the source) lists `<basename without extension> <sha256>` for every version ever shipped. Use it for whole files the user may edit (Seatbelt profiles, Claude and Codex settings). When you change such a source, append its new hash; `test_contract.sh` fails until you do.
- `--upgrade-shipped HASHFILE --merge-json` (JSON only) goes further for a file the user edited: it three-way merges the base (the source last applied, kept at `$TUIDEV_STATE_DIR/shipped/<name>.json`; `{}` before the first merge, so only additions arrive), the user's file and the new source. Values the user never touched follow the source; the user's changes and deletions stay; arrays keep the user's entries, drop the ones the source removed and append its new ones; where both changed a value, the user's wins and the path is reported. The file is backed up before a write and left alone when nothing changes. Invalid JSON or a missing `jq` falls back to plain `--upgrade-shipped`. The jq program is `tuidev_json_merge3` in `config_write.sh`. Use it for `~/.claude/settings.json`, which users always edit.
- `--overwrite` replaces the file after taking a backup. Use it only for files tuidev fully owns (`sbx`, `notify.sh`, the `shell.d` fragments).

Backups go to `$TUIDEV_STATE_DIR/backups/`, and only the most recent copies of each file are kept. Everything placed is recorded in the manifest, so `uninstall.sh` can remove exactly that and nothing else.

## Migrations

Deleting or renaming something the installer used to place needs a migration. Removing it from the repo never cleans up the copy already in a user's `$HOME`. A migration is `scripts/migrations/YYYYMMDDHHMM_slug.sh`, runs at most once per machine, and has to be safe to re-run by hand. The contract is in [scripts/migrations/README.md](../scripts/migrations/README.md), and how migrations run is in [updating.md](updating.md#migrations).

## Shell rules

- **bash 3.2.** macOS ships bash 3.2, so every script, including `update.sh`, must run under it: no associative arrays, `mapfile`, `${var,,}` or `declare -n`. CI runs the lib tests and a desktop dry-run under `/bin/bash` on macOS.
- **`.zshrc` is zsh.** Validate it with `zsh -n`, never `bash -n`.
- **shellcheck-clean.** Quote variables, prefer `[[ ]]`, declare `local`.
- **`$HOME`, never a literal home path.** CI rejects `/Users/<name>/`, `/home/<name>/` and `user@host.local` forms. Placeholders such as `/Users/NAME` are fine.
- **Nothing personal.** Hosts, IPs, usernames and hardware go in gitignored `*.local` files or `.local/`. See [CONTRIBUTING.md](../CONTRIBUTING.md#personal-vs-published).
- **No third-party `curl | sh`.** When a package manager can't supply a tool, print the official command and let the user run it. tuidev's own `get.sh` is the exception users pipe: standalone, bash 3.2, no libs, and every refusal it makes has a case in `test_get.sh`.

## Releasing

A release is a tag, its notes and three assets that `get.sh` and `tuidev update` download from `releases/latest/download/`. Pushing the tag makes the rest:

```bash
# VERSION says X.Y.Z and CHANGELOG.md's newest section is "## [X.Y.Z]", committed on main
git tag vX.Y.Z && git push origin vX.Y.Z
```

`.github/workflows/release.yml` first runs all of CI (`ci.yml`) on the tagged commit, and stops if any job fails. Then `scripts/release.sh check` refuses a tag that is not on `main`, a `VERSION` that says another version, and a changelog whose newest section is another version or has no notes. `scripts/dist.sh --release` builds the assets, GitHub artifact attestations sign a build provenance for each of them (Sigstore, keyed to this workflow and commit), and `scripts/release.sh publish` creates the release with that changelog section as its notes. The steps are tested by `test_release.sh`; `test_contract.sh` keeps the asset names the same in the workflow, `release.sh`, `dist.sh` and `get.sh`.

A release that exists is never changed. To run it again for a tag, run it from that tag: `gh workflow run release.yml --ref vX.Y.Z -f tag=vX.Y.Z`. Add `-f attach_missing=true` to upload only the assets a release lacks, once the ones it has match the rebuild byte for byte; a draft left by a run cut short is then published. A run from a branch is refused, so the provenance always names the commit it built. Check a release with `gh attestation verify tuidev.tar.gz --repo spfr/tuidev --signer-workflow spfr/tuidev/.github/workflows/release.yml` (the same for its other two assets).

If the workflow cannot run, the same bytes can be released by hand, without the provenance:

```bash
make dist                  # dist/tuidev.tar.gz, dist/tuidev.tar.gz.sha256, dist/get.sh; refused unless the tree is clean
scripts/release.sh notes vX.Y.Z > "$TMPDIR/notes.md"
gh release create vX.Y.Z dist/tuidev.tar.gz dist/tuidev.tar.gz.sha256 dist/get.sh --verify-tag --notes-file "$TMPDIR/notes.md"
```

The asset names carry no version, so the one-line install never changes. The archive is `git archive` of the last commit under `tuidev-X.Y.Z/`, without `docs/assets` and `.github`: committed files only, with no owner names or extended attributes from the machine that built it, and the same bytes for the same commit. Attach assets once and do not replace them: installs check the download against the sha256 beside it, not against the tag. A release without the assets breaks `tuidev update` for everyone installed through `get.sh` until they are attached, and so does a `VERSION` that was not bumped: `test_contract.sh` keeps `VERSION` at or ahead of the changelog's newest section.

## Verification

Run these locally, in this order. `make ci-test` runs the first five.

```bash
make lint              # shellcheck -x over every shell file (the list lives in the Makefile)
make validate-configs  # JSON, TOML, Lua, zsh/sh syntax (CI adds --strict)
make check-links       # every relative link in every tracked .md resolves
make check-paths       # no hardcoded user paths or personal hosts
make test-lib          # every scripts/lib/test_*.sh harness, in parallel (scripts/test_lib.sh)
make test-core         # core-tagged tests against this machine
make container-test    # core-tagged tests in an Alpine container (tests scripts and configs, not the installer)
```

CI (`.github/workflows/ci.yml`, with actions pinned to a SHA and updated by Dependabot) runs these jobs:

- **checks**: shellcheck (`make lint`), `validate_configs.sh --strict`, `check_paths.sh`, required files and `check_links.sh`
- **macOS**: Seatbelt profiles parse, the `sbx` smoke test, the lib tests under bash 3.2, and `desktop` and `full` dry-runs
- **unit tests**: the `scripts/lib` harnesses, the agents views under mawk, and `minimal` and `remote` dry-runs
- **docker core-tag test**
- **summary**, which fails if any job failed

## Screenshots

The README's images in `docs/assets/` and the social preview card (`social-preview.png`, 1280×640, uploaded by hand in the repo's Settings › Social preview) are regenerated, never edited by hand:

- the terminal shots (`tour.gif`, `herdr.gif` and `herdr.png`, `cleanup.gif`, `cli.gif`, `shell.png`, `agents.png`, `sbx.png`, the card) from [VHS](https://github.com/charmbracelet/vhs) tapes in `docs/assets/tapes/`;
- the menu-bar picture (`menu-light.webp`, `menu-dark.webp`, `menu.gif`) by `scripts/render_menu.sh`, which draws the SwiftBar plugin's real output as a macOS menu and captures it with headless Chrome;
- the captioned clips in `clips/` (`make screenshots TAPES=clips`), from the `clip-*` tapes, the menu's frames and the remote screencast ([The clips](assets/tapes/README.md#the-clips)).

Re-render them whenever a change alters what they show, such as `agents` output or its verdicts, the menu plugin, `sbx` messages, the shipped zsh, the prompt or the palette:

```bash
brew install vhs                 # once; it brings ttyd and ffmpeg
make screenshots                 # every tape, then the menu (scripts/screenshots.sh)
make screenshots TAPES=sbx       # just one; TAPES=menu for the menu picture
```

The tapes run against made-up data, so nothing from your machine reaches an image ([how](assets/tapes/README.md#the-demo-environment)). Look at every image before you commit it (for a GIF, pull frames out with `ffmpeg -ss SECONDS -i docs/assets/tour.gif -frames:v 1 frame.png`), and keep each still under about 500 KB and each GIF under 2 MB (with `gifsicle` installed, the script optimizes them). End a tape with a `Sleep` after its last `Screenshot`: VHS can drop one that is the final command, and the script fails when a tape's file is missing. `make screenshots` runs on macOS only: the `sbx` shot needs Seatbelt, and the demo is only checked there. The Herdr tape also needs Apple's `container` CLI (without it, the tape is skipped), and the menu needs Chrome or Chromium and Swift. If VHS fails, the script prints the end of its log. VHS listens on a local port, so it fails inside a sandbox that doesn't allow binding one, such as Claude Code's native sandbox unless `sandbox.network.allowLocalBinding` is on; run `make screenshots` outside it. The fixtures, the demo wrappers, the Herdr fleet and the menu renderer are in [docs/assets/tapes/README.md](assets/tapes/README.md).
