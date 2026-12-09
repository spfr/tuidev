#!/bin/bash
#
# Optional pack: cooling (Apple Silicon Macs)
#
# Keeps a MacBook cool to the touch: tuidev-fan (lib/fan/tuidev-fan.swift),
# built here with the Command Line Tools' swiftc, runs as the root
# LaunchDaemon dev.tuidev.fan and raises the fans with the SoC's sustained
# temperature, from 60 °C (fan minimum) to 95 °C (fan maximum) by default,
# long before macOS would. `agents cool` and the menu switch between cool,
# balanced (auto), quiet, max and off.
#
# The root step is the binary's own `install` (one sudo prompt): it copies
# itself to /Library/PrivilegedHelperTools, root-owned, so nothing you can
# write runs as root. It runs again only when the source changed or the
# daemon is gone, so `update --configs` doesn't ask for a password each time.
# A configs-only run (TUIDEV_CONFIGS_ONLY=1: tuidev check --fix) never
# builds it or runs sudo.
#
# Entrypoint: cooling_install
# Invoked via: ./install.sh --pack cooling

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/ui.sh"
# shellcheck source=../../lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/config_write.sh"

COOLING_REPO="$(cd "$SCRIPT_DIR/../../.." && pwd)"
COOLING_SRC="$COOLING_REPO/lib/fan/tuidev-fan.swift"
# The daemon's own paths (Paths in tuidev-fan.swift).
COOLING_PLIST="/Library/LaunchDaemons/dev.tuidev.fan.plist"
COOLING_ROOT_BIN="/Library/PrivilegedHelperTools/dev.tuidev.fan"
# The daemon, for `tuidev check` (pack_array NAME jobs): root's, so loading
# it again is a command for you (sudo), never a repair the check runs.
# shellcheck disable=SC2034  # read by pack_array
COOLING_JOBS=("launchd-system dev.tuidev.fan")

# The source's sha256, as the stamp records it.
_cooling_src_sum() { file_sha256 "$COOLING_SRC"; }

# Apple Silicon, even from a Rosetta shell (where uname -m says x86_64).
_cooling_apple_silicon() { is_macos && [[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]]; }

# swiftc from the Command Line Tools. /usr/bin/swiftc is a shim that offers
# to install them in a dialog, so ask xcode-select whether they are there.
_cooling_have_swiftc() { xcode-select -p >/dev/null 2>&1 && xcrun --find swiftc >/dev/null 2>&1; }

# _cooling_root_install BIN — run BIN's own install as root: without a
# prompt when sudo needs none, with one in a terminal, else print the
# command. Returns BIN's status (3: this Mac has no fans).
_cooling_root_install() {
    local bin="$1" rc=0
    if sudo -n true 2>/dev/null; then
        run_cmd sudo -n "$bin" install || rc=$?
    elif [[ -t 0 && -t 1 ]]; then
        print_step "installing the fan daemon as root (sudo asks for your password)"
        run_cmd sudo "$bin" install || rc=$?
    else
        print_warning "cooling: the fan daemon needs root, and there is no terminal here to ask for your password; run: tuidev install --pack cooling"
        rc=1
    fi
    return "$rc"
}

# _cooling_root_is_build — the daemon root runs is, byte for byte, the build
# in ~/.local/lib of this tuidev's source (the build stamp says which source
# that build is of). So a root step done by hand (sudo …/tuidev-fan install)
# counts, although only cooling_install writes the source stamp.
_cooling_root_is_build() {
    local dir="$TUIDEV_LIB_DIR/fan"
    [[ -f "$COOLING_PLIST" && -x "$COOLING_ROOT_BIN" && -x "$dir/tuidev-fan" ]] || return 1
    [[ -f "$dir/tuidev-fan.built.sha256" && "$(cat "$dir/tuidev-fan.built.sha256")" == "$(_cooling_src_sum)" ]] || return 1
    cmp -s "$dir/tuidev-fan" "$COOLING_ROOT_BIN"
}

cooling_install() {
    print_header "Pack: cooling"
    local dir="$TUIDEV_LIB_DIR/fan" bin stamp built sum tmp
    bin="$dir/tuidev-fan" stamp="$dir/tuidev-fan.source.sha256" built="$dir/tuidev-fan.built.sha256"

    if ! _cooling_apple_silicon; then
        print_info "cooling: fan control is for Apple Silicon Macs; nothing to do here"
        return 0
    fi
    if ! _cooling_have_swiftc; then
        print_warning "cooling: swiftc not found; install the Command Line Tools (xcode-select --install), then run tuidev install --pack cooling again"
        print_todo "Install the Command Line Tools (xcode-select --install), then: tuidev install --pack cooling"
        return 0
    fi

    sum="$(_cooling_src_sum)"
    if [[ -f "$COOLING_PLIST" && -x "$COOLING_ROOT_BIN" && -f "$stamp" && "$(cat "$stamp")" == "$sum" ]]; then
        print_info "cooling: the fan daemon is current (agents cool shows it)"
        print_success "cooling pack complete"
        return 0
    fi
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-fan.XXXXXX")"
    # The root step was done by hand with this build: record it, ask nothing.
    if _cooling_root_is_build; then
        if [[ "$DRY_RUN" != true ]]; then
            printf '%s\n' "$sum" > "$tmp/stamp"
            install_config "$stamp" "$tmp/stamp" --overwrite
        fi
        rm -rf "$tmp"
        print_info "cooling: the fan daemon is current (agents cool shows it)"
        print_success "cooling pack complete"
        return 0
    fi
    # A configs-only run (TUIDEV_CONFIGS_ONLY=1: tuidev check --fix) never
    # runs sudo, so it builds nothing it could not put in place.
    if [[ "${TUIDEV_CONFIGS_ONLY:-}" == 1 ]]; then
        rm -rf "$tmp"
        print_info "cooling: the fan daemon is installed as root, which a configs-only run (tuidev check --fix) never does: tuidev install --pack cooling"
        return 0
    fi

    print_step "building tuidev-fan -> $bin"
    if ! run_cmd swiftc -O -swift-version 5 "$COOLING_SRC" -o "$tmp/tuidev-fan"; then
        rm -rf "$tmp"
        print_warning "cooling: tuidev-fan did not build (continuing without fan control)"
        return 0
    fi
    if [[ "$DRY_RUN" == true ]]; then
        rm -rf "$tmp"
        print_info "[dry run] would install $bin and run: sudo $bin install"
        return 0
    fi
    # A fanless Mac (a MacBook Air): nothing to run, and no sudo, now or on
    # any update. Reading the fans needs no root.
    local fans
    if fans="$("$tmp/tuidev-fan" status --tsv 2>/dev/null)" && [[ "$fans" != *$'\n'fan$'\t'* ]]; then
        rm -rf "$tmp"
        print_info "cooling: this Mac has no fans; nothing to run"
        return 0
    fi
    install_config "$bin" "$tmp/tuidev-fan" --overwrite
    if ! cmp -s "$bin" "$tmp/tuidev-fan"; then
        rm -rf "$tmp"
        print_warning "cooling: $bin was not replaced (continuing; the daemon is unchanged)"
        return 0
    fi
    chmod 0755 "$bin"
    # Which source this build is of (_cooling_root_is_build).
    printf '%s\n' "$sum" > "$tmp/built"
    install_config "$built" "$tmp/built" --overwrite

    local rc=0
    _cooling_root_install "$bin" || rc=$?
    case "$rc" in
        0)  printf '%s\n' "$sum" > "$tmp/stamp"
            install_config "$stamp" "$tmp/stamp" --overwrite
            print_info "cooling: fans follow the SoC's temperature now; 'agents cool' shows them, 'agents cool cool|auto|quiet|max|off' switches"
            print_info "cooling: the curve lives in /Library/Application Support/tuidev/fan/fan.conf (balanced: low=60, high=95 °C)" ;;
        3)  print_info "cooling: this Mac has no fans; nothing to run" ;;
        *)  print_todo "Install the fan daemon as root (it asks for your password once): tuidev install --pack cooling"
            if [[ -f "$COOLING_PLIST" ]]; then
                print_warning "cooling: the new build is not installed; 'agents cool' says whether the previous fan daemon still runs"
            else
                print_warning "cooling: fan control is built but not running yet"
            fi
            rm -rf "$tmp"
            print_info "cooling pack done, with the follow-up above (listed again at the end)"
            return 0 ;;
    esac
    rm -rf "$tmp"
    print_success "cooling pack complete"
}

# cooling_outdated — the daemon that runs was built from another source than
# this tuidev's: the stamp cooling_install writes after the root step is
# missing or differs (an update that could not ask for a password leaves the
# previous build running), and the daemon is not this source's build either
# (_cooling_root_is_build). False where no daemon is installed.
cooling_outdated() {
    local stamp="$TUIDEV_LIB_DIR/fan/tuidev-fan.source.sha256"
    _cooling_apple_silicon || return 1
    [[ -f "$COOLING_PLIST" && -x "$COOLING_ROOT_BIN" ]] || return 1
    [[ -f "$stamp" && "$(cat "$stamp")" == "$(_cooling_src_sum)" ]] && return 1
    ! _cooling_root_is_build
}

# The health check's probe (pack_check): the fan daemon is installed and
# built from this tuidev's source, by file tests and one checksum (no sudo,
# no build). Anywhere but an Apple Silicon Mac the pack has nothing to do, so
# that passes. An outdated daemon fails it; `tuidev check` then says what to
# run (check_cooling_daemon in scripts/health_check.sh).
cooling_check() {
    _cooling_apple_silicon || return 0
    [[ -f "$COOLING_PLIST" && -x "$COOLING_ROOT_BIN" ]] || return 1
    ! cooling_outdated
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    cooling_install "$@"
fi
