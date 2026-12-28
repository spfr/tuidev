#!/usr/bin/env bash
# ============================================================================
# tuidev - Selective bundle / pack remover (`tuidev remove`)
# ============================================================================
# Removes one or more bundles or packs recorded on this machine without
# uninstalling the rest of tuidev. bash 3.2-clean.
#
# Usage:
#   tuidev remove <NAME>... [--dry-run] [--yes] [--force]
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/lib/config_write.sh"
# shellcheck source=lib/manifest.sh disable=SC1091
. "$SCRIPT_DIR/lib/manifest.sh"
# shellcheck source=lib/packs.sh disable=SC1091
. "$SCRIPT_DIR/lib/packs.sh"
# shellcheck source=lib/lock.sh disable=SC1091
. "$SCRIPT_DIR/lib/lock.sh"
# shellcheck source=lib/herdr.sh disable=SC1091
. "$SCRIPT_DIR/lib/herdr.sh"
# shellcheck source=lib/herdr_core.sh disable=SC1091
. "$SCRIPT_DIR/lib/herdr_core.sh"

ASSUME_YES=false
FORCE=false
TARGETS=()

usage() {
    cat <<EOF
Usage: tuidev remove <NAME>... [OPTIONS]

Remove one or more bundles or packs without removing the rest of tuidev.
Shared packs still required by another active bundle are kept unless --force
is passed. Homebrew packages installed for removed packs are listed as hints,
never uninstalled automatically.

Options:
  --dry-run, -n   Preview what would be removed without making changes
  --yes, -y       Skip the confirmation prompt
  --force         Also remove shared packs still required by active bundles
  -h, --help      Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run|-n) DRY_RUN=true; shift ;;
        --yes|-y)     ASSUME_YES=true; shift ;;
        --force)      FORCE=true; shift ;;
        -h|--help)    usage; exit 0 ;;
        --)
            shift
            while [[ $# -gt 0 ]]; do TARGETS+=("$1"); shift; done
            ;;
        -*)
            print_error "Unknown option: $1"
            usage
            exit 2
            ;;
        *)
            TARGETS+=("$1"); shift ;;
    esac
done

if [[ ${#TARGETS[@]} -eq 0 ]]; then
    usage >&2
    exit 2
fi

if ! declare -F tuidev_is_valid_bundle >/dev/null 2>&1 \
   || ! declare -F tuidev_bundle_packs >/dev/null 2>&1 \
   || ! declare -F tuidev_profile_remove_bundle >/dev/null 2>&1; then
    die "scripts/lib/profile.sh is missing bundle helpers (tuidev_is_valid_bundle, tuidev_bundle_packs, tuidev_profile_remove_bundle)"
fi

_is_builtin_pack() {
    case "$1" in
        core|remote|sandbox|ui|extras) return 0 ;;
        *) return 1 ;;
    esac
}

_list_has() {
    local needle="$1"
    shift
    local item
    for item in "$@"; do
        [[ "$item" == "$needle" ]] && return 0
    done
    return 1
}

_done_msg() { [[ "$DRY_RUN" == true ]] || print_success "$1"; }

_remove_file_if_present() {
    local path="$1"
    if [[ -e "$path" || -L "$path" ]]; then
        run_cmd rm -f "$path"
        _done_msg "removed $path"
    fi
    if tuidev_manifest_has file "$path"; then
        run_cmd tuidev_manifest_drop file "$path"
    fi
}

_remove_block_and_record() {
    local path="$1" id="$2"
    remove_managed_block "$path" "$id" || true
    if tuidev_manifest_has block "$id $path"; then
        run_cmd tuidev_manifest_drop block "$id" "$path"
    fi
}

_unset_git_record() {
    local key="${1%% *}" value="${1#* }"
    local f files=()
    if command_exists git; then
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
            _done_msg "unset git $key"
        done
    fi
    run_cmd tuidev_manifest_drop gitconfig "$key" "$value"
}

_remove_launchagent() {
    local label="$1" plist="$HOME/Library/LaunchAgents/$1.plist"
    if [[ -f "$plist" ]] && grep -q 'agents' "$plist" 2>/dev/null; then
        run_cmd launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
        run_cmd rm -f "$plist"
        _done_msg "removed $plist"
    fi
    if tuidev_manifest_has file "$plist"; then
        run_cmd tuidev_manifest_drop file "$plist"
    fi
}

_remove_systemd_unit() {
    local unit="$1" unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    local unit_files unit_wants unit_any=false f
    case "$unit" in
        *.timer) unit_files="$unit ${unit%.timer}.service"; unit_wants=timers.target.wants ;;
        *)       unit_files="$unit"; unit_wants=default.target.wants ;;
    esac
    for f in $unit_files; do
        [[ -f "$unit_dir/$f" ]] && unit_any=true
    done
    if $unit_any; then
        if command_exists systemctl; then
            run_cmd systemctl --user disable --now "$unit" 2>/dev/null || true
        fi
        if [[ -L "$unit_dir/$unit_wants/$unit" ]]; then
            run_cmd rm -f "$unit_dir/$unit_wants/$unit"
        fi
        for f in $unit_files; do
            if [[ -f "$unit_dir/$f" ]] && grep -q 'tuidev' "$unit_dir/$f" 2>/dev/null; then
                run_cmd rm -f "$unit_dir/$f"
                _done_msg "removed $unit_dir/$f"
            fi
        done
        if command_exists systemctl; then
            run_cmd systemctl --user daemon-reload 2>/dev/null || true
        fi
    fi
    for f in $unit_files; do
        if tuidev_manifest_has file "$unit_dir/$f"; then
            run_cmd tuidev_manifest_drop file "$unit_dir/$f"
        fi
    done
}

# Load profile & manifest snapshot.
load_tuidev_profile || true
M_BLOCKS="$(tuidev_manifest_values block)"
M_FILES="$(tuidev_manifest_values file)"
M_GIT="$(tuidev_manifest_values gitconfig)"
M_FORMULAE="$(tuidev_manifest_values formula)"
M_CASKS="$(tuidev_manifest_values cask)"

REMOVE_BUNDLES=()
CANDIDATE_PACKS=()

for target in "${TARGETS[@]}"; do
    if tuidev_is_valid_bundle "$target"; then
        if [[ ${#REMOVE_BUNDLES[@]} -eq 0 ]] || ! _list_has "$target" "${REMOVE_BUNDLES[@]}"; then
            REMOVE_BUNDLES+=("$target")
        fi
        while IFS= read -r p; do
            [[ -n "$p" ]] || continue
            if [[ ${#CANDIDATE_PACKS[@]} -eq 0 ]] || ! _list_has "$p" "${CANDIDATE_PACKS[@]}"; then
                CANDIDATE_PACKS+=("$p")
            fi
        done < <(tuidev_bundle_packs "$target")
    elif _is_builtin_pack "$target" || tuidev_is_valid_pack "$target"; then
        if [[ ${#CANDIDATE_PACKS[@]} -eq 0 ]] || ! _list_has "$target" "${CANDIDATE_PACKS[@]}"; then
            CANDIDATE_PACKS+=("$target")
        fi
    else
        print_error "Unknown bundle or pack: $target"
        exit 2
    fi
done

# Compute remaining active bundles (those not being removed right now).
REMAINING_BUNDLES=()
for b in ${TUIDEV_BUNDLES_ARR[@]+"${TUIDEV_BUNDLES_ARR[@]}"}; do
    [[ -n "$b" ]] || continue
    if [[ ${#REMOVE_BUNDLES[@]} -eq 0 ]] || ! _list_has "$b" "${REMOVE_BUNDLES[@]}"; then
        REMAINING_BUNDLES+=("$b")
    fi
done

# Shared-pack protection: keep packs still required by any remaining active bundle
# unless --force is supplied.
REMOVE_PACKS=()
KEPT_SHARED=()
for p in ${CANDIDATE_PACKS[@]+"${CANDIDATE_PACKS[@]}"}; do
    owners=""
    for b in ${REMAINING_BUNDLES[@]+"${REMAINING_BUNDLES[@]}"}; do
        if grep -qxF "$p" <<<"$(tuidev_bundle_packs "$b")"; then
            owners="${owners:+$owners, }$b"
        fi
    done
    if [[ -n "$owners" && "$FORCE" != true ]]; then
        KEPT_SHARED+=("$p ($owners)")
    else
        REMOVE_PACKS+=("$p")
    fi
done

# Snapshot which packs remain active after this removal.
ACTIVE_BEFORE=()
while IFS= read -r p; do
    [[ -n "$p" ]] && ACTIVE_BEFORE+=("$p")
done < <(tuidev_active_packs)

_pack_remaining() {
    local name="$1"
    if [[ ${#REMOVE_PACKS[@]} -gt 0 ]] && _list_has "$name" "${REMOVE_PACKS[@]}"; then
        return 1
    fi
    if [[ ${#ACTIVE_BEFORE[@]} -gt 0 ]] && _list_has "$name" "${ACTIVE_BEFORE[@]}"; then
        return 0
    fi
    return 1
}

_will_remove_pack() {
    [[ ${#REMOVE_PACKS[@]} -gt 0 ]] && _list_has "$1" "${REMOVE_PACKS[@]}"
}

print_header "tuidev remove"
[[ "$DRY_RUN" == true ]] && print_info "Mode: dry-run (nothing will be changed)"
if [[ ${#REMOVE_BUNDLES[@]} -gt 0 ]]; then
    print_info "Bundles to remove: ${REMOVE_BUNDLES[*]}"
fi
if [[ ${#REMOVE_PACKS[@]} -gt 0 ]]; then
    print_info "Packs to remove:   ${REMOVE_PACKS[*]}"
fi
for line in ${KEPT_SHARED[@]+"${KEPT_SHARED[@]}"}; do
    print_info "Keeping shared pack: ${line%% (*} (still needed by active bundle: ${line#*\(}"
done

if [[ ${#REMOVE_BUNDLES[@]} -eq 0 && ${#REMOVE_PACKS[@]} -eq 0 ]]; then
    print_info "Nothing to remove."
    exit 0
fi

if [[ "$DRY_RUN" != true && "$ASSUME_YES" != true ]]; then
    if [[ ! -t 0 ]]; then
        die "non-interactive removal requires --yes (or preview with --dry-run)"
    fi
    tuidev_drain_input
    reply=""
    read -r -p "Remove the above? (y/N) " -n 1 reply || reply=""
    echo ""
    [[ "$reply" =~ ^[Yy]$ ]] || { echo "cancelled."; exit 0; }
fi

if [[ "$DRY_RUN" != true ]]; then
    tuidev_update_lock || exit 1
    trap tuidev_update_unlock EXIT
fi

# ---------------------------------------------------------------------------
# 1. Remove pack-owned managed blocks
# ---------------------------------------------------------------------------

if _will_remove_pack core; then
    _remove_block_and_record "$HOME/.zshrc" tuidev-zshrc
    _remove_block_and_record "$HOME/.zshrc" tuidev-sandbox-path
    _remove_block_and_record "$HOME/.config/starship.toml" tuidev-starship
fi

if _will_remove_pack ui; then
    _remove_block_and_record "$HOME/.config/ghostty/config" tuidev-ghostty
fi

if _will_remove_pack remote; then
    _remove_block_and_record "$HOME/.ssh/config" tuidev-remote
    while IFS= read -r rec; do
        [[ -n "$rec" ]] || continue
        case "${rec%% *}" in
            tuidev-remote) _remove_block_and_record "${rec#* }" "${rec%% *}" ;;
        esac
    done <<< "$M_BLOCKS"
fi

if _will_remove_pack tmux; then
    _remove_block_and_record "$HOME/.config/tmux/tmux.conf" tuidev-tmux
fi

if _will_remove_pack herdr; then
    _remove_block_and_record "$HOME/.config/ghostty/config" tuidev-ghostty-herdr
    _remove_block_and_record "$HOME/.config/herdr/config.toml" tuidev-keys
    _remove_block_and_record "$HOME/.config/herdr/config.toml" tuidev-sidebar
fi

if _will_remove_pack orchestration; then
    _remove_block_and_record "$HOME/.codex/AGENTS.md" tuidev-orchestration
fi

if _will_remove_pack release-age; then
    while IFS= read -r rec; do
        [[ -n "$rec" ]] || continue
        case "${rec%% *}" in
            tuidev-release-age*) _remove_block_and_record "${rec#* }" "${rec%% *}" ;;
        esac
    done <<< "$M_BLOCKS"
    _remove_block_and_record "$HOME/.npmrc" tuidev-release-age
    _remove_block_and_record "$HOME/.bunfig.toml" tuidev-release-age
    _remove_block_and_record "${XDG_CONFIG_HOME:-$HOME/.config}/uv/uv.toml" tuidev-release-age
fi

# ---------------------------------------------------------------------------
# 2. Stop/unload pack-owned jobs & daemons
# ---------------------------------------------------------------------------

if _will_remove_pack cooling; then
    if [[ -f /Library/LaunchDaemons/dev.tuidev.fan.plist || -x /Library/PrivilegedHelperTools/dev.tuidev.fan ]]; then
        if sudo -n true 2>/dev/null || [[ -t 0 ]]; then
            run_cmd sudo /Library/PrivilegedHelperTools/dev.tuidev.fan uninstall \
                || print_warning "the fan daemon is still installed: sudo /Library/PrivilegedHelperTools/dev.tuidev.fan uninstall"
        else
            print_warning "the fan daemon needs root to remove: sudo /Library/PrivilegedHelperTools/dev.tuidev.fan uninstall"
        fi
    fi
fi

if _will_remove_pack monitoring; then
    if [[ -x "$HOME/.local/bin/agents" ]]; then
        run_cmd "$HOME/.local/bin/agents" awake off || true
        if [[ -f "$HOME/Library/LaunchAgents/dev.tuidev.link.plist" ]]; then
            run_cmd launchctl bootout "gui/$(id -u)/dev.tuidev.link" 2>/dev/null || true
        fi
        run_cmd "$HOME/.local/bin/agents" forward close --all || true
        if [[ -x "$HOME/.local/bin/mcp-lazy" ]]; then
            run_cmd "$HOME/.local/bin/agents" mcp eager --all \
                || print_warning "some MCP servers still name $HOME/.local/bin/mcp-lazy: agents mcp eager NAME"
        fi
    fi
    for agent_label in dev.tuidev.sample dev.tuidev.memguard dev.tuidev.link dev.tuidev.swiftbar; do
        _remove_launchagent "$agent_label"
    done
    for unit in tuidev-sample.timer tuidev-memguard.service; do
        _remove_systemd_unit "$unit"
    done
fi

if _will_remove_pack herdr-core; then
    _remove_launchagent dev.tuidev.hc
    _remove_systemd_unit tuidev-hc.timer
    _remove_file_if_present "$TUIDEV_STATE_DIR/shell.d/hc-auto.zsh"
fi

# ---------------------------------------------------------------------------
# 3. Remove pack-owned helper binaries, lib dirs, and git defaults
# ---------------------------------------------------------------------------

if _will_remove_pack sandbox; then
    _remove_file_if_present "$HOME/.local/bin/sbx"
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        case "$f" in
            "$TUIDEV_STATE_DIR/sandbox/"*.sb) _remove_file_if_present "$f" ;;
        esac
    done <<< "$M_FILES"
    if [[ "$DRY_RUN" != true && -d "$TUIDEV_STATE_DIR/sandbox" ]]; then
        rmdir "$TUIDEV_STATE_DIR/sandbox" 2>/dev/null || true
    fi
fi

# Remove ~/.local/bin/secret only when neither core nor secret remains active.
if _will_remove_pack secret; then
    if _pack_remaining core; then
        print_info "keeping $HOME/.local/bin/secret (core is still active)"
    else
        _remove_file_if_present "$HOME/.local/bin/secret"
    fi
elif _will_remove_pack core; then
    if _pack_remaining secret; then
        print_info "keeping $HOME/.local/bin/secret (secret pack is still active)"
    else
        _remove_file_if_present "$HOME/.local/bin/secret"
    fi
fi

if _will_remove_pack monitoring; then
    _remove_file_if_present "$HOME/.local/bin/agents"
    _remove_file_if_present "$HOME/.local/bin/mcp-lazy"
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        case "$f" in
            "$TUIDEV_LIB_DIR/agents/"*) _remove_file_if_present "$f" ;;
            */agents.*.sh)
                if [[ -f "$f" ]] && grep -q 'agents' "$f" 2>/dev/null; then
                    _remove_file_if_present "$f"
                elif [[ ! -e "$f" ]]; then
                    run_cmd tuidev_manifest_drop file "$f"
                fi
                ;;
        esac
    done <<< "$M_FILES"
    if [[ "$DRY_RUN" != true && -d "$TUIDEV_LIB_DIR/agents" ]]; then
        for d in "$TUIDEV_LIB_DIR/agents/awk" "$TUIDEV_LIB_DIR"/agents/themes/* "$TUIDEV_LIB_DIR/agents/themes" "$TUIDEV_LIB_DIR/agents"; do
            [[ -d "$d" ]] && rmdir "$d" 2>/dev/null || true
        done
    fi
fi

if _will_remove_pack cooling; then
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        case "$f" in
            "$TUIDEV_LIB_DIR/fan/"*) _remove_file_if_present "$f" ;;
        esac
    done <<< "$M_FILES"
    if [[ "$DRY_RUN" != true && -d "$TUIDEV_LIB_DIR/fan" ]]; then
        rmdir "$TUIDEV_LIB_DIR/fan" 2>/dev/null || true
    fi
fi

if _will_remove_pack herdr; then
    herdr_bin="$(herdr_direct_path)"; [[ -x "$herdr_bin" ]] || herdr_bin="herdr"
    if [[ -d "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link" ]] && command_exists "$herdr_bin"; then
        if [[ "$DRY_RUN" == true ]]; then
            run_cmd "$herdr_bin" plugin unlink tuidev.link
        elif ! hp_out="$("$herdr_bin" plugin unlink tuidev.link 2>&1 < /dev/null)"; then
            case "$hp_out" in
                *server_not_running*) print_info "no Herdr server is running to unlink tuidev.link; if a server you start still lists it: herdr plugin unlink tuidev.link" ;;
                *not_found*|*"not linked"*|*"no plugin"*) ;;
                *) print_warning "herdr plugin unlink tuidev.link failed: $(printf '%s' "$hp_out" | head -n 1)" ;;
            esac
        fi
    fi
    herdr_detection_remove_all "$herdr_bin"
    while IFS= read -r f; do
        [[ -n "$f" ]] || continue
        case "$f" in
            "$TUIDEV_LIB_DIR/herdr-plugins/"*) _remove_file_if_present "$f" ;;
        esac
    done <<< "$M_FILES"
    if [[ "$DRY_RUN" != true ]]; then
        for d in "$TUIDEV_LIB_DIR/herdr-plugins/tuidev-link" "$TUIDEV_LIB_DIR/herdr-plugins"; do
            [[ -d "$d" ]] && rmdir "$d" 2>/dev/null || true
        done
    fi
fi

if _will_remove_pack core; then
    if [[ -e "$HOME/.local/bin/tuidev-sh" || -L "$HOME/.local/bin/tuidev-sh" ]]; then
        case "$(readlink "$HOME/.local/bin/tuidev-sh" 2>/dev/null || true)" in
            /bin/dash|/bin/sh)
                run_cmd rm -f "$HOME/.local/bin/tuidev-sh"
                _done_msg "removed $HOME/.local/bin/tuidev-sh"
                if tuidev_manifest_has file "$HOME/.local/bin/tuidev-sh"; then
                    run_cmd tuidev_manifest_drop file "$HOME/.local/bin/tuidev-sh"
                fi
                ;;
            *) print_info "kept $HOME/.local/bin/tuidev-sh (not tuidev's link)" ;;
        esac
    elif tuidev_manifest_has file "$HOME/.local/bin/tuidev-sh"; then
        run_cmd tuidev_manifest_drop file "$HOME/.local/bin/tuidev-sh"
    fi
    while IFS= read -r rec; do
        [[ -n "$rec" ]] || continue
        _unset_git_record "$rec"
    done <<< "$M_GIT"
fi

if _will_remove_pack release-age; then
    _remove_file_if_present "$TUIDEV_STATE_DIR/shell.d/release-age.zsh"
fi

if [[ "$DRY_RUN" != true && -d "$TUIDEV_LIB_DIR" ]]; then
    rmdir "$TUIDEV_LIB_DIR" 2>/dev/null || true
fi

# ---------------------------------------------------------------------------
# 4. Update profile & manifest records
# ---------------------------------------------------------------------------

if [[ "$TUIDEV_PROFILE_FOUND" == true ]]; then
    need_profile_write=false
    for p in ${REMOVE_PACKS[@]+"${REMOVE_PACKS[@]}"}; do
        # shellcheck disable=SC2034  # profile.sh globals read by tuidev_profile_write
        case "$p" in
            core)    TUIDEV_PACK_CORE=false; need_profile_write=true ;;
            remote)  TUIDEV_PACK_REMOTE=false; need_profile_write=true ;;
            sandbox) TUIDEV_PACK_SANDBOX=false; need_profile_write=true ;;
            ui)      TUIDEV_PACK_UI=false; need_profile_write=true ;;
            extras)  TUIDEV_PACK_EXTRAS=false; need_profile_write=true ;;
        esac
    done
    if [[ "$need_profile_write" == true ]]; then
        tuidev_profile_write "$TUIDEV_PROFILE_FILE_DEFAULT"
    fi
    for p in ${REMOVE_PACKS[@]+"${REMOVE_PACKS[@]}"}; do
        if ! _is_builtin_pack "$p"; then
            run_cmd tuidev_profile_remove_pack "$p" "$TUIDEV_PROFILE_FILE_DEFAULT" || true
        fi
    done
    for b in ${REMOVE_BUNDLES[@]+"${REMOVE_BUNDLES[@]}"}; do
        run_cmd tuidev_profile_remove_bundle "$b" "$TUIDEV_PROFILE_FILE_DEFAULT" || true
    done
fi

for p in ${REMOVE_PACKS[@]+"${REMOVE_PACKS[@]}"}; do
    if tuidev_manifest_has pack "$p"; then
        run_cmd tuidev_manifest_drop pack "$p"
    fi
done
for b in ${REMOVE_BUNDLES[@]+"${REMOVE_BUNDLES[@]}"}; do
    if tuidev_manifest_has bundle "$b"; then
        run_cmd tuidev_manifest_drop bundle "$b"
    fi
done

# ---------------------------------------------------------------------------
# 5. Print Homebrew removal hints for removed packs (never auto-uninstalled)
# ---------------------------------------------------------------------------

keep_formulae=" "
keep_casks=" "
for p in ${ACTIVE_BEFORE[@]+"${ACTIVE_BEFORE[@]}"}; do
    if _pack_remaining "$p"; then
        while IFS= read -r item; do
            [[ -n "$item" ]] && keep_formulae+="$item "
        done < <(pack_array "$p" formulae)
        if is_macos; then
            while IFS= read -r item; do
                [[ -n "$item" ]] && keep_casks+="$item "
            done < <(pack_array "$p" casks)
        fi
    fi
done

hint_formulae=""
hint_casks=""
for p in ${REMOVE_PACKS[@]+"${REMOVE_PACKS[@]}"}; do
    while IFS= read -r item; do
        [[ -n "$item" ]] || continue
        if [[ -z "$M_FORMULAE" ]] || ! grep -qxF -- "$item" <<< "$M_FORMULAE"; then continue; fi
        case "$keep_formulae" in *" $item "*) continue ;; esac
        case " $hint_formulae " in *" $item "*) continue ;; esac
        hint_formulae="${hint_formulae:+$hint_formulae }$item"
    done < <(pack_array "$p" formulae)
    if is_macos; then
        while IFS= read -r item; do
            [[ -n "$item" ]] || continue
            if [[ -z "$M_CASKS" ]] || ! grep -qxF -- "$item" <<< "$M_CASKS"; then continue; fi
            case "$keep_casks" in *" $item "*) continue ;; esac
            case " $hint_casks " in *" $item "*) continue ;; esac
            hint_casks="${hint_casks:+$hint_casks }$item"
        done < <(pack_array "$p" casks)
    fi
done

if [[ -n "$hint_formulae" || -n "$hint_casks" ]]; then
    print_info "Homebrew packages installed for removed pack(s) were left in place:"
    [[ -n "$hint_formulae" ]] && print_info "    brew uninstall $hint_formulae"
    [[ -n "$hint_casks" ]]    && print_info "    brew uninstall --cask $hint_casks"
fi

if [[ "$DRY_RUN" == true ]]; then
    print_info "Dry run complete: nothing was changed."
else
    print_success "Removal complete."
fi
