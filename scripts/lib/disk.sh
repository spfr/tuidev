#!/bin/bash
# scripts/lib/disk.sh — what developer and agent work has left on disk: the
# caches, stores, runtimes, VM disks, transcripts and build trees, each with
# its size, a verdict, what it is, why it has that verdict, what reclaiming it
# costs, and the command that reclaims it.
#
# disk_collect finds the items and measures them (one du each, a few at a
# time), saying on stderr what it looks at and how; disk_report prints them
# grouped by verdict; disk_explain prints one in full; disk_json prints one
# object for an agent planning a cleanup; disk_apply prints a plan, then asks
# before each of the tools' own cleanup commands, and logs what it ran.
#
# Safety, enforced here (and tested in test_disk.sh and test_disk_fix.sh). The rule when in doubt
# is to offer nothing: an item that cannot be shown safe is report-only.
#   - Reading writes nothing under $HOME: no tool that writes when asked is
#     run (go, pnpm, fnm), npm runs with its debug log off, uv with
#     --no-cache, git with --no-optional-locks and core.fsmonitor off.
#   - disk_apply and disk_pick are the only paths that change anything, and
#     every item has one tier (_disk_class; the tiers and who may say yes to
#     each are scripts/lib/fix.sh's, the same in tuidev perf, mem and tune):
#       SAFE     a tool's own cache command from a fixed list (_disk_allowed):
#                the caches of go (build), npm, pnpm, bun, uv, pip, CocoaPods,
#                deno, yarn and cypress. Never rm. --fix asks; --fix --yes
#                runs them.
#       CONFIRM  what frees real space or cannot be undone: fnm uninstall and
#                uv python uninstall of a superseded runtime, and a fixed list
#                of heavier cleanups (_disk_offerable_tier2): other tools' own
#                commands (_disk_allowed_heavy: brew cleanup, go clean
#                -modcache, pnpm store prune when ~/.npmrc exists, playwright
#                uninstall, dangling container images, unavailable simulators)
#                and rm of named cache folders, of an idle repo's ignored
#                build folders, of fnm's dead links, and git worktree remove
#                of a clean, idle worktree. Only after a yes typed at a
#                terminal, one at a time: --yes never runs one.
#       NEVER    everything else: a `yours` item (a worktree or repo that
#                holds work, transcripts, VM disks, volumes), another tool's
#                storage, a folder git does not ignore. Listed with the
#                reason; nothing here runs a command for one.
#   - _disk_fix_reason decides, for the report, the JSON and the run alike,
#     whether an item may run now: a block (global npm packages in a Node
#     version, a venv on a Python, a pnpm store that cannot be confirmed, a
#     container engine that is not this machine's), the path (inside $HOME,
#     not $HOME, /, a symlink or a repo root), and what uses it (its tool
#     running, a fresh write, a process from it or working in it, a running
#     shell's fnm link). Right before each command, after the yes, it is
#     asked again with a fresh process table, and a runtime's block, a
#     worktree's git state and a build folder's ignore rule are worked out
#     again from the disk.
#   - Each command is asked for separately, default No (fix_ask: y, N, a for
#     every SAFE one left, q to stop); without a terminal nothing is asked,
#     and nothing runs unless --yes says so, which covers SAFE alone
#     (fix_allows, the one gate, asked in _disk_run_plan for every item).
#   - Each command run is logged (perf_log, $TUIDEV_STATE_DIR/disk.log) with
#     the bytes before and after, measured with du, and how to get it back;
#     a failure stops that item only.
#
# It is not a Mac cleaner: no app leftovers, browser or system caches,
# Downloads or Trash. Only what dev tools and agents leave behind.
#
# Called by scripts/disk.sh (`make disk`). Source after ui.sh; it sources
# perf.sh (the code folders, the go and pnpm locations, sizes, the log) and
# fnm.sh. Honors DRY_RUN.
#
# Verdicts, one word each:
#   regenerable  a cache a tool rebuilds; safe to clear
#   stale        superseded or unused; safe after a look
#   managed      another tool owns the cleanup; its command is printed
#   yours        never offered for deletion; listed when large, as information
#
# Settings (environment):
#   TUIDEV_PERF_DIRS        extra code folders, colon-separated (shared with perf)
#   TUIDEV_DISK_STALE_DAYS  days without a change before a repo's build output
#                           or a worktree is stale (30)
#   TUIDEV_DISK_DEPTH       how deep to look for repos in a code folder (4)
#   TUIDEV_DISK_JOBS        du processes at a time (8)

_DISK_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./perf.sh disable=SC1091
declare -F perf_code_dirs >/dev/null || . "$_DISK_LIB_DIR/perf.sh"
# shellcheck source=./fnm.sh disable=SC1091
. "$_DISK_LIB_DIR/fnm.sh"

# One item per index, across parallel arrays (bash 3.2). KB is du's size.
# WHAT, WHY and COST explain it; RECLAIM is the command a person would run;
# FIX, when set, is the tool's own cleanup command disk_apply may run (words,
# no paths, except a worktree's, which come from REPO and PATH); BLOCK, when
# set, is why --fix must not offer it even so. VERDICT `active` marks build
# output of a repo in use: counted, never listed.
DISK_ID=()
DISK_LABEL=()
DISK_PATH=()
DISK_KB=()
DISK_VERDICT=()
DISK_WHAT=()
DISK_WHY=()
DISK_COST=()
DISK_RECLAIM=()
DISK_FIX=()
DISK_REPO=()
DISK_BLOCK=()
DISK_TIER=()
DISK_HEAVY_KIND=()
DISK_HEAVY_TARGET=()
DISK_HEAVY_WARN=()
DISK_ACTIVE_REPOS=0
DISK_REPO_ACTIVE=0
DISK_FREE_BYTES=0
DISK_TOTAL_BYTES=0
_DISK_SEEN=$'\n'

# What the report and the JSON list: items from DISK_MIN_KB up (scripts/disk.sh
# sets it from --min), and `yours` items only from DISK_YOURS_MIN_KB, 1 GB
# unless --min names a size.
DISK_MIN_KB=102400
DISK_YOURS_MIN_KB=1048576

# Set by scripts/disk.sh: progress on stderr (and "not present" lines with
# DISK_VERBOSE). Whether there is a terminal and whether --yes was given are
# fix.sh's (FIX_TTY, fix_begin).
DISK_PROGRESS=false
DISK_VERBOSE=false

# The fd to find repos with: `auto` looks for fd or fdfind, empty uses find.
# Tests set it.
DISK_FD="${DISK_FD-auto}"

# The ignored folders a worktree may hold and still be removed: build output
# and caches a build or test run recreates. Anything else ignored (a local
# database, a .env, notes, a .venv, which often cannot be rebuilt exactly)
# makes the worktree yours.
DISK_BUILD_DIRS="node_modules target dist .next .turbo __pycache__ .pytest_cache coverage"

# Where the working folders of processes are read on Linux; tests point it at
# a fixture. Without it (macOS) they come from lsof.
DISK_PROC="${DISK_PROC:-/proc}"

# The process table (`PID ARGS` lines), read once per collect and again
# before each command; DISK_PS_OK=false when it could not be read, and then
# nothing that depends on it is offered.
DISK_PS=""
DISK_PS_OK=false
# Every venv found (`PYVENV_CFG<TAB>HOME` lines), and whether the search ran
# (not with --quick, and only when a Python is a candidate).
DISK_VENVS=""
DISK_VENVS_SCANNED=false
DISK_QUICK=false

# disk_parse_size SIZE — SIZE (100M, 1.5G, 500MB, 1GiB, 0; plain numbers are
# bytes) in KB; returns 1 when it is not a size.
disk_parse_size() {
    printf '%s\n' "$1" | awk '{
        s = toupper($0); sub(/I?B$/, "", s)
        if (s !~ /^[0-9]+(\.[0-9]+)?[KMGT]?$/) exit 1
        n = s + 0; u = s; sub(/^[0-9.]+/, "", u); m = 1 / 1024
        if (u == "K") m = 1; else if (u == "M") m = 1024; else if (u == "G") m = 1048576; else if (u == "T") m = 1073741824
        printf "%.0f\n", n * m
    }'
}

# _disk_git ARGS... — git that never writes while reading: no optional locks
# (status leaves the index alone), no fsmonitor daemon or hook started.
_disk_git() { git -c core.fsmonitor=false --no-optional-locks "$@"; }

# _disk_say TEXT — a progress line on stderr; --json stays clean.
_disk_say() { if [[ "$DISK_PROGRESS" == true ]]; then echo "  $1" >&2; fi; return 0; }
# _disk_step TEXT — one line per stage of the scan, also when DISK_PROGRESS is
# "brief" (the default of scripts/disk.sh; --verbose turns the lines above on).
_disk_step() {
    case "$DISK_PROGRESS" in true|brief) echo "  $1" >&2 ;; esac
    return 0
}

# _disk_add ID LABEL PATH VERDICT WHAT WHY COST RECLAIM [FIX [KB [REPO]]] —
# once per path; says on stderr what it found and how it will be measured.
_disk_add() {
    case "$_DISK_SEEN" in *$'\n'"$3"$'\n'*) return 0 ;; esac
    _DISK_SEEN="$_DISK_SEEN$3"$'\n'
    DISK_ID+=("$1")
    DISK_LABEL+=("$2")
    DISK_PATH+=("$3")
    DISK_VERDICT+=("$4")
    DISK_WHAT+=("$5")
    DISK_WHY+=("$6")
    DISK_COST+=("$7")
    DISK_RECLAIM+=("$8")
    DISK_FIX+=("${9:-}")
    DISK_KB+=("${10:-}")
    DISK_REPO+=("${11:-}")
    DISK_BLOCK+=("")
    if [[ -n "${9:-}" ]]; then
        DISK_TIER+=(1)
    else
        DISK_TIER+=("")
    fi
    DISK_HEAVY_KIND+=("")
    DISK_HEAVY_TARGET+=("")
    DISK_HEAVY_WARN+=("")
    if [[ -n "${10:-}" ]]; then
        _disk_say "$2: $(_perf_tilde "$3") (size from its own tool)"
    else
        _disk_say "$2: $(_perf_tilde "$3") (du -sk $(_disk_q "$3"))"
    fi
    return 0
}

# _disk_block REASON — the item just added must not be offered: REASON says why.
_disk_block() { DISK_BLOCK[${#DISK_BLOCK[@]} - 1]="$1"; }

# _disk_set_heavy ID KIND TARGET [WARN] — mark the item just added as a CONFIRM
# (heavy) cleanup when its ID matches ID and it is not already SAFE.
# Checking ID prevents clobbering the previous item when an optional cache dir
# was absent and _disk_cache returned early. A tool's command (KIND cmd) is
# never set on a stale item: that tool is gone, so it cannot run, and what it
# left stays report-only with its rm line.
_disk_set_heavy() {
    local want_id="$1" idx=$((${#DISK_ID[@]} - 1))
    (( idx >= 0 )) || return 0
    [[ "${DISK_ID[$idx]}" == "$want_id" ]] || return 0
    [[ "$2" != cmd || "${DISK_VERDICT[$idx]}" != stale ]] || return 0
    [[ "${DISK_TIER[$idx]}" == 1 ]] || DISK_TIER[idx]=2
    DISK_HEAVY_KIND[idx]="$2"
    DISK_HEAVY_TARGET[idx]="$3"
    DISK_HEAVY_WARN[idx]="${4:-}"
}

# _disk_absent LABEL PATH — a place looked at and not there (--verbose).
_disk_absent() {
    if [[ "$DISK_VERBOSE" == true ]]; then _disk_say "not present: $1 ($(_perf_tilde "$2"))"; fi
    return 0
}

# _disk_q PATH — PATH for a command line, quoted for the shell, with $HOME
# written as ~ (outside the quoting, so the shell still expands it).
# shellcheck disable=SC2088  # a literal ~ is the point
_disk_q() {
    local hs
    hs="$(printf '%s' "$HOME" | tr -s /)"   # as _perf_tilde: a doubled slash in $HOME
    case "$1" in
        "$HOME"/*) printf '~/%q\n' "${1#"$HOME"/}" ;;
        "$hs"/*)   printf '~/%q\n' "${1#"$hs"/}" ;;
        *)         printf '%q\n' "$1" ;;
    esac
}

# _disk_home_path PATH — PATH under $HOME as $HOME spells it: git prints
# worktree paths resolved, which differ when the home folder is a symlink.
_DISK_HOME_REAL=""
_disk_home_path() {
    if [[ -n "$_DISK_HOME_REAL" && "$_DISK_HOME_REAL" != "$HOME" && "$1" == "$_DISK_HOME_REAL"/* ]]; then
        printf '%s\n' "$HOME/${1#"$_DISK_HOME_REAL"/}"
    else
        printf '%s\n' "$1"
    fi
}

_disk_mtime() { _stat_fmt '%Y' '%m' "$1" 2>/dev/null || true; }

# _disk_written PATH — when anything in PATH (two levels deep) was last
# written, in words.
_disk_written() {
    local spec
    for spec in "-mmin -60:in the last hour" "-mtime -1:in the last day" "-mtime -7:in the last week" \
        "-mtime -30:in the last month" "-mtime -90:in the last 3 months"; do
        # shellcheck disable=SC2086  # the test is two words on purpose
        if [[ -n "$(find "$1" -maxdepth 2 ${spec%%:*} -print 2>/dev/null | head -n 1)" ]]; then
            echo "written to ${spec#*:}"
            return 0
        fi
    done
    echo "nothing in it written to in 3 months"
}

_disk_cache_home() {
    if is_macos; then echo "$HOME/Library/Caches"; else echo "${XDG_CACHE_HOME:-$HOME/.cache}"; fi
}

# _disk_ask TOOL ARGS... — the first line TOOL prints, run from $HOME;
# nothing when TOOL is missing or fails. Only for tools that write nothing
# when asked (checked: uv cache dir, pip3 cache dir, brew --cache, and npm
# with npm_config_logs_max=0).
_disk_ask() {
    command_exists "$1" || return 0
    (cd "$HOME" && "$@" 2>/dev/null) | awk 'NF { print; exit }' || true
}

# _disk_yarn_local — whether the yarn on PATH runs without a download. A
# corepack shim fetches its yarn when none is cached (and asks first, unseen
# while the output is captured), so a shim counts only when corepack already
# holds a yarn; the command then runs with COREPACK_ENABLE_NETWORK=0 too.
_disk_yarn_local() {
    local y h
    y="$(command -v yarn 2>/dev/null)" || return 1
    [[ -n "$y" ]] || return 1
    if grep -q corepack "$y" 2>/dev/null || [[ "$(cd "$(dirname "$y")" 2>/dev/null && ls -l "$(basename "$y")" 2>/dev/null)" == *corepack* ]]; then
        h="${COREPACK_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/node/corepack}"
        for y in "$h"/v1/yarn/* "$h"/yarn/*; do
            [[ -e "$y" ]] && return 0
        done
        return 1
    fi
    return 0
}

# _disk_cache ID LABEL TOOL OWNER FROM PATH WHAT COST RECLAIM [FIX] — a cache
# OWNER rebuilds. FROM says how PATH was found. With TOOL gone, what it left
# is stale and report-only.
_disk_cache() {
    local path="$6"
    if [[ -z "$path" || ! -d "$path" ]]; then
        _disk_absent "$2" "${path:-?}"
        return 0
    fi
    [[ -z "$5" ]] || _disk_say "$2: found with $5"
    if [[ -n "$3" ]] && ! command_exists "$3"; then
        _disk_add "$1" "$2" "$path" stale "$7" "$3 is not installed any more, so nothing uses this; $(_disk_written "$path")" \
            "nothing: $3 is gone" "rm -rf $(_disk_q "$path")"
        return 0
    fi
    _disk_add "$1" "$2" "$path" regenerable "$7" "a cache $4 owns and rebuilds; $(_disk_written "$path")" "$8" "$9" "${10:-}"
}

# ----------------------------------------------------------------------------
# What to look at
# ----------------------------------------------------------------------------

_disk_scan_caches() {
    local c p n d
    c="$(_disk_cache_home)"
    _disk_cache go-build "Go build cache" go go "GOCACHE, go's env file or its default (go is not run)" "$(perf_go_env GOCACHE)" \
        "Compiled Go packages, kept so the next build can skip compiling them." \
        "the next build recompiles every package it needs: minutes on a large module" "go clean -cache" "go clean -cache"
    # Report only in SAFE: the module cache also holds the Go toolchains
    # GOTOOLCHAIN downloaded and private modules that may need credentials to
    # fetch again. Offered in CONFIRM (--fix asks at a terminal) with explicit warning.
    _disk_cache go-mod "Go module cache" go go "GOMODCACHE, GOPATH, go's env file or its default (go is not run)" "$(perf_go_env GOMODCACHE)" \
        "Every Go module version any build downloaded, and the Go toolchains GOTOOLCHAIN fetched." \
        "every module downloads again (network, minutes), toolchains too, and a private module needs your credentials to fetch" \
        "go clean -modcache"
    _disk_set_heavy go-mod cmd "go clean -modcache" "re-downloads all modules and GOTOOLCHAINs (private modules need credentials)"
    p="$(perf_npm_cache)"
    _disk_cache npm "npm cache" npm npm "npm_config_cache, or npm config get cache (its debug log off) only when ~/.npm exists: npm creates the folder it names" "${p:-$HOME/.npm}/_cacache" \
        "Package tarballs npm downloaded, kept for the next install." \
        "the next npm install downloads packages again" "npm cache clean --force" "npm cache clean --force"
    # npm cache clean leaves _npx alone; MCP servers started with npx run from it.
    _disk_cache npx "npx packages" npm npm "" "${p:-$HOME/.npm}/_npx" \
        "Packages npx downloaded to run a command once, kept for the next run. MCP servers started with npx run from here." \
        "the next npx run downloads its package again; restart MCP servers started with npx afterwards" \
        "rm -rf $(_disk_q "${p:-$HOME/.npm}/_npx")"
    _disk_set_heavy npx dir "${p:-$HOME/.npm}/_npx" "restart any MCP server running via npx after clearing"
    _disk_cache pnpm "pnpm store" pnpm pnpm "npm_config_store_dir, store-dir in pnpm's rc, or pnpm's default (pnpm is not run: it writes when asked; ~/.npmrc is not read: it holds tokens)" "$(perf_pnpm_store)" \
        "Every package your projects' node_modules link to; prune removes only what no project uses, so it frees less than this." \
        "little: only packages no project links to go; an install fetches them again if needed. A store-dir in a project's own .npmrc is not seen" \
        "pnpm store prune" "pnpm store prune"
    # pnpm store prune acts on the store pnpm is configured with. ~/.npmrc can
    # name another one and is never read (it holds registry tokens), so its
    # presence alone holds SAFE prune back unless the environment names the store;
    # CONFIRM still offers it with an explicit privacy/store warning.
    if (( ${#DISK_ID[@]} > 0 )) && [[ "${DISK_ID[${#DISK_ID[@]} - 1]}" == pnpm ]]; then
        if [[ -z "${npm_config_store_dir:-}" && -e "$HOME/.npmrc" ]]; then
            _disk_block "pnpm's store could not be confirmed: ~/.npmrc may name another one, and it is not read (it holds tokens)"
            _disk_set_heavy pnpm cmd "pnpm store prune" "your ~/.npmrc exists and is not read for token privacy; this prunes whichever store pnpm itself uses"
        else
            while IFS= read -r p; do
                if [[ -f "$p" ]] && ! cat "$p" >/dev/null 2>&1; then
                    _disk_block "pnpm's store could not be confirmed: $(_perf_tilde "$p") could not be read"
                    break
                fi
            done < <(perf_pnpm_rc_files)
        fi
    fi
    p="${BUN_INSTALL_CACHE_DIR:-$HOME/.bun/install/cache}"
    _disk_cache bun "bun cache" bun bun "" "$p" \
        "Package tarballs bun downloaded, kept for the next install." \
        "the next bun install downloads packages again" "bun pm cache rm" "bun pm cache rm"
    p="$(_disk_ask uv cache dir)"
    _disk_cache uv "uv cache" uv uv "uv cache dir" "${p:-${XDG_CACHE_HOME:-$HOME/.cache}/uv}" \
        "Wheels, sources and environments uv downloaded or built; prune removes the entries nothing uses." \
        "little: only unused entries go; uv fetches them again if needed" "uv cache prune" "uv cache prune"
    p="$(_disk_ask pip3 cache dir)"
    _disk_cache pip "pip cache" pip3 pip "pip3 cache dir" "${p:-$c/pip}" \
        "Wheels and downloads pip kept for the next install." \
        "the next pip install downloads them again" "pip3 cache purge" "pip3 cache purge"
    # Not SAFE: brew cleanup also removes old versions from Homebrew's
    # prefix, outside your home, and even its dry run talks to Homebrew's
    # analytics server. CONFIRM runs it with analytics, auto-update and
    # autoremove off.
    p="$(_disk_ask brew --cache)"
    _disk_cache brew "Homebrew downloads" brew Homebrew "brew --cache" "${p:-$c/Homebrew}" \
        "Bottles and source archives Homebrew downloaded, including old versions'." \
        "every download goes, and old versions of installed formulae and casks are removed from Homebrew's prefix (outside your home); current versions stay, and nothing is autoremoved (HOMEBREW_NO_AUTOREMOVE=1); a tier 2 cleanup: '--fix --all' or '--fix --pick' offers it" \
        "env HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_AUTOREMOVE=1 brew cleanup -s --prune=all"
    _disk_set_heavy brew cmd "env HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_AUTOREMOVE=1 brew cleanup -s --prune=all" \
        "removes cached downloads and old versions from Homebrew's prefix (current versions and dependencies stay)"
    p="${CARGO_HOME:-$HOME/.cargo}/registry"
    _disk_cache cargo "Cargo registry" cargo cargo "" "$p" \
        "Crates cargo downloaded and unpacked; cargo has no command that clears them." \
        "the next build downloads the crates it needs again (the index stays)" \
        "rm -rf $(_disk_q "$p/cache") $(_disk_q "$p/src")"
    _disk_set_heavy cargo cargo-cache "$p" "deletes downloaded crate tarballs & unpacked sources (keeps registry index)"
    p="$HOME/.gradle/caches"
    _disk_cache gradle "Gradle caches" "" Gradle "" "$p" \
        "Dependencies and build caches Gradle downloaded or built; Gradle has no command that clears them." \
        "the next build downloads and rebuilds: minutes (stop its daemons first)" "rm -rf $(_disk_q "$p")"
    _disk_set_heavy gradle dir "$p" "stop running Gradle daemons first; next build re-downloads dependencies"
    _disk_cache pnpm-cache "pnpm metadata cache" pnpm pnpm "" "$c/pnpm" \
        "Registry metadata and the packages 'pnpm dlx' ran, which pnpm keeps beside its store." \
        "pnpm fetches the metadata again on the next install: seconds" "rm -rf $(_disk_q "$c/pnpm")"
    _disk_set_heavy pnpm-cache dir "$c/pnpm" "next pnpm install/dlx re-fetches registry metadata"
    p="${YARN_CACHE_FOLDER:-$HOME/.yarn/berry/cache}"
    _disk_cache yarn-berry "Yarn cache" "" Yarn "" "$p" \
        "Package archives Yarn (2 and later) keeps for every project on this machine." \
        "the next yarn install downloads packages again" "yarn cache clean --mirror" \
        "$(_disk_yarn_local && echo 'env COREPACK_ENABLE_NETWORK=0 yarn cache clean --mirror' || true)"
    _disk_cache yarn-classic "Yarn 1 cache" "" "Yarn 1" "" "$c/Yarn" \
        "Package archives Yarn 1 downloaded." \
        "the next yarn install downloads packages again" "yarn cache clean" \
        "$(_disk_yarn_local && echo 'env COREPACK_ENABLE_NETWORK=0 yarn cache clean' || true)"
    _disk_cache node-gyp "node-gyp headers" "" node-gyp "" "$c/node-gyp" \
        "Node headers node-gyp downloaded to build native addons, one set per Node version." \
        "the next native build downloads the headers of its Node again: seconds" "rm -rf $(_disk_q "$c/node-gyp")"
    _disk_set_heavy node-gyp dir "$c/node-gyp"
    p="$HOME/.m2/repository"
    _disk_cache maven "Maven repository" "" Maven "" "$p" \
        "Every artifact Maven downloaded or installed locally; Maven has no command that clears it." \
        "the next build downloads its dependencies again; an artifact you installed with 'mvn install' and published nowhere is gone" \
        "rm -rf $(_disk_q "$p")"
    p="$HOME/.gradle/wrapper/dists"
    _disk_cache gradle-dists "Gradle distributions" "" "the Gradle wrapper" "" "$p" \
        "Gradle itself, one copy per version a project's wrapper asked for." \
        "the next ./gradlew downloads its version again (stop Gradle's daemons first)" "rm -rf $(_disk_q "$p")"
    _disk_set_heavy gradle-dists dir "$p"
    p="$HOME/.gradle/jdks"
    _disk_cache gradle-jdks "Gradle JDKs" "" Gradle "" "$p" \
        "JDKs Gradle's toolchain support downloaded for builds that asked for a Java version." \
        "the next such build downloads its JDK again: minutes (stop Gradle's daemons first)" "rm -rf $(_disk_q "$p")"
    _disk_set_heavy gradle-jdks dir "$p"
    p="${CARGO_HOME:-$HOME/.cargo}/git"
    _disk_cache cargo-git "Cargo git checkouts" "" cargo "" "$p" \
        "Git dependencies cargo cloned and checked out." \
        "the next build clones them again" "rm -rf $(_disk_q "$p")"
    _disk_set_heavy cargo-git dir "$p"
    _disk_cache deno "Deno cache" deno Deno "" "${DENO_DIR:-$c/deno}" \
        "Modules and compiled code Deno downloaded." \
        "the next run downloads and compiles its modules again" "deno clean" "$(command_exists deno && echo 'deno clean' || true)"
    # Playwright and Cypress are run only when their own command is on PATH:
    # `npx playwright` from $HOME, outside a project, downloads the package
    # first (and asks, unseen, while its output is captured).
    if command_exists playwright; then
        _disk_cache playwright "Playwright browsers" "" Playwright "" "${PLAYWRIGHT_BROWSERS_PATH:-$c/ms-playwright}" \
            "Browser builds Playwright downloaded for tests." \
            "every browser build goes; tests need 'npx playwright install' again: a download per browser" "playwright uninstall --all"
        _disk_set_heavy playwright cmd "playwright uninstall --all" "removes Playwright's browser downloads; tests need 'npx playwright install' again"
    else
        _disk_cache playwright "Playwright browsers" "" Playwright "" "${PLAYWRIGHT_BROWSERS_PATH:-$c/ms-playwright}" \
            "Browser builds Playwright downloaded for tests." \
            "tests need 'npx playwright install' again: a download per browser; --fix does not run it (playwright is not on PATH, and npx would download it)" \
            "npx playwright uninstall --all   (in a project that has Playwright)"
    fi
    if command_exists cypress; then
        _disk_cache cypress "Cypress binaries" "" Cypress "" "${CYPRESS_CACHE_FOLDER:-$c/Cypress}" \
            "Test runner builds Cypress downloaded, one per version." \
            "every version but the one the cypress on your PATH runs goes; a project on another version downloads it again on its next install" \
            "cypress cache prune" "cypress cache prune"
    else
        _disk_cache cypress "Cypress binaries" "" Cypress "" "${CYPRESS_CACHE_FOLDER:-$c/Cypress}" \
            "Test runner builds Cypress downloaded, one per version." \
            "every version but the project's own goes; another project downloads its version again on its next install. --fix does not run it (cypress is not on PATH, and npx would download it)" \
            "npx cypress cache prune   (in a project that has Cypress)"
    fi
    is_macos || return 0
    _disk_cache cocoapods "CocoaPods cache" pod CocoaPods "" "$c/CocoaPods" \
        "Pods CocoaPods downloaded, kept for the next pod install." \
        "the next pod install downloads them again" "pod cache clean --all" "pod cache clean --all"
    # Spec repos, one item each. Only the public ones are a cleanup: master
    # (the old git clone of CocoaPods/Specs, several GB) and trunk (the CDN's
    # cache). Any other one was added with `pod repo add`, often a private
    # repo whose URL only you know: described with its own command, never
    # offered, never removed with the folder around it.
    p="$HOME/.cocoapods/repos"
    if [[ -d "$p" ]]; then
        for d in "$p"/*; do
            [[ -d "$d" && ! -L "$d" ]] || continue
            n="${d##*/}"
            case "$n" in
                master|trunk)
                    _disk_cache "cocoapods-repo:$n" "CocoaPods spec repo $n" "" CocoaPods "" "$d" \
                        "CocoaPods' public spec repo $n: master is the old clone of CocoaPods/Specs, trunk the CDN's cache." \
                        "pod install fetches the public specs again: seconds from the CDN, a long clone if a Podfile still names the master repo" \
                        "rm -rf $(_disk_q "$d")"
                    _disk_set_heavy "cocoapods-repo:$n" dir "$d" ;;
                *)
                    _disk_add "cocoapods-repo:$n" "CocoaPods spec repo $n" "$d" managed \
                        "A spec repo added with 'pod repo add', often a private one." \
                        "CocoaPods owns it, and only you know where it comes from" \
                        "pod install fails for a Podfile that names it until you add it again with 'pod repo add NAME URL'" \
                        "pod repo remove $(printf '%q' "$n")" ;;
            esac
        done
    else
        _disk_absent "CocoaPods spec repos" "$p"
    fi
    p="$HOME/Library/Developer/Xcode/DerivedData"
    _disk_cache xcode-derived "Xcode DerivedData" "" Xcode "" "$p" \
        "Xcode's build products and indexes, per project; Xcode has no command that clears them." \
        "Xcode rebuilds and reindexes each project: minutes (quit Xcode first)" "rm -rf $(_disk_q "$p")"
    _disk_set_heavy xcode-derived dir "$p" "quit Xcode first; next build reindexes and recompiles projects"
    p="$HOME/Library/Developer/Xcode/iOS DeviceSupport"
    if [[ -d "$p" ]]; then
        n="$(find "$p" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')" || true
        _disk_cache xcode-devicesupport "iOS DeviceSupport" "" Xcode "" "$p" \
            "Debug symbols for ${n:-0} iOS version(s), copied from devices you debugged on." \
            "Xcode copies them again when a device on that version connects: minutes per version" \
            "rm -rf $(_disk_q "$p")"
        _disk_set_heavy xcode-devicesupport dir "$p" "Xcode re-copies symbols next time a physical device on that iOS version connects"
    fi
    p="$HOME/Library/Developer/CoreSimulator"
    if [[ -d "$p" ]]; then
        _disk_add coresimulator "Simulators" "$p" managed "Simulator devices, their runtimes' data and their apps." \
            "Xcode owns them; its command removes only simulators whose runtime is gone" \
            "nothing for unavailable simulators: their runtime is already gone" "xcrun simctl delete unavailable"
        command_exists xcrun && _disk_set_heavy coresimulator cmd "xcrun simctl delete unavailable" "deletes only simulator devices whose Xcode runtime is no longer installed"
    else
        _disk_absent Simulators "$p"
    fi
    return 0
}

# _disk_engine_df ENGINE — "SIZE_BYTES RECLAIMABLE_BYTES" from ENGINE system df
# (docker and podman print decimal units: 1.2GB); nothing when it does not answer.
_disk_engine_df() {
    "$1" system df --format '{{.Size}}|{{.Reclaimable}}' 2>/dev/null | awk -F'|' '
        function bytes(s,   n, u) {
            n = s + 0; u = s; sub(/^[0-9.]+/, "", u); sub(/[ (].*/, "", u)
            if (u == "kB" || u == "KB") return n * 1e3
            if (u == "MB") return n * 1e6
            if (u == "GB") return n * 1e9
            if (u == "TB") return n * 1e12
            return n
        }
        NF >= 2 { s += bytes($1); r += bytes($2); seen = 1 }
        END { if (seen) printf "%.0f %.0f\n", s, r }' || true
}

# What `docker image prune -f` and `podman image prune -f` remove: dangling
# images only (never -a, which takes every image no container uses, local
# builds never pushed included).
_DISK_PRUNE_COST="removes dangling images only: untagged layers no tag and no container uses, which nothing can pull back; tagged images, local builds you never pushed included, stay, and so do containers, volumes and the build cache; it frees much less than the reclaimable figure"

# _disk_container_remote docker|podman — why ENGINE may act on another
# machine than this one, or nothing: DOCKER_HOST (CONTAINER_HOST,
# CONTAINER_CONNECTION) set, or the active docker context (podman's default
# connection) not a local socket. Sizes and checks here look at this
# machine, so pruning elsewhere is never offered. Podman's machine on macOS
# is an ssh connection to 127.0.0.1, and counts as local.
_disk_container_remote() {
    local host ctx out rc=0
    case "$1" in
        docker)
            if [[ -n "${DOCKER_HOST:-}" ]]; then echo "DOCKER_HOST is set ($DOCKER_HOST), so docker may act on another machine"; return 0; fi
            ctx="$(docker context show 2>/dev/null)" || ctx=""
            host="$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null | awk 'NF { print; exit }')" || host=""
            case "$host" in
                unix://*|npipe://*) ;;
                "") echo "the active docker context could not be read (docker context inspect), so where docker acts is unknown" ;;
                *)  echo "the active docker context${ctx:+ ($ctx)} is $host, not this machine" ;;
            esac ;;
        podman)
            if [[ -n "${CONTAINER_HOST:-}" ]]; then echo "CONTAINER_HOST is set ($CONTAINER_HOST), so podman may act on another machine"; return 0; fi
            if [[ -n "${CONTAINER_CONNECTION:-}" ]]; then echo "CONTAINER_CONNECTION is set ($CONTAINER_CONNECTION), so podman may act on another machine"; return 0; fi
            out="$(podman system connection list --format '{{.URI}}	{{.Default}}' 2>/dev/null)" || rc=$?
            if (( rc != 0 )); then echo "podman's connections could not be read (podman system connection list), so where podman acts is unknown"; return 0; fi
            [[ -n "$out" ]] || return 0   # no connection: podman runs here
            host="$(printf '%s\n' "$out" | awk -F'\t' '$2 == "true" { print $1; exit }')"
            case "$host" in
                unix://*|ssh://*@127.0.0.1:*|ssh://*@localhost:*|ssh://*@\[::1\]:*) ;;
                "") echo "podman has connections but no default one, so where podman acts is unknown" ;;
                *)  echo "podman's default connection is $host, not this machine" ;;
            esac ;;
    esac
    return 0
}

_disk_scan_containers() {
    local p df size recl remote
    if command_exists podman; then
        if is_macos; then
            p="${XDG_DATA_HOME:-$HOME/.local/share}/containers/podman/machine"
        else
            p="${XDG_DATA_HOME:-$HOME/.local/share}/containers/storage"
        fi
        if [[ -d "$p" ]]; then
            _disk_say "Podman: asked 'podman system df' what is reclaimable"
            df="$(_disk_engine_df podman)"
            if [[ -n "$df" ]]; then
                recl="$(_perf_human "${df#* }") of the images and containers in it is reclaimable by podman's own prune (podman system df)"
            else
                recl="podman did not answer (is its machine running?); 'podman system df' says what is reclaimable"
            fi
            if is_macos; then
                _disk_add podman "Podman storage" "$p" managed "The disk image of podman's Linux VM, which holds its images and containers." \
                    "podman owns it; $recl" "$_DISK_PRUNE_COST; the VM's disk may not shrink" "podman image prune -f"
            else
                _disk_add podman "Podman storage" "$p" managed "Podman's images, containers and volumes." \
                    "podman owns it; $recl" "$_DISK_PRUNE_COST" "podman image prune -f"
            fi
            _disk_set_heavy podman cmd "podman image prune -f" "dangling images only; tagged images, unpushed local builds included, stay"
            remote="$(_disk_container_remote podman)"
            [[ -z "$remote" ]] || _disk_block "$remote"
        else
            _disk_absent "Podman storage" "$p"
        fi
    fi
    # Docker's own, when docker is not podman under another name.
    if command_exists docker && ! docker --version 2>/dev/null | grep -qi podman; then
        _disk_say "Docker: asked 'docker system df' for its size and what is reclaimable, and 'docker context inspect' where it runs"
        df="$(_disk_engine_df docker)"
        if [[ -n "$df" ]]; then
            size="${df%% *}"; recl="${df#* }"
            if is_macos; then p="$HOME/Library/Containers/com.docker.docker"; else p="/var/lib/docker"; fi
            _disk_add docker "Docker storage" "$p" managed "Docker's images, containers, volumes and build cache." \
                "docker owns it; $(_perf_human "$recl") of it is reclaimable by docker's own prunes (docker system df counts unused images, stopped containers, volumes and build cache)" \
                "$_DISK_PRUNE_COST" "docker image prune -f" "" "$((size / 1024))"
            _disk_set_heavy docker cmd "docker image prune -f" "dangling images only; tagged images, unpushed local builds included, stay"
            remote="$(_disk_container_remote docker)"
            [[ -z "$remote" ]] || _disk_block "$remote"
        fi
    fi
    if is_macos; then
        p="$HOME/Library/Application Support/com.apple.container"
        if [[ -d "$p" ]]; then
            _disk_add apple-container "Apple container storage" "$p" managed \
                "Images and containers of Apple's container CLI." \
                "Apple's container CLI owns this storage ('container image --help'); reported, never touched" \
                "images re-download on the next pull" ""
        else
            _disk_absent "Apple container storage" "$p"
        fi
    fi
    return 0
}

_disk_fnm_dir() {
    local d
    for d in "${FNM_DIR:-}" "${XDG_DATA_HOME:-$HOME/.local/share}/fnm" "$HOME/.fnm" "$HOME/Library/Application Support/fnm"; do
        if [[ -n "$d" && -d "$d/node-versions" ]]; then
            printf '%s\n' "$d"
            return 0
        fi
    done
    return 0
}

# fnm is never run to read: `fnm ls` creates its aliases folder when it is
# missing. The versions are the node-versions folder's entries, the default
# and the other aliases are the links in aliases/.

# _disk_fnm_versions DIR — the installed versions (vX.Y.Z), oldest first.
_disk_fnm_versions() {
    local d
    for d in "$1/node-versions"/v*; do
        if [[ -d "$d" ]]; then printf '%s\n' "${d##*/}"; fi
    done | _fnm_versions
}

# _disk_fnm_alias_version LINK — the version an alias link points at.
_disk_fnm_alias_version() {
    readlink "$1" 2>/dev/null | sed -n 's#.*node-versions/\(v[0-9][0-9.]*\).*#\1#p' || true
}

# _disk_fnm_aliases DIR VERSION — the aliases other than default that point
# at VERSION, comma-separated.
_disk_fnm_aliases() {
    local l out=""
    for l in "$1/aliases"/*; do
        [[ -L "$l" && "${l##*/}" != default ]] || continue
        [[ "$(_disk_fnm_alias_version "$l")" == "$2" ]] && out="${out:+$out, }${l##*/}"
    done
    printf '%s\n' "$out"
}

# _disk_node_globals DIR — the global npm packages installed with the Node
# version in DIR (installation/lib/node_modules), besides npm and corepack,
# comma-separated. fnm uninstall deletes them with the version.
_disk_node_globals() {
    local m="$1/installation/lib/node_modules" e s out=""
    [[ -d "$m" ]] || return 0
    for e in "$m"/* "$m"/@*/*; do
        [[ -e "$e" ]] || continue
        s="${e#"$m"/}"
        # npm and corepack ship with Node; a bare @scope is listed by its packages.
        case "$s" in npm|corepack) continue ;; @*/*) ;; @*) continue ;; esac
        out="${out:+$out, }$s"
    done
    printf '%s\n' "$out"
}

# fnm's per-shell links: `fnm env` makes one, named PID_TIME, for every shell
# that starts, and never removes it. The folders they live in.
_disk_fnm_link_dirs() {
    printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/fnm_multishells" "$HOME/Library/Caches/fnm_multishells" \
        "${XDG_RUNTIME_DIR:-/nonexistent}/fnm_multishells"
}

# _disk_fnm_links — one pass over those links, with the live pids from
# DISK_PS as a set (one awk, not one per link): DISK_FNM_LIVE holds
# "PID TARGET" for the links whose shell still runs (only those are read with
# readlink), DISK_FNM_DEAD and DISK_FNM_DEAD_DIR count the others and name
# the folder with the most.
DISK_FNM_LIVE=""
DISK_FNM_DEAD=0
DISK_FNM_DEAD_DIR=""
_disk_fnm_links() {
    local d l pid n best=0 live=""
    DISK_FNM_LIVE=""; DISK_FNM_DEAD=0; DISK_FNM_DEAD_DIR=""
    [[ "$DISK_PS_OK" == true ]] || return 0
    while IFS= read -r d; do
        [[ -d "$d" ]] || continue
        n=0
        while IFS=' ' read -r kind l; do
            if [[ "$kind" == dead ]]; then n="$l"; continue; fi
            pid="${l##*/}"; pid="${pid%%_*}"
            live="$live$pid $(readlink "$l" 2>/dev/null || true)"$'\n'
        done < <({
            printf '%s\n' "$DISK_PS" | awk '{ print "P " $1 }'
            for l in "$d"/*_*; do printf 'L %s\n' "$l"; done
        } | awk '
            $1 == "P" { up[$2] = 1; next }
            {
                p = substr($0, 3); n = p; sub(/.*\//, "", n); sub(/_.*/, "", n)
                if (n in up) print "live " p; else if (p !~ /\*_\*$/) dead++
            }
            END { print "dead " dead + 0 }')
        DISK_FNM_DEAD=$((DISK_FNM_DEAD + n))
        if (( n > best )); then best=$n; DISK_FNM_DEAD_DIR="$d"; fi
    done < <(_disk_fnm_link_dirs)
    DISK_FNM_LIVE="$live"
    return 0
}

# _disk_uv_superseded — reads managed Python keys, prints "KEY NEWER" for each
# one with a newer patch of the same series (implementation, minor, variant,
# platform) installed beside it. A prerelease sorts below its final release.
_disk_uv_superseded() {
    awk '
        function series(key,   n, p, v, m, s, i) {
            n = split(key, p, "-"); v = p[2]
            sub(/^[0-9]+\.[0-9]+\.[0-9a-z]+/, "", v)
            split(p[2], m, ".")
            s = p[1] "-" m[1] "." m[2] v
            for (i = 3; i <= n; i++) s = s "-" p[i]
            return s
        }
        function rank(key,   p, m, v, pre) {
            split(key, p, "-"); split(p[2], m, "."); v = m[3]
            sub(/\+.*/, "", v); pre = (v ~ /[a-z]/) ? 0 : 1
            sub(/[^0-9].*/, "", v)
            return (v + 0) * 2 + pre
        }
        NF {
            s = series($1); keys[++n] = $1; ser[n] = s; r = rank($1)
            if (!(s in best) || r > top[s]) { best[s] = $1; top[s] = r }
        }
        END { for (i = 1; i <= n; i++) if (best[ser[i]] != keys[i]) print keys[i], best[ser[i]] }'
}

# _disk_uv_managed — the Pythons uv installed, by key. --no-cache: listing
# with the cache on takes its lock and writes into it.
_disk_uv_managed() {
    { uv --no-cache python list --managed-python 2>/dev/null || true; } | awk '$2 != "<download" { print $1 }' | sort -u
}

# _disk_find_venvs — every pyvenv.cfg in the places a venv usually lives: the
# code folders (to TUIDEV_DISK_DEPTH + 3, past node_modules and .git), uv's
# tools, pipx, ~/.virtualenvs, poetry and hatch. Fills DISK_VENVS with
# `CFG<TAB>HOME` lines.
_disk_find_venvs() {
    local d depth=$(( ${TUIDEV_DISK_DEPTH:-4} + 3 )) cache cfg places=()
    cache="$(_disk_cache_home)"
    while IFS= read -r d; do places+=("$d/"); done < <(perf_code_dirs)
    _disk_say "venvs: pyvenv.cfg in the code folders to depth $depth, uv tools, pipx, ~/.virtualenvs, poetry, hatch"
    DISK_VENVS="$(
        {
            for d in ${places[@]+"${places[@]}"}; do
                find "$d" -maxdepth "$depth" \( -name node_modules -o -name .git \) -prune -o -name pyvenv.cfg -type f -print 2>/dev/null
            done
            for d in "$(uv tool dir 2>/dev/null || true)" "$HOME/.local/pipx/venvs" "${XDG_DATA_HOME:-$HOME/.local/share}/pipx/venvs" \
                "$HOME/.virtualenvs" "$cache/pypoetry/virtualenvs" "$HOME/Library/Application Support/hatch/env" \
                "${XDG_DATA_HOME:-$HOME/.local/share}/hatch/env"; do
                [[ -n "$d" && -d "$d" ]] || continue
                find "$d/" -maxdepth 5 -name pyvenv.cfg -type f -print 2>/dev/null
            done
        } | sed 's#//*#/#g' | sort -u | while IFS= read -r cfg; do
            printf '%s\t%s\n' "$cfg" "$(awk -F' *= *' '$1 == "home" { print $2; exit }' "$cfg" 2>/dev/null || true)"
        done
    )" || true
    DISK_VENVS_SCANNED=true
}

# _disk_find_pins — DISK_PINS: the version files in the code folders, as
# `FILE<TAB>VERSION` lines: .nvmrc and .node-version for Node, .ruby-version
# for Ruby. Read once per scan.
DISK_PINS=""
DISK_PINS_SCANNED=false
_disk_find_pins() {
    local d f depth=$(( ${TUIDEV_DISK_DEPTH:-4} + 2 ))
    [[ "$DISK_PINS_SCANNED" != true ]] || return 0
    _disk_say "version files: .nvmrc, .node-version and .ruby-version in the code folders to depth $depth"
    DISK_PINS="$(
        while IFS= read -r d; do
            find "$d/" -maxdepth "$depth" \( -name node_modules -o -name .git \) -prune -o \
                \( -name .nvmrc -o -name .node-version -o -name .ruby-version \) -type f -print 2>/dev/null
        done < <(perf_code_dirs) | sed 's#//*#/#g' | sort -u | while IFS= read -r f; do
            printf '%s\t%s\n' "$f" "$(sed -n '1{s/[[:space:]]//g;p;}' "$f" 2>/dev/null || true)"
        done
    )" || true
    DISK_PINS_SCANNED=true
}

# _disk_pinned node|ruby VERSION — the version files that name exactly
# VERSION (given without a leading v or ruby-), one per line. A file that
# names a major or an alias (24, lts/*) follows the newest and pins nothing.
_disk_pinned() {
    K="$1" V="$2" awk -F'\t' 'BEGIN { k = ENVIRON["K"]; v = ENVIRON["V"] }
        NF >= 2 {
            n = split($1, part, "/"); node = (part[n] == ".nvmrc" || part[n] == ".node-version")
            if ((k == "node") != node) next
            p = $2; sub(/^v/, "", p); sub(/^ruby-/, "", p)
            if (p == v) print $1
        }' <<< "$DISK_PINS"
}

# _disk_pin_reason node|ruby VERSION — "N project(s) pin exactly this version:
# FILE, FILE, ..." (the first three), or nothing.
_disk_pin_reason() {
    local pins n first
    pins="$(_disk_pinned "$1" "$2")" || true
    [[ -n "$pins" ]] || return 0
    n="$(printf '%s\n' "$pins" | wc -l | tr -d ' ')"
    first="$(printf '%s\n' "$pins" | sed -n '1,3p' | while IFS= read -r f; do _perf_tilde "$f"; done | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
    if (( n > 3 )); then first="$first, ..."; fi
    echo "$n version file(s) name exactly this version: $first"
}

# _disk_runtime_block I — why runtime item I must not be removed, from what
# is on disk now, or nothing: global npm packages in a Node version, a
# project's version file that names it (or version files not searched), a
# venv on a Python (or venvs not searched). Asked at the scan, and again right
# before the command.
_disk_runtime_block() {
    local id="${DISK_ID[$1]}" path="${DISK_PATH[$1]}" g venv
    case "$id" in
        node:*)
            g="$(_disk_node_globals "$path")"
            if [[ -n "$g" ]]; then echo "global npm packages installed with it would go too: $g"; return 0; fi
            if [[ "$DISK_PINS_SCANNED" != true ]]; then
                echo "version files were not searched (--quick), so a project may pin it"
                return 0
            fi
            _disk_pin_reason node "${id#node:v}" ;;
        python:*)
            if [[ "$DISK_VENVS_SCANNED" != true ]]; then
                echo "venvs were not searched (--quick), so one may use it"
                return 0
            fi
            venv="$(printf '%s\n' "$DISK_VENVS" | P="$path" awk -F'\t' 'BEGIN { p = ENVIRON["P"] } index($2, p "/") == 1 || $2 == p { print $1; exit }')" || true
            [[ -z "$venv" ]] || echo "a venv uses it: $(_perf_tilde "${venv%/pyvenv.cfg}")" ;;
    esac
    return 0
}

# Node versions fnm installed with a newer patch of their major beside them
# (never the default), uv's Pythons likewise within a minor, and fnm's
# per-shell links of shells that have ended, when there are many.
_disk_scan_runtimes() {
    local dir def v newer aliases key globals cands versions
    dir="$(_disk_fnm_dir)"
    if [[ -n "$dir" ]]; then
        def="$(_disk_fnm_alias_version "$dir/aliases/default")"
        versions="$(_disk_fnm_versions "$dir")"
        [[ "$DISK_QUICK" == true ]] || _disk_find_pins
        _disk_say "Node: the versions in $(_perf_tilde "$dir/node-versions") and the links in aliases/ (fnm is not run; default: ${def:-none})"
        while IFS=' ' read -r v newer; do
            [[ -n "$v" && "$v" != "$def" ]] || continue
            aliases="$(_disk_fnm_aliases "$dir" "$v")"
            globals="$(_disk_node_globals "$dir/node-versions/$v")"
            _disk_add "node:$v" "Node $v (fnm)" "$dir/node-versions/$v" stale \
                "Node.js $v, installed by fnm${globals:+, with global npm packages: $globals}." \
                "superseded by $newer, the same major, and not fnm's default (${def:-none})${aliases:+; the alias $aliases points at it and goes with it}" \
                "the version and every global npm package installed with it${globals:+ ($globals)}; a project pinned to exactly $v needs 'fnm install ${v#v}' again" \
                "fnm uninstall $v" "fnm uninstall $v"
            _disk_block "$(_disk_runtime_block $((${#DISK_ID[@]} - 1)))"
        done < <(printf '%s\n' "$versions" | awk 'NF {
                major = $1; sub(/^v/, "", major); sub(/\..*/, "", major)
                v[++n] = $1; m[n] = major; newest[major] = $1
            } END { for (i = 1; i <= n; i++) if (newest[m[i]] != v[i]) print v[i], newest[m[i]] }')
    fi
    if (( DISK_FNM_DEAD > 1000 )); then
        _disk_add fnm-links "fnm links of ended shells" "$DISK_FNM_DEAD_DIR" stale \
            "Links fnm makes for every shell that starts (fnm env), one each, which it never removes." \
            "$DISK_FNM_DEAD of them belong to shells that are no longer running (their pid is not in ps)" \
            "nothing: a link whose shell has ended is never used again; links of running shells stay" \
            "for l in $(_disk_q "$DISK_FNM_DEAD_DIR")/*_*; do p=\${l##*/}; kill -0 \"\${p%%_*}\" 2>/dev/null || rm \"\$l\"; done"
        _disk_set_heavy fnm-links fnm-links "$DISK_FNM_DEAD_DIR" "removes only dead-PID symlinks; links for live shells stay untouched"
    fi
    if command_exists uv; then
        dir="$(uv python dir 2>/dev/null)" || true
        _disk_say "Python: asked 'uv --no-cache python list --managed-python' for superseded patches"
        cands="$(_disk_uv_managed | _disk_uv_superseded || true)"
        if [[ -n "$cands" && "$DISK_QUICK" != true ]]; then _disk_find_venvs; fi
        while read -r key newer; do
            [[ -n "$key" && -n "$dir" && -d "$dir/$key" ]] || continue
            _disk_add "python:$key" "Python $key (uv)" "$dir/$key" stale \
                "A Python build uv installed." \
                "superseded by $newer, the same minor; uv's minor link and new venvs use the newer one" \
                "the build; a venv made against this exact patch breaks, and venvs outside the code folders, uv tools, pipx, ~/.virtualenvs, poetry and hatch are not searched" \
                "uv python uninstall $key" "uv python uninstall $key"
            _disk_block "$(_disk_runtime_block $((${#DISK_ID[@]} - 1)))"
        done <<< "$cands"
    fi
    return 0
}

# _disk_versions ID LABEL DIR TOOL COMMAND — every folder in DIR is a version
# TOOL installed: one managed item each, with TOOL's own uninstall command
# (COMMAND, then the version; no space after a COMMAND that ends in @).
# Nothing here knows whether a project needs a version, so none is ever
# offered; a Ruby that .ruby-version files name says so.
_disk_versions() {
    local id="$1" label="$2" dir="$3" tool="$4" cmd="$5" v name pins sep=" "
    [[ -d "$dir" ]] || return 0
    [[ "$cmd" != *@ ]] || sep=""
    for v in "$dir"/*; do
        [[ -d "$v" && ! -L "$v" ]] || continue
        name="${v##*/}"; pins=""
        if [[ "$label" == Ruby* && "$DISK_PINS_SCANNED" == true ]]; then pins="$(_disk_pin_reason ruby "${name#ruby-}")"; fi
        _disk_add "$id:$name" "$label $name" "$v" managed \
            "A version $tool installed, with what was installed into it (gems, packages, components)." \
            "$tool owns it, and nothing here tells whether a project still needs it${pins:+; $pins}" \
            "that version and everything installed into it; a project that names it needs it installed again" \
            "$cmd$sep$name"
    done
    return 0
}

# Versions other managers installed (fnm's Node and uv's Python are judged in
# _disk_scan_runtimes): listed with their sizes and their manager's command.
_disk_scan_managers() {
    local root t data="${XDG_DATA_HOME:-$HOME/.local/share}"
    _disk_say "other version managers: RVM, rbenv, pyenv, nvm, rustup, SDKMAN, asdf, mise (their folders; none is run)"
    _disk_versions rvm "Ruby (RVM)" "${rvm_path:-$HOME/.rvm}/rubies" RVM "rvm remove"
    _disk_versions rbenv "Ruby (rbenv)" "${RBENV_ROOT:-$HOME/.rbenv}/versions" rbenv "rbenv uninstall"
    _disk_versions pyenv "Python (pyenv)" "${PYENV_ROOT:-$HOME/.pyenv}/versions" pyenv "pyenv uninstall"
    _disk_versions nvm "Node (nvm)" "${NVM_DIR:-$HOME/.nvm}/versions/node" nvm "nvm uninstall"
    _disk_versions rustup "Rust toolchain" "${RUSTUP_HOME:-$HOME/.rustup}/toolchains" rustup "rustup toolchain uninstall"
    root="${SDKMAN_DIR:-$HOME/.sdkman}/candidates"
    for t in "$root"/*; do
        [[ -d "$t" ]] || continue
        _disk_versions "sdkman:${t##*/}" "${t##*/} (SDKMAN)" "$t" SDKMAN "sdk uninstall ${t##*/}"
    done
    root="${ASDF_DATA_DIR:-$HOME/.asdf}/installs"
    for t in "$root"/*; do
        [[ -d "$t" ]] || continue
        _disk_versions "asdf:${t##*/}" "${t##*/} (asdf)" "$t" asdf "asdf uninstall ${t##*/}"
    done
    root="${MISE_DATA_DIR:-$data/mise}/installs"
    for t in "$root"/*; do
        [[ -d "$t" ]] || continue
        _disk_versions "mise:${t##*/}" "${t##*/} (mise)" "$t" mise "mise uninstall ${t##*/}@"
    done
    return 0
}

# _disk_transcripts ID LABEL DIR NOTE — an agent's transcript folder: yours.
_disk_transcripts() {
    local dir="$3" n old
    if [[ ! -d "$dir" ]]; then
        _disk_absent "$2" "$dir"
        return 0
    fi
    _disk_say "$2: counted *.jsonl and the files older than 90 days (find -mtime +90)"
    n="$(find "$dir" -type f -name '*.jsonl' 2>/dev/null | wc -l | tr -d ' ')" || true
    old="$(find "$dir" -type f -mtime +90 -exec du -k {} + 2>/dev/null | awk '{ s += $1 } END { printf "%.0f\n", s * 1024 }')" || true
    _disk_add "$1" "$2" "$dir" yours "Your agent sessions, one transcript per session: ${n:-0} of them." \
        "$(_perf_human "${old:-0}") is in files older than 90 days; $4" \
        "your session history; 'agents report' loses those sessions" ""
}

_disk_scan_agents() {
    local b n=0 oldest=0 now f t
    _disk_transcripts claude "Claude Code transcripts" "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" \
        "'agents report' reads them; Claude Code deletes those idle past cleanupPeriodDays (settings.json, default 30)"
    _disk_transcripts codex "Codex sessions" "${CODEX_HOME:-$HOME/.codex}/sessions" \
        "'agents report' reads them; Codex keeps every one"
    b="$TUIDEV_STATE_DIR/backups"
    if [[ ! -d "$b" ]]; then
        _disk_absent "tuidev backups" "$b"
        return 0
    fi
    now="$(date +%s)"
    while IFS= read -r f; do
        n=$((n + 1))
        t="$(_disk_mtime "$f")"
        if [[ "$t" =~ ^[0-9]+$ ]] && (( now - t > oldest )); then oldest=$((now - t)); fi
    done < <(find "$b" -type f 2>/dev/null || true)
    _disk_add backups "tuidev backups" "$b" yours "Copies tuidev took of your files before changing them: $n of them." \
        "the oldest is $((oldest / 86400)) days old; they are how you get a file back" \
        "the copies of your files from before tuidev changed them" ""
}

# _disk_find_repos DIR — git repos under DIR, to TUIDEV_DISK_DEPTH, without
# walking into build output, agents' worktree folders or a repo's .git. The
# trailing slash makes find follow DIR when DIR is a symlink.
_disk_find_repos() {
    local dir="$1" depth="${TUIDEV_DISK_DEPTH:-4}" fd="$DISK_FD"
    if [[ "$fd" == auto ]]; then
        fd="$(command -v fd 2>/dev/null || command -v fdfind 2>/dev/null || true)"
    fi
    if [[ -n "$fd" ]]; then
        "$fd" --hidden --no-ignore --type d --max-depth "$depth" --prune --glob \
            --exclude node_modules --exclude .venv --exclude target --exclude .claude --exclude Library \
            '.git' "$dir/" 2>/dev/null || true
    else
        find "$dir/" -maxdepth "$depth" \
            \( -name node_modules -o -name .venv -o -name target -o -name .claude -o -name Library \) -prune \
            -o -name .git -type d -print -prune 2>/dev/null || true
    fi | sed 's#/$##; s#/\.git$##; s#//#/#g'
}

# _disk_last_change DIR GITDIR — the latest of DIR's last commit, its index
# (rewritten by status, add and commit) and DIR itself, as an epoch.
_disk_last_change() {
    local t best=0 c
    c="$(_disk_git -C "$1" log -1 --format=%ct 2>/dev/null)" || true
    for t in "$c" "$(_disk_mtime "$2/index")" "$(_disk_mtime "$1")"; do
        if [[ "$t" =~ ^[0-9]+$ ]] && (( t > best )); then best=$t; fi
    done
    echo "$best"
}

# _disk_merged_into REPO COMMIT — the branch COMMIT is merged into: origin's
# default, main or master; nothing when none.
_disk_merged_into() {
    local b
    for b in "$(_disk_git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || true)" main master; do
        [[ -n "$b" ]] || continue
        if _disk_git -C "$1" merge-base --is-ancestor "$2" "$b" 2>/dev/null; then
            echo "$b"
            return 0
        fi
    done
    return 0
}

# _disk_is_build_name NAME — whether one path component is a build folder
# (DISK_BUILD_DIRS, compared literally).
_disk_is_build_name() {
    case "$1" in
        node_modules|target|dist|.next|.turbo|__pycache__|.pytest_cache|coverage) return 0 ;;
    esac
    return 1
}

# _disk_wt_risk WT REPO BRANCH — why removing worktree WT could lose
# something, or nothing. git worktree remove deletes the folder with its
# ignored files, and with untracked files when git does not show them, so:
# any change, any untracked file (whatever status.showUntrackedFiles says),
# any ignored entry that is not build output, and a detached HEAD no branch,
# tag or remote contains. A branch survives the removal with its commits.
#
# git status -z (no quoting, any bytes) with --ignored=matching, which shows
# an ignored folder as one entry. An ignored entry is build output when its
# own last component is a build folder name, or it lies under an ignored
# build folder already seen; the path is split on / with read -a, so spaces,
# * and non-ASCII names are taken literally. Anything else ignored is yours.
_disk_wt_risk() {
    local wt="$1" repo="$2" branch="$3" entry xy p last rc="" untracked="" ignored="" changed="" refs builds=$'\n' skip=0 b
    local -a parts
    while IFS= read -r -d '' entry; do
        if (( skip == 1 )); then skip=0; continue; fi
        case "$entry" in "##rc:"*) rc="${entry#\#\#rc:}"; continue ;; esac
        xy="${entry:0:2}"; p="${entry:3}"
        case "$xy" in
            "??") untracked="${untracked:+$untracked, }$p" ;;
            "!!")
                last=""
                if [[ "$p" != *$'\n'* ]]; then
                    IFS=/ read -r -a parts <<< "${p%/}"
                    (( ${#parts[@]} == 0 )) || last="${parts[${#parts[@]} - 1]}"
                fi
                if [[ -n "$last" ]] && _disk_is_build_name "$last"; then
                    [[ "$p" != */ ]] || builds="$builds$p"$'\n'
                    continue
                fi
                while IFS= read -r b; do
                    [[ -n "$b" ]] || continue
                    case "$p" in "$b"*) last=build; break ;; esac
                done <<< "$builds"
                [[ "$last" == build ]] || ignored="${ignored:+$ignored, }$p" ;;
            R*|C*|?R|?C) changed="${changed:+$changed, }$p"; skip=1 ;;   # the original path follows
            *) changed="${changed:+$changed, }$p" ;;
        esac
    done < <(r=0
        _disk_git -c status.showUntrackedFiles=all -C "$wt" status --porcelain -z \
            --untracked-files=all --ignored=matching --ignore-submodules=none 2>/dev/null || r=$?
        printf '##rc:%s\0' "$r")
    if [[ "$rc" != 0 ]]; then
        echo "git status failed in it, so what it holds is unknown"
        return 0
    fi
    if [[ -n "$changed" ]]; then echo "uncommitted changes: $(_disk_first3 "$changed")"; return 0; fi
    if [[ -n "$untracked" ]]; then echo "untracked files git worktree remove would delete: $(_disk_first3 "$untracked")"; return 0; fi
    if [[ -n "$ignored" ]]; then echo "ignored files that are not build output, which git worktree remove would delete: $(_disk_first3 "$ignored")"; return 0; fi
    if [[ -z "$branch" ]]; then
        refs="$(_disk_git -C "$repo" for-each-ref --contains "$(_disk_git -C "$wt" rev-parse HEAD 2>/dev/null)" \
            --count=1 --format='%(refname:short)' refs/heads refs/tags refs/remotes 2>/dev/null)" || refs=""
        if [[ -z "$refs" ]]; then
            echo "a detached HEAD with commits no branch, tag or remote contains: removing it leaves them to garbage collection"
            return 0
        fi
    fi
    _disk_wt_hidden "$wt"
    return 0
}

# _disk_wt_hidden WT — what git status cannot show but git worktree remove
# would still lose, or nothing:
#   - files marked skip-worktree or assume-unchanged (git ls-files -v: an S
#     or a lowercase tag): their edits are hidden from status and from the
#     clean check git worktree remove makes;
#   - commits only this worktree's HEAD reflog names (made on a detached HEAD
#     before something else was checked out): the reflog goes with the
#     worktree, and they are left to garbage collection;
#   - its own refs (refs/worktree/*, refs/bisect/*), and a bisect, rebase,
#     merge, cherry-pick or revert under way.
# A git command that fails counts as a risk: what it would have said is unknown.
_disk_wt_hidden() {
    local wt="$1" gitdir out rc=0 f h
    local -a revs=()
    out="$(set -o pipefail; _disk_git -C "$wt" ls-files -v -z 2>/dev/null | tr '\0' '\n' \
        | awk '/^(S|[a-z]) / { n++; if (n <= 3) s = s (s == "" ? "" : ", ") substr($0, 3) } END { if (n > 3) s = s " and " n - 3 " more"; print s }')" || rc=$?
    if (( rc != 0 )); then echo "git ls-files failed in it, so whether files are hidden from git status is unknown"; return 0; fi
    if [[ -n "$out" ]]; then
        echo "files marked skip-worktree or assume-unchanged, whose local edits git status does not show: $out"
        return 0
    fi
    gitdir="$(_disk_git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)" || gitdir=""
    if [[ -z "$gitdir" ]]; then echo "its git folder could not be found, so its state is unknown"; return 0; fi
    for f in BISECT_LOG BISECT_START rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD; do
        if [[ -e "$gitdir/$f" ]]; then echo "a git operation under way in it ($f)"; return 0; fi
    done
    rc=0
    out="$(_disk_git -C "$wt" for-each-ref --count=1 --format='%(refname)' refs/worktree refs/bisect 2>/dev/null)" || rc=$?
    if (( rc != 0 )); then echo "its refs could not be read, so what it holds is unknown"; return 0; fi
    if [[ -n "$out" ]]; then echo "refs of its own, which git worktree remove deletes: $out"; return 0; fi
    rc=0
    out="$(set -o pipefail; _disk_git -C "$wt" reflog show --format=%H HEAD 2>/dev/null | sort -u)" || rc=$?
    if (( rc != 0 )); then echo "its HEAD reflog could not be read, so whether it names commits no ref has is unknown"; return 0; fi
    while IFS= read -r h; do
        [[ -n "$h" ]] && revs+=("$h")
    done <<< "$out"
    (( ${#revs[@]} > 0 )) || return 0
    rc=0
    out="$(_disk_git -C "$wt" rev-list --max-count=1 "${revs[@]}" --not --branches --tags --remotes 2>/dev/null)" || rc=$?
    if (( rc != 0 )); then echo "the commits its HEAD reflog names could not be checked, so whether a ref has them is unknown"; return 0; fi
    if [[ -n "$out" ]]; then
        echo "commits only its HEAD reflog names (no branch, tag or remote has ${out:0:12}): removing it leaves them to garbage collection"
    fi
    return 0
}

# _disk_first3 LIST — the first three of a comma-separated list, and how many more.
_disk_first3() {
    printf '%s\n' "$1" | awk -F', ' '{ s = $1; for (i = 2; i <= NF && i <= 3; i++) s = s ", " $i; if (NF > 3) s = s " and " NF - 3 " more"; print s }'
}

# _disk_worktree REPO WT HEAD BRANCH NOW DAYS — a linked worktree. Stale when
# nothing changed in DAYS, or when its commit is merged and a day has passed
# (a fresh worktree of main is merged by definition), and _disk_wt_risk finds
# nothing it could lose; otherwise yours. A stale one is a CONFIRM cleanup:
# --fix offers its removal, after a yes typed at a
# terminal, and checks it again right before. The command makes git itself
# refuse untracked files, whatever the repo's status.showUntrackedFiles says.
_disk_worktree() {
    local repo="$1" wt="$2" head="$3" branch="${4:-}" now="$5" days="$6" gitdir age into why label id risk keeps refs
    gitdir="$(_disk_git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)" || true
    age=$(( (now - $(_disk_last_change "$wt" "${gitdir:-$wt/.git}")) / 86400 ))
    into=""
    [[ -n "$head" ]] && into="$(_disk_merged_into "$repo" "$head")"
    label="$(basename "$repo") worktree $(basename "$wt")"
    id="worktree:$(_perf_tilde "$wt")"
    _disk_say "worktree $(_perf_tilde "$wt"): branch ${branch:-(detached)}, last change $age day(s) ago, merged: ${into:-no}"
    if (( age >= days )); then
        why="no commit, status or file change in $age days"
    elif [[ -n "$into" ]] && (( age >= 1 )); then
        why="${branch:-its commit} is merged into $into, and nothing changed in $age day(s)"
    else
        _disk_add "$id" "$label" "$wt" active "" "" "" ""
        DISK_REPO_ACTIVE=1
        return 0
    fi
    risk="$(_disk_wt_risk "$wt" "$repo" "$branch")"
    if [[ -n "$risk" ]]; then
        _disk_add "$id" "$label" "$wt" yours "A git worktree of $(_perf_tilde "$repo"), on ${branch:-a detached HEAD}." \
            "$why, but it has $risk (git status -z --ignored=matching --untracked-files=all, git ls-files -v, its HEAD reflog and refs)" \
            "what is listed above would be lost" ""
        return 0
    fi
    if [[ -n "$branch" ]]; then
        keeps="branch $branch stays in the repo with all its commits (git worktree remove never deletes a branch)"
    else
        refs="$(_disk_git -C "$repo" for-each-ref --contains "$head" --count=1 --format='%(refname:short)' refs/heads refs/tags refs/remotes 2>/dev/null)" || refs=""
        keeps="its commit stays reachable from $refs"
    fi
    _disk_add "$id" "$label" "$wt" stale "A git worktree of $(_perf_tilde "$repo"), on ${branch:-a detached HEAD}." \
        "$why; no changes, no untracked files, ignored only build folders, no file hidden from git status, no commit only its reflog names (git status -z --ignored=matching --untracked-files=all, git ls-files -v, its HEAD reflog and refs)" \
        "the folder goes, with its build folders ($DISK_BUILD_DIRS) and everything inside them: git shows such a folder as one entry, so what is in it is not looked at; $keeps" \
        "git -c status.showUntrackedFiles=all -C $(_disk_q "$repo") worktree remove $(_disk_q "$wt")"
    _disk_set_heavy "$id" worktree "$repo" "removes clean worktree directory and its ignored build folders ($keeps)"
}

# _disk_scan_worktrees REPO NOW DAYS — its linked worktrees (not locked, not
# prunable), and folders under .claude/worktrees git does not list. Folders
# are compared with git's list by device:inode, never by spelling.
_disk_scan_worktrees() {
    local repo="$1" now="$2" days="$3" line wt="" head="" branch="" skip=0 n=0 registered=$'\n' d id
    while IFS= read -r line; do
        case "$line" in
            "worktree "*) wt="$(_disk_home_path "${line#worktree }")"; head=""; branch=""; skip=0 ;;
            "HEAD "*)     head="${line#HEAD }" ;;
            "branch "*)   branch="${line#branch refs/heads/}" ;;
            locked*|prunable*|bare) skip=1 ;;
            "")
                if [[ -n "$wt" ]]; then
                    n=$((n + 1))
                    if [[ -d "$wt" ]]; then
                        registered="$registered$(_perf_file_id "$wt")"$'\n'
                        if (( n > 1 && skip == 0 )); then
                            _disk_worktree "$repo" "$wt" "$head" "$branch" "$now" "$days"
                        fi
                    fi
                fi
                wt="" ;;
        esac
    done < <(_disk_git -C "$repo" worktree list --porcelain 2>/dev/null || true; echo "")
    (( n > 0 )) && [[ -d "$repo/.claude/worktrees" ]] || return 0
    for d in "$repo/.claude/worktrees"/*; do
        [[ -d "$d" && ! -L "$d" ]] || continue
        id="$(_perf_file_id "$d")"
        [[ -n "$id" ]] || continue
        case "$registered" in *$'\n'"$id"$'\n'*) continue ;; esac
        if [[ -e "$d/.git" ]]; then
            _disk_add "leftover:$(_perf_tilde "$d")" "$(basename "$repo") folder $(basename "$d")" "$d" yours \
                "A folder under $(_perf_tilde "$repo")/.claude/worktrees with its own .git." \
                "git worktree list for $(_perf_tilde "$repo") does not include it, but it has a .git entry: a worktree of another repo, a clone, or one git lost track of" \
                "whatever is in it: never offered" ""
        else
            _disk_add "leftover:$(_perf_tilde "$d")" "$(basename "$repo") leftover $(basename "$d")" "$d" stale \
                "A folder under $(_perf_tilde "$repo")/.claude/worktrees, without a .git entry." \
                "git worktree list does not include it and it has no .git: what is left after a worktree was pruned or half removed" \
                "whatever is in it: git does not track it any more, so look first" "rm -rf $(_disk_q "$d")"
        fi
    done
    return 0
}

# _disk_build_risk REPO NAME — why REPO/NAME is not plain build output that
# may be removed, or nothing: git tracks something in it, or git does not
# ignore the folder itself (then nothing says a build made it, and it may
# hold your own files). Asked at the scan and again right before the rm.
_disk_build_risk() {
    local repo="$1" art="$2" rc=0
    if [[ -n "$(_disk_git -C "$repo" ls-files -- "$art" 2>/dev/null | head -n 1)" ]]; then
        echo "git tracks files in it"
        return 0
    fi
    _disk_git -C "$repo" check-ignore -q -- "$art" 2>/dev/null || rc=$?
    case "$rc" in
        0) ;;
        1) echo "git does not ignore it (git check-ignore), so nothing says a build made it: it may hold your own files" ;;
        *) echo "git check-ignore failed, so whether git ignores it is unknown" ;;
    esac
    return 0
}

# _disk_scan_repo REPO NOW DAYS — build output at the repo's root that git
# does not track, and its worktrees. In a repo unchanged in DAYS a folder git
# ignores is stale, and a CONFIRM cleanup (but never .venv: a venv often
# cannot be rebuilt exactly, so it stays report-only); one git does not
# ignore is yours. In a repo changed since, counted as active and not listed.
_disk_scan_repo() {
    local repo="$1" now="$2" days="$3" age art tracked name id risk
    name="$(basename "$repo")"
    age=$(( (now - $(_disk_last_change "$repo" "$repo/.git")) / 86400 ))
    _disk_say "repo $(_perf_tilde "$repo"): last change $age day(s) ago (git log -1, the index's and the folder's times)"
    DISK_REPO_ACTIVE=0
    tracked="$(_disk_git -C "$repo" ls-files -- node_modules target .next .turbo dist .venv 2>/dev/null | cut -d/ -f1 | sort -u)" || true
    for art in node_modules target .next .turbo dist .venv; do
        [[ -d "$repo/$art" && ! -L "$repo/$art" ]] || continue
        printf '%s\n' "$tracked" | grep -Fxq -- "$art" && continue
        id="build:$(_perf_tilde "$repo/$art")"
        if (( age >= days )); then
            risk="$(_disk_build_risk "$repo" "$art")"
            if [[ -n "$risk" ]]; then
                _disk_add "$id" "$name/$art" "$repo/$art" yours \
                    "A folder named $art at the root of $(_perf_tilde "$repo"), which git does not track." \
                    "$name has had no commit or change in $age days, but $risk" \
                    "whatever is in it: never offered" "" "" "" "$repo"
            elif [[ "$art" == .venv ]]; then
                _disk_add "$id" "$name/$art" "$repo/$art" stale \
                    "A Python venv of $(_perf_tilde "$repo"), which git ignores." \
                    "$name has had no commit or change in $age days (git log -1, index and folder times)" \
                    "the venv and everything installed into it; rebuilding it exactly needs the project's lock file and the same Python, so --fix never removes it" \
                    "rm -rf $(_disk_q "$repo/$art")" "" "" "$repo"
            else
                _disk_add "$id" "$name/$art" "$repo/$art" stale \
                    "Build output or dependencies of $(_perf_tilde "$repo"), which git ignores and does not track." \
                    "$name has had no commit or change in $age days (git log -1, index and folder times), and git ignores $art (git check-ignore)" \
                    "the next install or build in $name recreates it: minutes" "rm -rf $(_disk_q "$repo/$art")" "" "" "$repo"
                _disk_set_heavy "$id" build-dir "$repo/$art" "ignored $art in a repo untouched for $age days; the next install or build recreates it"
            fi
        else
            _disk_add "build:$(_perf_tilde "$repo/$art")" "$name/$art" "$repo/$art" active "" "" "" ""
            DISK_REPO_ACTIVE=1
        fi
    done
    _disk_scan_worktrees "$repo" "$now" "$days"
    (( DISK_REPO_ACTIVE == 0 )) || DISK_ACTIVE_REPOS=$((DISK_ACTIVE_REPOS + 1))
    return 0
}

# Repos are visited once each, by device:inode: a code folder reached twice
# (a symlink, two spellings on a case-insensitive disk) lists its repos once.
_disk_scan_trees() {
    command_exists git || return 0
    local now days repo d id seen=$'\n'
    now="$(date +%s)"
    days="${TUIDEV_DISK_STALE_DAYS:-30}"
    while IFS= read -r d; do
        _disk_say "code folder $(_perf_tilde "$d"): repos to depth ${TUIDEV_DISK_DEPTH:-4}, skipping node_modules, .venv, target, .claude"
    done < <(perf_code_dirs)
    while IFS= read -r repo; do
        [[ -n "$repo" && -d "$repo" ]] || continue
        id="$(_perf_file_id "$repo")"
        [[ -n "$id" ]] || id="$repo"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        _disk_scan_repo "$repo" "$now" "$days"
    done < <(perf_code_dirs | while IFS= read -r d; do _disk_find_repos "$d"; done)
    return 0
}

# _disk_measure — du -sk once per item not yet sized, TUIDEV_DISK_JOBS at a
# time. Each du gets its item's index beside it, so paths need no parsing.
_disk_measure() {
    local i kb n=0 list=()
    for i in ${DISK_ID[@]+"${!DISK_ID[@]}"}; do
        [[ -z "${DISK_KB[$i]}" ]] || continue
        list+=("$i" "${DISK_PATH[$i]}")
        n=$((n + 1))
    done
    if (( n > 0 )); then
        _disk_say "measuring $n place(s) with du -sk, ${TUIDEV_DISK_JOBS:-8} at a time"
        local par=(-P "${TUIDEV_DISK_JOBS:-8}")
        printf 'x\0' | xargs -0 -n 1 -P 2 true 2>/dev/null || par=()
        # shellcheck disable=SC2016  # $0 and $1 belong to the sh xargs starts
        while IFS=$'\t' read -r i kb; do
            [[ "$i" =~ ^[0-9]+$ ]] || continue
            DISK_KB[i]="$kb"
        done < <(printf '%s\0' "${list[@]}" | xargs -0 -n 2 ${par[@]+"${par[@]}"} sh -c \
            'printf "%s\t%s\n" "$0" "$(du -sk "$1" 2>/dev/null | cut -f1 | head -n 1)"' 2>/dev/null || true)
    fi
    for i in ${DISK_ID[@]+"${!DISK_ID[@]}"}; do
        [[ "${DISK_KB[$i]}" =~ ^[0-9]+$ ]] || DISK_KB[i]=0
    done
    return 0
}

# _disk_read_ps — the process table, once: `PID ARGS` per line; and with it
# which of fnm's per-shell links belong to running shells (_disk_fnm_links).
_disk_read_ps() {
    if DISK_PS="$(ps -Ao pid=,args= 2>/dev/null)" && [[ -n "$DISK_PS" ]]; then
        DISK_PS_OK=true
    else
        DISK_PS=""; DISK_PS_OK=false
    fi
    _DISK_CWDS=""; _DISK_CWDS_STATE=unread
    _disk_fnm_links
}

# The working folders of this user's processes, `PID PATH` per line, read
# with the process table but only when an item needs them (_disk_load_cwds,
# called outside a subshell so the answer is kept): from /proc on Linux, from
# lsof (-d cwd) elsewhere. _DISK_CWDS_STATE is unread, ok, or fail when they
# could not be read: then nothing that depends on them is offered.
_DISK_CWDS=""
_DISK_CWDS_STATE=unread

# _disk_bounded SECS CMD... — CMD's stdout, with the status CMD ended with, or
# 124/137/143 when it ran past SECS seconds and was stopped (timeout, else
# gtimeout, else a background watchdog that is stopped with its sleep). The
# output goes through a temp file, not a pipe, so a child the stop leaves
# behind cannot keep the caller's `$(...)` open. Stdin is closed.
_disk_bounded() {
    local secs="$1" f pid wd rc=0; shift
    f="$(umask 077; mktemp "${TMPDIR:-/tmp}/tuidev-disk-out.XXXXXX")" || return 1
    if command_exists timeout; then
        timeout "$secs" "$@" > "$f" 2>/dev/null < /dev/null || rc=$?
    elif command_exists gtimeout; then
        gtimeout "$secs" "$@" > "$f" 2>/dev/null < /dev/null || rc=$?
    else
        "$@" > "$f" 2>/dev/null < /dev/null &
        pid=$!
        (
            sleep "$secs" &
            sp=$!
            trap 'kill "$sp" 2>/dev/null; exit 0' TERM
            wait "$sp"
            kill "$pid" 2>/dev/null
        ) > /dev/null 2>&1 &
        wd=$!
        { wait "$pid" || rc=$?; } 2> /dev/null
        { kill "$wd" || true; } > /dev/null 2>&1
        { wait "$wd" || true; } > /dev/null 2>&1
    fi
    cat "$f"
    rm -f "$f"
    return "$rc"
}

# _disk_read_cwds — fill _DISK_CWDS and _DISK_CWDS_STATE. On Linux one `ls -ld`
# reads every cwd link of this user's processes; only a process it did not
# answer for (it ended meanwhile, a zombie, or unreadable) is looked at one by
# one, and an unreadable one holds everything back. Elsewhere lsof runs
# without -b blocking on stale mounts (-b -w) and for a few seconds at most
# (TUIDEV_DISK_LSOF_TIMEOUT); one that times out, or answers nothing, means
# the folders could not be read.
_disk_read_cwds() {
    local p c st out rc=0 fast pid
    local -a own=() links=()
    _DISK_CWDS=""; _DISK_CWDS_STATE=fail
    set -- "$DISK_PROC"/[0-9]*
    if [[ -e "$1" ]]; then
        for p in "$@"; do
            [[ -O "$p" ]] || continue
            own+=("${p##*/}"); links+=("$p/cwd")
        done
        fast=""
        if [[ ${#links[@]} -gt 0 ]]; then
            fast="$(printf '%s\0' "${links[@]}" | xargs -0 ls -ld 2>/dev/null | P="$DISK_PROC" awk '
                BEGIN { P = ENVIRON["P"] }
                {
                    i = index($0, " " P "/"); if (i == 0) next
                    r = substr($0, i + 2 + length(P)); n = index(r, "/cwd -> "); if (n < 2) next
                    t = substr(r, n + 8); if (t != "") print substr(r, 1, n - 1) " " t
                }')" || fast=""
        fi
        [[ -z "$fast" ]] || _DISK_CWDS="$fast"$'\n'
        # What the one call did not answer for, one by one as before.
        # shellcheck disable=SC2046  # pids are digits
        for pid in $({ printf '%s\n' "$fast"; echo END; printf '%s\n' ${own[@]+"${own[@]}"}; } |
            awk '/^END$/ { e = 1; next } !e { seen[$1] = 1; next } e && !($1 in seen) { print $1 }'); do
            p="$DISK_PROC/$pid"
            if c="$(readlink "$p/cwd" 2>/dev/null)" && [[ -n "$c" ]]; then
                _DISK_CWDS="$_DISK_CWDS$pid $c"$'\n'
                continue
            fi
            [[ -e "$p" ]] || continue                              # it ended meanwhile
            st="$(sed 's/.*) //' "$p/stat" 2>/dev/null | awk '{ print $1; exit }')" || st=""
            [[ "$st" == Z ]] && continue                           # a zombie has no cwd
            _DISK_CWDS=""
            return 0
        done
        _DISK_CWDS_STATE=ok
        return 0
    fi
    command_exists lsof || return 0
    out="$(_disk_bounded "${TUIDEV_DISK_LSOF_TIMEOUT:-5}" lsof -b -w -nP -a -d cwd -u "$(id -u)" -F pn)" || rc=$?
    case "$rc" in 124|137|143) return 0 ;; esac                    # it hung: could not read
    _DISK_CWDS="$(printf '%s\n' "$out" | awk '/^p/ { p = substr($0, 2) } /^n/ && p != "" { print p " " substr($0, 2) }')" || _DISK_CWDS=""
    # Our own shell always has one: none at all means lsof could not look.
    if [[ -n "$_DISK_CWDS" ]]; then _DISK_CWDS="$_DISK_CWDS"$'\n'; _DISK_CWDS_STATE=ok; fi
    return 0
}

# _disk_needs_cwds I — whether item I's busy check looks at working folders:
# what CONFIRM removes as a folder.
_disk_needs_cwds() {
    case "${DISK_HEAVY_KIND[$1]:-}" in dir|build-dir|cargo-cache|worktree) return 0 ;; esac
    case "${DISK_ID[$1]}" in build:*|worktree:*) return 0 ;; esac
    return 1
}

# _disk_load_cwds — read the working folders once, when an item needs them.
_disk_load_cwds() {
    local i
    [[ "$_DISK_CWDS_STATE" == unread ]] || return 0
    for i in ${DISK_ID[@]+"${!DISK_ID[@]}"}; do
        if _disk_needs_cwds "$i"; then _disk_read_cwds; return 0; fi
    done
    return 0
}

# _disk_cwd_in PATH — a process working inside PATH, as "pid N: working in
# DIR"; why that is unknown when the working folders could not be read;
# nothing otherwise. PATH is compared as given and resolved.
_disk_cwd_in() {
    local real
    [[ "$_DISK_CWDS_STATE" != unread ]] || _disk_read_cwds
    if [[ "$_DISK_CWDS_STATE" != ok ]]; then
        echo "the working folders of running processes could not be read (/proc or lsof), so whether one works in it is unknown"
        return 0
    fi
    real="$(cd "$1" 2>/dev/null && pwd -P)" || real="$1"
    printf '%s' "$_DISK_CWDS" | A="$1" B="$real" awk '
        BEGIN { a = ENVIRON["A"]; b = ENVIRON["B"] }
        {
            pid = $1; c = substr($0, length($1) + 2)
            if (c == a || c == b || index(c, a "/") == 1 || index(c, b "/") == 1) { print "pid " pid ": working in " c; exit }
        }' || true
}

# _disk_proc KIND ARG — the first running process KIND matches, as "pid N:
# ARGS". KIND is a tool's id (its own processes), or `path` (ARG appears in
# the command line).
_disk_proc() {
    printf '%s\n' "$DISK_PS" | K="$1" P="${2:-}" awk '
        BEGIN { k = ENVIRON["K"]; p = ENVIRON["P"] }
        {
            pid = $1; a = $0; sub(/^ *[0-9]+ +/, "", a)
            split(a, w, " "); b = w[1]; sub(/.*\//, "", b)
            hit = 0
            if (k == "go") hit = (b == "go" || b == "gopls" || w[1] ~ /\/pkg\/tool\//)
            else if (k == "npm" || k == "npx") hit = (b == "npm" || b == "npx" || a ~ /np[mx]-cli\.js/)
            else if (k == "pnpm" || k == "pnpm-cache") hit = (b == "pnpm" || b == "pnpx" || a ~ /pnpm\.c?js/)
            else if (k == "bun") hit = (b == "bun" || b == "bunx")
            else if (k == "uv") hit = (b == "uv" || b == "uvx")
            else if (k == "pip") hit = (b ~ /^pip[0-9.]*$/ || a ~ / -m pip( |$)/)
            else if (k == "brew") hit = (b == "brew" || a ~ /Homebrew\/(brew\.rb|brew\.sh)/)
            else if (k == "cocoapods" || k ~ /^cocoapods-repo:/) hit = (b == "pod")
            else if (k == "deno") hit = (b == "deno")
            else if (k == "yarn-berry" || k == "yarn-classic") hit = (b == "yarn" || b == "yarnpkg")
            else if (k == "cypress") hit = (b == "Cypress" || a ~ /cypress/)
            else if (k == "playwright") hit = (a ~ /playwright/)
            else if (k == "cargo" || k == "cargo-git") hit = (b == "cargo" || b == "rustc")
            else if (k == "gradle" || k == "gradle-dists" || k == "gradle-jdks") hit = (b == "gradle" || a ~ /GradleDaemon|gradlew/)
            else if (k == "xcode-derived" || k == "xcode-devicesupport" || k == "coresimulator") hit = (b == "Xcode" || b == "xcodebuild" || b == "Simulator" || b == "simctl")
            else if (k == "podman") hit = (b == "podman")
            else if (k == "docker") hit = (b == "docker")
            else if (k == "path") hit = (p != "" && index(a, p) > 0)
            if (hit) { print "pid " pid ": " substr(a, 1, 70); exit }
        }' || true
}

# _disk_fnm_shell_using VERSION — a running shell whose fnm link points at
# VERSION (`fnm use` in it), as "pid N: ..."; nothing otherwise. Reads
# DISK_FNM_LIVE, which holds only the links of running shells.
_disk_fnm_shell_using() {
    printf '%s\n' "$DISK_FNM_LIVE" | awk -v v="$1" '{
        t = $0; sub(/^[0-9]+ /, "", t)
        if (t ~ ("/node-versions/" v "$") || index(t, "/node-versions/" v "/") > 0) {
            print "pid " $1 ": a shell whose fnm use points at it"; exit
        } }' || true
}

# _disk_busy I — why item I must not be touched now, or nothing: its tool
# running, it being written to this minute, a process running from it, a
# running shell using it. Reads DISK_PS and DISK_FNM_LIVE.
_disk_busy() {
    local id="${DISK_ID[$1]}" path="${DISK_PATH[$1]}" r=""
    [[ "$DISK_PS_OK" == true ]] || { echo "the process table could not be read (ps), so nothing can be checked"; return 0; }
    case "$id" in
        go-build|go-mod) r="$(_disk_proc go)" ;;
        npm|npx|pnpm|pnpm-cache|bun|uv|pip|cocoapods|cocoapods-repo:*|deno|yarn-berry|yarn-classic|cypress|playwright|brew|cargo|cargo-git|gradle|gradle-dists|gradle-jdks|xcode-derived|xcode-devicesupport|coresimulator|podman|docker)
            r="$(_disk_proc "$id")" ;;
        build:*|worktree:*)
            r="$(_disk_proc path "$path")" ;;
        node:*)
            r="$(_disk_proc path "/node-versions/${id#node:}/")"
            [[ -n "$r" ]] || r="$(_disk_fnm_shell_using "${id#node:}")" ;;
        python:*)
            r="$(_disk_proc path "$path/")" ;;
    esac
    # A shell, an editor or a dev server working inside a folder rm or git
    # worktree remove would take: its command line need not name the path.
    if [[ -z "$r" ]] && _disk_needs_cwds "$1"; then
        r="$(_disk_cwd_in "$path")"
        if [[ -n "$r" && "$r" != "pid "* ]]; then printf '%s\n' "$r"; return 0; fi
    fi
    if [[ -n "$r" ]]; then
        printf 'in use: %s\n' "$r"
        return 0
    fi
    case "$id" in
        go-build|go-mod|npm|npx|pnpm|pnpm-cache|bun|uv|pip|cocoapods|cocoapods-repo:*|deno|yarn-berry|yarn-classic|cypress|playwright|brew|cargo|cargo-git|gradle|gradle-dists|gradle-jdks|xcode-derived|xcode-devicesupport|node-gyp|build:*)
            if [[ -n "$(find "$path" -maxdepth 2 -mmin -2 -print 2>/dev/null | head -n 1)" ]]; then
                echo "being written: something in it changed in the last 2 minutes"
            fi ;;
    esac
    return 0
}

# disk_collect [--quick] — find and measure everything. --quick leaves out the
# repos in the code folders (and so the search for venvs).
disk_collect() {
    local line
    DISK_ID=(); DISK_LABEL=(); DISK_PATH=(); DISK_KB=(); DISK_VERDICT=(); DISK_WHAT=(); DISK_WHY=()
    DISK_COST=(); DISK_RECLAIM=(); DISK_FIX=(); DISK_REPO=(); DISK_BLOCK=(); DISK_ACTIVE_REPOS=0
    DISK_TIER=(); DISK_HEAVY_KIND=(); DISK_HEAVY_TARGET=(); DISK_HEAVY_WARN=()
    DISK_PINS=""; DISK_PINS_SCANNED=false
    DISK_VENVS=""; DISK_VENVS_SCANNED=false; _DISK_SEEN=$'\n'
    DISK_QUICK=false; [[ "${1:-}" == --quick ]] && DISK_QUICK=true
    _DISK_HOME_REAL="$(cd "$HOME" 2>/dev/null && pwd -P)" || _DISK_HOME_REAL=""
    _disk_step "Looking, read-only: each place is sized with one du -sk; nothing under your home is written."
    line="$(df -Pk "$HOME" 2>/dev/null | awk 'NR == 2 { printf "%.0f %.0f\n", $2 * 1024, $4 * 1024 }')" || true
    read -r DISK_TOTAL_BYTES DISK_FREE_BYTES <<< "${line:-0 0}" || true
    [[ "$DISK_TOTAL_BYTES" =~ ^[0-9]+$ ]] || DISK_TOTAL_BYTES=0
    [[ "$DISK_FREE_BYTES" =~ ^[0-9]+$ ]] || DISK_FREE_BYTES=0
    _disk_read_ps
    if [[ "$DISK_PS_OK" == true ]]; then
        _disk_say "processes: read once with ps -Ao pid,args, to tell what is in use"
    else
        _disk_say "processes: ps could not be read, so nothing will be offered for --fix"
    fi
    _disk_step "1/5 tool caches and package stores"
    _disk_scan_caches
    _disk_step "2/5 container storage"
    _disk_scan_containers
    if [[ "$DISK_QUICK" == true ]]; then
        _disk_step "3/5 repos: skipped (--quick)"
    else
        _disk_step "3/5 repos and worktrees in your code folders (the slow part)"
        _disk_scan_trees
    fi
    _disk_step "4/5 Node, Python and other installed versions, agent transcripts"
    _disk_scan_runtimes
    _disk_scan_managers
    _disk_scan_agents
    _disk_step "5/5 measuring ${#DISK_ID[@]} place(s) with du -sk"
    _disk_measure
    _disk_load_cwds
    _disk_say "Not looked at: the rest of your home folder (there is no home-wide walk), app data, browser and system caches, Downloads, Trash, anything outside the places above, and repos deeper than ${TUIDEV_DISK_DEPTH:-4} levels in the code folders."
    return 0
}

# ----------------------------------------------------------------------------
# Totals, the one decision, report, explain, JSON
# ----------------------------------------------------------------------------

# disk_sum VERDICT — KB of every item with VERDICT, listed or not.
disk_sum() {
    local i s=0
    for i in ${DISK_ID[@]+"${!DISK_ID[@]}"}; do
        if [[ "${DISK_VERDICT[$i]}" == "$1" ]]; then s=$((s + DISK_KB[i])); fi
    done
    echo "$s"
}

# _disk_order — indices of the listed items: grouped by verdict (regenerable,
# stale, managed, yours), largest first.
_disk_order() {
    local i r kb
    for i in ${DISK_ID[@]+"${!DISK_ID[@]}"}; do
        kb="${DISK_KB[$i]:-0}"
        case "${DISK_VERDICT[$i]}" in
            regenerable) r=1 ;;
            stale)       r=2 ;;
            managed)     r=3 ;;
            yours)       r=4; (( kb >= DISK_YOURS_MIN_KB )) || continue ;;
            *)           continue ;;
        esac
        (( kb >= DISK_MIN_KB )) || [[ "${DISK_ID[$i]}" == fnm-links ]] || continue
        printf '%s\t%s\t%s\n' "$r" "$kb" "$i"
    done | sort -t "$(printf '\t')" -k1,1n -k2,2nr | cut -f3
}

# _disk_allowed COMMAND — the only SAFE cleanup commands disk_apply will run:
# each tool's own, never rm.
_disk_allowed() {
    case "$1" in
        "go clean -cache"|"npm cache clean --force"|"pnpm store prune"|"bun pm cache rm" \
        |"uv cache prune"|"pip3 cache purge"|"pod cache clean --all" \
        |"deno clean"|"env COREPACK_ENABLE_NETWORK=0 yarn cache clean --mirror" \
        |"env COREPACK_ENABLE_NETWORK=0 yarn cache clean"|"cypress cache prune")
            return 0 ;;
    esac
    [[ "$1" =~ ^fnm\ uninstall\ v[0-9]+\.[0-9]+\.[0-9]+$ ]] && return 0
    [[ "$1" =~ ^uv\ python\ uninstall\ [a-z]+-[0-9][0-9a-z.+]*-[a-z0-9_]+-[a-z0-9_]+-[a-z0-9_]+$ ]] && return 0
    return 1
}

# _disk_allowed_heavy ID COMMAND — strict allowlist for CONFIRM tool commands.
_disk_allowed_heavy() {
    case "$1:$2" in
        brew:"env HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_AUTOREMOVE=1 brew cleanup -s --prune=all") return 0 ;;
        go-mod:"go clean -modcache") return 0 ;;
        coresimulator:"xcrun simctl delete unavailable") return 0 ;;
        podman:"podman image prune -f") return 0 ;;
        docker:"docker image prune -f") return 0 ;;
        playwright:"playwright uninstall --all") return 0 ;;
        pnpm:"pnpm store prune") return 0 ;;
    esac
    return 1
}

_disk_offerable_tier1() {
    [[ "${DISK_TIER[$1]:-}" == 1 ]] || return 1
    if [[ -z "${DISK_FIX[$1]}" ]] || ! _disk_allowed "${DISK_FIX[$1]}"; then return 1; fi
    case "${DISK_VERDICT[$1]}:${DISK_ID[$1]}" in
        regenerable:*|stale:node:*|stale:python:*) return 0 ;;
    esac
    return 1
}

_disk_offerable_tier2() {
    local kind="${DISK_HEAVY_KIND[$1]:-}" target="${DISK_HEAVY_TARGET[$1]:-}" id="${DISK_ID[$1]}"
    [[ -n "$kind" ]] || return 1
    if [[ "${DISK_TIER[$1]:-}" != 2 ]]; then
        # SAFE pnpm held back solely because ~/.npmrc exists can opt in at CONFIRM.
        [[ "$id" == pnpm && "$kind" == cmd && "${DISK_BLOCK[$1]}" == "pnpm's store could not be confirmed: ~/.npmrc"* ]] || return 1
    fi
    case "$kind" in
        cmd)
            _disk_allowed_heavy "$id" "$target" ;;
        dir)
            case "${DISK_VERDICT[$1]}:$id" in
                regenerable:npx|regenerable:pnpm-cache|regenerable:node-gyp|regenerable:cargo-git \
                |regenerable:gradle|regenerable:gradle-dists|regenerable:gradle-jdks \
                |regenerable:cocoapods-repo:master|regenerable:cocoapods-repo:trunk|regenerable:xcode-derived|regenerable:xcode-devicesupport)
                    return 0 ;;
                stale:npx|stale:pnpm-cache|stale:node-gyp|stale:cargo-git \
                |stale:gradle|stale:gradle-dists|stale:gradle-jdks \
                |stale:cocoapods-repo:master|stale:cocoapods-repo:trunk|stale:xcode-derived|stale:xcode-devicesupport)
                    return 0 ;;
            esac
            return 1 ;;
        cargo-cache)
            [[ "$id" == cargo && ( "${DISK_VERDICT[$1]}" == regenerable || "${DISK_VERDICT[$1]}" == stale ) ]] ;;
        build-dir)
            [[ "$id" == build:* && "${DISK_VERDICT[$1]}" == stale && -n "${DISK_REPO[$1]}" ]] \
                && _disk_is_build_name "$(basename "${DISK_PATH[$1]}")" ;;
        fnm-links)
            [[ "$id" == fnm-links && "${DISK_VERDICT[$1]}" == stale ]] ;;
        worktree)
            [[ "$id" == worktree:* && "${DISK_VERDICT[$1]}" == stale && -n "$target" && -e "$target/.git" ]] ;;
        *) return 1 ;;
    esac
}

# _disk_offerable I — whether --fix may consider item I: one of the two
# fixed lists covers it. Its tier (_disk_class) says who may say yes.
_disk_offerable() {
    _disk_offerable_tier1 "$1" || _disk_offerable_tier2 "$1"
}

# _disk_is_tier1_run I — whether item I runs its tool's command from
# _disk_allowed, rather than through its heavy kind.
_disk_is_tier1_run() { _disk_offerable_tier1 "$1" && [[ -z "${DISK_BLOCK[$1]}" ]]; }

# _disk_class I — item I's tier, for fix_allows: safe, confirm or never.
#   safe     a tool's own cache command (_disk_allowed), which the tool
#            fills again by itself
#   confirm  a superseded runtime (fnm uninstall, uv python uninstall), and
#            everything on the heavy list (_disk_offerable_tier2): pnpm's
#            prune when ~/.npmrc may point the store elsewhere, other tools'
#            heavier commands, folders removed with rm, fnm's links, a clean
#            idle worktree
#   never    the rest: yours, another tool's storage, by hand
# An item on both lists (pnpm) is safe unless its block sends it to the
# heavy one.
_disk_class() {
    if _disk_offerable_tier1 "$1" && { [[ -z "${DISK_BLOCK[$1]}" ]] || ! _disk_offerable_tier2 "$1"; }; then
        case "${DISK_FIX[$1]}" in
            "fnm uninstall "*|"uv python uninstall "*) echo confirm ;;
            *) echo safe ;;
        esac
    elif _disk_offerable_tier2 "$1"; then echo confirm
    else echo never
    fi
}

# _disk_needs_terminal I — whether item I runs only after a yes typed at a
# terminal, never on --yes: every CONFIRM item.
_disk_needs_terminal() { [[ "$(_disk_class "$1")" == confirm ]]; }

# _disk_undo_text I — how to get back what item I's cleanup removes, for the
# card and the log. One line, no tabs.
_disk_undo_text() {
    local fix="${DISK_FIX[$1]}"
    if _disk_is_tier1_run "$1"; then
        case "$fix" in
            "fnm uninstall "*)       echo "fnm install ${fix#fnm uninstall }" ;;
            "uv python uninstall "*) echo "uv python install ${fix#uv python uninstall }" ;;
            *) echo "none needed: the tool downloads or rebuilds it on next use" ;;
        esac
        return 0
    fi
    case "${DISK_HEAVY_KIND[$1]:-}" in
        worktree)  echo "git worktree add brings a checkout back: the branch and its commits stay in the repo" ;;
        fnm-links) echo "none needed: the links of processes that are gone" ;;
        dir|build-dir|cargo-cache)
            case "${DISK_ID[$1]}" in
                cocoapods-repo:*) echo "none: the folder is deleted; pod install fetches the public specs again (trunk from the CDN; master is cloned again only for a Podfile that names it)" ;;
                *) echo "none: the folder is deleted; its tool downloads or rebuilds it on next use" ;;
            esac ;;
        cmd)
            case "${DISK_ID[$1]}" in
                playwright) echo "npx playwright install" ;;
                go-mod)     echo "go mod download, in each project" ;;
                pnpm)       echo "pnpm install, in each project" ;;
                brew)       echo "none: old versions and downloads are gone; brew downloads again on reinstall" ;;
                *)          echo "none: it cannot be undone" ;;
            esac ;;
        *) echo "none" ;;
    esac
}

# _disk_cmd_text I — the command item I's cleanup runs, exactly, for the
# card, the plan, the question and the summary.
_disk_cmd_text() {
    local path="${DISK_PATH[$1]}" target="${DISK_HEAVY_TARGET[$1]:-}"
    if _disk_is_tier1_run "$1"; then printf '%s\n' "${DISK_FIX[$1]}"; return 0; fi
    case "${DISK_HEAVY_KIND[$1]:-}" in
        cmd)         printf '%s\n' "$target" ;;
        dir|build-dir) printf 'rm -rf %s\n' "$(_disk_q "$path")" ;;
        cargo-cache) printf 'rm -rf %s %s\n' "$(_disk_q "$path/cache")" "$(_disk_q "$path/src")" ;;
        fnm-links)   printf 'rm -f %s/PID_* for each link whose PID is not running (ps and kill -0)\n' "$(_disk_q "$path")" ;;
        worktree)    printf 'git -c status.showUntrackedFiles=all -C %s worktree remove %s\n' "$(_disk_q "$target")" "$(_disk_q "$path")" ;;
        *)           printf '%s\n' "${DISK_RECLAIM[$1]}" ;;
    esac
}

# _disk_unsafe_path PATH [IS_WORKTREE] — real-folder & inside-$HOME guard.
_disk_unsafe_path() {
    local path="$1" is_wt="${2:-false}" real home
    [[ -d "$path" ]] || { echo "it is gone"; return 0; }
    [[ ! -L "$path" ]] || { echo "it is a symlink; only a real folder is acted on"; return 0; }
    real="$(cd "$path" 2>/dev/null && pwd -P)" || { echo "it cannot be resolved"; return 0; }
    home="$(cd "$HOME" 2>/dev/null && pwd -P)" || home="$HOME"
    case "$real" in
        /|"$home") echo "it resolves to $real"; return 0 ;;
        "$home"/*) ;;
        *) echo "it resolves outside your home ($real)"; return 0 ;;
    esac
    if [[ "$is_wt" == true ]]; then
        [[ -f "$path/.git" ]] || { echo "it is not a linked worktree (its .git is not a file)"; return 0; }
    else
        [[ ! -e "$path/.git" ]] || { echo "it is a repo root"; return 0; }
    fi
    return 0
}

# _disk_unsafe I — why item I's path must not be acted on, or nothing: not a
# folder, a symlink, outside $HOME once resolved, $HOME or / itself, or a
# repo root (a worktree must be a linked one).
_disk_unsafe() {
    case "${DISK_ID[$1]}" in
        worktree:*) _disk_unsafe_path "${DISK_PATH[$1]}" true ;;
        *)          _disk_unsafe_path "${DISK_PATH[$1]}" false ;;
    esac
}

# _disk_fix_reason I [--recheck] — the one decision: nothing when --fix may
# run item I's command now, else why not. The report, the JSON's fix_offered,
# --explain, the plan and the last check before each command all use it.
# --recheck looks again at what the scan decided: the Node version's global
# packages, the venvs that may use a Python, a worktree's git state, a build
# folder's ignore rule and its repo's last commit, and where a container
# engine runs.
_disk_fix_reason() {
    local r branch="" repo age
    if ! _disk_offerable "$1"; then
        case "${DISK_VERDICT[$1]}" in
            yours)   echo "it is yours" ;;
            managed) echo "its own tool owns the cleanup" ;;
            *)       echo "no cleanup --fix runs covers it: clear it by hand with the command shown, after a look" ;;
        esac
        return 0
    fi
    if [[ "${2:-}" == --recheck ]]; then
        case "${DISK_ID[$1]}" in
            node:*)   DISK_BLOCK[$1]="$(_disk_runtime_block "$1")" ;;
            python:*) [[ "$DISK_QUICK" == true ]] || _disk_find_venvs; DISK_BLOCK[$1]="$(_disk_runtime_block "$1")" ;;
            docker|podman)
                r="$(_disk_container_remote "${DISK_ID[$1]}")"
                [[ -z "$r" ]] || DISK_BLOCK[$1]="$r" ;;
        esac
        case "${DISK_HEAVY_KIND[$1]:-}" in
            worktree)
                branch="$(_disk_git -C "${DISK_PATH[$1]}" symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
                r="$(_disk_wt_risk "${DISK_PATH[$1]}" "${DISK_HEAVY_TARGET[$1]}" "$branch")"
                [[ -z "$r" ]] || DISK_BLOCK[$1]="$r" ;;
            build-dir)
                repo="${DISK_REPO[$1]}"
                r="$(_disk_build_risk "$repo" "$(basename "${DISK_PATH[$1]}")")"
                if [[ -z "$r" ]]; then
                    # A commit or an index write since; not the folder's own
                    # time, which the removal of a sibling build folder moves.
                    age="$(_disk_git -C "$repo" log -1 --format=%ct 2>/dev/null)" || age=""
                    r="$(_disk_mtime "$repo/.git/index")"
                    [[ "$r" =~ ^[0-9]+$ && ( ! "$age" =~ ^[0-9]+$ || "$r" -gt "$age" ) ]] && age="$r"
                    r=""
                    if [[ "$age" =~ ^[0-9]+$ ]]; then
                        age=$(( ($(date +%s) - age) / 86400 ))
                        (( age >= ${TUIDEV_DISK_STALE_DAYS:-30} )) || r="$(basename "$repo") changed $age day(s) ago, so its build output is in use"
                    fi
                fi
                [[ -z "$r" ]] || DISK_BLOCK[$1]="$r" ;;
        esac
    fi
    r="${DISK_BLOCK[$1]}"
    # pnpm with a ~/.npmrc: not SAFE (the store may be elsewhere), but a
    # CONFIRM cleanup a person may say yes to (_disk_class).
    if [[ "${DISK_ID[$1]}" == pnpm && "$r" == "pnpm's store could not be confirmed: ~/.npmrc"* ]] && _disk_offerable_tier2 "$1"; then
        r=""
    fi
    [[ -n "$r" ]] || r="$(_disk_unsafe "$1")"
    [[ -n "$r" ]] || r="$(_disk_busy "$1")"
    printf '%s' "$r"
    [[ -z "$r" ]] || echo ""
    return 0
}

# _disk_why_full I — the why, with what stops --fix now, for an item --fix
# would otherwise consider.
_disk_why_full() {
    local r="" s="--fix skips it now"
    if _disk_offerable "$1"; then r="$(_disk_fix_reason "$1")"; fi
    printf '%s%s%s\n' "${DISK_WHY[$1]}" "${r:+; $s: $r}" "$(_disk_confirm_note "$1" "$r")"
}

# _disk_confirm_note I REASON — for an item --fix offers now (REASON empty)
# as CONFIRM because of a block that keeps it from being SAFE (pnpm's prune
# with a ~/.npmrc): that block, as a clause for the why.
_disk_confirm_note() {
    [[ -z "$2" && -n "${DISK_BLOCK[$1]}" ]] && _disk_offerable "$1" || return 0
    printf '; CONFIRM, not SAFE: %s' "${DISK_BLOCK[$1]}"
}

_disk_heading() {
    case "$1" in
        regenerable) echo "regenerable: caches a tool rebuilds; safe to clear" ;;
        stale)       echo "stale: superseded or unused; safe after a look" ;;
        managed)     echo "managed: another tool owns the cleanup; use its command" ;;
        yours)       echo "yours: never offered for deletion; listed for information" ;;
    esac
}

# _disk_run_label I REASON — how the command line is introduced.
_disk_run_label() {
    if _disk_offerable "$1"; then
        if [[ -n "$2" ]]; then echo "$(fix_label "$(_disk_class "$1")") (--fix skips it now)"
        elif _disk_needs_terminal "$1"; then echo "CONFIRM (--fix asks, at a terminal only)"
        else echo "SAFE (--fix offers this)"
        fi
    elif [[ "${DISK_VERDICT[$1]}" == managed ]]; then echo "its tool"
    else echo "NEVER (by hand: --fix never runs this)"
    fi
}

disk_report() {
    local i v last="" shown=0 hidden=0 offered=0 t2=0 regen stale active pct=0 order reason skips cmd
    order="$(_disk_order)"
    if (( DISK_TOTAL_BYTES > 0 )); then
        pct=$(( DISK_FREE_BYTES * 100 / DISK_TOTAL_BYTES ))
        print_info "Free: $(_perf_human "$DISK_FREE_BYTES") of $(_perf_human "$DISK_TOTAL_BYTES") ($pct%) on the volume your home is on"
    fi
    while IFS= read -r i; do
        [[ -n "$i" ]] || continue
        v="${DISK_VERDICT[$i]}"
        if [[ "$v" != "$last" ]]; then
            echo ""
            echo -e "${BOLD}$(_disk_heading "$v")${NC}   $(_perf_human $(( $(disk_sum "$v") * 1024 ))) in all"
            last="$v"
        fi
        reason=""; skips="--fix skips it now"; cmd="${DISK_RECLAIM[$i]}"
        if _disk_offerable "$i"; then
            reason="$(_disk_fix_reason "$i")"; cmd="$(_disk_cmd_text "$i")"
        fi
        printf '  %9s  %s   %s\n' "$(_perf_human $((DISK_KB[i] * 1024)))" "${DISK_LABEL[$i]}" "$(_perf_tilde "${DISK_PATH[$i]}")"
        printf '             what: %s\n' "${DISK_WHAT[$i]}"
        printf '             why:  %s%s%s\n' "${DISK_WHY[$i]}" "${reason:+; $skips: $reason}" "$(_disk_confirm_note "$i" "$reason")"
        [[ -z "${DISK_COST[$i]}" ]] || printf '             cost: %s\n' "${DISK_COST[$i]}"
        if [[ -n "$cmd" ]]; then
            if _disk_offerable "$i" && [[ -z "$reason" ]]; then
                if _disk_needs_terminal "$i"; then t2=$((t2 + 1)); else offered=$((offered + 1)); fi
            fi
            printf '             %s: %s\n' "$(_disk_run_label "$i" "$reason")" "$cmd"
        fi
        shown=$((shown + 1))
    done <<< "$order"
    for i in ${DISK_ID[@]+"${!DISK_ID[@]}"}; do
        [[ "${DISK_VERDICT[$i]}" == active ]] && continue
        printf '%s\n' "$order" | grep -Fxq -- "$i" || hidden=$((hidden + 1))
    done
    regen="$(disk_sum regenerable)"; stale="$(disk_sum stale)"; active="$(disk_sum active)"
    echo ""
    if (( shown == 0 )); then
        print_success "Nothing over $(_perf_human $((DISK_MIN_KB * 1024))) that dev tools or agents left behind"
    fi
    print_info "Reclaimable now: $(_perf_human $(( (regen + stale) * 1024 ))) (regenerable $(_perf_human $((regen * 1024))), stale $(_perf_human $((stale * 1024))))"
    if (( DISK_ACTIVE_REPOS > 0 )); then
        print_info "In use: $(_perf_human $((active * 1024))) of build output and worktrees in $DISK_ACTIVE_REPOS repo(s) changed in the last ${TUIDEV_DISK_STALE_DAYS:-30} days, not listed"
    fi
    if (( hidden > 0 )); then
        print_info "$hidden smaller item(s) not shown ('--min 0' lists them; 'yours' shows from 1 GB unless --min is given)"
    fi
    if (( offered > 0 )); then
        print_info "'tuidev disk --fix' shows the plan for the $offered 'SAFE (--fix offers this)' line(s), then asks for each ('--fix --yes' runs them without asking). '--explain ID' says more about one; '--json' lists the IDs."
    fi
    if (( t2 > 0 )); then
        print_info "'tuidev disk --fix' also asks about the $t2 'CONFIRM' line(s), one at a time, only after a yes typed at a terminal: --yes never runs one."
    fi
    return 0
}

# _disk_group I — where item I goes in the summary, by what you can do about
# it: ready (SAFE and --fix offers it now), tier2 (CONFIRM and --fix asks
# about it now, at a terminal), held (--fix would, but not now), hand (a
# command only you run), managed, yours.
_disk_group() {
    local r
    [[ "${DISK_VERDICT[$1]}" != yours ]] || { echo yours; return 0; }
    if _disk_offerable "$1"; then
        r="$(_disk_fix_reason "$1")"
        if [[ -n "$r" ]]; then echo held
        elif _disk_needs_terminal "$1"; then echo tier2
        else echo ready
        fi
        return 0
    fi
    if [[ "${DISK_VERDICT[$1]}" == managed ]]; then echo managed; else echo hand; fi
}

_disk_group_title() {
    case "$1" in
        ready)   echo "SAFE: ready to clear|'--fix' asks before each one, default No; '--fix --yes' runs them" ;;
        tier2)   echo "CONFIRM: heavier cleanups|'--fix' asks before each, only at a terminal, one at a time; never with --yes" ;;
        hand)    echo "NEVER automated: safe to clear, by hand|rebuilt or downloaded again when needed; --fix never runs these" ;;
        held)    echo "Held back right now|--fix would offer these, but not as things stand" ;;
        managed) echo "NEVER automated: another tool's storage|clear it with that tool's own command" ;;
        yours)   echo "NEVER: yours|listed for information, never offered: it may hold work that exists nowhere else" ;;
    esac
}

# _disk_short TEXT — TEXT for a one-line row: as it is up to 64 characters,
# else its first clause (up to the first ": "), else cut.
_disk_short() {
    local t="$1"
    if (( ${#t} > 64 )) && [[ "$t" == *": "* ]]; then t="${t%%: *}"; fi
    if (( ${#t} > 64 )); then printf '%s...\n' "${t:0:61}"; else printf '%s\n' "$t"; fi
}

# _disk_size KB — the size column; an item listed for its count, not its
# bytes (fnm's links), shows a dash.
_disk_size() {
    if (( $1 == 0 )); then echo "-"; else _perf_human $(( $1 * 1024 )); fi
}

# disk_summary — the report a person starts from: one line per item, grouped
# by what to do about it, then the next step. Build output and worktrees, which
# come by the dozen, are one line each; disk_report (--details) and
# disk_explain (--explain ID) carry the what, why, cost and command.
disk_summary() {
    local i g rows="" folds="" order pct=0 title sum n kb right hidden=0 ready=0 t2=0 printed=0 fkb fn kind
    order="$(_disk_order)"
    if (( DISK_TOTAL_BYTES > 0 )); then
        pct=$(( DISK_FREE_BYTES * 100 / DISK_TOTAL_BYTES ))
        print_info "Free: $(_perf_human "$DISK_FREE_BYTES") of $(_perf_human "$DISK_TOTAL_BYTES") ($pct%) on the volume your home is on"
    fi
    while IFS= read -r i; do
        [[ -n "$i" ]] || continue
        g="$(_disk_group "$i")"
        if [[ "$g" == hand || "$g" == tier2 ]]; then
            case "${DISK_ID[$i]}" in
                build:*|worktree:*)
                    folds="$folds$g	${DISK_KB[$i]}	${DISK_ID[$i]%%:*}
"
                    continue ;;
            esac
        fi
        rows="$rows$g	${DISK_KB[$i]}	$i
"
    done <<< "$order"
    for g in ready tier2 hand held managed yours; do
        sum=0; n=0
        while IFS='	' read -r _ kb i; do
            [[ -n "$i" ]] || continue
            sum=$((sum + kb)); n=$((n + 1))
        done <<< "$( { printf '%s' "$rows"; printf '%s' "$folds"; } | grep "^$g	" || true)"
        (( n > 0 )) || continue
        [[ "$g" != ready ]] || ready=$n
        [[ "$g" != tier2 ]] || t2=$n
        title="$(_disk_group_title "$g")"
        echo ""
        echo -e "${BOLD}${title%%|*}${NC}   $(_perf_human $((sum * 1024)))   ${title#*|}"
        while IFS='	' read -r _ kb i; do
            [[ -n "$i" ]] || continue
            case "$g" in
                ready)   right="$(_disk_cmd_text "$i")" ;;
                tier2)   right="$(_disk_short "$(_disk_cmd_text "$i")")" ;;
                held)    right="$(_disk_short "$(_disk_fix_reason "$i")")" ;;
                managed) right="${DISK_RECLAIM[$i]:-$(_perf_tilde "${DISK_PATH[$i]}")}" ;;
                yours)   right="$(_perf_tilde "${DISK_PATH[$i]}")" ;;
                *)       right="$(_disk_short "${DISK_RECLAIM[$i]}")" ;;
            esac
            printf '  %9s  %-26s %-22s %s\n' "$(_disk_size "$kb")" "${DISK_LABEL[$i]}" "${DISK_ID[$i]}" "$right"
            printed=$((printed + 1))
        done <<< "$(printf '%s' "$rows" | grep "^$g	" | sort -t '	' -k2,2nr || true)"
        for kind in build worktree; do
            fkb=0; fn=0
            while IFS='	' read -r _ kb i; do
                [[ "$i" == "$kind" ]] || continue
                fkb=$((fkb + kb)); fn=$((fn + 1))
            done <<< "$(printf '%s' "$folds" | grep "^$g	" || true)"
            (( fn > 0 )) || continue
            printed=$((printed + 1))
            if [[ "$kind" == build && "$g" == tier2 ]]; then
                printf '  %9s  %s\n' "$(_perf_human $((fkb * 1024)))" "ignored build output and dependencies in $fn folder(s) of repos untouched for ${TUIDEV_DISK_STALE_DAYS:-30} days (--details lists them)"
            elif [[ "$kind" == build ]]; then
                printf '  %9s  %s\n' "$(_perf_human $((fkb * 1024)))" "build output and dependencies in $fn folder(s) of repos untouched for ${TUIDEV_DISK_STALE_DAYS:-30} days, never removed by --fix (--details lists them)"
            elif [[ "$g" == tier2 ]]; then
                printf '  %9s  %s\n' "$(_perf_human $((fkb * 1024)))" "$fn clean, idle worktree(s): committed, merged or pushed, nothing untracked (--details lists them)"
            else
                printf '  %9s  %s\n' "$(_perf_human $((fkb * 1024)))" "$fn clean, idle worktree(s) (--details lists them)"
            fi
        done
    done
    for i in ${DISK_ID[@]+"${!DISK_ID[@]}"}; do
        [[ "${DISK_VERDICT[$i]}" == active ]] && continue
        printf '%s\n' "$order" | grep -Fxq -- "$i" || hidden=$((hidden + 1))
    done
    echo ""
    if (( printed == 0 )); then
        print_success "Nothing over $(_perf_human $((DISK_MIN_KB * 1024))) that dev tools or agents left behind"
    fi
    if (( DISK_ACTIVE_REPOS > 0 )); then
        print_info "Not listed: $(_perf_human $(( $(disk_sum active) * 1024 ))) of build output and worktrees in $DISK_ACTIVE_REPOS repo(s) you changed in the last ${TUIDEV_DISK_STALE_DAYS:-30} days"
    fi
    if (( hidden > 0 )); then
        print_info "Not listed: $hidden item(s) under $(_perf_human $((DISK_MIN_KB * 1024))) ('--min 0' lists them)"
    fi
    echo ""
    echo -e "${BOLD}Next${NC}"
    if (( ready > 0 )); then
        echo "  tuidev disk --fix          one question each (y/N/all/quit): the SAFE caches first, then, at a terminal, the CONFIRM cleanups"
    elif (( t2 > 0 )); then
        echo "  tuidev disk --fix          nothing SAFE is ready right now; at a terminal it asks about the CONFIRM cleanups, one at a time"
    else
        echo "  Nothing is ready for --fix right now (see what holds each back above)."
    fi
    echo "  tuidev disk --fix --yes    run the SAFE cleanups without asking; never a CONFIRM one"
    echo "  tuidev disk --dry-run      the plan and the commands --fix would run; changes nothing"
    echo "  tuidev disk --fix --pick   browse every item's What/Does/Impact/Undo and select what to clean"
    echo "  tuidev disk --explain ID   one item: what it is, what clearing it costs, its command (ID: third column)"
    echo "  tuidev disk --details      every item in full"
    echo "  tuidev disk --agent        write a prompt with these findings for an agent CLI, and print the command to start it"
    return 0
}

# disk_findings — the audit as text for a hand-off prompt: one block per
# listed item with its tier, size, path and command. Paths and sizes only:
# nothing here reads a file. (The `what` of pnpm's store names ~/.npmrc; a
# line that names a credential path is withheld by the hand-off's scrub, so
# only id, size, path, the reason and the command are written.)
disk_findings() {
    local i reason cls cmd
    echo "From 'tuidev disk'. Free: $(_perf_human "$DISK_FREE_BYTES") of $(_perf_human "$DISK_TOTAL_BYTES") on the volume the home folder is on."
    echo "SAFE and CONFIRM items: 'tuidev disk --fix' asks before each (CONFIRM only at a terminal). NEVER: not automated."
    echo ""
    while IFS= read -r i; do
        [[ -n "$i" ]] || continue
        cls="$(_disk_class "$i")"; reason=""; cmd="${DISK_RECLAIM[$i]}"
        if _disk_offerable "$i"; then reason="$(_disk_fix_reason "$i")"; cmd="$(_disk_cmd_text "$i")"; fi
        # Labels, ids and commands carry names found on disk (a repo, a
        # worktree, a spec repo): each is one line of plain text.
        echo "- [$(fix_label "$cls")] $(agent_handoff_clean "${DISK_LABEL[$i]}") ($(agent_handoff_clean "${DISK_ID[$i]}")), $(_disk_size "${DISK_KB[$i]}"), verdict ${DISK_VERDICT[$i]}"
        echo "    path: $(_perf_tilde "${DISK_PATH[$i]}")"
        if [[ "$cls" == never ]]; then
            echo "    not automated because: $(_disk_fix_reason "$i")"
        elif [[ -n "$reason" ]]; then
            echo "    held back right now: $reason"
        fi
        [[ -z "$cmd" ]] || echo "    command: $(agent_handoff_clean "$cmd")"
    done <<< "$(_disk_order)"
    return 0
}

# disk_handoff — --agent: write the findings and the cleanup rules to a
# prompt file and print the command that starts an agent CLI with it. At a
# terminal it asks whether to start one, from the handoff folder; nothing
# starts otherwise (scripts/lib/agent_handoff.sh).
disk_handoff() { fix_handoff disk "disk findings" "$(disk_findings)"; }

_disk_index_of() {
    local i
    for i in ${DISK_ID[@]+"${!DISK_ID[@]}"}; do
        if [[ "${DISK_ID[$i]}" == "$1" ]]; then echo "$i"; return 0; fi
    done
    return 1
}

# disk_explain ID — one item in full: what, why, cost, the command, and
# whether --fix would offer it now, or why not. Returns 1 for an unknown ID.
disk_explain() {
    local i reason
    i="$(_disk_index_of "$1")" || {
        print_error "No item '$1'. The IDs: $(printf '%s ' ${DISK_ID[@]+"${DISK_ID[@]}"})"
        return 1
    }
    reason="$(_disk_fix_reason "$i")"
    echo -e "${BOLD}${DISK_LABEL[$i]}${NC}   (${DISK_ID[$i]})"
    echo "  where:   $(_perf_tilde "${DISK_PATH[$i]}")"
    echo "  size:    $(_perf_human $((DISK_KB[i] * 1024))) (du -sk)"
    echo "  verdict: $(_disk_heading "${DISK_VERDICT[$i]}")"
    echo "  what:    ${DISK_WHAT[$i]}"
    echo "  why:     ${DISK_WHY[$i]}$(_disk_confirm_note "$i" "$reason")"
    echo "  cost:    ${DISK_COST[$i]:-none stated}"
    echo "  tier:    $(fix_label "$(_disk_class "$i")")"
    if _disk_offerable "$i"; then
        echo "  command: $(_disk_cmd_text "$i")   ($(_disk_run_label "$i" "$reason"))"
        echo "  undo:    $(_disk_undo_text "$i")"
    elif [[ -n "${DISK_RECLAIM[$i]}" ]]; then
        echo "  command: ${DISK_RECLAIM[$i]}   ($(_disk_run_label "$i" "$reason"))"
    fi
    if ! _disk_offerable "$i"; then
        echo "  --fix:   never: $reason"
    elif [[ -n "$reason" ]]; then
        echo "  --fix:   would skip it now: $reason"
    elif _disk_needs_terminal "$i"; then
        echo "  --fix:   would ask before running the command above, at a terminal only: --yes never runs it"
    else
        echo "  --fix:   would ask before running the command above (--fix --yes runs it without asking)"
    fi
}

# _disk_json_str S — S as a JSON string.
_disk_json_str() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/\\r}"
    s="${s//$'\t'/\\t}"
    s="${s//[[:cntrl:]]/ }"
    printf '"%s"' "$s"
}

# disk_json — class is the item's tier (safe, confirm, never). fix_offered
# is _disk_fix_reason's answer, the same --fix uses (false without a
# readable process table); fix_reason says why not. needs_terminal is true
# for a confirm item: --fix runs it only after a yes typed at a terminal.
# tier (1: SAFE, 2: CONFIRM, 0: NEVER) and heavy_offered (fix_offered of a
# confirm item) are the names earlier releases used, kept for readers of them.
disk_json() {
    local i sep="" safe offered heavy_offered tier why reason tty reclaim cls undo
    printf '{"generated_at":"%s","free_bytes":%s,"total_bytes":%s,"items":[' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$DISK_FREE_BYTES" "$DISK_TOTAL_BYTES"
    while IFS= read -r i; do
        [[ -n "$i" ]] || continue
        safe=false; [[ "${DISK_VERDICT[$i]}" == regenerable ]] && safe=true
        reason="$(_disk_fix_reason "$i")"
        offered=false; [[ -n "$reason" ]] || offered=true
        why="$(_disk_why_full "$i")"
        cls="$(_disk_class "$i")"
        tier=0; heavy_offered=false; tty=false; reclaim="${DISK_RECLAIM[$i]}"; undo=""
        case "$cls" in
            safe)    tier=1; reclaim="$(_disk_cmd_text "$i")"; undo="$(_disk_undo_text "$i")" ;;
            confirm) tier=2; tty=true; heavy_offered="$offered"; reclaim="$(_disk_cmd_text "$i")"; undo="$(_disk_undo_text "$i")" ;;
        esac
        printf '%s{"id":%s,"label":%s,"path":%s,"bytes":%s,"verdict":%s,"what":%s,"why":%s,"cost":%s,"evidence":%s,"reclaim":%s,"undo":%s,"safe":%s,"class":"%s","tier":%s,"fix_offered":%s,"heavy_offered":%s,"needs_terminal":%s,"fix_reason":%s}' "$sep" \
            "$(_disk_json_str "${DISK_ID[$i]}")" "$(_disk_json_str "${DISK_LABEL[$i]}")" \
            "$(_disk_json_str "${DISK_PATH[$i]}")" "$((DISK_KB[i] * 1024))" \
            "$(_disk_json_str "${DISK_VERDICT[$i]}")" "$(_disk_json_str "${DISK_WHAT[$i]}")" \
            "$(_disk_json_str "$why")" "$(_disk_json_str "${DISK_COST[$i]}")" "$(_disk_json_str "$why")" \
            "$(_disk_json_str "$reclaim")" "$(_disk_json_str "$undo")" "$safe" "$cls" "$tier" "$offered" "$heavy_offered" "$tty" "$(_disk_json_str "$reason")"
        sep=","
    done <<< "$(_disk_order)"
    printf '],"reclaimable_bytes":%s,"in_use":{"bytes":%s,"repos":%s}}\n' \
        "$(( ($(disk_sum regenerable) + $(disk_sum stale)) * 1024 ))" "$(( $(disk_sum active) * 1024 ))" "$DISK_ACTIVE_REPOS"
}

# ----------------------------------------------------------------------------
# Fix: plan, ask, check again, run, log
# ----------------------------------------------------------------------------

# disk_confirm QUESTION — the question for the item _disk_run_plan is at,
# whose tier is in _DISK_ASK_TIER: fix_ask's answer (0 yes, 1 no, 2 quit).
# Yes only for y or yes typed (then Enter) at a terminal; a or all is yes to
# the SAFE items left; --yes answers for a SAFE item and for no other.
_DISK_ASK_TIER=never
disk_confirm() { fix_ask "$_DISK_ASK_TIER" "$1"; }

# _disk_argv I — item I's command as words in _DISK_ARGV, and human command in _DISK_CMD_STR.
_DISK_ARGV=()
_DISK_CMD_STR=""
_disk_argv() {
    _DISK_ARGV=()
    _DISK_CMD_STR="$(_disk_cmd_text "$1")"
    if _disk_is_tier1_run "$1"; then
        read -r -a _DISK_ARGV <<< "${DISK_FIX[$1]}"
    elif [[ "${DISK_HEAVY_KIND[$1]:-}" == cmd ]]; then
        read -r -a _DISK_ARGV <<< "${DISK_HEAVY_TARGET[$1]:-}"
    fi
    return 0
}

# _disk_item_tier_label I — the tier badge: SAFE or CONFIRM.
_disk_item_tier_label() { fix_label "$(_disk_class "$1")"; }

# _disk_show_item_card I — prints What / Does / Impact / Undo before
# prompting. Does is the command that runs, exactly.
_disk_show_item_card() {
    local i="$1" badge
    badge="$(_disk_item_tier_label "$i")"
    echo -e "  ${BOLD}[$badge]${NC} ${DISK_LABEL[$i]} ($(_disk_size "${DISK_KB[$i]}"))  $(_perf_tilde "${DISK_PATH[$i]}")"
    echo "    What:   ${DISK_WHAT[$i]}"
    echo "    Does:   $(_disk_cmd_text "$i")"
    echo "    Impact: ${DISK_COST[$i]:-none stated}"
    [[ -z "${DISK_HEAVY_WARN[$i]:-}" ]] || echo -e "    ${YELLOW}Note:${NC}   ${DISK_HEAVY_WARN[$i]}"
    echo "    Undo:   $(_disk_undo_text "$i")"
    if _disk_needs_terminal "$i"; then
        echo "    Asks:   only after a yes typed at a terminal (--yes never runs it)"
    fi
}

# _disk_exec_item I — execute verified SAFE or CONFIRM cleanup for item I.
# Run with stdin from /dev/null (_disk_run_plan), so nothing it starts can ask.
_disk_exec_item() {
    local i="$1" kind="${DISK_HEAVY_KIND[$1]:-}" path="${DISK_PATH[$1]}" target="${DISK_HEAVY_TARGET[$1]:-}"
    if _disk_is_tier1_run "$i"; then
        cd "$HOME" && run_cmd "${_DISK_ARGV[@]}"
        return $?
    fi
    case "$kind" in
        cmd)
            _disk_allowed_heavy "${DISK_ID[$i]}" "$target" || return 1
            cd "$HOME" && run_cmd "${_DISK_ARGV[@]}" ;;
        dir)
            [[ -z "$(_disk_unsafe_path "$path" false)" ]] || return 1
            run_cmd rm -rf "$path" ;;
        build-dir)
            _disk_is_build_name "$(basename "$path")" || return 1
            [[ -n "${DISK_REPO[$i]}" && -z "$(_disk_build_risk "${DISK_REPO[$i]}" "$(basename "$path")")" ]] || return 1
            [[ -z "$(_disk_unsafe_path "$path" false)" ]] || return 1
            run_cmd rm -rf "$path" ;;
        cargo-cache)
            local sub
            for sub in "$path/cache" "$path/src"; do
                [[ -e "$sub" ]] || continue
                [[ -z "$(_disk_unsafe_path "$sub" false)" ]] || return 1
                run_cmd rm -rf "$sub" || return $?
            done ;;
        fnm-links)
            [[ "$DISK_PS_OK" == true && -z "$(_disk_unsafe_path "$path" false)" ]] || return 1
            local l p live_pids
            live_pids="$(printf '%s\n' "$DISK_PS" | awk '{ print " " $1 " " }')"
            for l in "$path"/*_*; do
                [[ -L "$l" ]] || continue
                p="${l##*/}"; p="${p%%_*}"
                [[ "$p" =~ ^[0-9]+$ ]] || continue
                case "$live_pids" in *" $p "*) continue ;; esac
                kill -0 "$p" 2>/dev/null && continue
                run_cmd rm -f "$l"
            done ;;
        worktree)
            [[ -z "$(_disk_unsafe_path "$path" true)" ]] || return 1
            run_cmd git -c status.showUntrackedFiles=all -C "$target" worktree remove "$path" ;;
        *) return 1 ;;
    esac
}

# _disk_du_kb PATH — du -sk of PATH now, 0 when it is gone.
_disk_du_kb() {
    [[ -n "${1:-}" && -e "$1" ]] || { echo 0; return 0; }
    local kb
    kb="$(du -sk "$1" 2>/dev/null | cut -f1 | head -n 1)" || true
    [[ "$kb" =~ ^[0-9]+$ ]] || kb=0
    echo "$kb"
}

# _disk_free_now — free bytes on the volume the home folder is on, from df.
_disk_free_now() {
    local b
    b="$(df -Pk "$HOME" 2>/dev/null | awk 'NR == 2 { printf "%.0f\n", $4 * 1024 }')" || true
    [[ "$b" =~ ^[0-9]+$ ]] || b=0
    echo "$b"
}

# _disk_run_plan CONFIRM_FN PLAN_INDICES... — gate, ask, recheck, execute,
# log. fix_allows decides for every item whether its tier may run in this
# mode (scripts/lib/fix.sh); CONFIRM_FN only asks the question. The number
# of items left as they were is in _DISK_LEFT afterwards.
_DISK_LEFT=0
_disk_run_plan() {
    local confirm_fn="$1"; shift
    local i after rc out f cmd show reason cls freed=0 free_now done_lines=() skip_lines=()
    _DISK_LEFT=0
    if [[ "$FIX_MODE" == plan || "$FIX_MODE" == report ]]; then
        _DISK_LEFT=$#
        print_info "Not a terminal and no --yes: nothing ran. Run 'tuidev disk --fix' in a terminal to be asked, or 'tuidev disk --fix --yes' for the SAFE cleanups alone."
        return 0
    fi
    echo ""
    for i in "$@"; do
        _disk_argv "$i"
        show="$_DISK_CMD_STR"
        if (( ${#_DISK_ARGV[@]} > 0 )); then
            cmd="$(printf '%q ' "${_DISK_ARGV[@]}")"; cmd="${cmd% }"
        else
            cmd="$_DISK_CMD_STR"
        fi
        cls="$(_disk_class "$i")"
        if [[ "$FIX_QUIT" == true ]]; then
            skip_lines+=("$show: you quit before it")
            continue
        fi
        # The gate: --yes covers SAFE alone; CONFIRM needs a person at a terminal.
        if ! fix_allows "$cls"; then
            print_info "skipped ($(fix_label "$cls")): $show: $(fix_skip_hint "tuidev disk --fix")"
            skip_lines+=("$show: needs a yes typed at a terminal ($REPLY)")
            continue
        fi
        if [[ "$FIX_MODE" == dry ]]; then
            echo -e "${YELLOW}[DRY RUN]${NC} $show"
            perf_log disk "${DISK_ID[$i]}" "$cmd" dry-run "$((DISK_KB[i] * 1024))" - "$(_disk_undo_text "$i")"
            continue
        fi
        _disk_show_item_card "$i"
        rc=0
        _DISK_ASK_TIER="$cls"
        "$confirm_fn" "Run '$show' ($(_perf_human $((DISK_KB[i] * 1024))))?" || rc=$?
        if (( rc == 2 )); then
            skip_lines+=("$show: you quit")
            continue
        elif (( rc != 0 )); then
            skip_lines+=("$show: you said no")
            continue
        fi
        # Minutes may have passed since the plan: look again.
        _disk_read_ps
        _disk_load_cwds
        reason="$(_disk_fix_reason "$i" --recheck)"
        if [[ -n "$reason" ]]; then
            print_warning "skipped, changed since the plan: $show: $reason"
            skip_lines+=("$show: changed since the plan: $reason")
            continue
        fi
        # The tier again, now that the blocks were worked out again: an item
        # that turned CONFIRM since the plan does not run on a SAFE yes.
        if [[ "$(_disk_class "$i")" != "$cls" ]]; then
            print_warning "skipped, changed since the plan: $show: it is no longer $(fix_label "$cls")"
            skip_lines+=("$show: changed since the plan")
            continue
        fi
        rc=0
        out="$(_disk_exec_item "$i" < /dev/null 2>&1)" || rc=$?
        after="$(_disk_du_kb "${DISK_PATH[$i]}")"
        perf_log disk "${DISK_ID[$i]}" "$cmd" "$rc" "$((DISK_KB[i] * 1024))" "$((after * 1024))" "$(_disk_undo_text "$i")"
        if (( rc != 0 )); then
            print_warning "failed (exit $rc): $show. Nothing else is tried for this item. Its output:"
            printf '%s\n' "$out" | tail -n 20 | sed 's/^/      /'
            skip_lines+=("$show: failed with exit $rc")
            continue
        fi
        f=$(( DISK_KB[i] - after ))
        (( f > 0 )) || f=0
        freed=$((freed + f))
        DISK_KB[i]="$after"
        print_success "freed $(_perf_human $((f * 1024))): $show"
        done_lines+=("$show: freed $(_perf_human $((f * 1024)))")
    done
    _DISK_LEFT=${#skip_lines[@]}
    echo ""
    if [[ "$FIX_MODE" == dry ]]; then
        if (( ${#skip_lines[@]} > 0 )); then
            echo "  Would be skipped:"
            for f in "${skip_lines[@]}"; do echo "    - $f"; done
        fi
        print_info "Dry run: nothing changed."
        return 0
    fi
    print_step "Done"
    if (( ${#done_lines[@]} == 0 )); then echo "    nothing ran"; fi
    for f in ${done_lines[@]+"${done_lines[@]}"}; do echo "    ✓ $f"; done
    if (( ${#skip_lines[@]} > 0 )); then
        echo "  Skipped:"
        for f in "${skip_lines[@]}"; do echo "    - $f"; done
    fi
    print_success "Freed $(_perf_human $((freed * 1024))) in all (re-measured with du -sk). Log, with each undo: $(_perf_tilde "$TUIDEV_STATE_DIR/disk.log")"
    if (( ${#done_lines[@]} > 0 && DISK_FREE_BYTES > 0 )); then
        free_now="$(_disk_free_now)"
        if (( free_now > 0 )); then
            print_info "Free on the volume: $(_perf_human "$DISK_FREE_BYTES") before, $(_perf_human "$free_now") now (df, measured again)"
            DISK_FREE_BYTES="$free_now"
        fi
    fi
    return 0
}

# _disk_plan_lines I... — the numbered plan: size, tier, the exact command,
# the path and the cost, and how to get it back.
_disk_plan_lines() {
    local i n=0 tty=0
    for i in "$@"; do
        n=$((n + 1))
        if _disk_needs_terminal "$i"; then tty=$((tty + 1)); fi
        printf '  %2d. %-9s [%-7s] %s\n      %s\n      undo: %s\n' "$n" "$(_perf_human $((DISK_KB[i] * 1024)))" \
            "$(_disk_item_tier_label "$i")" "$(_disk_cmd_text "$i")" "$(_perf_tilde "${DISK_PATH[$i]}"): ${DISK_COST[$i]}" "$(_disk_undo_text "$i")"
    done
    if (( tty > 0 )); then
        echo "  CONFIRM: runs only after a yes typed at a terminal, one at a time; --yes never runs it"
    fi
    return 0
}

# disk_apply [CONFIRM_FN] — the fix flow: the plan (SAFE items first, then
# CONFIRM), then _disk_run_plan, then the offer to hand what is left to an
# agent CLI. What may run is fix.sh's decision (fix_begin sets the mode).
disk_apply() {
    local confirm_fn="${1:-disk_confirm}" i total=0 reason f plan=() late=() skip=() never=0
    _disk_read_ps
    _disk_load_cwds
    while IFS= read -r i; do
        [[ -n "$i" ]] || continue
        if ! _disk_offerable "$i"; then never=$((never + 1)); continue; fi
        reason="$(_disk_fix_reason "$i")"
        if [[ -n "$reason" ]]; then
            skip+=("${DISK_LABEL[$i]} ($(_perf_tilde "${DISK_PATH[$i]}")): $reason")
            continue
        fi
        if _disk_needs_terminal "$i"; then late+=("$i"); else plan+=("$i"); fi
        total=$((total + DISK_KB[i]))
    done <<< "$(_disk_order)"
    plan+=(${late[@]+"${late[@]}"})
    _DISK_LEFT=0
    if (( ${#plan[@]} == 0 )); then
        print_info "Nothing to run: no listed item has a cleanup that is safe to run now."
    else
        print_step "Plan: ${#plan[@]} command(s), up to $(_perf_human $((total * 1024))) in all. Each is asked separately; the default is No."
        _disk_plan_lines "${plan[@]}"
    fi
    if (( ${#skip[@]} > 0 )); then
        print_info "Not offered now:"
        for f in "${skip[@]}"; do echo "    - $f"; done
    fi
    if (( never > 0 )); then
        print_info "$never listed item(s) are NEVER automated (yours, another tool's storage, or by hand): the summary above says why, '--explain ID' says more."
    fi
    if (( ${#plan[@]} > 0 )); then
        _disk_run_plan "$confirm_fn" "${plan[@]}"
    fi
    fix_offer_handoff "$(( _DISK_LEFT + ${#skip[@]} + never ))" disk_findings disk "disk findings"
    return 0
}

# _disk_pick_parse LINE COUNT — the items LINE picks from a list of COUNT:
# numbers and ranges (1 3-5, commas too), read in base 10 (010 is ten),
# each range clamped to the list, each item once, in the order typed. Fills
# _DISK_PICKED (1-based); returns 1 with _DISK_PICK_ERR on a word that is not
# a number or a range, or that picks nothing in the list.
_DISK_PICKED=()
_DISK_PICK_ERR=""
_disk_pick_parse() {
    local n="$2" tok a b k seen=" "
    local -a toks=()
    _DISK_PICKED=(); _DISK_PICK_ERR=""
    # read -a splits on blanks and never expands * or ?.
    read -r -a toks <<< "${1//,/ }"
    for tok in ${toks[@]+"${toks[@]}"}; do
        if [[ "$tok" =~ ^([0-9]+)-([0-9]+)$ ]]; then
            a="${BASH_REMATCH[1]}"; b="${BASH_REMATCH[2]}"
        elif [[ "$tok" =~ ^[0-9]+$ ]]; then
            a="$tok"; b="$tok"
        else
            _DISK_PICK_ERR="'$tok' is not a number or a range (like 3 or 2-5): nothing picked; try again"
            _DISK_PICKED=(); return 1
        fi
        a="$(_disk_pick_num "$a" "$n")"; b="$(_disk_pick_num "$b" "$n")"
        if (( a > b )); then k=$a; a=$b; b=$k; fi
        (( a >= 1 )) || a=1
        (( b <= n )) || b=$n
        if (( a > b )); then
            _DISK_PICK_ERR="'$tok' picks nothing: the list runs from 1 to $n; try again"
            _DISK_PICKED=(); return 1
        fi
        for (( k = a; k <= b; k++ )); do
            case "$seen" in *" $k "*) continue ;; esac
            seen="$seen$k "
            _DISK_PICKED+=("$k")
        done
    done
    if (( ${#_DISK_PICKED[@]} == 0 )); then _DISK_PICK_ERR="nothing picked; try again"; return 1; fi
    return 0
}

# _disk_pick_num DIGITS COUNT — DIGITS as a base-10 number, leading zeros
# dropped; anything longer than 9 digits reads as COUNT + 1 (past the list).
_disk_pick_num() {
    local d="${1#"${1%%[!0]*}"}"
    if [[ -z "$d" ]]; then echo 0; elif (( ${#d} > 9 )); then echo $(( $2 + 1 )); else echo $(( 10#$d )); fi
}

# disk_pick — interactive picker over the SAFE and CONFIRM items (fzf with
# preview, or numbered fallback), then the same gate, question and log as
# disk_apply for every selected item: picking is not a yes.
disk_pick() {
    local i ready=() picked=() rows="" line k
    _disk_read_ps
    _disk_load_cwds
    while IFS= read -r i; do
        [[ -n "$i" ]] || continue
        _disk_offerable "$i" || continue
        [[ -z "$(_disk_fix_reason "$i")" ]] || continue
        ready+=("$i")
    done <<< "$(_disk_order)"
    if (( ${#ready[@]} == 0 )); then
        print_info "Nothing ready to clean up right now."
        return 0
    fi
    if [[ "$FIX_TTY" == true ]] && command_exists fzf; then
        local pdir
        pdir="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-disk-pick.XXXXXX")"
        for i in "${ready[@]}"; do
            {
                _disk_show_item_card "$i"
                echo "    Why:    ${DISK_WHY[$i]}"
            } > "$pdir/$i.txt"
            rows+="$i"$'\t'"$(_disk_item_tier_label "$i")"$'\t'"$(_disk_size "${DISK_KB[$i]}")"$'\t'"${DISK_LABEL[$i]}"$'\t'"$(_disk_cmd_text "$i")"$'\n'
        done
        local sel
        # shellcheck disable=SC2016  # $TUIDEV_DISK_PICK_DIR expands in fzf's preview subshell
        sel="$(printf '%s' "$rows" | TUIDEV_DISK_PICK_DIR="$pdir" fzf --multi --delimiter=$'\t' --with-nth=2,3,4 \
            --prompt='disk cleanup > ' --reverse --header='TAB toggles · ENTER confirms selection · ESC quits' \
            --preview='cat "$TUIDEV_DISK_PICK_DIR"/{1}.txt' --preview-window=down,8,wrap)" || sel=""
        rm -rf "$pdir"
        while IFS=$'\t' read -r i _; do
            [[ -n "$i" ]] && picked+=("$i")
        done <<< "$sel"
    else
        echo ""
        print_step "Select items to clean up (SAFE and CONFIRM; each is still asked about):"
        local idx=0
        for i in "${ready[@]}"; do
            idx=$((idx + 1))
            printf '  %2d) %-9s [%-7s] %-24s %s\n' "$idx" "$(_disk_size "${DISK_KB[$i]}")" \
                "$(_disk_item_tier_label "$i")" "${DISK_LABEL[$i]}" "${DISK_COST[$i]}"
        done
        echo ""
        if [[ "$FIX_TTY" != true ]]; then
            print_info "Not a terminal: run 'tuidev disk --fix --pick' in a terminal, or 'tuidev disk --fix --yes' for the SAFE cleanups alone."
            return 0
        fi
        while :; do
            printf '  Enter numbers/ranges (e.g. 1 3-5), "all", or q to cancel: '
            read -r line || line=""
            case "$line" in
                ""|q|Q) return 0 ;;
                a|A|all|ALL) picked=("${ready[@]}"); break ;;
            esac
            if _disk_pick_parse "$line" "${#ready[@]}"; then
                for k in "${_DISK_PICKED[@]}"; do picked+=("${ready[$((k - 1))]}"); done
                break
            fi
            print_warning "$_DISK_PICK_ERR"
        done
    fi
    if (( ${#picked[@]} == 0 )); then
        print_info "Nothing selected."
        return 0
    fi
    _disk_run_plan disk_confirm "${picked[@]}"
}
