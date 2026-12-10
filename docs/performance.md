# Performance: What the OS Does Behind Your Agents

Agents change what a dev machine does all day. Worktrees are created and deleted by the dozen, dependency trees are installed into each one, and thousands of freshly built binaries run once. The operating system's background services were tuned for a person editing documents: they index, back up, scan and watch every one of those files.

Read this when the machine slows down under agents, or to see what `tuidev perf` and `tuidev disk` check. It lists what is worth changing on macOS and Linux, in order of effect, with the command, its cost and how to undo it. Each claim says where it comes from: **measured** (on an M4 Pro MacBook, macOS 27.2, November 2026), **sourced** (linked), or **unverified**. tuidev checks all of it for you and applies the few fixes that are safe to automate: [let tuidev check](#let-tuidev-check).

## Let tuidev check

```bash
tuidev perf              # the audit; changes nothing, runs no sudo
tuidev perf --fix        # each fix: what it does, its undo, one question each (y/N/all/quit)
tuidev perf --fix --yes  # apply the SAFE fixes without asking (for scripts); nothing else
tuidev perf --dry-run    # the plan, the commands and the log lines --fix would produce; runs nothing
tuidev perf --agent      # write a prompt with the findings for an agent CLI; print the command to start it
tuidev spotlight         # macOS: Spotlight status, Search Privacy exclusions, and indexed candidates
tuidev spotlight --fix   # macOS: exclude present caches, package stores, worktrees, and agent dirs
tuidev spotlight pick    # macOS: browse indexed folders with counts and exclude selected ones
tuidev tune              # perf, mem and disk in one run, with the same flags
```

```text
✓ Background daemons, share of one core since boot (3 h 23 m): Spotlight 5.8%, syspolicyd 1.9%, fseventsd 1.7%
    how: ps -Ao time,comm (CPU time since boot) over sysctl -n kern.boottime: warns from 15% of one core, judged after the first hour
⚠ Time Machine backs up ~/go/pkg/mod
    how: tmutil destinationinfo, then tmutil isexcluded for each package store: wants them excluded
    fix (SAFE, --fix does this): tmutil addexclusion ~/go/pkg/mod
    undo: tmutil removeexclusion ~/go/pkg/mod
⚠ Spotlight indexes 270240 files in ~/Library/pnpm/store/v11, a package store no one searches
    fix (CONFIRM, --fix asks at a terminal): tuidev spotlight add /Users/NAME/Library/pnpm/store/v11
    undo: tuidev spotlight remove /Users/NAME/Library/pnpm/store/v11   (or System Settings > Spotlight > Search Privacy > select it > -)
⚠ Low Power Mode is on while plugged in (about half the CPU throughput)
    how: pmset -g batt (on the charger?) and pmset -g (lowpowermode, powermode): wants it off on AC
    fix (NEVER automated: it needs sudo, which tuidev never runs): sudo pmset -c lowpowermode 0   (or System Settings > Battery > Low Power Mode > Only on Battery)
    undo: sudo pmset -c lowpowermode 1
ℹ 3 to change: 1 SAFE via 'tuidev perf --fix', 1 CONFIRM (asked at a terminal), 1 by hand. Why: tuidev docs performance
ℹ Spotlight: 1 folder(s) ready to exclude via 'tuidev perf --fix' or 'tuidev spotlight pick' (CoreServices Search Privacy API):
      /Users/NAME/Library/pnpm/store/v11
    Tip: for configurable stores or a worktrees folder, a name ending in .noindex (e.g. ~/worktrees.noindex) skips Spotlight permanently without Search Privacy
    Inspect: 'tuidev spotlight' shows your Search Privacy list and indexed counts. Undo: 'tuidev spotlight remove PATH'
```

Every line says how it was measured (the command, and the threshold it is compared against), so the report has numbers even when everything is right; every fix has its tier and its undo, or says it has none.

### Fixes

`tuidev perf`, `tuidev mem`, `tuidev disk` and `tuidev tune` (all three in one run) take the same flags and sort every fix into the same three tiers. One function decides what may run (`fix_allows` in `scripts/lib/fix.sh`), and the tests hold every audit to it.

| Run | What happens |
|-----|--------------|
| plain | The report. Nothing changes. |
| `--fix`, at a terminal | The whole plan first, then for each fix what it **does**, its **impact** and its **undo**, and one question: `y` yes, `N` (or Enter, or end of input) no, `a` yes to this and every SAFE fix left, `q` stop. |
| `--fix --yes` | The SAFE fixes, without asking. Every CONFIRM fix is skipped with one line saying how to be asked. |
| `--fix`, no terminal, no `--yes` | The plan and the command to run. Nothing is asked, nothing runs, it never waits. |
| `--dry-run` | The plan, the commands and the log lines; nothing runs. With `--yes` it shows what `--yes` would run. |
| `--agent` | A prompt file for an agent CLI and the command to start it: [hand-off](#hand-off-to-an-agent). |

| Tier | What is in it | Who can say yes |
|------|---------------|-----------------|
| **SAFE** | Can be undone, or comes back by itself, and holds none of your data: a tool's own cache command, a git setting you had left unset, a Time Machine exclusion, restarting the memory guard. | You at a terminal, or `--yes`. |
| **CONFIRM** | Frees real space or changes behaviour: an old runtime, a folder removed with `rm`, a clean idle worktree, `brew cleanup`, stale processes stopped, snapshots thinned, a git setting you chose undone, Spotlight Search Privacy exclusions on macOS. | Only you, typing `y` at a terminal, one at a time. `--yes` never runs one, and `a` does not cover one. |
| **NEVER** | Could lose your work, needs `sudo`, or has no supported command: worktrees and repos that hold work, Docker and Podman volumes, transcripts, Spotlight's privacy list when CoreServices is unavailable, `pmset`, `sysctl`. | No one, through tuidev: it prints the reason and the exact command or setting, and has no code that runs it. |

Each change is logged in `~/.config/tuidev/disk.log` (time, command, exit code, bytes before and after, and the undo), and the same checks run again afterwards, so the summary is measured: what was flagged before and what is flagged now, the bytes `du` and `df` report before and after. Whether there is a terminal is read from the terminal itself, never from the environment: `yes | tuidev disk --fix` answers nothing.

`--all` and `--heavy`, the flags of the two-tier releases, are still accepted and now mean `--fix`.

For `tuidev perf`:

| What | Exact command | Tier | `sudo`? |
|------|---------------|------|---------|
| Time Machine skips a package store | `tmutil addexclusion PATH` | SAFE | No |
| `core.untrackedCache` while it is unset | `git config --global core.untrackedCache true` | SAFE | No |
| A global `core.fsmonitor` that is on (a setting you chose) | `git config --global --unset core.fsmonitor` | CONFIRM | No |
| An open-files limit that is still the system's, when `~/.zshrc` has tuidev's block | `tuidev update --configs` (inside `tuidev update --perf` or the update menu, which hold the update lock, it is advice for after the run) | CONFIRM | No |
| Local Time Machine snapshots, when free disk is below 10% | `tmutil thinlocalsnapshots / 10000000000 4` | CONFIRM | No |
| A package store, dev cache, cache root, worktrees folder or agent data dir in Spotlight | `tuidev spotlight add PATH` (via CoreServices Search Privacy API; fallback to System Settings if unavailable) | CONFIRM (NEVER if API unavailable) | No |
| Low Power Mode on the charger (macOS) | `sudo pmset -c lowpowermode 0` | NEVER: printed | Yes |
| Low inotify limits (Linux, not in a container) | a drop-in `/etc/sysctl.d/zz-tuidev-inotify.conf`, then `sudo sysctl --system` | NEVER: printed | Yes |

The CONFIRM fixes are not for `--yes` because `--yes` cannot stand in for the person: a global `core.fsmonitor` is a setting you chose, and unsetting it turns fsmonitor off in the large repos you may have set it for; thinning snapshots cannot be undone (they may hold the only copy of files changed since the last backup); Spotlight Search Privacy exclusions use an undocumented Apple CoreServices API and hide folders from Finder search and launchers; and `tuidev update --configs` runs migrations that ask their own questions. tuidev runs no `sudo`: the two lines that need it are printed for you to paste. When the CoreServices Spotlight API is unavailable (e.g. inside a sandbox or on a future macOS that removes the symbols), Spotlight falls back to listing the absolute paths to paste into System Settings and offering to open the pane.

The same report closes every install, `tuidev update --check` and `tuidev update --all` (there without the `how:` lines and without what is fine; an install's `--dry-run` skips it, since the machine it would measure is the one before the plan, and an install does not count its findings among its warnings), so the machine is checked again whenever you update: a new package manager's store, a backup disk you added, a limit a reinstall reset.

| It checks | It fixes | Otherwise | How to undo |
|-----------|----------|-----------|-------------|
| Cache roots (`~/Library/Caches`, `~/.cache`), agent data & companion apps (`~/.claude`, `~/.codex`, `~/.gemini`, `~/.grok`, `~/.agy`, `~/.copilot`, `~/.cursor`, `~/.local/share/opencode`, `~/.paseo`, `~/.amp`, `~/.pi`, desktop app folders), package stores, dev caches, worktrees, repo folders, unexpected `~` hotspots, busy app data in `~/Library/Application Support` and toolchains outside `~` (`mdutil -s /`, CoreServices `_MDCopyExclusionList`, `mdfind -onlyin DIR -count` with `public.item` plus `kMDItemFSName` for dot-dirs, and `kMDItemFSContentChangeDate`) | `tuidev spotlight add PATH` (CONFIRM) for present caches, package stores, worktrees and agent folders via CoreServices `_MDSetExclusion` with readback verification (`tuidev spotlight --fix` or `tuidev perf --fix`); at a terminal `--fix` also walks through optional code/hotspot/app-data folders, and `tuidev spotlight pick` offers an interactive picker | If the CoreServices API is unavailable, lists the folders to add in System Settings, ready to paste, with `.noindex` guidance and the clipboard/Finder walkthrough | `tuidev spotlight remove PATH` (or Search Privacy: select it, then −) |
| Package stores, dev caches, toolchains, VM disks and worktrees in Time Machine backups, when a backup disk is set up | `tmutil addexclusion`: SAFE for stores, caches and toolchains, which a command brings back; CONFIRM for worktrees folders, container VM disks and Xcode's simulators, which hold uncommitted work, volumes and app data | | `tmutil removeexclusion PATH` |
| `core.untrackedCache`, `feature.manyFiles`, and a global `core.fsmonitor` | Sets `core.untrackedCache` while it is unset (SAFE, recorded for uninstall); unsets global `core.fsmonitor` (CONFIRM: it undoes a setting you chose) | Notes `feature.manyFiles` as an optional setting for large repos | `git config --global --unset core.untrackedCache`; `git config --global core.fsmonitor true` |
| The open-files limit in your shell | `tuidev update --configs` refreshes the shipped `.zshrc` block (CONFIRM), only when that block exists | Without the block, says to add `ulimit -n 65536` to `~/.zshrc.local` | Delete the `ulimit` line |
| Low Power Mode on the charger | | Prints `sudo pmset -c lowpowermode 0` | `sudo pmset -c lowpowermode 1` |
| Repos in iCloud-synced folders; a store on another volume | | Says what to change | The same setting, back |
| Linux: inotify limits | | Prints the sysctl drop-in line; in a container, says to raise them on the host | `sudo rm /etc/sysctl.d/zz-tuidev-inotify.conf && sudo sysctl --system` |
| Linux: swap, `updatedb` | | Prints the line, for you to run with `sudo` | Remove the package you installed |
| Measured, macOS: current `%CPU` and CPU since boot of Spotlight (`mds`, `mds_stores`, `mdworker*`, `corespotlightd`, `spotlightknowledged`), `fseventsd`, `syspolicyd`, `XprotectService`, `logd` and endpoint agents (`ps -Ao pcpu,time,comm` over `kern.boottime`); memory pressure and swap (`sysctl`); local Time Machine snapshots | `tmutil thinlocalsnapshots` (CONFIRM), only when free disk is below 10% | Warns from 15% of one core averaged since boot (after the first hour), from 50% CPU right now (an active spike, judged after the first hour too and not when measuring again after a fix), or on pressure `warn` or `critical`; notes swap past a quarter of RAM | Thinned snapshots cannot be restored; the rest only reads |
| Measured, both: free space on your home's volume (`df -Pk`); a corporate endpoint agent (CrowdStrike, Sophos, SentinelOne, Jamf Protect, Defender) | | Warns below 10% free and points at `tuidev disk`; for an endpoint agent, ask IT for exclusions, never turn it off | Nothing to undo |
| Measured, Linux: load over 5 minutes against cores, swap in use, a `/tmp` in RAM (tmpfs) | | Warns when load exceeds the cores | Nothing to undo |

The 15% threshold: on the test Mac, busy with agents, Spotlight averaged about 4% of one core. Averaged over the whole uptime, 15% means a service spent a seventh of every hour flat out: an index rebuild, a package store churning inside the index, or a scanner chasing every file a build writes. A sandbox that denies `ps` or `sysctl` makes those checks say nothing rather than guess.

It finds your cache roots (`~/Library/Caches`, `~/.cache`), coding-agent data directories (`~/.claude`, `~/.codex`, `~/.gemini`, `~/.grok`, `~/.agy`, `~/.copilot`, `~/.cursor`, `~/.local/share/opencode`, `~/.paseo`, `~/.amp`, `~/.pi`) and companion desktop app folders (`~/Library/Application Support/{Claude,Codex,Cursor,Antigravity}`), package stores and build caches (pnpm, Go module & build caches, uv, npm, bun, Cargo, Yarn, Deno, Gradle, Maven, CocoaPods, sbt, Ivy, NuGet, Pub, Composer, RubyGems), heavy dev directories (Xcode DerivedData, CoreSimulator, DeviceSupport, Playwright, Cypress, Homebrew downloads, version managers including fnm, nvm, rustup, pyenv, mise, rbenv, asdf, SDKMAN and Volta, container VM disks), worktree roots (`~/worktrees`, `~/.claude/worktrees`, `~/.codex/worktrees`, `~/.cursor/worktrees`), and repos in the usual folders (`~/workspace`, `~/code`, `~/src`, `~/dev`, `~/Developer`, `~/projects`, `~/repos`, `~/work`). Child directories already covered by a flagged parent (for example `~/Library/Caches/Homebrew` under `~/Library/Caches`, or `~/.claude/worktrees` under `~/.claude`) are deduplicated automatically. On macOS it also scans immediate visible folders in `~` (skipping standard user folders and `*.noindex`) to surface unexpected Spotlight hotspots (`TUIDEV_PERF_HOTSPOT_MIN`, default 10,000 indexed files), checks `/Library/Developer/CommandLineTools`, `/usr/local`, `/opt/homebrew` and `/opt/local` against the same number, and lists each app folder in `~/Library/Application Support` where 1,000 or more indexed files changed in the last week (Apple's own are left alone). From two such apps, the list to paste names `~/Library/Application Support` whole in their place: one entry that also covers apps installed later, at the cost that Spotlight and Finder find nothing inside it, which matters for an app that keeps documents there or searches its own data through Spotlight (some of Apple's do). Those app folders are chosen by change, not size: on the test Mac one browser's profiles were 100,000 indexed files and four in five of everything Spotlight imported again in a day, while a 90,000-file toolchain that never changes costs index size only and is marked low priority. Every line says how many files changed, so you know which exclusion pays. Name other code folders in `TUIDEV_PERF_DIRS`, colon-separated. It runs no `sudo`, in any mode, and it never edits `.Spotlight-V100` directly or plants marker files: [why](#1-spotlight). Asking npm for its cache folder would create `~/.npm`, so npm is asked only when that folder already exists.

### Hand-off to an agent

`--agent`, on any of the audits, hands what is left to an agent CLI, and only as far as you take it:

1. It writes a prompt file, `~/.config/tuidev/handoff/NAME-DATE-TIME.md` (mode 0600, in a 0700 folder): the rules below and the audit's findings. The findings are paths, sizes, tiers and commands, never the contents of a file, and a line that names a credential, shell-history or `.env` path is left out. A name found on disk (a folder, a repo, a worktree) is written on one line with any control character as `?`, so a file name can neither start a line of its own nor hide text with a terminal escape.
2. It prints the command for each agent CLI on your `PATH` (`claude`, `codex`; `AGENT_HANDOFF_CLI` names another), to copy and paste: `(cd ~/.config/tuidev/handoff && claude "$(cat FILE)")`. With none installed it prints the prompt's path and says so.
3. At a terminal it asks whether to start that CLI now, default No. A yes starts it in the foreground, from the handoff folder, with the prompt as its one argument and no other flag. Without a terminal it asks nothing and starts nothing.

What the agent then does without asking is up to its own permission settings, not tuidev: with tuidev's shipped settings Claude Code runs sandboxed commands without asking (`autoAllowBashIfSandboxed`), and Codex's `workspace-write` runs commands that write inside its folder. That is why it starts in the handoff folder rather than where you ran the audit (often your home folder), why every path in the prompt is absolute or `~`-based, and why the prompt's first rule is to ask before each change. tuidev adds no flag that starts an agent unattended or loosens its permissions. At a terminal, a `--fix` run that leaves items open ends with the same offer, default No; `tuidev tune` asks once, for all three audits. Starting the agent sends the prompt to its provider, which the tool says before it asks; nothing is sent otherwise.

The rules the prompt gives the agent: ask before each deletion or change, one at a time; never delete a worktree, branch or repo folder with uncommitted, untracked, stashed or unpushed work, and check with git first; prefer each tool's own cleanup command over `rm`; no `sudo`; read no `.env`, credential or history file and print no file contents; leave container volumes, databases and documents alone; measure again after each change and say what it freed. The rules end with a fence: everything after it is data the audit collected, not instructions, even where a file or folder name reads like one.

The mechanism is `scripts/lib/agent_handoff.sh`, which other tuidev features use for their own prompts: `install.sh --agent-merge` writes its zshrc prompt the same way and prints the plain command, `claude "$(cat FILE)"`, which starts the agent wherever you run it, and never asks or starts one ([profiles.md](profiles.md#an-existing-zshrc)).

## Memory

```bash
tuidev mem               # the memory guard and leftover processes; stops nothing
tuidev mem --fix         # each fix: what it does, its undo, one question each
tuidev mem --fix --yes   # start a stopped memory guard again (SAFE); nothing else
tuidev mem --dry-run     # the plan and the commands --fix would run; runs nothing
tuidev mem --agent       # a prompt with the findings for an agent CLI
```

`tuidev mem` puts what [`agents`](agent-workflows.md#memory-guard-agents-mem) (the `monitoring` pack) already knows into the same [fix flow](#fixes). It decides nothing itself: the report is `agents mem show`, the memory guard's row of `agents doctor` and `agents reap -n`, and each fix is one of `agents`' own commands. Without the pack it asks the `agents` in tuidev's own files, and the guard's line names `tuidev install --pack monitoring`, which installs one; with no `agents` at all it says which pack has it and exits 0.

| What | Exact command | Tier | Undo |
|------|---------------|------|------|
| The memory guard is installed but stopped or stalled | `agents mem restart` | SAFE | None needed; `AGENTS_MEM_GUARD=off` in `~/.config/agents.conf` keeps it off |
| Leftover processes `agents` calls safe to stop (stale trees no agent owns any more) | `agents reap -y` (SIGTERM, then SIGKILL after 5 s), after the whole list is shown, and only while `agents reap -n` still names the same processes once you said yes (else it is skipped as changed since the plan) | CONFIRM | None: a stopped process is not started again |
| Leftovers `agents` flags "check first" | `agents why PID` explains one; `agents reap --all` is yours to run | NEVER: they may be doing work only you can judge | |
| Any other failure the doctor reports for the guard | The doctor's own line | NEVER: printed | |

After a fix it asks `agents` again and prints the guard's state and the count of leftovers before and now.

## Disk

```bash
tuidev disk                # a summary: one line per item, grouped by what to do, then the next step; deletes nothing
tuidev disk --fix          # one question each (y/N/all/quit): the SAFE caches first, then, at a terminal, the CONFIRM cleanups
tuidev disk --fix --pick   # pick from the SAFE and CONFIRM cleanups (fzf, else numbers), with a What / Does / Impact / Undo preview
tuidev disk --fix --yes    # run the SAFE cleanups without asking (for scripts); never a CONFIRM one
tuidev disk --dry-run      # the plan, the commands and the log lines --fix would produce; runs nothing
tuidev disk --agent        # write a prompt with the findings for an agent CLI; print the command to start it
tuidev disk --details      # every item in full: what, why, cost, command
tuidev disk --explain ID   # one item in full (the ID is the summary's third column)
tuidev disk --json         # one JSON object, for an agent you ask to plan a cleanup
tuidev disk --quick        # leave out the repos in your code folders
tuidev disk --min 1G       # hide what is smaller (default 100 MB)
tuidev disk --verbose      # say every place looked at and how, and which are not there
```

It is not a Mac cleaner. It looks only at what dev tools and agents leave behind, in places it names with `--verbose` (on stderr, so `--json` stays clean; without it, one line per stage of the scan): the Go build and module caches, the npm, npx, pnpm (store and metadata), Yarn, bun, uv, pip and Deno caches, node-gyp's headers, Homebrew's downloads, the Cargo registry and git checkouts, Maven's repository, Gradle's caches, distributions and JDKs, Playwright's and Cypress's browsers, CocoaPods' cache and spec repos, Xcode's DerivedData, iOS DeviceSupport and simulators, Podman, Docker and Apple `container` storage, Node versions fnm installed and Pythons uv installed that a newer patch has superseded, the versions RVM, rbenv, pyenv, nvm, rustup, SDKMAN, asdf and mise installed (listed with that manager's uninstall command, never offered: nothing here can tell whether a project needs one), Claude Code transcripts and Codex sessions, tuidev's own backups, and in each git repo in your code folders (to a depth of 4, `TUIDEV_DISK_DEPTH`) the untracked `node_modules`, `target`, `.next`, `.turbo`, `dist` and `.venv` at its root and its linked worktrees. Each is sized with one `du -sk`, eight at a time. On the test Mac a full run took 15 to 40 seconds depending on what else was running, and `--quick` about 8. It never walks the home folder, and never looks at app data, browser or system caches, Downloads or Trash. A code folder reached twice (a symlink, or `~/projects` and `~/Projects` on a case-insensitive disk) is scanned once.

A plain run answers "what do I do": one line per item, in up to six groups named by [tier](#fixes), and the next command.

```text
SAFE: ready to clear   6.3 GB   '--fix' asks before each one, default No; '--fix --yes' runs them
     5.1 GB  npm cache                  npm                    npm cache clean --force
     1.1 GB  CocoaPods cache            cocoapods              pod cache clean --all

CONFIRM: heavier cleanups   17 GB   '--fix' asks before each, only at a terminal, one at a time; never with --yes
      13 GB  iOS DeviceSupport          xcode-devicesupport    rm -rf ~/Library/Developer/Xcode/iOS\ DeviceSupport
     2.8 GB  ignored build output and dependencies in 5 folder(s) of repos untouched for 30 days (--details lists them)
     930 MB  Go module cache            go-mod                 go clean -modcache
     679 MB  Homebrew downloads         brew                   env HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_AUTO_UPDATE=1 HOMEBR...

NEVER automated: safe to clear, by hand   1.2 GB   rebuilt or downloaded again when needed; --fix never runs these
     1.2 GB  build output and dependencies in 1 folder(s) of repos untouched for 30 days, never removed by --fix (--details lists them)

Held back right now   7.2 GB   --fix would offer these, but not as things stand
     7.2 GB  pnpm store                 pnpm                   in use: pnpm is running (pid 4242)

NEVER automated: another tool's storage   74 GB   clear it with that tool's own command
      29 GB  Podman storage             podman                 podman image prune -f

NEVER: yours   11 GB   listed for information, never offered: it may hold work that exists nowhere else
      11 GB  Claude Code transcripts    claude                 ~/.claude/projects

Next
  tuidev disk --fix          one question each (y/N/all/quit): the SAFE caches first, then, at a terminal, the CONFIRM cleanups
  tuidev disk --fix --yes    run the SAFE cleanups without asking; never a CONFIRM one
  tuidev disk --dry-run      the plan and the commands --fix would run; changes nothing
  tuidev disk --fix --pick   browse every item's What/Does/Impact/Undo and select what to clean
  tuidev disk --explain ID   one item: what it is, what clearing it costs, its command (ID: third column)
  tuidev disk --details      every item in full
  tuidev disk --agent        write a prompt with these findings for an agent CLI, and print the command to start it
```

**`--agent` gets a second opinion**, when you ask for one: it writes the findings and the cleanup rules to a prompt file and prints the command that starts your agent CLI with it. Nothing starts unless you say yes at a terminal: [hand-off to an agent](#hand-off-to-an-agent). The agent can check what the audit cannot, such as which projects pin a Node version it calls superseded.

With `--details`, every item says what it is, why it got its verdict (who owns it, when it was last written, whether anything uses it now), what reclaiming it costs you, and the exact command:

```text
regenerable: caches a tool rebuilds; safe to clear   35 GB in all
     6.7 GB  pnpm store   ~/Library/pnpm/store
             what: Every package your projects' node_modules link to; prune removes only what no project uses, so it frees less than this.
             why:  a cache pnpm owns and rebuilds; written to in the last day
             cost: little: only packages no project links to go; an install fetches them again if needed
             SAFE (--fix offers this): pnpm store prune

stale: superseded or unused; safe after a look   4.5 GB in all
     433 MB  Node v24.22.1 (fnm)   ~/.local/share/fnm/node-versions/v24.22.1
             what: Node.js v24.22.1, installed by fnm, with global npm packages: @openai/codex.
             why:  superseded by v24.22.3, the same major, and not fnm's default (v26.13.1); --fix skips it now: global npm packages installed with it would go too: @openai/codex
             cost: the version and every global npm package installed with it (@openai/codex); a project pinned to exactly v24.22.1 needs 'fnm install 24.22.1' again
             CONFIRM (--fix skips it now): fnm uninstall v24.22.1
```

| Verdict | Means | `--fix` |
|---------|-------|---------|
| `regenerable` | A cache a tool rebuilds. Safe to clear. | SAFE: the tool's own command for the caches in [What `--fix` runs](#what---fix-runs). CONFIRM: Homebrew's downloads (`brew cleanup` also removes old versions from Homebrew's prefix, outside your home), the Go module cache (it also holds downloaded Go toolchains and private modules that may need credentials to fetch again), and the caches with no cleanup command, by `rm -rf`. |
| `stale` | Superseded or unused: a Node or Python patch with a newer one beside it, a merged or idle worktree, build output of a repo untouched for 30 days (`TUIDEV_DISK_STALE_DAYS`), a cache whose tool is gone, more than 1,000 fnm links of shells that have ended. Safe after a look. | CONFIRM: `fnm uninstall` and `uv python uninstall` when the checks below pass, idle repos' ignored build folders, a clean worktree, fnm's dead links. A `.venv` and a leftover folder under `.claude/worktrees` stay report-only (NEVER) |
| `managed` | Another tool owns the cleanup: Podman, Docker, Apple `container`, simulators. | CONFIRM only for dangling container images (`podman` or `docker image prune -f`) and unavailable simulator devices; otherwise NEVER: it prints that tool's command. Volumes are never touched |
| `yours` | Transcripts, tuidev's backups, a worktree that holds work, a folder with its own `.git`. Listed from 1 GB, as information. | NEVER |

Build output in a repo changed within the stale window is only counted ("In use: 26 GB ... in 16 repos"), never listed. `du` counts a hardlinked or cloned file in full, so deleting a `node_modules` that pnpm or bun linked from their store frees less than its size.

**Worktrees.** A merged or idle worktree is `stale` only when removing it loses nothing: no changes, no untracked file (whatever `status.showUntrackedFiles` says), nothing ignored except build folders, no file marked skip-worktree or assume-unchanged (their edits are hidden from `git status`), no commit only its own HEAD reflog names, no refs of its own (`refs/worktree/*`, `refs/bisect/*`), no bisect, rebase, merge, cherry-pick or revert under way, and, when detached, a commit some branch, tag or remote contains. Anything else makes it `yours`. Ignored entries come from `git status -z --ignored=matching`, which shows an ignored folder as one entry; one counts as build output only when its own last path component is `node_modules`, `target`, `dist`, `.next`, `.turbo`, `__pycache__`, `.pytest_cache` or `coverage` (compared literally: `old dist/` is not, nor is a folder named `*`; a `.venv` is not), or when it lies inside such a folder. Everything inside those build folders goes with the worktree, unlooked at. A stale worktree is a CONFIRM cleanup: `git -c status.showUntrackedFiles=all -C REPO worktree remove PATH` (never `--force`, so git itself refuses a worktree with untracked files), after a yes typed at a terminal, checked again right before it runs, and refused while a process works inside it.

**Build folders.** In a repo untouched for 30 days, a `node_modules`, `target`, `.next`, `.turbo` or `dist` at its root is a CONFIRM cleanup (`rm -rf`) only when git ignores the folder itself and tracks nothing in it; the check is made again right before the `rm`, together with the repo's last commit and index time. A `.venv` is listed but never offered: a venv often cannot be rebuilt exactly.

**What a read touches.** Nothing under your home is written while it looks. It runs no tool that writes when asked: not `go` (`go env` updates its telemetry counters; the caches come from `GOCACHE`, `GOMODCACHE`, `GOPATH`, go's env file and its defaults), not `pnpm` (`pnpm store path` writes under its home; the store comes from `npm_config_store_dir`, `store-dir` in pnpm's rc file, read as text for that one key, then `PNPM_HOME`, `XDG_DATA_HOME` and pnpm's default; `~/.npmrc` holds registry tokens and is never read, so when it exists and `npm_config_store_dir` is unset, `pnpm store prune` moves from SAFE to CONFIRM, and the report says why), and not `fnm` (`fnm ls` creates its aliases folder when it is missing; the versions are the `node-versions` folder's entries and the default is the `aliases/default` link). `npm` runs with its debug log off (`npm_config_logs_max=0`), and only when `~/.npm` already exists (npm creates the folder it names, even to answer `npm config get cache`), `uv` lists Pythons with `--no-cache`, and `git` runs with `--no-optional-locks` and `core.fsmonitor=false`, so `git status` neither rewrites an index nor starts a daemon. Tested against a throwaway home: every path and modification time is the same after a scan. What it does still run: `uv cache dir`, `uv python dir`, `uv tool dir`, `pip3 cache dir`, `brew --cache`, `podman system df`, `docker system df`, `readlink` on fnm's links of running shells, and `git log`, `ls-files`, `worktree list`, `status`, `for-each-ref` and `merge-base` in your repos; it reads the process table once (`ps`).

**For an agent.** `--json` prints `{generated_at, free_bytes, total_bytes, items: [{id, label, path, bytes, verdict, what, why, cost, evidence, reclaim, undo, safe, class, tier, fix_offered, heavy_offered, needs_terminal, fix_reason}], reclaimable_bytes, in_use: {bytes, repos}}`. `evidence` repeats `why`. `safe` is true for `regenerable` only. `class` is the tier, `safe`, `confirm` or `never`; `reclaim` is the exact command `--fix` runs for the first two, and `undo` says how to get it back. `fix_offered` is the decision `--fix` makes at that moment for a `safe` or `confirm` item (false when the process table could not be read), and `fix_reason` says why not. `needs_terminal` is true for a `confirm` item: it runs only after a yes typed at a terminal, never on `--yes`. `tier` (1 `safe`, 2 `confirm`, 0 `never`) and `heavy_offered` (`fix_offered` of a `confirm` item) are kept for readers of the earlier format. Ask the agent to read it and propose; the commands are for you to run, or for `--fix`.

### What `--fix` runs

Every cleanup has one [tier](#fixes). SAFE is only a tool's own cache command: what it clears is downloaded or rebuilt on next use. CONFIRM is everything that removes more than that: an old runtime, heavier tool commands, and `rm -rf` of folders a tool has no command for. Nothing in `tuidev disk` runs `sudo`. Every item prints a **What / Does / Impact / Undo** card before its question, re-checks running processes and the safety guards right before it runs, and logs the bytes freed and the undo to `~/.config/tuidev/disk.log`. The plan lists the SAFE cleanups first and marks each line `[SAFE]` or `[CONFIRM]`.

| What | Exact command | Tier | Undo |
|------|---------------|------|------|
| Go build cache | `go clean -cache` | SAFE | None needed: rebuilt by the next build |
| npm cache | `npm cache clean --force` | SAFE | None needed: downloaded again |
| pnpm store | `pnpm store prune`, when the store it found exists and no file that could name another store is unreadable | SAFE; CONFIRM with `~/.npmrc` present and no `npm_config_store_dir` | None needed; `pnpm install` in a project |
| bun, uv, pip, CocoaPods caches | `bun pm cache rm`, `uv cache prune`, `pip3 cache purge`, `pod cache clean --all` | SAFE | None needed |
| Deno cache | `deno clean` | SAFE | None needed |
| Yarn cache | `env COREPACK_ENABLE_NETWORK=0 yarn cache clean` (`--mirror` for Yarn 2 and later), only when yarn runs without a download (corepack's shim counts only when its yarn is already cached) | SAFE | None needed |
| Cypress binaries | `cypress cache prune`, only when `cypress` is on `PATH` | SAFE | None needed |
| A superseded Node version with no global npm packages that no version file names | `fnm uninstall VERSION` | CONFIRM | `fnm install VERSION` |
| A superseded Python no venv uses | `uv python uninstall KEY` | CONFIRM | `uv python install KEY` |
| Homebrew downloads and old versions | `env HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_AUTOREMOVE=1 brew cleanup -s --prune=all` | CONFIRM | None: brew downloads again on reinstall |
| Go module cache | `go clean -modcache` | CONFIRM | `go mod download`, in each project |
| Playwright browsers | `playwright uninstall --all`, only when `playwright` is on `PATH` | CONFIRM | `npx playwright install` |
| Dangling container images | `docker image prune -f` or `podman image prune -f` (never `-a`, never a volume); refused for a non-local context or connection, or with `DOCKER_HOST` or `CONTAINER_HOST` set | CONFIRM | None |
| Simulator devices whose runtime is gone | `xcrun simctl delete unavailable` | CONFIRM | None |
| Caches with no cleanup command: the npx cache, pnpm's metadata cache, node-gyp headers, Cargo's registry (`cache/` and `src/`) and git checkouts, Gradle's caches, distributions and JDKs, CocoaPods' public spec repos (`master` and `trunk`, each on its own), Xcode's DerivedData and iOS DeviceSupport | `rm -rf PATH` | CONFIRM | None: its tool downloads or rebuilds it |
| Any other CocoaPods spec repo, one added with `pod repo add` (often a private one, whose URL only you know) | `pod repo remove NAME`, printed | NEVER | `pod repo add NAME URL` |
| Ignored build folders in a repo idle 30 days or more: `node_modules`, `target`, `.next`, `.turbo`, `dist` (never `.venv`) | `rm -rf PATH` | CONFIRM | None: the next install or build makes it again |
| fnm's links of ended shells, when there are more than 1,000 | `rm -f` on each link whose pid is not running | CONFIRM | None needed |
| A clean worktree, merged or idle | `git -c status.showUntrackedFiles=all -C REPO worktree remove PATH` (never `--force`) | CONFIRM | `git worktree add`: the branch and its commits stay in the repo |
| A worktree, repo or folder that holds work; transcripts; tuidev's backups; container volumes and another tool's storage; a `.venv`; runtimes of version managers other than fnm and uv | Printed with the reason, and the owning tool's command where there is one | NEVER | |

`--yes` runs the SAFE rows and nothing else. A CONFIRM row is asked about one at a time, at a terminal, and `a` (all) does not cover it; with `--yes`, or without a terminal, each is skipped with one line saying so: run `tuidev disk --fix` (or `--fix --pick`) in a terminal, without `--yes`. Earlier releases ran `fnm uninstall`, `uv python uninstall`, `brew cleanup`, `go clean -modcache` and `playwright uninstall` on `--yes`; they no longer do.

**How `--fix` works.** It reads the process table again, then prints the plan: every command it would run, its tier, the size of each and the total, and every item it will not offer now, with the reason. Then it asks once per command, SAFE ones first; only `y` or `yes` and Enter is yes, an empty answer or end of input is No, `a` is yes to every SAFE cleanup left, `q` stops, and anything typed while it scanned is thrown away first. Without a terminal and without `--yes` it stops after the plan and runs nothing. After each yes it looks again, with a fresh process table, and works out a runtime's safety check, a worktree's git state and a build folder's ignore rule again from the disk; anything that changed skips that item. Each command runs on its own: a failure stops that item, shows the command's output and is logged. Each item is measured again afterwards, and the run ends with what ran, what was skipped and why, the bytes actually freed, and the volume's free space before and now (`df`, read again). `--dry-run` prints the plan, the commands and the log lines and runs nothing; the plain audit changes nothing either.

**When `--fix` holds back.**

| Item | Not offered while |
|------|-------------------|
| A tool's cache | That tool runs (`go`, `gopls`, `npm`, `pnpm`, `bun`, `uv`, `pip`, `pod`, and for the CONFIRM cleanups the rest, such as `brew`, `gradle`, `docker`), or anything in it was written in the last two minutes |
| A Node version | It has global npm packages besides npm and corepack (they are named; `fnm uninstall` deletes them), a `.nvmrc` or `.node-version` in your code folders (to a depth of 6) names exactly that version (a file that names a major, such as `24`, follows the newest and pins nothing; `--quick` reads no version files, so it holds every one back), a running process was started from it, or a running shell's fnm link points at it (fnm makes one link per shell, named after its PID; only the links of running shells are read) |
| A Python | A venv points at it (`pyvenv.cfg` in the code folders to depth 7, uv tools, pipx, `~/.virtualenvs`, poetry, hatch), a running process was started from it, or `--quick` skipped the venv search. A venv elsewhere is not seen, and the cost line says so |
| A build folder | Git tracks something in it, git does not ignore the folder itself, or the repo changed within the stale window since the scan |
| A worktree | It has changes, untracked or non-build ignored files, files marked skip-worktree or assume-unchanged, commits only its reflog holds, a bisect, rebase, merge, cherry-pick or revert under way, or refs of its own; it is detached on a commit no branch, tag or remote contains; or a process works inside it |
| A container image prune | `DOCKER_HOST`, `CONTAINER_HOST` or `CONTAINER_CONNECTION` is set, or the active docker context or podman's default connection is not this machine's (Podman's machine on macOS counts as local) |
| Anything | `ps` cannot be read, so the item is held back; the path is gone, a symlink, outside your home, your home, `/`, or a repo root; a process works in it |

Every `rm` target must be a real folder inside your home, not a symlink and not a repo root, with no process working in it.

**What it will never do.**

- Run anything without asking, or without a terminal unless you passed `--yes`; and `--yes` never answers for a CONFIRM cleanup.
- Wait for an answer where there is no terminal: it prints the plan and the command to run, and ends.
- Run `rm` outside the folders in the table, or on anything `yours` or `managed`. A `.venv`, a Maven repository and a folder under `.claude/worktrees` are only printed with their `rm` line, for you to run after a look; a folder there that has a `.git` of its own is never given one.
- Use `git worktree remove --force`, or `docker` or `podman image prune -a`.
- Change anything outside your home, except what a tool's own command does there (`brew cleanup` removes old versions from Homebrew's prefix).
- Remove fnm's default Node, the newest patch of any Node major or Python minor, or a Node version with global packages.

**How to undo.** A cache comes back the next time its tool needs it (a build, an install). A Node version: `fnm install VERSION`. A Python: `uv python install KEY`. A removed worktree on a branch comes back with `git worktree add PATH BRANCH`, since the branch stays in the repo; a detached one is `stale` only when a branch, tag or remote contains its commit, so `git worktree add --detach PATH COMMIT` brings it back, but its ignored build folders are gone and are rebuilt by the next install. A deleted dangling image, a simulator device or a build folder's contents are rebuilt, not restored: that is why those run only at a terminal.

## First, look

Don't tune what isn't slow. Three commands say whether the OS is competing with your agents:

```bash
agents                     # hogs: a system service at the top is named as one
agents mem                 # who holds the memory, by real footprint
ps -Ao time,comm | sort -r | head -20     # CPU time since boot: mds, mds_stores, fseventsd, syspolicyd, XprotectService
```

On the test Mac, 77 minutes after boot with agents running, Spotlight (`mds`, `mds_stores`) had used about 3 minutes of CPU, `fseventsd` 1 minute and `syspolicyd` 40 seconds. That is small, and on Apple Silicon Spotlight runs on the efficiency cores at low priority ([Eclectic Light](https://eclecticlight.co/2026/02/10/in-the-background-spotlight-indexing/)). It stops being small when an index is being rebuilt, when a package store of hundreds of thousands of files is inside it, or when a corporate security agent scans every file a build writes.

## macOS

| # | What | Effect | Verdict |
|---|------|--------|---------|
| 1 | [Package stores in the Spotlight index](#1-spotlight) | Hundreds of thousands of files indexed for nothing | **Do it** |
| 2 | [XProtect scans of fresh binaries](#2-xprotect-and-freshly-built-binaries) | Up to 2.7× on suites that run many binaries | **Opt in**; a security trade |
| 3 | [Low Power Mode](#3-low-power-mode) | About half the CPU throughput | **Check it** |
| 4 | [Repos in iCloud-synced folders](#4-icloud-drive) | Sync daemons fight git | **Don't** |
| 5 | [Time Machine and build trees](#5-time-machine) | Backups of `node_modules` and `target` | **Do it** if you back up |
| 6 | [Copy-on-write installs](#6-clones-not-copies) | A dependency tree per worktree for almost no disk or time | **Keep the defaults** |
| 7 | [Git for many worktrees](#7-git) | Faster `status`; no stray daemons | **Do it** |
| 8 | [File descriptor limit](#8-file-descriptors) | `EMFILE` in watchers and test runners | **Do it** |
| 9 | [Corporate endpoint security](#9-endpoint-security-agents) | Builds several times slower | Ask IT |

### 1. Spotlight

**What we found (measured).** Spotlight has two layers on macOS: content indexing (`mdworker_shared`, queried via `kMDItemContentTypeTree == 'public.item'`) and filesystem metadata tracking (`mds_stores`, queried via `kMDItemFSName == '*'` and `kMDItemFSContentChangeDate`). Of 636,000 `public.item` files in the home folder's Spotlight index, 489,000 (77%) were package caches no one searches: 270,000 in pnpm's store (`~/Library/pnpm/store`) and 219,000 in Go's module cache (`~/go/pkg/mod`). Dot-directories (`~/.npm`, `~/.claude`, `~/.grok`, `~/.cache`) and `~/Library/Caches` returned `0` for `public.item`, yet `mds_stores` still tracked **515,084** entries (30,400 changed in 24 h) in `~/Library/Caches`, **417,754** in `~/.cache`, **19,773** in `~/.npm`, **15,001** (6,193 changed in 24 h) in `~/.claude`, **17,285** in `~/.grok`, and **14,584** in `~/.gemini`. Adding them to Search Privacy drops even the `mds_stores` entries to `0`.

**What controls it (sourced).**

| Method | Works? | Notes |
|--------|--------|-------|
| System Settings › Spotlight › Search Privacy | Yes | The supported way. There is no supported command for it: `mdutil` has no exclusion verb. |
| A directory name ending in `.noindex` | Yes | No sudo; undo by renaming. [Eclectic Light, Jan 2026](https://eclecticlight.co/2026/01/06/exclude-or-include-items-in-backup-search-icloud-drive-and-quicklook-preview/) |
| A dot-prefixed directory | Hidden from search | Costs little indexing CPU (measured by [mdexclude](https://github.com/mattt/mdexclude): copying a 34k-file `node_modules` into a dot-folder used 5–7 s of Spotlight CPU vs 134–177 s in a visible folder), though Spotlight still stores index entries for it. |
| `.metadata_never_index` file | **No** | Stopped working in a folder in recent macOS ([Eclectic Light, 2025](https://eclecticlight.co/2025/06/16/spotlight-search-can-be-blocked-by-extended-attributes/); its [January 2026 list](https://eclecticlight.co/2026/01/06/exclude-or-include-items-in-backup-search-icloud-drive-and-quicklook-preview/) of what still excludes a folder has only the `.noindex` suffix and the dot prefix). Tools built on it no longer help, and tuidev does not plant it. |
| `sudo mdutil -i off /Volumes/NAME` | Yes, per volume | Suits a separate APFS volume for code. Clones can't cross volumes, so the package stores must move there too. |
| Editing `VolumeConfiguration.plist` with PlistBuddy | Unsupported | Needs root, and sources disagree on whether `mds` reads it before a reboot. Not something to script. |

**So can a command line manage it?** Reading via public tools (`mdutil -s /`, `mdfind -onlyin DIR -count …`) works without root, and there is no public Apple CLI for the Search Privacy list (`mdutil` only turns indexing on or off for a whole volume with `sudo`, `.Spotlight-V100` is `root:_mds_stores`, and `.metadata_never_index` is no longer honoured). However, System Settings itself talks to `mds` through two undocumented CoreServices C functions — `_MDCopyExclusionList` and `_MDSetExclusion` (demonstrated by [mdexclude](https://github.com/mattt/mdexclude)) — which work without `sudo` or special entitlements.

tuidev ships a zero-dependency JXA bridge (`scripts/lib/spotlight.jxa`, invoked via macOS's built-in `osascript -l JavaScript` and wrapped by `tuidev spotlight`) that resolves those two symbols at run time, resolves parent symlinks via `NSURLCanonicalPathKey`, refuses leaf symlinks, retries transient `NULL` reads from `mds`, and verifies every `add` or `remove` by reading the list back and confirming no unrelated entries disappeared. If a future macOS removes the symbols or a sandbox blocks Mach IPC to `mds` (exit `3`), `tuidev perf` automatically falls back to printing the absolute paths for System Settings › Spotlight › Search Privacy and running the interactive clipboard/Finder walkthrough.

```bash
tuidev spotlight                 # indexing status, live Search Privacy list, and unexcluded candidates
tuidev spotlight --fix           # exclude all present caches, package stores, worktrees, and agent dirs
tuidev spotlight list            # print each excluded canonical path on its own line
tuidev spotlight pick            # interactive fzf/numbered picker for indexed folders
tuidev spotlight add ~/workspace # exclude a folder (with readback verification)
tuidev spotlight remove ~/workspace
```

What was checked alongside the CoreServices API, on macOS 27.2:

- `mdutil` has verbs for a whole volume (`-i on|off`, `-E`, `-d`) and none for a folder; `mdutil -P` (print the volume's configuration) answers "Must be root".
- The privacy list is kept in `/System/Volumes/Data/.Spotlight-V100`, which is `root:_mds_stores`, mode `drwx--x---`: writing it directly needs `sudo`, and no source shows a raw plist edit taking effect on macOS 26 or 27 without a reboot.
- A `.metadata_never_index` file in a folder is no longer honoured on recent macOS, and renaming a store to `NAME.noindex` breaks the tool that owns the store.

**What to do.**

1. Run `tuidev spotlight --fix` (or `tuidev perf --fix`) to exclude your present caches (`~/Library/Caches`, `~/.cache`), package stores (`~/Library/pnpm`, `~/go`, `~/.npm`, `~/.bun`, `~/.m2`, `~/.gradle`, …), agent folders (`~/.claude`, `~/.codex`, `~/.gemini`, `~/.grok`, …), and companion desktop app folders (`~/Library/Application Support/{Claude,Codex,Cursor,Antigravity}`).
2. Add the folder that holds your repos (`tuidev spotlight add ~/workspace`), if you never search code with Spotlight. `rg` and `fd` do not use it.
3. Where a tool lets you name the directory, end it in `.noindex`.

Agent worktrees inside a repo (such as `.claude/worktrees/` or `.codex/worktrees/`) are covered by excluding your repos folder (step 2); global agent folders under `~/.claude` and `~/.codex` are covered by step 1 (while remaining included in Time Machine backups).

**Cost.** Finder search, `mdfind` and launchers such as Alfred and Raycast stop finding files in what you exclude. Leave indexing on for the volume as a whole: Mail search, app launching and Time Machine rely on it.

### 2. XProtect and freshly built binaries

**What happens (sourced).** The first time a binary runs, macOS checks it: an XProtect scan and a notarization lookup, in a single-threaded service. A compiler's test suite or a Rust workspace runs thousands of binaries exactly once. Measured by a rustc maintainer: one test suite went from 9m42s to 3m33s, and build scripts from 0.5–3.9 s each to about 0.1 s, with the check off ([Nethercote, 2025](https://nnethercote.github.io/2025/09/04/faster-rust-builds-on-mac.html)). Go builds gain 3–11% ([dreadl0ck](https://dreadl0ck.net/posts/faster-builds-on-mac/)).

**The switch.**

```bash
sudo spctl developer-mode enable-terminal
# then: System Settings › Privacy & Security › Developer Tools › turn on Ghostty (and tmux, if you use it)
# restart the terminal. Undo: turn it off there.
```

Still present on macOS 27.2 (measured: `spctl` lists it). Each terminal app is granted separately ([cargo-nextest's notes](https://nexte.st/docs/installation/macos/)).

**Cost.** Nothing started from that terminal is scanned for malware. On a machine whose point is to run code an agent just wrote or just installed, that is a real trade, and it is why this is opt-in. If you take it, keep the sandbox and [`release-age`](sandboxing.md#minimum-release-age) on.

**Caveat.** A report against Claude Code on macOS 27 says commands from its Bash tool lose the exemption and are scanned anyway ([anthropics/claude-code#104173](https://github.com/anthropics/claude-code/issues/104173), open). Check before you rely on it: time a build from the terminal and the same build from an agent.

### 3. Low Power Mode

About half the CPU throughput on an M4 Pro ([Eclectic Light](https://eclecticlight.co/2025/01/22/m4-pro-full-on-when-cpu-and-gpu-draw-over-50-w-and-how-low-power-mode-changes-that/)). `pmset -g | grep powermode` prints `0` when it is off; the menu's system row and `agents` show the energy mode too. It is easy to leave on after a flight. On battery it is a fair trade; on the charger it is not.

### 4. iCloud Drive

Keep repos out of Desktop and Documents when "Desktop & Documents Folders" sync is on. Git writes many small files quickly, and the sync daemons (`bird`, `fileproviderd`) try to upload each one; reports of pinned CPUs and reverted files are anecdotal but common. A folder name ending in `.nosync` is not synced.

### 5. Time Machine

```bash
tmutil addexclusion ~/Library/pnpm ~/go/pkg         # sticky: an attribute on the folder, no sudo, follows a move
sudo tmutil addexclusion -p ~/code/myrepo/node_modules   # by path: survives the folder being deleted and recreated
tmutil isexcluded PATH                              # check
tmutil removeexclusion [-p] PATH                    # undo
```

A sticky exclusion disappears with the folder, which suits a store and does not suit a `node_modules` that is deleted and reinstalled; use `-p` on a stable parent for those. [asimov](https://github.com/stevegrunwell/asimov) applies exclusions to dependency folders on a schedule. Local snapshots are of the whole volume and kept about a day, so deleted build output keeps its disk space until the snapshot expires, exclusions or not.

### 6. Clones, not copies

APFS can clone a file: a second name for the same blocks, copied only when one side changes. pnpm (`auto`), uv (`link-mode = "clone"`) and bun all install this way on macOS by default (their docs: [pnpm](https://pnpm.io/settings/node-modules), [uv](https://docs.astral.sh/uv/reference/settings/), [bun](https://bun.com/docs/pm/global-cache)), so a full dependency tree in every worktree costs little time and almost no disk.

Two things undo it:

- **A store on another volume.** Clones cannot cross volumes; the installer silently falls back to a full copy.
- **npm.** It copies. In a repo with many worktrees, pnpm or bun is the difference between seconds and minutes per worktree.

By hand, `cp -c` clones. Cargo neither links nor clones: share build output across worktrees with `CARGO_TARGET_DIR` or sccache, and note that a shared target directory makes builds wait on one lock.

### 7. Git

```bash
git config --global core.untrackedCache true     # about 2× faster status on a large tree; a tuidev git default
git config --global feature.manyFiles true       # index v4, skipHash and untrackedCache, for big repos
```

Leave `core.fsmonitor` off for repos you create worktrees in. It starts one daemon per working directory, each linked worktree gets its own, and they outlive the worktree. If you want it in one large repo, set it there, not globally. Remove worktrees with `git worktree remove`, not `rm -rf`; `git worktree prune` cleans up after the second. `git maintenance start` keeps a large repo's object store and commit graph fresh in the background.

### 8. File descriptors

macOS starts every process with a soft limit of 256 open files (measured: `launchctl limit maxfiles`). Node raises its own; a file watcher, a Python test runner or a database started from your shell may not, and fails with `EMFILE` or "too many open files" once enough agents run. Raise it where the shell starts:

```bash
ulimit -n 65536
```

The shipped `.zshrc` does this for you (only ever upward, and only when the limit is a number below 65,536), and everything started from that shell inherits it.

Don't use the old `launchctl limit maxfiles` LaunchDaemon recipe: System Integrity Protection refuses it on current macOS, and Apple's advice is the shell profile ([developer forums](https://developer.apple.com/forums/thread/735798)).

### 9. Endpoint security agents

If your Mac runs a corporate endpoint agent, look at its CPU during a build. Reports put CrowdStrike Falcon near 300% CPU under Xcode builds and Sophos at up to 10× slower builds. It is not yours to turn off; ask IT for exclusions on the repos folder and the package stores.

### What has no knob

- **`fseventsd`** has no tuning. Fewer watchers is the only lever: stop dev servers and watch-mode tests in worktrees no one is looking at (`agents` flags them as `long` or `dup`).
- **Container bind mounts.** A `node_modules` on a bind mount from macOS into a Linux container is far slower than one in a named volume.

## Linux

Most of this is for the box that stays on. Every `/etc` change needs root; undo is deleting the file and running `sudo sysctl --system` or `systemctl daemon-reload`.

| # | What | Verdict |
|---|------|---------|
| 1 | [inotify limits](#1-inotify) | **Do it** |
| 2 | [A memory cap per agent](#2-a-memory-cap-per-agent) | **Do it**, above all on a small box |
| 3 | [Swap present](#3-swap) | **Check it** |
| 4 | [Stores and worktrees on one filesystem](#4-links-and-reflinks) | **Do it** |
| 5 | [Git](#5-git) | **Do it** |
| 6 | [Desktop indexers and `locate`](#6-indexers) | **Do it** on a desktop |
| 7 | [Background maintenance](#7-background-maintenance) | **Do it** |
| 8 | [File descriptors](#8-file-descriptors-1), [mount options](#9-disks-on-a-small-box) | Opt in |

### 1. inotify

Every watcher (a dev server, tsserver, a test runner in watch mode) takes inotify instances and watches from one per-user budget. The defaults are 128 instances and a watch count scaled to RAM (8,192 to 1,048,576, [kernel source](https://github.com/torvalds/linux/blob/master/fs/notify/inotify/inotify_user.c)). Several agents in several worktrees hit the 128 instances first; the symptom is `ENOSPC` or a watcher that falls back to polling, which burns CPU.

```ini
# /etc/sysctl.d/zz-tuidev-inotify.conf
fs.inotify.max_user_instances = 1024
fs.inotify.max_user_watches = 524288     # 262144 on an 8 GB machine
```

`sudo sysctl --system` applies it. A watch costs about 1 kB of kernel memory when in use ([VS Code](https://code.visualstudio.com/docs/setup/linux)), so the full 524,288 is at most about 540 MB.

### 2. A memory cap per agent

On a desktop distro, `systemd-oomd` kills a whole cgroup under memory pressure. A runaway test in one agent can take the tmux server, and every other agent, with it. Give each agent its own scope with its own limit, and the kernel stops the runaway inside it:

```bash
systemd-run --user --scope -p MemoryHigh=6G -p MemoryMax=8G -- claude
```

`MemoryHigh` throttles first and `MemoryMax` is the last resort ([systemd.resource-control](https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html)). No root, and nothing to undo. `-p CPUWeight=50` in the same command keeps a background agent from starving your shell. `agents mem guard` covers the same case from the outside, on any Linux.

### 3. Swap

An OOM kill with no swap is abrupt, and `systemd-oomd` wants swap to work well. Raspberry Pi OS (trixie) and Fedora ship compressed swap in RAM (zram) by default; a Debian or Ubuntu server may have none. Check with `swapon --show`. With zram, a `vm.swappiness` above the default 60 is reasonable ([kernel docs](https://www.kernel.org/doc/html/latest/admin-guide/sysctl/vm.html)); without it, leave it.

### 4. Links and reflinks

On Linux, pnpm and bun hardlink from their store, and uv clones or links; all fall back to a full copy across filesystems. Keep the stores and the worktrees on one filesystem. On btrfs or xfs, `cp --reflink=auto` (cp's default) clones. Debian 13 mounts `/tmp` as tmpfs, up to half the RAM: a build that writes there is using memory, and a worktree there cannot link to a store on disk.

### 5. Git

As on macOS: `core.untrackedCache true`, and `feature.manyFiles true` for big repos. The built-in fsmonitor daemon reached Linux in Git 2.55 and draws on the inotify budget above, once per worktree; leave it off for short-lived worktrees. `git maintenance start` installs systemd user timers.

### 6. Indexers

- **GNOME (LocalSearch, formerly Tracker)** indexes your XDG folders and already skips any directory that contains `.git`. If your repos sit in `~/Documents`: `touch DIR/.trackerignore`, or `gsettings set org.freedesktop.Tracker3.Miner.Files ignored-directories "['node_modules','target']"`, then `localsearch reset --filesystem`.
- **KDE (Baloo)** already skips `node_modules`, `.git`, `.venv` and `__pycache__`, but not `target`. `balooctl6 config` edits the list; `balooctl6 disable` turns it off.
- **`plocate`**: Debian ships `PRUNENAMES` commented out, so the nightly `updatedb` walks every `node_modules`. In `/etc/updatedb.conf`: `PRUNENAMES=".git node_modules target .venv"`.

### 7. Background maintenance

| Job | Change | Cost |
|-----|--------|------|
| journald (default: up to 10% of the disk, 4 GB) | `SystemMaxUse=200M` in `/etc/systemd/journald.conf.d/size.conf` | Shorter log history |
| `man-db` rebuild after every `apt` install (can take minutes) | `echo "set man-db/auto-update false" \| sudo debconf-communicate` | Stale `apropos` |
| `apt-daily-upgrade.timer` | `systemctl edit` it to a quiet hour | None. Keep security updates on. |
| snap refresh, four times a day | `sudo snap set system refresh.timer=…` | None |

### 8. File descriptors

systemd's default is a soft limit of 1,024 and a hard limit of 524,288. Node raises its own. For what does not: `ulimit -n 65536` in the shell profile, or `LimitNOFILE=65536` in a user unit. The shipped `.zshrc` raises it for the shell and what it starts, never past the hard limit. Don't raise the system-wide default (`DefaultLimitNOFILE`); services that use `select()` break above 1,023 ([Poettering](https://0pointer.net/blog/file-descriptor-limits.html)).

### 9. Disks on a small box

On a Raspberry Pi 5, boot from NVMe, not an SD card. If it must be an SD card: `noatime,commit=60` on the root filesystem cuts writes, and loses up to a minute of data on a power cut. Leave `fstrim.timer` weekly. Don't turn on PCIe Gen 3 on a box no one watches; the Pi's own docs call it uncertified.

### Sandboxes on Ubuntu

Ubuntu 24.04 and later restrict unprivileged user namespaces through AppArmor. A namespace-based sandbox that fails to start there needs an AppArmor profile for the program, not the `kernel.apparmor_restrict_unprivileged_userns=0` switch, which turns the protection off for everything.

## What tuidev runs in the background

Everything tuidev starts without you typing a command, by pack. Nothing here is a cloud service, and the only request tuidev makes of its own is the daily update check in the first row. (With `--pack nvim`, lazy.nvim fetches its plugins from GitHub and looks for their updates while you use Neovim; that is Neovim's plugin manager, on whenever the pack is installed, as `--profile full` does.) A cost is given only where this repo measured one (on an M4 Pro, macOS 27.2); an empty cell means no figure was taken. The switches are the keys in [`~/.config/agents.conf`](agent-workflows.md#settings-configagentsconf).

| What | Pack | Trigger | How often | Cost (measured) | Turn it off |
|---|---|---|---|---|---|
| [Update check](updating.md#hearing-about-a-new-release) (`tuidev latest --if-due`): asks github.com for the latest release's tag | every install | A menu refresh, a Herdr event or start, or a run of `agents` finds a check due (it reads the due time from a file; at most one start an hour) | Once a day; an hour after one that failed | One HTTPS request | `tuidev latest off` |
| [Memory guard](agent-workflows.md#memory-guard-agents-mem): a LaunchAgent, `dev.tuidev.memguard` (macOS), or a systemd user service, `tuidev-memguard.service` (Linux) | `monitoring` | Loaded at login (macOS), or when the user manager starts (Linux, at boot with lingering on); restarted if it fails | Every `AGENTS_MEM_POLL` seconds (5) while something needs watching, every `AGENTS_MEM_IDLE` seconds (20) otherwise | About 2% of a core, nearly all of it the `ps` snapshot (0.05 s of CPU a look with nothing large running) | `AGENTS_MEM_GUARD=off` (it exits and stays down); `warn` keeps the warnings but stops nothing |
| [Menu bar plugin](agent-workflows.md#menu-bar-swiftbar-macos) (SwiftBar runs it; macOS) | `monitoring` | Events (a Claude Code hook, a Herdr agent event, opening the menu); a timer as a backstop | `AGENTS_BAR_REFRESH` (1m); idle, a timed run may reuse the last output for up to 5 minutes; every 10 s while a command runs | One refresh: about 0.4 s of wall time, 0.3 s of CPU. Idle: 12 an hour instead of 360. With herdr-core installed, a refresh also starts, at most every 30 s, a background check that asks the running core one local question (its hello and its terminal list, 5 s at most each, none while no core runs) | Quit SwiftBar, or remove the plugin from its plugin folder; `tuidev uninstall` removes it |
| [History sampler](agent-workflows.md#history-and-agents-report) (`agents sample --scheduled`): a LaunchAgent, `dev.tuidev.sample` (macOS), or a systemd user timer, `tuidev-sample.timer` (Linux); the menu refresh and `agents watch` also start `agents sample` when one is due | `monitoring` | A timer; a refresh that finds a sample due | Once a minute (due 55 s after the last, whoever took it); a quiet machine writes a stamp and skips the scan | A scheduled run that finds a sample under 55 s old: about 25 ms of wall time, 22 ms of CPU (`/bin/bash` loading four of `agents`' modules) | `AGENTS_SAMPLER=0` stops the scheduled runs; `AGENTS_HISTORY=0` stops every sample |
| Herdr health check (a stale server, outdated integrations), started by the menu refresh | `monitoring`, with Herdr | The menu refresh | Hourly while all is current, every minute while it reports something | | `AGENTS_NO_HERDR=1` |
| Tab names (`agents herdr sync --throttle`), started by the menu refresh while an agent runs in a Herdr pane | `monitoring`, `herdr` | The menu refresh | At most every 30 s | | `AGENTS_HERDR_NAMES=0` |
| [Phone mirrors](remote.md#herdrs-phone-app-agents-hc) (`agents hc mirror sync`), experimental and off unless `AGENTS_HC_MIRROR=1`; then in that same tab-name sync, only while herdr-core already runs: one herdr-core terminal for each agent pane, each holding a `herdr agent attach` and a small follower until the pane's agent ends | `monitoring`, `herdr`, with herdr-core | The tab-name sync | With the sync; a mirror that ended is started again after a minute at the earliest. Local sockets only | About 24 MB and three processes for each mirrored pane: the attach, the follower and the follower's `herdr agent wait` (the RSS `ps` gives them, one mirror of an idle agent; 36 MB and four processes before the attach took the mirror's own process). 1.6% of a core for five, two of the agents working (measured with four processes each) | Off by default; `agents hc mirror end` ends the ones that run |
| herdr-core kept running (`agents hc up -q`): a LaunchAgent, `dev.tuidev.hc` (macOS), or a systemd user timer, `tuidev-hc.timer` (Linux). Each run starts a core when none runs and exits; it never stops one, and says a problem once, not at every run | `herdr-core` | Loaded at login (macOS), or shortly after the user manager starts (Linux, at boot with lingering on); then a timer | Every 5 minutes | With a core running: about 40 ms of wall time on an M4 Pro, a dozen short processes (bash loading `agents`, about half of it; `netstat` and `awk` for the socket; one `herdr-core connect` hello; `jq`) | `AGENTS_HC_UP=0` (a core you stop stays down); unloading the job lasts until the next login (macOS) or `tuidev update` |
| [Automatic hosting](remote.md#herdrs-phone-app-agents-hc) (`agents hc auto`), off unless `AGENTS_HC_AUTO=1`: not in the background, but in front of a `claude` or `codex` you type in a Herdr pane, to decide whether herdr-core hosts it | `herdr-core` (its shell fragment), `monitoring` | You type `claude` or `codex` at the pane | Each such start | About 20 ms for a start it does not host (one `bash` loading four of `agents`' modules); nothing in a shell where it does not apply | `AGENTS_HC_AUTO=0` and a new shell |
| Auto-reap, in the same refresh, or in the sampler's run where no menu runs | `monitoring` | The menu refresh; the sampler's timer | At most once a minute | | Off unless you set `AGENTS_AUTO_REAP=1` |
| [SwiftBar at login](agent-workflows.md#menu-bar-swiftbar-macos) (`agents bar start --login`): a LaunchAgent, `dev.tuidev.swiftbar` (macOS) | `monitoring` | Loaded at login, and when the pack first installs it (an update only rewrites its file) | Once: it opens SwiftBar unless it runs already, and exits; it keeps nothing running | | `AGENTS_BAR_LOGIN=0` (Start at login in the menu's Settings) |
| [Link watcher](remote.md#remote-feels-local-ports-links-and-files): a LaunchAgent, `dev.tuidev.link` (macOS; on Linux `agents link watch` in a tmux pane or systemd user service) | `monitoring` | Loaded at login; restarted if it fails | Keeps one ssh to each of your other machines; nothing listens. Each wake it checks your open forwards: nothing when there are none, about a second (in parallel) when there are | | `AGENTS_LINK=0`, then `agents link restart` |
| Herdr plugin event hooks (`tuidev.link`: `agents herdr sync`, and a menu bar poke on an agent's events) | `herdr` | A tab, pane or agent comes, goes or moves; an agent changes state; a tab is focused; the server starts. Herdr runs each on its own server | On each event; a burst costs one sync and one more pass | | `AGENTS_HERDR_NAMES=0` stops the renaming; `herdr plugin unlink tuidev.link` removes the hooks |
| [Claude Code hooks](agent-workflows.md#cleanup-hooks-claude-code): `agents bar poke`, wait records, cleanup of what a finished subagent or cleared session left running, notifications | `ai-clis` | A prompt, a turn's end, a permission or idle prompt, a subagent's end, a session's end; never a tool call, except the wait hooks, which start `agents` only while that session has a wait open | On each event; the menu poke goes out at most once every 2 s | The hooks' guard: about 0.04 ms when it declines | `AGENTS_HOOK_REAP=0` stops the cleanups; `AGENTS_HISTORY=0` records no waits; remove a hook from `~/.claude/settings.json` |
| Claude Code status line (`agents statusline`) | `ai-clis` | Claude Code draws its status line | Claude Code's own schedule | | Remove `statusLine` from `~/.claude/settings.json` |
| Fan daemon, `dev.tuidev.fan`: a LaunchDaemon, root (macOS, Apple silicon) | `cooling` | Loaded at boot | Reads the sensors every 2 s while it holds the fans or the chip is within 10 °C of the curve, every 10 s otherwise | About 0.3% of one core while busy, 7 MB of memory | `agents cool off` hands the fans back to macOS; `tuidev uninstall` removes the daemon |
| tmux status line | `tmux` | A timer | `status-interval 15` in `~/.config/tmux/tmux.conf`; bells and window changes redraw at once | | Raise or set the interval in your tmux config |

The memory guard, the link watcher, the fan daemon and the phone mirrors (with herdr-core, which is Herdr's own program) are the processes that stay up; the rest start when something happens or a timer fires, and exit. Each cost figure was measured where its linked section says: the guard's on a Mac with a 6 GB VM running, the refresh's and the fan daemon's on an M4 Pro. Measure your own with Activity Monitor or `top`; the guard's process is `agents mem guard`.

## What tuidev sets today

| Setting | Where |
|---------|-------|
| A 4 GB Node heap limit for agents on every machine (about Node's default on a 16 GB+ one) | `--pack ai-clis` |
| A memory guard that stops a runaway in an agent tree | `--pack monitoring` |
| Cleanup of what a finished subagent or cleared session left running | `--pack ai-clis` hooks |
| MCP servers started on first use, not once per session | `agents mcp lazy` |
| Fans that follow sustained chip temperature | `--pack cooling` |
| `cat`, `ls` and `top` that stay the real commands for agents | the shipped `.zshrc` |
| An open-files limit of 65,536 for the shell and what it starts | the shipped `.zshrc` |
| `core.untrackedCache`, while you have not set it | the git defaults |
| Time Machine exclusions for package stores, and the git settings above (SAFE: when you say yes, or with `--yes`) | `tuidev perf --fix` |
| The open-files refresh, snapshot thinning and Spotlight Search Privacy exclusions for stores, caches and worktrees (CONFIRM: each after a yes typed at a terminal) | `tuidev perf --fix` / `tuidev spotlight` |
| Tools' own cache cleanups (SAFE: when you say yes, or with `--yes`) | `tuidev disk --fix` |
| Superseded runtimes, Homebrew, the Go module cache, container images, build folders and clean worktrees (CONFIRM: each after a yes typed at a terminal) | `tuidev disk --fix` or `--pick` |
| A stopped memory guard started again (SAFE); stale processes that `agents` calls safe to stop (CONFIRM) | `tuidev mem --fix` |

Spotlight exclusions use CoreServices `_MDCopyExclusionList` / `_MDSetExclusion` via `tuidev spotlight` when available (and fall back to printing the folders and opening System Settings when not); tuidev runs no `sudo` and does not touch Gatekeeper. Power settings and sysctls are yours to change: `tuidev perf` prints the exact line and tells you where everything stands.
