# Cheatsheet

Keys and commands, one line each. Run `tuidev` for the searchable palette and `<command> --help` for any command; in a clone, `make help` lists the Makefile targets. What each one does in depth: [agent-workflows.md](agent-workflows.md) and [remote.md](remote.md).

## tuidev

```bash
tuidev                             # the palette: everything here, searchable (Herdr: prefix+a)
tuidev bundles                     # list available bundles and mark active ones
tuidev add <bundle|pack>...        # add bundles or packs (--dry-run, --yes, --no-check, --without)
tuidev remove <bundle|pack>...     # remove bundles or packs (--dry-run, --yes, --force)
tuidev install [--list-bundles | --list-packs | --bundle NAME | --pack NAME | --without NAME]  # menu, catalog, or install (--dry-run previews)
tuidev update                      # the latest release, its migrations and configs (Herdr: prefix+u asks first)
tuidev update --check | --packages | --all | --rollback
tuidev latest [on|off]             # the latest release known; the daily check on or off
tuidev whatsnew [FROM]             # this release's changelog, or all since FROM
tuidev docs [TOPIC]                # list the docs, or read one (profiles, remote, ...)
tuidev md [FILE]                   # read Markdown in the pager (rendered with glow from --extras)
tuidev check [--brief]             # health check
tuidev perf | mem | disk | tune    # the audits (tune: all three); each: --fix (asks per fix), --fix --yes (SAFE only), --dry-run, --agent
tuidev spotlight [list|--fix|add|remove|pick]  # macOS: Spotlight status, auto-exclude caches/agents, and picker
tuidev check --fix [--dry-run]     # repair what runs (jobs, tuidev's files, the manifest), then check again
tuidev remote-status               # SSH server, Tailscale and tmux sessions; needs no sudo
tuidev theme [NAME]                # list themes, or apply one
tuidev uninstall                   # remove what the manifest records
```

## Agents: who needs you, what runs (`--pack monitoring`)

```bash
agents                             # who needs you: blocked, to review, running; parked and the system on a line each
agents watch                       # the same, redrawn every 2 s
agents board                       # every session on every machine; ? lists its keys (Herdr: prefix+space)
agents ls                          # the full table: PIDs, ports, MCP servers, commands, stale processes, hogs
agents ps PID                      # everything one session runs
agents why [PID]                   # every flagged item's verdict, or one item's evidence and verdict
agents show PID                    # one process in detail; --watch redraws
agents jump PID                    # go to its Herdr or tmux pane and terminal tab (Rex: its session)
agents peek PID [LINES]            # the last lines of its pane
agents pick                        # browse everything in fzf
agents mcp                         # configured MCP servers and the copies running
agents mcp lazy NAME               # start that server on its first tool call; eager NAME undoes it
```

## Agents: clean up, memory, history

```bash
agents reap -n                     # what reap would stop: stale trees that are safe to stop
agents reap [--stuck] [--all]      # stop them (asks first); --stuck adds stuck loops, --all the "check first" ones
agents kill PID                    # one tree, descendants first; term PID: one process
agents mem                         # memory and swap, the memory guard, the biggest processes
agents mem check -n                # what the memory guard would do right now
agents awake on 2h                 # keep the Mac awake for 2 h; awake agents: while agents run; awake off
agents awake lid 3h                # macOS: awake with the lid closed too (asks for your password)
agents cool [cool|auto|quiet|max|off]   # fan modes (--pack cooling)
agents report [--view VIEW]        # CPU, tokens, waste, trends, denials, waits, context
agents runs                        # finished commands, newest first
agents limits                      # each CLI's usage limits
agents doctor [--fix]              # are the sampler, the memory guard and the hooks working
agents config [--edit]             # the settings in effect (~/.config/agents.conf)
agents config set KEY VALUE        # change one setting in that file (the menu's Settings does)
```

## Other machines (`--pack monitoring` on both)

```bash
agents map                         # what runs where on every machine; enter go, ctrl-k stop, ctrl-s sweep (Herdr: prefix+m)
agents map --rex devbox PID        # a session on a Rex host: its rex_host, rex_session and rex_block, as JSON
agents ports [--pick]              # what listens where, here and on your machines (Herdr: prefix+shift+o)
agents forward open workbox 5173   # that port, here, in your browser
agents forward                     # the forwards; close --all | --dead | PORT
agents push -m workbox FILE        # into its drop folder; the path is copied
agents open workbox /PATH/report.html   # fetch one file and open it here
agents link                        # the watcher behind Ctrl-click on another machine's localhost link
```

## Phone: Herdr's app through herdr-core (`--pack herdr-core`)

```bash
agents hc                          # is herdr-core running, in your desktop login, and a phone connected
agents hc run claude               # in a Herdr pane: the agent, hosted in herdr-core, listed on the phone
agents hc attach NAME              # come back to one; ctrl+\ detaches and leaves it running
agents hc ls                       # what the phone lists from here, and the agent panes it can't reach
agents hc mirror                   # experimental (AGENTS_HC_MIRROR=1): each agent pane and its mirror
agents hc mirror fit               # the focused pane takes its size back from the phone
agents hc mirror off | on          # in a Herdr pane: no mirror for this one, or back
agents hc mirror end               # end every mirror; the agents stay in their panes
agents hc up --restart             # at the Mac: replace a core running outside the desktop login (ends its terminals)
```

With `AGENTS_HC_AUTO=1`, a `claude` typed in a Herdr pane is hosted in herdr-core by itself.

## Herdr (`--pack herdr`)

Prefix `Ctrl+b`: press it, release, then the key. `Ctrl+b Ctrl+b` sends a literal `Ctrl+b` to the program in the pane, which is how Claude Code's `Ctrl+b` (run in the background) is typed inside Herdr.

| Keys | Action |
|------|--------|
| `prefix+space` / `prefix+shift+space` | The board as a popup / as a tab |
| `prefix+a` | The palette (Ghostty with the ui pack's config: `Cmd+P`) |
| `prefix+u` | Updates |
| `prefix+m` | The map: what runs where, on every machine |
| `prefix+shift+o` | Ports |
| `prefix+q` | Detach (agents keep running) |
| Ctrl-click | Open a link; on another machine's pane, opens here |
| Shift-Cmd-click | Let Ghostty open a link or a file path |

```bash
herdr                                   # attach locally (starts the server)
herdr machine add workbox               # save an SSH machine; pick its session (once)
herdr machine status                    # saved machines reachable? (no prompts)
herdr --machine workbox agent list      # agents on a saved machine: working / blocked / done
herdr --remote workbox --session NAME   # one-off thin client over SSH
herdr session list | attach NAME | stop NAME   # sessions on this machine; stop kills its panes
herdr update --handoff                  # upgrade from outside Herdr; the server keeps its panes
herdr status                            # versions; server_binary_stale is fine until the next restart
herdr integration status                # after every upgrade: reinstall anything outdated
agents herdr                            # tab names and sidebar roll-ups: each tab's label and whose it is
agents herdr reset [TAB_ID]             # tabs a sync named get their number back, or one tab back to auto-naming
```

A server a systemd unit runs upgrades with `tuidev update --packages`, never `--handoff` ([agent-workflows.md](agent-workflows.md#herdr-which-agent-needs-you---pack-herdr)).

## tmux (`--pack tmux`)

| Command | Effect |
|---------|--------|
| `t [NAME]` | Attach to session NAME (default `main`), creating it; inside tmux, switch to it |
| `tls` | List sessions |

Prefix `Ctrl+a`: press it, release, then the key. `Ctrl+a Ctrl+a` sends a literal `Ctrl+a`.

| Keys | Action |
|------|--------|
| `\|` / `-` | Split right / split below (in the current directory) |
| `h` `j` `k` `l` | Focus left / down / up / right |
| `H` `J` `K` `L` | Resize by 5 cells |
| `o` / `z` / `x` | Next pane / zoom toggle / kill pane |
| `Space` | Cycle pane layouts |
| `c` / `n` / `p` / `1`–`9` | New window / next / previous / window N (windows start at 1) |
| `,` / `$` | Rename window / session |
| `s` / `w` | Session tree / window tree |
| `d` | Detach (the session keeps running) |
| `g` | lazygit in a 90% popup, in the pane's directory |
| `r` | Reload `~/.config/tmux/tmux.conf` |
| `Ctrl+s` / `Ctrl+r` | Save / restore sessions (continuum also saves every 15 min) |
| `I` | Install TPM plugins |
| `?` | List every binding |
| `[` | Copy mode: `v` select, `Ctrl+v` rectangle, `y` copy to the clipboard (OSC 52 over SSH), `/` `?` search, `q` exit |

tmux turns `.` and `:` in session names into `_`. A window whose agent rings the bell is flagged in the status bar.

## Shell

<img src="assets/shell.png" width="720" alt="A terminal in a demo repo under the Starship prompt: ll src lists four Python files with icons and a git status column (new, staged, modified), rg finds three highlighted TODO matches across files, and git diff shows a change in delta, with line numbers and the changed words highlighted.">

| Keys | Action |
|------|--------|
| `Right` (or `End`) | Accept the grey suggestion (zsh-autosuggestions) |
| `Tab` | Complete; a second `Tab` opens the menu, where `Tab` / `Shift+Tab` (or the arrows) go forward / back |
| `Up` / `Down` | History entries that start with what you have typed |
| `Ctrl+r` | atuin history search (zsh's own if atuin is absent) |
| `Ctrl+t` / `Alt+c` | fzf: insert a file / cd into a directory |
| `Ctrl+a`* / `Ctrl+e` | Start / end of line (*press `Ctrl+a` twice inside tmux) |
| `Ctrl+u` / `Ctrl+k` / `Ctrl+w` | Delete to start / to end / previous word |
| `Alt+b` / `Alt+f` | Word back / forward (Option acts as Alt in Ghostty) |

**Tab can accept the suggestion instead.** The installer asks once, at a terminal, which key takes the grey suggestion, and `tuidev install --suggest-key tab` (or `right`, the default) changes it later; open a new shell (`exec zsh -l`) afterwards. With `tab`, `Tab` takes the suggestion when one shows and the cursor is at the end of the line, and completes as before when none shows (fzf's `**` completion included); `Right` still accepts, and inside the completion menu `Tab` and `Shift+Tab` still move. The choice is `suggest_key=` in `~/.config/tuidev/profile`, exported as `TUIDEV_SUGGEST_KEY`; a missing or unknown value means `right`. Your own `bindkey '^I' ...` in `~/.zshrc.local` wins over both. More in [Profiles](profiles.md).

Emacs keymap; put `bindkey -v` in `~/.zshrc.local` for vi mode (and, with `--suggest-key tab`, `bindkey '^I' tuidev-tab-accept` after it).

| Command | Runs |
|---------|------|
| `ls`, `cat`, `top` | `eza`, `bat` and `btm` (`--pack monitoring`) at a terminal; the real commands in pipes, scripts and agents. `cat` is `bat --style=plain --paging=never`: no header, no line numbers, no pager |
| `ll`, `la`, `lt` | `eza` long, all, tree (with git status) |
| `tree` | `eza --tree` for a bare `tree` at a terminal; with any argument (`tree -L 2`, `-d`, `-I`) or in a pipe, the real `tree` when it is installed (eza only stands in when it is not) |
| `cd DIR`, `z WORDS`, `zi` | The shell's own `cd`; zoxide's jump; zoxide's pick from a list ([below](#moving-between-directories)) |
| `v`, `vi`, `vim` | `nvim` (`--pack nvim`) |
| `gs` `ga` `gc` `gp` `gl` `gd` `gco` `gb` | `git status` / `add` / `commit` / `push` / `pull` / `diff` / `checkout` / `branch` |
| `lg` | `lazygit` (`--extras`) |
| `hunk diff`, `hunk show` | Review the working tree or a commit (`--pack hunk`); `--watch` reloads |
| `fcd`, `fif TEXT`, `fshow` | fzf: cd into a directory / grep files / browse commits |
| `mkcd DIR` | mkdir and cd |
| `md`, `mdp FILE`, `help CMD`, `loc`, `bench CMD` | glow, tldr, tokei, hyperfine (`--extras`) |
| `ts-status`, `ts-ip` | Tailscale status and address |
| `remote-status` | `tuidev remote-status`: SSH, Tailscale and tmux, without sudo |
| `tui-update` | `tuidev update` |
| `tui-check` | `tuidev check`, the health check of what is installed |
| `reload`, `zshconfig` | Re-source / edit `~/.zshrc` |

`procs` and `dust` keep their own names. Personal aliases go in `~/.zshrc.local`.

`$EDITOR` is set only while it is empty (a GUI editor locally, else `nvim`, `vim`, `vi` or `nano`), and `$VISUAL` follows it only while it is empty too: a value from your environment or your own startup files is never replaced.

**Shell options.** The shipped `~/.zshrc` block sets these with `setopt`; undo any in `~/.zshrc.local` with `unsetopt NAME`. Open shells do not share history live: each appends as you type and reads the file only when it starts.

| Option | What it changes |
|--------|-----------------|
| `EXTENDED_HISTORY` | Writes each history line with its start time and duration |
| `HIST_EXPIRE_DUPS_FIRST` | When the history file is full, drops duplicate lines before unique ones |
| `HIST_IGNORE_DUPS` | Does not record a line identical to the one before it |
| `HIST_IGNORE_SPACE` | Does not record a line that starts with a space |
| `HIST_VERIFY` | Shows a line with `!` history expansion for editing before it runs |
| `INC_APPEND_HISTORY_TIME` | Appends each line to the history file when it finishes, not at shell exit; does not read other shells' lines |
| `AUTO_CD` | A directory name typed as a command changes into it |
| `AUTO_PUSHD` | `cd` pushes the old directory onto the stack (`cd -N`, `dirs -v`) |
| `PUSHD_IGNORE_DUPS` | Keeps a directory only once in that stack |
| `PUSHD_SILENT` | `pushd` and `popd` do not print the stack |
| `INTERACTIVE_COMMENTS` | `#` starts a comment at the prompt |

### Moving between directories

`cd` goes where you say or fails. `z` is the one that guesses, and it says where it went.

| You type | What happens |
|----------|--------------|
| `cd DIR` | The shell's own `cd`: into `DIR` from here (or through `$cdpath`), or an error. It never jumps somewhere else. |
| `z WORDS` | zoxide: jumps to the best-ranked directory you have been in whose path matches the words, and prints it. `z DIR` is a plain `cd` when `DIR` exists here. |
| `zi WORDS` | The same matches as a list to pick from (fzf) |
| `cd -`, `..`, `...` | The previous directory; up one or two levels |
| `Tab` after `cd ` | Completes the directories that exist here |
| `Alt+c`, `fcd` | fzf over the directories below this one |

When a `cd foo` you typed fails because there is no `foo` here, and zoxide knows one, a second line says so. Nothing moves:

```text
cd: no such file or directory: foo
cd: z foo would go to ~/work/foo
```

The hint is for typed lines only. Scripts, agents and a `cd` inside a function get `cd` and nothing else.

**The grey suggestion** is the newest history line that starts with what you have typed, else what completion would add. One rule is added: a `cd` or `pushd` line whose directory can be read off the line, and is not a directory from where you are (through `$cdpath` too), is skipped for the next older match. So `Right` (or `Tab`, with `--suggest-key tab`) does not accept a `cd` into a path that belongs to another directory. Read off the line, without running anything, are: a plain path, relative or absolute; one quoted or escaped (`my\ dir`, `'my dir'`, `"my dir"`); a leading `~`, `~name` (a named directory or a user), `$VAR` or `${VAR}` holding a path, also inside one pair of double quotes (`"$HOME/Library/Application Support"`); and a `# comment` after it. Every other `cd` line is offered as the plugin offers it, unchecked and never run: `$(…)` or backticks, a glob or a brace, `~-` or `~+1`, a variable anywhere but at the start, an unknown `~name`, two arguments. So is `cd NAME` when `NAME` is a named directory or a variable holding a path (under `CDABLE_VARS` that is where it goes). The walk back past skipped lines stops after about 300 lines or 32 different skipped `cd`s; past that, completion suggests. `z` lines are offered as they are, because `z` matches by words from anywhere, and so is every `cd` line while `cd` is zoxide's (below). For the plugin's own behaviour, put `ZSH_AUTOSUGGEST_STRATEGY=(history completion)` in `~/.zshrc.local`.

**zoxide as `cd`.** To have `cd` jump after all, put `eval "$(zoxide init zsh --cmd cd)"` or `alias cd=z` in `~/.zshrc.local`, which loads after tuidev's block. Above the block in `~/.zshrc` either one is undone: the block removes an alias `cd` and a `cd` function that hands over to `z` (another `cd` function of yours stays), and the installer and `tuidev check` name the line ([profiles.md](profiles.md#an-existing-zshrc)).

**What zoxide remembers** is every directory you change into, however you got there, except your home directory and anything under the temp directories (`/tmp`, `/var/tmp`, macOS's `/var/folders`). When `z` picks the wrong place:

```bash
zoxide query -ls WORDS    # the matches for WORDS and their scores, best first
zoxide remove PATH        # forget one directory
zoxide edit               # the whole list in fzf, to lower, raise or delete entries
```

- `_ZO_EXCLUDE_DIRS` is the list zoxide never records: globs with `:` between them. Yours replaces tuidev's, so keep `$HOME` in it: `export _ZO_EXCLUDE_DIRS="$HOME:/tmp/*:$HOME/Downloads/*"` in `~/.zshrc.local`. It stops new entries; `zoxide remove` takes out the ones already there.
- `export _ZO_ECHO=0` makes `z` silent again. It has to be set before tuidev's block runs: in `~/.zshenv`, or above the block in `~/.zshrc`.

## AI CLIs

```bash
claude                                          # Claude Code, sandboxed by its own settings
claude -w NAME                                  # in its own worktree (.claude/worktrees/NAME)
claude --bg "TASK"                              # a background session; claude agents lists them
codex                                           # Codex, sandboxed by its own settings
CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1 claude   # agent teams, off by default
```

Setup, instruction files and agent teams: [agent-workflows.md](agent-workflows.md#ai-clis). Sandboxes: [sandboxing.md](sandboxing.md).

## Sandbox (`sbx`, macOS)

| Invocation | Effect |
|------------|--------|
| `sbx -- CMD` | Run a binary under `strict`: TCP 443, DNS and loopback only |
| `sbx --profile standard -- CMD` | Also TCP 80, 22 and 9418 (package mirrors, git over ssh) |
| `sbx --profile off -- CMD` | No sandbox |
| `sbx --project DIR -- CMD` | Writable project directory (default: `$PWD`) |
| `sbx --allow-herdr -- CMD` | `strict`, plus the Herdr socket |
| `sbx --dry-run -- CMD` | Print the `sandbox-exec` command without running it |
| `sbx -- claude --settings '{"sandbox":{"enabled":false}}'` | Claude Code under `sbx` instead of its own sandbox (Seatbelt doesn't nest) |
| `make sbx-test` (in a clone) | Check that the project is readable and `~/.ssh` is denied |

`sbx` runs binaries, not shell functions or aliases. Details: [sandboxing.md](sandboxing.md).

## Secrets (`secret`, `--pack secret` or `core`)

| Command | Effect |
|---------|--------|
| `secret set NAME` | Store a value (hidden prompt; `pbpaste \| secret set NAME` works too) |
| `secret run -n NAME -- CMD` | Run CMD with NAME in its environment only (repeat `-n`; `--all` for every secret) |
| `secret get NAME` | Print it, for `$(...)` |
| `eval "$(secret export A B)"` | Export into this shell and everything it starts, agents included |
| `secret ls` / `secret rm NAME` | List names / delete one |
| `secret scan` | Token-looking `export` lines in your shell files (name and line, never the value) |
| `secret import --dry-run --remove FILE` | What `import --remove` would move out of FILE; drop `--dry-run` to do it |

Details: [secrets.md](secrets.md).

## macOS hotkeys (desktop profile)

| Keys | Action |
|------|--------|
| `Ctrl+Alt+←` / `→` / `↑` / `↓` | Snap window to a half (Rectangle) |
| `Ctrl+Alt+Return` | Maximize (Rectangle) |
| `Cmd+P` | Ghostty, with `--pack herdr` only: the tuidev palette in Herdr. It types `ctrl+b a`, so outside Herdr the program in front gets a literal `Ctrl+b` (readline: cursor left; Claude Code: run in the background) and an `a` |
| `Ctrl+Shift+T` / `W` / `D` / `N` / `C` / `V` | Ghostty: new tab / close / split / new window / copy / paste (beside its macOS defaults) |

Two Ghostty keys are yours to decide, in `~/.config/ghostty/config`, outside tuidev's blocks (`Cmd+Shift+,` reloads it):

- `keybind = cmd+p=unbind` turns `Cmd+P` off, if you also run agents in Ghostty outside Herdr; the next update then leaves tuidev's `Cmd+P` block out. Without `--pack herdr`, `keybind = cmd+p=text:\x02a` binds it.
- `keybind = global:ctrl+grave_accent=toggle_quick_terminal` gives ``Ctrl+` `` Ghostty's quick terminal, a dropdown terminal from any app. tuidev does not bind it: a global key is taken from every other app, and ``Ctrl+` `` is VS Code's toggle-terminal key. Pick another key if you use both.

## Neovim (`--pack nvim`)

| Keys | Action |
|------|--------|
| `Space Space` / `Space f f` | Find files |
| `Space /` | Grep the project |
| `Space ,` / `Space f r` | Buffers / recent files |
| `Space e` | File explorer |
| `Space g g` | lazygit |
| `g d` / `g r` / `K` | Definition / references / hover |
| `Space c a` / `Space c r` / `Space c f` | Code action / rename / format |
| `Ctrl+/` | Floating terminal |

The full guide: [nvim.md](nvim.md).

## Vim (`--pack vim`)

| Keys | Action |
|------|--------|
| `Space Space` | Find files (fzf) |
| `Space /` / `Space *` | Grep the project / the word under the cursor (ripgrep, into quickfix) |
| `Space b` / `Space r` | Buffers / recent files |
| `Space e` | netrw file explorer |
| `gcc` / `gc{motion}` | Toggle comment |
| `]q` / `[q`, `]b` / `[b` | Next/previous quickfix entry, buffer |

The full guide: [vim.md](vim.md).

## Theming

```bash
tuidev theme                   # themes; * marks the active one
tuidev theme catppuccin-mocha  # apply (the default is tokyo-night)
tuidev theme show tokyo-night  # palette swatches
tuidev theme apply tokyo-night --dry-run
```

Written to Ghostty, Starship, Herdr (once its config exists) and tmux (with `--pack tmux`). Details: [theming.md](theming.md).

## Bundles (standalone one-line installs)

```bash
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/care.sh | bash    # monitoring + cooling (untouched shell)
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/guard.sh | bash   # sandbox + secret + ai-clis + release-age + ci
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/server.sh | bash  # remote + sandbox + tmux + monitoring
curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/shell.sh | bash   # core + ui (modern zsh + Ghostty)
tuidev add fleet                                                                     # opt-in: monitoring + herdr + herdr-core + orchestration
```

## Makefile

In a clone. The first rows have a `tuidev` twin above.

```bash
make install-dry PROFILE=desktop   # preview an install
make check                         # health check for the installed profile
make test                          # tests for the installed profile (test-core / test-ui / test-all)
make update-check / make update    # preview / apply updates (update-all is non-interactive)
make update-migrations             # pending one-shot migrations only
make update-security               # Tailscale, SSH permissions, Seatbelt drift
make perf | perf-fix               # performance audit; --fix asks per fix: SAFE ones (--yes covers them), then CONFIRM ones at a terminal; never sudo
make disk | disk-fix | disk-agent  # what dev tools left on disk; SAFE cache commands, then CONFIRM cleanups (typed yes, one at a time); a prompt for an agent CLI
make mem | tune                    # the memory guard and leftover processes; all three audits in one run
make lint                          # shellcheck every shell script
make validate-configs              # JSON / TOML / Lua / shell syntax
make test-lib                      # unit harnesses
make check-links                   # relative links in every tracked .md
make check-paths                   # no hardcoded user paths or personal hosts
make ci-test                       # lint, validate, links, paths and unit tests
make container-test                # core-tag tests in an Alpine container
make sandbox-up / sandbox-down     # the container runtime
```

Updates and migrations: [updating.md](updating.md).
