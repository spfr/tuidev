#!/bin/bash
#
# Optional pack: monitoring
#
# Installs container and system monitoring TUIs (bottom) and
# `agents`, a command that shows and controls agentic-coding processes
# (sessions, orphaned MCP servers, CPU hogs, keep-awake, thermal pressure),
# with mcp-lazy, which `agents mcp lazy` puts in front of an MCP server so a
# session starts it on its first tool call.
# On every platform it adds the sampler (`agents sample --scheduled`, once a
# minute: the history, tokens, runs, waits and usage limits, whether or not a
# menu runs) and the memory guard (`agents mem guard`), which stops a runaway
# process in an agent tree before the machine runs out of memory: on macOS
# as LaunchAgents (dev.tuidev.sample, dev.tuidev.memguard), on Linux as
# systemd user units (tuidev-sample.timer and .service,
# tuidev-memguard.service; no systemd, as in a container: a warning and what
# to run by hand). On macOS it adds SwiftBar and a menu-bar plugin built on
# `agents`, terminal-notifier, so a click on an agent's notification jumps to
# its session, a LaunchAgent that runs the link watcher (`agents link
# watch`), which opens here what you click in a Herdr pane of another machine,
# and one that starts SwiftBar at login (dev.tuidev.swiftbar: `agents bar
# start --login`; AGENTS_BAR_LOGIN=0 turns it off).
#
# Entrypoint: monitoring_install
# Invoked via: ./install.sh --pack monitoring

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/ui.sh"
# shellcheck source=../../lib/pkg.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/pkg.sh"
# shellcheck source=../../lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/config_write.sh"

# terminal-notifier makes notify.sh's banners clickable (a click jumps to the
# session); it is macOS-only, so pkg_install skips it on Linux (pkg.sh).
MONITORING_FORMULAE=(bottom terminal-notifier)
MONITORING_CASKS=(swiftbar)   # macOS only; casks are Homebrew-on-macOS

# What this pack keeps running (pack_array NAME jobs: `tuidev check` asks
# launchd or systemd, and --fix runs the function after each to install and
# start it again). The guard's service is only enabled: AGENTS_MEM_GUARD=off
# ends it, and `agents doctor` says whether a guard runs. The timer's
# service is a file only (systemd-file): its timer is what is enabled.
# shellcheck disable=SC2034  # read by pack_array
MONITORING_JOBS=(
    "launchd dev.tuidev.sample _monitoring_sampler"
    "launchd dev.tuidev.memguard _monitoring_memguard"
    "launchd dev.tuidev.link _monitoring_link"
    "systemd tuidev-sample.timer _monitoring_linux_units"
    "systemd-file tuidev-sample.service _monitoring_linux_units"
    "systemd-enabled tuidev-memguard.service _monitoring_linux_units"
)

MONITORING_REPO="$(cd "$SCRIPT_DIR/../../.." && pwd)"
MONITORING_SWIFTBAR_DOMAIN="com.ameba.SwiftBar"

# The plugin folder SwiftBar is set to, or the one this pack sets it to.
_monitoring_plugin_dir() {
    local dir
    dir="$(defaults read "$MONITORING_SWIFTBAR_DOMAIN" PluginDirectory 2>/dev/null || true)"
    if [[ -n "$dir" ]]; then
        printf '%s\n' "${dir/#\~/$HOME}"
    else
        printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/swiftbar/plugins"
    fi
}

MONITORING_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/agents.conf"

# The agents command is bin/agents plus its modules, lib/agents/, which go to
# $TUIDEV_LIB_DIR/agents: ~/.local/bin/agents finds them there, beside it,
# with the API list prices its reports cost tokens at (prices.tsv; yours go
# in AGENTS_PRICES, never in this file) and the theme palettes its colors come
# from (lib/agents/palette.sh; without one it uses the terminal's own). The
# modules go first, so an interrupted install never leaves a new agents without
# them (the old one needs none).
# _monitoring_agents_files — what _monitoring_agents installs from
# lib/agents, relative to it, sorted: the modules, the awk programs and the
# price list (`tuidev check` compares the install against the same list).
_monitoring_agents_files() {
    local src
    while IFS= read -r src; do
        printf '%s\n' "${src#"$MONITORING_REPO/lib/agents/"}"
    done < <(find "$MONITORING_REPO/lib/agents" -type f \( -name '*.sh' -o -name '*.awk' -o -name '*.tsv' \) | LC_ALL=C sort)
}

_monitoring_agents() {
    local dest="$HOME/.local/bin/agents" lib="$TUIDEV_LIB_DIR/agents" src rel
    print_step "installing the agents modules -> $lib"
    while IFS= read -r rel; do
        install_config "$lib/$rel" "$MONITORING_REPO/lib/agents/$rel" --overwrite
    done < <(_monitoring_agents_files)
    for src in "$MONITORING_REPO"/configs/themes/*/palette.toml; do
        install_config "$lib/themes/${src#"$MONITORING_REPO/configs/themes/"}" "$src" --overwrite
    done
    print_step "installing the agents command -> $dest"
    install_config "$dest" "$MONITORING_REPO/bin/agents" --overwrite
    [[ "$DRY_RUN" == true ]] || chmod 0755 "$dest"
    # Beside agents, which writes its path into the MCP configs it makes lazy.
    print_step "installing mcp-lazy -> ${dest%/*}/mcp-lazy"
    install_config "${dest%/*}/mcp-lazy" "$MONITORING_REPO/bin/mcp-lazy" --overwrite
    [[ "$DRY_RUN" == true ]] || chmod 0755 "${dest%/*}/mcp-lazy"
    # Yours once placed: a commented example, never overwritten.
    install_config "$MONITORING_CONF" "$MONITORING_REPO/configs/agents/agents.conf" --adopt-existing
}

# The plugin's file name carries SwiftBar's refresh interval
# (AGENTS_BAR_REFRESH in agents.conf, read by agents' own parser; 1m, a
# backstop: the plugin refreshes on events). The source keeps its name,
# agents.10s.sh, which tests, docs and the menu goldens use; only the
# installed copy carries the interval.
_monitoring_plugin_name() {
    local refresh
    refresh="$(AGENTS_CONF="$MONITORING_CONF" bash "$MONITORING_REPO/bin/agents" config 2>/dev/null \
        | sed -n 's/^AGENTS_BAR_REFRESH=//p')"
    printf 'agents.%s.sh\n' "${refresh:-1m}"
}

# Drop a plugin this pack placed under another interval's name, so SwiftBar
# doesn't run two copies after AGENTS_BAR_REFRESH changes (or its default
# does: the 10s one an older tuidev installed, on the next update --configs).
_monitoring_prune_plugins() {
    local dir="$1" keep="$2" old
    while IFS= read -r old; do
        [[ "$old" == "$dir"/agents.*.sh && "$old" != "$dir/$keep" && -f "$old" ]] || continue
        run_cmd rm -f "$old" && print_info "removed $old (refresh interval changed)"
    done < <(tuidev_manifest_values file 2>/dev/null)
}

# _monitoring_plugin_record PATH — which plugin this install placed, and from
# which tuidev: $TUIDEV_STATE_DIR/bar.plugin ("VERSION<TAB>PATH"), which
# `agents doctor` and the menu's health line compare with the installed
# version and with the copy SwiftBar runs. The first time (no record yet: a
# new install, or the first update that brings the menu's guide) it also
# leaves run/bar.welcome, the menu's one-time Welcome row, and says so in
# _MONITORING_MENU_NEW.
_MONITORING_MENU_NEW=false
_monitoring_plugin_record() {
    local stamp="$TUIDEV_STATE_DIR/bar.plugin" v=""
    _MONITORING_MENU_NEW=false
    [[ -e "$stamp" ]] || _MONITORING_MENU_NEW=true
    [[ "$DRY_RUN" != true ]] || return 0
    [[ ! -r "$MONITORING_REPO/VERSION" ]] || read -r v < "$MONITORING_REPO/VERSION" || true
    if ! { mkdir -p "$TUIDEV_STATE_DIR/run" && printf '%s\t%s\n' "${v:--}" "$1" > "$stamp"; } 2>/dev/null; then
        print_warning "could not record the menu plugin in $stamp (continuing)"
        return 0
    fi
    [[ "$_MONITORING_MENU_NEW" != true ]] || : > "$TUIDEV_STATE_DIR/run/bar.welcome"
}

_monitoring_swiftbar() {
    local app_path=""
    if command_exists brew; then
        brew_update_once
        brew_install_casks "${MONITORING_CASKS[@]}" || print_warning "SwiftBar not installed (continuing)"
    elif app_path="$(tuidev_cask_find_app swiftbar)"; then
        print_success "swiftbar (already installed at $(tuidev_pretty_path "$app_path") — keeping your copy)"
        tuidev_record_outcome pkg_existing swiftbar
    else
        print_warning "Homebrew not found: skipping SwiftBar (install from https://brew.sh)"
        print_todo "Install Homebrew (https://brew.sh), then SwiftBar: tuidev install --pack monitoring"
    fi

    # A plugin folder the user already chose wins; only an unset one is pointed
    # at ours, so SwiftBar's first launch doesn't ask for one.
    local dir
    dir="$(_monitoring_plugin_dir)"
    if ! defaults read "$MONITORING_SWIFTBAR_DOMAIN" PluginDirectory >/dev/null 2>&1; then
        print_step "pointing SwiftBar's plugin folder at $dir"
        run_cmd defaults write "$MONITORING_SWIFTBAR_DOMAIN" PluginDirectory "$dir" \
            || print_warning "could not set SwiftBar's plugin folder (continuing)"
    fi

    local name
    name="$(_monitoring_plugin_name)"
    print_step "installing the SwiftBar plugin -> $dir/$name"
    install_config "$dir/$name" "$MONITORING_REPO/configs/swiftbar/agents.10s.sh" --overwrite
    [[ "$DRY_RUN" == true ]] || chmod 0755 "$dir/$name"
    _monitoring_prune_plugins "$dir" "$name"
    _monitoring_plugin_record "$dir/$name"

    # Steps for the human only where they are still open: the menu is new
    # here (it starts by itself, at the end of this pack: _monitoring_login);
    # terminal-notifier is installed.
    if [[ "$DRY_RUN" == true ]] || { [[ "$_MONITORING_MENU_NEW" == true ]] && tuidev_cask_find_app swiftbar >/dev/null; }; then
        print_todo "Click the terminal icon in the menu bar (SwiftBar, which tuidev starts now and at every login): its menu has Settings and Guide"
    fi
    if command_exists terminal-notifier || [[ "$DRY_RUN" == true ]]; then
        print_todo "Allow terminal-notifier's notifications when macOS asks (System Settings > Notifications), and let it control your terminal app on the first click"
    fi
    print_info "terminal-notifier: allow its notifications when macOS asks (or in System Settings > Notifications), so a click on an agent's banner jumps to its session; 'terminal-notifier -diagnose' says why none appear."
    print_info "The first click asks to let terminal-notifier control your terminal app: allow it, so a click lands on the session's tab (declined, it only brings the app forward)."
}

# _monitoring_launchagent_file LABEL LOGNAME WHAT — the plist of one of
# agents' own LaunchAgents (configs/agents/LABEL.plist) with this install's
# paths filled in, written and recorded; nothing is loaded.
_monitoring_launchagent_file() {
    local label="$1" plist="$HOME/Library/LaunchAgents/$1.plist" tmp
    local log="$HOME/Library/Logs/$2.log"
    local path="$HOME/.local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
    print_step "installing $3 (LaunchAgent) -> $plist"
    tmp="$(mktemp "${TMPDIR:-/tmp}/tuidev-launchagent.XXXXXX")"
    sed -e "s|@AGENTS@|$HOME/.local/bin/agents|" -e "s|@PATH@|$path|" -e "s|@LOG@|$log|" \
        "$MONITORING_REPO/configs/agents/$label.plist" > "$tmp"
    install_config "$plist" "$tmp" --overwrite
    rm -f "$tmp"
}

# _monitoring_launchagent LABEL LOGNAME WHAT RESTART — one of agents' own
# LaunchAgents: its plist (_monitoring_launchagent_file), then (re)loaded so
# a new agents takes over.
_monitoring_launchagent() {
    local label="$1" plist="$HOME/Library/LaunchAgents/$1.plist"
    _monitoring_launchagent_file "$1" "$2" "$3"
    if [[ "$DRY_RUN" == true ]]; then
        run_cmd launchctl bootstrap "gui/$(id -u)" "$plist"
        return 0
    fi
    # No desktop login for this account (an SSH session on a shared Mac):
    # launchd has no gui domain to load the job into, and loads it by itself
    # at the next login. Said once a run, not as a failure per job.
    if ! launchctl print "gui/$(id -u)" >/dev/null 2>&1; then
        if [[ "${_MONITORING_NOGUI_SAID:-}" != 1 ]]; then
            _MONITORING_NOGUI_SAID=1
            print_info "no desktop login here (SSH?): the background jobs are in place and start at your next login."
        fi
        return 0
    fi
    local job
    job="gui/$(id -u)/$label"
    if launchctl print "$job" >/dev/null 2>&1; then
        launchctl bootout "$job" 2>/dev/null || true
        # bootout returns before the job is gone, and bootstrap fails (5:
        # Input/output error) until it is: wait up to 5 s.
        for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
            launchctl print "$job" >/dev/null 2>&1 || break
            sleep 0.25
        done
    fi
    run_cmd launchctl bootstrap "gui/$(id -u)" "$plist" \
        || print_warning "$3 did not start: $4 (continuing)"
}

MONITORING_MEMGUARD_LABEL="dev.tuidev.memguard"
_monitoring_memguard() {
    _monitoring_launchagent "$MONITORING_MEMGUARD_LABEL" tuidev-memguard "the memory guard" "agents mem restart"
    print_info "memory guard: warns past 8 GB (sooner on 16 GB or less), stops a runaway in an agent tree past half the RAM; 'agents mem' shows it, AGENTS_MEM_* in $MONITORING_CONF tune it."
}

# The sampler: `agents sample --scheduled` once a minute, so the history,
# tokens, runs, waits and limits stay current without the menu (and the
# hooks' waits outside Herdr are recorded). A sample the menu or `agents
# watch` took within 55 s stands: the run then does nothing.
MONITORING_SAMPLE_LABEL="dev.tuidev.sample"
_monitoring_sampler() {
    _monitoring_launchagent "$MONITORING_SAMPLE_LABEL" tuidev-sample "the sampler" \
        "launchctl bootstrap gui/$(id -u) $HOME/Library/LaunchAgents/$MONITORING_SAMPLE_LABEL.plist"
    print_info "sampler: agents sample once a minute, with or without the menu; AGENTS_SAMPLER=0 in $MONITORING_CONF turns it off."
}

# --- Linux: systemd user units ------------------------------------------------
# The sampler's timer and service, and the memory guard's service, beside
# herdr-core's (scripts/install/packs/herdr-core.sh), all in
# configs/agents/ and written as shipped into ~/.config/systemd/user.
MONITORING_SAMPLE_UNIT="tuidev-sample"
MONITORING_MEMGUARD_UNIT="tuidev-memguard"

# _monitoring_systemd_ready — a systemd user manager runs here (not in a
# container, not as root without a user bus).
_monitoring_systemd_ready() {
    command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1
}

# _monitoring_systemd_units WHAT UNIT... — write each UNIT
# (configs/agents/UNIT) into the user unit directory, recorded, then reload
# systemd's view of them. False when no systemd user manager runs here: the
# files are in place for one, and the caller says what to run instead.
_monitoring_systemd_units() {
    local what="$1" dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user" u
    shift
    for u in "$@"; do
        print_step "installing $what (systemd user unit) -> $dir/$u"
        install_config "$dir/$u" "$MONITORING_REPO/configs/agents/$u" --overwrite
    done
    _monitoring_systemd_ready || return 1
    run_cmd systemctl --user daemon-reload || print_warning "systemctl --user daemon-reload failed (continuing)"
    return 0
}

# _monitoring_linger_hint WHAT — without lingering, a user manager (and WHAT)
# runs only while you are logged in: the one root command that changes that.
_monitoring_linger_hint() {
    local user linger
    user="${USER:-$(id -un)}"
    linger="$(loginctl show-user "$user" -p Linger 2>/dev/null)" || linger=""
    [[ "$linger" != "Linger=yes" ]] || return 0
    print_warning "lingering is off: your user manager, and $1, run only while you are logged in."
    print_info "  So it runs from boot, with no login (needs root, once): sudo loginctl enable-linger $user"
    print_todo "Keep your user services running without a login: sudo loginctl enable-linger $user"
}

# _monitoring_linux_units — the sampler (enabled timer) and the memory guard
# (enabled service, restarted so a new agents takes over, as launchd's
# bootstrap does on macOS).
_monitoring_linux_units() {
    local s="$MONITORING_SAMPLE_UNIT" m="$MONITORING_MEMGUARD_UNIT.service"
    if ! _monitoring_systemd_units "the sampler and the memory guard" "$s.service" "$s.timer" "$m"; then
        print_warning "no systemd user manager here (a container?): nothing samples or guards memory on its own (continuing)."
        print_info "  Where systemd runs: systemctl --user enable --now $s.timer $m"
        print_info "  Else, in a tmux pane: agents watch (it samples while it runs) and agents mem guard"
        print_todo "Start the sampler and memory guard where systemd runs: systemctl --user enable --now $s.timer $m (else, in a tmux pane: agents watch and agents mem guard)"
        return 0
    fi
    # One sample now, as launchd's RunAtLoad takes on macOS: the timer's
    # first can come after this install's own check, which would then say
    # no sampler has run. Not waited for; the timer covers a failure.
    if run_cmd systemctl --user enable --now "$s.timer"; then
        run_cmd systemctl --user start --no-block "$s.service" > /dev/null 2>&1 || true
    else
        print_warning "$s.timer did not start: systemctl --user enable --now $s.timer (continuing)"
        print_todo "Start the sampler: systemctl --user enable --now $s.timer"
    fi
    { run_cmd systemctl --user enable "$m" && run_cmd systemctl --user restart "$m"; } \
        || { print_warning "the memory guard did not start: systemctl --user enable --now $m (continuing)"
             print_todo "Start the memory guard: systemctl --user enable --now $m"; }
    print_info "sampler: agents sample once a minute ($s.timer); AGENTS_SAMPLER=0 in $MONITORING_CONF turns it off."
    print_info "memory guard: warns past 8 GB (sooner on 16 GB or less), stops a runaway in an agent tree past half the RAM ($m); 'agents mem' shows it, AGENTS_MEM_* in $MONITORING_CONF tune it."
    _monitoring_linger_hint "the sampler and the memory guard"
}

# The link watcher: one ssh to each of your other machines, so a click in one
# of their Herdr panes opens here (lib/agents/link.sh).
MONITORING_LINK_LABEL="dev.tuidev.link"
_monitoring_link() {
    _monitoring_launchagent "$MONITORING_LINK_LABEL" tuidev-link "the link watcher" "agents link restart"
    print_info "link watcher: a Ctrl-click on a localhost link in a Herdr pane of another machine opens here ('agents link' shows it; AGENTS_LINK=0 in $MONITORING_CONF turns it off)."
}

# SwiftBar at login, and now. SwiftBar's own "Launch at login" switch is a
# registration with macOS that only the app can make for itself
# (SMAppService, kept in the background-items database): there is no
# `defaults` key and no URL for it. So the pack adds a LaunchAgent of its
# own, like the sampler's: one run of `agents bar start --login` at login,
# which opens SwiftBar unless it runs already.
#   - Reversible: the plist is in the manifest, and uninstall.sh boots the
#     job out and removes it. SwiftBar's own switch is never touched.
#   - Yours to turn off: AGENTS_BAR_LOGIN=0 (the menu's Settings has the
#     switch) makes each run do nothing. It lives in your agents.conf, which
#     no install or update overwrites, so an update never turns it back on.
#   - Loading the job runs it once: that is what starts SwiftBar at the end
#     of the first install. It needs a desktop login to load into; over SSH
#     on a Mac nobody is logged in to, the plist is placed and launchd loads
#     it at the next login.
#   - Loaded once, never again: an update finds the job loaded and only
#     rewrites its plist, which launchd reads at the next login. Booting it
#     out and in would run it, and open a SwiftBar you quit.
# Not in MONITORING_JOBS: a job there fails `tuidev check` on a Mac where
# SwiftBar was never installed. `agents doctor` has its row (menu at login).
MONITORING_LOGIN_LABEL="dev.tuidev.swiftbar"
_monitoring_login() {
    if [[ "$DRY_RUN" != true ]] && ! tuidev_cask_find_app swiftbar >/dev/null; then
        print_info "SwiftBar is not installed: nothing to start at login (once it is: tuidev install --pack monitoring)."
        return 0
    fi
    local when="now and at every login"
    if [[ "$DRY_RUN" != true ]] && launchctl print "gui/$(id -u)/$MONITORING_LOGIN_LABEL" >/dev/null 2>&1; then
        _monitoring_launchagent_file "$MONITORING_LOGIN_LABEL" tuidev-swiftbar "SwiftBar at login"
        when="at every login"
    else
        _monitoring_launchagent "$MONITORING_LOGIN_LABEL" tuidev-swiftbar "SwiftBar at login" "agents bar start"
        # No desktop login: nothing was loaded, so nothing starts now.
        [[ "$DRY_RUN" == true ]] || launchctl print "gui/$(id -u)" >/dev/null 2>&1 || when="at every login"
    fi
    if [[ "$(AGENTS_CONF="$MONITORING_CONF" bash "$MONITORING_REPO/bin/agents" config get AGENTS_BAR_LOGIN 2>/dev/null)" == 0 ]]; then
        print_info "menu bar: you turned SwiftBar at login off (AGENTS_BAR_LOGIN=0 in $MONITORING_CONF): the job is in place and does nothing until you turn it on."
    else
        print_info "menu bar: SwiftBar starts $when; 'Start at login' in the menu's Settings (AGENTS_BAR_LOGIN=0 in $MONITORING_CONF) turns that off."
    fi
}

monitoring_install() {
    print_header "Pack: monitoring"

    pkg_install "${MONITORING_FORMULAE[@]}" || print_warning "monitoring: not everything installed (continuing)"
    _monitoring_agents
    if is_macos; then
        _monitoring_swiftbar
        _monitoring_sampler
        _monitoring_memguard
        _monitoring_link
        # Last: the menu's first refresh then finds the sampler and the guard running.
        _monitoring_login
    else
        _monitoring_linux_units
        print_info "link watcher: on the machine you sit at, run 'agents link watch' in a tmux pane (or a systemd user service)."
    fi

    print_info "bottom installs as 'btm' on your PATH."
    print_info "agents: run 'agents' (or 'agents watch'); 'agents --help' lists kill, reap and awake."
    print_info "agents ports lists what listens here and on your other machines; 'agents forward open MACHINE PORT' brings one here."
    print_info "agents mcp lists your MCP servers; 'agents mcp lazy NAME' starts one on its first tool call instead of with every session."

    print_success "monitoring pack complete"
}

# The health check's probe (pack_check): agents, a process monitor, and the
# sampler's job (the LaunchAgent, or the systemd timer's unit file). File
# tests only: nothing asks launchd or systemd. terminal-notifier and the
# SwiftBar plugin have checks of their own there.
monitoring_check() {
    command -v agents >/dev/null 2>&1 || return 1
    command -v btm >/dev/null 2>&1 || command -v htop >/dev/null 2>&1 || return 1
    if is_macos; then
        [[ -f "$HOME/Library/LaunchAgents/$MONITORING_SAMPLE_LABEL.plist" ]]
    else
        [[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$MONITORING_SAMPLE_UNIT.timer" ]]
    fi
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    monitoring_install "$@"
fi
