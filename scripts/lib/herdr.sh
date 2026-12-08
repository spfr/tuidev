#!/bin/bash
# scripts/lib/herdr.sh - Herdr as a direct install: which kind of install a
# machine has, the release binary, and live upgrades with `--handoff`.
#
# Source after ui.sh. Idempotent; safe to source multiple times.
#
#   . "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
#   . "$(dirname "${BASH_SOURCE[0]}")/herdr.sh"
#
# Herdr updates itself (`herdr update`, and `--handoff` to move a running
# server's panes onto the new binary) only when its binary isn't managed by a
# package manager: it refuses when the binary, or what it links to, sits in a
# Homebrew keg (…/Cellar/herdr/VERSION/bin/herdr), a mise install or the Nix
# store. So tuidev installs the release binary where Herdr's own installer
# puts it, ${HERDR_INSTALL_DIR:-~/.local/bin}/herdr, checked against the
# sha256 the release lists (release.sh).
#
# A handoff starts the new server as a detached process and then the old one
# exits. A supervisor that watches the old process reacts to that exit:
# launchd's KeepAlive starts `herdr server` again (it fails, "already
# running", every 10 s), and a systemd unit with the default KillMode stops
# every process left in it, the new server and the panes included. (With
# KillMode=process systemd keeps the panes but loses the server: it runs on,
# unsupervised, in the cgroup of a unit systemd thinks has stopped.) So
# `herdr update --handoff` runs only when no such supervisor runs the server
# (herdr_handoff_blocker). A systemd user unit hands its server over itself,
# through its own reload (herdr_systemd_update).
#
# Exposes:
#   herdr_direct_path        where the release binary lives
#   herdr_asset [OS] [ARCH]  its release asset (herdr-macos-aarch64, …)
#   herdr_install_kind       direct | brew | other | none
#   herdr_brew_installed     Homebrew still has the herdr formula
#   herdr_ensure_direct      install the release binary unless a herdr is in place
#   herdr_install_direct     download and install it (TUIDEV_HERDR_VERSION pins one);
#                            on failure HERDR_INSTALL_ERROR says why, in one line
#                            (with RELEASE_QUIET set, for a caller that prints
#                            it, it is not also printed as a warning)
#   herdr_server_pids        running `herdr server` processes
#   herdr_server_on_brew     a running server uses Homebrew's binary (or can't tell)
#   herdr_server_uses P      a running server uses binary P (or can't tell)
#   herdr_handoff_blocker P  why `herdr update --handoff` of server P is unsafe (status 0), or status 1
#   herdr_handoff_safe       `herdr update --handoff` may run from here now (else REPLY says why)
#   herdr_systemd_units      the running systemd user units that run a herdr server
#   herdr_systemd_update U   the release binary, then a reload of each unit that hands over
#   herdr_self_update        either of: herdr update (--handoff while a server runs), or the above
#   herdr_verify_update B S  after another run of Herdr's updater: B, if no longer sha256 S, attested
#   herdr_stale_server_note  after an update: a server still on the old binary, and what moves it
#   herdr_refresh_manifests H  a running server fetches its agent manifests now
#   herdr_service_files      the user's LaunchAgents / systemd units that run herdr server
#   herdr_service_note F     what to change in one of them
#   herdr_path_note          when PATH doesn't find the release binary first, or at all
#   herdr_path_fix           the one line that puts the release binary's directory first on PATH
#   herdr_path_by_zshrc      that directory is the one tuidev's ~/.zshrc block puts on PATH
#   herdr_cutover_hint       when to `brew uninstall herdr`
#   herdr_switch_to_direct   Homebrew's herdr -> the release binary, then what is left by hand
#   herdr_has_own_sidebar F  F sets the sidebar's space or agent rows outside tuidev's block
#   herdr_detection_sync H SRC   tuidev's agent detection overrides, against Herdr's remote manifests
#   herdr_detection_fixtures …   how the running server reads a set of screen captures
#   herdr_detection_remove_all H the overrides tuidev wrote (uninstall)
#   herdr_detection_stale        overrides built against a remote manifest since replaced
#   herdr_detection_missing SRC  rules not yet put in, with the remote fetched

if [[ -n "${_TUIDEV_HERDR_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_HERDR_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
# shellcheck source=./manifest.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/manifest.sh"
# shellcheck source=./release.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/release.sh"

HERDR_REPO="herdrdev/herdr"
# What a systemd unit needs before its server can be upgraded live.
HERDR_RELOAD_HINT="for live upgrades give the unit an ExecReload that runs a herdr-handoff wrapper, which hands the panes to a new server and reports it with systemd-notify MAINPID= (NotifyAccess=exec), see docs/agent-workflows.md (Herdr, practice 5)"
: "${_HERDR_PROC:=/proc}"   # tests point it at a fixture
# shellcheck disable=SC2034  # read by the herdr pack
HERDR_INSTALLED_NOW=false   # set by herdr_install_direct
# shellcheck disable=SC2034  # read by the herdr pack
HERDR_INSTALL_ERROR=""      # why herdr_install_direct failed, one line

# The one phrase for where `tuidev install --pack herdr` must run: linking
# the tuidev.link plugin closes its own popups, the one it runs from included.
# shellcheck disable=SC2034  # read by the herdr pack and the health check
HERDR_RUN_FROM="from a normal pane, not a tuidev popup (prefix+a, prefix+u)"

herdr_direct_path() { printf '%s/herdr\n' "${HERDR_INSTALL_DIR:-$HOME/.local/bin}"; }

# An Apple silicon Mac reports x86_64 to a shell under Rosetta; the native
# build is the one to install there.
# shellcheck disable=SC2120 # OS and ARCH are optional; only the tests pass them
herdr_asset() {
    local os="${1:-$(uname -s)}" arch="${2:-}"
    if [[ -z "$arch" ]]; then
        arch="$(uname -m)"
        [[ "$os" == Darwin && "$arch" == x86_64 && "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]] && arch=arm64
    fi
    case "$os" in Darwin) os=macos ;; Linux) os=linux ;; *) return 1 ;; esac
    case "$arch" in x86_64|amd64) arch=x86_64 ;; arm64|aarch64) arch=aarch64 ;; *) return 1 ;; esac
    printf 'herdr-%s-%s\n' "$os" "$arch"
}

# Follow symlinks without readlink -f (bash 3.2, older BSD readlink).
_herdr_resolve() {
    local p="$1" link n=0
    while [[ -L "$p" && $n -lt 16 ]]; do
        link="$(readlink "$p")"
        case "$link" in /*) p="$link" ;; *) p="$(dirname "$p")/$link" ;; esac
        n=$((n + 1))
    done
    printf '%s\n' "$p"
}

# Herdr's own test: the path, or what it resolves to, is in a keg. The bin
# links survive in a service file after `brew uninstall`, so name them too.
herdr_is_brew_binary() {
    case "$1" in
        */Cellar/herdr/*/bin/herdr|/opt/homebrew/bin/herdr|/home/linuxbrew/.linuxbrew/bin/herdr) return 0 ;;
    esac
    case "$(_herdr_resolve "$1")" in */Cellar/herdr/*/bin/herdr) return 0 ;; esac
    return 1
}

# direct: the release binary at herdr_direct_path. brew: that path, or the
# herdr on PATH, is Homebrew's. other: a herdr installed some other way (mise,
# Nix, a link elsewhere). none: no herdr.
herdr_install_kind() {
    local p found
    p="$(herdr_direct_path)"
    if [[ -e "$p" || -L "$p" ]]; then
        if herdr_is_brew_binary "$p"; then echo brew
        elif [[ -L "$p" || ! -f "$p" ]]; then echo other
        else echo direct
        fi
        return 0
    fi
    found="$(command -v herdr 2>/dev/null)" || found=""
    if [[ -z "$found" ]]; then echo none
    elif herdr_is_brew_binary "$found"; then echo brew
    else echo other
    fi
}

herdr_brew_installed() {
    local prefix="${HOMEBREW_PREFIX:-}"
    if [[ -z "$prefix" ]] && command_exists brew; then
        prefix="$(brew --prefix 2>/dev/null)" || prefix=""
    fi
    [[ -n "$prefix" && -d "$prefix/Cellar/herdr" ]]
}

herdr_install_direct() {
    local dest asset tag="${TUIDEV_HERDR_VERSION:-latest}"
    dest="$(herdr_direct_path)"
    HERDR_INSTALL_ERROR=""
    if ! asset="$(herdr_asset)"; then
        HERDR_INSTALL_ERROR="herdr publishes no release binary for $(uname -s) $(uname -m)"
        [[ -n "${RELEASE_QUIET:-}" ]] || print_warning "$HERDR_INSTALL_ERROR"
        return 1
    fi
    case "$tag" in latest|v*) ;; *) tag="v$tag" ;; esac
    if ! release_install "$HERDR_REPO" "$tag" "$asset" "$dest"; then
        HERDR_INSTALL_ERROR="${RELEASE_ERROR:-the download of $asset failed}"
        return 1
    fi
    # A configs-only run downloaded nothing: nothing to record.
    if [[ "${RELEASE_SKIPPED:-}" == true ]]; then
        HERDR_INSTALL_ERROR="not downloaded by a configs-only run (tuidev check --fix)"
        return 1
    fi
    # shellcheck disable=SC2034  # read by the herdr pack
    HERDR_INSTALLED_NOW=true
    # A `tool`, not a `file`: uninstall removes it only when asked, and never
    # while a server runs from it.
    tuidev_manifest_record tool "$dest"
    [[ "$DRY_RUN" == true ]] || print_success "herdr ${RELEASE_TAG:-} installed to $dest (sha256 checked)"
}

# Status 0 when a herdr is in place afterwards (the release binary, or one
# installed another way, which is left alone), 1 when none could be.
herdr_ensure_direct() {
    local dest kind
    dest="$(herdr_direct_path)"
    kind="$(herdr_install_kind)"
    case "$kind" in
        direct)
            print_info "herdr: release binary at $dest (herdr update keeps it current)"
            return 0 ;;
        other)
            print_info "herdr: $(command -v herdr 2>/dev/null || echo "$dest") is installed another way; left alone"
            return 0 ;;
        brew)
            print_step "herdr: installing the release binary to $dest, in place of Homebrew's" ;;
        none)
            print_step "herdr: installing the release binary to $dest" ;;
    esac
    herdr_install_direct
}

# _herdr_timeout SECS CMD... — CMD, given up after SECS seconds (status 124,
# as timeout's). Older macOS has neither timeout nor gtimeout: a background
# watchdog (sleep, then kill) stands in, so a wedged herdr server can't hang
# the sampler, or an update that holds the lock. Its stdin is /dev/null.
_herdr_timeout() {
    local secs="$1" pid wd rc=0 fired
    shift
    if command_exists timeout; then timeout "$secs" "$@"; return; fi
    if command_exists gtimeout; then gtimeout "$secs" "$@"; return; fi
    # A name only the watchdog creates, and only when it fires.
    fired="${TMPDIR:-/tmp}/tuidev-timeout.$$.$RANDOM"
    rm -f "$fired"
    "$@" < /dev/null &
    pid=$!
    (
        sleep "$secs" &
        sp=$!
        trap 'kill "$sp" 2>/dev/null; exit 0' TERM
        wait "$sp" 2>/dev/null
        : > "$fired"
        # Its children first (a wrapper script's sleep would hold a pipe open).
        pkill -TERM -P "$pid" 2>/dev/null || true
        kill -TERM "$pid" 2>/dev/null
    ) >/dev/null 2>&1 &
    wd=$!
    wait "$pid" 2>/dev/null || rc=$?
    kill -TERM "$wd" 2>/dev/null || true
    wait "$wd" 2>/dev/null || true
    if [[ -e "$fired" ]]; then rm -f "$fired"; rc=124; fi
    return "$rc"
}

# `herdr server`, a named session's (`herdr --session NAME server`, the flag
# goes anywhere), and the replacement a handoff starts (`… server
# --handoff-import`); not short-lived `herdr server stop` and friends.
# Status 1 when the process list can't be read.
herdr_server_pids() {
    local table
    table="$(ps -A -o pid= -o args= 2>/dev/null)" || return 1
    printf '%s\n' "$table" | awk '{
        n = split($2, p, "/")
        if (p[n] != "herdr") next
        k = 0
        for (i = 3; i <= NF; i++) {
            if ($i == "--session") { i++; continue }
            if ($i ~ /^--session=/) continue
            w[++k] = $i
        }
        if (k >= 1 && w[1] == "server" && (k == 1 || w[2] == "--handoff-import")) print $1
    }'
}

_herdr_server_exe() {
    if [[ -e "$_HERDR_PROC/$1/exe" ]]; then
        readlink "$_HERDR_PROC/$1/exe" 2>/dev/null | sed 's/ (deleted)$//'
    elif command_exists lsof; then
        lsof -a -p "$1" -d txt -Fn 2>/dev/null | awk '/^n/ { print substr($0, 2); exit }'
    fi
}

herdr_server_on_brew() {
    local pids pid exe
    pids="$(herdr_server_pids)" || return 0
    for pid in $pids; do
        exe="$(_herdr_server_exe "$pid")"
        [[ -z "$exe" ]] && return 0
        herdr_is_brew_binary "$exe" && return 0
    done
    return 1
}

herdr_server_uses() {
    local want pids pid exe
    want="$(_herdr_resolve "$1")"
    pids="$(herdr_server_pids)" || return 0
    for pid in $pids; do
        exe="$(_herdr_server_exe "$pid")"
        [[ -z "$exe" || "$exe" == "$1" || "$exe" == "$want" ]] && return 0
    done
    return 1
}

# _herdr_launchd_safe PLIST — succeeds when a LaunchAgent leaves a handoff
# alone: AbandonProcessGroup true (launchd doesn't kill the new server, left
# in the job's group), and KeepAlive missing, false, or a dictionary whose
# SuccessfulExit is false (the old server exits cleanly; any other
# dictionary, or true, restarts it). raw prints a dictionary's keys, so a
# dictionary is told by its SuccessfulExit alone; a KeepAlive raw can't read
# at all (an older plutil) is not safe.
_herdr_launchd_safe() {
    local f="$1" keep
    [[ -f "$f" && "$(plutil -extract AbandonProcessGroup raw -o - "$f" 2>/dev/null)" == true ]] || return 1
    plutil -extract KeepAlive xml1 -o - "$f" >/dev/null 2>&1 || return 0
    keep="$(plutil -extract KeepAlive raw -o - "$f" 2>/dev/null)" || return 1
    [[ "$keep" == false ]] && return 0
    [[ "$keep" != true && "$(plutil -extract KeepAlive.SuccessfulExit raw -o - "$f" 2>/dev/null)" == false ]]
}

herdr_handoff_blocker() {
    local pid="$1" label plist unit
    if is_macos; then
        label="$(launchctl list 2>/dev/null | awk -v p="$pid" '$1 == p { print $3; exit }')"
        [[ -n "$label" ]] || return 1
        plist="$HOME/Library/LaunchAgents/$label.plist"
        _herdr_launchd_safe "$plist" && return 1
        echo "the server is launchd job $label, which restarts it once the old server exits; in ${plist/#"$HOME"/\~} set KeepAlive to {SuccessfulExit: false} and AbandonProcessGroup to true (launchd reads it at your next login)"
        return 0
    fi
    # Every systemd unit blocks: whatever its KillMode, systemd keeps
    # watching the old server, which exits.
    unit="$(_herdr_server_unit "$pid")"
    [[ -n "$unit" ]] || return 1
    if [[ "$(_herdr_unit_reload "$unit")" == handoff ]]; then
        echo "the server is systemd unit $unit, which hands it over itself: systemctl --user reload $unit (tuidev update --packages runs it)"
    else
        echo "the server is systemd unit $unit, which would stop the new server and its panes once the old one exits (or, with KillMode=process, lose track of it); $HERDR_RELOAD_HINT"
    fi
    return 0
}

# herdr_handoff_safe — may `herdr update --handoff` run now, from here?
# Status 0 for the release binary, run outside a Herdr pane (herdr update
# refuses inside one), with no running server a supervisor would restart or
# stop (herdr_handoff_blocker) and no systemd unit running one (its own
# reload hands over). Else status 1, and REPLY says why and what instead.
herdr_handoff_safe() {
    local pid why units
    REPLY=""
    if [[ "$(herdr_install_kind)" != direct ]]; then
        REPLY="this herdr is not the release binary, which alone hands a server over (tuidev update --packages switches it)"
        return 1
    fi
    if [[ "${HERDR_ENV:-}" == 1 ]]; then
        REPLY="this shell runs inside a Herdr pane, where herdr update refuses: detach (Ctrl+b q), then run herdr update --handoff (or tuidev check --fix) from a plain shell"
        return 1
    fi
    for pid in $(herdr_server_pids); do
        if why="$(herdr_handoff_blocker "$pid")"; then REPLY="$why"; return 1; fi
    done
    units="$(herdr_systemd_units)"
    if [[ -n "$units" ]]; then
        REPLY="systemd runs the server ($(printf '%s\n' "$units" | paste -sd ' ' -)), and its unit's reload hands it over: tuidev update --packages runs it"
        return 1
    fi
    return 0
}

# The systemd unit a server runs in, read from its cgroup; empty when it runs
# in a login session (session-N.scope) or /proc can't say.
_herdr_server_unit() {
    awk -F/ '$NF ~ /\.service$/ && $NF !~ /^user@/ { print $NF; exit }' "$_HERDR_PROC/$1/cgroup" 2>/dev/null || true
}

# _herdr_unit_reload UNIT — handoff: its ExecReload runs a program named
# herdr-handoff, and NotifyAccess=exec or all lets that wrapper's
# systemd-notify (run by the reload itself) name the new server as the unit's
# main process (with main or none systemd ignores the message, keeps watching
# the old server, and stops the new one with it). nonotify: that wrapper
# without NotifyAccess=exec or all. none: no such reload. The
# program's name is the contract: a reload can't otherwise be told to hand
# over (an ExecReload that sends a signal looks just the same).
_herdr_unit_reload() {
    local reload notify re='(^|[/[:space:]=])herdr-handoff([[:space:];]|$)'
    reload="$(systemctl --user show -p ExecReload --value "$1" 2>/dev/null)" || reload=""
    if ! [[ "$reload" =~ $re ]]; then echo none; return 0; fi
    notify="$(systemctl --user show -p NotifyAccess --value "$1" 2>/dev/null)" || notify=""
    case "$notify" in exec|all) echo handoff ;; *) echo nonotify ;; esac
}

# herdr.service and herdr-session@NAME.service, plus any other unit a running
# server's cgroup names; one per line. Nothing on macOS or without systemctl.
herdr_systemd_units() {
    local pid
    is_macos && return 0
    command_exists systemctl || return 0
    {
        systemctl --user list-units --plain --no-legend --state=running \
            herdr.service 'herdr-session@*.service' 2>/dev/null | awk '{ print $1 }'
        for pid in $(herdr_server_pids); do _herdr_server_unit "$pid"; done
    } | awk 'NF && !seen[$0]++'
}

# _herdr_unit_stale UNIT — its main process runs a binary that has since been
# replaced (/proc shows it "(deleted)"): an earlier install whose reload
# failed or was skipped. Status 1 otherwise, or when /proc can't say.
_herdr_unit_stale() {
    local pid exe
    pid="$(systemctl --user show -p MainPID --value "$1" 2>/dev/null)" || return 1
    [[ "$pid" =~ ^[0-9]+$ && "$pid" != 0 ]] || return 1
    exe="$(readlink "$_HERDR_PROC/$pid/exe" 2>/dev/null)" || return 1
    [[ "$exe" == *" (deleted)" ]]
}

# The release binary is put in place by tuidev's own verified download
# (release.sh: one rename, so each running server keeps the inode it runs)
# when it isn't the release asked for, never by `herdr update`, which, with
# stdin closed, installs nothing a running server would need a restart for.
# Then each unit whose server runs an older binary is reloaded, if its reload
# hands over (status 0 of systemctl: systemd follows the new server; anything
# else: the old server runs on, panes and all). The other units keep the old
# binary until their next start. Never runs `herdr update --handoff`.
herdr_systemd_update() {
    local units="$1" bin cur tag json unit kind rc installed=false
    bin="$(herdr_direct_path)"
    if [[ "$DRY_RUN" == true ]]; then
        herdr_install_direct
        for unit in $units; do
            case "$(_herdr_unit_reload "$unit")" in
                handoff) echo -e "${YELLOW}[DRY RUN]${NC} systemctl --user reload $unit (if its server runs an older binary)" ;;
                *) print_info "herdr: $unit would not be reloaded (no herdr-handoff ExecReload with NotifyAccess=exec or all); it keeps the old binary until its next start" ;;
            esac
        done
        return 0
    fi
    if ! command_exists curl || ! command_exists jq; then
        print_warning "herdr: installing a release needs curl and jq; nothing installed or reloaded"
        return 0
    fi
    cur="$("$bin" --version 2>/dev/null | awk '{ print $2 }')" || cur=""
    tag="${TUIDEV_HERDR_VERSION:-latest}"
    case "$tag" in latest|v*) ;; *) tag="v$tag" ;; esac
    if [[ "$tag" == latest ]]; then
        json="$(release_json "$HERDR_REPO" latest 2>/dev/null)" || json=""
        tag="$(printf '%s' "$json" | jq -r '.tag_name // empty' 2>/dev/null)" || tag=""
        if [[ -z "$tag" ]]; then
            print_warning "herdr: could not read the latest release from the GitHub API; nothing installed or reloaded"
            return 0
        fi
    fi
    if [[ -n "$cur" && "v$cur" == "$tag" ]]; then
        print_info "herdr $cur is the release asked for"
    else
        print_step "herdr: installing $tag to $bin (no handoff: systemd units hand over through their reload)"
        if ! TUIDEV_HERDR_VERSION="$tag" herdr_install_direct; then
            print_warning "herdr: $tag not installed; nothing reloaded (tuidev update --packages tries again)"
            return 0
        fi
        installed=true
    fi
    for unit in $units; do
        [[ "$installed" == true ]] || _herdr_unit_stale "$unit" || continue
        kind="$(_herdr_unit_reload "$unit")"
        case "$kind" in
            handoff)
                print_step "herdr: handing $unit over to the new binary (systemctl --user reload $unit)"
                rc=0
                _herdr_timeout 300 systemctl --user reload "$unit" < /dev/null || rc=$?
                if [[ $rc -eq 0 ]]; then
                    print_success "herdr: $unit handed over; systemd follows the new server"
                else
                    print_warning "herdr: systemctl --user reload $unit failed (status $rc); its old server keeps running with its panes. Details: journalctl --user -u $unit -n 50 --no-pager"
                fi ;;
            nonotify)
                print_warning "herdr: $unit reloads through herdr-handoff, but without NotifyAccess=exec (or all) systemd can't follow the new server; not reloaded. Add NotifyAccess=exec to it, then systemctl --user daemon-reload" ;;
            *)
                print_info "herdr: $unit keeps the old binary until its next start (a restart stops its panes); $HERDR_RELOAD_HINT" ;;
        esac
    done
    return 0
}

# Never stops a server. With stdin not a terminal, herdr (src/update.rs)
# answers every "stop the old server?" prompt no: a plain update that would
# need a server restart installs nothing and says so; a handoff the old
# server can't take ends with an error, and a failed one keeps the old
# server and prints its stop command.
# A server a systemd user unit runs takes herdr_systemd_update instead, and
# then no server is handed over by `herdr update --handoff`, which would take
# every running session, the units' included.
herdr_self_update() {
    local bin pid why handoff=false args units
    bin="$(herdr_direct_path)"
    units="$(herdr_systemd_units)"
    if [[ "${HERDR_ENV:-}" == 1 ]]; then
        if [[ -n "$units" ]]; then
            print_warning "herdr: not upgraded from inside a Herdr pane: detach (Ctrl+b q), then run tuidev update --packages from a plain shell (it reloads the systemd units)"
        else
            print_warning "herdr update refuses to run inside a Herdr pane: detach (Ctrl+b q), then run herdr update --handoff from a plain shell"
        fi
        return 0
    fi
    if [[ -n "$units" ]]; then
        herdr_systemd_update "$units"
        for pid in $(herdr_server_pids); do
            [[ -z "$(_herdr_server_unit "$pid")" ]] || continue
            print_info "herdr: server $pid runs outside systemd; it picks up the new binary at its next start (herdr update --handoff would hand the units' servers over too)"
        done
        return 0
    fi
    for pid in $(herdr_server_pids); do
        handoff=true
        if why="$(herdr_handoff_blocker "$pid")"; then
            print_warning "herdr: no live handoff, because $why. Running plain herdr update, which never stops the server: a release the server can keep using is installed (it moves over at its next start), one that needs a restart is not."
            handoff=false
            break
        fi
    done
    args=(update)
    [[ "$handoff" == true ]] && args+=(--handoff)
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${YELLOW}[DRY RUN]${NC} $bin ${args[*]} < /dev/null"
        return 0
    fi
    _herdr_timeout 600 "$bin" "${args[@]}" < /dev/null \
        || print_warning "herdr ${args[*]} did not finish cleanly (continuing; its output says what is left)"
    # Herdr's own updater picks the file: check what it installed afterwards.
    release_attest "$HERDR_REPO" "$bin" "$(file_sha256 "$bin")" herdr \
        || print_warning "the updated $bin did not verify; reinstall it with: tuidev install --pack herdr"
    return 0
}

# herdr_verify_update BIN SHA256 — after Herdr's own updater ran outside
# herdr_self_update (tuidev check --fix's `herdr update --handoff`): when BIN
# is no longer the file SHA256 says, the release it installed is checked as
# herdr_self_update checks it. Status 1 when that check refuses it.
herdr_verify_update() {
    local bin="$1" now
    now="$(file_sha256 "$bin" 2>/dev/null)" || now=""
    [[ -n "$now" && "$now" != "$2" ]] || return 0
    release_attest "$HERDR_REPO" "$bin" "$now" herdr && return 0
    print_warning "the updated $bin did not verify; reinstall it with: tuidev install --pack herdr"
    return 1
}

# herdr_stale_server_note — after an update: a running server still on the
# binary it started with (herdr status: server_binary_stale), and exactly
# what moves it to the new one, or why nothing can from here. Never touches
# the server.
herdr_stale_server_note() {
    local status
    [[ "$DRY_RUN" != true ]] || return 0
    status="$(_herdr_timeout 10 "$(herdr_direct_path)" status < /dev/null 2>/dev/null)" || status=""
    [[ "$status" == *"server_binary_stale: yes"* ]] || return 0
    if herdr_handoff_safe; then
        print_warning "herdr: the running server still uses the old binary. To move it live, panes and all, run: herdr update --handoff (tuidev check --fix runs it too)"
    else
        print_warning "herdr: the running server still uses the old binary, and no handoff runs from here: $REPLY. Otherwise it moves to the new binary when it next starts."
    fi
}

# herdr_refresh_manifests — a running server fetches Herdr's agent manifests
# now (herdr server update-agent-manifests), as it would on its own schedule:
# after an update, so tuidev's detection overrides follow the new ones at
# once. Quiet; status 1 when no server answered.
herdr_refresh_manifests() {
    [[ "$DRY_RUN" != true && -n "$(herdr_server_pids 2>/dev/null)" ]] || return 1
    _herdr_timeout 30 "$1" server update-agent-manifests < /dev/null >/dev/null 2>&1
}

herdr_service_files() {
    local f
    for f in "$HOME"/Library/LaunchAgents/*.plist "${XDG_CONFIG_HOME:-$HOME/.config}"/systemd/user/*.service; do
        [[ -f "$f" ]] || continue
        grep -qE 'herdr( |</string>|$)' "$f" 2>/dev/null && grep -q 'server' "$f" 2>/dev/null && printf '%s\n' "$f"
    done
    return 0
}

# Prints what to change; never edits the file (it is the user's, not tuidev's).
herdr_service_note() {
    local f="$1" short tok brew="" direct
    short="${f/#"$HOME"/\~}"
    direct="$(herdr_direct_path)"
    while IFS= read -r tok; do
        herdr_is_brew_binary "$tok" && brew="$tok"
    done < <(grep -oE '/[^[:space:]<>"'"'"']*/herdr' "$f" 2>/dev/null | sort -u)
    if [[ -n "$brew" ]]; then
        print_warning "$short runs Homebrew's $brew: change it to $direct (it takes effect at the service's next start)"
        print_todo "Point $short at $direct instead of Homebrew's herdr"
    elif grep -qE '(exec |>)herdr( |<)' "$f" 2>/dev/null; then
        print_info "$short finds herdr on its login shell's PATH; to pin the release binary: exec \"$direct\" server"
    fi
    case "$f" in
        *.plist)
            _herdr_launchd_safe "$f" \
                || print_info "$short: before a live handoff, set KeepAlive to {SuccessfulExit: false} and AbandonProcessGroup to true, or launchd restarts the old server's job once it exits" ;;
        *.service)
            cat "$f" "$f.d"/*.conf 2>/dev/null | grep -qE '^ExecReload=.*herdr-handoff' \
                || print_info "$short: never herdr update --handoff its server; $HERDR_RELOAD_HINT" ;;
    esac
    return 0
}

herdr_path_fix() { tuidev_path_cmd "$(dirname "$(herdr_direct_path)")"; }

herdr_path_by_zshrc() {
    [[ "$(dirname "$(herdr_direct_path)")" == "$HOME/.local/bin" ]] && tuidev_zshrc_adds_local_bin
}

herdr_path_note() {
    local dir found direct
    direct="$(herdr_direct_path)"
    dir="$(dirname "$direct")"
    found="$(command -v herdr 2>/dev/null)" || found=""
    [[ "$found" == "$direct" ]] && return 0
    if [[ -z "$found" ]]; then
        [[ -x "$direct" ]] || return 0
        # A HERDR_INSTALL_DIR of your own is not what tuidev's block adds.
        if herdr_path_by_zshrc; then
            print_info "herdr is at $direct; $dir is not on this shell's PATH yet, and tuidev's ~/.zshrc block puts it there: open a new terminal"
            return 0
        fi
        print_info "herdr is at $direct, but $dir is not on this PATH; add this line to your shell's startup file: $(herdr_path_fix)"
        print_todo "Put $dir on your PATH, so a shell finds herdr: add this line to your shell's startup file: $(herdr_path_fix)"
        return 0
    fi
    print_info "herdr on this PATH is $found; put $dir first (the tuidev .zshrc does: path=(\"\$HOME/.local/bin\" \$path))"
    print_todo "Put $dir first on your PATH, so herdr is the release binary and not $found"
}

herdr_cutover_hint() {
    herdr_brew_installed || return 0
    print_todo "Once no herdr server runs Homebrew's binary any more: brew uninstall herdr"
    if [[ "$DRY_RUN" == true ]]; then
        print_info "herdr: once no server runs Homebrew's binary any more: brew uninstall herdr"
    elif herdr_server_on_brew; then
        print_info "herdr: a running server still uses Homebrew's binary. It moves to $(herdr_direct_path) at its next start, or live with herdr update --handoff once a newer release is out."
        print_info "  Then remove Homebrew's copy: brew uninstall herdr"
    else
        print_info "herdr: Homebrew's copy is no longer used: brew uninstall herdr"
    fi
}

# Puts the release binary in place of Homebrew's (or of none), then says what
# is left by hand: PATH order, service files that name Homebrew's binary or
# would upset a handoff, `brew uninstall herdr`. Never edits a service file,
# stops a server or uninstalls anything. Status 1 when the release binary
# couldn't be installed; running it again retries.
herdr_switch_to_direct() {
    local unit
    herdr_ensure_direct || return 1
    herdr_path_note
    while IFS= read -r unit; do
        [[ -n "$unit" ]] && herdr_service_note "$unit"
    done < <(herdr_service_files)
    herdr_cutover_hint
}

# herdr_has_own_sidebar FILE — does FILE set the sidebar's space or agent rows
# outside tuidev's tuidev-sidebar block (a [ui.sidebar.spaces] or
# [ui.sidebar.agents] table, or the key under [ui.sidebar] or [ui])? Either
# would make the block a duplicate table, a TOML error.
herdr_has_own_sidebar() {
    [[ -f "$1" ]] || return 1
    awk -v begin="$(tuidev_block_begin tuidev-sidebar)" -v end="$(tuidev_block_end tuidev-sidebar)" '
        $0 == begin { inside = 1; next }
        $0 == end   { inside = 0; next }
        inside      { next }
        { sub(/#.*/, "") }
        /^[[:space:]]*\[[[:space:]]*ui[[:space:]]*\.[[:space:]]*sidebar[[:space:]]*\.[[:space:]]*(spaces|agents)[[:space:]]*\]/ { found = 1 }
        /^[[:space:]]*\[[[:space:]]*ui[[:space:]]*\.[[:space:]]*sidebar[[:space:]]*\.[[:space:]]*(spaces|agents)[[:space:]]*\./ { found = 1 }
        /^[[:space:]]*\[/ { table = $0; gsub(/[[:space:]]/, "", table) }
        table == "[ui.sidebar]" && /^[[:space:]]*(spaces|agents)[[:space:]]*[.=]/ { found = 1 }
        table == "[ui]" && /^[[:space:]]*sidebar[[:space:]]*\.[[:space:]]*(spaces|agents)/ { found = 1 }
        END { exit !found }' "$1"
}

# ---------------------------------------------------------------------------
# Agent detection overrides
# ---------------------------------------------------------------------------
# Herdr reads an agent's screen with a manifest of rules. It fetches them
# (~/.local/state/herdr/agent-detection/remote/AGENT.toml), and a file in
# ~/.config/herdr/agent-detection/AGENT.toml replaces that one whole, for as
# long as it is there. So tuidev's own rules (configs/herdr/agent-detection/
# AGENT.rules.toml) go in as the cached remote manifest plus those rules,
# written again whenever the remote's version changes, and removed while the
# remote alone reads every blocked screen in fixtures/AGENT/ as blocked. Its
# first line marks the file as tuidev's: one without it is the user's, and
# never touched. docs/agent-workflows.md#agent-detection-overrides

HERDR_DETECT_MARK='# tuidev-managed: Herdr agent detection override (tuidev install --pack herdr)'

# Where Herdr reads them: XDG_CONFIG_HOME and XDG_STATE_HOME, as Herdr does.
# One folder for every session, named ones included.
herdr_detection_dir() { printf '%s/herdr/agent-detection\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
herdr_detection_remote_dir() { printf '%s/herdr/agent-detection/remote\n' "${XDG_STATE_HOME:-$HOME/.local/state}"; }
_herdr_detection_covered_file() { printf '%s/herdr-detection/%s.covered\n' "$TUIDEV_STATE_DIR" "$1"; }

# herdr_detection_managed FILE — FILE is an override tuidev wrote.
herdr_detection_managed() {
    [[ -f "$1" ]] || return 1
    local first
    IFS= read -r first < "$1" || [[ -n "$first" ]] || return 1
    [[ "$first" == "$HERDR_DETECT_MARK" ]]
}

# herdr_manifest_version FILE — a manifest's top-level version.
herdr_manifest_version() {
    awk '/^[[:space:]]*\[/ { exit }
        /^[[:space:]]*version[[:space:]]*=[[:space:]]*"/ {
            v = $0; sub(/^[^"]*"/, "", v); sub(/".*/, "", v); print v; exit
        }' "$1" 2>/dev/null
}

# herdr_detection_built_from FILE — the remote version tuidev's override FILE
# was built from (status 1 for a file that is not tuidev's).
herdr_detection_built_from() {
    herdr_detection_managed "$1" || return 1
    awk 'index($0, "# tuidev-remote-version: ") == 1 { print substr($0, 26); exit }' "$1"
}

# herdr_detection_render REMOTE RULES — the override: REMOTE as it is, then
# each rule of RULES whose id REMOTE does not already have. RULES holds one
# rule per paragraph, its comments included; a paragraph with no [[rules]]
# (the file's header) is left out.
herdr_detection_render() {
    local remote="$1" rules="$2" rv
    rv="$(herdr_manifest_version "$remote")"
    printf '%s\n' "$HERDR_DETECT_MARK" \
        "# Herdr's remote manifest $rv, then tuidev's rules (configs/herdr/agent-detection/${rules##*/})." \
        "# tuidev writes this file again when the remote changes and removes it once the" \
        "# remote reads those screens itself. Delete the first line to keep it as yours." \
        "# tuidev-remote-version: $rv" ""
    cat "$remote"
    [[ -z "$(tail -c 1 "$remote")" ]] || echo
    printf '\n# --- tuidev rules ---\n\n'
    awk '
        FNR == 1 { file++ }
        file == 1 {
            if ($0 ~ /^[[:space:]]*\[\[[[:space:]]*rules[[:space:]]*\]\]/) { r = 1; next }
            if ($0 ~ /^[[:space:]]*\[/) { r = 0; next }
            if (r && $0 ~ /^[[:space:]]*id[[:space:]]*=/) { v = $0; sub(/^[^"]*"/, "", v); sub(/".*/, "", v); have[v] = 1 }
            next
        }
        /^[[:space:]]*$/ { flush(); next }
        { para = para $0 "\n" }
        END { flush() }
        function flush(   n, i, lines, id, rule) {
            if (para == "") return
            n = split(para, lines, "\n"); id = ""; rule = 0
            for (i = 1; i <= n; i++) {
                if (lines[i] ~ /^[[:space:]]*\[\[[[:space:]]*rules[[:space:]]*\]\]/) rule = 1
                if (rule && id == "" && lines[i] ~ /^[[:space:]]*id[[:space:]]*=/) { id = lines[i]; sub(/^[^"]*"/, "", id); sub(/".*/, "", id) }
            }
            if (rule && !(id in have)) printf "%s\n", para
            para = ""
        }' "$remote" "$rules"
}

# herdr_detection_fixtures HERDR AGENT DIR all|blocked CONFIG_HOME — how Herdr
# reads each screen capture DIR/*.txt with the overrides in CONFIG_HOME/herdr
# (`agent explain --file` reads the manifests on disk, as XDG_CONFIG_HOME
# points it: no server needed, and the running one is not touched). A
# neg_*.txt must not read as blocked, the others must; `blocked` checks only
# those others. Prints each capture that reads wrong. Status 0 all as
# expected, 1 some not, 2 Herdr could not tell (no jq, no captures, an
# error), 3 Herdr did not use CONFIG_HOME's AGENT override (it rejected it).
herdr_detection_fixtures() {
    local herdr="$1" agent="$2" dir="$3" which="$4" home="$5" f name json state src want n=0 bad=0
    command_exists jq || return 2
    want="$home/herdr/agent-detection/$agent.toml"
    [[ -f "$want" ]] || want=""
    for f in "$dir"/*.txt; do
        [[ -f "$f" ]] || continue
        name="${f##*/}"
        [[ "$which" == all || "$name" != neg_* ]] || continue
        json="$(XDG_CONFIG_HOME="$home" _herdr_timeout 10 "$herdr" agent explain --file "$f" --agent "$agent" --json 2>/dev/null)" || return 2
        state="$(jq -r '.state // empty' <<< "$json" 2>/dev/null)" || return 2
        src="$(jq -r '.manifest_source // empty' <<< "$json" 2>/dev/null)" || src=""
        [[ -n "$state" ]] || return 2
        if [[ -n "$want" ]]; then
            [[ "$src" == "$want" ]] || return 3
        else
            [[ "$src" != "$home/"* ]] || return 3
        fi
        n=$((n + 1))
        case "$name" in
            neg_*) [[ "$state" != blocked ]] || { echo "$name: blocked"; bad=1; } ;;
            *)     [[ "$state" == blocked ]] || { echo "$name: $state"; bad=1; } ;;
        esac
    done
    (( n > 0 )) || return 2
    return "$bad"
}

# herdr_running_sessions HERDR — the name of each session whose server runs
# (`default` included). Status 1 when Herdr can't list them.
herdr_running_sessions() {
    local json
    command_exists jq || return 1
    json="$(_herdr_timeout 10 "$1" session list --json 2>/dev/null)" || return 1
    jq -r '.sessions[]? | select(.running == true) | .name // empty' <<< "$json" 2>/dev/null
}

# Every running server reads the overrides again (no restart): each session
# by name, as `--session` alone picks it (a pane's HERDR_SOCKET_PATH would
# win). A herdr that can't list its sessions reloads the default one. Status
# 1 when none runs or one did not; HERDR_RELOAD_FAILED names those.
_herdr_detection_reload() {
    local herdr="$1" names name rc=0
    HERDR_RELOAD_FAILED=""
    [[ -n "$(herdr_server_pids 2>/dev/null)" ]] || return 1
    if names="$(herdr_running_sessions "$herdr")" && [[ -n "$names" ]]; then
        while IFS= read -r name; do
            [[ -n "$name" ]] || continue
            if ! ( unset HERDR_SOCKET_PATH HERDR_SESSION
                   _herdr_timeout 10 "$herdr" --session "$name" server reload-agent-manifests ) >/dev/null 2>&1; then
                HERDR_RELOAD_FAILED="${HERDR_RELOAD_FAILED:+$HERDR_RELOAD_FAILED }$name"
                rc=1
            fi
        done <<< "$names"
        return "$rc"
    fi
    _herdr_timeout 10 "$herdr" server reload-agent-manifests >/dev/null 2>&1 && return 0
    HERDR_RELOAD_FAILED=default
    return 1
}

# Removes tuidev's override DEST, and its manifest record, then a running
# server goes back to the remote manifest.
_herdr_detection_remove() {
    local herdr="$1" dest="$2"
    run_cmd rm -f "$dest"
    run_cmd tuidev_manifest_drop file "$dest" || true
    [[ "$DRY_RUN" == true ]] || _herdr_detection_reload "$herdr" || true
}

# herdr_detection_sync HERDR SRC — every SRC/AGENT.rules.toml, as above.
# Warns and goes on; never fails the caller.
herdr_detection_sync() {
    local herdr="$1" src="$2" rules agent
    for rules in "$src"/*.rules.toml; do
        [[ -f "$rules" ]] || continue
        agent="${rules##*/}"; agent="${agent%.rules.toml}"
        _herdr_detection_sync_one "$herdr" "$agent" "$rules" "$src/fixtures/$agent" || true
    done
    return 0
}

_herdr_detection_sync_one() {
    local herdr="$1" agent="$2" rules="$3" fixtures="$4"
    local dest remote rv key covered="" covered_file can_ask=false work bad rc=0 before="" after=""
    dest="$(herdr_detection_dir)/$agent.toml"
    remote="$(herdr_detection_remote_dir)/$agent.toml"
    covered_file="$(_herdr_detection_covered_file "$agent")"
    if [[ -e "$dest" ]] && ! herdr_detection_managed "$dest"; then
        print_info "herdr: $dest is your own $agent detection override, so tuidev's $agent rules are not added (move it away to have them)"
        return 0
    fi
    if [[ ! -f "$remote" ]]; then
        [[ -e "$dest" ]] || print_info "herdr: Herdr has not fetched its $agent detection manifest yet (its server does), so tuidev's $agent rules go in on a later install or update"
        return 0
    fi
    rv="$(herdr_manifest_version "$remote")"
    if [[ -z "$rv" ]]; then
        print_warning "herdr: $remote has no version line, so tuidev's $agent detection rules were not added (continuing)"
        return 0
    fi
    # "Covered" is decided for this remote with these rules and captures.
    key="$rv $(cat "$rules" "$fixtures"/*.txt 2>/dev/null | cksum | tr -s ' ' '-')"
    [[ ! -f "$covered_file" ]] || covered="$(cat "$covered_file" 2>/dev/null)"
    if [[ -d "$fixtures" ]] && command_exists jq && "$herdr" --version >/dev/null 2>&1; then
        can_ask=true
    fi
    work="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-herdr-detect.XXXXXX")" || return 0
    mkdir -p "$work/empty" "$work/ours/herdr/agent-detection"

    # Herdr's own manifest reads every blocked capture: no override needed.
    # (Without a herdr to ask, the last answer for this same key stands.)
    # A remote that does not cover them forgets an earlier answer; one Herdr
    # could not read (status 2) changes nothing.
    if [[ "$can_ask" == true ]]; then
        rc=0; herdr_detection_fixtures "$herdr" "$agent" "$fixtures" blocked "$work/empty" >/dev/null || rc=$?
        if [[ $rc -eq 0 ]]; then
            [[ "$DRY_RUN" == true || "$covered" == "$key" ]] || { mkdir -p "${covered_file%/*}" && printf '%s\n' "$key" > "$covered_file"; }
            covered="$key"
        elif [[ $rc -eq 1 ]]; then
            covered=""
            [[ "$DRY_RUN" == true ]] || rm -f "$covered_file"
        fi
    fi
    if [[ "$covered" == "$key" ]]; then
        rm -rf "$work"
        [[ -e "$dest" ]] || return 0
        _herdr_detection_remove "$herdr" "$dest"
        if [[ "$DRY_RUN" == true ]]; then
            print_info "herdr: Herdr's own $agent manifest ($rv) reads every blocked $agent screen tuidev tests, so tuidev's override would be removed"
        else
            print_success "herdr: Herdr's own $agent manifest ($rv) reads every blocked $agent screen tuidev tests, so tuidev's override is removed"
        fi
        return 0
    fi

    herdr_detection_render "$remote" "$rules" > "$work/ours/herdr/agent-detection/$agent.toml"
    # A capture that must not read as blocked and does, with tuidev's rules:
    # they would mark working panes as needing you, so the file is not
    # written (the one there stays). A blocked one still missed is only said.
    if [[ "$can_ask" == true ]]; then
        rc=0; bad="$(herdr_detection_fixtures "$herdr" "$agent" "$fixtures" all "$work/ours")" || rc=$?
        if [[ $rc -eq 1 ]] && grep -q '^neg_' <<< "$bad"; then
            print_warning "herdr: tuidev's $agent rules read a screen that needs no one as blocked, so the override is not updated (continuing): $(printf '%s\n' "$bad" | paste -sd ',' - | sed 's/,/, /g')"
            rm -rf "$work"; return 0
        fi
        case "$rc" in
            1) print_warning "herdr: with tuidev's $agent override, some screens still read wrong (continuing): $(printf '%s\n' "$bad" | paste -sd ',' - | sed 's/,/, /g')" ;;
            3) print_warning "herdr: Herdr does not load tuidev's $agent override (herdr agent explain --file … --agent $agent says why), so it is not installed (continuing)"
               rm -rf "$work"; return 0 ;;
        esac
    fi
    [[ ! -f "$dest" ]] || before="$(cksum < "$dest")"
    print_step "herdr: $agent detection override (Herdr's remote $rv + tuidev's rules)"
    install_config "$dest" "$work/ours/herdr/agent-detection/$agent.toml" --overwrite
    rm -rf "$work"
    [[ "$DRY_RUN" != true ]] || return 0
    [[ ! -f "$dest" ]] || after="$(cksum < "$dest")"
    [[ "$after" != "$before" ]] || return 0
    if [[ -n "$(herdr_server_pids 2>/dev/null)" ]] && ! _herdr_detection_reload "$herdr"; then
        local n
        for n in ${HERDR_RELOAD_FAILED:-default}; do
            print_warning "herdr: session $n did not reload its $agent detection manifest; run herdr --session $n server reload-agent-manifests (continuing)"
        done
    fi
    return 0
}

# herdr_detection_remove_all HERDR — every override tuidev wrote, for
# uninstall; a running server reads the remote manifests again.
herdr_detection_remove_all() {
    local f
    for f in "$(herdr_detection_dir)"/*.toml; do
        herdr_detection_managed "$f" || continue
        _herdr_detection_remove "$1" "$f"
    done
    return 0
}

# herdr_detection_missing SRC — the agents with rules in SRC whose remote
# manifest Herdr has fetched, with no override yet, and no run that found
# the remote covers them (a first install runs before Herdr fetches it).
herdr_detection_missing() {
    local rules agent
    for rules in "$1"/*.rules.toml; do
        [[ -f "$rules" ]] || continue
        agent="${rules##*/}"; agent="${agent%.rules.toml}"
        [[ -f "$(herdr_detection_remote_dir)/$agent.toml" ]] || continue
        [[ ! -e "$(herdr_detection_dir)/$agent.toml" ]] || continue
        [[ ! -f "$(_herdr_detection_covered_file "$agent")" ]] || continue
        printf '%s\n' "$agent"
    done
}

# herdr_detection_stale — one line per override tuidev wrote against a remote
# manifest Herdr has since replaced: "AGENT BUILT REMOTE".
herdr_detection_stale() {
    local f agent built rv remote
    for f in "$(herdr_detection_dir)"/*.toml; do
        built="$(herdr_detection_built_from "$f" 2>/dev/null)" || continue
        [[ -n "$built" ]] || continue
        agent="${f##*/}"; agent="${agent%.toml}"
        remote="$(herdr_detection_remote_dir)/$agent.toml"
        [[ -f "$remote" ]] || continue
        rv="$(herdr_manifest_version "$remote")"
        [[ -z "$rv" || "$rv" == "$built" ]] || printf '%s %s %s\n' "$agent" "$built" "$rv"
    done
}
