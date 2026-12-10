#!/bin/bash
# scripts/lib/perf.sh — the performance audit: what the OS does in the
# background that competes with agents, and what to change.
#
# perf_collect runs every check for this platform and fills the PERF_* arrays;
# perf_report prints them; perf_apply runs the fixes through the shared fix
# flow (scripts/lib/fix.sh), where each fix has one tier:
#   safe     no root, can be undone, a setting no one chose: setting an
#            unset core.untrackedCache, tmutil addexclusion on a store or
#            cache a command brings back. --fix asks; --fix --yes runs them.
#   confirm  tmutil addexclusion on a worktrees folder or a container VM disk
#            (they hold work no command brings back), tuidev spotlight add on
#            a package store, dev cache or worktrees folder (calls private
#            CoreServices API, verified by readback), unsetting a global
#            core.fsmonitor (a setting you chose),
#            tuidev update --configs (it runs migrations that ask their own
#            questions) and thinning Time Machine's local snapshots (thinned
#            snapshots cannot be restored). Only after a yes typed at a
#            terminal; --yes never runs them.
#   never    what needs sudo (pmset, the inotify drop-in, updatedb, swap),
#            Spotlight's Search Privacy list when the CoreServices API is
#            unavailable (fallback to System Settings), and what is yours to
#            move or edit. Printed with the reason; no function here runs one.
# Reading is always safe: perf_collect changes nothing.
#
# Every finding says how it was measured (the command, and the threshold it
# is compared against); every fix says how to undo it, or that it cannot be.
# perf_apply prints the whole plan before it asks anything, asks once per
# fix, logs each change with its undo in $TUIDEV_STATE_DIR/disk.log
# (perf_log), and then measures again: what was flagged before and after.
#
# Called by scripts/perf.sh (`tuidev perf`), `update.sh --check|--perf|--all`
# and the end of install.sh. The reasoning behind each check, with sources, is
# in docs/performance.md.
#
# Source after ui.sh, manifest.sh and gitconfig.sh; it sources fix.sh. Honors
# DRY_RUN.
#
# Besides the settings it checks, it measures: background daemons' CPU since
# boot, memory pressure and swap, free disk, a corporate endpoint agent, and on
# Linux load and a /tmp in RAM. Those report their numbers even when all is
# well, so the full report says how the machine is doing, not only what to fix.
#
# Settings (environment):
#   TUIDEV_PERF_DIRS         extra folders to check, colon-separated (your repos)
#   TUIDEV_PERF_INDEX_MIN    indexed files in a store before it is flagged (1000)
#   TUIDEV_PERF_HOTSPOT_MIN  indexed files in an unexpected ~ folder before it is noted (10000)

_PERF_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./fix.sh disable=SC1091
declare -F fix_allows >/dev/null || . "$_PERF_LIB_DIR/fix.sh"
# shellcheck source=./spotlight.sh disable=SC1091
declare -F spotlight_available >/dev/null || . "$_PERF_LIB_DIR/spotlight.sh"

# One finding per index, across parallel arrays (bash 3.2: no associative
# arrays). LEVEL is ok, warn or note. FIX_TEXT is what the person reads: the
# command or the setting. TIER is the fix's tier (scripts/lib/fix.sh): safe or
# confirm with FIX_FN, the function perf_apply calls with FIX_ARG; never with
# no function at all and, in IMPACT, why it is not automated; empty for plain
# advice. HOW is what the check ran and compared against (from _perf_how);
# UNDO reverses the fix; IMPACT says what a safe or confirm fix does.
PERF_LEVEL=()
PERF_TITLE=()
PERF_FIX_TEXT=()
PERF_FIX_FN=()
PERF_FIX_ARG=()
PERF_HOW=()
PERF_UNDO=()
PERF_TIER=()
PERF_IMPACT=()
_PERF_HOW=""
PERF_WARN_TOTAL=0
PERF_AUTO_TOTAL=0       # warnings with a SAFE fix
PERF_CONFIRM_TOTAL=0    # warnings with a CONFIRM fix
PERF_NEVER_TOTAL=0      # warnings whose fix is never automated
# The folders Spotlight indexes that belong in its Search Privacy list:
# package stores (flagged) and code folders (a suggestion), plus
# tab-separated metadata rows (KIND<TAB>PATH<TAB>COUNT<TAB>CHURN) for
# `tuidev spotlight`.
PERF_SPOTLIGHT_STORES=()
PERF_SPOTLIGHT_CODE=()
PERF_SPOTLIGHT_ROWS=()
_PERF_SPOTLIGHT_AVAIL=false
_PERF_SPOTLIGHT_EXCLUDED=""

# Where the Linux checks read kernel settings and system config; tests point
# these at fixtures.
PERF_PROC="${PERF_PROC:-/proc}"
PERF_ETC="${PERF_ETC:-/etc}"

# _perf_how TEXT — how the check that follows measures, and its threshold;
# every finding it adds carries this.
_perf_how() { _PERF_HOW="$1"; }

# _perf_add LEVEL TITLE [FIX_TEXT [FIX_FN [FIX_ARG [UNDO [TIER [IMPACT]]]]]]
# TIER: safe (the default with a FIX_FN), confirm, or never (no function is
# kept for it, whatever was passed; IMPACT is then the reason). Anything
# else, or safe or confirm without a function, is recorded as plain advice.
_perf_add() {
    local tier="${7:-}" fn="${4:-}"
    [[ -n "$tier" || -z "$fn" ]] || tier=safe
    case "$tier" in
        safe|confirm) [[ -n "$fn" ]] || tier="" ;;
        never)        fn="" ;;
        *)            tier=""; fn="" ;;
    esac
    PERF_LEVEL+=("$1")
    PERF_TITLE+=("$2")
    PERF_FIX_TEXT+=("${3:-}")
    PERF_FIX_FN+=("$fn")
    PERF_FIX_ARG+=("${5:-}")
    PERF_UNDO+=("${6:-}")
    PERF_TIER+=("$tier")
    PERF_IMPACT+=("${8:-}")
    PERF_HOW+=("$_PERF_HOW")
    if [[ "$1" == warn ]]; then
        PERF_WARN_TOTAL=$((PERF_WARN_TOTAL + 1))
        case "$tier" in
            safe)    PERF_AUTO_TOTAL=$((PERF_AUTO_TOTAL + 1)) ;;
            confirm) PERF_CONFIRM_TOTAL=$((PERF_CONFIRM_TOTAL + 1)) ;;
            never)   PERF_NEVER_TOTAL=$((PERF_NEVER_TOTAL + 1)) ;;
        esac
    fi
    return 0
}

# _perf_tilde PATH — PATH with $HOME written as ~, for display and for a
# prompt: a control character in it is written as ? (agent_handoff_clean).
# shellcheck disable=SC2088  # a literal ~ is the point
_perf_tilde() {
    # $HOME as given, and with doubled slashes squeezed (a HOME built from a
    # TMPDIR that ends in / has one, and the paths found under it do not).
    local h="$HOME" hs p
    hs="$(printf '%s' "$HOME" | tr -s /)"
    case "$1" in
        "$h"/*)  p="~/${1#"$h"/}" ;;
        "$hs"/*) p="~/${1#"$hs"/}" ;;
        *)       p="$1" ;;
    esac
    agent_handoff_clean "$p"
}

# perf_log SOURCE ITEM COMMAND EXIT BYTES_BEFORE BYTES_AFTER UNDO — one line
# per change made, appended to $TUIDEV_STATE_DIR/disk.log, tab-separated:
#   TIME SOURCE ITEM COMMAND EXIT BYTES_BEFORE BYTES_AFTER UNDO
# ("-" where a field does not apply). Under DRY_RUN the line is printed, not
# written. Shared by the perf and disk fixes.
perf_log() {
    local line f
    line="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    for f in "$1" "$2" "$3" "$4" "${5:--}" "${6:--}" "${7:--}"; do
        f="${f//$'\t'/ }"
        line="$line"$'\t'"${f//$'\n'/ }"
    done
    if [[ "$DRY_RUN" == true ]]; then
        echo "    [DRY RUN] would log: $line"
        return 0
    fi
    mkdir -p "$TUIDEV_STATE_DIR" 2>/dev/null || true
    printf '%s\n' "$line" >> "$TUIDEV_STATE_DIR/disk.log" 2>/dev/null \
        || print_warning "could not write $(_perf_tilde "$TUIDEV_STATE_DIR/disk.log")"
    return 0
}

# perf_go_env NAME — GOCACHE or GOMODCACHE without running go, which updates
# its telemetry counters on every run: the environment, then the file
# `go env -w` writes, then go's defaults. Empty when the cache is off.
# _perf_go_file FILE KEY — KEY's value in go's env file, if it is readable.
_perf_go_file() {
    if [[ "$1" != off && -r "$1" ]]; then
        awk -F= -v k="$2" '$1 == k { print substr($0, length(k) + 2); exit }' "$1" 2>/dev/null || true
    fi
    return 0
}

perf_go_env() {
    local v="" f gp
    case "$1" in
        GOCACHE)    v="${GOCACHE:-}" ;;
        GOMODCACHE) v="${GOMODCACHE:-}" ;;
    esac
    if is_macos; then f="${GOENV:-$HOME/Library/Application Support/go/env}"; else f="${GOENV:-${XDG_CONFIG_HOME:-$HOME/.config}/go/env}"; fi
    [[ -n "$v" ]] || v="$(_perf_go_file "$f" "$1")"
    if [[ -z "$v" && "$1" == GOMODCACHE ]]; then
        gp="${GOPATH:-$(_perf_go_file "$f" GOPATH)}"
        v="${gp%%:*}"; v="${v:-$HOME/go}/pkg/mod"
    fi
    if [[ -z "$v" && "$1" == GOCACHE ]]; then
        if is_macos; then v="$HOME/Library/Caches/go-build"; else v="${XDG_CACHE_HOME:-$HOME/.cache}/go-build"; fi
    fi
    [[ "$v" == off ]] && v=""
    printf '%s\n' "$v"
}

# perf_pnpm_rc_files — pnpm's own rc file, where a global store-dir can be
# set. ~/.npmrc can set one too, but it holds registry tokens: it is a
# credential path and is never read here.
perf_pnpm_rc_files() {
    if is_macos; then printf '%s\n' "$HOME/Library/Preferences/pnpm/rc"
    else printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/pnpm/rc"
    fi
}

# perf_pnpm_store — pnpm's store folder without running pnpm, which writes
# under its home when asked (`pnpm store path`): npm_config_store_dir, then
# store-dir in perf_pnpm_rc_files (read as text, that one key only, nothing
# run), then pnpm's defaults: $PNPM_HOME/store, $XDG_DATA_HOME/pnpm/store,
# ~/Library/pnpm/store on macOS, ~/.local/share/pnpm/store on Linux. A
# store-dir in ~/.npmrc (never read) or a project's own .npmrc is not seen.
perf_pnpm_store() {
    local v="${npm_config_store_dir:-}" f
    while IFS= read -r f; do
        [[ -z "$v" && -f "$f" ]] || continue
        v="$(awk '{
                k = $0; sub(/=.*/, "", k); gsub(/[ \t]/, "", k)
                if (k == "store-dir") { sub(/^[^=]*=[ \t]*/, ""); sub(/[ \t\r]+$/, ""); print; exit }
            }' "$f" 2>/dev/null)" || v=""
    done < <(perf_pnpm_rc_files)
    case "$v" in \~/*) v="$HOME/${v#\~/}" ;; esac
    if [[ -z "$v" ]]; then
        if [[ -n "${PNPM_HOME:-}" ]]; then v="$PNPM_HOME/store"
        elif [[ -n "${XDG_DATA_HOME:-}" ]]; then v="$XDG_DATA_HOME/pnpm/store"
        elif is_macos; then v="$HOME/Library/pnpm/store"
        else v="$HOME/.local/share/pnpm/store"
        fi
    fi
    printf '%s\n' "$v"
}

# perf_npm_cache — npm's cache folder without creating it. npm makes the
# folder it names whenever it runs, `npm config get cache` included, so it is
# asked (from $HOME, its debug log off) only when ~/.npm is already there;
# npm_config_cache is taken as it is, and otherwise the answer is npm's
# default, ~/.npm. A cache ~/.npmrc names (never read: it holds tokens) is
# seen only through npm. Nothing when npm is not installed.
perf_npm_cache() {
    local p=""
    if [[ -n "${npm_config_cache:-}" ]]; then printf '%s\n' "$npm_config_cache"; return 0; fi
    command_exists npm || return 0
    if [[ -d "$HOME/.npm" ]]; then
        p="$(cd "$HOME" && npm_config_logs_max=0 npm config get cache 2>/dev/null | awk 'NF { print; exit }')" || p=""
    fi
    printf '%s\n' "${p:-$HOME/.npm}"
}

# _perf_cache_home — platform cache root without creating it.
_perf_cache_home() {
    if is_macos; then echo "$HOME/Library/Caches"; else echo "${XDG_CACHE_HOME:-$HOME/.cache}"; fi
}

# perf_store_dirs — the package stores and build caches on this machine, one
# per line: the directories installers and compilers fill with hundreds of
# thousands of files that no one searches and no backup needs. Only ones that
# exist. Asks no tool that writes when asked: npm only as perf_npm_cache does.
# With "links", only the stores installs link or clone out of (what
# _perf_check_store_volume asks about), not the build caches.
perf_store_dirs() {
    local d c
    c="$(_perf_cache_home)"
    # Each line may fail (a tool that is broken); under set -e that must not
    # end the list early.
    {
        if command_exists pnpm; then perf_pnpm_store; fi
        if command_exists go; then
            perf_go_env GOMODCACHE
            [[ "${1:-}" == links ]] || perf_go_env GOCACHE
        fi
        if command_exists uv; then uv cache dir 2>/dev/null || true; fi
        perf_npm_cache || true
        printf '%s\n' "${BUN_INSTALL_CACHE_DIR:-$HOME/.bun/install/cache}" \
            "${CARGO_HOME:-$HOME/.cargo}/registry" "$HOME/.gradle/caches" "$HOME/.m2/repository"
        if [[ "${1:-}" != links ]]; then
            printf '%s\n' "${CARGO_HOME:-$HOME/.cargo}/git" \
                "${YARN_CACHE_FOLDER:-$HOME/.yarn/berry/cache}" "$c/Yarn" "${DENO_DIR:-$c/deno}"
            if is_macos; then
                printf '%s\n' "$c/CocoaPods" "$HOME/.cocoapods/repos"
            fi
        fi
    } | while IFS= read -r d; do
        if [[ -n "$d" && -d "$d" ]]; then printf '%s\n' "$d"; fi
    done | awk '!seen[$0]++'
    return 0
}

# perf_extra_exclude_dirs — heavy dev directories and toolchains a command
# brings back, which belong out of Spotlight and Time Machine but do not
# hardlink into repos (so they are not checked by _perf_check_store_volume).
perf_extra_exclude_dirs() {
    local d c
    c="$(_perf_cache_home)"
    {
        printf '%s\n' \
            "${PLAYWRIGHT_BROWSERS_PATH:-$c/ms-playwright}" \
            "${CYPRESS_CACHE_FOLDER:-$c/Cypress}" \
            "$HOME/.gradle/wrapper/dists" "$HOME/.gradle/jdks" \
            "${FNM_DIR:-$HOME/.local/share/fnm}" "${NVM_DIR:-$HOME/.nvm}" \
            "${RUSTUP_HOME:-$HOME/.rustup}" "${PYENV_ROOT:-$HOME/.pyenv}" \
            "${MISE_DATA_DIR:-$HOME/.local/share/mise}" \
            "${RBENV_ROOT:-$HOME/.rbenv}" "${ASDF_DATA_DIR:-$HOME/.asdf}" \
            "${SDKMAN_DIR:-$HOME/.sdkman}" "${VOLTA_HOME:-$HOME/.volta}" \
            "$HOME/.sbt" "$HOME/.ivy2/cache" "$HOME/.nuget/packages" \
            "$HOME/.pub-cache" "$HOME/.composer/cache" "$HOME/.gem"
        if is_macos; then
            printf '%s\n' \
                "$c/Homebrew" "$c/pnpm" "$c/node-gyp" \
                "$HOME/Library/Developer/Xcode/DerivedData" \
                "$HOME/Library/Developer/Xcode/iOS DeviceSupport"
        fi
    } | while IFS= read -r d; do
        if [[ -n "$d" && -d "$d" ]]; then printf '%s\n' "$d"; fi
    done | awk '!seen[$0]++'
    return 0
}

# perf_vm_dirs — where container runtimes keep their VM disks, and Xcode its
# simulators. Out of Spotlight like the caches, but not regenerable: a named
# volume (a local database) or a simulator app's data lives in there, so
# leaving them out of a backup is a CONFIRM fix.
perf_vm_dirs() {
    local d
    {
        printf '%s\n' "$HOME/.local/share/containers" "$HOME/.orbstack" "$HOME/.colima"
        if is_macos; then
            printf '%s\n' "$HOME/Library/Containers/com.docker.docker" \
                "$HOME/Library/Application Support/com.apple.container" \
                "$HOME/Library/Developer/CoreSimulator"
        fi
    } | while IFS= read -r d; do
        if [[ -n "$d" && -d "$d" ]]; then printf '%s\n' "$d"; fi
    done
    return 0
}

# perf_worktree_dirs — common dedicated worktree roots outside code folders,
# deduplicated by device:inode.
perf_worktree_dirs() {
    local d id seen=$'\n'
    for d in "$HOME/worktrees" "$HOME/Worktrees" \
        "$HOME/.claude/worktrees" "$HOME/.codex/worktrees" "$HOME/.cursor/worktrees"; do
        [[ -n "$d" && -d "$d" ]] || continue
        id="$(_perf_file_id "$d")"
        [[ -n "$id" ]] || id="$d"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        printf '%s\n' "$d"
    done
    return 0
}

# perf_spotlight_cache_roots — OS/XDG cache roots on disk, deduplicated by
# device:inode. Spotlight-only: Time Machine already excludes ~/Library/Caches.
perf_spotlight_cache_roots() {
    local d id seen=$'\n' roots=()
    if is_macos; then roots+=("$HOME/Library/Caches"); fi
    roots+=("${XDG_CACHE_HOME:-$HOME/.cache}")
    for d in "${roots[@]}"; do
        [[ -n "$d" && -d "$d" ]] || continue
        id="$(_perf_file_id "$d")"
        [[ -n "$id" ]] || id="$d"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        printf '%s\n' "$d"
    done
    return 0
}

# perf_agent_dirs — hidden coding-agent state directories (transcripts,
# checkpoints, snapshots, worktrees, caches), deduplicated by device:inode.
# Kept in Time Machine backups; recommended out of Spotlight.
perf_agent_dirs() {
    local d id seen=$'\n'
    for d in "$HOME/.claude" "$HOME/.codex" "$HOME/.gemini" "$HOME/.grok" \
        "$HOME/.agy" "$HOME/.copilot" "$HOME/.cursor" \
        "${XDG_DATA_HOME:-$HOME/.local/share}/opencode" \
        "$HOME/.paseo" "$HOME/.amp" "$HOME/.pi"; do
        [[ -n "$d" && -d "$d" ]] || continue
        id="$(_perf_file_id "$d")"
        [[ -n "$id" ]] || id="$d"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        printf '%s\n' "$d"
    done
    return 0
}

# perf_agent_app_dirs — desktop companion app data directories in
# ~/Library/Application Support (automatically skipped when the parent folder
# is already in Search Privacy).
perf_agent_app_dirs() {
    is_macos || return 0
    local d id seen=$'\n' root="$HOME/Library/Application Support"
    for d in "$root/Claude" "$root/Codex" "$root/Cursor" "$root/Antigravity"; do
        [[ -n "$d" && -d "$d" ]] || continue
        id="$(_perf_file_id "$d")"
        [[ -n "$id" ]] || id="$d"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        printf '%s\n' "$d"
    done
    return 0
}

# _perf_file_id PATH — device:inode, so two spellings of one folder (a
# symlink, ~/Projects and ~/projects on a case-insensitive disk) are one.
# stat describes a symlink itself, so the folder is resolved first.
_perf_file_id() {
    local real
    real="$(cd "$1" 2>/dev/null && pwd -P)" || return 0
    _stat_fmt '%d:%i' '%d:%i' "$real" 2>/dev/null || true
}

# _perf_human BYTES — "8.1 GB", "374 GB", "512 MB": 1024-based, as du counts,
# one decimal below 10. awk's %d is 32-bit in some mawk builds, so %.0f.
_perf_human() {
    awk -v b="${1:-0}" 'BEGIN {
        split("B KB MB GB TB PB", u, " "); i = 1
        while (b >= 1024 && i < 6) { b /= 1024; i++ }
        if (i == 1 || b >= 10) printf "%.0f %s\n", b, u[i]; else printf "%.1f %s\n", b, u[i]
    }'
}

# perf_code_dirs — folders that usually hold repos, plus TUIDEV_PERF_DIRS;
# each folder once, by device:inode (a case-insensitive disk has ~/projects
# and ~/Projects as one folder).
perf_code_dirs() {
    local d id seen=$'\n' extra=()
    if [[ -n "${TUIDEV_PERF_DIRS:-}" ]]; then
        IFS=: read -r -a extra <<< "$TUIDEV_PERF_DIRS"
    fi
    for d in ${extra[@]+"${extra[@]}"} "$HOME/workspace" "$HOME/code" "$HOME/Code" "$HOME/src" \
        "$HOME/dev" "$HOME/Developer" "$HOME/projects" "$HOME/Projects" "$HOME/repos" "$HOME/work"; do
        [[ -n "$d" && -d "$d" ]] || continue
        id="$(_perf_file_id "$d")"
        [[ -n "$id" ]] || id="$d"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        printf '%s\n' "$d"
    done
    return 0
}

# ----------------------------------------------------------------------------
# Checks shared by macOS and Linux
# ----------------------------------------------------------------------------

# The soft limit on open files is 256 on macOS and 1024 on Linux. The shipped
# .zshrc raises it; a shell profile without that line is still at the default.
# This reads the profiles, not a live shell: starting your interactive shell
# from here would run everything else in it.
# _perf_nofile_profile — the first shell profile with a 'ulimit -n' line
# that is not a comment; nothing (status 1) when none has one.
_perf_nofile_profile() {
    local f
    for f in "$HOME/.zshrc" "$HOME/.zshrc.local" "$HOME/.zshenv" "$HOME/.zprofile" "$HOME/.bashrc" "$HOME/.profile"; do
        if [[ -f "$f" ]] && grep -Eq '^[^#]*ulimit .*-[SH]*n' "$f"; then
            printf '%s\n' "$f"
            return 0
        fi
    done
    return 1
}

# _perf_in_update — whether this process is a tuidev update that holds the
# update lock (scripts/lib/lock.sh): `tuidev update --perf` and the update
# menu run the fix flow in-process, and a `tuidev update --configs` started
# from there could only find its own lock taken.
_perf_in_update() { [[ -n "${_TUIDEV_LOCK_HELD:-}" ]]; }

# The fix refreshes the tuidev-zshrc block, which only `tuidev update
# --configs` does, and only where the block already is: an older block
# without the ulimit line. It runs without --yes, so the migrations and
# questions update.sh has are asked at the terminal; then the profiles are
# read again, and it fails when no line raises the limit yet.
_perf_fix_nofile() {
    local f
    if _perf_in_update; then
        print_info "this tuidev update holds the update lock, so it cannot start 'tuidev update --configs': run it once this update has finished"
        return 1
    fi
    if [[ "$DRY_RUN" == true ]]; then
        run_cmd tuidev update --configs
        return 0
    fi
    if ! command_exists tuidev; then
        print_warning "tuidev is not on PATH: run 'tuidev update --configs' in a new shell"
        return 1
    fi
    tuidev update --configs || return $?
    if f="$(_perf_nofile_profile)"; then
        print_success "Open files: $(_perf_tilde "$f") now raises the limit; shells started from now on get it"
        return 0
    fi
    print_warning "tuidev update --configs ran, but no shell profile raises the open-files limit yet: add 'ulimit -n 65536' to ~/.zshrc.local"
    return 1
}

_perf_check_nofile() {
    _perf_how "looks for a 'ulimit -n' line in ~/.zshrc, ~/.zshrc.local, ~/.zshenv, ~/.zprofile, ~/.bashrc, ~/.profile (not a live shell)"
    local f
    if f="$(_perf_nofile_profile)"; then
        _perf_add ok "Open files: your shell raises the limit ($(_perf_tilde "$f"))"
        return 0
    fi
    # A fix only where it can work: tuidev on PATH, its block in ~/.zshrc, and
    # not inside a tuidev update (which holds the lock the fix would need).
    if command_exists tuidev && [[ -f "$HOME/.zshrc" ]] && grep -qF '# >>> tuidev managed (tuidev-zshrc) >>>' "$HOME/.zshrc" 2>/dev/null \
        && _perf_in_update; then
        _perf_add warn "Open files: your shell starts at the system's soft limit (256 on macOS, 1024 on Linux)" \
            "tuidev update --configs, once this update has finished   (this run holds the update lock; it refreshes the tuidev-zshrc block in ~/.zshrc, whose current version raises it to 65536)"
    elif command_exists tuidev && [[ -f "$HOME/.zshrc" ]] && grep -qF '# >>> tuidev managed (tuidev-zshrc) >>>' "$HOME/.zshrc" 2>/dev/null; then
        _perf_add warn "Open files: your shell starts at the system's soft limit (256 on macOS, 1024 on Linux)" \
            "tuidev update --configs   (refreshes the tuidev-zshrc block in ~/.zshrc, whose current version raises it to 65536)" \
            _perf_fix_nofile "" "your previous ~/.zshrc is in $(_perf_tilde "$TUIDEV_STATE_DIR/backups")" confirm \
            "runs 'tuidev update --configs': pending migrations and every tuidev config refresh, each asking at the terminal as it does on its own; your own lines are kept. Then the profiles are read again"
    else
        _perf_add warn "Open files: your shell starts at the system's soft limit (256 on macOS, 1024 on Linux)" \
            "add 'ulimit -n 65536' to your shell profile (~/.zshrc.local), or install tuidev's .zshrc, which raises it" \
            "" "" "delete the ulimit line" never "your shell profile is yours to edit"
    fi
}

# _perf_fix_git KEY — set KEY to true while it is unset, as
# tuidev_git_default does, but with git's own exit status (that one is 0
# whatever happens): the manifest line, which uninstall acts on, and the
# success line only after git said yes.
_perf_fix_git() {
    local key="$1" rc=0
    if [[ -n "$(git config --global --includes --get "$key" 2>/dev/null)" ]]; then
        print_info "git $key is already set: left as it is"
        return 0
    fi
    run_cmd git config --global "$key" true || rc=$?
    (( rc == 0 )) || return "$rc"
    [[ "$DRY_RUN" != true ]] || return 0
    tuidev_manifest_record gitconfig "$key" true
    print_success "git $key = true"
}
_perf_fix_git_unset() { run_cmd git config --global --unset "$1"; }

_perf_check_git() {
    command_exists git || return 0
    _perf_how "git config --global --includes --get core.fsmonitor, core.untrackedCache and feature.manyFiles: wants fsmonitor off globally, untrackedCache set"
    if [[ "$(git config --global --includes --get core.fsmonitor 2>/dev/null)" == true ]]; then
        _perf_add warn "git: core.fsmonitor is on globally, so every worktree starts a daemon that outlives it" \
            "git config --global --unset core.fsmonitor   (set it per repo, in the large ones)" \
            _perf_fix_git_unset core.fsmonitor "git config --global core.fsmonitor true" confirm \
            "undoes a setting you chose: no more fsmonitor daemon in every small or temporary worktree, and no fsmonitor in the large repos either until you set it there (git config core.fsmonitor true, in the repo)"
    fi
    if [[ -z "$(git config --global --includes --get core.untrackedCache 2>/dev/null)" ]]; then
        _perf_add warn "git: core.untrackedCache is unset (about 2x faster status on a large tree)" \
            "git config --global core.untrackedCache true" _perf_fix_git core.untrackedCache \
            "git config --global --unset core.untrackedCache" safe \
            "caches directory mtimes so 'git status' skips unchanged folders"
    else
        if [[ "$(git config --global --includes --get feature.manyFiles 2>/dev/null)" == true ]]; then
            _perf_add ok "git: core.untrackedCache and feature.manyFiles are set"
        else
            _perf_add ok "git: core.untrackedCache is set (optional for large repos: git config --global feature.manyFiles true)"
        fi
    fi
}

# _perf_duration SECONDS — "3 d 4 h", "5 h 12 m", "42 m".
_perf_duration() {
    local s="$1"
    if (( s >= 86400 )); then echo "$((s / 86400)) d $((s % 86400 / 3600)) h"
    elif (( s >= 3600 )); then echo "$((s / 3600)) h $((s % 3600 / 60)) m"
    else echo "$((s / 60)) m"
    fi
}

# Free space on the volume home is on. Below 10% free, APFS (copy-on-write,
# snapshots) and ext4 alike slow down on writes, and a build's temp files are
# the first to hit the wall. Local Time Machine snapshots hold the space of
# files deleted since they were taken, for about a day.
_perf_fix_snapshots() { run_cmd tmutil thinlocalsnapshots / 10000000000 4; }

_perf_check_disk_free() {
    _perf_how "df -Pk ~ for free space (warns below 10%); tmutil listlocalsnapshots / for local snapshots"
    local line total="" avail="" pct snaps=0 text
    line="$(df -Pk "$HOME" 2>/dev/null | awk 'NR == 2 { print $2, $4 }')" || true
    read -r total avail <<< "$line" || true
    [[ "$total" =~ ^[1-9][0-9]*$ && "$avail" =~ ^[0-9]+$ ]] || return 0
    pct=$(( avail * 100 / total ))
    if is_macos && command_exists tmutil; then
        snaps="$(tmutil listlocalsnapshots / 2>/dev/null | grep -c 'com\.apple\.TimeMachine')" || true
    fi
    text="Disk: $pct% free on the volume your home is on ($(_perf_human $((avail * 1024))) of $(_perf_human $((total * 1024))))"
    if [[ "$snaps" =~ ^[1-9][0-9]*$ ]]; then
        text="$text; $snaps local Time Machine snapshot(s) hold deleted files' space for about a day"
    fi
    if (( pct < 10 )); then
        _perf_add warn "$text. Below 10% free, writes and builds slow down" \
            "tuidev disk   (what dev tools and agents left on disk, with the command to reclaim each)"
        if is_macos && [[ "$snaps" =~ ^[1-9][0-9]*$ ]]; then
            _perf_add warn "Local Time Machine snapshots: $snaps snapshot(s) hold deleted space while disk is below 10% free" \
                "tmutil thinlocalsnapshots / 10000000000 4" _perf_fix_snapshots "" \
                "none" confirm \
                "asks macOS to delete local Time Machine snapshots until about 10 GB is free (urgency 4). Thinned snapshots cannot be restored, and they may hold the only copy of files changed or deleted since your last backup; backups on the backup disk are not touched"
        fi
    else
        _perf_add ok "$text"
    fi
}

# The process table as `TIME COMM` lines, read once by perf_collect and shared
# by the daemon and endpoint checks. Empty when ps is denied (a sandbox): those
# checks then say nothing.
_PERF_PS=""

# awk: secs(TIME) — ps's cumulative CPU time in seconds. macOS prints MM:SS.ss,
# minutes past 59 included (123:45.67); procps prints [DD-]HH:MM:SS.
_PERF_AWK_SECS='
function secs(t,   d, k, n, p) {
    d = 0; k = index(t, "-")
    if (k > 0) { d = substr(t, 1, k - 1) + 0; t = substr(t, k + 1) }
    n = split(t, p, ":")
    if (n == 3) return d * 86400 + p[1] * 3600 + p[2] * 60 + p[3]
    if (n == 2) return d * 86400 + p[1] * 60 + p[2]
    return d * 86400 + t
}'

# _perf_cpu_seconds TIME — one ps TIME field, in whole seconds.
_perf_cpu_seconds() {
    printf '%s\n' "$1" | awk "$_PERF_AWK_SECS"' { printf "%d\n", secs($1) }'
}

# _perf_daemon_times — "KIND<TAB>SECONDS<TAB>LABEL<TAB>PCPU" per background
# service worth timing, most CPU first. KIND is sys for the OS's own, edr for
# a corporate endpoint security agent. Accepts both `ps -Ao pcpu,time,comm` and
# `ps -Ao time,comm`. The name is the last part of ps's COMM, which on macOS is
# the executable's full path (spaces included).
_perf_daemon_times() {
    [[ -n "$_PERF_PS" ]] || return 0
    printf '%s\n' "$_PERF_PS" | awk "$_PERF_AWK_SECS"'
        function edr(n) {
            if (n == "falcond" || n == "falcon-sensor" || n ~ /^com\.crowdstrike\./) return "CrowdStrike Falcon"
            if (n ~ /^[Ss]ophos/) return "Sophos"
            if (n == "sentineld" || n ~ /^SentinelAgent/) return "SentinelOne"
            if (n == "JamfProtect" || n ~ /^com\.jamf\.protect/) return "Jamf Protect"
            if (n ~ /^wdavdaemon/) return "Microsoft Defender"
            return ""
        }
        NR == 1 && ($1 == "%CPU" || $1 == "CPU") { has_pcpu = 1; next }
        $1 == "TIME" { has_pcpu = 0; next }
        {
            if (has_pcpu) {
                c = $1 + 0; t = $2; n = $0
                sub(/^[ \t]*[^ \t]+[ \t]+[^ \t]+[ \t]+/, "", n)
            } else {
                c = 0; t = $1; n = $0
                sub(/^[ \t]*[^ \t]+[ \t]+/, "", n)
            }
            sub(/.*\//, "", n)
            k = "sys"; g = ""
            if (n == "mds" || n == "mds_stores" || n ~ /^mdworker/ || n == "corespotlightd" \
                || n == "managedcorespotlightd" || n ~ /^spotlightknowledged/) g = "Spotlight"
            else if (n == "fseventsd" || n == "syspolicyd" || n == "logd") g = n
            else if (n == "XprotectService" || n == "xprotectd") g = "XProtect"
            else { k = "edr"; g = edr(n) }
            if (g == "") next
            if (!(g in sum)) { order[++m] = g; kind[g] = k }
            sum[g] += secs(t)
            now[g] += c
        }
        END { for (i = 1; i <= m; i++) printf "%s\t%.0f\t%s\t%.1f\n", kind[order[i]], sum[order[i]], order[i], now[order[i]] }' \
        | sort -t "$(printf '\t')" -k2,2nr || true
}

# _perf_uptime — seconds since boot, from kern.boottime; empty when sysctl
# cannot be asked.
_perf_uptime() {
    local boot
    boot="$(sysctl -n kern.boottime 2>/dev/null | awk -F'[=,]' '{ print $2 + 0; exit }')" || true
    [[ "$boot" =~ ^[1-9][0-9]*$ ]] || return 0
    echo $(( $(date +%s) - boot ))
}

_perf_daemon_fix() {
    case "$1" in
        Spotlight) echo "a rebuild after a macOS update settles within a day; otherwise keep package stores and repos out of the index (docs/performance.md#1-spotlight)" ;;
        fseventsd) echo "fewer file watchers: stop dev servers and watch-mode tests in idle worktrees ('agents' flags them)" ;;
        syspolicyd|XProtect) echo "first-run scans of freshly built binaries (docs/performance.md#2-xprotect-and-freshly-built-binaries)" ;;
        logd) echo "a process is logging heavily: 'log stream' for a minute shows which" ;;
        *) echo "ask IT for exclusions on your repos folder and package stores (docs/performance.md#9-endpoint-security-agents)" ;;
    esac
}

# Spotlight on the test Mac, with agents running, averaged about 4% of one
# core (docs/performance.md#first-look). Averaged over the whole uptime, 15%
# means a service spent a seventh of every hour flat out: an index rebuild,
# a package store churning inside the index, a scanner chasing every file a
# build writes. Within an hour of boot the average is still the post-boot
# indexing burst, so nothing is judged then; the numbers are still shown.
# An active spike (PERF_DAEMON_NOW_PCT% of one core right now) is flagged as
# well, so a fresh storm on a long-running laptop is not hidden by days of
# idle sleep: after the first hour too, and not in the pass that measures
# again after a fix (_PERF_AGAIN), where the first pass's own Spotlight
# queries are what ps would show.
PERF_DAEMON_PCT=15
PERF_DAEMON_NOW_PCT=50

_perf_check_daemons() {
    _perf_how "ps -Ao pcpu,time,comm (current %CPU and CPU time since boot) over sysctl -n kern.boottime: warns from ${PERF_DAEMON_PCT}% of one core since boot or ${PERF_DAEMON_NOW_PCT}% right now, both judged after the first hour"
    local up times secs label now pct summary="" shown=0 hot=0
    up="$(_perf_uptime)" || true
    [[ "$up" =~ ^[1-9][0-9]*$ ]] || return 0
    times="$(_perf_daemon_times)" || true
    [[ -n "$times" ]] || return 0
    while IFS=$'\t' read -r _ secs label now; do
        [[ -n "$label" ]] || continue
        now="${now:-0}"
        pct="$(awk -v s="$secs" -v u="$up" 'BEGIN { printf "%.1f", s * 100 / u }')"
        if (( up >= 3600 )) && awk -v p="$pct" -v t="$PERF_DAEMON_PCT" 'BEGIN { exit !(p >= t) }'; then
            hot=1
            _perf_add warn "$label has used $pct% of a core since boot ($(_perf_duration "$up") ago)" "$(_perf_daemon_fix "$label")"
        elif (( up >= 3600 )) && [[ -z "${_PERF_AGAIN:-}" ]] \
            && awk -v n="$now" -v t="$PERF_DAEMON_NOW_PCT" 'BEGIN { exit !(n >= t) }'; then
            hot=1
            _perf_add warn "$label is using ${now}% CPU right now (active spike; $pct% since boot)" "$(_perf_daemon_fix "$label")"
        fi
        if (( shown < 3 )); then
            summary="${summary:+$summary, }$label $pct%"
            shown=$((shown + 1))
        fi
    done <<< "$times"
    (( hot == 1 )) || _perf_add ok "Background daemons, share of one core since boot ($(_perf_duration "$up")): $summary"
    return 0
}

# A corporate endpoint agent scans every file a build or an install writes.
# It is not yours to turn off; IT can exclude the repos and the stores.
_perf_check_endpoint() {
    _perf_how "ps -Ao pcpu,time,comm, names matched: falcond, falcon-sensor, Sophos*, sentineld, SentinelAgent, JamfProtect, wdavdaemon"
    local names
    names="$(_perf_daemon_times | awk -F'\t' '$1 == "edr" { s = s (s == "" ? "" : ", ") $3 } END { print s }')" || true
    [[ -n "$names" ]] || return 0
    _perf_add note "Endpoint security: $names is running, and scans what builds and installs write" \
        "ask IT for exclusions on your repos folder and package stores; don't turn it off (docs/performance.md#9-endpoint-security-agents)"
}

# _perf_memory_report LABEL PRESSURE RAM_BYTES SWAP_USED_BYTES — PRESSURE is
# normal, warn, critical or empty. A little swap is routine on macOS and with
# zram; swap past a quarter of RAM means the working set has outgrown memory.
_perf_memory_report() {
    local label="$1" pressure="$2" ram="${3:-0}" swap="${4:-0}" text
    text="$(_perf_human "$swap") of swap in use"
    if (( ram > 0 )); then text="$text, $(_perf_human "$ram") RAM"; fi
    case "$pressure" in
        warn|critical)
            _perf_add warn "$label pressure is $pressure now; $text" "agents mem   (who holds the memory, by footprint)"
            return 0 ;;
    esac
    if (( ram > 0 && swap * 4 >= ram )); then
        _perf_add note "$label $text, a quarter of RAM or more: the working set has outgrown memory" \
            "agents mem   (who holds the memory, by footprint)"
    else
        _perf_add ok "$label ${pressure:+pressure $pressure, }$text"
    fi
}

# vm.swapusage reads "total = 2048.00M  used = 1024.50M  free = ...".
_perf_check_memory_mac() {
    command_exists sysctl || return 0
    _perf_how "sysctl -n kern.memorystatus_vm_pressure_level, vm.swapusage, hw.memsize: warns on pressure warn or critical, notes swap from a quarter of RAM"
    local level ram swap pressure=""
    level="$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)" || true
    ram="$(sysctl -n hw.memsize 2>/dev/null)" || true
    swap="$(sysctl -n vm.swapusage 2>/dev/null | awk '{
        for (i = 1; i < NF; i++) if ($i == "used") {
            v = $(i + 2); m = 1
            if (v ~ /G$/) m = 1024; else if (v ~ /K$/) m = 1 / 1024
            sub(/[A-Za-z]+$/, "", v); printf "%.0f\n", v * m * 1048576; exit
        } }')" || true
    case "$level" in 1) pressure=normal ;; 2) pressure=warn ;; 4) pressure=critical ;; esac
    [[ -n "$pressure" || -n "$swap" ]] || return 0
    [[ "$ram" =~ ^[0-9]+$ ]] || ram=0
    [[ "$swap" =~ ^[0-9]+$ ]] || swap=0
    _perf_memory_report "Memory:" "$pressure" "$ram" "$swap"
}

# Clones and hardlinks cannot cross a volume: a store on another one makes
# every install a full copy.
_perf_check_store_volume() {
    _perf_how "df -P on your home and on each package store: wants the same device"
    local home_dev dev d
    home_dev="$(df -P "$HOME" 2>/dev/null | awk 'NR == 2 { print $1 }')" || true
    [[ -n "$home_dev" ]] || return 0
    while IFS= read -r d; do
        dev="$(df -P "$d" 2>/dev/null | awk 'NR == 2 { print $1 }')" || true
        if [[ -n "$dev" && "$dev" != "$home_dev" ]]; then
            _perf_add warn "$(_perf_tilde "$d") is on another volume than your home, so installs copy instead of linking" \
                "keep the store on the volume your repos are on"
        fi
    done < <(perf_store_dirs links)
    return 0
}

# ----------------------------------------------------------------------------
# macOS
# ----------------------------------------------------------------------------

# _perf_indexed DIR — files Spotlight has content-indexed under DIR; empty
# when it cannot be asked (no mdfind, or a sandbox in the way).
_perf_indexed() {
    command_exists mdfind || return 0
    mdfind -onlyin "$1" -count "kMDItemContentTypeTree == 'public.item'" 2>/dev/null | awk '/^[0-9]+$/ { print; exit }' || true
}

# _perf_indexed_raw DIR — raw mds_stores entries under DIR (counts files
# inside dot-directories where Spotlight skips public.item content indexing).
_perf_indexed_raw() {
    command_exists mdfind || return 0
    mdfind -onlyin "$1" -count "kMDItemFSName == '*'" 2>/dev/null | awk '/^[0-9]+$/ { print; exit }' || true
}

# _perf_under_planned CANON — 0 when CANON equals or lies inside a folder
# already queued in _perf_check_spotlight's planned_roots.
_perf_under_planned() {
    local p="$1" r
    for r in ${planned_roots[@]+"${planned_roots[@]}"}; do
        if [[ "$p" == "$r" || "$r" == "/" || "$p" == "$r"/* ]]; then
            return 0
        fi
    done
    return 1
}

# Spotlight has no public CLI command to exclude a folder: `mdutil` turns
# indexing on or off for a whole volume with sudo, `.metadata_never_index` is no
# longer honoured, and `.Spotlight-V100` is root-owned (docs/performance.md#1-spotlight).
# When CoreServices' private _MDCopyExclusionList / _MDSetExclusion API is
# available (scripts/lib/spotlight.sh), `tuidev perf --fix` offers Search
# Privacy exclusions as CONFIRM fixes with readback verification; otherwise it
# falls back to listing the paths for System Settings.
_PERF_SPOTLIGHT_WHY="macOS has no command for the Search Privacy list, and its file is root's"

_perf_fix_spotlight() {
    local out rc=0
    if [[ "${DRY_RUN:-false}" == true ]]; then
        spotlight_add "$1"
        return 0
    fi
    out="$(spotlight_add "$1" 2>&1)" || rc=$?
    if (( rc != 0 )); then
        [[ -z "$out" ]] || print_warning "$out"
        return "$rc"
    fi
    print_success "Spotlight skips $(_perf_tilde "$1") (verified in Search Privacy)"
}

# _perf_changed DIR [SECONDS] — indexed files under DIR whose content changed
# in the last day (or SECONDS): what Spotlight had to import again, so the
# folder's running cost rather than its size. Empty when it cannot be asked.
_perf_changed() {
    command_exists mdfind || return 0
    mdfind -onlyin "$1" -count "kMDItemFSContentChangeDate >= \$time.now(-${2:-86400})" 2>/dev/null | awk '/^[0-9]+$/ { print; exit }' || true
}

# _perf_spotlight_scan KIND MIN — one folder per line on stdin: counts what
# Spotlight holds under each, once per folder (by device:inode), and adds a
# finding from MIN files (or for any present recommended folder when the
# CoreServices Search Privacy API is available). KIND is cacheroot, agent,
# agentapp, store, cache or worktrees (a warning, kept for Search Privacy) or
# code, home, appdata or system (a note: only you know whether you search it).
# Uses _perf_check_spotlight's seen, asked, flagged, planned_roots and apps.
_perf_spotlight_scan() {
    local kind="$1" min="$2" d id n ch churn what verb used_raw win=86400 span=day add="System Settings > Spotlight > Search Privacy > + >" qd canon
    # App data is chosen by a week of changes, so that is what its line says.
    if [[ "$kind" == appdata ]]; then win=604800; span=week; fi
    while IFS= read -r d; do
        [[ -n "$d" ]] || continue
        id="$(_perf_file_id "$d")"; [[ -n "$id" ]] || id="$d"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
            if spotlight_excluded_by "$d" "$_PERF_SPOTLIGHT_EXCLUDED" >/dev/null; then
                asked=1
                continue
            fi
            canon="$(spotlight_canonical "$d")"
            if _perf_under_planned "$canon"; then
                asked=1
                continue
            fi
        fi
        qd="$(printf '%q' "$d")"
        if [[ "$kind" == cacheroot && "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
            # Cache roots hold hundreds of thousands of files; avoid a 20s raw
            # mdfind count and flag any present unexcluded root directly.
            asked=1
            flagged=1
            PERF_SPOTLIGHT_STORES+=("$d")
            PERF_SPOTLIGHT_ROWS+=("cacheroot"$'\t'"$d"$'\t'"cache root"$'\t'"")
            planned_roots+=("$canon")
            _perf_add warn "Spotlight tracks $(_perf_tilde "$d") in its metadata store (cache root, not in Search Privacy)" \
                "tuidev spotlight add $qd" \
                _perf_fix_spotlight "$d" \
                "tuidev spotlight remove $qd   (or System Settings > Spotlight > Search Privacy > select it > -)" \
                confirm \
                "adds it to macOS Search Privacy via CoreServices (_MDSetExclusion, verified by readback); Spotlight and Finder stop tracking files inside it"
            continue
        fi
        used_raw=false
        n="$(_perf_indexed "$d")" || true
        if [[ "$_PERF_SPOTLIGHT_AVAIL" == true && "${n:-0}" == 0 ]]; then
            case "$d" in
                */.*) n="$(_perf_indexed_raw "$d")" || true; [[ -z "$n" || "$n" == 0 ]] || used_raw=true ;;
            esac
        fi
        case "$kind" in
            cacheroot|store|cache|worktrees|agent|agentapp)
                if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
                    asked=1
                    flagged=1
                    ch=""
                    if [[ "${n:-0}" -gt 0 ]]; then ch="$(_perf_changed "$d" "$win")" || true; fi
                    churn=""
                    if [[ "${ch:-0}" -gt 0 ]]; then churn=", $ch changed in the last $span"; fi
                    case "$kind" in
                        cacheroot) what="a cache root" ;;
                        store)     what="a package store" ;;
                        cache)     what="a dev cache" ;;
                        worktrees) what="a worktrees folder" ;;
                        agent)     what="an agent data folder" ;;
                        agentapp)  what="an agent desktop app folder" ;;
                    esac
                    PERF_SPOTLIGHT_STORES+=("$d")
                    PERF_SPOTLIGHT_ROWS+=("$kind"$'\t'"$d"$'\t'"${n:-0}"$'\t'"$churn")
                    planned_roots+=("$canon")
                    if [[ "${n:-0}" -gt 0 ]]; then
                        if [[ "$used_raw" == true ]]; then verb="tracks"; else verb="indexes"; fi
                        _perf_add warn "Spotlight $verb $n files in $(_perf_tilde "$d"), $what no one searches$churn" \
                            "tuidev spotlight add $qd" \
                            _perf_fix_spotlight "$d" \
                            "tuidev spotlight remove $qd   (or System Settings > Spotlight > Search Privacy > select it > -)" \
                            confirm \
                            "adds it to macOS Search Privacy via CoreServices (_MDSetExclusion, verified by readback); Spotlight and Finder stop searching inside it"
                    else
                        _perf_add warn "$(_perf_tilde "$d") ($what) is not in Spotlight Search Privacy yet" \
                            "tuidev spotlight add $qd" \
                            _perf_fix_spotlight "$d" \
                            "tuidev spotlight remove $qd   (or System Settings > Spotlight > Search Privacy > select it > -)" \
                            confirm \
                            "adds it to macOS Search Privacy via CoreServices (_MDSetExclusion, verified by readback); Spotlight and Finder stop tracking files inside it"
                    fi
                else
                    [[ -n "$n" ]] || continue
                    asked=1
                    (( n >= min )) || continue
                    flagged=1
                    ch="$(_perf_changed "$d" "$win")" || true
                    churn=""
                    if [[ "${ch:-0}" -gt 0 ]]; then churn=", $ch changed in the last $span"; fi
                    case "$kind" in
                        cacheroot) what="a cache root" ;;
                        store)     what="a package store" ;;
                        cache)     what="a dev cache" ;;
                        worktrees) what="a worktrees folder" ;;
                        agent)     what="an agent data folder" ;;
                        agentapp)  what="an agent desktop app folder" ;;
                    esac
                    PERF_SPOTLIGHT_STORES+=("$d")
                    PERF_SPOTLIGHT_ROWS+=("$kind"$'\t'"$d"$'\t'"$n"$'\t'"$churn")
                    _perf_add warn "Spotlight indexes $n files in $(_perf_tilde "$d"), $what no one searches$churn" \
                        "$add $(_perf_tilde "$d")" \
                        "" "" "System Settings > Spotlight > Search Privacy > select it > -" never "$_PERF_SPOTLIGHT_WHY"
                fi ;;
            code)
                [[ -n "$n" ]] || continue
                asked=1
                (( n >= min )) || continue
                flagged=1
                ch="$(_perf_changed "$d" "$win")" || true
                churn=""
                if [[ "${ch:-0}" -gt 0 ]]; then churn=", $ch changed in the last $span"; fi
                PERF_SPOTLIGHT_CODE+=("$d")
                PERF_SPOTLIGHT_ROWS+=("$kind"$'\t'"$d"$'\t'"$n"$'\t'"$churn")
                if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
                    _perf_add note "Spotlight indexes $n files in $(_perf_tilde "$d")$churn. If you never search code with Spotlight, exclude it" \
                        "tuidev spotlight add $qd   (or tuidev spotlight pick)"
                else
                    _perf_add note "Spotlight indexes $n files in $(_perf_tilde "$d")$churn. If you never search code with Spotlight, exclude it" \
                        "$add $(_perf_tilde "$d")"
                fi ;;
            *)
                [[ -n "$n" ]] || continue
                asked=1
                (( n >= min )) || continue
                flagged=1
                ch="$(_perf_changed "$d" "$win")" || true
                churn=""
                if [[ "${ch:-0}" -gt 0 ]]; then churn=", $ch changed in the last $span"; fi
                case "$kind" in
                    appdata) what="app data" ;;
                    system)  what="tools outside ~" ;;
                    *)       what="hotspot in ~" ;;
                esac
                # No change in a day: it costs index size and rebuild time, not daily CPU.
                [[ -n "$churn" ]] || churn=", none changed in the last $span (low priority)"
                if [[ "$kind" == appdata ]]; then
                    apps+=("$d")
                    app_rows+=("$kind"$'\t'"$d"$'\t'"$n"$'\t'"$churn")
                else
                    PERF_SPOTLIGHT_CODE+=("$d")
                    PERF_SPOTLIGHT_ROWS+=("$kind"$'\t'"$d"$'\t'"$n"$'\t'"$churn")
                fi
                if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
                    _perf_add note "Spotlight indexes $n files in $(_perf_tilde "$d") ($what)$churn. Exclude it if you never search it with Spotlight" \
                        "tuidev spotlight add $qd   (or tuidev spotlight pick)"
                else
                    _perf_add note "Spotlight indexes $n files in $(_perf_tilde "$d") ($what)$churn. Exclude it if you never search it with Spotlight" \
                        "$add $(_perf_tilde "$d")"
                fi ;;
        esac
    done
    return 0
}

# _perf_home_dirs — the visible folders in ~ that are not the standard user
# folders: a custom repo root, an SDK or a conda tree is found without being
# named.
_perf_home_dirs() {
    local d
    for d in "$HOME"/*; do
        [[ -d "$d" && ! -L "$d" ]] || continue
        case "${d##*/}" in
            Applications|Desktop|Documents|Downloads|Library|Movies|Music|Pictures|Public|*.noindex) continue ;;
        esac
        printf '%s\n' "$d"
    done
    return 0
}

# _perf_app_data_dirs — the apps' folders in ~/Library/Application Support
# where PERF_APPDATA_WEEK_MIN indexed files or more changed in the last week,
# most first. Browsers and Electron apps keep profiles and caches there that
# change all day (on the test Mac one browser's profiles were four in five of
# the files Spotlight imported again in a day). Chosen by change, not size: a
# large folder that never changes costs no CPU, and one listing of the week's
# changes takes half a second where counting every app took twenty. Apple's
# own are left out: its apps search some of them through Spotlight.
PERF_APPDATA_WEEK_MIN=1000

_perf_app_data_dirs() {
    local root="$HOME/Library/Application Support" name
    [[ -d "$root" ]] || return 0
    mdfind -onlyin "$root" "kMDItemFSContentChangeDate >= \$time.now(-604800)" 2>/dev/null \
        | awk -v p="$root/" -v min="$PERF_APPDATA_WEEK_MIN" 'index($0, p) == 1 {
                r = substr($0, length(p) + 1); sub(/\/.*/, "", r); c[r]++
            }
            END { for (k in c) if (c[k] >= min) printf "%d\t%s\n", c[k], k }' \
        | sort -rn | while IFS=$'\t' read -r _ name; do
            case "$name" in
                com.apple.*|AddressBook|CallHistoryDB|CloudDocs|FileProvider|iCloud|Knowledge|MobileSync|*.noindex) continue ;;
            esac
            if [[ -d "$root/$name" && ! -L "$root/$name" ]]; then printf '%s\n' "$root/$name"; fi
        done || true
    return 0
}

# _perf_system_dirs — toolchains outside ~ that Spotlight indexes whole.
_perf_system_dirs() {
    local d
    for d in /Library/Developer/CommandLineTools /usr/local /opt/homebrew /opt/local; do
        if [[ -d "$d" ]]; then printf '%s\n' "$d"; fi
    done
    return 0
}

_perf_check_spotlight() {
    command_exists mdfind || return 0
    local min="${TUIDEV_PERF_INDEX_MIN:-1000}" hot_min="${TUIDEV_PERF_HOTSPOT_MIN:-10000}"
    _PERF_SPOTLIGHT_AVAIL=false
    _PERF_SPOTLIGHT_EXCLUDED=""
    if spotlight_available; then
        _PERF_SPOTLIGHT_AVAIL=true
        _PERF_SPOTLIGHT_EXCLUDED="$(spotlight_list 2>/dev/null || true)"
    fi
    if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
        _perf_how "mdutil -s /, CoreServices Search Privacy list (_MDCopyExclusionList) and mdfind -onlyin DIR -count (public.item, plus kMDItemFSName for dot-dirs) for cache roots, agent dirs, package stores, dev caches, worktrees, code folders ($min+ files), ~ hotspots and toolchains ($hot_min+ files), and ~/Library/Application Support apps ($PERF_APPDATA_WEEK_MIN+ changed in a week)"
    else
        _perf_how "mdutil -s / and mdfind -onlyin DIR -count for package stores, dev caches, worktrees and code folders ($min+ files), folders in ~ and toolchains outside ~ ($hot_min+ files), and apps in ~/Library/Application Support ($PERF_APPDATA_WEEK_MIN+ files changed in a week, by kMDItemFSContentChangeDate)"
    fi
    if command_exists mdutil; then
        case "$(mdutil -s / 2>/dev/null || true)" in
            *"Indexing disabled."*)
                _perf_add ok "Spotlight: indexing is disabled on /"
                return 0 ;;
        esac
    fi
    local flagged=0 asked=0 seen=$'\n' changed apps=() app_rows=() planned_roots=() app_parent_n=""
    _perf_spotlight_scan cacheroot "$min" < <(perf_spotlight_cache_roots)
    _perf_spotlight_scan agent "$min" < <(perf_agent_dirs)
    _perf_spotlight_scan agentapp "$min" < <(perf_agent_app_dirs)
    _perf_spotlight_scan store "$min" < <(perf_store_dirs)
    _perf_spotlight_scan cache "$min" < <(perf_extra_exclude_dirs; perf_vm_dirs)
    _perf_spotlight_scan worktrees "$min" < <(perf_worktree_dirs)
    _perf_spotlight_scan code "$min" < <(perf_code_dirs)
    _perf_spotlight_scan home "$hot_min" < <(_perf_home_dirs)
    _perf_spotlight_scan appdata 1 < <(_perf_app_data_dirs)
    # Two busy apps or more: the list to paste names their parent, one entry
    # that also covers the apps installed later. One app stays as it is.
    if (( ${#apps[@]} >= 2 )); then
        PERF_SPOTLIGHT_CODE+=("$HOME/Library/Application Support")
        app_parent_n="$(_perf_indexed "$HOME/Library/Application Support")" || true
        if [[ -z "$app_parent_n" || "$app_parent_n" == 0 ]]; then
            local app_row app_cnt app_sum=0
            for app_row in ${app_rows[@]+"${app_rows[@]}"}; do
                IFS=$'\t' read -r _ _ app_cnt _ <<< "$app_row"
                [[ "$app_cnt" =~ ^[0-9]+$ ]] && app_sum=$((app_sum + app_cnt))
            done
            (( app_sum == 0 )) || app_parent_n="$app_sum"
        fi
        PERF_SPOTLIGHT_ROWS+=("appdata"$'\t'"$HOME/Library/Application Support"$'\t'"${app_parent_n:-many}"$'\t'", ${#apps[@]} busy apps")
        if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
            _perf_add note "Spotlight: one entry covers those ${#apps[@]} apps and any installed later: exclude ~/Library/Application Support whole. Spotlight and Finder then find nothing inside it, which matters for an app that keeps documents there or searches its own data through Spotlight (some of Apple's do)" \
                "tuidev spotlight add ~/Library/Application\\ Support   (or tuidev spotlight pick)"
        else
            _perf_add note "Spotlight: one entry covers those ${#apps[@]} apps and any installed later: exclude ~/Library/Application Support whole. Spotlight and Finder then find nothing inside it, which matters for an app that keeps documents there or searches its own data through Spotlight (some of Apple's do)" \
                "System Settings > Spotlight > Search Privacy > + > ~/Library/Application Support"
        fi
    elif (( ${#apps[@]} == 1 )); then
        PERF_SPOTLIGHT_CODE+=("${apps[0]}")
        PERF_SPOTLIGHT_ROWS+=("${app_rows[0]}")
    fi
    _perf_spotlight_scan system "$hot_min" < <(_perf_system_dirs)
    if (( asked == 1 && flagged == 0 )); then
        _perf_add ok "Spotlight: package stores and repo folders are out of the index"
    fi
    # Measured even when all is well: what Spotlight imported again in a day.
    changed="$(_perf_changed /)" || true
    if [[ "${changed:-0}" -gt 0 ]]; then
        _perf_add ok "Spotlight: $changed indexed files changed in the last day"
    fi
    return 0
}

_perf_fix_tm() {
    run_cmd tmutil addexclusion "$1" || return $?
    [[ "$DRY_RUN" == true ]] || print_success "Time Machine skips $(_perf_tilde "$1")"
}

# Only when a backup destination is set up. A sticky exclusion is an attribute
# on the folder: no root, and `tmutil removeexclusion` undoes it.
_perf_check_time_machine() {
    command_exists tmutil || return 0
    _perf_how "tmutil destinationinfo, then tmutil isexcluded for package stores, dev caches, toolchains, VM disks and worktrees: wants them excluded"
    local info d id bad=0 seen=$'\n'
    info="$(tmutil destinationinfo 2>&1)" || return 0
    case "$info" in *"No destinations"*|"") return 0 ;; esac
    while IFS= read -r d; do
        [[ -n "$d" ]] || continue
        id="$(_perf_file_id "$d")"; [[ -n "$id" ]] || id="$d"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        case "$(tmutil isexcluded "$d" 2>/dev/null)" in
            "[Included]"*)
                bad=1
                _perf_add warn "Time Machine backs up $(_perf_tilde "$d")" \
                    "tmutil addexclusion $(printf '%q' "$d")" _perf_fix_tm "$d" \
                    "tmutil removeexclusion $(printf '%q' "$d")" ;;
        esac
    done < <(perf_store_dirs; perf_extra_exclude_dirs)
    # Not regenerable: a worktree holds uncommitted work and a VM disk holds
    # volumes, so leaving one out of the backup is yours to say yes to.
    while IFS= read -r d; do
        [[ -n "$d" ]] || continue
        id="$(_perf_file_id "$d")"; [[ -n "$id" ]] || id="$d"
        case "$seen" in *$'\n'"$id"$'\n'*) continue ;; esac
        seen="$seen$id"$'\n'
        case "$(tmutil isexcluded "$d" 2>/dev/null)" in
            "[Included]"*)
                bad=1
                _perf_add warn "Time Machine backs up $(_perf_tilde "$d")" \
                    "tmutil addexclusion $(printf '%q' "$d")" _perf_fix_tm "$d" \
                    "tmutil removeexclusion $(printf '%q' "$d")" confirm \
                    "stops backing it up: uncommitted work in a worktree, the volumes on a container VM disk or a simulator's app data would no longer be in a backup" ;;
        esac
    done < <(perf_vm_dirs; perf_worktree_dirs)
    (( bad == 0 )) && _perf_add ok "Time Machine: package stores and dev caches are excluded"
    return 0
}

# _perf_low_power_on — whether pmset says Low Power Mode is on now.
_perf_low_power_on() { pmset -g 2>/dev/null | grep -Eq '^ *(lowpowermode|powermode) +1( |$)'; }

# Low Power Mode about halves CPU throughput. On battery that is a fair trade.
# pmset needs sudo, so the command is printed, never run.
_perf_check_power() {
    command_exists pmset || return 0
    _perf_how "pmset -g batt (on the charger?) and pmset -g (lowpowermode, powermode): wants it off on AC"
    pmset -g batt 2>/dev/null | grep -q "AC Power" || return 0
    if _perf_low_power_on; then
        _perf_add warn "Low Power Mode is on while plugged in (about half the CPU throughput)" \
            "sudo pmset -c lowpowermode 0   (or System Settings > Battery > Low Power Mode > Only on Battery)" \
            "" "" "sudo pmset -c lowpowermode 1" never "it needs sudo, which tuidev never runs"
    else
        _perf_add ok "Power: Low Power Mode is off on the charger"
    fi
}

# Repos inside a folder iCloud Drive syncs: the sync daemons chase every file
# git writes.
_perf_check_icloud() {
    command_exists defaults || return 0
    _perf_how "defaults read com.apple.finder FXICloudDriveDesktop and FXICloudDriveDocuments, then find .git to depth 3 outside *.nosync"
    local key dir n g repos_list
    for key in Desktop Documents; do
        [[ "$(defaults read com.apple.finder "FXICloudDrive$key" 2>/dev/null)" == 1 ]] || continue
        dir="$HOME/$key"
        [[ -d "$dir" ]] || continue
        # Not inside a *.nosync folder: iCloud skips those, and it is the advice below.
        n=0; repos_list=""
        while IFS= read -r g; do
            [[ -n "$g" ]] || continue
            n=$((n + 1))
            if (( n <= 5 )); then
                repos_list="${repos_list:+$repos_list, }$(_perf_tilde "${g%/.git}")"
            fi
        done < <(find "$dir" -maxdepth 3 -name '*.nosync' -prune -o -name .git -print 2>/dev/null)
        if (( n > 0 )); then
            (( n <= 5 )) || repos_list="$repos_list, ..."
            _perf_add warn "$n git repo(s) under ~/$key, which iCloud Drive syncs" \
                "move them out of ~/$key (found: $repos_list), or into a folder whose name ends in .nosync" \
                "" "" "move them back" never "moving your repos is yours to do"
        fi
    done
    return 0
}

# ----------------------------------------------------------------------------
# Linux
# ----------------------------------------------------------------------------

_perf_in_container() { [[ -f /.dockerenv || -f /run/.containerenv ]]; }

# Every file watcher draws on one per-user inotify budget; parallel agents hit
# the 128 instances first. The drop-in is written under /etc with sudo, so
# the command is printed, never run.
_perf_check_inotify() {
    local dir="$PERF_PROC/sys/fs/inotify" inst watches want_watches=262144 lines=""
    [[ -r "$dir/max_user_instances" ]] || return 0
    _perf_how "reads $dir/max_user_instances and max_user_watches: wants 1024 and $want_watches or more"
    inst="$(cat "$dir/max_user_instances" 2>/dev/null)" || true
    watches="$(cat "$dir/max_user_watches" 2>/dev/null)" || true
    # Only the keys that are low: a drop-in must never lower a value another
    # file (or a large machine's default) already raised.
    (( ${inst:-0} < 1024 )) && lines="fs.inotify.max_user_instances = 1024\\n"
    (( ${watches:-0} < want_watches )) && lines="${lines}fs.inotify.max_user_watches = 524288\\n"
    # sysctl applies drop-ins in name order and the last one wins, so the file
    # is named to sort after every NN-name.conf; any that set these keys today
    # are named, since one of them is where the low value comes from.
    local f="$PERF_ETC/sysctl.d/zz-tuidev-inotify.conf" setters=""
    if [[ -n "$lines" ]]; then
        setters="$(grep -l '^[[:space:]]*fs\.inotify\.max_user_' "$PERF_ETC"/sysctl.d/*.conf 2>/dev/null \
            | while IFS= read -r p; do basename "$p"; done | tr '\n' ' ')" || true
        if _perf_in_container; then
            _perf_add warn "inotify: $inst instances and $watches watches per user; watchers in several worktrees run out${setters:+ (set today by: ${setters% })}" \
                "in a container, raise fs.inotify limits on the host (sysctl)"
        else
            _perf_add warn "inotify: $inst instances and $watches watches per user; watchers in several worktrees run out${setters:+ (set today by: ${setters% })}" \
                "printf '$lines' | sudo tee $f && sudo sysctl --system" \
                "" "" "sudo rm $f && sudo sysctl --system" never "it needs sudo, which tuidev never runs"
        fi
    else
        _perf_add ok "inotify: $inst instances, $watches watches"
    fi
}

_perf_check_swap() {
    [[ -r "$PERF_PROC/swaps" ]] || return 0
    _perf_how "reads $PERF_PROC/swaps and $PERF_PROC/meminfo: wants swap present; notes swap in use from a quarter of RAM"
    if (( $(wc -l < "$PERF_PROC/swaps") <= 1 )); then
        _perf_add warn "No swap: under memory pressure the kernel kills without warning" \
            "add compressed swap in RAM: zram-tools (Debian, Ubuntu) or zram-generator (Fedora, Arch)" \
            "" "" "remove the package you installed" never "it installs a system package, with sudo"
        return 0
    fi
    local mem
    mem="$(awk '$1 == "MemTotal:" { r = $2 } $1 == "SwapTotal:" { t = $2 } $1 == "SwapFree:" { f = $2 }
        END { if (r > 0) printf "%.0f %.0f\n", r * 1024, (t - f) * 1024 }' "$PERF_PROC/meminfo" 2>/dev/null)" || true
    if [[ -n "$mem" ]]; then
        # shellcheck disable=SC2086  # two numbers, split on purpose
        _perf_memory_report "Swap is present:" "" $mem
    else
        _perf_add ok "Swap is present"
    fi
}

# Load over five minutes against the cores: above it, work waits for a CPU.
_perf_check_load() {
    [[ -r "$PERF_PROC/loadavg" ]] || return 0
    _perf_how "reads $PERF_PROC/loadavg (5-minute) against the processors in $PERF_PROC/cpuinfo: warns above one per core"
    local load cores
    load="$(awk '{ print $2; exit }' "$PERF_PROC/loadavg" 2>/dev/null)" || true
    cores="$(grep -c '^processor' "$PERF_PROC/cpuinfo" 2>/dev/null)" || true
    if ! [[ "$cores" =~ ^[0-9]+$ ]] || (( cores == 0 )); then
        cores="$(getconf _NPROCESSORS_ONLN 2>/dev/null)" || true
    fi
    [[ -n "$load" && "$cores" =~ ^[0-9]+$ ]] || return 0
    if awk -v l="$load" -v c="$cores" 'BEGIN { exit !(l > c) }'; then
        _perf_add warn "Load: $load over 5 minutes on $cores cores, more work ready to run than cores" \
            "agents hogs   (who is using the CPU)"
    else
        _perf_add ok "Load: $load over 5 minutes on $cores cores"
    fi
}

# Debian 13 mounts /tmp as tmpfs, up to half the RAM by default. Not wrong,
# worth knowing: a build or a worktree there lives in memory.
_perf_check_tmp() {
    [[ -r "$PERF_PROC/mounts" ]] || return 0
    _perf_how "reads $PERF_PROC/mounts for /tmp"
    local opts size
    opts="$(awk '$2 == "/tmp" && $3 == "tmpfs" { print $4; exit }' "$PERF_PROC/mounts" 2>/dev/null)" || true
    [[ -n "$opts" ]] || return 0
    size="$(printf '%s\n' "$opts" | tr ',' '\n' | awk -F= '$1 == "size" { print $2; exit }')" || true
    case "$size" in
        "")       size="half the RAM" ;;
        *%)       size="$size of RAM" ;;
        *[kK])    size="$(_perf_human $(( ${size%?} * 1024 )))" ;;
        *[mM])    size="$(_perf_human $(( ${size%?} * 1048576 )))" ;;
        *[gG])    size="$(_perf_human $(( ${size%?} * 1073741824 )))" ;;
    esac
    _perf_add ok "/tmp is tmpfs, in RAM (up to $size): a build or worktree there uses memory"
}

# Debian ships PRUNENAMES commented out, so the nightly updatedb walks every
# node_modules.
_perf_check_updatedb() {
    local conf="$PERF_ETC/updatedb.conf"
    [[ -r "$conf" ]] || return 0
    _perf_how "reads PRUNENAMES in $conf: wants node_modules in it"
    if grep -Eq '^[[:space:]]*PRUNENAMES=.*node_modules' "$conf"; then
        _perf_add ok "locate: updatedb skips node_modules"
    else
        _perf_add note "locate: the nightly updatedb walks node_modules, .git and build output" \
            "in $conf: PRUNENAMES=\".git node_modules target .venv\"" \
            "" "" "put the previous PRUNENAMES line back" never "$conf is root's to edit"
    fi
}

# ----------------------------------------------------------------------------
# Collect, report, apply
# ----------------------------------------------------------------------------

_perf_reset_findings() {
    PERF_LEVEL=(); PERF_TITLE=(); PERF_FIX_TEXT=(); PERF_FIX_FN=(); PERF_FIX_ARG=(); PERF_HOW=(); PERF_UNDO=()
    PERF_TIER=(); PERF_IMPACT=(); PERF_SPOTLIGHT_STORES=(); PERF_SPOTLIGHT_CODE=(); PERF_SPOTLIGHT_ROWS=()
    _PERF_SPOTLIGHT_AVAIL=false; _PERF_SPOTLIGHT_EXCLUDED=""
    PERF_WARN_TOTAL=0; PERF_AUTO_TOTAL=0; PERF_CONFIRM_TOTAL=0; PERF_NEVER_TOTAL=0
}

perf_collect() {
    _perf_reset_findings
    _PERF_PS="$(ps -Ao pcpu,time,comm 2>/dev/null)" || _PERF_PS=""
    if is_macos; then
        _perf_check_spotlight
        _perf_check_time_machine
        _perf_check_power
        _perf_check_icloud
    elif is_linux; then
        _perf_check_inotify
        _perf_check_swap
        _perf_check_updatedb
    fi
    _perf_check_nofile
    _perf_check_git
    _perf_check_store_volume
    # Measured: numbers even when nothing is wrong.
    if is_macos; then
        _perf_check_daemons
        _perf_check_memory_mac
    elif is_linux; then
        _perf_check_load
        _perf_check_tmp
    fi
    _perf_check_disk_free
    _perf_check_endpoint
    return 0
}

# perf_report [--brief] — print the findings. --brief leaves out what is fine.
# A fix line names its tier: what --fix runs (SAFE), what it asks about only
# at a terminal (CONFIRM), and what is never automated, with the reason.
perf_report() {
    local brief=false i parts
    [[ "${1:-}" == --brief ]] && brief=true
    for i in ${PERF_LEVEL[@]+"${!PERF_LEVEL[@]}"}; do
        case "${PERF_LEVEL[$i]}" in
            ok)   $brief || print_success "${PERF_TITLE[$i]}" ;;
            warn) print_warning "${PERF_TITLE[$i]}" ;;
            note) print_info "${PERF_TITLE[$i]}" ;;
        esac
        if ! $brief && [[ -n "${PERF_HOW[$i]}" ]]; then
            echo "    how: ${PERF_HOW[$i]}"
        fi
        if [[ "${PERF_LEVEL[$i]}" != ok && -n "${PERF_FIX_TEXT[$i]}" ]]; then
            case "${PERF_TIER[$i]}" in
                safe)    echo "    fix (SAFE, --fix does this): ${PERF_FIX_TEXT[$i]}" ;;
                confirm) echo "    fix (CONFIRM, --fix asks at a terminal): ${PERF_FIX_TEXT[$i]}" ;;
                never)   echo "    fix (NEVER automated: ${PERF_IMPACT[$i]:-it is yours to decide}): ${PERF_FIX_TEXT[$i]}" ;;
                *)       echo "    fix: ${PERF_FIX_TEXT[$i]}" ;;
            esac
            [[ -z "${PERF_UNDO[$i]}" ]] || echo "    undo: ${PERF_UNDO[$i]}"
        fi
    done
    if (( PERF_WARN_TOTAL == 0 )); then
        $brief && print_success "Performance: nothing to change"
    else
        parts="$PERF_AUTO_TOTAL SAFE via 'tuidev perf --fix'"
        (( PERF_CONFIRM_TOTAL == 0 )) || parts="$parts, $PERF_CONFIRM_TOTAL CONFIRM (asked at a terminal)"
        (( PERF_NEVER_TOTAL == 0 )) || parts="$parts, $PERF_NEVER_TOTAL by hand"
        print_info "$PERF_WARN_TOTAL to change: $parts. Why: tuidev docs performance"
    fi
    $brief || perf_spotlight_list
    # Sizing the caches takes du over each, too slow for every update, so the
    # report only names the command.
    $brief || print_info "Disk: 'tuidev disk' lists what dev tools and agents left on disk, with the command to reclaim each"
    return 0
}

# perf_spotlight_list — the folders to add to Spotlight's Search Privacy
# list. When the CoreServices API is available, prints a short summary pointing
# to `tuidev perf --fix` and `tuidev spotlight`; otherwise prints the full
# absolute paths ready to paste into System Settings.
perf_spotlight_list() {
    local d n="${#PERF_SPOTLIGHT_STORES[@]}" m="${#PERF_SPOTLIGHT_CODE[@]}"
    (( n + m > 0 )) || return 0
    if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
        if (( n > 0 )); then
            print_info "Spotlight: $n folder(s) ready to exclude via 'tuidev perf --fix' or 'tuidev spotlight pick' (CoreServices Search Privacy API):"
            for d in ${PERF_SPOTLIGHT_STORES[@]+"${PERF_SPOTLIGHT_STORES[@]}"}; do echo "      $d"; done
        fi
        if (( m > 0 )); then
            print_info "Spotlight: optional folders (exclude via 'tuidev spotlight pick' or 'tuidev spotlight add PATH' only if you never search them with Spotlight):"
            for d in "${PERF_SPOTLIGHT_CODE[@]}"; do echo "      $d"; done
        fi
        echo "    Tip: for configurable stores or a worktrees folder, a name ending in .noindex (e.g. ~/worktrees.noindex) skips Spotlight permanently without Search Privacy"
        echo "    Inspect: 'tuidev spotlight' shows your Search Privacy list and indexed counts. Undo: 'tuidev spotlight remove PATH'"
        return 0
    fi
    print_info "Spotlight, by hand ($_PERF_SPOTLIGHT_WHY):"
    echo "    System Settings > Spotlight > Search Privacy > +   then Cmd-Shift-G in the file dialog, paste one path, Enter"
    for d in ${PERF_SPOTLIGHT_STORES[@]+"${PERF_SPOTLIGHT_STORES[@]}"}; do echo "      $d"; done
    if (( m > 0 )); then
        echo "    Only if you never search these with Spotlight (code, app data, toolchains):"
        for d in "${PERF_SPOTLIGHT_CODE[@]}"; do echo "      $d"; done
    fi
    echo "    Tip: for configurable stores or a worktrees folder, a name ending in .noindex (e.g. ~/worktrees.noindex) skips Spotlight permanently without System Settings"
    echo "    Check: 'tuidev perf' counts an excluded folder as 0. Undo: select it in that list, then -"
    return 0
}

# _perf_spotlight_guide — interactive terminal helper for Spotlight's Search
# Privacy list. When CoreServices is available, stores/caches/worktrees were
# already offered in perf_apply, so only optional folders (code, app data,
# toolchains) are walked through with direct `spotlight_add`. Otherwise falls
# back to System Settings + pbcopy / Finder reveal + live mdfind re-check.
_perf_spotlight_guide() {
    [[ "$FIX_MODE" == ask && "$FIX_QUIT" != true ]] || return 0
    local d clean reply="" i=0 total n min="${TUIDEV_PERF_INDEX_MIN:-1000}" paths=()
    if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
        (( ${#PERF_SPOTLIGHT_CODE[@]} > 0 )) || return 0
        total="${#PERF_SPOTLIGHT_CODE[@]}"
        echo ""
        print_info "Spotlight indexes $total optional folder(s) (code, app data, toolchains). Exclude them only if you never search them with Spotlight."
        _perf_yesno "Review optional Spotlight folders one by one (or run 'tuidev spotlight pick' later)?" || return 0
        local out rc qd
        for d in "${PERF_SPOTLIGHT_CODE[@]}"; do
            i=$((i + 1))
            clean="$(agent_handoff_clean "$d")"
            echo "  [$i/$total] $(_perf_tilde "$clean")"
            tuidev_drain_input
            read -r -p "    Exclude from Spotlight? [y=exclude, N=skip, o=System Settings, q=stop] " reply || true
            case "$reply" in
                y|Y|yes|Yes|YES)
                    qd="$(printf '%q' "$d")"
                    out="" rc=0
                    out="$(spotlight_add "$d" 2>&1)" || rc=$?
                    perf_log perf spotlight "tuidev spotlight add $qd" "$rc" - - "tuidev spotlight remove $qd"
                    if (( rc == 0 )); then
                        print_success "Spotlight skips $(_perf_tilde "$d") (verified in Search Privacy)"
                    else
                        print_warning "could not exclude $(_perf_tilde "$d"): $out"
                    fi ;;
                o|O)
                    open "x-apple.systempreferences:com.apple.Spotlight-Settings.extension" 2>/dev/null || true ;;
                q|Q|quit|Quit|QUIT)
                    break ;;
            esac
        done
        return 0
    fi
    paths=(${PERF_SPOTLIGHT_STORES[@]+"${PERF_SPOTLIGHT_STORES[@]}"})
    if (( ${#paths[@]} > 0 )); then
        echo ""
        print_info "Spotlight's Search Privacy list has no command, so those ${#paths[@]} folder(s) must be added in System Settings (the paths are listed above)."
        _perf_yesno "Open System Settings > Spotlight now?" || return 0
        open "x-apple.systempreferences:com.apple.Spotlight-Settings.extension" 2>/dev/null || true
        if (( ${#PERF_SPOTLIGHT_CODE[@]} > 0 )) && _perf_yesno "Also include your ${#PERF_SPOTLIGHT_CODE[@]} code/hotspot folder(s) in the walkthrough?"; then
            paths+=("${PERF_SPOTLIGHT_CODE[@]}")
        fi
    elif (( ${#PERF_SPOTLIGHT_CODE[@]} > 0 )); then
        paths=("${PERF_SPOTLIGHT_CODE[@]}")
        echo ""
        print_info "Spotlight indexes ${#paths[@]} code/hotspot folder(s) (listed above). Exclude them only if you never search code with Spotlight."
        _perf_yesno "Open System Settings > Spotlight now?" || return 0
        open "x-apple.systempreferences:com.apple.Spotlight-Settings.extension" 2>/dev/null || true
    else
        return 0
    fi
    total="${#paths[@]}"
    _perf_yesno "Step through each path (copies to clipboard for Cmd-Shift-G, or 'f' to reveal in Finder)?" || return 0
    local walked=()
    for d in "${paths[@]}"; do
        i=$((i + 1))
        clean="$(agent_handoff_clean "$d")"
        if command_exists pbcopy; then
            printf '%s' "$d" | pbcopy 2>/dev/null || true
            echo "  [$i/$total] Copied to clipboard: $clean"
        else
            echo "  [$i/$total] Path: $clean"
        fi
        walked+=("$d")
        tuidev_drain_input
        read -r -p "    In Search Privacy: click +, Cmd-Shift-G, Cmd-V, Enter. [Enter=next, f=Finder, q=stop] " reply || true
        case "$reply" in
            f|F)
                open -R "$d" 2>/dev/null || true
                tuidev_drain_input
                read -r -p "    Revealed in Finder (drag into Search Privacy). [Enter=next, q=stop] " reply || true
                case "$reply" in q|Q|quit|Quit|QUIT) break ;; esac ;;
            q|Q|quit|Quit|QUIT) break ;;
        esac
    done
    (( ${#walked[@]} > 0 )) || return 0
    print_step "Checking Spotlight index"
    for d in "${walked[@]}"; do
        n="$(_perf_indexed "$d")" || true
        if [[ -z "$n" ]]; then
            print_info "$(_perf_tilde "$d"): could not query Spotlight"
        elif (( n < min )); then
            print_success "$(_perf_tilde "$d"): $n indexed"
        else
            print_info "$(_perf_tilde "$d"): still $n indexed (Spotlight can take a few seconds to clear)"
        fi
    done
    return 0
}

# _perf_with_tier TIER — the findings whose fix has TIER, in order: warnings
# for safe and confirm, warnings and notes for never.
_perf_with_tier() {
    local i
    for i in ${PERF_LEVEL[@]+"${!PERF_LEVEL[@]}"}; do
        [[ "${PERF_TIER[$i]}" == "$1" && -n "${PERF_FIX_TEXT[$i]}" ]] || continue
        case "$1:${PERF_LEVEL[$i]}" in
            safe:warn|confirm:warn) [[ -n "${PERF_FIX_FN[$i]}" ]] && echo "$i" ;;
            never:warn|never:note)  echo "$i" ;;
        esac
    done
    return 0
}

# perf_plan — print every fix --fix would offer (SAFE first, then CONFIRM),
# with what it does and its undo, then what is never automated and why, all
# before any question is asked. Returns 1 when there is nothing to offer.
perf_plan() {
    local i tier n=0 m=0
    for tier in safe confirm; do
        for i in $(_perf_with_tier "$tier"); do
            (( n > 0 )) || print_step "Plan: the fixes --fix offers, each asked separately (default No)"
            n=$((n + 1))
            echo "  $n. [$(fix_label "$tier")] ${PERF_FIX_TEXT[$i]}"
            [[ -z "${PERF_IMPACT[$i]:-}" ]] || echo "     impact: ${PERF_IMPACT[$i]}"
            echo "     undo: ${PERF_UNDO[$i]:-none recorded}"
            [[ "$tier" != confirm ]] || echo "     asks: only at a terminal; --yes never runs it"
        done
    done
    for i in $(_perf_with_tier never); do
        (( m > 0 )) || print_step "Not automated (NEVER): the command or setting is yours to apply"
        m=$((m + 1))
        echo "  - ${PERF_FIX_TEXT[$i]}"
        echo "     why: ${PERF_IMPACT[$i]:-it is yours to decide}"
        [[ -z "${PERF_UNDO[$i]}" ]] || echo "     undo: ${PERF_UNDO[$i]}"
    done
    (( n > 0 ))
}

# perf_findings — the findings as text for an agent (fix_handoff): what was
# found, the fix, its tier and undo. Paths and counts only.
perf_findings() {
    local i d
    echo "From 'tuidev perf'. One finding each: [tier] what was found, then the fix."
    echo "tuidev itself offers the SAFE and CONFIRM ones with: tuidev perf --fix"
    echo ""
    for i in ${PERF_LEVEL[@]+"${!PERF_LEVEL[@]}"}; do
        [[ "${PERF_LEVEL[$i]}" != ok && -n "${PERF_FIX_TEXT[$i]}" ]] || continue
        if [[ -n "${PERF_TIER[$i]}" ]]; then d="$(fix_label "${PERF_TIER[$i]}")"; else d=ADVICE; fi
        echo "- [$d] ${PERF_TITLE[$i]}"
        echo "  fix: ${PERF_FIX_TEXT[$i]}"
        [[ -z "${PERF_UNDO[$i]}" ]] || echo "  undo: ${PERF_UNDO[$i]}"
        [[ "${PERF_TIER[$i]}" != never ]] || echo "  not automated because: ${PERF_IMPACT[$i]:-it is yours to decide}"
    done
    if [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]]; then
        if (( ${#PERF_SPOTLIGHT_CODE[@]} > 0 )); then
            echo ""
            echo "Optional code/hotspot folders Spotlight indexes (exclude with 'tuidev spotlight add PATH' only if you never search them with Spotlight):"
            for d in "${PERF_SPOTLIGHT_CODE[@]}"; do echo "  $(_perf_tilde "$d")"; done
        fi
    else
        if (( ${#PERF_SPOTLIGHT_STORES[@]} > 0 )); then
            echo ""
            echo "Folders to add to System Settings > Spotlight > Search Privacy (no command exists for that list; walk me through it):"
            for d in "${PERF_SPOTLIGHT_STORES[@]}"; do echo "  $(_perf_tilde "$d")"; done
        fi
        if (( ${#PERF_SPOTLIGHT_CODE[@]} > 0 )); then
            echo ""
            echo "Code/hotspot folders Spotlight indexes (optional for Search Privacy if you never search code with Spotlight):"
            for d in "${PERF_SPOTLIGHT_CODE[@]}"; do echo "  $(_perf_tilde "$d")"; done
        fi
    fi
    return 0
}

# perf_handoff — the opt-in hand-off of the findings to an agent CLI.
perf_handoff() { fix_handoff perf "performance findings" "$(perf_findings)"; }

# _perf_yesno QUESTION — a plain yes or no at the terminal (ask mode only),
# for what is not a fix: opening a Settings pane.
_perf_yesno() {
    [[ "$FIX_MODE" == ask && "$FIX_QUIT" != true ]] || return 1
    local reply=""
    tuidev_drain_input
    read -r -p "  $1 [y/N] " reply || true
    case "$reply" in y|Y|yes|Yes|YES) return 0 ;; esac
    return 1
}

# _perf_measure_again BEFORE COMMAND... — run the checks again and say, for
# each fix that was applied (named by its command), whether it is still
# flagged, and the count of things to change before and after.
_perf_measure_again() {
    local before="$1" cmd i still; shift
    _PERF_AGAIN=1 perf_collect
    print_step "Measured again"
    for cmd in "$@"; do
        still=false
        for i in ${PERF_LEVEL[@]+"${!PERF_LEVEL[@]}"}; do
            [[ "${PERF_LEVEL[$i]}" == warn && "${PERF_FIX_TEXT[$i]}" == "$cmd" ]] && still=true
        done
        if $still; then
            print_warning "still flagged: $cmd"
        else
            print_success "no longer flagged: $cmd"
        fi
    done
    print_info "To change: $before before, $PERF_WARN_TOTAL now (the same checks, run again)"
}

# perf_apply — the fix flow (fix_begin sets the mode first): print the plan,
# then for each SAFE and then each CONFIRM fix ask (or, with --yes, run the
# SAFE ones and skip the rest with a line each), run it, log it with its
# undo, and measure again. Without a terminal and without --yes: the plan and
# the command to run, nothing else.
perf_apply() {
    local i tier rc ans done_n=0 offered=0 left=0 before="$PERF_WARN_TOTAL" applied=() skipped=()
    if ! perf_plan; then
        print_info "Nothing here can be fixed for you: see the fix lines above."
    elif [[ "$FIX_MODE" == plan ]]; then
        print_info "Not a terminal and no --yes: nothing changed. Run 'tuidev perf --fix' in a terminal to be asked, or 'tuidev perf --fix --yes' for the SAFE fixes alone."
        return 0
    elif [[ "$FIX_MODE" == report ]]; then
        return 0
    else
        for tier in safe confirm; do
            for i in $(_perf_with_tier "$tier"); do
                offered=$((offered + 1))
                if [[ "$FIX_QUIT" == true ]]; then
                    skipped+=("${PERF_FIX_TEXT[$i]}: you quit"); left=$((left + 1)); continue
                fi
                if ! fix_allows "$tier"; then
                    print_info "skipped ($(fix_label "$tier")): ${PERF_FIX_TEXT[$i]}: $(fix_skip_hint 'tuidev perf --fix')"
                    left=$((left + 1)); continue
                fi
                if [[ "$FIX_MODE" == ask ]]; then
                    echo -e "  ${BOLD}[$(fix_label "$tier")]${NC} ${PERF_TITLE[$i]}"
                    echo "    Does:   ${PERF_FIX_TEXT[$i]}"
                    [[ -z "${PERF_IMPACT[$i]:-}" ]] || echo "    Impact: ${PERF_IMPACT[$i]}"
                    echo "    Undo:   ${PERF_UNDO[$i]:-none recorded}"
                fi
                ans=0; fix_ask "$tier" "Apply it?" || ans=$?
                if (( ans == 2 )); then skipped+=("${PERF_FIX_TEXT[$i]}: you quit"); left=$((left + 1)); continue; fi
                if (( ans != 0 )); then skipped+=("${PERF_FIX_TEXT[$i]}: you said no"); left=$((left + 1)); continue; fi
                rc=0
                "${PERF_FIX_FN[$i]}" "${PERF_FIX_ARG[$i]}" || rc=$?
                perf_log perf "${PERF_FIX_FN[$i]#_perf_fix_}" "${PERF_FIX_TEXT[$i]}" "$rc" - - "${PERF_UNDO[$i]}"
                if (( rc != 0 )); then
                    print_warning "could not apply (exit $rc): ${PERF_FIX_TEXT[$i]}"
                    left=$((left + 1)); continue
                fi
                done_n=$((done_n + 1))
                applied+=("${PERF_FIX_TEXT[$i]}")
            done
        done
        for i in ${skipped[@]+"${skipped[@]}"}; do print_info "skipped: $i"; done
        if [[ "$FIX_MODE" == dry ]]; then
            print_info "Dry run: nothing changed."
            return 0
        fi
        if (( done_n == 0 )); then
            print_info "Nothing applied."
        else
            print_success "$done_n of $offered applied; each is in $(_perf_tilde "$TUIDEV_STATE_DIR/disk.log") with its undo"
            _perf_measure_again "$before" "${applied[@]}"
        fi
    fi
    [[ "$FIX_MODE" != dry ]] || return 0
    if is_macos && (( ${#PERF_SPOTLIGHT_STORES[@]} + ${#PERF_SPOTLIGHT_CODE[@]} > 0 )) && [[ -t 0 ]] \
        && { [[ "$_PERF_SPOTLIGHT_AVAIL" == true ]] || command_exists open; }; then
        _perf_spotlight_guide
    fi
    fix_offer_handoff "$(( left + PERF_NEVER_TOTAL ))" perf_findings perf "performance findings"
    return 0
}
