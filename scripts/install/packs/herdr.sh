#!/bin/bash
#
# Optional pack: herdr
#
# Installs herdr — an agent-aware terminal runtime (Rust). A background
# server owns panes so agents keep running after detach; a sidebar marks
# each detected agent working / blocked / done. The CLI and socket API are
# the same surface agents drive. herdr is its own multiplexer, an alternative
# to --pack tmux for durable agent sessions.
#
# Prefix is ctrl+b (tmux in this setup is ctrl+a). See docs/agent-workflows.md.
#
# Install policy: the release binary, in ~/.local/bin, checked against the
# sha256 its GitHub release lists (scripts/lib/herdr.sh). That is the install
# `herdr update --handoff` upgrades live; Homebrew's refuses to update itself.
# No package array: update.sh runs `herdr update`, never brew. A configs-only
# run (TUIDEV_CONFIGS_ONLY=1: tuidev check --fix) downloads nothing.
#
# Entrypoint: herdr_install
# Invoked via: ./install.sh --pack herdr
#
# Upstream: https://herdr.dev  (Apache-2.0)

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
# shellcheck source=../../lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/ui.sh"
# shellcheck source=../../lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/config_write.sh"
# shellcheck source=../../lib/herdr.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/herdr.sh"

_herdr_install_config() {
    local src="$REPO_ROOT/configs/herdr/config.toml"
    local dest="$HOME/.config/herdr/config.toml"
    if [[ ! -f "$src" ]]; then
        print_warning "herdr config missing in repo: $src"
        return 0
    fi
    print_step "installing herdr config (adopt-existing)"
    install_config "$dest" "$src" --adopt-existing
    _herdr_install_sidebar "$dest"
}

# The sidebar's workspace and agent rows (configs/herdr/sidebar.toml), a
# managed block, unless the config already has its own [ui.sidebar.spaces] or
# [ui.sidebar.agents] outside that block: a second table of either kind would
# be a TOML error that stops Herdr reading the file. (A block an older tuidev
# wrote stays as it is then: it is valid beside your own agent rows.)
_herdr_install_sidebar() {
    local dest="$1" src="$REPO_ROOT/configs/herdr/sidebar.toml"
    [[ -f "$src" ]] || return 0
    if herdr_has_own_sidebar "$dest"; then
        print_info "herdr: your config sets [ui.sidebar.spaces] or [ui.sidebar.agents] itself, so tuidev's rows were not added;"
        print_info "  add \"\$tuidev_agents\" to your spaces rows for each workspace's sessions (agents herdr sync)."
        return 0
    fi
    install_config "$dest" "$src" --managed-block tuidev-sidebar || true
}

# _herdr_ghostty_own_key FILE — does the Ghostty config FILE bind Cmd+P
# itself, in a line outside tuidev's managed blocks (`keybind = cmd+p=unbind`
# counts)? Then the key is the user's to decide.
_herdr_ghostty_own_key() {
    [[ -f "$1" ]] || return 1
    awk '
        index($0, "# >>> tuidev managed (") == 1 { inside = 1; next }
        index($0, "# <<< tuidev managed (") == 1 { inside = 0; next }
        inside { next }
        /^[ \t]*keybind[ \t]*=[ \t]*([a-z_]+:)*(cmd|command|super)\+(p|key_p)[ \t]*[=>]/ { found = 1 }
        END { exit !found }' "$1"
}

# Cmd+P in Ghostty opens the palette in one press (configs/ghostty/herdr-keys:
# the key types Herdr's prefix and "a"). It is this pack's, not the ui pack's,
# because it only means that inside Herdr: without Herdr the program in front
# would get a literal ctrl+b. A managed block of its own, and only in a
# Ghostty config tuidev already manages (the ui pack's block is there). A
# Cmd+P line of yours outside tuidev's blocks wins: the block is not written,
# and one an earlier run wrote is removed, wherever your line stands.
_herdr_install_ghostty_key() {
    local src="$REPO_ROOT/configs/ghostty/herdr-keys" dest="$HOME/.config/ghostty/config" was=""
    [[ -f "$src" ]] || return 0
    if [[ "${TUIDEV_GHOSTTY_MANAGED:-false}" != true ]] \
        && ! grep -qxF "$(tuidev_block_begin tuidev-ghostty)" "$dest" 2>/dev/null; then
        return 0
    fi
    if _herdr_ghostty_own_key "$dest"; then
        print_info "Ghostty: your config binds Cmd+P itself, so tuidev's palette key is left out"
        remove_managed_block "$dest" tuidev-ghostty-herdr || true
        return 0
    fi
    print_step "Ghostty: Cmd+P opens the palette inside Herdr (managed block)"
    [[ ! -f "$dest" ]] || was="$(cksum < "$dest")"
    install_config "$dest" "$src" --managed-block tuidev-ghostty-herdr
    # Ghostty reads its config at start.
    if [[ -f "$dest" && "$(cksum < "$dest")" != "$was" ]]; then
        print_info "Ghostty: Cmd+P works once Ghostty reloads its config (Cmd+Shift+,); outside Herdr it types a literal ctrl+b and \"a\""
    fi
}

# The plugin's keys (configs/herdr/keys.toml: prefix+a is the palette), the
# tuidev-keys managed block. A config whose markers don't pair up is never
# rewritten (install_config warns and goes on): then the keys are missing,
# and the to-do says so.
_herdr_install_keys() {
    local dest="$HOME/.config/herdr/config.toml"
    install_config "$dest" "$REPO_ROOT/configs/herdr/keys.toml" --managed-block tuidev-keys
    [[ "$DRY_RUN" != true ]] || return 0
    grep -q 'tuidev\.link\.palette' <<< "$(read_managed_block "$dest" tuidev-keys 2>/dev/null)" && return 0
    print_warning "herdr: the palette key, prefix+a (ctrl+b a), was not written to $dest (continuing)"
    print_todo "Bind the palette key in Herdr: fix the tuidev-keys markers in $dest (the message above says how), then run tuidev install --pack herdr $HERDR_RUN_FROM"
    return 1
}

# tuidev's Herdr plugin (configs/herdr/plugins/tuidev-link): a Ctrl-click on a
# localhost or file link opens on the machine you sit at, and a Ports popup.
# Copied to $TUIDEV_LIB_DIR and linked from there, so it runs without the
# repo; linking again after an update is how Herdr reads a changed manifest.
_herdr_install_plugin() {
    local src="$REPO_ROOT/configs/herdr/plugins/tuidev-link" dest="$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link" f
    [[ -f "$src/herdr-plugin.toml" ]] || return 0
    # Did the plugin change? Asked before the copy: an unchanged plugin that
    # is linked is left linked, so an update costs Herdr nothing.
    local changed=false
    for f in "$src"/*; do
        cmp -s "$f" "$dest/${f##*/}" || changed=true
    done
    print_step "installing the tuidev.link Herdr plugin -> $dest"
    for f in "$src"/*; do
        install_config "$dest/${f##*/}" "$f" --overwrite
    done
    # The binary this pack just placed: ~/.local/bin may not be on PATH yet.
    local herdr; herdr="$(herdr_direct_path)"; [[ -x "$herdr" ]] || herdr="herdr"
    # Read whole, then matched: grep -q on a pipe can fail the pipe (pipefail).
    local listed=""
    [[ "$DRY_RUN" == true ]] || listed="$("$herdr" plugin list 2>/dev/null)" || listed=""
    if [[ "$changed" == false && "$DRY_RUN" != true ]] && grep -q 'tuidev\.link' <<< "$listed"; then
        _herdr_install_keys || true
        return 0
    fi
    # Linking closes the plugin's own popups: an update started from one
    # (prefix+u, the palette) leaves that to a run outside it.
    if [[ -n "${TUIDEV_PLUGIN_PANE:-}" && "$DRY_RUN" != true ]]; then
        if [[ "$changed" == true ]]; then
            print_warning "the tuidev.link plugin changed, and linking it again from here would close this popup: run tuidev install --pack herdr $HERDR_RUN_FROM"
        else
            print_warning "the tuidev.link plugin is not linked, and linking it from here would close this popup: run tuidev install --pack herdr $HERDR_RUN_FROM"
        fi
        print_todo "Link the tuidev.link plugin: tuidev install --pack herdr, $HERDR_RUN_FROM"
        return 0
    fi
    if [[ "$DRY_RUN" == true ]]; then
        run_cmd "$herdr" plugin link "$dest"
        _herdr_install_keys || true
        return 0
    fi
    # Linked again so Herdr reads a changed manifest; a link that was there
    # and can't be made again is put back as it was (the files are the new
    # ones either way), and without one the keys are not written.
    local had=false link_err=""
    ! grep -q 'tuidev\.link' <<< "$listed" || had=true
    "$herdr" plugin unlink tuidev.link >/dev/null 2>&1 || true
    if ! link_err="$("$herdr" plugin link "$dest" 2>&1)"; then
        [[ "$had" == false ]] || "$herdr" plugin link "$dest" >/dev/null 2>&1 || true
        link_err="$(printf '%s\n' "$link_err" | grep -v '^[[:space:]]*$' | head -n 1)"
        print_warning "could not link the tuidev.link plugin, so the palette key, prefix+a (ctrl+b a), is not bound: ${link_err:-herdr plugin link failed} (continuing)"
        # It fails the same way again until that is dealt with.
        print_info "  herdr plugin link $dest said that. An older herdr may not read this plugin: compare herdr --version with the latest release, and look at $dest."
        print_todo "Link the tuidev.link plugin, once herdr plugin link no longer fails as it did: tuidev install --pack herdr, $HERDR_RUN_FROM"
        return 0
    fi
    # Its keys, as a managed block in your config (the plugin first: a key
    # for an action Herdr does not know would be an error).
    _herdr_install_keys || return 0
    # A running server reads its config again now; without that, the keys
    # come with its next start.
    local reload_err=""
    if ! reload_err="$("$herdr" server reload-config 2>&1)" && [[ -n "$(herdr_server_pids 2>/dev/null)" ]]; then
        print_info "herdr: the running server did not reload its config, so its keys (prefix+a, the palette) come with its next start${reload_err:+ ($(printf '%s\n' "$reload_err" | head -n 1))}"
        print_todo "Load tuidev's Herdr keys into the running server: herdr server reload-config"
    fi
    print_info "tuidev.link: prefix+a (ctrl+b a) is the palette (everything tuidev can do), prefix+u its updates,"
    print_info "  prefix+space the board (every session, by who needs you; ? lists its keys),"
    print_info "  prefix+m the map (what runs where, and stop it), prefix+shift+o the ports."
    print_info "  Ctrl-click a localhost link in a pane of another machine to open it here (needs --pack monitoring on both; docs/remote.md)."
}

# tuidev's agent detection rules (configs/herdr/agent-detection), as
# overrides of Herdr's remote manifests that follow them: scripts/lib/herdr.sh.
_herdr_install_detection() {
    local herdr; herdr="$(herdr_direct_path)"; [[ -x "$herdr" ]] || herdr="herdr"
    herdr_detection_sync "$herdr" "$REPO_ROOT/configs/herdr/agent-detection"
}

# No herdr could be installed: the reason (the GitHub API's, the download's,
# the checksum's, the platform's) and the command that tries again. A
# platform with no release binary needs herdr installed another way, which
# the pack then leaves alone.
# The reason is said once, on the warning (the download's own warning is
# held back: RELEASE_QUIET in herdr_install).
_herdr_not_installed() {
    local asset why="${HERDR_INSTALL_ERROR:-}" direct
    direct="$(herdr_direct_path)"
    print_warning "herdr not installed: ${why:-its release binary could not be installed} (continuing; its config, plugin and palette key wait for it)"
    if ! asset="$(herdr_asset 2>/dev/null)"; then
        print_info "Install herdr another way (https://herdr.dev) so it is on PATH, then run: tuidev install --pack herdr"
        print_todo "Install herdr another way (https://herdr.dev), then: tuidev install --pack herdr"
        return 0
    fi
    print_info "Try again: tuidev install --pack herdr"
    print_info "Or by hand: download $asset from https://github.com/herdrdev/herdr/releases,"
    print_info "  check it against the sha256 the release lists, put it at $direct, then run tuidev install --pack herdr."
    print_todo "Install herdr: tuidev install --pack herdr"
}

_herdr_first_run_hints() {
    print_info "Prefix is ctrl+b (tmux is ctrl+a). See docs/agent-workflows.md."
    print_info "Optional: herdr integration install claude (and codex): agent state hooks."
    print_info "Agents under sbx strict cannot reach herdr's socket;"
    print_info "  sbx --allow-herdr opens it for agents you trust (herdr panes run unsandboxed)."
    print_info "Remote nodes: herdr machine add HOST (saved sidebar entry; pick its session)."
}

herdr_install() {
    print_header "Pack: herdr"
    local todos_before="$TUIDEV_TODOS"

    # A configs-only run (TUIDEV_CONFIGS_ONLY=1: tuidev check --fix)
    # downloads nothing: without a herdr there is nothing to configure, and
    # Homebrew's stays.
    local kind
    kind="$(herdr_install_kind)"
    if [[ "${TUIDEV_CONFIGS_ONLY:-}" == 1 && ( "$kind" == none || "$kind" == brew ) ]]; then
        if [[ "$kind" == none ]]; then
            print_info "herdr: not installed, and a configs-only run (tuidev check --fix) downloads nothing; tuidev install --pack herdr installs it"
            return 0
        fi
        print_info "herdr: Homebrew's stays for now (a configs-only run downloads nothing); tuidev install --pack herdr switches it to the release binary"
    # The reason a download failed goes in this pack's own warning, once.
    elif ! RELEASE_QUIET=1 herdr_ensure_direct; then
        # Homebrew's herdr is still in place: the rest of the pack runs with it.
        if [[ "$(herdr_install_kind)" == brew ]]; then
            print_warning "herdr: Homebrew's herdr stays for now; its release binary could not be installed: ${HERDR_INSTALL_ERROR:-the download failed} (continuing)"
            print_todo "Switch herdr to its release binary: tuidev install --pack herdr"
        else
            _herdr_not_installed
            return 0
        fi
    fi
    if [[ "${HERDR_INSTALLED_NOW:-false}" == true ]]; then
        tuidev_record_outcome pkg_installed herdr
    else
        tuidev_record_outcome pkg_existing herdr
    fi

    _herdr_install_config
    _herdr_install_detection
    _herdr_install_plugin
    _herdr_install_ghostty_key
    print_info "Run 'herdr' to attach."
    [[ "$HERDR_INSTALLED_NOW" == true ]] && _herdr_first_run_hints
    if [[ -n "$(herdr_systemd_units)" ]]; then
        print_info "Upgrade: tuidev update --packages (it reloads the systemd units that hand over; never herdr update --handoff here)."
    else
        print_info "Upgrade: herdr update --handoff from a shell outside Herdr (or tuidev update --packages)."
    fi
    print_info "After an upgrade: tuidev check names outdated integrations and a stale server."
    herdr_path_note
    herdr_cutover_hint
    # Not "complete" when it left something to do by hand.
    if [[ "$TUIDEV_TODOS" == "$todos_before" ]]; then
        print_success "herdr pack complete"
    else
        print_info "herdr pack done, with the follow-ups above (listed again at the end)"
    fi
}

# The health check's probe (pack_check): herdr on PATH. It has no package
# array (never brew); the health check's herdr section (check_herdr_pack)
# says why it fails (not installed, or installed off PATH) and checks the
# palette key.
herdr_check() { command -v herdr >/dev/null 2>&1; }

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    herdr_install "$@"
fi
