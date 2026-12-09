#!/bin/bash
# ============================================================================
# tuidev uninstaller
# ============================================================================
#
# Reverses a tuidev install using the manifest install.sh wrote
# ($TUIDEV_STATE_DIR/manifest, normally ~/.config/tuidev/manifest). Only what
# that manifest records is removed:
#   - managed blocks (content outside the markers is preserved), plus any
#     tuidev-theme blocks written later by scripts/theme.sh;
#   - helpers under ~/.local/bin (with the agents modules in
#     ~/.local/lib/tuidev), and global git keys tuidev set (only while
#     they still hold tuidev's value);
#   - optionally, config files tuidev created — never one it adopted, never a
#     whole CLI home, so auth and session state (~/.codex/auth.json,
#     ~/.claude/…) always survive. Each removal is backed up first;
#   - optionally, Homebrew formulae and casks tuidev installed (never one you
#     already had). apt/dnf/pacman packages are listed, not removed;
#   - optionally, tools tuidev downloaded (Herdr's release binary), but never
#     one a running server uses: then it prints the command instead;
#   - tuidev's own state dir, except its backups/;
#   - the agents history (${XDG_STATE_HOME:-~/.local/state}/tuidev/agents)
#     only when you say so: a prompt that defaults to keep (never asked with
#     --all or when stdin is not a terminal), or --purge-history.
# One thing is only said, never done: where install.sh changed the login shell
# to zsh, the last lines print the chsh that puts the recorded one back (chsh
# asks for your password, so it is yours to run).
#
# Installs predating the manifest get only the safe subset: managed blocks,
# and helpers still byte-identical to the repo copy. Everything else is listed
# for you to review instead of deleted.
#
# Usage:
#   ./uninstall.sh              # interactive
#   ./uninstall.sh --all        # non-interactive: yes to every step (keeps the history)
#   ./uninstall.sh --dry-run    # preview mutations
#   ./uninstall.sh --purge-history  # also delete the agents history, unasked

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/scripts/lib/ui.sh"
# shellcheck source=scripts/lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/scripts/lib/config_write.sh"
# shellcheck source=scripts/lib/manifest.sh disable=SC1091
. "$SCRIPT_DIR/scripts/lib/manifest.sh"
# shellcheck source=scripts/lib/packs.sh disable=SC1091
. "$SCRIPT_DIR/scripts/lib/packs.sh"
# shellcheck source=scripts/lib/herdr.sh disable=SC1091
. "$SCRIPT_DIR/scripts/lib/herdr.sh"
# shellcheck source=scripts/lib/herdr_core.sh disable=SC1091
. "$SCRIPT_DIR/scripts/lib/herdr_core.sh"
# shellcheck source=scripts/lib/version.sh disable=SC1091
. "$SCRIPT_DIR/scripts/lib/version.sh"

ALL=false
PURGE_HISTORY=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --all)     ALL=true; shift ;;
        --dry-run) export DRY_RUN=true; shift ;;
        --purge-history) PURGE_HISTORY=true; shift ;;
        -h|--help) print_usage "$SCRIPT_DIR/uninstall.sh" "tuidev uninstall"; exit 0 ;;
        *)         die "unknown flag: $1" ;;
    esac
done

# yes_no "question" — true when the answer is y; no answer (EOF) is no.
yes_no() {
    local reply=""
    tuidev_drain_input   # keys typed earlier are not an answer
    read -r -p "$1 (y/N) " -n 1 reply || reply=""
    echo ""
    [[ $reply =~ ^[Yy]$ ]]
}

# ask "question" -> sets ANSWER=y|n. --all answers yes.
ask() {
    if $ALL; then ANSWER=y; return; fi
    if yes_no "$1"; then ANSWER=y; else ANSWER=n; fi
}

# done_msg MSG — report a completed mutation; run_cmd already echoed it in a
# dry run.
done_msg() { [[ "$DRY_RUN" == true ]] || print_success "$1"; }

# each_line TEXT FN — call FN once per non-empty line of TEXT.
each_line() {
    local line
    while IFS= read -r line; do
        [[ -n "$line" ]] && "$2" "$line"
    done <<EOF
$1
EOF
    return 0
}

print_header "tuidev uninstaller"

if tuidev_manifest_present; then
    MANIFEST_MODE=true
    print_info "using install manifest: $TUIDEV_MANIFEST_FILE"
    print_info "  only what this machine recorded installing will be removed"
else
    MANIFEST_MODE=false
    print_warning "no install manifest at $TUIDEV_MANIFEST_FILE"
    print_info "  (install predates the manifest, or was never completed)"
    print_info "  only managed blocks and unmodified tuidev helpers will be removed;"
    print_info "  everything else is listed for you to review"
fi
echo ""

# Read every record up front: the last step removes the manifest itself.
# Newline-delimited strings keep this bash 3.2-clean.
M_BLOCKS="$(tuidev_manifest_values block)"
M_FILES="$(tuidev_manifest_values file)"
M_DIRS="$(tuidev_manifest_values dir)"
M_GIT="$(tuidev_manifest_values gitconfig)"
M_FORMULAE="$(tuidev_manifest_values formula)"
M_CASKS="$(tuidev_manifest_values cask)"
# Herdr's binary and herdr-core (its binary or link, `hc`, and on macOS its
# bundle dir) are `tool`s: removed only in their own optional step. Installs
# of Herdr from before that recorded it as a `file`, so those records move over.
M_TOOLS="$(printf '%s\n%s\n' "$(tuidev_manifest_values tool)" \
    "$(printf '%s\n' "$M_FILES" | grep -x '.*/bin/herdr' || true)" | awk 'NF && !seen[$0]++')"
M_FILES="$(printf '%s\n' "$M_FILES" | grep -vx '.*/bin/herdr' || true)"
# The login shell from before install.sh's chsh (one record; the first counts).
M_SHELL="$(tuidev_manifest_values shell)"
M_SHELL="${M_SHELL%%$'\n'*}"

ask "continue?"
[[ "$ANSWER" == "y" ]] || { echo "cancelled."; exit 0; }

# ---------------------------------------------------------------------------
# 1. Managed blocks and git keys — surgical, so never optional.
# ---------------------------------------------------------------------------

print_header "removing tuidev managed blocks and settings"

# A file whose markers do not pair up is left as it is: remove_managed_block
# has said so and how to fix it, and the uninstall goes on.
_remove_block() { remove_managed_block "$1" "$2" || return 0; }

# Records are `<block_id> <path>`; the id has no spaces, the path may.
_remove_block_record() { _remove_block "${1#* }" "${1%% *}"; }

if $MANIFEST_MODE; then
    each_line "$M_BLOCKS" _remove_block_record
else
    _remove_block "$HOME/.zshrc"                 tuidev-zshrc
    _remove_block "$HOME/.zshrc"                 tuidev-sandbox-path
    _remove_block "$HOME/.config/starship.toml"  tuidev-starship
    _remove_block "$HOME/.config/tmux/tmux.conf" tuidev-tmux
fi

# Theme blocks are stripped in both modes: scripts/theme.sh writes them after
# install without manifest recording. A no-op where they are absent.
_remove_block "$HOME/.config/tmux/tmux.conf" tuidev-theme
_remove_block "$HOME/.config/tmux/theme.conf" tuidev-theme
_remove_block "$HOME/.config/ghostty/config" tuidev-theme
_remove_block "$HOME/.config/starship.toml"  tuidev-theme
_remove_block "$HOME/.config/herdr/config.toml" tuidev-theme
_remove_block "$HOME/.config/herdr/config.toml" tuidev-keys
_remove_block "$HOME/.config/herdr/config.toml" tuidev-sidebar

# Records are `<key> <value>`. A key the user has since changed is theirs now.
# Install checked with --includes (is the key set anywhere the user's global
# config reaches?); this check deliberately reads without includes, because
# `--unset` edits only the global file itself: remove our line when that file
# still holds exactly what we wrote, whatever an included file says.
_unset_git_record() {
    local key="${1%% *}" value="${1#* }"
    command_exists git || return 0
    # Each global file on its own: tuidev's value may sit in git's XDG file
    # (written there when ~/.gitconfig did not exist), which --global --get
    # does not read once ~/.gitconfig does. Only a single value that is still
    # tuidev's goes.
    local f files=()
    if [[ -n "${GIT_CONFIG_GLOBAL:-}" ]]; then
        files=("$GIT_CONFIG_GLOBAL")
    else
        files=("$HOME/.gitconfig")
        f="${XDG_CONFIG_HOME:-$HOME/.config}/git/config"
        [[ "$f" -ef "${files[0]}" ]] || files+=("$f")
    fi
    for f in "${files[@]}"; do
        [[ -f "$f" ]] || continue
        [[ "$(git config --file "$f" --no-includes --get-all "$key" 2>/dev/null)" == "$value" ]] || continue
        run_cmd git config --file "$f" --unset "$key" || continue
        done_msg "unset git $key"
    done
}
each_line "$M_GIT" _unset_git_record

# ---------------------------------------------------------------------------
# 2. Helpers in ~/.local/bin, and the modules agents loads.
# ---------------------------------------------------------------------------

print_header "removing tuidev helpers"

# Release a keep-awake hold `agents` started before the helper goes away,
# stop the link watcher and then close the tunnels (each is an ssh of its own
# that would stay; the watcher first, or it could open one more), and put the
# MCP servers it made lazy back in front: their configs name mcp-lazy, which
# goes too.
if [[ -x "$HOME/.local/bin/agents" ]]; then
    run_cmd "$HOME/.local/bin/agents" awake off || true
    if [[ -f "$HOME/Library/LaunchAgents/dev.tuidev.link.plist" ]]; then
        run_cmd launchctl bootout "gui/$(id -u)/dev.tuidev.link" 2>/dev/null || true
    fi
    run_cmd "$HOME/.local/bin/agents" forward close --all || true
    if [[ -x "$HOME/.local/bin/mcp-lazy" ]]; then
        run_cmd "$HOME/.local/bin/agents" mcp eager --all \
            || print_warning "some MCP servers still name $HOME/.local/bin/mcp-lazy: agents mcp eager NAME, or edit their configs"
    fi
fi

# The cooling pack's fan daemon runs as root: its own root-owned binary
# stops it (handing the fans back to macOS) and removes it, with one sudo.
if [[ -f /Library/LaunchDaemons/dev.tuidev.fan.plist && -x /Library/PrivilegedHelperTools/dev.tuidev.fan ]]; then
    if sudo -n true 2>/dev/null || [[ -t 0 ]]; then
        run_cmd sudo /Library/PrivilegedHelperTools/dev.tuidev.fan uninstall \
            || print_warning "the fan daemon is still installed: sudo /Library/PrivilegedHelperTools/dev.tuidev.fan uninstall"
    else
        print_warning "the fan daemon needs root to remove: sudo /Library/PrivilegedHelperTools/dev.tuidev.fan uninstall"
    fi
fi

# Herdr keeps a linked plugin by its path: unlinked before its files go.
if [[ -d "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link" ]]; then
    herdr_bin="$(herdr_direct_path)"; [[ -x "$herdr_bin" ]] || herdr_bin="herdr"
    if command_exists "$herdr_bin"; then
        if [[ "$DRY_RUN" == true ]]; then
            run_cmd "$herdr_bin" plugin unlink tuidev.link
        elif ! hp_out="$("$herdr_bin" plugin unlink tuidev.link 2>&1 < /dev/null)"; then
            # Herdr answers in JSON; its plugin list lives in the server.
            case "$hp_out" in
                *server_not_running*) print_info "no Herdr server is running to unlink the tuidev.link plugin from; if a server you start still lists it: herdr plugin unlink tuidev.link" ;;
                *not_found*|*"not linked"*|*"no plugin"*) ;;
                *) print_warning "herdr plugin unlink tuidev.link failed: $(printf '%s' "$hp_out" | head -n 1)" ;;
            esac
        fi
    fi
fi
# The agent detection overrides tuidev wrote (their first line says so);
# a running server goes back to Herdr's own manifests.
herdr_bin="$(herdr_direct_path)"; [[ -x "$herdr_bin" ]] || herdr_bin="herdr"
herdr_detection_remove_all "$herdr_bin"

_remove_helper() {
    case "$1" in "$HOME/.local/bin/"*|"$TUIDEV_LIB_DIR/"*) ;; *) return 0 ;; esac
    [[ -e "$1" || -L "$1" ]] || return 0
    # The prompt's shell link, only while it is one tuidev makes (a file or
    # link of yours put there since stays).
    if [[ "$1" == "$HOME/.local/bin/tuidev-sh" ]]; then
        case "$(readlink "$1" 2>/dev/null)" in
            /bin/dash|/bin/sh) ;;
            *) print_info "kept $1 (not tuidev's link)"; return 0 ;;
        esac
    fi
    run_cmd rm -f "$1"
    done_msg "removed $1"
}

# The module directories, once their files are gone (only empty ones).
_remove_lib_dirs() {
    local d
    [[ "$DRY_RUN" != true ]] || return 0
    for d in "$TUIDEV_LIB_DIR/agents/awk" "$TUIDEV_LIB_DIR"/agents/themes/* "$TUIDEV_LIB_DIR/agents/themes" \
             "$TUIDEV_LIB_DIR/agents" "$TUIDEV_LIB_DIR/fan" "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link" \
             "$TUIDEV_LIB_DIR/herdr-plugins" "$TUIDEV_LIB_DIR"; do
        [[ -d "$d" ]] && rmdir "$d" 2>/dev/null && done_msg "removed $d"
    done
    return 0
}

# _remove_if_ours FILE REPO_COPY — without a record, remove FILE only while it
# is still exactly the repo's copy.
_remove_if_ours() {
    if [[ -f "$1" ]] && cmp -s "$1" "$2"; then
        _remove_helper "$1"
    elif [[ -e "$1" ]]; then
        print_info "kept $1 (differs from the repo copy — review it yourself)"
    fi
}

if $MANIFEST_MODE; then
    each_line "$M_FILES" _remove_helper
else
    # Without a record, remove a helper only if it is still exactly ours.
    for pair in "sbx:bin/sbx" "notify.sh:scripts/notify.sh" "agents:bin/agents" "mcp-lazy:bin/mcp-lazy" "secret:bin/secret" "tuidev:bin/tuidev"; do
        _remove_if_ours "$HOME/.local/bin/${pair%%:*}" "$SCRIPT_DIR/${pair#*:}"
    done
    while IFS= read -r src; do
        _remove_if_ours "$TUIDEV_LIB_DIR/agents/${src#"$SCRIPT_DIR/lib/agents/"}" "$src"
    done < <(find "$SCRIPT_DIR/lib/agents" -type f | LC_ALL=C sort)
    for src in "$SCRIPT_DIR"/configs/themes/*/palette.toml; do
        _remove_if_ours "$TUIDEV_LIB_DIR/agents/themes/${src#"$SCRIPT_DIR/configs/themes/"}" "$src"
    done
    for src in "$SCRIPT_DIR"/configs/herdr/plugins/tuidev-link/*; do
        _remove_if_ours "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link/${src##*/}" "$src"
    done
    # The prompt's shell link, while it is still one tuidev makes.
    _remove_helper "$HOME/.local/bin/tuidev-sh"
fi
_remove_lib_dirs

# The SwiftBar plugin only calls `agents`, so it goes with it: left behind, it
# would show "not on PATH" on every refresh.
_remove_swiftbar_plugin() {
    case "${1##*/}" in agents.*.sh) ;; *) return 0 ;; esac
    [[ -f "$1" ]] && grep -q 'agents' "$1" 2>/dev/null || return 0
    run_cmd rm -f "$1"
    done_msg "removed $1"
}
swiftbar_dir="${XDG_CONFIG_HOME:-$HOME/.config}/swiftbar/plugins"
if $MANIFEST_MODE; then
    each_line "$M_FILES" _remove_swiftbar_plugin
else
    for f in "$swiftbar_dir"/agents.*.sh; do
        [[ -f "$f" ]] && cmp -s "$f" "$SCRIPT_DIR/configs/swiftbar/agents.10s.sh" && _remove_swiftbar_plugin "$f"
    done
fi
# The sampler's, the memory guard's, the link watcher's, herdr-core's and
# SwiftBar's login LaunchAgents only run `agents` too: unloaded and removed with it, or
# launchd would retry a missing command at every login. (test_contract.sh
# fails until each configs/agents/*.plist is named here.)
for agent_label in dev.tuidev.sample dev.tuidev.memguard dev.tuidev.link dev.tuidev.hc dev.tuidev.swiftbar; do
    agent_plist="$HOME/Library/LaunchAgents/$agent_label.plist"
    if [[ ! -f "$agent_plist" ]] || ! grep -q 'agents' "$agent_plist" 2>/dev/null; then continue; fi
    run_cmd launchctl bootout "gui/$(id -u)/$agent_label" 2>/dev/null || true
    run_cmd rm -f "$agent_plist"
    done_msg "removed $agent_plist"
done
# The systemd user units (Linux) run `agents` the same way: the sampler's
# timer and service, the memory guard's service and herdr-core's timer and
# service. What is enabled is disabled and stopped: a timer (its service is a
# one-shot run), the guard's service. herdr-core's service is never stopped:
# the core runs in a unit of its own and stays up, as on macOS.
# (test_contract.sh fails until each configs/agents/*.timer and *.service is
# named here.)
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
units_gone=false
for unit in tuidev-sample.timer tuidev-memguard.service tuidev-hc.timer; do
    case "$unit" in
        *.timer) unit_files="$unit ${unit%.timer}.service" unit_wants=timers.target.wants ;;
        *)       unit_files="$unit" unit_wants=default.target.wants ;;
    esac
    unit_any=false
    for f in $unit_files; do [[ ! -f "$unit_dir/$f" ]] || unit_any=true; done
    $unit_any || continue
    if command -v systemctl >/dev/null 2>&1; then
        run_cmd systemctl --user disable --now "$unit" 2>/dev/null || true
    fi
    # Without a user bus (a root shell) the disable did nothing: its link goes too.
    [[ ! -L "$unit_dir/$unit_wants/$unit" ]] || run_cmd rm -f "$unit_dir/$unit_wants/$unit"
    for f in $unit_files; do
        grep -q 'tuidev' "$unit_dir/$f" 2>/dev/null || continue
        run_cmd rm -f "$unit_dir/$f"
        done_msg "removed $unit_dir/$f"
    done
    units_gone=true
done
if $units_gone && command -v systemctl >/dev/null 2>&1; then
    run_cmd systemctl --user daemon-reload 2>/dev/null || true
fi
# Unset SwiftBar's plugin folder only if it is still ours and now empty.
if is_macos && [[ "$(defaults read com.ameba.SwiftBar PluginDirectory 2>/dev/null)" == "$swiftbar_dir" ]] \
   && [[ -z "$(ls -A "$swiftbar_dir" 2>/dev/null)" ]]; then
    run_cmd defaults delete com.ameba.SwiftBar PluginDirectory
    done_msg "reset SwiftBar's plugin folder"
fi

# ---------------------------------------------------------------------------
# 3. Optional: config files tuidev created (backed up first).
# ---------------------------------------------------------------------------

# Backups go to TUIDEV_BACKUP_DIR, which step 6 keeps. The prefix encodes the
# full path so two same-named files (~/.codex/config.toml,
# ~/.config/herdr/config.toml) never share a backup slot.
_remove_config_path() {
    local path="$1"
    case "$path" in
        "$HOME/.local/bin/"*|"$TUIDEV_LIB_DIR/"*|"$TUIDEV_STATE_DIR"/*) return 0 ;;   # steps 2 and 6
        # Herdr detection overrides go by their marker (step 2), never by record:
        # one whose marker line you deleted is yours.
        "$(herdr_detection_dir)/"*) return 0 ;;
    esac
    [[ -e "$path" ]] || return 0
    local rel="${path#"$HOME"/}"
    if ! tuidev_backup "$path" "uninstall-$(printf '%s' "$rel" | tr '/' '_')" >/dev/null; then
        print_warning "could not back up $path to $TUIDEV_BACKUP_DIR, so it was kept (remove it yourself once it is saved)"
        return 0
    fi
    run_cmd rm -rf "$path"
    done_msg "removed $path"
}

ask "also remove config files tuidev created (nvim, ghostty, AI CLI settings, …)?"
if [[ "$ANSWER" == "y" ]]; then
    if $MANIFEST_MODE; then
        each_line "$M_FILES" _remove_config_path
        each_line "$M_DIRS"  _remove_config_path
        # LazyVim's plugin/state cache exists only because tuidev placed the
        # config; nvim rebuilds it on next launch.
        if tuidev_manifest_has dir "$HOME/.config/nvim" \
           || tuidev_manifest_has file "$HOME/.config/nvim/init.lua"; then
            run_cmd rm -rf "$HOME/.local/share/nvim" "$HOME/.local/state/nvim" "$HOME/.cache/nvim"
            done_msg "cleared nvim state/cache"
        fi
    else
        print_info "no manifest, so nothing is deleted. Paths tuidev may have written:"
        for path in "$HOME/.config/nvim" "$HOME/.config/ghostty/config" \
                    "$HOME/.hammerspoon/init.lua" "$HOME/.claude/settings.json" \
                    "$HOME/.codex/config.toml" "$HOME/.config/opencode" \
                    "$HOME/.config/herdr/config.toml" "$HOME/.config/agents.conf"; do
            [[ -e "$path" ]] && print_info "    $path"
        done
    fi
fi

# ---------------------------------------------------------------------------
# 4. Optional: packages.
# ---------------------------------------------------------------------------

_purge_formula() {
    brew list --formula "$1" >/dev/null 2>&1 || return 0
    run_cmd brew uninstall "$1" || print_warning "failed: $1"
}
_purge_cask() {
    brew list --cask "$1" >/dev/null 2>&1 || return 0
    run_cmd brew uninstall --cask "$1" || print_warning "failed: $1"
}

# System packages need root; list them rather than escalate on our own.
_print_system_packages() {
    local mgr pkgs cmd
    for mgr in apt dnf pacman; do
        pkgs="$(tuidev_manifest_values "$mgr" | tr '\n' ' ')"
        [[ -n "${pkgs// /}" ]] || continue
        case "$mgr" in
            apt)    cmd="sudo apt-get remove" ;;
            dnf)    cmd="sudo dnf remove" ;;
            pacman) cmd="sudo pacman -R" ;;
        esac
        print_info "installed via $mgr — remove them yourself if you like:"
        print_info "    $cmd ${pkgs% }"
    done
}

# No manifest: offer (never run) a brew command for the pack packages that
# happen to be installed — they may well predate tuidev.
_print_legacy_brew_candidates() {
    local pack item formulae="" casks=""
    for pack in "${TUIDEV_BUILTIN_PACKS[@]}" "${TUIDEV_VALID_PACKS[@]}"; do
        while IFS= read -r item; do
            case "$formulae " in *" $item "*) continue ;; esac   # mosh is in two packs
            brew list --formula "$item" >/dev/null 2>&1 && formulae="$formulae $item"
        done < <(pack_array "$pack" formulae)
        while IFS= read -r item; do
            brew list --cask "$item" >/dev/null 2>&1 && casks="$casks $item"
        done < <(pack_array "$pack" casks)
    done
    print_info "no manifest, so no package is removed. Installed packages tuidev packs use"
    print_info "(some may predate tuidev — keep what you use):"
    [[ -n "$formulae" ]] && print_info "    brew uninstall$formulae"
    [[ -n "$casks" ]]    && print_info "    brew uninstall --cask$casks"
    return 0
}

ask "also uninstall the Homebrew formulae and casks tuidev installed?"
if [[ "$ANSWER" == "y" ]]; then
    if ! command_exists brew; then
        print_info "Homebrew not found — nothing to purge"
    elif $MANIFEST_MODE; then
        print_info "purging only the packages recorded in the manifest"
        each_line "$M_FORMULAE" _purge_formula
        each_line "$M_CASKS"    _purge_cask
    else
        _print_legacy_brew_candidates
    fi
    _print_system_packages
fi

# ---------------------------------------------------------------------------
# 5. Optional: tools tuidev downloaded (Herdr's release binary, herdr-core).
# ---------------------------------------------------------------------------

# Never one a Herdr server or a herdr-core core runs from (or one that can't
# be told apart from it): removing it would leave that server's next start,
# and every client, without a binary. Then only the command is printed.
# herdr-core's records (scripts/lib/herdr_core.sh) include a link and, on
# macOS, its bundle dir; `hc` and the bundle go only once its binary has.
# _tool_tree PATH: PATH is a tree reltree.sh unpacked, recorded as a tool:
# under this data dir's tuidev/, or under a tuidev/ dir of a data dir the
# install had (XDG_DATA_HOME set differently then).
_tool_tree() {
    case "$1" in
        "${XDG_DATA_HOME:-$HOME/.local/share}"/tuidev/?*) return 0 ;;
        */tuidev/*/*) return 1 ;;
        /?*/tuidev/?*) grep -qxF -- "$1" <<< "$M_TOOLS" ;;
        *) return 1 ;;
    esac
}
# _tool_link LINK: LINK points into one of those trees.
_tool_link() {
    local t tree
    t="$(readlink "$1")"
    case "$t" in "${XDG_DATA_HOME:-$HOME/.local/share}"/tuidev/?*) return 0 ;; esac
    while IFS= read -r tree; do
        if [[ -n "$tree" ]] && _tool_tree "$tree"; then
            case "$t" in "$tree"/?*) return 0 ;; esac
        fi
    done <<< "$M_TOOLS"
    return 1
}
_remove_tool() {
    local path="$1"
    if herdr_core_is_tool "$path"; then
        herdr_core_remove_tool "$path"
        return 0
    fi
    # A tree unpacked from a release (hunk, nvim: reltree.sh) and its links.
    if [[ -d "$path" && ! -L "$path" ]]; then
        if _tool_tree "$path"; then run_cmd rm -rf "$path"; done_msg "removed $path"; else _tool_not_ours "$path"; fi
        return 0
    fi
    if [[ -L "$path" ]]; then
        if _tool_link "$path"; then run_cmd rm -f "$path"; done_msg "removed $path"; else _tool_not_ours "$path"; fi
        return 0
    fi
    # The only tool recorded as a plain file is Herdr's release binary; any
    # other plain file at a recorded path (a link of ours the user replaced,
    # say with an AppImage) is theirs now.
    [[ -f "$path" && "${path##*/}" == herdr ]] || { _tool_not_ours "$path"; return 0; }
    if herdr_server_uses "$path"; then
        print_warning "kept $path: a Herdr server runs from it. Once you have stopped it (herdr server stop ends its panes): rm $path"
        return 0
    fi
    run_cmd rm -f "$path"
    done_msg "removed $path"
}
# _tool_not_ours PATH: a recorded path that holds something tuidev did not put
# there any more; it is left alone and said so.
_tool_not_ours() {
    [[ -e "$1" || -L "$1" ]] && print_info "kept $1 (not tuidev's any more)"
    return 0
}
_print_kept_tool() {
    if herdr_core_is_tool "$1"; then
        :
    elif [[ -L "$1" ]]; then
        _tool_link "$1" || { _tool_not_ours "$1"; return 0; }
    elif [[ -d "$1" ]]; then
        _tool_tree "$1" || { _tool_not_ours "$1"; return 0; }
    elif [[ -f "$1" && "${1##*/}" != herdr ]]; then
        _tool_not_ours "$1"; return 0
    fi
    if [[ -d "$1" && ! -L "$1" ]]; then
        print_info "kept $1 (rm -rf $1 removes it)"
    elif [[ -f "$1" || -L "$1" ]]; then
        print_info "kept $1 (rm $1 removes it)"
    fi
    return 0
}

if [[ -n "$M_TOOLS" ]]; then
    ask "also remove the tools tuidev downloaded ($(printf '%s\n' "$M_TOOLS" | tr '\n' ' ' | sed 's/ $//'))?"
    if [[ "$ANSWER" == "y" ]]; then
        each_line "$M_TOOLS" _remove_tool
    else
        each_line "$M_TOOLS" _print_kept_tool
    fi
fi

# ---------------------------------------------------------------------------
# 6. tuidev's own state — everything but backups/.
# ---------------------------------------------------------------------------

if [[ -d "$TUIDEV_STATE_DIR" ]]; then
    print_info "removing $TUIDEV_STATE_DIR (profile, manifest, env, theme, …) — keeping backups/"
    for entry in "$TUIDEV_STATE_DIR"/* "$TUIDEV_STATE_DIR"/.[!.]*; do
        [[ -e "$entry" && "$entry" != "$TUIDEV_BACKUP_DIR" ]] || continue
        run_cmd rm -rf "$entry"
    done
    [[ "$DRY_RUN" == true ]] || rmdir "$TUIDEV_STATE_DIR" 2>/dev/null || true
fi

# The update check's cache, and the releases get.sh unpacked: both are
# tuidev's alone. A git clone is yours and stays. This script may be running
# from one of those releases; bash has it open, so it finishes all the same.
# The cache's files are the ones bin/tuidev writes (test_contract.sh keeps
# the names in step).
_tuidev_cache="${XDG_CACHE_HOME:-$HOME/.cache}/tuidev"
for entry in "$_tuidev_cache"/latest "$_tuidev_cache"/latest.[0-9]* "$_tuidev_cache"/notified; do
    [[ ! -f "$entry" ]] || run_cmd rm -f "$entry"
done
# The check's lock and its claim, and a record per release notified
# (directories up to 3.24.0, files since).
for entry in "$_tuidev_cache"/lock "$_tuidev_cache"/lock.claim "$_tuidev_cache"/notified.[0-9]*; do
    [[ ! -e "$entry" ]] || run_cmd rm -rf "$entry"
done
[[ "$DRY_RUN" == true ]] || rmdir "$_tuidev_cache" 2>/dev/null || true
_tuidev_home="${TUIDEV_HOME:-${XDG_DATA_HOME:-$HOME/.local/share}/tuidev}"
# Run from a release: the home that release lives in, whatever TUIDEV_HOME says today.
! tuidev_release_home "$SCRIPT_DIR" || _tuidev_home="$REPLY"
if [[ -L "$_tuidev_home/current" && -d "$_tuidev_home/versions" ]]; then
    run_cmd rm -rf "$_tuidev_home/versions"
    run_cmd rm -f "$_tuidev_home/current" "$_tuidev_home/previous"
    [[ "$DRY_RUN" == true ]] || rmdir "$_tuidev_home" 2>/dev/null || true
    done_msg "removed the tuidev releases in $_tuidev_home"
fi

# ---------------------------------------------------------------------------
# 7. Optional: the agents history (data, so kept unless you say otherwise).
# ---------------------------------------------------------------------------

# Only this one directory, only inside $HOME, and never through a symlink.
# --all does not imply it: the history is yours, not tuidev's config.
_purge_agents_history() {
    local dir="${XDG_STATE_HOME:-$HOME/.local/state}/tuidev/agents" real home purge=$PURGE_HISTORY
    [[ -d "$dir" || -L "$dir" ]] || return 0
    if [[ -L "$dir" ]]; then
        print_warning "kept $dir (a symlink: remove it yourself if you like)"; return 0
    fi
    real="$(cd -P "$dir" 2>/dev/null && pwd -P)" || return 0
    home="$(cd -P "$HOME" 2>/dev/null && pwd -P)" || return 0
    case "$real" in
        "$home"/?*/tuidev/agents) ;;
        *) print_warning "kept $dir (resolves outside $HOME)"; return 0 ;;
    esac
    if ! $purge && ! $ALL && [[ -t 0 ]] && yes_no "also delete the agents history in $dir?"; then
        purge=true
    fi
    if ! $purge; then
        print_info "kept the agents history: $dir (--purge-history deletes it)"
        return 0
    fi
    run_cmd rm -rf "$real"
    [[ "$DRY_RUN" == true ]] || rmdir "${real%/*}" 2>/dev/null || true
    done_msg "removed the agents history: $dir"
}
_purge_agents_history

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------

print_header "Uninstall complete"
printf '%b\n' "${GREEN}What was removed:${NC}
  - tuidev managed blocks and the global git keys tuidev set (if unchanged)
  - tuidev helpers under ~/.local/bin, and the agents modules in ~/.local/lib/tuidev
  - $TUIDEV_STATE_DIR (profile, manifest, env, theme state)
  - the releases get.sh downloaded (a git clone is yours and stays) and the
    update check's cache
  - (optional) config files tuidev created, the brew packages it installed,
    and the tools it downloaded (Herdr's binary, unless a server runs from it)

${CYAN}What was preserved:${NC}
  - Backups of everything removed or overwritten: $TUIDEV_BACKUP_DIR
  - Your own edits outside the managed blocks, and any config tuidev adopted
  - CLI auth and session state, your git config, ssh keys, shell history
  - The agents history, unless you chose to delete it
  - Your login shell: uninstall never runs chsh (if the install changed it,
    the command that puts it back follows)"

# The login shell: install.sh made it zsh and recorded what it was. Said last,
# so it is not lost in the scroll, and only said: chsh asks for a password.
# Nothing while the login shell is no longer a zsh (a shell you chose since is
# yours) or is the recorded one again.
_login_shell_hint() {
    local prev="$1" now
    case "$prev" in /*) ;; *) return 0 ;; esac
    now="$(tuidev_login_shell)"
    [[ "${now##*/}" == zsh && "$now" != "$prev" ]] || return 0
    echo ""
    if [[ -x "$prev" ]]; then
        print_info "Your login shell is still zsh ($now): the install changed it from $prev. To put it back:"
        print_info "    chsh -s $prev"
    else
        print_info "Your login shell is still zsh ($now): the install changed it from $prev, which is no longer on this machine."
        print_info "    chsh -s PATH sets another one from /etc/shells"
    fi
}
_login_shell_hint "$M_SHELL"
