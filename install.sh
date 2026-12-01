#!/bin/bash
# ============================================================================
# tuidev installer — layered, non-destructive, profile-aware.
# ============================================================================
#
# Usage:
#   ./install.sh [--profile minimal|desktop|remote|full]
#       [--core] [--remote] [--sandbox] [--ui] [--extras]
#       [--pack NAME ...] [--without NAME ...]
#       [--no-overwrite] [--adopt-existing] [--dry-run] [--yes] [--no-check]
#       [--list-packs]
#
# With no flags on a terminal it shows an interactive menu explaining what
# each profile and optional pack installs, lets you toggle any tool on or off
# with short explanations, and offers a dry-run preview before changing anything.
# With no flags and no terminal it installs the default: desktop on macOS,
# minimal on Linux.
#
# Profiles (select a pack set):
#   minimal   → core
#   desktop   → core + ui + sandbox          (macOS laptop/desktop baseline)
#   remote    → core + remote + sandbox + --pack tmux   (headless/Tailscale node)
#   full      → desktop + remote + extras + the agent & dev packs:
#               ai-clis orchestration monitoring cooling herdr tmux fnm
#               release-age ci   (the complete setup on a Mac)
#
# Packs (compose your own):
#   --core       the shell for agent CLIs (ripgrep, fd, fzf, starship, delta, ...)
#   --remote     tailscale + mosh + SSH config
#   --sandbox    Seatbelt profiles + sbx wrapper (macOS only)
#   --ui         GUI apps: Ghostty, Rectangle (macOS only)
#   --extras     lazygit, uv, xh, atuin, dust, broot, hyperfine, tokei, ...
#
#   --pack NAME  optional pack (repeatable): ai-clis (Claude Code + Codex
#                configs, native sandboxes on), orchestration, nvim
#                (Neovim + LazyVim), vim (plain Vim, zero-plugin vimrc), tmux
#                (durable sessions + TPM), herdr, herdr-core (your agents in
#                Herdr's phone app), sandbox-container, fnm (Node), hunk,
#                ci (actionlint, zizmor, betterleaks), monitoring, cooling
#                (Apple Silicon fan control), release-age (npm, bun and uv
#                wait 3 days before installing a new version)
#
# Options:
#   --without NAME  exclude a pack from a profile (repeatable, e.g.
#                   `--profile full --without herdr --without cooling`)
#   --list-packs           list every profile and pack with descriptions
#   --yes, -y              skip interactive confirmation and bootstrap prompts
#   --no-check             skip the automatic `tuidev check` at the end
#   --no-overwrite,
#   --adopt-existing       leave existing config files untouched entirely
#   --dry-run, -d          preview the changes without mutating anything
#
# Config write policy:
#   By default, tuidev writes managed blocks into your shell config files
#   wrapped in '# >>> tuidev managed (ID) >>>' markers; content outside
#   the block is preserved. Use --no-overwrite to leave existing files
#   untouched entirely.
#
# Dry run:
#   --dry-run prints every mutating command without executing. Safe to
#   run on any machine to preview the changes.
# ============================================================================

set -eo pipefail

# TUIDEV_REPO: canonical repo-root path. Use this (not SCRIPT_DIR) in the
# dispatcher — sourced pack scripts overwrite SCRIPT_DIR with their own
# directory.
TUIDEV_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/ui.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/ui.sh"
# shellcheck source=scripts/lib/config_write.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/config_write.sh"
# shellcheck source=scripts/lib/manifest.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/manifest.sh"
# shellcheck source=scripts/lib/gitconfig.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/gitconfig.sh"
# shellcheck source=scripts/lib/perf.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/perf.sh"
# shellcheck source=scripts/lib/migrate.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/migrate.sh"
# shellcheck source=scripts/lib/packs.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/packs.sh"
# shellcheck source=scripts/lib/lock.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/lock.sh"
# shellcheck source=scripts/lib/bootstrap.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/bootstrap.sh"

# Ensure ~/.local/bin and any on-disk Homebrew prefix are on PATH right away.
tuidev_ensure_path --with-brew

# Is this a machine tuidev has never touched? Captured HERE, before a single
# byte is written: the profile manifest is rewritten on every run, so asking
# later always answers "yes, installed". Decides whether historical migrations
# get baselined away (fresh machine) or actually applied (upgrade).
TUIDEV_FRESH_INSTALL=false
# shellcheck disable=SC2119  # STATE_DIR arg is optional; the default is wanted
tuidev_is_fresh_install && TUIDEV_FRESH_INSTALL=true

# Bookkeeping, not chatter: from here on, every package install and every
# config write that goes through the shared libs appends a line to
# $TUIDEV_STATE_DIR/manifest. uninstall.sh reads it to remove exactly what this
# machine got. Silent by design; nothing below prints because of it.
tuidev_manifest_enable

# ----------------------------------------------------------------------------
# Argument parsing
# ----------------------------------------------------------------------------

PROFILE=""
PACKS_CORE=false
PACKS_REMOTE=false
PACKS_SANDBOX=false
PACKS_UI=false
PACKS_EXTRAS=false
EXTRA_PACKS=()
WITHOUT_PACKS=()
WRITE_MODE="managed-block"   # or "adopt-existing"
CHOOSE_ONLY=false            # --choose: ask, print the flags, install nothing
LIST_PACKS=false             # --list-packs: print profiles + packs, exit 0
YES=false                    # --yes / -y: skip interactive confirmations
NO_CHECK=false               # --no-check: skip post-install health check

usage() { print_usage "$TUIDEV_REPO/install.sh" "tuidev install"; }

# _parse_flags FLAGS... — the command line, and the flags a first-run answer
# stands for, which so take the same path as typed ones.
_parse_flags() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --profile)         [[ $# -ge 2 ]] || die "--profile: missing value (minimal|desktop|remote|full)"
                               PROFILE="$2"; shift 2 ;;
            --core)            PACKS_CORE=true; shift ;;
            --remote)          PACKS_REMOTE=true; shift ;;
            --sandbox)         PACKS_SANDBOX=true; shift ;;
            --ui)              PACKS_UI=true; shift ;;
            --extras)          PACKS_EXTRAS=true; shift ;;
            --pack)            [[ $# -ge 2 ]] || die "--pack: missing pack name (run --list-packs to see valid packs)"
                               EXTRA_PACKS+=("$2"); shift 2 ;;
            --without)         [[ $# -ge 2 ]] || die "--without: missing pack name (run --list-packs to see packs)"
                               [[ "$2" != core ]] || die "--without: core is always installed"
                               tuidev_is_excludable_pack "$2" \
                                   || die "unknown --without pack: $2 (valid: remote sandbox ui extras ${TUIDEV_VALID_PACKS[*]})"
                               WITHOUT_PACKS+=("$2"); shift 2 ;;
            --no-overwrite|--adopt-existing)
                               WRITE_MODE="adopt-existing"; shift ;;
            --dry-run|-d)      DRY_RUN=true; shift ;;
            --yes|-y)          YES=true; shift ;;
            --no-check)        NO_CHECK=true; shift ;;
            --list-packs)      LIST_PACKS=true; shift ;;
            --choose)          CHOOSE_ONLY=true; shift ;;
            -h|--help)         usage; exit 0 ;;
            *)                 die "unknown flag: $1  (try --help)" ;;
        esac
    done
}
_parse_flags "$@"

# ----------------------------------------------------------------------------
# Pack catalog and interactive chooser
# ----------------------------------------------------------------------------

_print_pack_catalog() {
    local p
    echo ""
    echo "Profiles (shortcuts over packs):"
    for p in full desktop remote minimal; do
        printf '  %-10s  %s\n' "$p" "$(tuidev_profile_summary "$p")"
    done
    echo ""
    echo "Built-in packs (selectable via --NAME):"
    for p in "${TUIDEV_BUILTIN_PACKS[@]}"; do
        printf '  --%-10s %s\n' "$p" "$(tuidev_pack_summary "$p")"
    done
    echo ""
    echo "Optional packs (selectable via --pack NAME):"
    for p in "${TUIDEV_VALID_PACKS[@]}"; do
        printf '  %-18s %s\n' "$p" "$(tuidev_pack_summary "$p")"
    done
    echo ""
    echo "Included in --profile full:"
    echo "  built-in:  core, ui (macOS), sandbox (macOS), remote, extras"
    echo "  optional:  $TUIDEV_FULL_PACKS"
    echo "  add-ons:   nvim, vim, herdr-core, hunk, sandbox-container"
    echo ""
    echo "Prerequisites & safety:"
    echo "  • macOS: Homebrew and Xcode Command Line Tools (the installer can"
    echo "    bootstrap both for you interactively after asking)."
    echo "  • Linux: Homebrew if installed, else apt-get / dnf / pacman."
    echo "  • Claude Code & Codex update themselves; --pack ai-clis configures them."
    echo "  • Everything is previewable (--dry-run) and removable (tuidev uninstall)."
    echo ""
}

if $LIST_PACKS; then
    _print_pack_catalog
    exit 0
fi

# _base_included_packs BASE_FLAGS — prints the pack names (built-in except
# core + optional) already covered by BASE_FLAGS (or by the existing profile
# when BASE_FLAGS is empty).
_base_included_packs() {
    local base="$1" p prev=""
    case "$base" in
        *"--profile full"*)
            printf '%s\n' ui sandbox remote extras
            # shellcheck disable=SC2086  # space-separated pack list on purpose
            printf '%s\n' $TUIDEV_FULL_PACKS ;;
        *"--profile desktop"*)
            printf '%s\n' ui sandbox ;;
        *"--profile remote"*)
            printf '%s\n' remote sandbox tmux ;;
    esac
    for p in $base; do
        case "$prev:$p" in
            --pack:*)    printf '%s\n' "$p" ;;
            --without:*) ;;
            *)
                case "$p" in
                    --remote|--sandbox|--ui|--extras) printf '%s\n' "${p#--}" ;;
                esac ;;
        esac
        prev="$p"
    done
    if [[ -z "$base" ]] && load_tuidev_profile 2>/dev/null; then
        tuidev_active_packs
    fi
}

# _flags_to_pack_set BASE_FLAGS — prints " PACK1 PACK2 ... " active under BASE_FLAGS.
_flags_to_pack_set() {
    local base="$1" set=" " p prev=""
    while IFS= read -r p; do
        [[ -n "$p" ]] || continue
        case "$set" in *" $p "*) ;; *) set+="$p " ;; esac
    done < <(_base_included_packs "$base")
    for p in $base; do
        if [[ "$prev" == "--without" ]]; then
            set="${set//" $p "/ }"
        fi
        prev="$p"
    done
    printf '%s\n' "$set"
}

# _wizard_pack_present PACK [ACTIVE_SET] — read-only probe: is PACK (or its primary app/CLI)
# already present on this machine?
_wizard_pack_present() {
    local p="$1" active="${2:-}"
    if [[ -n "$active" ]] && [[ "$active" == *" $p "* ]]; then
        return 0
    fi
    case "$p" in
        ui)
            is_macos && { tuidev_cask_find_app ghostty >/dev/null || tuidev_cask_find_app rectangle >/dev/null; } ;;
        remote)
            if is_macos; then
                tuidev_cask_find_app tailscale-app >/dev/null || command_exists tailscale || command_exists mosh
            else
                command_exists tailscale || command_exists mosh
            fi ;;
        sandbox)       is_macos && [[ -x "$HOME/.local/bin/sbx" ]] ;;
        tmux)          command_exists tmux ;;
        herdr)         command_exists herdr ;;
        nvim)          command_exists nvim ;;
        vim)           command_exists vim ;;
        fnm)           command_exists fnm ;;
        hunk)          command_exists hunk ;;
        monitoring)    command_exists agents ;;
        ai-clis)       [[ -f "$HOME/.claude/settings.json" || -f "$HOME/.codex/config.toml" ]] ;;
        orchestration) [[ -f "$HOME/.claude/rules/tuidev-orchestration.md" ]] ;;
        cooling)       is_macos && [[ -f /Library/LaunchDaemons/dev.tuidev.fan.plist ]] ;;
        ci)            command_exists actionlint && command_exists zizmor && command_exists betterleaks ;;
        *)             return 1 ;;
    esac
}

# _detect_machine_env — read-only summary of existing tools/apps on stderr for the wizard.
_detect_machine_env() {
    local found=() missing_brew=false
    if command_exists brew; then
        found+=("Homebrew")
    elif is_macos; then
        missing_brew=true
    elif command_exists apt-get; then
        found+=("apt")
    elif command_exists dnf; then
        found+=("dnf")
    elif command_exists pacman; then
        found+=("pacman")
    fi
    if is_macos; then
        if tuidev_cask_find_app ghostty >/dev/null || command_exists ghostty; then found+=("Ghostty"); fi
        if tuidev_cask_find_app rectangle >/dev/null; then found+=("Rectangle"); fi
        if tuidev_cask_find_app tailscale-app >/dev/null || command_exists tailscale; then found+=("Tailscale"); fi
        if tuidev_cask_find_app swiftbar >/dev/null; then found+=("SwiftBar"); fi
    else
        if command_exists tailscale; then found+=("Tailscale"); fi
    fi
    if command_exists zsh;    then found+=("zsh"); fi
    if command_exists tmux;   then found+=("tmux"); fi
    if command_exists herdr;  then found+=("herdr"); fi
    if command_exists nvim;   then found+=("nvim"); fi
    if command_exists claude; then found+=("Claude Code"); fi
    if command_exists codex;  then found+=("Codex"); fi

    if [[ ${#found[@]} -gt 0 ]]; then
        local joined="" item
        for item in "${found[@]}"; do joined="${joined:+$joined, }$item"; done
        echo "  Detected here: $joined"
    fi
    if $missing_brew; then
        echo "  Not found yet: Homebrew (installer can bootstrap it for you)"
    fi
    echo "  Existing apps & configs are detected and kept — nothing of yours is overwritten."
}

# _render_toggle_wizard SET_STR — renders the grouped checklist on stderr.
_render_toggle_wizard() {
    local set_str="$1" c_ok="" c_off="" c_dim="" c_hdr="" c_nc="" active_set=""
    if [[ -t 2 && -z "${TUIDEV_NO_COLOR:-}${NO_COLOR:-}" ]]; then
        c_ok='\033[0;32m' c_off='\033[2m' c_dim='\033[0;36m' c_hdr='\033[1m' c_nc='\033[0m'
    fi
    if load_tuidev_profile 2>/dev/null; then
        active_set=" $(tuidev_active_packs | tr '\n' ' ') "
    fi
    local packs=(
        orchestration monitoring herdr tmux cooling ai-clis
        fnm release-age ci
        ui sandbox remote extras
        nvim vim herdr-core hunk sandbox-container
    )
    local i p mark tag blurb badge="" count=0 has_cooling=false
    for p in "${packs[@]}"; do
        case "$set_str" in *" $p "*) count=$((count + 1)); [[ "$p" != cooling ]] || has_cooling=true ;; esac
    done
    {
        echo ""
        for i in "${!packs[@]}"; do
            p="${packs[$i]}"
            case "$i" in
                0)  printf '%b\n' "${c_hdr}  Agents & Workflow${c_nc}" ;;
                6)  printf '\n%b\n' "${c_hdr}  Dev & Supply-Chain${c_nc}" ;;
                9)  printf '\n%b\n' "${c_hdr}  Desktop & Shell Packs${c_nc}"
                    printf '   -  %b[✓]%b %-18s %b%-20s%b %s\n' "$c_ok" "$c_nc" "core" "$c_dim" "(always on)" "$c_nc" "$(tuidev_pack_blurb core)" ;;
                13) printf '\n%b\n' "${c_hdr}  Optional Add-ons${c_nc}" ;;
            esac
            if [[ "$set_str" == *" $p "* ]]; then
                mark="${c_ok}[✓]${c_nc}"
            else
                mark="${c_off}[ ]${c_nc}"
            fi
            tag="($(tuidev_pack_tag "$p"))"
            blurb="$(tuidev_pack_blurb "$p")"
            badge=""
            if _wizard_pack_present "$p" "$active_set"; then
                badge=" ${c_ok}[detected]${c_nc}"
            fi
            printf '  %2d) %b %-18s %b%-20s%b %s%b\n' "$((i + 1))" "$mark" "$p" "$c_dim" "$tag" "$c_nc" "$blurb" "$badge"
        done
        echo ""
        if $has_cooling && is_macos; then
            printf '  Selected: core + %d pack(s) (includes sudo once for cooling).\n' "$count"
        else
            printf '  Selected: core + %d pack(s).\n' "$count"
        fi
        echo "  Toggle # or name (e.g. '3 5' or 'herdr'), 'a' all, 'r' reset, '? NAME' info, Enter confirm, 'q' cancel."
    } >&2
}

# _emit_flags_from_set BASE_FLAGS SET_STR — builds canonical install flags.
_emit_flags_from_set() {
    local base="$1" set_str="$2" base_prof="" prev="" tok out="" base_set=" " p
    for tok in $base; do
        if [[ "$prev" == "--profile" ]]; then base_prof="$tok"; break; fi
        prev="$tok"
    done
    if [[ -n "$base_prof" ]]; then
        base_set="$(_flags_to_pack_set "--profile $base_prof")"
        out="--profile $base_prof"
        for p in $base_set; do
            case "$set_str" in *" $p "*) ;; *) out="$out --without $p" ;; esac
        done
        for p in ui sandbox remote extras; do
            case "$set_str" in *" $p "*)
                case "$base_set" in *" $p "*) ;; *) out="$out --$p" ;; esac ;;
            esac
        done
        for p in "${TUIDEV_VALID_PACKS[@]}"; do
            case "$set_str" in *" $p "*)
                case "$base_set" in *" $p "*) ;; *) out="$out --pack $p" ;; esac ;;
            esac
        done
    else
        case " $base " in *" --core "*) out="--core" ;; esac
        for p in ui sandbox remote extras; do
            case "$set_str" in *" $p "*) out="${out:+$out }--$p" ;; esac
        done
        for p in "${TUIDEV_VALID_PACKS[@]}"; do
            case "$set_str" in *" $p "*) out="${out:+$out }--pack $p" ;; esac
        done
        [[ -n "$out" ]] || out="--core"
    fi
    printf '%s\n' "$out"
}

# _pick_add_packs — add-only picker for existing installs (option 6).
_pick_add_packs() {
    local included avail=() p idx=0 choice tok picked=""
    included=" $(_base_included_packs "" | tr '\n' ' ') "
    for p in "${TUIDEV_VALID_PACKS[@]}"; do
        case "$included" in *" $p "*) continue ;; esac
        avail+=("$p")
    done

    if [[ ${#avail[@]} -eq 0 ]]; then
        echo "  All optional packs are already installed." >&2
        return 1
    fi

    {
        echo ""
        echo "Optional packs not yet installed on this machine:"
        echo ""
        for p in "${avail[@]}"; do
            idx=$((idx + 1))
            printf '  %2d) %-18s %-20s %s\n' "$idx" "$p" "($(tuidev_pack_tag "$p"))" "$(tuidev_pack_blurb "$p")"
        done
        echo ""
        echo "  Enter numbers or pack names separated by spaces (e.g. 1 3 or nvim hunk),"
        echo "  'a' for all (uses nvim over vim), or q to cancel."
        printf '  Add packs: '
    } >&2

    read -r choice || [[ -n "$choice" ]] || return 1
    case "$choice" in
        q|Q|"") return 1 ;;
        a|A|all|ALL)
            for p in "${avail[@]}"; do
                if [[ "$p" == vim ]] && [[ " ${avail[*]} " == *" nvim "* ]]; then continue; fi
                picked="${picked:+$picked }--pack $p"
            done ;;
        *)
            choice="${choice//,/ }"
            for tok in $choice; do
                local chosen=""
                if [[ "$tok" =~ ^[0-9]+$ ]] && (( 10#$tok >= 1 && 10#$tok <= ${#avail[@]} )); then
                    chosen="${avail[10#$tok - 1]}"
                elif tuidev_is_valid_pack "$tok"; then
                    chosen="$tok"
                else
                    echo "  Ignoring unknown selection: $tok" >&2
                    continue
                fi
                case " $picked " in *"--pack $chosen "*) continue ;; esac
                picked="${picked:+$picked }--pack $chosen"
            done ;;
    esac
    [[ -n "$picked" ]] || return 1
    REPLY="$picked"
    return 0
}

# _pick_optional_packs BASE_FLAGS — interactive toggle wizard on stderr.
# Sets REPLY to canonical install flags. Returns 0 on success, 1 when cancelled.
_pick_optional_packs() {
    local base="$1"
    if [[ -z "$base" ]]; then
        _pick_add_packs
        return $?
    fi
    local packs=(
        orchestration monitoring herdr tmux cooling ai-clis
        fnm release-age ci
        ui sandbox remote extras
        nvim vim herdr-core hunk sandbox-container
    )
    local init_set set_str choice tok op target sum
    init_set="$(_flags_to_pack_set "$base")"
    set_str="$init_set"

    while :; do
        _render_toggle_wizard "$set_str"
        printf '  Toggle / Enter to confirm: ' >&2
        if ! read -r choice && [[ -z "$choice" ]]; then
            return 1
        fi
        choice="${choice#"${choice%%[![:space:]]*}"}"
        choice="${choice%"${choice##*[![:space:]]}"}"
        case "$choice" in
            q|Q) return 1 ;;
            "")
                REPLY="$(_emit_flags_from_set "$base" "$set_str")"
                return 0 ;;
            r|R|reset|RESET)
                set_str="$init_set"
                [[ -t 0 ]] && continue
                REPLY="$(_emit_flags_from_set "$base" "$set_str")"
                return 0 ;;
            a|A|all|ALL)
                set_str=" "
                for tok in "${packs[@]}"; do
                    if [[ "$tok" == vim ]]; then continue; fi
                    if ! is_macos; then
                        case "$tok" in ui|sandbox|cooling) continue ;; esac
                    fi
                    set_str+="$tok "
                done
                [[ -t 0 ]] && continue
                REPLY="$(_emit_flags_from_set "$base" "$set_str")"
                return 0 ;;
            '?'|'? '*)
                target="${choice#\?}"
                target="${target#"${target%%[![:space:]]*}"}"
                if [[ -z "$target" ]]; then
                    _print_pack_catalog >&2
                else
                    if [[ "$target" =~ ^[0-9]+$ ]] && (( 10#$target >= 1 && 10#$target <= ${#packs[@]} )); then
                        target="${packs[10#$target - 1]}"
                    fi
                    sum="$(tuidev_pack_summary "$target")"
                    if [[ -n "$sum" ]]; then
                        echo "  $target: $sum" >&2
                    else
                        echo "  Unknown pack: $target" >&2
                    fi
                fi
                [[ -t 0 ]] && continue
                REPLY="$(_emit_flags_from_set "$base" "$set_str")"
                return 0 ;;
            *)
                choice="${choice//,/ }"
                for tok in $choice; do
                    op=toggle
                    case "$tok" in
                        +*) op=on; tok="${tok#+}" ;;
                        -*) op=off; tok="${tok#-}" ;;
                    esac
                    target=""
                    if [[ "$tok" =~ ^[0-9]+$ ]] && (( 10#$tok >= 1 && 10#$tok <= ${#packs[@]} )); then
                        target="${packs[10#$tok - 1]}"
                    elif tuidev_is_excludable_pack "$tok"; then
                        target="$tok"
                    else
                        echo "  Ignoring unknown selection: $tok" >&2
                        continue
                    fi
                    case "$op" in
                        on)     case "$set_str" in *" $target "*) ;; *) set_str+="$target " ;; esac ;;
                        off)    set_str="${set_str//" $target "/ }" ;;
                        toggle)
                            case "$set_str" in
                                *" $target "*) set_str="${set_str//" $target "/ }" ;;
                                *)             set_str+="$target " ;;
                            esac ;;
                    esac
                done
                if [[ ! -t 0 ]]; then
                    REPLY="$(_emit_flags_from_set "$base" "$set_str")"
                    return 0
                fi ;;
        esac
    done
}

# _print_choose_menu DEF EXISTING_DESC — renders the main chooser menu on stderr.
_print_choose_menu() {
    local def="$1" existing="$2" platform
    if is_macos; then
        platform="macOS $(uname -m)"
    else
        platform="$(uname -s) $(uname -m)"
    fi
    {
        echo ""
        echo "What should this machine get?  ($platform)"
        if [[ -n "$existing" ]]; then
            echo ""
            echo "  Already installed here: $existing"
        fi
        _detect_machine_env
        echo ""
        if is_macos; then
            echo "  1) Full agent workstation (recommended)         [--profile full]"
        else
            echo "  1) Full agent workstation                       [--profile full]"
        fi
        echo "     Everything in one pass: zsh, Starship, Ghostty, modern CLIs + extras,"
        echo "     Tailscale + mosh + SSH, tmux, fnm (Node), Claude Code & Codex sandboxes,"
        echo "     tiered subagents, agents monitor & menu bar, Herdr, CI checks, 3-day"
        echo "     release-age, and Apple Silicon fan control (asks for sudo once)."
        echo ""
        echo "  2) Desktop shell + sandboxed agents             [--profile desktop --pack ai-clis]"
        echo "     Ghostty, Rectangle, zsh + core CLI tools, Seatbelt (sbx), and Claude Code"
        echo "     & Codex sandbox configs. Lighter setup — no Herdr, menu bar, or extras."
        echo ""
        if is_macos; then
            echo "  3) Always-on / headless box                     [--profile remote --pack ai-clis]"
        else
            echo "  3) Always-on / headless box (recommended)       [--profile remote --pack ai-clis]"
        fi
        echo "     Shell + core CLI tools, tmux (durable sessions), Tailscale, mosh,"
        echo "     SSH config, Seatbelt (macOS), and sandboxed Claude Code & Codex configs."
        echo ""
        echo "  4) Minimal shell only                           [--profile minimal]"
        echo "     Just zsh, Starship prompt, core CLI tools, and secret. No GUI or agents."
        echo ""
        echo "  5) Custom                                       [toggle tools with explanations]"
        echo "     Pick a base preset, then check/uncheck any tool (Herdr, cooling, nvim, hunk...)."
        if [[ -n "$existing" ]]; then
            echo ""
            echo "  6) Add optional packs to current install        [--pack ...]"
            echo "     Pick from optional packs not yet installed on this machine."
        fi
        echo ""
        echo "  Tips: add + to toggle tools in a preset (e.g. 1+), type ? for full pack details."
        echo "  Every choice can be previewed (--dry-run) and undone (tuidev uninstall)."
        echo ""
    } >&2
}

# _choose_install — ask what this machine should get: the menu on stderr, the
# answer from stdin, the flags it stands for in REPLY. False for "q" or no
# answer. Enter takes the first choice that fits the OS.
_choose_install() {
    local def=1 answer="" existing="" max_choice=5 attempts=0 base_pick=""
    is_macos || def=3

    if ! $TUIDEV_FRESH_INSTALL && load_tuidev_profile 2>/dev/null; then
        local active_str
        active_str="$(tuidev_active_packs | paste -sd', ' - 2>/dev/null || tuidev_active_packs | tr '\n' ' ')"
        existing="profile=${TUIDEV_PROFILE_NAME:-custom} (${active_str%, })"
        max_choice=6
    fi

    _print_choose_menu "$def" "$existing"

    while :; do
        printf '  Choice [%s], ? for details, or q to quit: ' "$def" >&2
        if ! read -r answer && [[ -z "$answer" ]]; then
            return 1
        fi
        # Trim surrounding spaces.
        answer="${answer#"${answer%%[![:space:]]*}"}"
        answer="${answer%"${answer##*[![:space:]]}"}"
        case "${answer:-$def}" in
            1)  REPLY="--profile full"; return 0 ;;
            2)  REPLY="--profile desktop --pack ai-clis"; return 0 ;;
            3)  REPLY="--profile remote --pack ai-clis"; return 0 ;;
            4)  REPLY="--profile minimal"; return 0 ;;
            1+) _pick_optional_packs "--profile full"; return $? ;;
            2+) _pick_optional_packs "--profile desktop --pack ai-clis"; return $? ;;
            3+) _pick_optional_packs "--profile remote --pack ai-clis"; return $? ;;
            4+) _pick_optional_packs "--profile minimal"; return $? ;;
            5|c|C)
                printf '  Base profile: 1) full  2) desktop+agents  3) remote+agents  4) minimal [%s]: ' "$def" >&2
                if ! read -r base_pick && [[ -z "$base_pick" ]]; then return 1; fi
                case "${base_pick:-$def}" in
                    1) _pick_optional_packs "--profile full"; return $? ;;
                    2) _pick_optional_packs "--profile desktop --pack ai-clis"; return $? ;;
                    3) _pick_optional_packs "--profile remote --pack ai-clis"; return $? ;;
                    4) _pick_optional_packs "--profile minimal"; return $? ;;
                    *) return 1 ;;
                esac
                ;;
            6|a|A)
                if [[ -n "$existing" ]]; then
                    _pick_optional_packs ""; return $?
                fi
                ;;
            '?'|d|D|help|info)
                _print_pack_catalog >&2
                continue
                ;;
            q|Q)
                return 1
                ;;
        esac
        # Non-TTY input (e.g. piped test) fails cleanly on invalid input instead of looping.
        attempts=$((attempts + 1))
        if [[ ! -t 0 ]] || (( attempts >= 3 )); then
            return 1
        fi
        printf '  Invalid choice "%s" — enter 1-%s, 1+-4+, ? for details, or q to quit.\n' "$answer" "$max_choice" >&2
    done
}

# --choose (get.sh uses it): the question alone. Otherwise the question is
# asked when no flag says what to install and someone is there to answer.
_no_packs_named() {
    [[ -z "$PROFILE" ]] && ! $PACKS_CORE && ! $PACKS_REMOTE && ! $PACKS_SANDBOX \
        && ! $PACKS_UI && ! $PACKS_EXTRAS && [[ ${#EXTRA_PACKS[@]} -eq 0 ]]
}
if $CHOOSE_ONLY; then
    _choose_install || exit 1
    printf '%s\n' "$REPLY"
    exit 0
fi
CHOSE_INTERACTIVELY=false
CHOSEN_FLAGS=""
if _no_packs_named && [[ -t 0 ]] && [[ "$YES" != true ]]; then
    _choose_install || { print_info "nothing installed"; exit 0; }
    CHOSE_INTERACTIVELY=true
    CHOSEN_FLAGS="$REPLY"
    # shellcheck disable=SC2086  # a few fixed words, split on spaces
    _parse_flags $REPLY
fi

# When the user picked from the interactive menu directly (not via get.sh,
# which already has its own preview/confirm prompt, and not under --dry-run),
# offer to preview first (--dry-run) or proceed.
if $CHOSE_INTERACTIVELY && [[ "$DRY_RUN" != true ]] && [[ "$YES" != true ]] && [[ -t 0 ]]; then
    while :; do
        printf '\n  Ready to run: tuidev install %s\n' "$CHOSEN_FLAGS" >&2
        printf '  Proceed? [Y]es / [t]oggle tools / [p]review first (--dry-run) / [n]o: ' >&2
        read -r _confirm_reply || _confirm_reply=n
        case "$_confirm_reply" in
            t|T)
                if _pick_optional_packs "$CHOSEN_FLAGS"; then
                    CHOSEN_FLAGS="$REPLY"
                    PROFILE=""
                    PACKS_CORE=false PACKS_REMOTE=false PACKS_SANDBOX=false PACKS_UI=false PACKS_EXTRAS=false
                    EXTRA_PACKS=() WITHOUT_PACKS=()
                    # shellcheck disable=SC2086
                    _parse_flags $CHOSEN_FLAGS
                fi
                ;;
            p|P)
                # shellcheck disable=SC2086
                "$TUIDEV_REPO/install.sh" $CHOSEN_FLAGS --dry-run < /dev/null || true
                ;;
            n|N|q|Q)
                print_info "nothing installed"
                exit 0
                ;;
            ""|y|Y)
                break
                ;;
        esac
    done
    unset _confirm_reply
fi

# Profile → pack-flag resolution. Profile is a convenience, not a wall.
case "$PROFILE" in
    minimal) PACKS_CORE=true ;;
    desktop) PACKS_CORE=true; PACKS_UI=true; PACKS_SANDBOX=true ;;
    remote)  PACKS_CORE=true; PACKS_REMOTE=true; PACKS_SANDBOX=true
             # Durable sessions are what a remote node is for (--pack tmux).
             case " ${EXTRA_PACKS[*]} " in *" tmux "*) ;; *) EXTRA_PACKS+=(tmux) ;; esac
             ;;
    full)    # Complete setup for agent work: desktop, remote, extras and these
             # packs (each skips what its platform lacks, e.g. cooling off
             # Apple Silicon). Recorded as extra_packs like any --pack.
             PACKS_CORE=true; PACKS_REMOTE=true; PACKS_UI=true; PACKS_SANDBOX=true; PACKS_EXTRAS=true
             for _p in $TUIDEV_FULL_PACKS; do
                 case " ${EXTRA_PACKS[*]-} " in *" $_p "*) ;; *) EXTRA_PACKS+=("$_p") ;; esac
             done
             unset _p
             ;;
    "")      # no profile — require at least one explicit pack flag
             if ! $PACKS_CORE && ! $PACKS_REMOTE && ! $PACKS_SANDBOX \
                && ! $PACKS_UI && ! $PACKS_EXTRAS && [[ ${#EXTRA_PACKS[@]} -eq 0 ]]; then
                 if is_macos; then
                     print_info "no flags given — defaulting to --profile desktop"
                     PROFILE="desktop"
                     PACKS_CORE=true; PACKS_UI=true; PACKS_SANDBOX=true
                 else
                     print_info "no flags given — defaulting to --profile minimal"
                     PROFILE="minimal"
                     PACKS_CORE=true
                 fi
             fi
             ;;
    *) die "unknown profile: $PROFILE  (use minimal|desktop|remote|full)" ;;
esac

# Apply explicit opt-outs (--without NAME).
if [[ ${#WITHOUT_PACKS[@]} -gt 0 ]]; then
    for _w in "${WITHOUT_PACKS[@]}"; do
        case "$_w" in
            remote)  PACKS_REMOTE=false ;;
            sandbox) PACKS_SANDBOX=false ;;
            ui)      PACKS_UI=false ;;
            extras)  PACKS_EXTRAS=false ;;
        esac
    done
    _kept_extra=()
    for _p in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do
        _skip=false
        for _w in "${WITHOUT_PACKS[@]}"; do
            [[ "$_p" == "$_w" ]] && { _skip=true; break; }
        done
        $_skip || _kept_extra+=("$_p")
    done
    EXTRA_PACKS=(${_kept_extra[@]+"${_kept_extra[@]}"})
    unset _w _p _skip _kept_extra
fi

# Reject a mistyped pack name up front, not halfway through the install.
for pack in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do
    tuidev_is_valid_pack "$pack" \
        || die "unknown --pack: $pack  (valid: ${TUIDEV_VALID_PACKS[*]})"
done

# One install or update at a time (scripts/lib/lock.sh), until this exits.
# A dry run changes nothing and takes none.
if [[ "$DRY_RUN" != true ]]; then
    tuidev_update_lock || exit 1
    trap tuidev_update_unlock EXIT
fi

# ----------------------------------------------------------------------------
# Pre-flight & prerequisites
# ----------------------------------------------------------------------------

print_header "tuidev installer"

if $PACKS_UI && ! is_macos; then
    print_warning "--ui is macOS-only; skipping on $(uname)"
    PACKS_UI=false
fi

print_info "profile:  ${PROFILE:-custom}"
print_info "packs:    core=$PACKS_CORE remote=$PACKS_REMOTE sandbox=$PACKS_SANDBOX ui=$PACKS_UI extras=$PACKS_EXTRAS"
[[ ${#EXTRA_PACKS[@]} -gt 0 ]] && print_info "--pack:   ${EXTRA_PACKS[*]}"
[[ ${#WITHOUT_PACKS[@]} -gt 0 ]] && print_info "--without: ${WITHOUT_PACKS[*]}"
print_info "write:    $WRITE_MODE"
print_info "dry-run:  $DRY_RUN"

# Build a clean re-run hint for any skipped prerequisites.
_RERUN_HINT="tuidev install"
if [[ -n "$PROFILE" ]]; then
    _RERUN_HINT="$_RERUN_HINT --profile $PROFILE"
    _base_set="$(_flags_to_pack_set "--profile $PROFILE")"
    for _p in ui sandbox remote extras; do
        _on=false
        case "$_p" in
            ui)      $PACKS_UI && _on=true ;;
            sandbox) $PACKS_SANDBOX && _on=true ;;
            remote)  $PACKS_REMOTE && _on=true ;;
            extras)  $PACKS_EXTRAS && _on=true ;;
        esac
        if $_on && [[ "$_base_set" != *" $_p "* ]]; then
            _RERUN_HINT="$_RERUN_HINT --$_p"
        fi
    done
    for _p in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do
        case "$_base_set" in *" $_p "*) ;; *) _RERUN_HINT="$_RERUN_HINT --pack $_p" ;; esac
    done
    for _p in ${WITHOUT_PACKS[@]+"${WITHOUT_PACKS[@]}"}; do
        _RERUN_HINT="$_RERUN_HINT --without $_p"
    done
    unset _p _on _base_set
else
    $PACKS_CORE    && _RERUN_HINT="$_RERUN_HINT --core"
    $PACKS_REMOTE  && _RERUN_HINT="$_RERUN_HINT --remote"
    $PACKS_SANDBOX && _RERUN_HINT="$_RERUN_HINT --sandbox"
    $PACKS_UI      && _RERUN_HINT="$_RERUN_HINT --ui"
    $PACKS_EXTRAS  && _RERUN_HINT="$_RERUN_HINT --extras"
    for _p in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do _RERUN_HINT="$_RERUN_HINT --pack $_p"; done
    unset _p
fi

_INTERACTIVE=false
[[ -t 0 && "$YES" != true ]] && _INTERACTIVE=true
_NEEDS_CLT=false
_NEEDS_AI=false
case " ${EXTRA_PACKS[*]-} " in
    *" cooling "*|*" tmux "*) _NEEDS_CLT=true ;;
esac
case " ${EXTRA_PACKS[*]-} " in
    *" ai-clis "*) _NEEDS_AI=true ;;
esac

tuidev_preflight_prereqs "$_INTERACTIVE" "$_NEEDS_CLT" "$_NEEDS_AI" "$_RERUN_HINT"

# ----------------------------------------------------------------------------
# Migrations
# ----------------------------------------------------------------------------
#
# A first install has no legacy state, so historical fixups are noise: record
# them as applied without running any. Every other run is an upgrade of an
# existing machine — `./install.sh --pack herdr` on a year-old install is the
# common case — so pending migrations actually run, before the packs write
# anything a migration might be there to repair.

_apply_install_migrations() {
    if $TUIDEV_FRESH_INSTALL; then
        local baselined
        baselined="$(tuidev_migrations_baseline)"
        if [[ "${baselined:-0}" -gt 0 ]]; then
            print_info "new install: ${baselined} migration(s) marked applied, none run"
        fi
        return 0
    fi

    [[ -z "$(tuidev_migrations_pending)" ]] && return 0

    print_header "Applying pending migrations"
    # shellcheck disable=SC2119  # --list arg is optional; a real run is wanted
    if ! tuidev_run_migrations; then
        die "migration failed — resolve it and re-run; no packs were installed"
    fi
}

_apply_install_migrations

# ----------------------------------------------------------------------------
# Pack dispatch
# ----------------------------------------------------------------------------

# Source each selected pack, run its entrypoint cleanly (never aborting later
# packs or closing summary on one failure), and record succeeded packs.
_RUN_PACKS=()
$PACKS_CORE    && _RUN_PACKS+=(core)
$PACKS_REMOTE  && _RUN_PACKS+=(remote)
$PACKS_SANDBOX && _RUN_PACKS+=(sandbox)
$PACKS_UI      && _RUN_PACKS+=(ui)
$PACKS_EXTRAS  && _RUN_PACKS+=(extras)
for pack in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do
    _RUN_PACKS+=("$pack")
done

_PACK_IDX=0
_PACK_TOTAL=${#_RUN_PACKS[@]}
for pack in ${_RUN_PACKS[@]+"${_RUN_PACKS[@]}"}; do
    _PACK_IDX=$((_PACK_IDX + 1))
    print_info "[$_PACK_IDX/$_PACK_TOTAL] Running pack: $pack"
    if pack_run "$pack"; then
        tuidev_manifest_record pack "$pack"
    else
        print_warning "pack '$pack' finished with errors (continuing with remaining packs)"
    fi
done
unset _RUN_PACKS _PACK_IDX _PACK_TOTAL

# ----------------------------------------------------------------------------
# Cross-cutting configuration files
# ----------------------------------------------------------------------------
#
# These are written here (not in packs) because they span multiple packs
# or are fundamental to the shell experience. Packs install *tools*; this
# section writes *settings*.

print_header "Configuring the shell"

# Helper: write a cross-cutting config according to WRITE_MODE.
#   managed-block  (default) wrap repo content in tuidev managed markers.
#   adopt-existing  leave user file untouched if it exists; drop in the
#                   repo copy only when the destination is absent.
_install_cross_cutting() {
    local dest="$1" src="$2" block_id="$3"
    [[ -f "$src" ]] || return 0
    case "$WRITE_MODE" in
        adopt-existing)
            install_config "$dest" "$src" --adopt-existing
            ;;
        *)
            install_config "$dest" "$src" --managed-block "$block_id"
            ;;
    esac
}

_install_cross_cutting "$HOME/.zshrc"                  "$TUIDEV_REPO/configs/zsh/.zshrc"                   tuidev-zshrc
_install_cross_cutting "$HOME/.config/starship.toml"   "$TUIDEV_REPO/configs/starship/starship.toml"       tuidev-starship

# tmux.conf (and TPM) belong to `--pack tmux`, Neovim's config to `--pack nvim`,
# and the Claude Code / Codex configs to `--pack ai-clis`; none is written here.

# --- Git defaults ---

tuidev_git_defaults

# --- Local bin helpers ---
tuidev_install_notify "$TUIDEV_REPO"
tuidev_install_cli "$TUIDEV_REPO"

# --- Default shell ---
# chsh authenticates through PAM. Run where it cannot succeed — no TTY, or a
# PAM stack that won't authenticate the user — it emits a bare "Password:"
# prompt and fails, and the login shell silently stays bash (so none of the
# zshrc functions load on login). Attempt it only when it has a chance, and
# otherwise hand the user the exact command.
if [[ "$SHELL" != *zsh ]] && command_exists zsh; then
    zsh_path="$(command -v zsh)"
    if [[ "$DRY_RUN" == true ]]; then
        print_info "[DRY RUN] would set default shell to zsh"
    elif ! command_exists chsh; then
        print_warning "chsh is not installed; set your login shell manually:"
        print_info "    chsh -s $zsh_path"
        print_todo "Make zsh your login shell: chsh -s $zsh_path"
    elif [[ -f /etc/shells ]] && ! grep -qxF "$zsh_path" /etc/shells; then
        # chsh refuses any shell missing from /etc/shells (common for a
        # brew-installed zsh on Linux).
        print_warning "$zsh_path is not listed in /etc/shells; leaving your login shell alone."
        print_info "To switch manually:"
        print_info "    echo '$zsh_path' | sudo tee -a /etc/shells"
        print_info "    chsh -s $zsh_path"
        print_todo "Make zsh your login shell: echo '$zsh_path' | sudo tee -a /etc/shells, then chsh -s $zsh_path"
    elif [[ "$(id -u)" -eq 0 ]] || [[ -t 0 ]]; then
        # root is never prompted; anyone else needs a terminal to answer PAM.
        print_step "setting default shell to zsh"
        if ! chsh -s "$zsh_path"; then
            print_warning "could not change default shell (chsh failed)."
            print_info "Run this yourself when convenient:"
            print_info "    chsh -s $zsh_path"
            print_todo "Make zsh your login shell: chsh -s $zsh_path"
        fi
    else
        print_info "not changing your login shell: chsh needs a terminal for its password prompt."
        print_info "Run this yourself:"
        print_info "    chsh -s $zsh_path"
        print_todo "Make zsh your login shell: chsh -s $zsh_path"
    fi
fi

# ----------------------------------------------------------------------------
# Default theme
# ----------------------------------------------------------------------------
# The shipped starship config selects palette "tuidev", but the palette table
# itself is written by scripts/theme.sh. Without this step every prompt warns
# "Could not find color palette: tuidev" until a theme is applied. Respect an
# already-chosen theme; only seed the default on machines with no theme state.
if [[ "$DRY_RUN" != true && ! -f "$TUIDEV_STATE_DIR/theme" ]]; then
    if ! "$TUIDEV_REPO/scripts/theme.sh" apply tokyo-night; then
        print_warning "could not apply the default theme; run: tuidev theme tokyo-night"
    fi
fi

# ----------------------------------------------------------------------------
# Profile manifest
# ----------------------------------------------------------------------------

# Installs are additive: merge with any existing record so a pack-only run
# (./install.sh --pack NAME) doesn't erase what earlier runs installed. Groups
# only ever flip to true; extra_packs is a union; the recorded profile name is
# kept unless --profile was passed this run.
# shellcheck disable=SC2034  # profile.sh globals, read by tuidev_profile_write
_write_profile() {
    load_tuidev_profile || true   # resets the globals when there is no record
    TUIDEV_PROFILE_NAME="${PROFILE:-${TUIDEV_PROFILE_NAME:-custom}}"
    $PACKS_CORE    && TUIDEV_PACK_CORE=true
    $PACKS_REMOTE  && TUIDEV_PACK_REMOTE=true
    $PACKS_SANDBOX && TUIDEV_PACK_SANDBOX=true
    $PACKS_UI      && TUIDEV_PACK_UI=true
    $PACKS_EXTRAS  && TUIDEV_PACK_EXTRAS=true
    local p kept="" ex=""
    for p in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do
        case " $TUIDEV_EXTRA_PACKS " in
            *" $p "*) ;;
            *) TUIDEV_EXTRA_PACKS="${TUIDEV_EXTRA_PACKS:+$TUIDEV_EXTRA_PACKS }$p" ;;
        esac
    done
    # Remove any pack installed this run from excluded_packs, and add any new --without.
    for ex in ${TUIDEV_EXCLUDED_PACKS_ARR[@]+"${TUIDEV_EXCLUDED_PACKS_ARR[@]}"}; do
        [[ -n "$ex" ]] || continue
        case "$ex" in
            remote)  $PACKS_REMOTE  && continue ;;
            sandbox) $PACKS_SANDBOX && continue ;;
            ui)      $PACKS_UI      && continue ;;
            extras)  $PACKS_EXTRAS  && continue ;;
        esac
        case " ${EXTRA_PACKS[*]-} " in *" $ex "*) continue ;; esac
        kept="${kept:+$kept }$ex"
    done
    for p in ${WITHOUT_PACKS[@]+"${WITHOUT_PACKS[@]}"}; do
        case " $kept " in *" $p "*) ;; *) kept="${kept:+$kept }$p" ;; esac
    done
    TUIDEV_EXCLUDED_PACKS="$kept"
    TUIDEV_PROFILE_INSTALLED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    TUIDEV_PROFILE_REPO="$TUIDEV_REPO"
    tuidev_profile_write
    print_success "profile manifest written: $TUIDEV_PROFILE_FILE_DEFAULT"
}

# Shell-sourceable env file: the zsh helpers (tui-update, …) read this to
# locate the repo.
_write_env() {
    {
        echo "# Auto-generated by install.sh — do not edit by hand."
        echo "export TUIDEV_REPO=\"$TUIDEV_REPO\""
        echo "export TUIDEV_PROFILE=\"$TUIDEV_PROFILE_NAME\""
    } > "$TUIDEV_ENV_FILE_DEFAULT"
    print_success "shell env written: $TUIDEV_ENV_FILE_DEFAULT"
}

if [[ "$DRY_RUN" != true ]]; then
    _write_profile
    _write_env
    tuidev_manifest_record profile "$TUIDEV_PROFILE_NAME"
fi

# ----------------------------------------------------------------------------
# Performance: what the OS does behind your agents (read-only; never fatal).
# ----------------------------------------------------------------------------

print_step "Performance check (changes nothing; 'tuidev perf --fix' offers the fixes)"
{ perf_collect && perf_report --brief; } || print_info "performance check skipped"

# ----------------------------------------------------------------------------
# Post-install health check (brief summary; never aborts the summary footer).
# ----------------------------------------------------------------------------

POST_CHECK_RC=0
if [[ "$DRY_RUN" != true && "$NO_CHECK" != true && -x "$TUIDEV_REPO/scripts/health_check.sh" ]]; then
    print_header "Verification (tuidev check --brief)"
    "$TUIDEV_REPO/scripts/health_check.sh" --brief || POST_CHECK_RC=$?
fi

# ----------------------------------------------------------------------------
# Done
# ----------------------------------------------------------------------------

# shellcheck disable=SC2088  # literal ~ is intentional; items were shortened by tuidev_pretty_path
_collapse_cfg_list() {
    local list="$1" line label seen="" nl=$'\n'
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        case "$line" in
            */.local/lib/tuidev/agents/*)        label="~/.local/lib/tuidev/agents/*" ;;
            */.local/lib/tuidev/herdr-plugins/*) label="herdr tuidev.link plugin" ;;
            ~/.config/nvim/*)                    label="~/.config/nvim/*" ;;
            ~/.claude/agents/*)                  label="~/.claude/agents/*" ;;
            ~/.codex/agents/*)                   label="~/.codex/agents/*" ;;
            ~/.claude/skills/*)                  label="~/.claude/skills/*" ;;
            ~/.agents/skills/*)                  label="~/.agents/skills/*" ;;
            *)                                   label="$line" ;;
        esac
        case "$nl$seen$nl" in
            *"$nl$label$nl"*) ;;
            *) seen="${seen:+$seen$nl}$label" ;;
        esac
    done <<EOF
$list
EOF
    printf '%s' "$seen"
}

_format_outcome_list() {
    local list="$1" limit="${2:-8}" count=0 shown="" line
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        count=$((count + 1))
        if (( count <= limit )); then
            shown="${shown:+$shown, }$line"
        fi
    done <<EOF
$list
EOF
    (( count > limit )) && shown="$shown (+$((count - limit)) more)"
    printf '%s\t%s\n' "$count" "$shown"
}

_print_install_summary() {
    local has_extra=" ${EXTRA_PACKS[*]-} " row cnt txt cfg_c cfg_u cfg_n cfg_k
    local what_hdr="What happened:"
    [[ "$DRY_RUN" == true ]] && what_hdr="What would happen (dry run):"

    cfg_c="$(_collapse_cfg_list "$TUIDEV_OUTCOME_CFG_CREATED")"
    cfg_u="$(_collapse_cfg_list "$TUIDEV_OUTCOME_CFG_UPDATED")"
    cfg_n="$(_collapse_cfg_list "$TUIDEV_OUTCOME_CFG_UNCHANGED")"
    cfg_k="$(_collapse_cfg_list "$TUIDEV_OUTCOME_CFG_KEPT")"

    if [[ -n "$TUIDEV_OUTCOME_PKG_INSTALLED$TUIDEV_OUTCOME_PKG_EXISTING$cfg_c$cfg_u$cfg_n$cfg_k" || "$TUIDEV_OUTCOME_BACKUPS" -gt 0 ]]; then
        printf '%b\n' "${CYAN}${what_hdr}${NC}"
        if [[ -n "$TUIDEV_OUTCOME_PKG_INSTALLED" ]]; then
            row="$(_format_outcome_list "$TUIDEV_OUTCOME_PKG_INSTALLED" 8)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Installed (%s):               %s\n' "$cnt" "$txt"
        fi
        if [[ -n "$TUIDEV_OUTCOME_PKG_EXISTING" ]]; then
            row="$(_format_outcome_list "$TUIDEV_OUTCOME_PKG_EXISTING" 8)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Already installed — kept (%s): %s\n' "$cnt" "$txt"
        fi
        if [[ -n "$cfg_c" ]]; then
            row="$(_format_outcome_list "$cfg_c" 8)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Configs created (%s):         %s\n' "$cnt" "$txt"
        fi
        if [[ -n "$cfg_u" ]]; then
            row="$(_format_outcome_list "$cfg_u" 8)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Configs updated (%s):         %s\n' "$cnt" "$txt"
        fi
        if [[ -n "$cfg_n" ]]; then
            row="$(_format_outcome_list "$cfg_n" 8)"
            cnt="${row%%$'\t'*}"
            printf '  - Configs up to date:           %s file(s)\n' "$cnt"
        fi
        if [[ -n "$cfg_k" ]]; then
            row="$(_format_outcome_list "$cfg_k" 16)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Your configs kept (%s):       %s\n' "$cnt" "$txt"
        fi
        if (( TUIDEV_OUTCOME_BACKUPS > 0 )); then
            printf '  - Backups saved:                %s file(s) in %s\n' "$TUIDEV_OUTCOME_BACKUPS" "$(tuidev_pretty_path "$TUIDEV_BACKUP_DIR")"
        fi
        echo ""
    fi

    printf '%b\n' "${CYAN}What to expect:${NC}
  - New zsh sessions load tuidev's managed block (~/.zshrc: Starship, aliases, ~/.local/bin on PATH); your own lines outside markers are untouched."
    case "$has_extra" in
        *" ai-clis "*)
            echo "  - claude and codex run under their native sandboxes automatically (git push / gh writes prompt before running)." ;;
    esac
    case "$has_extra" in
        *" monitoring "*)
            echo "  - agents samples sessions once/min and guards runaway agent memory in the background." ;;
    esac
    case "$has_extra" in
        *" herdr "*)
            echo "  - herdr keeps agent panes running across disconnects with a live sidebar (ctrl+b prefix)." ;;
    esac
    case "$has_extra" in
        *" cooling "*)
            if is_macos; then
                echo "  - Apple Silicon fan daemon tracks sustained SoC temp (switch modes with 'agents cool')."
            fi ;;
    esac
    echo ""
}

if [[ "$DRY_RUN" == true ]]; then print_header "Dry run complete: nothing was changed"
else print_header "Installation Complete"; fi
_print_install_summary
printf '%b\n' "${GREEN}Next (Quick-Start Guide):${NC}
  - Restart your shell:  ${YELLOW}exec zsh -l${NC}
  - Command palette:     ${YELLOW}tuidev${NC}  (everything tuidev can do; ${YELLOW}tuidev update${NC} for new releases)
  - Verify & optimize:   ${YELLOW}tuidev check${NC}   |   ${YELLOW}tuidev perf --fix${NC}   |   ${YELLOW}tuidev disk --fix --pick${NC}"
case " ${EXTRA_PACKS[*]-} " in
    *" monitoring "*) printf '%b\n' "  - Monitor agents:      ${YELLOW}agents${NC}   |   ${YELLOW}agents board${NC}   |   ${YELLOW}agents watch${NC}" ;;
esac
case " ${EXTRA_PACKS[*]-} " in
    *" herdr "*)      printf '%b\n' "  - Agent multiplexer:   ${YELLOW}herdr${NC}  (ctrl+b a palette, ctrl+b space board, ctrl+b m map)" ;;
esac
case " ${EXTRA_PACKS[*]-} " in
    *" tmux "*)       printf '%b\n' "  - Durable sessions:    ${YELLOW}t NAME${NC}  (attach or create)   |   ${YELLOW}tls${NC}  (list sessions)" ;;
esac
if is_macos && $PACKS_SANDBOX; then
    printf '%b\n' "  - Seatbelt sandbox:    ${YELLOW}sbx -- CMD${NC}  (run any command under strict policy)"
fi
if is_macos && $PACKS_UI; then
    printf '%b\n' "  - Terminal & windows:  ${YELLOW}Ghostty${NC} (Cmd+Shift+, reloads config)   |   ${YELLOW}Rectangle${NC}"
fi
# An offer, not a step this run left undone: it stays out of the numbered list.
case " ${EXTRA_PACKS[*]-} " in
    *" ai-clis "*) ;;
    *) printf '%b\n' "  - Agents, sandboxed:   ${YELLOW}tuidev install --pack ai-clis${NC}  adds the Claude Code and Codex configs" ;;
esac
if [[ "$DRY_RUN" != true && "$NO_CHECK" != true && $POST_CHECK_RC -ne 0 ]]; then
    printf '%b\n' "  - Fix check items:     ${YELLOW}tuidev check --fix${NC}  repairs what it safely can; ${YELLOW}tuidev check${NC} shows every probe"
fi
# What this run's packs asked of the human (print_todo), then the warnings count.
[[ -z "$TUIDEV_TODOS" ]] || echo ""
print_todos
if (( TUIDEV_WARNINGS > 0 )); then
    echo ""
    print_info "$TUIDEV_WARNINGS warning$( ((TUIDEV_WARNINGS == 1)) || echo s ) above: scroll up, or run \`tuidev check\`"
fi
echo ""
printf '%b\n' "${CYAN}Docs (read with 'tuidev docs TOPIC'):${NC}
  tuidev docs profiles         what each profile and pack installs
  tuidev docs sandboxing       native sandboxes, sbx, escape hatches
  tuidev docs remote           other machines, links that open here, the phone
  tuidev docs agent-workflows  who needs you, what runs, cleanup, memory, history
  tuidev docs performance      what the OS does behind your agents, and what to change
"
# A dry run wrote neither file.
[[ "$DRY_RUN" == true ]] || printf '%b\n' "${CYAN}Your profile manifest:${NC} $TUIDEV_PROFILE_FILE_DEFAULT
${CYAN}What was installed:${NC}    $TUIDEV_MANIFEST_FILE  (read by tuidev uninstall)"
