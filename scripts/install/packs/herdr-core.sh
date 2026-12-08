#!/bin/bash
#
# Optional pack: herdr-core
#
# Your agents on your phone. Herdr's phone app (iPhone, iPad, Android) lists
# the agents that run in herdr-core (`hc`), the runtime under Herdr's desktop
# app, and talks to it over SSH: no account, no server in between. It does not
# see a program a Herdr TUI pane owns. `agents hc run claude` (lib/agents/hc.sh,
# the monitoring pack) starts the agent in herdr-core and puts the pane on it,
# so the same agent is in the pane, in the Herdr sidebar and in the phone's
# inbox.
#
# What this pack adds to that command: a job that runs `agents hc up -q` at
# login and every 5 minutes, so a core that stopped is started again (`up`
# never stops one).
#   - macOS: a LaunchAgent (dev.tuidev.hc). A core the phone starts over SSH
#     runs outside the desktop login, where its agents cannot reach the
#     Keychain (Claude Code says "Not logged in"); one that is already up in
#     the desktop login is the one the phone finds.
#   - Linux: a systemd user timer and service (tuidev-hc.timer/.service), for
#     an always-on box (a Raspberry Pi, a VM) the phone reaches with the
#     laptop shut. Without lingering they run only while you are logged in:
#     the pack checks and prints the one sudo command. No systemd (a
#     container): a warning, and what to run by hand.
#
# On every platform, a shell fragment (shell.d/hc-auto.zsh) for the opt-in
# AGENTS_HC_AUTO=1: a `claude` or `codex` typed in a Herdr pane is then
# hosted in herdr-core by itself (`agents hc auto`), and starts the plain way
# whenever that cannot work. With the setting off it defines nothing.
#
# Install policy: herdr-core itself is installed when no herdr-core is there,
# the way its own installer does it but without piping that into a shell
# (scripts/lib/herdr_core.sh): the release manifest from releases.herdr.dev,
# the archive checked against its sha256, and on macOS the signed app bundle
# (codesign must accept Herdr's identity), which installs itself under
# ~/.local/share/herdr-core with ~/.local/bin/herdr-core linking into it.
# Elsewhere the binary goes to ~/.local/bin/herdr-core. Recorded as `tool`s
# for uninstall. A herdr-core already there (Herdr's installer or app, a
# package manager) is left alone, and a re-run downloads nothing:
# `tuidev update --packages` runs `herdr-core update` for the one tuidev
# installed. Installing never starts a core; the job below does. A
# configs-only run (TUIDEV_CONFIGS_ONLY=1: tuidev check --fix) downloads
# nothing.
#
# Entrypoint: herdr_core_install
# Invoked via: tuidev install --pack monitoring --pack herdr-core   (install.sh
#   runs monitoring first, in any flag order: it brings the `agents` the job runs)
#
# Upstream: https://herdr.dev/core/  (Apache-2.0)

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/ui.sh"
# shellcheck source=../../lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/config_write.sh"
# shellcheck source=../../lib/herdr_core.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/herdr_core.sh"
# _monitoring_launchagent and _monitoring_systemd_units: agents' own jobs are
# installed one way; MONITORING_REPO: where configs/agents/ is.
# shellcheck source=./monitoring.sh disable=SC1091
. "$SCRIPT_DIR/monitoring.sh"

HERDR_CORE_LABEL="dev.tuidev.hc"
HERDR_CORE_UNIT="tuidev-hc"
HERDR_CORE_URL="https://herdr.dev/core/"
HERDR_CORE_REPO="$(cd "$SCRIPT_DIR/../../.." && pwd)"
# The job that keeps the core up (pack_array NAME jobs; monitoring.sh says how).
# shellcheck disable=SC2034  # read by pack_array
HERDR_CORE_JOBS=(
    "launchd $HERDR_CORE_LABEL _herdr_core_launchagent"
    "systemd $HERDR_CORE_UNIT.timer _herdr_core_systemd"
    "systemd-file $HERDR_CORE_UNIT.service _herdr_core_systemd"
)

_herdr_core_bin() {
    command -v herdr-core 2>/dev/null || { [[ -x "$HOME/.local/bin/herdr-core" ]] && echo "$HOME/.local/bin/herdr-core"; }
}

# _herdr_core_systemd — Linux: the user timer and service that keep the core
# running, enabled, and whether they run without a login (lingering).
_herdr_core_systemd() {
    if ! _monitoring_systemd_units "herdr-core kept running" "$HERDR_CORE_UNIT.service" "$HERDR_CORE_UNIT.timer"; then
        print_warning "no systemd user manager here (a container?): nothing starts herdr-core (continuing)."
        print_info "  Where systemd runs: systemctl --user enable --now $HERDR_CORE_UNIT.timer. Else run agents hc up after each boot."
        print_todo "Start herdr-core where systemd runs: systemctl --user enable --now $HERDR_CORE_UNIT.timer (else agents hc up after each boot)"
        return 0
    fi
    run_cmd systemctl --user enable --now "$HERDR_CORE_UNIT.timer" \
        || { print_warning "$HERDR_CORE_UNIT.timer did not start: systemctl --user enable --now $HERDR_CORE_UNIT.timer (continuing)"
             print_todo "Start herdr-core: systemctl --user enable --now $HERDR_CORE_UNIT.timer"; return 0; }
    print_info "herdr-core starts with your user manager from now on, and again within 5 minutes if it stops."
    print_info "  Off: AGENTS_HC_UP=0 in $MONITORING_CONF (a core you stop stays down), or systemctl --user disable --now $HERDR_CORE_UNIT.timer until the next tuidev update or tuidev check --fix"
    _monitoring_linger_hint "this timer"
}

# macOS: the LaunchAgent that runs `agents hc up -q` at login and every 5
# minutes, installed and (re)loaded as agents' own jobs are.
_herdr_core_launchagent() {
    _monitoring_launchagent "$HERDR_CORE_LABEL" tuidev-hc "herdr-core at login" "agents hc up"
}

# The claude and codex functions for AGENTS_HC_AUTO, in our own shell.d dir.
_herdr_core_fragment() {
    local src="$HERDR_CORE_REPO/configs/zsh/hc-auto.zsh"
    [[ -f "$src" ]] || { print_warning "hc-auto fragment missing: $src"; return 0; }
    install_config "$TUIDEV_STATE_DIR/shell.d/hc-auto.zsh" "$src" --overwrite
}

# herdr-core itself: left alone when one is there (no download), else the
# latest release installed (scripts/lib/herdr_core.sh), never started.
_herdr_core_ensure() {
    local dest ver
    dest="$(herdr_core_path)"
    case "$(herdr_core_install_kind)" in
        tuidev|release)
            ver="$(herdr_core_version "$dest")"
            print_success "herdr-core ${ver:-(version unknown)}: $dest (herdr-core update keeps it current)"
            return 0 ;;
        other)
            print_success "herdr-core: $(_herdr_core_bin || echo "$dest") is installed another way; left alone"
            return 0 ;;
    esac
    [[ "${TUIDEV_CONFIGS_ONLY:-}" == 1 ]] || print_step "herdr-core: installing the latest release to $dest"
    if herdr_core_install_release; then
        [[ "$DRY_RUN" == true || "$HERDR_CORE_SKIPPED" == true ]] || print_info "  Not started now: the job below starts it."
        return 0
    fi
    print_warning "herdr-core was not installed: ${HERDR_CORE_INSTALL_ERROR:-the install failed} (continuing)."
    print_info "  tuidev install --pack herdr-core tries again; its own installer, and what it does, are at $HERDR_CORE_URL"
    print_todo "Install herdr-core: tuidev install --pack herdr-core (or see $HERDR_CORE_URL), then check it with: agents hc"
}

herdr_core_install() {
    print_header "Pack: herdr-core"

    _herdr_core_ensure
    if [[ ! -x "$HOME/.local/bin/agents" && "$DRY_RUN" != true ]]; then
        print_warning "agents is not installed: tuidev install --pack monitoring brings it. Until then the job fails, at login and every 5 minutes (continuing)."
        print_todo "Install agents, which the herdr-core job runs: tuidev install --pack monitoring"
    fi

    if is_macos; then
        _herdr_core_launchagent
        print_info "herdr-core starts in your desktop login from now on, so the phone finds one whose agents can use the Keychain, and again within 5 minutes if it stops."
        print_info "  Off: AGENTS_HC_UP=0 in $MONITORING_CONF (a core you stop stays down)"
    else
        _herdr_core_systemd
        print_info "No Keychain here: log Claude Code in once with claude and /login (kept in ~/.claude); a token exported in your shell does not reach a hosted agent."
        [[ -e "$HOME/.claude/.credentials.json" ]] \
            || print_todo "Log Claude Code in once for hosted agents: run claude, then /login"
    fi
    _herdr_core_fragment
    print_info "Start an agent the phone can see: agents hc run claude   (ctrl+\\ detaches; it keeps running)"
    print_info "Or have each claude and codex typed in a Herdr pane hosted there: AGENTS_HC_AUTO=1 in agents.conf (opt-in; a new shell picks it up)."
    print_info "Phone: Herdr's app, add this machine over SSH (Tailscale SSH needs no key). See docs/remote.md."
    print_success "herdr-core pack complete"
}

# The health check's probe (pack_check): herdr-core is here, and so is the
# job that keeps it up (the LaunchAgent, or the systemd timer's unit file).
# File tests only: no core is asked anything (a client command starts one).
herdr_core_check() {
    [[ -n "$(_herdr_core_bin)" ]] || return 1
    if is_macos; then
        [[ -f "$HOME/Library/LaunchAgents/$HERDR_CORE_LABEL.plist" ]]
    else
        [[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$HERDR_CORE_UNIT.timer" ]]
    fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    herdr_core_install "$@"
fi
