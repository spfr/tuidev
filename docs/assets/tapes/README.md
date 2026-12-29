# Screenshot tapes

Every picture and clip of tuidev is rendered, never hand-edited, so it shows what the code does today and nothing from the machine that made it. The images in [docs/assets/](..) are rendered from the [VHS](https://github.com/charmbracelet/vhs) tapes here, and the menu-bar picture from the SwiftBar plugin's own output, all against made-up data, so they can be re-made after a UI change and never show anything from the machine that rendered them. How to run them, and when, is in [engineering.md](../../engineering.md#screenshots).

```bash
make screenshots                         # every tape, then the menu picture
make screenshots TAPES="agents menu"     # some, by name (menu = scripts/render_menu.sh)
make screenshots TAPES=clips             # every clip (clip-*.tape, clip-menu)
```

| Source | Image | Shows |
|--------|-------|-------|
| `tour.tape` | `tour.gif` | The README hero: a short tour of the shell, `agents` and `sbx` in one demo home |
| `cleanup.tape` | `cleanup.gif` | `agents` with a polling loop stuck for 5h, `agents why 2120` (safe to stop: what it waits for already finished), then `agents report` with its Top insights |
| `cli.tape` | `cli.gif` | The shipped zsh and core tools in the `~/api` demo repo: autosuggestions, `z`, `lt` (eza tree), `cat` (bat), Ctrl-T (fzf with a bat preview), `rg`, and `git diff` through delta |
| `shell.tape` | `shell.png` | The real Starship prompt, `ll src` (eza with icons and a git column), `rg` and `git diff` through delta, in the `~/api` demo repo |
| `agents.tape` | `agents.png` | `agents` over the fixture process table |
| `sbx.tape` | `sbx.png` | A key read without and under `sbx`, then refused credentials and a `~/.zshrc` write, while `make test` runs |
| `social-preview.tape` | `social-preview.png` | The 1280×640 Open Graph card; its text is in `social-card.sh` |
| `theme.tape` | | Shared settings: the Tokyo Night palette and the Ghostty font, sourced by the others |
| [`scripts/render_menu.sh`](../../../scripts/render_menu.sh) | `menu-light.webp`, `menu-dark.webp`, `menu.gif`, `clips/menu.mp4` | The SwiftBar menu: the plugin's real output over the fixtures, drawn as a macOS menu ([below](#the-swiftbar-menu)) |
| `clip-install.tape` | `clips/install.mp4`, `.gif` | The one-line install (`curl -fsSL .../get.sh \| bash`), answered offline by a release built from this checkout ([below](#the-clips)): bundle chooser (`1+` picks Mac / Workstation care and opens the toggle wizard, toggling `secret` on), confirmation prompt, and `--dry-run` preview |
| `clip-leftovers.tape` | `clips/leftovers.mp4`, `.gif` | `agents stale`, `agents why 4500` (check first: a server left behind), `agents reap -n` planning only the safe ones and counting what it left out |
| `clip-cost.tape` | `clips/cost.mp4`, `.gif` | `agents limits`, then `agents report`: CPU by job and project, tokens and their API-equivalent cost |
| `clip-keys.tape` | `clips/keys.mp4`, `.gif` | `sbx` refusing the fake key while `make test` runs, then `secret scan` naming the demo's `DEMO_TOKEN` without printing it |
| `clip-hog.tape` | `clips/hog.mp4`, `.gif` | With `DEMO_HOG=1`: `agents hogs`, `agents why 1311` and `agents mem`, a test run past the guard's warning size |

Besides VHS (`brew install vhs`), the shots need the [Symbols Nerd Font](https://github.com/ryanoasis/nerd-fonts) (`brew install --cask font-symbols-only-nerd-font`): `theme.tape` lists it after JetBrains Mono as a fallback, so the file icons `eza` draws render as they do in Ghostty. Without it they show as blanks, and `make screenshots` warns. The menu needs Google Chrome or Chromium and Swift (the Xcode command-line tools). With `gifsicle` installed, the GIFs are optimized after rendering.

## The clips

The clips in `docs/assets/clips/` are short and silent, 15 to 20 s each, for README sections, release notes and posts. Each one shows a single outcome and holds its last frame for 2 s. A clip tape records `clips/NAME.mp4` with VHS. `scripts/screenshots.sh` then scales it to 1200 px wide at most and burns in a caption from [`clips.txt`](clips.txt) (one line per clip, so a caption can be reworded without touching the tape). The caption sits in a strip under the terminal, in the margin's color. Last, the script makes `NAME.gif` from the result. ImageMagick (`brew install imagemagick`) draws the caption and ffmpeg overlays it. `CLIP_CAPTIONS=0 make screenshots TAPES=clips` renders them without captions. The menu's clip comes from `render_menu.sh`'s frames.

`clip-install` and `clip-keys` run in `/Users/Shared/NAME`, as `sbx` and `tour` do. `clip-install` types the public one-liner, `curl -fsSL https://github.com/spfr/tuidev/releases/latest/download/get.sh | bash`, but the network is stood in for: [`offline/curl`](offline/curl), first on that tape's `PATH`, answers that URL and get.sh's release downloads (`get.sh`, `care.sh`, `guard.sh`, `server.sh`, `shell.sh`, `tuidev.tar.gz`, `tuidev.tar.gz.sha256`) with a release `scripts/dist.sh` builds from this checkout's last commit into the demo home, and refuses any other URL. Everything else is real: get.sh's checks, the unpack to `~/.local/share/tuidev/versions/X.Y.Z`, the bundle chooser, toggle wizard, confirmation prompt, and dry run. `clip-hog` sets `DEMO_HOG=1` to add `fixtures/hog/` to the process table: a vitest run at 9.9 GB under the `myapp` session, plus the guard warning in `memory.tsv`.

## The demo environment

`make screenshots` runs on macOS only: the `sbx` shot needs Seatbelt, and the demo is only checked there. `scripts/screenshots.sh` gives each tape a throwaway home under `/tmp` and deletes it afterwards. The `sbx`, `tour`, `clip-keys` and `clip-install` tapes use `/Users/Shared/NAME` instead so strict Seatbelt profiles deny writes outside the project cleanly (the script refuses to run if it already exists). The `agents`, `cleanup` and `sbx` tapes source `demo-env.sh`, hidden, which:

- drops what the renderer's own shell would leak into the shots (`XDG_*`, `ZDOTDIR`, `HISTFILE`, `ATUIN_*`, `_ZO_*`);
- picks a time zone where it is mid-afternoon now, so `demo-history.sh` always shows a working day behind "Today";
- builds that home with `demo-setup.sh`: three projects (`myapp`, `api`, `web`), fake `~/.ssh/id_ed25519`, `~/.aws/credentials` and `~/.zshrc` for `sbx` to protect, a `make test` target in `myapp`, a `~/.claude/settings.json`, a keep-awake record, and a memory-guard lock;
- writes the background-task output that the `api` session's polling loop watches (`[exited with code 0]`, dated 5 hours ago) and a made-up week of `agents sample` history (`runs.tsv`, `waits.tsv`, `tokens.tsv`, `tokens.today`);
- sets `HOME` to it and draws a generic two-line prompt shaped like Starship;
- puts `bin/agents` (the demo wrapper) and the repo's `bin/sbx` first on `PATH`.

The `shell`, `cli` and `tour` tapes source `demo-shell.sh`, which runs `demo-shell-setup.sh`:

- makes `~/api`, a small repo with a staged change, an unstaged one and an untracked file, with fixed file times;
- installs the shipped `starship.toml` as a managed block and applies Tokyo Night with `scripts/theme.sh`, then starts the real Starship;
- sets the git defaults tuidev ships (`delta` as the pager) and reads `cat`, `ls` and `ll` from `configs/zsh/.zshrc` (`ll` adds `--no-user --no-permissions` so the owner column isn't leaked).

The `cli` tape then runs `demo-zsh-setup.sh`, which copies `configs/zsh/.zshrc` into the demo home, writes a short made-up `~/.zsh_history`, ranks three directories for zoxide, and `exec zsh -i`.

`sbx` is the real one. The demo `agents` is the real `bin/agents`, sourced, with these swapped in:

| Real | Demo |
|------|------|
| `ps`, `lsof` (listeners) | `fixtures/ps.txt`, `fixtures/listeners.txt` |
| working directories (`lsof`, or `/proc` on Linux) | `fixtures/cwds.tsv`, read by the wrapper's own `_agents_cwds` |
| `sysctl`, `memory_pressure`, `pmset`, `notifyutil`, `launchctl` | fixed answers in `demo-stub.sh` |
| `top` (each process's footprint, for `agents mem`) | `ps.txt`'s RSS, biggest first, in `demo-stub.sh` |
| the memory guard (`agents mem guard`) | pid 8900 in `ps.txt` holds its lock (`demo-setup.sh`), heartbeat kept current, 48 GB Mac |
| `kill` | a no-op (never signals fixture pids) |
| `AGENTS_UID`, `AGENTS_SELF` | uid 501, and a pid not in the table (`AGENTS_TESTING=1`) |
| `~/.local/state/tuidev/agents` | the same path in the demo home (`AGENTS_DATA_DIR`), filled by `demo-history.sh` |

To try the demo by hand, from the repo root in bash:

```bash
source docs/assets/tapes/demo-env.sh
agents
agents why 2120
agents report
sbx -- cat ~/.ssh/id_ed25519
```

Without `DEMO_HOME` set, `demo-env.sh` makes the home with `mktemp`: close that shell and `rm -rf "$(dirname "$DEMO_HOME")"` when done. Keep names generic (`myapp`, `api`, `web`, user `NAME`, hosts `devbox` and `workbox`); CI's no-hardcoded-paths scan reads this folder too.

## The SwiftBar menu

SwiftBar draws a native macOS menu, which VHS can't record, and a screenshot of a real menu bar would show your own items. So `scripts/render_menu.sh` draws it from the plugin itself:

1. It runs `configs/swiftbar/agents.10s.sh` twice with `AGENTS_BIN` set to the demo `agents`, in a demo home from `demo-env.sh`. The output is the text SwiftBar would get.
2. `docs/assets/menu/symbols.swift` renders every SF Symbol the output names with AppKit, so the icons are the system's own.
3. `docs/assets/menu/menu.html` parses SwiftBar's format and lays it out as a macOS menu in light and dark, with given submenus open. Headless Chrome captures it at 2x: `menu-light.webp` and `menu-dark.webp` with the first flagged command's verdict open, and `menu.gif`, which opens four submenus in turn.

When the plugin's output changes, `make screenshots TAPES=menu` redraws it (`MENU_OUT=DIR scripts/render_menu.sh` draws it elsewhere first).

To capture the real menu by hand instead, `swiftbar-demo.sh` writes a demo plugin over the same fixtures:

1. Write it into an empty folder: `bash docs/assets/tapes/swiftbar-demo.sh "$TMPDIR/swiftbar-demo"`.
2. In SwiftBar's settings, note your plugin folder, then choose the demo folder.
3. Open the menu, press `⌘⇧4` then `Space`, and click the menu to capture it with its shadow.
4. Set SwiftBar's plugin folder back, and delete the demo folder.
