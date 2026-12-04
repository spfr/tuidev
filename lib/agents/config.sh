# shellcheck shell=bash
# lib/agents/config.sh — every setting, and the patterns behind them.
#
# Owns: the AGENTS_* settings (agents.conf, the environment, the defaults),
#   the patterns that say what an agent, a stale helper, a supervisor, a
#   critical process and each job type look like, the run and data
#   directories, and this process's own pid and uid.
# The only module that does work when sourced: it reads agents.conf and
#   checks what the environment set (bin/agents sources it first).
# Uses: nothing when sourced; `agents config set` takes util.sh's lock
#   (_agents_lock, _agents_unlock) and asks memory.sh where the guard's unit
#   is (_agents_mem_unit), when that module is loaded.
# Public: agents_conf_load, agents_config (print, --edit, --template, get,
#   set), _agents_is_root; the settings, and AGENTS_ORPHAN_PATTERNS (extend
#   it here; it is not a setting).
#
# Every key is in three places here, which test_agents_config.sh keeps in
# step: _AGENTS_CONF_KEYS (what the file may set), _agents_conf_valid (its
# shape) and _agents_conf_template's table (its default and one line about
# it, which `agents config --edit` writes when there is no file yet).

# Precedence: environment, then the config file, then the defaults below. The
# file (configs/agents/agents.conf documents every key) is read line by line as
# KEY=value, never sourced: only the keys below are accepted, each value must
# match its shape, and anything else is reported and ignored.
AGENTS_CONF="${AGENTS_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/agents.conf}"
_AGENTS_CONF_KEYS="AGENTS_HOG_PCT AGENTS_HOG_MIN AGENTS_HOG_NOW AGENTS_HOG_SUSTAIN AGENTS_HOG_TOP AGENTS_GRACE"
_AGENTS_CONF_KEYS+=" AGENTS_AWAKE_POLL AGENTS_NAMES AGENTS_DESKTOP AGENTS_NO_HERDR AGENTS_TERMINAL AGENTS_BAR_TITLE"
_AGENTS_CONF_KEYS+=" AGENTS_BAR_SECTIONS AGENTS_BAR_ICON AGENTS_BAR_TOP AGENTS_BAR_REFRESH AGENTS_BAR_LOGIN"
_AGENTS_CONF_KEYS+=" AGENTS_TOOL_LONG AGENTS_LS_TOOLS AGENTS_WAIT_STUCK"
_AGENTS_CONF_KEYS+=" AGENTS_LID AGENTS_LID_MAX AGENTS_LID_MIN_BATTERY"
_AGENTS_CONF_KEYS+=" AGENTS_HISTORY AGENTS_HISTORY_DAYS AGENTS_AUTO_REAP AGENTS_PRICES"
_AGENTS_CONF_KEYS+=" AGENTS_SAMPLER"
_AGENTS_CONF_KEYS+=" AGENTS_HOOK_REAP AGENTS_HOOK_LOG AGENTS_STATUSLINE_CMD"
_AGENTS_CONF_KEYS+=" AGENTS_NOTIFY_QUIET AGENTS_NOTIFY_OFF"
_AGENTS_CONF_KEYS+=" AGENTS_MEM_GUARD AGENTS_MEM_WARN AGENTS_MEM_KILL AGENTS_MEM_RATE AGENTS_MEM_POLL AGENTS_MEM_IDLE AGENTS_MEM_IGNORE"
_AGENTS_CONF_KEYS+=" AGENTS_LINK AGENTS_REMOTE_HOSTS AGENTS_REX_HOSTS AGENTS_GLYPHS AGENTS_HERDR_NAMES AGENTS_HC_MIRROR AGENTS_HC_MIRROR_FIT AGENTS_HC_UP AGENTS_HC_AUTO"
_AGENTS_CONF_KEYS+=" AGENTS_JOB_TEST AGENTS_JOB_BUILD AGENTS_JOB_SERVER AGENTS_JOB_BROWSER AGENTS_JOB_MCP"
_AGENTS_CONF_KEYS+=" AGENTS_PARKED_MIN AGENTS_THEME AGENTS_COLOR_NEED AGENTS_COLOR_DONE AGENTS_COLOR_RUN"
_AGENTS_CONF_KEYS+=" AGENTS_COLOR_WARN AGENTS_COLOR_DIM AGENTS_COLOR_ACCENT"
_AGENTS_BAR_TOKENS="triage count cpu mem load battery thermal temp awake warn limit"
# agents, usage and jobs are the names before the menu's triage (3.19): the
# plugin reads them as running and parked, limits, and today.
_AGENTS_BAR_SECTION_NAMES="needs review running parked limits today stale hogs machines awake system agents usage jobs"
# The kinds of notification AGENTS_NOTIFY_OFF can turn off. The first five
# are the hooks' (scripts/notify.sh: kind_of), the last two agents' own
# (notify.sh: _agents_notify_muted, which also has the two kinds nothing
# turns off, critical and action).
_AGENTS_NOTIFY_KINDS="permission idle teammate done update cleanup memory"

# _agents_ere_ok VALUE — empty, or a printable extended regex that compiles in
# the awk that will use it, read the same way (ENVIRON, LC_ALL=C). Some awks
# only warn on stderr and exit 0 (an unknown class such as [[:<:]]), so any
# output fails it too.
_agents_ere_ok() {
    local re="$1" err
    [[ -n "$re" ]] || return 0
    [[ "$re" =~ ^[[:print:]]+$ ]] || return 1
    # Both must accept it: regcomp (status 2 = bad pattern) catches what
    # BusyBox awk lets through; awk catches what only it rejects. Newer bash
    # also says why on stderr: the caller's own message is enough.
    local rc
    { [[ "" =~ $re ]]; rc=$?; } 2>/dev/null
    [[ $rc -ne 2 ]] || return 1
    err="$(_AGENTS_ERE="$re" LC_ALL=C awk 'BEGIN { if ("" ~ ENVIRON["_AGENTS_ERE"]) n++ }' 2>&1 </dev/null)" || return 1
    [[ -z "$err" ]]
}

# _agents_conf_valid KEY VALUE — does VALUE have the shape KEY needs?
_agents_conf_valid() {
    local w allowed=""
    case "$1" in
        AGENTS_HOG_PCT|AGENTS_HOG_MIN|AGENTS_HOG_NOW|AGENTS_HOG_SUSTAIN|AGENTS_HOG_TOP|AGENTS_GRACE|AGENTS_AWAKE_POLL|AGENTS_BAR_TOP|AGENTS_TOOL_LONG|AGENTS_LS_TOOLS|AGENTS_WAIT_STUCK)
            [[ "$2" =~ ^[0-9]+$ ]] ;;
        AGENTS_NAMES)       [[ "$2" =~ ^[A-Za-z0-9._\ -]+$ ]] ;;
        AGENTS_DESKTOP|AGENTS_NO_HERDR)    [[ "$2" =~ ^[01]?$ ]] ;;
        AGENTS_TERMINAL)    [[ "$2" =~ ^(auto|ghostty|iterm|terminal|wezterm|kitty)$ ]] ;;
        AGENTS_LID|AGENTS_HISTORY|AGENTS_AUTO_REAP|AGENTS_LINK|AGENTS_REX_HOSTS|AGENTS_HERDR_NAMES|AGENTS_HC_MIRROR|AGENTS_HC_MIRROR_FIT|AGENTS_HC_UP|AGENTS_HC_AUTO) [[ "$2" =~ ^[01]?$ ]] ;;
        AGENTS_REMOTE_HOSTS) [[ -z "$2" || "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._@:/-]*(\ +[A-Za-z0-9][A-Za-z0-9._@:/-]*)*$ ]] ;;
        AGENTS_HISTORY_DAYS) [[ "$2" =~ ^[1-9][0-9]{0,3}$ ]] ;;
        AGENTS_MEM_GUARD)   [[ "$2" =~ ^(kill|warn|off)$ ]] ;;
        AGENTS_MEM_WARN|AGENTS_MEM_RATE|AGENTS_MEM_POLL|AGENTS_MEM_IDLE) [[ "$2" =~ ^[1-9][0-9]{0,4}$ ]] ;;
        AGENTS_MEM_KILL)    [[ "$2" =~ ^[0-9]{1,5}$ ]] ;;
        AGENTS_MEM_IGNORE)  [[ -z "$2" || "$2" =~ ^[[:print:]]+$ ]] ;;
        AGENTS_PRICES)      [[ -z "$2" || "$2" == off || "$2" =~ ^(/|~/)[^[:cntrl:]]+$ ]] ;;
        AGENTS_HOOK_REAP|AGENTS_HOOK_LOG|AGENTS_SAMPLER|AGENTS_BAR_LOGIN) [[ "$2" =~ ^[01]?$ ]] ;;
        AGENTS_STATUSLINE_CMD) [[ -z "$2" || "$2" =~ ^[[:print:]]+$ ]] ;;
        AGENTS_JOB_TEST|AGENTS_JOB_BUILD|AGENTS_JOB_SERVER|AGENTS_JOB_BROWSER|AGENTS_JOB_MCP) _agents_ere_ok "$2" ;;
        AGENTS_LID_MAX)     [[ "$2" =~ ^([0-9]+[smhd])+$ ]] ;;
        AGENTS_LID_MIN_BATTERY) [[ "$2" =~ ^([0-9]|[1-9][0-9]|100)$ ]] ;;
        AGENTS_PARKED_MIN)  [[ "$2" =~ ^[1-9][0-9]{0,4}$ ]] ;;
        AGENTS_THEME)       [[ "$2" =~ ^[a-z0-9][a-z0-9_-]*$ ]] ;;
        AGENTS_COLOR_NEED|AGENTS_COLOR_DONE|AGENTS_COLOR_RUN|AGENTS_COLOR_WARN|AGENTS_COLOR_DIM|AGENTS_COLOR_ACCENT)
                            [[ -z "$2" || "$2" =~ ^(#[0-9a-fA-F]{6}|[a-z][a-z0-9_]*)$ ]] ;;
        # "off", or KIND=GLYPH words: a glyph is a few printable characters,
        # none of them one a menu or a table reads as its own (| and =).
        AGENTS_GLYPHS)      [[ -z "$2" || "$2" == off ]] || { for w in $2; do
                                [[ "$w" =~ ^[a-z][a-z0-9-]{0,31}=[^[:cntrl:][:space:]\|=]{1,8}$ ]] || return 1
                            done; } ;;
        AGENTS_BAR_ICON)    [[ "$2" =~ ^[a-z0-9.]+$ ]] ;;
        AGENTS_BAR_REFRESH) [[ "$2" =~ ^[1-9][0-9]*[smhd]$ ]] ;;
        AGENTS_BAR_TITLE)    allowed="$_AGENTS_BAR_TOKENS" ;;
        AGENTS_BAR_SECTIONS) allowed="$_AGENTS_BAR_SECTION_NAMES" ;;
        AGENTS_NOTIFY_QUIET) [[ -z "$2" || "$2" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$ ]] ;;
        AGENTS_NOTIFY_OFF)   allowed="$_AGENTS_NOTIFY_KINDS" ;;
        *) return 1 ;;
    esac || return 1
    [[ -n "$allowed" ]] || return 0
    for w in $2; do
        case " $allowed " in *" $w "*) ;; *) return 1 ;; esac
    done
}

# _agents_conf_unquote RAW — REPLY: the value a line's RAW text after KEY=
# stands for: inside its quotes, else up to a " #" comment, trailing blanks
# cut. The one reading of a value, for agents_conf_load and `config set`.
_agents_conf_unquote() {
    REPLY="$1"
    case "$REPLY" in
        \"*\") REPLY="${REPLY#\"}"; REPLY="${REPLY%\"}" ;;
        \'*\') REPLY="${REPLY#\'}"; REPLY="${REPLY%\'}" ;;
        *)     REPLY="${REPLY%%[[:space:]]#*}"; REPLY="${REPLY%"${REPLY##*[![:space:]]}"}" ;;
    esac
}

# agents_conf_load FILE — set each valid KEY=value the environment hasn't.
agents_conf_load() {
    local file="$1" line key val n=0
    [[ -r "$file" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        n=$((n + 1))
        line="${line#"${line%%[![:space:]]*}"}"
        [[ -z "$line" || "$line" == \#* ]] && continue
        if [[ ! "$line" =~ ^([A-Z_]+)=(.*)$ ]]; then
            echo "agents: $file:$n: not KEY=value, ignored" >&2; continue
        fi
        key="${BASH_REMATCH[1]}"
        _agents_conf_unquote "${BASH_REMATCH[2]}"; val="$REPLY"
        case " $_AGENTS_CONF_KEYS " in
            *" $key "*) ;;
            *) echo "agents: $file:$n: unknown key $key, ignored" >&2; continue ;;
        esac
        if ! _agents_conf_valid "$key" "$val"; then
            echo "agents: $file:$n: bad value for $key ('$val'), ignored" >&2; continue
        fi
        [[ -n "${!key+set}" ]] && continue      # the environment wins
        printf -v "$key" '%s' "$val"
    done < "$file"
}
agents_conf_load "$AGENTS_CONF"

AGENTS_HOG_PCT="${AGENTS_HOG_PCT:-50}"   # lifetime-average CPU% that makes a hog…
AGENTS_HOG_MIN="${AGENTS_HOG_MIN:-30}"   # …once it has run this many minutes
AGENTS_HOG_NOW="${AGENTS_HOG_NOW:-90}"   # CPU% that makes a hog outside agent trees…
AGENTS_HOG_SUSTAIN="${AGENTS_HOG_SUSTAIN:-3}"  # …held for this many minutes (0: one reading)
AGENTS_HOG_TOP="${AGENTS_HOG_TOP:-5}"    # hogs listed
AGENTS_TOOL_LONG="${AGENTS_TOOL_LONG:-20}"  # minutes before a tool command counts as long-running
AGENTS_LS_TOOLS="${AGENTS_LS_TOOLS:-5}"    # tool commands listed per session in ls
AGENTS_WAIT_STUCK="${AGENTS_WAIT_STUCK:-60}"  # minutes before a polling loop counts as stuck (0: never)
AGENTS_GRACE="${AGENTS_GRACE:-3}"        # seconds between SIGTERM and SIGKILL
AGENTS_AWAKE_POLL="${AGENTS_AWAKE_POLL:-60}"  # `awake agents` re-check, seconds
# `awake lid` (macOS, asks for an admin password): the longest it may run, the
# battery % below which its guard restores lid sleep, and whether the menu
# offers it (by default it does; the command works either way).
AGENTS_LID="${AGENTS_LID:-1}"
AGENTS_LID_MAX="${AGENTS_LID_MAX:-8h}"
AGENTS_LID_MIN_BATTERY="${AGENTS_LID_MIN_BATTERY:-20}"
# A value from the environment skips the file's checks: for these keys a bad
# one would break arithmetic, so it falls back to the default with a warning.
_agents_env_check() {   # KEY DEFAULT
    _agents_conf_valid "$1" "${!1}" && return 0
    echo "agents: bad $1 ('${!1}') in the environment; using $2" >&2
    printf -v "$1" '%s' "$2"
}
_agents_env_check AGENTS_WAIT_STUCK 60
# Minutes a finished session stays "to review" before it counts as parked: most
# of the time sessions sit finished is in stretches past an hour, and nobody is
# about to look at those.
AGENTS_PARKED_MIN="${AGENTS_PARKED_MIN:-60}"
_agents_env_check AGENTS_PARKED_MIN 60
# Colors (palette.sh): auto, ansi, none or a palette's name, then any of the six
# tokens as a palette key or #rrggbb.
AGENTS_THEME="${AGENTS_THEME:-auto}"
_agents_env_check AGENTS_THEME auto
for _agents_k in NEED DONE RUN WARN DIM ACCENT; do
    _agents_k="AGENTS_COLOR_$_agents_k"
    printf -v "$_agents_k" '%s' "${!_agents_k:-}"
    _agents_env_check "$_agents_k" ""
done
unset _agents_k
_agents_env_check AGENTS_HOG_SUSTAIN 3
_agents_env_check AGENTS_LID 1
_agents_env_check AGENTS_LID_MAX 8h
_agents_env_check AGENTS_LID_MIN_BATTERY 20
# Local history (never leaves the machine): 1 keeps it, 0 records nothing. Kept
# this many days. Auto-reap (opt-in) cleans up only what is safe to clean up.
AGENTS_HISTORY="${AGENTS_HISTORY:-1}"
AGENTS_HISTORY_DAYS="${AGENTS_HISTORY_DAYS:-30}"
AGENTS_AUTO_REAP="${AGENTS_AUTO_REAP:-0}"
_agents_env_check AGENTS_HISTORY 1
_agents_env_check AGENTS_HISTORY_DAYS 30
_agents_env_check AGENTS_AUTO_REAP 0
# The monitoring pack's sampler (a LaunchAgent on macOS, a systemd user timer
# on Linux: `agents sample --scheduled` once a minute). 0 makes each of its
# runs do nothing, without unloading it; the menu and `agents watch` still
# sample while they run.
AGENTS_SAMPLER="${AGENTS_SAMPLER:-1}"
_agents_env_check AGENTS_SAMPLER 1
# The memory guard (memory.sh; `agents mem guard`, which the monitoring pack
# runs as a LaunchAgent on macOS): kill (the default) warns about, records and
# stops a runaway in an agent tree; warn only warns and records; off does
# neither. A process in an agent tree holding AGENTS_MEM_WARN GB gets a
# warning (again at each doubling), one growing faster than AGENTS_MEM_RATE
# MB/s too (outside every agent tree neither: an app is listed among the
# hogs, plainly); one in an agent tree, below its agent,
# holding AGENTS_MEM_KILL GB (0: half the RAM), or the largest such past
# the warning while memory pressure is critical, is stopped. Checked every
# AGENTS_MEM_POLL seconds while something needs watching, every
# AGENTS_MEM_IDLE seconds otherwise. AGENTS_MEM_IGNORE: programs, by name
# and comma-separated, whose size is never warned about (`agents mem mute`
# from a file: the stop and the growth warning stay).
AGENTS_MEM_GUARD="${AGENTS_MEM_GUARD:-kill}"
AGENTS_MEM_WARN="${AGENTS_MEM_WARN:-8}"
AGENTS_MEM_KILL="${AGENTS_MEM_KILL:-0}"
AGENTS_MEM_RATE="${AGENTS_MEM_RATE:-200}"
AGENTS_MEM_POLL="${AGENTS_MEM_POLL:-5}"
AGENTS_MEM_IDLE="${AGENTS_MEM_IDLE:-20}"
AGENTS_MEM_IGNORE="${AGENTS_MEM_IGNORE:-}"
_agents_env_check AGENTS_MEM_IGNORE ""
_agents_env_check AGENTS_MEM_GUARD kill
_agents_env_check AGENTS_MEM_WARN 8
_agents_env_check AGENTS_MEM_KILL 0
_agents_env_check AGENTS_MEM_RATE 200
_agents_env_check AGENTS_MEM_POLL 5
_agents_env_check AGENTS_MEM_IDLE 20
# Your other machines (remote.sh, forward.sh, link.sh). AGENTS_LINK: 1 (the
# default) lets `agents link watch` follow them, so a click on a localhost
# link in one of their Herdr panes opens here through a tunnel; 0 turns the
# watcher off. AGENTS_REMOTE_HOSTS: ssh hosts to treat as machines besides the
# ones saved in Herdr (`herdr machine list`) and the hosts Rex knows (`rex
# hosts`), space-separated. AGENTS_REX_HOSTS: 1 (the default) counts the
# hosts Rex knows as machines; 0 leaves them out. The watcher follows a Rex
# host only when Herdr or AGENTS_REMOTE_HOSTS names it too.
AGENTS_LINK="${AGENTS_LINK:-1}"
AGENTS_REMOTE_HOSTS="${AGENTS_REMOTE_HOSTS:-}"
AGENTS_REX_HOSTS="${AGENTS_REX_HOSTS:-1}"
_agents_env_check AGENTS_LINK 1
_agents_env_check AGENTS_REMOTE_HOSTS ""
_agents_env_check AGENTS_REX_HOSTS 1
# The reports' API-equivalent cost: API list prices ship (lib/agents/
# prices.tsv); this file of yours (an absolute or ~/ path; USD per million
# tokens, see configs/agents/agents-prices.example.tsv) changes or adds
# prices, read after them. off: no cost anywhere.
_agents_env_check AGENTS_PRICES ""
AGENTS_PRICES="${AGENTS_PRICES:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev/agents-prices.tsv}"
# Job types: where an agent tree's CPU goes. Each process in an agent tree (or
# a stale one) gets one job: agent (the CLIs themselves), browser (headless
# Chrome and friends, whatever started them), wait (a polling loop and what it
# runs), else the job of the nearest tool command above it (a `go test` and
# the test binaries it compiles), else its own match below (test, build,
# server, mcp, in that order), else other. A tool command is matched as the
# command it runs (agents_classify's tool_cmd), anything else by its argv. The
# defaults are EREs; AGENTS_JOB_<JOB> in agents.conf appends one (with |).
_AGENTS_JOB_TEST_RE='(^|[ /])(go test|gotestsum|cargo (test|nextest)|pytest|py[.]test|jest|vitest|mocha|ava|karma|rspec|phpunit|ctest|bats|tox|nox|playwright test|(swift|deno|bun|dotnet|mix|zig) test|(npm|pnpm|yarn) (run )?test(:[^ ]*)?|(mvn|gradle|gradlew)( [^ ]+)* test|make( -[^ ]+)* (test|check))( |$)|[.]test( |$)| -test[.]|(^|[ /])test_[^ /]*[.](sh|py)( |$)'
_AGENTS_JOB_BUILD_RE='(^|[ /])(go (build|install|vet|generate)|cargo (build|check|clippy|doc)|rustc|tsc|webpack|esbuild|rollup|swc|babel|turbo( run)? build|nx (build|run-many)|(vite|next|nuxt|astro|remix|svelte-kit|react-scripts|ng|gatsby|hugo) build|(npm|pnpm|yarn|bun) (run )?(build|compile|typecheck|lint)(:[^ ]*)?|gmake|cmake|ninja|bazel|bazelisk|buck2?|gradle|gradlew|mvn|xcodebuild|(swift|dotnet|zig) build|swiftc|clang|clang[+][+]|gcc|g[+][+]|cc1|cc1plus|ld|docker build|podman build|eslint|ruff|mypy|pyright|golangci-lint|shellcheck|biome)( |$)|(^|[ /])make( -[^ ]+)*( (all|build|install|lint|fmt|compile|dist|release|generate|vet|ci))+( |$)|(^|[ /])make( -[^ ]+)*$'
_AGENTS_JOB_SERVER_RE='(^|[ /])((npm|pnpm|yarn|bun) (run )?(dev|start|serve|preview|watch)(:[^ ]*)?|(next|nuxt|astro|remix|vite|svelte-kit|react-scripts|ng|expo|gatsby|hugo|jekyll|mkdocs|wrangler|vercel|netlify) (dev|serve|start|preview|server)|vite|webpack-dev-server|nodemon|tsx watch|uvicorn|gunicorn|hypercorn|flask run|manage[.]py runserver|rails (s|server)|puma|php -S|http-server|live-server|browser-sync|python[0-9.]* -m http[.]server|air|(docker|podman)[ -]compose( [^ ]+)* up|make( -[^ ]+)* (serve|server|dev|run|start|up|watch))( |$)|/server[.][cm]?js( |$)'
_AGENTS_JOB_BROWSER_RE='(^|/)(chrome-headless-shell|headless_shell|chromium|chromium-browser|chrome)( |$)|--headless|Chrome for Testing|Chromium[.]app|ms-playwright/|--remote-debugging-(pipe|port)|puppeteer'
# MCP: what agents_classify already calls an MCP server (npm exec, npx, the npx
# cache, "mcp" in the argv); never a tool command (`npx prettier` is not one).
_AGENTS_JOB_MCP_RE='(^|/)npm exec( |$)|(^|/)npx( |$)|/_npx/|mcp'
_agents_env_check AGENTS_JOB_TEST ""
_agents_env_check AGENTS_JOB_BUILD ""
_agents_env_check AGENTS_JOB_SERVER ""
_agents_env_check AGENTS_JOB_BROWSER ""
_agents_env_check AGENTS_JOB_MCP ""
# _agents_job_env — export the patterns the awk programs read (default|yours).
_agents_job_env() {
    export AGENTS_JRE_TEST="$_AGENTS_JOB_TEST_RE${AGENTS_JOB_TEST:+|$AGENTS_JOB_TEST}"
    export AGENTS_JRE_BUILD="$_AGENTS_JOB_BUILD_RE${AGENTS_JOB_BUILD:+|$AGENTS_JOB_BUILD}"
    export AGENTS_JRE_SERVER="$_AGENTS_JOB_SERVER_RE${AGENTS_JOB_SERVER:+|$AGENTS_JOB_SERVER}"
    export AGENTS_JRE_BROWSER="$_AGENTS_JOB_BROWSER_RE${AGENTS_JOB_BROWSER:+|$AGENTS_JOB_BROWSER}"
    export AGENTS_JRE_MCP="$_AGENTS_JOB_MCP_RE${AGENTS_JOB_MCP:+|$AGENTS_JOB_MCP}"
}
_agents_job_env
AGENTS_NAMES="${AGENTS_NAMES:-claude codex agy grok cursor-agent}"  # argv[0] basenames that are agents
AGENTS_DESKTOP="${AGENTS_DESKTOP:-1}"         # 1 watches Codex Desktop & Antigravity IDE conversations; 0 turns it off
_agents_env_check AGENTS_DESKTOP 1
AGENTS_TERMINAL="${AGENTS_TERMINAL:-auto}"    # where open-term opens windows
# Menu bar (SwiftBar plugin): what the title shows, which sections the menu
# has (in this order), its icon, how many top CPU processes the system
# row's submenu lists, and the refresh interval the pack names the plugin file with.
AGENTS_BAR_TITLE="${AGENTS_BAR_TITLE-triage awake}"
AGENTS_BAR_SECTIONS="${AGENTS_BAR_SECTIONS-needs review running parked limits today stale hogs machines awake system}"
# The mark in front of each kind of session, wherever one is listed (glyph.sh
# has the defaults): KIND=GLYPH words replace single ones, "off" shows none.
AGENTS_GLYPHS="${AGENTS_GLYPHS:-}"
# Herdr's labels (herdrlabel.sh): 1 (the default) names each tab after what
# runs in it, rolls up each workspace's sessions in the sidebar ($tuidev_agents) and
# marks agent rows; 0 leaves Herdr's labels alone (`agents herdr reset` puts
# back what it set).
AGENTS_HERDR_NAMES="${AGENTS_HERDR_NAMES:-1}"
_agents_env_check AGENTS_HERDR_NAMES 1
# herdr-core mirrors (hcmirror.sh), experimental: 1 mirrors every agent pane
# of this machine's Herdr into herdr-core while one runs, so Herdr's phone
# app lists them; 0 (the default) mirrors nothing and ends the mirrors an
# earlier sync started (`agents hc run` still works). Off by default because
# a pane takes its mirror's size, and the phone app sets that.
AGENTS_HC_MIRROR="${AGENTS_HC_MIRROR:-0}"
_agents_env_check AGENTS_HC_MIRROR 0
# With mirrors on: 1 (the default) gives a mirrored pane its own size back
# when you focus it at the desk, while the phone still shows it (the
# tuidev.link plugin's pane.focused hook runs `agents hc mirror fit -q`);
# 0 leaves the size to the phone until it lets go. The command by hand fits
# either way.
AGENTS_HC_MIRROR_FIT="${AGENTS_HC_MIRROR_FIT:-1}"
_agents_env_check AGENTS_HC_MIRROR_FIT 1
# The herdr-core pack's job (`agents hc up -q`, hc.sh), at login and every 5
# minutes: 1 (the default) starts a core that is not running; 0 starts
# nothing, so a core you stopped stays down.
AGENTS_HC_UP="${AGENTS_HC_UP:-1}"
_agents_env_check AGENTS_HC_UP 1
# Automatic hosting (hc.sh, `agents hc auto`): 1 hosts a claude or codex typed
# in a Herdr pane in herdr-core by itself (the herdr-core pack's shell
# fragment), so the phone lists it; it starts the plain way whenever that
# cannot work. 0 (the default) leaves every start alone.
AGENTS_HC_AUTO="${AGENTS_HC_AUTO:-0}"
_agents_env_check AGENTS_HC_AUTO 0
AGENTS_BAR_ICON="${AGENTS_BAR_ICON:-terminal}"
AGENTS_BAR_TOP="${AGENTS_BAR_TOP:-3}"
# The menu bar's backstop timer: it refreshes when something changes
# (`agents bar poke`, bar.sh), sooner while a command runs, and else this often.
AGENTS_BAR_REFRESH="${AGENTS_BAR_REFRESH:-1m}"
# SwiftBar at login (macOS): the monitoring pack's LaunchAgent
# (dev.tuidev.swiftbar) runs `agents bar start --login` when you log in, which
# starts SwiftBar unless it runs already. 0 makes that run do nothing, without
# unloading the job: SwiftBar then starts only when you open it (or through
# its own Launch at login setting).
AGENTS_BAR_LOGIN="${AGENTS_BAR_LOGIN:-1}"
_agents_env_check AGENTS_BAR_LOGIN 1
AGENTS_RUN_DIR="${AGENTS_RUN_DIR:-${TUIDEV_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev}/run}"
# History: data, not config, so under XDG_STATE_HOME.
AGENTS_DATA_DIR="${AGENTS_DATA_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tuidev/agents}"

# A process reparented to launchd/init (ppid 1), owned by you, whose argv
# matches one of these EREs is an orphaned agent helper. Add your own here.
# shellcheck disable=SC2034  # read by agents_classify (classify.sh)
AGENTS_ORPHAN_PATTERNS=(
    '(^|/)npm exec( |$)'             # npm exec PKG, how MCP configs start servers
    '(^|/)npx( |$)'
    '/_npx/'                         # anything run from the npx cache
    'chrome-devtools-mcp'
    '(^|/)mcp-server'
    '(^|/)caffeinate( |$)'           # Claude Code's rolling `caffeinate -i -t 300`
    '^([^ ]*/)?(node|bun|deno|uv|uvx|python[0-9.]*) .*mcp'
)
# The Codex app-server daemon: long-lived by design, never stale.
AGENTS_DAEMON_PATTERN='(^|/)codex app-server( |$)'
export AGENTS_DAEMON_PATTERN
# A listener whose binary lives here is an app, a system service or a packaged
# daemon (a `podman machine`'s gvproxy), not a dev server.
# shellcheck disable=SC2034  # read by agents_classify (classify.sh)
AGENTS_SYSTEM_PATTERN='^/(Applications|System|Library|usr/(libexec|sbin|bin))/|\.app/Contents/|^/(opt/homebrew|usr/local|home/linuxbrew/\.linuxbrew)/Cellar/|/libexec/'

# Never stale and never signalled, whatever runs under them: a process whose
# tree holds an agent, an interactive or login shell, or a session supervisor.
AGENTS_SUPERVISOR_NAMES="tmux screen SCREEN zellij herdr pm2 abduco dtach"
AGENTS_SHELL_NAMES="zsh bash fish sh dash ksh tcsh nu"
export AGENTS_SUPERVISOR_NAMES AGENTS_SHELL_NAMES   # read by the awk programs
# Never signalled (kill and term refuse them): the session's own processes and
# your terminal. /System/Applications (Messages, Mail…) stays allowed.
AGENTS_CRITICAL_NAMES="loginwindow Finder Dock WindowServer SystemUIServer ControlCenter launchd Ghostty ghostty Terminal iTerm2 WezTerm wezterm-gui kitty Alacritty alacritty"
AGENTS_CRITICAL_PATH='^/(System/Library|System/Volumes|usr/libexec|usr/sbin|sbin)/'
# A background system service, which settles on its own and which stopping only
# restarts. Narrower than critical: not a terminal, and not a browser's WebKit
# processes under /System, where closing the tab is the answer.
AGENTS_SERVICE_PATH='^/(usr/libexec|usr/sbin|sbin)/|^/System/Library/(CoreServices|PrivateFrameworks|Frameworks/CoreServices\.framework)/'
export AGENTS_CRITICAL_NAMES AGENTS_CRITICAL_PATH AGENTS_SERVICE_PATH   # read by the awk programs

# This process and your uid, and the clock (AGENTS_NOW, read by _agents_now).
# Overridable only by the test harness; the clock of an `agents tsv` refresh
# (_AGENTS_CLOCK) and the locks this run holds (_AGENTS_LOCKS, util.sh) are
# never taken from the environment.
unset _AGENTS_CLOCK _AGENTS_LOCKS
if [[ -n "${AGENTS_TESTING:-}" ]]; then
    AGENTS_SELF="${AGENTS_SELF:-$$}" AGENTS_UID="${AGENTS_UID:-$UID}"
else
    AGENTS_SELF=$$ AGENTS_UID="$UID"
fi

# _agents_is_root — true when running as root (the test harness may say so
# with AGENTS_EUID).
_agents_is_root() {
    local euid="$EUID"
    [[ -z "${AGENTS_TESTING:-}" ]] || euid="${AGENTS_EUID:-$EUID}"
    [[ "$euid" -eq 0 ]]
}

# 1 (the default) lets the hooks stop what they find; 0 turns them off.
AGENTS_HOOK_REAP="${AGENTS_HOOK_REAP:-1}"
_agents_env_check AGENTS_HOOK_REAP 1
# 1 logs each hook run (no command lines) to $AGENTS_DATA_DIR/hooks.log, to
# check on your machine when the hooks fire; off by default.
AGENTS_HOOK_LOG="${AGENTS_HOOK_LOG:-0}"
_agents_env_check AGENTS_HOOK_LOG 0
# Notifications (notify.sh here, and scripts/notify.sh, which reads the same
# two keys from the environment or the file by itself): the hours nothing is
# shown in, as HH:MM-HH:MM (past midnight when the end is the earlier one),
# and the kinds never shown (_AGENTS_NOTIFY_KINDS). Neither silences the
# memory guard's stops or critical memory pressure, or the answer to a click
# of yours in the menu.
AGENTS_NOTIFY_QUIET="${AGENTS_NOTIFY_QUIET:-}"
_agents_env_check AGENTS_NOTIFY_QUIET ""
AGENTS_NOTIFY_OFF="${AGENTS_NOTIFY_OFF:-}"
_agents_env_check AGENTS_NOTIFY_OFF ""
# Your own Claude Code status line, run by `agents statusline` (with the same
# JSON on stdin, its output shown as is) once that has recorded Claude's
# limits: /bin/sh runs it. Empty: agents prints a compact one.
AGENTS_STATUSLINE_CMD="${AGENTS_STATUSLINE_CMD:-}"
# agents_main resets AGENTS_DRY_RUN, so the hook reads the caller's value here.
_AGENTS_HOOK_DRY="${AGENTS_DRY_RUN:-false}"

# _agents_conf_line KEY VALUE — REPLY: the line that sets it, quoted only when
# the value needs it (a space, a #, anything the file's reader would cut).
_agents_conf_line() {
    if [[ "$2" =~ ^[A-Za-z0-9_./:@%+,~=-]*$ ]]; then REPLY="$1=$2"; else REPLY="$1=\"$2\""; fi
}

# _agents_conf_template — a whole agents.conf on stdout: every key commented
# out at its default, grouped, with one line about each. What `agents config
# --edit` writes when there is no file yet (the monitoring pack places a
# longer one, configs/agents/agents.conf). The table below is
# "KEY|DEFAULT|what it does", a "# Title" line starting each group;
# test_agents_config.sh fails for a key of _AGENTS_CONF_KEYS it lacks, one it
# has that the reader refuses, and a default that is not the one in effect.
_agents_conf_template() {
    local key def text t='~'
    printf '%s\n' "# ${AGENTS_CONF/#"$HOME"/$t}: settings for \`agents\` and its menu bar item." \
        "#" \
        "# Every KEY=value below is a default, commented out. To change one, remove" \
        "# the \"# \" in front of it and edit the value, or run" \
        "# \`agents config set KEY VALUE\` (the menu's Settings does). One per line;" \
        "# quotes are optional. The file is read, never run: an unknown key or a" \
        "# malformed value is reported and ignored. \`agents config\` prints what is" \
        "# in effect, and the same names in the environment win over this file."
    while IFS='|' read -r key def text; do
        case "$key" in
            "")   continue ;;
            "#"*) printf '\n# --- %s ---\n' "${key#\# }" ;;
            *)    _agents_conf_line "$key" "$def"
                  printf '\n# %s\n# %s\n' "$text" "$REPLY" ;;
        esac
    done <<'EOF'
# Sessions: what counts, and when one needs a look
AGENTS_NAMES|claude codex agy grok cursor-agent|Process names (argv[0] basenames) that count as agent sessions.
AGENTS_DESKTOP|1|1 also watches desktop app conversations (Codex Desktop, Antigravity); 0 does not.
AGENTS_PARKED_MIN|60|Minutes a finished session stays "to review" before it counts as parked.
AGENTS_TOOL_LONG|20|Minutes before a command a session runs is flagged as long-running.
AGENTS_LS_TOOLS|5|Commands listed under each session in `agents ls`.
AGENTS_WAIT_STUCK|60|Minutes before a polling loop on a quiet file is flagged as stuck; 0 never flags one.
AGENTS_NO_HERDR||1 never asks Herdr for agent status.
# Hogs: processes eating CPU
AGENTS_HOG_PCT|50|Lifetime-average CPU% that makes a long-running process a hog.
AGENTS_HOG_MIN|30|Minutes a process must have run before that average counts.
AGENTS_HOG_NOW|90|Current CPU% that makes a process outside every agent tree a hog.
AGENTS_HOG_SUSTAIN|3|Minutes it must hold AGENTS_HOG_NOW; 0 takes one reading.
AGENTS_HOG_TOP|5|How many hogs are listed.
# Cleaning up
AGENTS_GRACE|3|Seconds between SIGTERM and SIGKILL when a tree is stopped.
AGENTS_AUTO_REAP|0|1 stops the leftovers of ended sessions without asking (never a server, never a long command).
AGENTS_HOOK_REAP|1|1 lets the Claude Code hooks stop what a finished subagent or a cleared session left running.
AGENTS_HOOK_LOG|0|1 logs each hook run to hooks.log in the data directory.
# Notifications
AGENTS_NOTIFY_QUIET||Hours no notification is shown in, as 22:00-07:00; a stop by the memory guard still is.
AGENTS_NOTIFY_OFF||Kinds never shown, space-separated: permission idle teammate done update cleanup memory.
# Memory guard (`agents mem`)
AGENTS_MEM_GUARD|kill|kill warns about and stops a runaway in an agent tree; warn only warns; off does neither.
AGENTS_MEM_WARN|8|GB a process in an agent tree may hold before it gets a warning.
AGENTS_MEM_KILL|0|GB at which a process in an agent tree is stopped; 0 is half the RAM.
AGENTS_MEM_RATE|200|MB/s of growth that gets a process in an agent tree a warning.
AGENTS_MEM_POLL|5|Seconds between the guard's looks while something needs watching.
AGENTS_MEM_IDLE|20|Seconds between its looks otherwise.
AGENTS_MEM_IGNORE||Programs whose size warnings stay quiet, by name, comma-separated (agents mem mute adds one with a ceiling).
# Keep awake
AGENTS_AWAKE_POLL|60|Seconds between `agents awake agents` checking that an agent still runs.
AGENTS_LID|1|1 offers "Lid closed too" under Awake in the menu (macOS); 0 hides it.
AGENTS_LID_MAX|8h|The longest `agents awake lid` may run (30m, 3h, 8h).
AGENTS_LID_MIN_BATTERY|20|Battery % (off AC) below which lid sleep is turned back on.
# History, reports and usage limits
AGENTS_HISTORY|1|1 keeps a local history for `agents report` (names only, nothing leaves this machine); 0 records nothing.
AGENTS_HISTORY_DAYS|30|Days of history kept.
AGENTS_SAMPLER|1|1 lets the pack's job take a sample once a minute, with or without the menu; 0 makes it do nothing.
AGENTS_PRICES|~/.config/tuidev/agents-prices.tsv|Your own API prices for the reports' cost (a file); off shows no cost.
AGENTS_STATUSLINE_CMD||Your own Claude Code status line command, run by `agents statusline`; empty prints a compact one.
# Job types: an extended regex added to each job's built-in patterns
AGENTS_JOB_TEST||Commands that count as tests.
AGENTS_JOB_BUILD||Commands that count as builds.
AGENTS_JOB_SERVER||Commands that count as dev servers.
AGENTS_JOB_BROWSER||Commands that count as headless browsers.
AGENTS_JOB_MCP||Commands that count as MCP servers.
# Other machines and Herdr
AGENTS_LINK|1|1 opens here what you click in a Herdr pane of another machine (`agents link`); 0 turns the watcher off.
AGENTS_REMOTE_HOSTS||ssh hosts that count as your machines besides the ones saved in Herdr, space-separated.
AGENTS_REX_HOSTS|1|1 counts the hosts Rex knows as your machines; 0 leaves them out.
AGENTS_HERDR_NAMES|1|1 names Herdr's tabs after what runs in them; 0 leaves Herdr's labels alone.
AGENTS_HC_MIRROR|0|1 mirrors every agent pane into herdr-core for Herdr's phone app (experimental).
AGENTS_HC_MIRROR_FIT|1|1 gives a mirrored pane its own size back when you focus it at the desk.
AGENTS_HC_UP|1|1 lets the herdr-core pack's job start a core that is not running; 0 starts nothing.
AGENTS_HC_AUTO|0|1 hosts a claude or codex typed in a Herdr pane in herdr-core by itself.
# Look: colors, marks and the terminal
AGENTS_THEME|auto|auto, ansi, none, or a palette's name (catppuccin-mocha, tokyo-night).
AGENTS_COLOR_NEED||The color of what needs you, as a palette key or #rrggbb; empty takes the theme's.
AGENTS_COLOR_DONE||The color of what is finished.
AGENTS_COLOR_RUN||The color of what is working.
AGENTS_COLOR_WARN||The color of warnings.
AGENTS_COLOR_DIM||The color of dim text; empty is the terminal's own faint text.
AGENTS_COLOR_ACCENT||The accent color.
AGENTS_GLYPHS||The mark of each kind of session, as KIND=GLYPH words (codex=C); off shows none.
AGENTS_TERMINAL|auto|The terminal the menu opens windows in: auto, ghostty, iterm, terminal, wezterm or kitty.
# Menu bar (SwiftBar, macOS)
AGENTS_BAR_TITLE|triage awake|What the title shows: triage count cpu mem load battery thermal temp awake warn limit.
AGENTS_BAR_SECTIONS|needs review running parked limits today stale hogs machines awake system|The menu's sections, in this order.
AGENTS_BAR_ICON|terminal|The title's SF Symbol.
AGENTS_BAR_TOP|3|How many of the busiest processes the system row lists; 0 lists none.
AGENTS_BAR_REFRESH|1m|How often the menu refreshes when nothing asks it to (`tuidev update --configs` applies a change).
AGENTS_BAR_LOGIN|1|1 starts SwiftBar when you log in; 0 leaves that to you.
EOF
}

# _agents_conf_real — REPLY: the file AGENTS_CONF names, through its symlinks
# (a link into your dotfiles stays a link: the write goes to its target).
_agents_conf_real() {
    local f="$AGENTS_CONF" to n=0
    while [[ -L "$f" && $n -lt 16 ]]; do
        to="$(readlink "$f")" || break
        case "$to" in /*) f="$to" ;; *) f="${f%/*}/$to" ;; esac
        n=$((n + 1))
    done
    REPLY="$f"
}

# _agents_conf_create FILE — FILE from the template, when there is none.
_agents_conf_create() {
    local dir="${1%/*}"
    [[ ! -e "$1" ]] || return 0
    { [[ -d "$dir" ]] || mkdir -p "$dir"; } 2>/dev/null \
        && { _agents_conf_template > "$1"; } 2>/dev/null && return 0
    echo "agents: cannot create $1" >&2
    return 1
}

# _agents_conf_set KEY VALUE — `agents config set`: one setting changed in
# agents.conf, and nothing else in it. Only a key the file may set, with a
# value of its shape; the file is changed under a lock (_agents_conf_write),
# so two sets at once (two clicks in the menu) never lose one. Then what the
# change needs to take effect: the memory guard is restarted for an
# AGENTS_MEM_* or AGENTS_NOTIFY_* key (it reads the file when it starts, and
# its warnings follow the notification settings).
_agents_conf_set() {
    local key="${1:-}" val="${2-}" lock rc=0
    [[ $# -eq 2 ]] || { echo "usage: agents config set KEY VALUE" >&2; return 2; }
    case " $_AGENTS_CONF_KEYS " in
        *" $key "*) ;;
        *) echo "agents: $key is not a setting ('agents config' lists them)" >&2; return 2 ;;
    esac
    if [[ "$val" == *$'\n'* ]] || ! _agents_conf_valid "$key" "$val"; then
        echo "agents: bad value for $key ('$val')" >&2; return 2
    fi
    lock="$AGENTS_RUN_DIR/agents.conf.lock"
    if ! { mkdir -p "$AGENTS_RUN_DIR" 2>/dev/null && _agents_lock "$lock" 100 0.05; }; then
        if [[ -d "$lock" ]]; then echo "agents: another agents is changing the settings; try again" >&2
        else echo "agents: cannot write in $AGENTS_RUN_DIR (inside a sandbox? run it in your own terminal)" >&2; fi
        return 1
    fi
    _agents_conf_write "$key" "$val" || rc=$?
    _agents_unlock "$lock"
    [[ $rc -eq 0 || $rc -eq 3 ]] || return "$rc"
    # The environment wins over the file (agents_conf_load): without a word,
    # the change would look lost.
    if [[ "$(declare -p "$key" 2>/dev/null)" =~ ^declare\ -[a-zA-Z]*x && "${!key}" != "$val" ]]; then
        echo "agents: $key=${!key} in the environment wins over the file; unset it there for this to apply" >&2
    fi
    [[ $rc -eq 0 ]] || return 0
    # This process read the old file: what applies the change starts again.
    case "$key" in
        AGENTS_MEM_*|AGENTS_NOTIFY_*)
            if declare -F _agents_mem_unit >/dev/null && [[ -f "$(_agents_mem_unit)" ]]; then
                "${BASH:-bash}" "$AGENTS_PATH" mem restart >/dev/null 2>&1 \
                    || echo "agents: the memory guard did not restart: agents mem restart" >&2
            fi ;;
        AGENTS_LINK|AGENTS_REMOTE_HOSTS) echo "agents link restart applies it to the link watcher" ;;
        AGENTS_BAR_REFRESH)              echo "tuidev update --configs renames the menu plugin to match" ;;
    esac
    return 0
}

# _agents_conf_set_told KEY VALUE — `config set KEY VALUE --notify`, a
# Settings switch in the menu, whose click has no terminal: what went wrong
# (a file that cannot be written, a value the environment overrides) is also
# one notification, an answer to the click (quiet hours never hold it back).
# Nothing more when the change went through.
_agents_conf_set_told() {
    local err rc=0
    { err="$(_agents_conf_set "$1" "$2" 2>&1 >&3 3>&-)" || rc=$?; } 3>&1
    [[ -n "$err" || $rc -eq 0 ]] || err="agents: nothing changed"
    [[ -n "$err" ]] || return 0
    printf '%s\n' "$err" >&2
    err="${err%%$'\n'*}"; err="${err#agents: }"
    if [[ $rc -ne 0 ]]; then err="$1 not changed: $err"
    else err="$(tr '[:lower:]' '[:upper:]' <<<"${err:0:1}")${err:1}"; fi
    if declare -F _agents_notify >/dev/null; then
        AGENTS_NOTIFY=true _AGENTS_NOTIFY_KIND=action _agents_notify "$err"
    fi
    return "$rc"
}

# _agents_conf_write KEY VALUE — the file's part of _agents_conf_set, under
# its lock: from the read to the rename. The line that sets KEY now is
# replaced; else the new line goes right under the commented default that
# documents the key; else at the end. Written beside the file (its mode
# kept), read back with the file's own reader, and only then renamed over
# it: a reader never sees half a file, and a line that would not read back as
# VALUE is never written. 3 when the file says VALUE already, however it is
# written (quoted or not, with a comment after it): nothing written. A
# trailing " # comment" on the line replaced is kept: on the line, or right
# above it when the new value needs quotes (a comment after a quoted value
# would not read back).
_agents_conf_write() {
    local key="$1" val="$2" file line new tmp t='~' n=0 i at=-1 doc=-1 old cut note=""
    local lines=()
    _agents_conf_real; file="$REPLY"
    _agents_conf_create "$file" || return 1
    [[ -f "$file" && -r "$file" && -w "$file" && -w "${file%/*}" ]] \
        || { echo "agents: cannot write ${file/#"$HOME"/$t}" >&2; return 1; }
    _agents_conf_line "$key" "$val"; new="$REPLY"
    while IFS= read -r line || [[ -n "$line" ]]; do
        lines[n]="$line"
        if [[ $at -lt 0 && "$line" =~ ^[[:space:]]*$key= ]]; then at=$n
        elif [[ $doc -lt 0 && "$line" =~ ^[[:space:]]*#[[:space:]]*$key= ]]; then doc=$n; fi
        n=$((n + 1))
    done < "$file"
    if [[ $at -ge 0 ]]; then
        old="${lines[at]#*=}"
        _agents_conf_unquote "$old"
        if [[ "$REPLY" == "$val" ]]; then
            printf '%s (already in %s)\n' "$new" "${file/#"$HOME"/$t}"
            return 3
        fi
        case "$old" in
            \"*\"|\'*\') ;;
            *[[:space:]]#*)
               cut="${old%%[[:space:]]#*}"; cut="${cut%"${cut##*[![:space:]]}"}"
               note="${old#"$cut"}" ;;
        esac
        if [[ -n "$note" && "$new" == "$key=$val" ]]; then new+="$note"
        elif [[ -n "$note" ]]; then new="${note#"${note%%[![:space:]]*}"}"$'\n'"$new"; fi
    fi
    tmp="$file.tmp.$$"
    # cp -p: the copy has the file's mode; then its new contents go into it.
    if ! cp -p "$file" "$tmp" 2>/dev/null || ! {
        for ((i = 0; i < n; i++)); do
            if [[ $i -eq $at ]]; then printf '%s\n' "$new"; else printf '%s\n' "${lines[i]}"; fi
            [[ $at -ge 0 || $i -ne $doc ]] || printf '%s\n' "$new"
        done
        [[ $at -ge 0 || $doc -ge 0 ]] || printf '%s\n' "$new"
    } > "$tmp"; then
        rm -f "$tmp"
        echo "agents: cannot write ${file/#"$HOME"/$t}" >&2; return 1
    fi
    # Read back in a shell of its own, with the key unset: as a fresh run would.
    if ! ( unset "$key"; agents_conf_load "$tmp" 2>/dev/null; [[ -n "${!key+set}" && "${!key}" == "$val" ]] ); then
        rm -f "$tmp"
        echo "agents: $key='$val' would not read back from ${file/#"$HOME"/$t}; nothing changed" >&2; return 1
    fi
    mv -f "$tmp" "$file" || { rm -f "$tmp"; echo "agents: cannot replace ${file/#"$HOME"/$t}" >&2; return 1; }
    printf '%s (in %s)\n' "$new" "${file/#"$HOME"/$t}"
}

# _agents_conf_edit FILE — open FILE to edit: $VISUAL, else $EDITOR (either
# may carry options: "code -w"), else macOS's text editor (open -t), else vi.
# Without a terminal on macOS (the menu's click) it is open -t whatever they
# say: vim there would have no screen to draw on.
_agents_conf_tty() { [[ -t 0 && -t 1 ]]; }
_agents_conf_edit() {
    local ed="${VISUAL:-${EDITOR:-}}" mac=""
    [[ "$(uname)" != Darwin ]] || mac=1
    if [[ -n "$mac" ]] && { [[ -z "$ed" ]] || ! _agents_conf_tty; }; then
        open -t "$1"
        return
    fi
    # shellcheck disable=SC2086  # an editor's own options are words
    ${ed:-vi} "$1"
}

# agents_config [--edit | --template | get KEY | set KEY VALUE] — the
# effective settings and where they came from; --edit opens the file to edit
# (_agents_conf_edit; made from the template first when there is none);
# --template prints that template; get prints one value; set changes one in
# the file (--notify after its value: the menu's click, _agents_conf_set_told).
agents_config() {
    local key
    case "${1:-}" in
        "") ;;
        --edit|--template)
            [[ $# -eq 1 ]] || { echo "usage: agents config [--edit | --template | get KEY | set KEY VALUE]" >&2; return 2; } ;;
    esac
    case "${1:-}" in
        "") ;;
        --edit)
            _agents_conf_create "$AGENTS_CONF" || return 1
            _agents_conf_edit "$AGENTS_CONF"
            return ;;
        --template) _agents_conf_template; return ;;
        set)        shift
                    if [[ $# -eq 3 && "$3" == --notify ]]; then _agents_conf_set_told "$1" "$2"; return; fi
                    _agents_conf_set "$@"; return ;;
        get)        key="${2:-}"
                    case " $_AGENTS_CONF_KEYS " in
                        *" $key "*) [[ $# -ne 2 ]] || { printf '%s\n' "${!key-}"; return 0; } ;;
                    esac
                    echo "usage: agents config get KEY ('agents config' lists the keys)" >&2; return 2 ;;
        *)          echo "usage: agents config [--edit | --template | get KEY | set KEY VALUE]" >&2; return 2 ;;
    esac
    if [[ -r "$AGENTS_CONF" ]]; then echo "# $AGENTS_CONF"; else echo "# $AGENTS_CONF (absent: defaults)"; fi
    for key in $_AGENTS_CONF_KEYS; do
        printf '%s=%s\n' "$key" "${!key-}"
    done
}
