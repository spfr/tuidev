#!/bin/bash
# ============================================================================
# tuidev installer (v4) — bundle & pack based, non-destructive.
# ============================================================================
#
# Usage:
#   tuidev install [--bundle NAME ...] [--pack NAME ...] [--without NAME ...]
#       [--suggest-key right|tab] [--no-overwrite] [--adopt-existing]
#       [--agent-merge] [--dry-run] [--yes] [--no-check]
#       [--list-bundles] [--list-packs] [--choose]
#
# With no flags on a terminal it shows an interactive menu explaining what
# each bundle and pack installs, lets you toggle any pack on or off, and
# offers a dry-run preview before changing anything.
# With no flags and no terminal it re-runs the packs this machine recorded
# (and its exclusions); on a new machine it installs the default bundle:
# care on macOS, server on Linux.
#
# Bundles (job-based sets; only shell includes core and edits your shell):
#   care      → monitoring + cooling
#   guard     → sandbox + secret + ai-clis + release-age + ci
#   server    → remote + sandbox + tmux + monitoring
#   shell     → core + ui + fnm
#
# Packs (all 13 live in scripts/install/packs/<name>.sh; repeatable --pack):
#   monitoring         agents CLI/reports, memory guard, sampler, bottom, SwiftBar (macOS)
#   cooling            Apple Silicon fan daemon (asks for sudo once)
#   sandbox            Seatbelt profiles + sbx wrapper (macOS only)
#   secret             OS secret-store CLI (~/.local/bin/secret)
#   ai-clis            Claude Code + Codex sandbox settings & git/gh write prompts
#   release-age        3-day minimum release age for npm, bun and uv
#   ci                 actionlint, zizmor, betterleaks
#   sandbox-container  Tier 2 container sandbox (Apple container, Podman, or Docker)
#   remote             Tailscale, mosh, SSH client config, sshd snippets
#   tmux               tmux + TPM durable sessions
#   core               zsh, Starship, modern CLIs, Ghostty (macOS), secret
#   ui                 Ghostty terminal config (macOS only)
#   fnm                Fast Node Manager + latest LTS Node
#
# Options:
#   --bundle NAME          select a bundle (repeatable): care|guard|server|shell
#   --pack NAME            select a pack (repeatable)
#   --without NAME         exclude a pack from this run (repeatable); kept on
#                          later re-runs until --pack NAME names it again
#   --suggest-key right|tab
#                          the key that accepts zsh's grey inline suggestion
#                          (right by default; tab accepts a suggestion, and
#                          completes when none shows)
#   --list-bundles         list every bundle with descriptions and flags
#   --list-packs           list every bundle and pack with descriptions
#   --choose               prompt interactively and print the chosen flags only
#   --yes, -y              skip interactive confirmation and bootstrap prompts
#   --no-check             skip the automatic `tuidev check` at the end
#   --no-overwrite,
#   --adopt-existing       leave existing config files untouched entirely
#   --agent-merge          after installing core, write a prompt listing what in
#                          your own zsh startup files clashes with tuidev's block
#                          and print the command for Claude Code or Codex (tuidev starts nothing)
#   --dry-run, -d          preview the changes without mutating anything
#   -h, --help             show this help
# ============================================================================

set -eo pipefail

# TUIDEV_REPO: canonical repo-root path. Use this (not SCRIPT_DIR) in the
# dispatcher — sourced pack scripts overwrite SCRIPT_DIR with their own dir.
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
# shellcheck source=scripts/lib/shell_clash.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/shell_clash.sh"
# shellcheck source=scripts/lib/completions.sh disable=SC1091
. "$TUIDEV_REPO/scripts/lib/completions.sh"

# Record whether the caller's own PATH already contains ~/.local/bin before
# tuidev_ensure_path adds it for this process (used by non-core installs).
_LOCAL_BIN_IN_PATH=false
case ":$PATH:" in *":$HOME/.local/bin:"*) _LOCAL_BIN_IN_PATH=true ;; esac

# Ensure ~/.local/bin and any on-disk Homebrew prefix are on PATH right away.
tuidev_ensure_path --with-brew

# Capture freshness before anything writes to $TUIDEV_STATE_DIR.
TUIDEV_FRESH_INSTALL=false
# shellcheck disable=SC2119  # STATE_DIR arg is optional; the default is wanted
tuidev_is_fresh_install && TUIDEV_FRESH_INSTALL=true

# Record every package install and config write in $TUIDEV_STATE_DIR/manifest.
tuidev_manifest_enable

# ----------------------------------------------------------------------------
# Argument parsing
# ----------------------------------------------------------------------------

BUNDLES_SELECTED=()
SELECTED_PACKS=()
WITHOUT_PACKS=()
EXPLICIT_PACKS=" "           # packs this run's flags named via --pack NAME
SUGGEST_KEY=""               # --suggest-key right|tab
WRITE_MODE="managed-block"   # or "adopt-existing"
AGENT_MERGE=false
CHOOSE_ONLY=false
LIST_BUNDLES=false
LIST_PACKS=false
YES=false
NO_CHECK=false

usage() { print_usage "$TUIDEV_REPO/install.sh" "tuidev install"; }

_array_has() {
    local needle="$1" item
    shift
    for item in "$@"; do
        [[ "$item" == "$needle" ]] && return 0
    done
    return 1
}

_set_flag() {
    local flag="$1" val="$2"
    if [[ -z "$val" || "$val" == -* ]]; then
        case "$flag" in
            --bundle)      die "--bundle: missing bundle name (run --list-bundles to see valid bundles)" ;;
            --pack)        die "--pack: missing pack name (run --list-packs to see valid packs)" ;;
            --suggest-key) die "--suggest-key: missing value (right|tab)" ;;
            *)             die "--without: missing pack name (run --list-packs to see valid packs)" ;;
        esac
    fi
    case "$flag" in
        --bundle)
            tuidev_is_valid_bundle "$val" \
                || die "unknown --bundle: $val  (valid: ${TUIDEV_VALID_BUNDLES[*]})"
            case " ${BUNDLES_SELECTED[*]-} " in *" $val "*) ;; *) BUNDLES_SELECTED+=("$val") ;; esac ;;
        --pack)
            tuidev_is_valid_pack "$val" \
                || die "unknown --pack: $val  (valid: ${TUIDEV_VALID_PACKS[*]})"
            case " ${SELECTED_PACKS[*]-} " in *" $val "*) ;; *) SELECTED_PACKS+=("$val") ;; esac
            case "$EXPLICIT_PACKS" in *" $val "*) ;; *) EXPLICIT_PACKS+="$val " ;; esac ;;
        --without)
            tuidev_is_excludable_pack "$val" \
                || die "unknown --without pack: $val (valid: ${TUIDEV_VALID_PACKS[*]})"
            case " ${WITHOUT_PACKS[*]-} " in *" $val "*) ;; *) WITHOUT_PACKS+=("$val") ;; esac ;;
        --suggest-key)
            tuidev_is_valid_suggest_key "$val" || die "unknown suggest key: $val  (use right|tab)"
            SUGGEST_KEY="$val" ;;
    esac
}

_parse_flags() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --profile|--profile=*)
                               die "--profile was removed in tuidev v4; use --bundle care|guard|server|shell (or --pack NAME)" ;;
            --bundle|--pack|--without|--suggest-key)
                               _set_flag "$1" "${2-}"; shift 2 ;;
            --bundle=*|--pack=*|--without=*|--suggest-key=*)
                               _set_flag "${1%%=*}" "${1#*=}"; shift ;;
            --no-overwrite|--adopt-existing)
                               WRITE_MODE="adopt-existing"; shift ;;
            --agent-merge)     AGENT_MERGE=true; shift ;;
            --dry-run|-d)      DRY_RUN=true; shift ;;
            --yes|-y)          YES=true; shift ;;
            --no-check)        NO_CHECK=true; shift ;;
            --list-bundles)    LIST_BUNDLES=true; shift ;;
            --list-packs)      LIST_PACKS=true; shift ;;
            --choose)          CHOOSE_ONLY=true; shift ;;
            -h|--help)         usage; exit 0 ;;
            *)                 die "unknown flag: $1  (try --help)" ;;
        esac
    done
}

_reset_selection() {
    BUNDLES_SELECTED=()
    SELECTED_PACKS=()
    WITHOUT_PACKS=()
    EXPLICIT_PACKS=" "
}

# --help, --list-bundles and --list-packs answer whatever else is on the line.
for _arg in "$@"; do
    case "$_arg" in
        -h|--help)      usage; exit 0 ;;
        --list-bundles) LIST_BUNDLES=true ;;
        --list-packs)   LIST_PACKS=true ;;
    esac
done
unset _arg
$LIST_PACKS || $LIST_BUNDLES || _parse_flags "$@"
CLI_WITHOUT=(${WITHOUT_PACKS[@]+"${WITHOUT_PACKS[@]}"})

# ----------------------------------------------------------------------------
# Pack catalog and interactive chooser
# ----------------------------------------------------------------------------

_print_bundle_catalog() {
    local b
    echo ""
    echo "Bundles (selectable via --bundle NAME, repeatable):"
    for b in "${TUIDEV_VALID_BUNDLES[@]}"; do
        printf '  %-10s  %s\n' "$b" "$(tuidev_bundle_summary "$b")"
        printf '              flags: %s\n' "$(tuidev_bundle_flags "$b")"
    done
    echo ""
    echo "Only --bundle shell (or --pack core) edits ~/.zshrc, starship.toml,"
    echo "git defaults, and your login shell. The other bundles install only"
    echo "their tools plus ~/.local/bin/tuidev and ~/.local/bin/notify.sh."
    echo ""
}

_print_pack_catalog() {
    local b p
    echo ""
    echo "Bundles (job-based sets via --bundle NAME; only shell edits your shell):"
    for b in "${TUIDEV_VALID_BUNDLES[@]}"; do
        printf '  %-10s  %s\n' "$b" "$(tuidev_bundle_summary "$b")"
    done
    echo ""
    echo "Packs (selectable via --pack NAME):"
    for p in "${TUIDEV_VALID_PACKS[@]}"; do
        printf '  %-18s %s\n' "$p" "$(tuidev_pack_summary "$p")"
    done
    echo ""
    echo "Leave any pack out of a bundle or run with --without NAME (repeatable),"
    echo "  e.g. --bundle care --without cooling. Later runs of the same bundle"
    echo "  keep it out until --pack NAME names it again."
    echo ""
    echo "Prerequisites & safety:"
    echo "  • macOS: Homebrew and Xcode Command Line Tools (the installer can"
    echo "    bootstrap both for you interactively after asking)."
    echo "  • Linux: Homebrew if installed, else apt-get / dnf / pacman."
    echo "  • Claude Code & Codex update themselves; --pack ai-clis configures them."
    echo "  • Everything is previewable (--dry-run) and removable (tuidev uninstall)."
    echo ""
}

if $LIST_BUNDLES; then
    _print_bundle_catalog
    exit 0
fi
if $LIST_PACKS; then
    _print_pack_catalog
    exit 0
fi

# Read any existing v4 profile once before prompting or writing.
REC_FOUND=false
REC_BUNDLES=""
REC_PACKS=""
REC_EXCLUDED=""
REC_SUGGEST_KEY=""
if load_tuidev_profile 2>/dev/null; then
    REC_FOUND=true
    REC_BUNDLES="$TUIDEV_BUNDLES"
    REC_PACKS="$TUIDEV_PACKS"
    REC_EXCLUDED="$TUIDEV_EXCLUDED_PACKS"
    REC_SUGGEST_KEY="$TUIDEV_PROFILE_SUGGEST_KEY"
fi

_base_named() {
    local tok prev="" out=" "
    for tok in $1; do
        case "$2:$prev:$tok" in
            explicit:--pack:*)   out+="$tok " ;;
            without:--without:*) out+="$tok " ;;
            bundle:--bundle:*)   out+="$tok " ;;
        esac
        prev="$tok"
    done
    printf '%s\n' "$out"
}

_cli_without_flags() {
    local w out=""
    for w in ${CLI_WITHOUT[@]+"${CLI_WITHOUT[@]}"}; do out="$out --without $w"; done
    printf '%s' "$out"
}

_base_included_packs() {
    local base="$1" p prev=""
    for p in $base; do
        case "$prev:$p" in
            --bundle:*)  tuidev_bundle_packs "$p" ;;
            --pack:*)    printf '%s\n' "$p" ;;
            --without:*) ;;
        esac
        prev="$p"
    done
    if [[ -z "$base" ]] && load_tuidev_profile 2>/dev/null; then
        tuidev_active_packs
    fi
}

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

# The cooling pack's fan daemon (COOLING_PLIST in packs/cooling.sh).
_FAN_PLIST=/Library/LaunchDaemons/dev.tuidev.fan.plist
_fan_daemon_installed() { is_macos && [[ -f "$_FAN_PLIST" ]]; }
_apple_silicon() { is_macos && [[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]]; }

_wizard_pack_present() {
    local p="$1" active="${2:-}"
    if [[ -n "$active" ]] && [[ "$active" == *" $p "* ]]; then
        return 0
    fi
    case "$p" in
        ui)         is_macos && [[ -f "$HOME/.config/ghostty/config" ]] && grep -qF 'tuidev managed (tuidev-ghostty)' "$HOME/.config/ghostty/config" ;;
        remote)
            if is_macos; then
                tuidev_cask_find_app tailscale-app >/dev/null || command_exists tailscale || command_exists mosh
            else
                command_exists tailscale || command_exists mosh
            fi ;;
        sandbox)    is_macos && [[ -x "$HOME/.local/bin/sbx" ]] ;;
        tmux)       command_exists tmux ;;
        fnm)        command_exists fnm ;;
        monitoring) [[ -x "$HOME/.local/bin/agents" && -d "$TUIDEV_LIB_DIR/agents" ]] ;;
        ai-clis)    [[ -f "$HOME/.codex/rules/tuidev.rules" ]] ;;
        cooling)    _fan_daemon_installed ;;
        ci)         command_exists actionlint && command_exists zizmor && command_exists betterleaks ;;
        secret)     command_exists secret ;;
        *)          return 1 ;;
    esac
}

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
        if tuidev_cask_find_app tailscale-app >/dev/null || command_exists tailscale; then found+=("Tailscale"); fi
        if tuidev_cask_find_app swiftbar >/dev/null; then found+=("SwiftBar"); fi
    else
        if command_exists tailscale; then found+=("Tailscale"); fi
    fi
    if command_exists zsh;    then found+=("zsh"); fi
    if command_exists tmux;   then found+=("tmux"); fi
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

# Canonical order of all 13 packs in the interactive toggle wizard.
_WIZARD_PACKS=(
    monitoring cooling ai-clis tmux
    sandbox secret release-age ci sandbox-container
    core ui fnm remote
)

_render_toggle_wizard() {
    local set_str="$1" c_ok="" c_off="" c_dim="" c_hdr="" c_nc="" active_set=""
    if [[ -t 2 && -z "${TUIDEV_NO_COLOR:-}${NO_COLOR:-}" ]]; then
        c_ok='\033[0;32m' c_off='\033[2m' c_dim='\033[0;36m' c_hdr='\033[1m' c_nc='\033[0m'
    fi
    if load_tuidev_profile 2>/dev/null; then
        active_set=" $(tuidev_active_packs | tr '\n' ' ') "
    fi
    local i p mark tag blurb badge="" count=0 has_cooling=false has_core=false
    for p in "${_WIZARD_PACKS[@]}"; do
        case "$set_str" in *" $p "*)
            count=$((count + 1))
            [[ "$p" != cooling ]] || has_cooling=true
            [[ "$p" != core ]] || has_core=true ;;
        esac
    done
    {
        echo ""
        for i in "${!_WIZARD_PACKS[@]}"; do
            p="${_WIZARD_PACKS[$i]}"
            case "$i" in
                0) printf '%b\n' "${c_hdr}  Agents & Workflow${c_nc}" ;;
                4) printf '\n%b\n' "${c_hdr}  Security & Supply-Chain${c_nc}" ;;
                9) printf '\n%b\n' "${c_hdr}  Shell, Remote & Runtimes${c_nc}" ;;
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
            printf '  Selected: %d pack(s) (includes sudo once for cooling%s).\n' "$count" "$( $has_core && echo "" || echo "; shell untouched" )"
        elif $has_core; then
            printf '  Selected: %d pack(s) (includes shell config).\n' "$count"
        else
            printf '  Selected: %d pack(s) (shell untouched).\n' "$count"
        fi
        echo "  Toggle # or name (e.g. '3 5' or 'tmux'), -NAME off, +NAME on, 'a' all, 'r' reset,"
        echo "  '? NAME' info, Enter confirm, 'q' cancel."
    } >&2
}

_emit_flags_from_set() {
    local base="$1" set_str="$2" base_bundles out="" base_set=" " p b base_wo use_bundles=false
    base_bundles="$(_base_named "$base" bundle)"
    base_wo="$(_base_named "$base" without)"
    if [[ -n "${base_bundles// /}" && -n "${set_str// /}" ]]; then
        local b_flags="" b_set=""
        for b in $base_bundles; do b_flags="${b_flags:+$b_flags }--bundle $b"; done
        b_set="$(_flags_to_pack_set "$b_flags")"
        use_bundles=true
        out="$b_flags"
        base_set="$b_set"
    fi
    if $use_bundles; then
        for p in $base_set; do
            case "$set_str" in *" $p "*) ;; *) out="$out --without $p" ;; esac
        done
        for p in "${TUIDEV_VALID_PACKS[@]}"; do
            case "$set_str" in *" $p "*)
                if [[ "$base_set" != *" $p "* ]]; then out="$out --pack $p"; fi ;;
            esac
        done
    else
        for p in "${TUIDEV_VALID_PACKS[@]}"; do
            case "$set_str" in *" $p "*) out="${out:+$out }--pack $p" ;; esac
        done
    fi
    if [[ -n "$out" ]]; then
        for p in $base_wo; do
            case "$set_str" in *" $p "*) continue ;; esac
            case " $out " in *" --without $p "*) ;; *) out="$out --without $p" ;; esac
        done
    fi
    printf '%s\n' "$out"
}

_pick_add_packs() {
    local included avail_packs=() avail_bundles=() recorded_bundles="" p b idx=0 choice tok picked="" toks=()
    local items=() kinds=()
    included=" $(_base_included_packs "" | tr '\n' ' ') "
    if load_tuidev_profile 2>/dev/null; then
        recorded_bundles=" $TUIDEV_BUNDLES "
    fi
    for p in "${TUIDEV_VALID_PACKS[@]}"; do
        case "$included" in *" $p "*) continue ;; esac
        avail_packs+=("$p")
    done
    for b in "${TUIDEV_VALID_BUNDLES[@]}"; do
        local missing=false bp
        case "$recorded_bundles" in *" $b "*) continue ;; esac
        while IFS= read -r bp; do
            [[ -n "$bp" ]] || continue
            case "$included" in *" $bp "*) ;; *) missing=true; break ;; esac
        done < <(tuidev_bundle_packs "$b")
        $missing && avail_bundles+=("$b")
    done

    if [[ ${#avail_packs[@]} -eq 0 && ${#avail_bundles[@]} -eq 0 ]]; then
        echo "  All bundles and packs are already installed." >&2
        return 1
    fi

    {
        echo ""
        if [[ ${#avail_packs[@]} -gt 0 ]]; then
            echo "Packs not yet installed on this machine:"
            echo ""
            for p in "${avail_packs[@]}"; do
                idx=$((idx + 1))
                items+=("$p")
                kinds+=(pack)
                printf '  %2d) %-18s %-20s %s\n' "$idx" "$p" "($(tuidev_pack_tag "$p"))" "$(tuidev_pack_blurb "$p")"
            done
        fi
        if [[ ${#avail_bundles[@]} -gt 0 ]]; then
            echo ""
            echo "Bundles with packs not yet installed:"
            echo ""
            for b in "${avail_bundles[@]}"; do
                idx=$((idx + 1))
                items+=("$b")
                kinds+=(bundle)
                printf '  %2d) %-18s %-20s %s\n' "$idx" "$b" "(bundle)" "$(tuidev_bundle_summary "$b")"
            done
        fi
        echo ""
        echo "  Enter numbers or pack/bundle names separated by spaces (e.g. 1 3 or tmux care),"
        echo "  'a' for all missing packs, or q to cancel."
        printf '  Add packs/bundles: '
    } >&2

    read -r choice || [[ -n "$choice" ]] || return 1
    case "$choice" in
        q|Q|"") return 1 ;;
        a|A|all|ALL)
            for p in "${avail_packs[@]}"; do
                picked="${picked:+$picked }--pack $p"
            done ;;
        *)
            choice="${choice//,/ }"
            read -r -a toks <<< "$choice"
            for tok in ${toks[@]+"${toks[@]}"}; do
                local chosen="" kind=""
                if [[ "$tok" =~ ^[0-9]{1,3}$ ]] && (( 10#$tok >= 1 && 10#$tok <= ${#items[@]} )); then
                    chosen="${items[10#$tok - 1]}"
                    kind="${kinds[10#$tok - 1]}"
                elif tuidev_is_valid_pack "$tok"; then
                    chosen="$tok"
                    kind=pack
                elif tuidev_is_valid_bundle "$tok"; then
                    chosen="$tok"
                    kind=bundle
                else
                    echo "  Ignoring unknown selection: $tok" >&2
                    continue
                fi
                case " $picked " in *"--$kind $chosen "*) continue ;; esac
                picked="${picked:+$picked }--$kind $chosen"
            done ;;
    esac
    [[ -n "$picked" ]] || return 1
    REPLY="$picked"
    return 0
}

_pick_optional_packs() {
    local base="$1"
    if [[ -z "$base" ]]; then
        _pick_add_packs
        return $?
    fi
    _WIZARD_RAN=true
    local init_set set_str choice tok raw op target sum notes known unknown toks=()
    init_set="$(_flags_to_pack_set "$base")"
    set_str="$init_set"
    notes="  Unchecking a pack leaves it out of this run; it does not uninstall one already installed (tuidev uninstall does)."

    while :; do
        _render_toggle_wizard "$set_str"
        [[ -z "$notes" ]] || printf '%s\n' "$notes" >&2
        notes=""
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
                if [[ -z "$REPLY" ]]; then
                    echo "  No packs selected — nothing to install." >&2
                    [[ -t 0 ]] && continue
                    return 1
                fi
                return 0 ;;
            r|R|reset|RESET)
                set_str="$init_set"
                [[ -t 0 ]] && continue
                REPLY="$(_emit_flags_from_set "$base" "$set_str")"
                return 0 ;;
            a|A|all|ALL)
                set_str=" "
                for tok in "${_WIZARD_PACKS[@]}"; do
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
                    if [[ "$target" =~ ^[0-9]{1,3}$ ]] && (( 10#$target >= 1 && 10#$target <= ${#_WIZARD_PACKS[@]} )); then
                        target="${_WIZARD_PACKS[10#$target - 1]}"
                    fi
                    sum="$(tuidev_pack_summary "$target")"
                    if [[ -n "$sum" ]]; then
                        notes="  $target: $sum"
                    else
                        notes="  Unknown pack: $target"
                    fi
                fi
                [[ -t 0 ]] && continue
                [[ -z "$notes" ]] || printf '%s\n' "$notes" >&2
                REPLY="$(_emit_flags_from_set "$base" "$set_str")"
                return 0 ;;
            *)
                choice="${choice//,/ }"
                read -r -a toks <<< "$choice"
                known=0 unknown=""
                for tok in ${toks[@]+"${toks[@]}"}; do
                    raw="$tok" op=toggle
                    case "$tok" in
                        +*) op=on; tok="${tok#+}" ;;
                        -*) op=off; tok="${tok#-}" ;;
                    esac
                    target=""
                    if [[ "$tok" =~ ^[0-9]{1,3}$ ]] && (( 10#$tok >= 1 && 10#$tok <= ${#_WIZARD_PACKS[@]} )); then
                        target="${_WIZARD_PACKS[10#$tok - 1]}"
                    elif tuidev_is_valid_pack "$tok"; then
                        target="$tok"
                    else
                        unknown="${unknown:+$unknown }$raw"
                        continue
                    fi
                    known=$((known + 1))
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
                    if (( known == 0 )); then
                        echo "  Unknown selection: $unknown (nothing toggled; run --list-packs to see packs)" >&2
                        return 1
                    fi
                    [[ -z "$unknown" ]] || echo "  Ignoring unknown selection: $unknown" >&2
                    REPLY="$(_emit_flags_from_set "$base" "$set_str")"
                    if [[ -z "$REPLY" ]]; then
                        echo "  No packs selected — nothing to install." >&2
                        return 1
                    fi
                    return 0
                fi
                [[ -z "$unknown" ]] || notes="  Ignoring unknown selection: $unknown" ;;
        esac
    done
}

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
            echo "  1) Mac / Workstation care (recommended)         [--bundle care]"
        else
            echo "  1) Mac / Workstation care                       [--bundle care]"
        fi
        echo "     Agent monitor & memory guard, plus Apple Silicon fan control (sudo once)."
        echo "     Leaves ~/.zshrc, starship.toml, gitconfig, and your login shell alone."
        echo ""
        echo "  2) Security & sandbox guard                     [--bundle guard]"
        echo "     Seatbelt sbx (macOS), secret, Claude Code & Codex sandboxes, 3-day"
        echo "     release-age, and CI scanners. Leaves your shell config alone."
        echo ""
        echo "  3) Modern shell + desktop                       [--bundle shell]"
        echo "     zsh, Starship prompt, modern CLI tools, Ghostty (macOS), secret, fnm."
        echo ""
        if is_macos; then
            echo "  4) Always-on / headless server                  [--bundle server]"
        else
            echo "  4) Always-on / headless server (recommended)    [--bundle server]"
        fi
        echo "     Tailscale, mosh, SSH, Seatbelt (macOS), tmux durable sessions, and agent"
        echo "     monitor. Leaves your shell config alone."
        echo ""
        echo "  5) Custom                                       [toggle packs]"
        echo "     Toggle any of the 13 packs directly (including core)."
        if [[ -n "$existing" ]]; then
            echo ""
            echo "  6) Add packs or bundles to current install      [--pack ... / --bundle ...]"
            echo "     Pick from bundles and packs not yet installed on this machine."
        fi
        echo ""
        echo "  Tips: add + to toggle packs in a bundle (e.g. 1+), type ? for full catalog."
        echo "  Every choice can be previewed (--dry-run) and undone (tuidev uninstall)."
        echo ""
    } >&2
}

_choose_install() {
    local def=1 answer="" existing="" max_choice=5 attempts=0
    is_macos || def=4

    if ! $TUIDEV_FRESH_INSTALL && load_tuidev_profile 2>/dev/null; then
        local active_str
        active_str="$(tuidev_active_packs | tr '\n' ' ')"
        active_str="${active_str% }"
        existing=""
        [[ -z "${TUIDEV_BUNDLES// /}" ]] || existing="bundles=${TUIDEV_BUNDLES// /, }"
        [[ -z "$active_str" ]] || existing="${existing:+$existing }(${active_str// /, })"
        [[ -z "${TUIDEV_EXCLUDED_PACKS// /}" ]] || existing="${existing:+$existing, }left out: ${TUIDEV_EXCLUDED_PACKS}"
        max_choice=6
    fi

    _print_choose_menu "$def" "$existing"

    while :; do
        printf '  Choice [%s], ? for details, or q to quit: ' "$def" >&2
        if ! read -r answer && [[ -z "$answer" ]]; then
            return 1
        fi
        answer="${answer#"${answer%%[![:space:]]*}"}"
        answer="${answer%"${answer##*[![:space:]]}"}"
        case "${answer:-$def}" in
            1)  REPLY="--bundle care"; return 0 ;;
            2)  REPLY="--bundle guard"; return 0 ;;
            3)  REPLY="--bundle shell"; return 0 ;;
            4)  REPLY="--bundle server"; return 0 ;;
            1+) _pick_optional_packs "--bundle care$(_cli_without_flags)"; return $? ;;
            2+) _pick_optional_packs "--bundle guard$(_cli_without_flags)"; return $? ;;
            3+) _pick_optional_packs "--bundle shell$(_cli_without_flags)"; return $? ;;
            4+) _pick_optional_packs "--bundle server$(_cli_without_flags)"; return $? ;;
            5|c|C)
                local base_flag="--bundle care"
                is_macos || base_flag="--bundle server"
                _pick_optional_packs "${base_flag}$(_cli_without_flags)"; return $?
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
        attempts=$((attempts + 1))
        if [[ ! -t 0 ]] || (( attempts >= 3 )); then
            return 1
        fi
        printf '  Invalid choice "%s" — enter 1-%s, 1+-4+, ? for details, or q to quit.\n' "$answer" "$max_choice" >&2
    done
}

_no_packs_named() {
    [[ ${#BUNDLES_SELECTED[@]} -eq 0 && ${#SELECTED_PACKS[@]} -eq 0 ]]
}

_WIZARD_RAN=false
_menu_reply() {
    local w
    if ! $_WIZARD_RAN; then
        for w in ${CLI_WITHOUT[@]+"${CLI_WITHOUT[@]}"}; do
            case " $REPLY " in *" --without $w "*) ;; *) REPLY="$REPLY --without $w" ;; esac
        done
    fi
    _WIZARD_RAN=false
}

if $CHOOSE_ONLY; then
    _choose_install || exit 1
    _menu_reply
    printf '%s\n' "$REPLY"
    exit 0
fi

_setting_only() { { [[ -n "$SUGGEST_KEY" ]] || $AGENT_MERGE; } && $REC_FOUND; }
CHOSE_INTERACTIVELY=false
CHOSEN_FLAGS=""
if _no_packs_named && [[ -t 0 ]] && [[ "$YES" != true ]] && ! _setting_only; then
    _choose_install || { print_info "nothing installed"; exit 0; }
    _menu_reply
    CHOSE_INTERACTIVELY=true
    CHOSEN_FLAGS="$REPLY"
    _reset_selection
    # shellcheck disable=SC2086
    _parse_flags $REPLY
fi

if $CHOSE_INTERACTIVELY && [[ "$DRY_RUN" != true ]] && [[ "$YES" != true ]] && [[ -t 0 ]]; then
    while :; do
        printf '\n  Ready to run: tuidev install %s\n' "$CHOSEN_FLAGS" >&2
        printf '  Proceed? [Y]es / [t]oggle tools / [p]review first (--dry-run) / [n]o: ' >&2
        read -r _confirm_reply || _confirm_reply=n
        case "$_confirm_reply" in
            t|T)
                if _pick_optional_packs "$CHOSEN_FLAGS"; then
                    _WIZARD_RAN=false
                    CHOSEN_FLAGS="$REPLY"
                    _reset_selection
                    # shellcheck disable=SC2086
                    _parse_flags $CHOSEN_FLAGS
                fi
                ;;
            p|P)
                _merge_flag=""; $AGENT_MERGE && _merge_flag="--agent-merge"
                # shellcheck disable=SC2086
                "$TUIDEV_REPO/install.sh" $CHOSEN_FLAGS ${SUGGEST_KEY:+--suggest-key "$SUGGEST_KEY"} $_merge_flag --dry-run < /dev/null || true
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
    unset _confirm_reply _merge_flag
fi

# Re-run recorded packs when no flags are given (or default bundle on fresh machine).
_REUSED_RECORD=false
_NO_FLAGS="no flags given"
{ [[ -z "$SUGGEST_KEY" ]] && ! $AGENT_MERGE; } || _NO_FLAGS="no bundle or pack named"
if _no_packs_named && $REC_FOUND; then
    if [[ -n "${REC_BUNDLES// /}" ]]; then
        for _b in $REC_BUNDLES; do
            tuidev_is_valid_bundle "$_b" || continue
            BUNDLES_SELECTED+=("$_b")
        done
    fi
    _flags="" _rec_ex=" $REC_EXCLUDED "
    for _p in $REC_PACKS; do
        tuidev_is_valid_pack "$_p" || continue
        case " ${SELECTED_PACKS[*]-} " in *" $_p "*) ;; *) SELECTED_PACKS+=("$_p") ;; esac
        case "$_rec_ex" in *" $_p "*) ;; *) _flags="$_flags --pack $_p" ;; esac
    done
    if [[ ${#BUNDLES_SELECTED[@]} -gt 0 || ${#SELECTED_PACKS[@]} -gt 0 ]]; then
        print_info "$_NO_FLAGS — re-running this machine's recorded packs:$_flags"
        _REUSED_RECORD=true
    fi
    unset _b _p _flags _rec_ex
fi

if _no_packs_named; then
    if is_macos; then
        print_info "$_NO_FLAGS — defaulting to --bundle care"
        BUNDLES_SELECTED=(care)
    else
        print_info "$_NO_FLAGS — defaulting to --bundle server"
        BUNDLES_SELECTED=(server)
    fi
fi

# Expand bundles into SELECTED_PACKS (preserving order, deduplicated).
for _b in ${BUNDLES_SELECTED[@]+"${BUNDLES_SELECTED[@]}"}; do
    while IFS= read -r _p; do
        [[ -n "$_p" ]] || continue
        case " ${SELECTED_PACKS[*]-} " in *" $_p "*) ;; *) SELECTED_PACKS+=("$_p") ;; esac
    done < <(tuidev_bundle_packs "$_b")
done
unset _b _p

_SELECTED=" ${SELECTED_PACKS[*]-} "

# Re-running a recorded bundle/install keeps recorded exclusions unless named again.
_KEPT_EXCL=""
_BUNDLE_RERUN=false
if [[ ${#BUNDLES_SELECTED[@]} -gt 0 && -n "$REC_BUNDLES" ]]; then
    for _b in "${BUNDLES_SELECTED[@]}"; do
        case " $REC_BUNDLES " in *" $_b "*) _BUNDLE_RERUN=true; break ;; esac
    done
    unset _b
fi
if $_REUSED_RECORD || $_BUNDLE_RERUN; then
    _hint=""
    for _x in $REC_EXCLUDED; do
        tuidev_is_excludable_pack "$_x" || continue
        case "$_SELECTED" in *" $_x "*) ;; *) continue ;; esac
        case "$EXPLICIT_PACKS" in *" $_x "*) continue ;; esac
        case " ${WITHOUT_PACKS[*]-} " in *" $_x "*) continue ;; esac
        WITHOUT_PACKS+=("$_x")
        _KEPT_EXCL="${_KEPT_EXCL:+$_KEPT_EXCL }$_x"
        _hint="${_hint:+$_hint, }--pack $_x"
    done
    [[ -z "$_KEPT_EXCL" ]] \
        || print_info "still left out, as recorded: $_KEPT_EXCL (to add one back, name it: $_hint)"
    unset _x _hint
fi

# Apply --without exclusions.
if [[ ${#WITHOUT_PACKS[@]} -gt 0 ]]; then
    for _w in "${WITHOUT_PACKS[@]}"; do
        case " $_KEPT_EXCL " in *" $_w "*) continue ;; esac
        if [[ "$EXPLICIT_PACKS" == *" $_w "* ]]; then
            print_info "--without $_w cancels --pack $_w: $_w is left out"
        elif [[ "$_SELECTED" != *" $_w "* ]]; then
            print_info "--without $_w: $_w is not part of this selection; nothing to leave out"
        fi
    done
    _kept_packs=()
    for _p in ${SELECTED_PACKS[@]+"${SELECTED_PACKS[@]}"}; do
        _skip=false
        for _w in "${WITHOUT_PACKS[@]}"; do
            [[ "$_p" == "$_w" ]] && { _skip=true; break; }
        done
        $_skip || _kept_packs+=("$_p")
    done
    SELECTED_PACKS=(${_kept_packs[@]+"${_kept_packs[@]}"})
    unset _w _p _skip _kept_packs
    if [[ ${#SELECTED_PACKS[@]} -eq 0 ]]; then
        die "nothing left to install after --without ${WITHOUT_PACKS[*]}"
    fi
fi

# Note previously excluded packs that this run installs again.
_back=""
for _x in $REC_EXCLUDED; do
    case " ${SELECTED_PACKS[*]-} " in *" $_x "*) _back="${_back:+$_back }$_x" ;; esac
done
[[ -z "$_back" ]] || print_info "no longer left out (this run installs it): $_back"
unset _x _back

_has_selected() {
    local needle="$1" p
    for p in ${SELECTED_PACKS[@]+"${SELECTED_PACKS[@]}"}; do
        [[ "$p" == "$needle" ]] && return 0
    done
    return 1
}

PACKS_CORE=false
_has_selected core && PACKS_CORE=true

# ----------------------------------------------------------------------------
# Suggest key
# ----------------------------------------------------------------------------

_ask_suggest_key() {
    local answer="" tries=0
    printf '\n  Accept the grey command suggestion with: [1] Right arrow (Tab keeps completing)  [2] Tab (completes only when no suggestion shows)\n' >&2
    while (( tries < 3 )); do
        printf '  Choice [1] (to change it later: tuidev install --suggest-key right|tab): ' >&2
        read -r answer || [[ -n "$answer" ]] || return 1
        answer="${answer#"${answer%%[![:space:]]*}"}"
        answer="${answer%"${answer##*[![:space:]]}"}"
        case "$answer" in
            ""|1|r|R|right) REPLY=right; return 0 ;;
            2|t|T|tab)      REPLY=tab; return 0 ;;
        esac
        tries=$((tries + 1))
    done
    return 1
}

_resolve_suggest_key() {
    SUGGEST_KEY_RECORD="${SUGGEST_KEY:-$REC_SUGGEST_KEY}"
    if [[ -z "$SUGGEST_KEY_RECORD" && -t 0 && "$YES" != true && "$DRY_RUN" != true ]]; then
        if _ask_suggest_key; then SUGGEST_KEY_RECORD="$REPLY"; fi
    fi
    SUGGEST_KEY_ACTIVE="${SUGGEST_KEY_RECORD:-right}"
}

# One install or update at a time (scripts/lib/lock.sh).
if [[ "$DRY_RUN" != true ]]; then
    tuidev_update_lock || exit 1
    trap tuidev_update_unlock EXIT
fi

# Prompt for suggest-key only when core is selected (or explicitly passed).
if [[ "$PACKS_CORE" == true || -n "$SUGGEST_KEY" ]]; then
    _resolve_suggest_key
else
    SUGGEST_KEY_RECORD="$REC_SUGGEST_KEY"
    SUGGEST_KEY_ACTIVE="${SUGGEST_KEY_RECORD:-right}"
fi

# ----------------------------------------------------------------------------
# Pre-flight & prerequisites
# ----------------------------------------------------------------------------

print_header "tuidev installer"

# An expected skip for ui off macOS when selected via a bundle; explicit --pack ui warns.
if _has_selected ui && ! is_macos; then
    case "$EXPLICIT_PACKS" in
        *" ui "*) print_warning "--pack ui is macOS-only; skipping on $(uname)" ;;
        *)        print_info "ui is macOS-only; skipping it on $(uname)" ;;
    esac
fi

[[ ${#BUNDLES_SELECTED[@]} -gt 0 ]] && print_info "--bundle: ${BUNDLES_SELECTED[*]}"
print_info "packs:    ${SELECTED_PACKS[*]}"
[[ ${#WITHOUT_PACKS[@]} -gt 0 ]] && print_info "--without: ${WITHOUT_PACKS[*]}"
print_info "write:    $WRITE_MODE"
print_info "dry-run:  $DRY_RUN"

_RERUN_HINT="tuidev install"
if [[ ${#BUNDLES_SELECTED[@]} -gt 0 ]]; then
    _hint_base=""
    for _b in "${BUNDLES_SELECTED[@]}"; do
        _RERUN_HINT="$_RERUN_HINT --bundle $_b"
        _hint_base="${_hint_base:+$_hint_base }--bundle $_b"
    done
    _base_set="$(_flags_to_pack_set "$_hint_base")"
    for _p in "${SELECTED_PACKS[@]}"; do
        case "$_base_set" in *" $_p "*) ;; *) _RERUN_HINT="$_RERUN_HINT --pack $_p" ;; esac
    done
    for _p in ${WITHOUT_PACKS[@]+"${WITHOUT_PACKS[@]}"}; do
        _RERUN_HINT="$_RERUN_HINT --without $_p"
    done
    unset _p _b _base_set _hint_base
else
    for _p in "${SELECTED_PACKS[@]}"; do _RERUN_HINT="$_RERUN_HINT --pack $_p"; done
    unset _p
fi

_INTERACTIVE=false
[[ -t 0 && "$YES" != true ]] && _INTERACTIVE=true
_NEEDS_CLT=false
_NEEDS_AI=false
if _has_selected cooling || _has_selected tmux; then _NEEDS_CLT=true; fi
if _has_selected ai-clis; then _NEEDS_AI=true; fi

tuidev_preflight_prereqs "$_INTERACTIVE" "$_NEEDS_CLT" "$_NEEDS_AI" "$_RERUN_HINT"

# ----------------------------------------------------------------------------
# Migrations
# ----------------------------------------------------------------------------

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

_pack_order() {
    _RUN_PACKS=(${SELECTED_PACKS[@]+"${SELECTED_PACKS[@]}"})
    return 0
}

_dispatch_packs() {
    local _dp_pack _dp_idx=0 _dp_total=${#_RUN_PACKS[@]} _dp_w0 _dp_wn _dp_rc
    _PLANNED_PACKS=" ${_RUN_PACKS[*]-} "
    _PACKS_OK=" "
    _PACKS_WARNED=" "
    for _dp_pack in ${_RUN_PACKS[@]+"${_RUN_PACKS[@]}"}; do
        _dp_idx=$((_dp_idx + 1))
        print_info "[$_dp_idx/$_dp_total] Running pack: $_dp_pack"
        if ! pack_script "$_dp_pack" >/dev/null; then
            print_warning "pack missing: $_dp_pack (not recorded as installed)"
            _PACKS_WARNED+="$_dp_pack "
            continue
        fi
        _dp_w0=$TUIDEV_WARNINGS _dp_rc=0
        pack_run "$_dp_pack" || _dp_rc=$?
        if [[ $_dp_rc -ne 0 ]] && ! declare -F "$(pack_entrypoint "$_dp_pack")" >/dev/null; then
            _PACKS_WARNED+="$_dp_pack "
            continue
        fi
        tuidev_manifest_record pack "$_dp_pack"
        _dp_wn=$((TUIDEV_WARNINGS - _dp_w0))
        if [[ $_dp_rc -ne 0 ]]; then
            print_warning "pack '$_dp_pack' finished with errors (exit $_dp_rc; continuing with remaining packs)"
            _PACKS_WARNED+="$_dp_pack "
        elif (( _dp_wn > 0 )); then
            print_info "pack '$_dp_pack' finished with $_dp_wn warning(s) (continuing with remaining packs)"
            _PACKS_WARNED+="$_dp_pack "
        else
            _PACKS_OK+="$_dp_pack "
        fi
    done
    return 0
}

_pack_order
_dispatch_packs

# ----------------------------------------------------------------------------
# Cross-cutting configuration files & base runtime
# ----------------------------------------------------------------------------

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

if [[ "$PACKS_CORE" == true ]]; then
    print_header "Configuring the shell"

    tuidev_shell_install "$TUIDEV_REPO/configs/zsh/.zshrc" "$WRITE_MODE"
    if $AGENT_MERGE; then
        if [[ "$WRITE_MODE" == adopt-existing ]]; then
            print_info "--agent-merge: nothing to merge under --adopt-existing (tuidev's block is not written into an existing ~/.zshrc)"
        else
            tuidev_shell_agent_merge "$TUIDEV_REPO/configs/zsh/.zshrc"
        fi
    fi
    _install_cross_cutting "$HOME/.config/starship.toml" "$TUIDEV_REPO/configs/starship/starship.toml" tuidev-starship

    completions_install_step || true
    tuidev_git_defaults

    # --- Local bin helpers ---
    tuidev_install_notify "$TUIDEV_REPO"
    tuidev_install_prompt_shell || print_warning "$HOME/.local/bin/tuidev-sh not linked (the prompt's pin marks run in sh)"
    tuidev_install_cli "$TUIDEV_REPO"

    # --- Default shell ---
    if [[ "$SHELL" != *zsh ]] && command_exists zsh; then
        zsh_path="$(command -v zsh)"
        if [[ "$DRY_RUN" == true ]]; then
            print_info "[DRY RUN] would set default shell to zsh"
        elif ! command_exists chsh; then
            print_warning "chsh is not installed; set your login shell manually:"
            print_info "    chsh -s $zsh_path"
            print_todo "Make zsh your login shell: chsh -s $zsh_path"
        elif [[ -f /etc/shells ]] && ! grep -qxF "$zsh_path" /etc/shells; then
            print_warning "$zsh_path is not listed in /etc/shells; leaving your login shell alone."
            print_info "To switch manually:"
            print_info "    echo '$zsh_path' | sudo tee -a /etc/shells"
            print_info "    chsh -s $zsh_path"
            print_todo "Make zsh your login shell: echo '$zsh_path' | sudo tee -a /etc/shells, then chsh -s $zsh_path"
        elif [[ "$(id -u)" -eq 0 ]] || [[ -t 0 ]]; then
            print_step "setting default shell to zsh"
            login_shell_was="$(tuidev_login_shell)"
            if ! chsh -s "$zsh_path"; then
                print_warning "could not change default shell (chsh failed)."
                print_info "Run this yourself when convenient:"
                print_info "    chsh -s $zsh_path"
                print_todo "Make zsh your login shell: chsh -s $zsh_path"
            else
                tuidev_manifest_record_login_shell "$login_shell_was" "$zsh_path"
            fi
        else
            print_info "not changing your login shell: chsh needs a terminal for its password prompt."
            print_info "Run this yourself:"
            print_info "    chsh -s $zsh_path"
            print_todo "Make zsh your login shell: chsh -s $zsh_path"
        fi
    fi
else
    print_header "Installing tuidev CLI helpers"
    print_info "core not selected — leaving ~/.zshrc, starship.toml, gitconfig, and login shell untouched"
    tuidev_install_notify "$TUIDEV_REPO"
    tuidev_install_cli "$TUIDEV_REPO"
    if ! $_LOCAL_BIN_IN_PATH; then
        print_todo "Add ~/.local/bin to your shell PATH (e.g. export PATH=\"\$HOME/.local/bin:\$PATH\")"
    fi
fi

# ----------------------------------------------------------------------------
# Default theme (only when core, ui, or tmux is selected)
# ----------------------------------------------------------------------------
_NEED_THEME=false
if _has_selected core || _has_selected ui || _has_selected tmux; then
    _NEED_THEME=true
fi
if $_NEED_THEME && [[ "$DRY_RUN" != true && ! -f "$TUIDEV_STATE_DIR/theme" ]]; then
    if ! "$TUIDEV_REPO/scripts/theme.sh" apply tokyo-night; then
        print_warning "could not apply the default theme; run: tuidev theme tokyo-night"
    fi
fi
unset _NEED_THEME

# ----------------------------------------------------------------------------
# Profile manifest (v4)
# ----------------------------------------------------------------------------

# shellcheck disable=SC2034  # profile.sh globals, read by tuidev_profile_write
_write_profile() {
    load_tuidev_profile || true
    TUIDEV_PROFILE_VERSION="4"
    local p kept="" ex=""
    for p in ${SELECTED_PACKS[@]+"${SELECTED_PACKS[@]}"}; do
        case " $TUIDEV_PACKS " in
            *" $p "*) ;;
            *) TUIDEV_PACKS="${TUIDEV_PACKS:+$TUIDEV_PACKS }$p" ;;
        esac
    done
    for p in ${BUNDLES_SELECTED[@]+"${BUNDLES_SELECTED[@]}"}; do
        case " $TUIDEV_BUNDLES " in
            *" $p "*) ;;
            *) TUIDEV_BUNDLES="${TUIDEV_BUNDLES:+$TUIDEV_BUNDLES }$p" ;;
        esac
    done
    for ex in ${TUIDEV_EXCLUDED_PACKS_ARR[@]+"${TUIDEV_EXCLUDED_PACKS_ARR[@]}"}; do
        [[ -n "$ex" ]] || continue
        case " ${SELECTED_PACKS[*]-} " in *" $ex "*) continue ;; esac
        kept="${kept:+$kept }$ex"
    done
    for p in ${WITHOUT_PACKS[@]+"${WITHOUT_PACKS[@]}"}; do
        case "${_SELECTED:- }" in *" $p "*) ;; *) continue ;; esac
        case " $kept " in *" $p "*) ;; *) kept="${kept:+$kept }$p" ;; esac
    done
    TUIDEV_EXCLUDED_PACKS="$kept"
    [[ -z "${SUGGEST_KEY_RECORD:-}" ]] || TUIDEV_PROFILE_SUGGEST_KEY="$SUGGEST_KEY_RECORD"
    TUIDEV_PROFILE_INSTALLED_AT="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    TUIDEV_PROFILE_REPO="$TUIDEV_REPO"
    tuidev_profile_write
    if [[ "$DRY_RUN" == true ]]; then
        print_info "[DRY RUN] packs it would record as left out (excluded_packs): ${kept:-none}"
        print_info "[DRY RUN] suggestion key it would record (suggest_key): ${TUIDEV_PROFILE_SUGGEST_KEY:-none (right, the default)}"
    else
        print_success "profile manifest written: $TUIDEV_PROFILE_FILE_DEFAULT"
    fi
}

_write_env() {
    {
        echo "# Auto-generated by install.sh — do not edit by hand."
        echo "export TUIDEV_REPO=\"$TUIDEV_REPO\""
        echo "export TUIDEV_SUGGEST_KEY=\"${TUIDEV_PROFILE_SUGGEST_KEY:-right}\""
    } > "$TUIDEV_ENV_FILE_DEFAULT"
    print_success "shell env written: $TUIDEV_ENV_FILE_DEFAULT"
}

if [[ "$DRY_RUN" != true ]]; then
    _write_profile
    _write_env
    for _b in ${BUNDLES_SELECTED[@]+"${BUNDLES_SELECTED[@]}"}; do
        tuidev_manifest_record bundle "$_b"
    done
    unset _b
else
    _write_profile
fi

# ----------------------------------------------------------------------------
# Performance: what the OS does behind your agents (read-only; never fatal).
# ----------------------------------------------------------------------------

# A dry run changed nothing, so the machine measured is the one before the
# plan above (its git defaults and ~/.zshrc fix two of the findings): no
# check then. The findings are advice with their own count line, not this
# run's warnings: they stay out of the count at the end.
if [[ "$DRY_RUN" == true ]]; then
    print_step "Performance check: after a real run ('tuidev perf' measures this machine now)"
else
    print_step "Performance check (changes nothing; 'tuidev perf --fix' offers the fixes)"
    _perf_w0=$TUIDEV_WARNINGS
    { perf_collect && perf_report --brief; } || print_info "performance check skipped"
    TUIDEV_WARNINGS=$_perf_w0
fi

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
            */.local/lib/tuidev/agents/*) label="~/.local/lib/tuidev/agents/*" ;;
            "~"/.claude/agents/*)         label="~/.claude/agents/*" ;;
            "~"/.codex/agents/*)          label="~/.codex/agents/*" ;;
            "~"/.claude/skills/*)         label="~/.claude/skills/*" ;;
            "~"/.agents/skills/*)         label="~/.agents/skills/*" ;;
            *)                            label="$line" ;;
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

_landed() {
    case "$_PLANNED_PACKS" in *" $1 "*) ;; *) return 1 ;; esac
    [[ "$DRY_RUN" == true ]] && return 0
    if [[ -n "${2:-}" ]]; then
        command_exists "$2"
    else
        case "$_PACKS_OK" in *" $1 "*) return 0 ;; esac
        return 1
    fi
}

_print_install_summary() {
    local row cnt txt cfg_c cfg_u cfg_n cfg_k warned p
    local what_hdr="What happened:" expect_hdr="What to expect:"
    if [[ "$DRY_RUN" == true ]]; then
        what_hdr="What would happen (dry run):"
        expect_hdr="What to expect after a real run (the plan):"
    fi

    cfg_c="$(_collapse_cfg_list "$TUIDEV_OUTCOME_CFG_CREATED")"
    cfg_u="$(_collapse_cfg_list "$TUIDEV_OUTCOME_CFG_UPDATED")"
    cfg_n="$(_collapse_cfg_list "$TUIDEV_OUTCOME_CFG_UNCHANGED")"
    cfg_k="$(_collapse_cfg_list "$TUIDEV_OUTCOME_CFG_KEPT")"
    warned=""
    for p in $_PACKS_WARNED; do warned="${warned:+$warned$'\n'}$p"; done

    if [[ -n "$TUIDEV_OUTCOME_PKG_INSTALLED$TUIDEV_OUTCOME_PKG_EXISTING$cfg_c$cfg_u$cfg_n$cfg_k$warned" || "$TUIDEV_OUTCOME_BACKUPS" -gt 0 ]]; then
        printf '%b\n' "${CYAN}${what_hdr}${NC}"
        if [[ -n "$TUIDEV_OUTCOME_PKG_INSTALLED" ]]; then
            row="$(_format_outcome_list "$TUIDEV_OUTCOME_PKG_INSTALLED" 8)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Installed (%s):                %s\n' "$cnt" "$txt"
        fi
        if [[ -n "$TUIDEV_OUTCOME_PKG_EXISTING" ]]; then
            row="$(_format_outcome_list "$TUIDEV_OUTCOME_PKG_EXISTING" 8)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Already installed — kept (%s): %s\n' "$cnt" "$txt"
        fi
        if [[ -n "$cfg_c" ]]; then
            row="$(_format_outcome_list "$cfg_c" 8)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Configs created (%s):          %s\n' "$cnt" "$txt"
        fi
        if [[ -n "$cfg_u" ]]; then
            row="$(_format_outcome_list "$cfg_u" 8)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Configs updated (%s):          %s\n' "$cnt" "$txt"
        fi
        if [[ -n "$cfg_n" ]]; then
            row="$(_format_outcome_list "$cfg_n" 8)"
            cnt="${row%%$'\t'*}"
            printf '  - Configs up to date:            %s file(s)\n' "$cnt"
        fi
        if [[ -n "$cfg_k" ]]; then
            row="$(_format_outcome_list "$cfg_k" 16)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Your configs kept (%s):        %s\n' "$cnt" "$txt"
        fi
        if (( TUIDEV_OUTCOME_BACKUPS > 0 )); then
            printf '  - Backups saved:                 %s file(s) in %s\n' "$TUIDEV_OUTCOME_BACKUPS" "$(tuidev_pretty_path "$TUIDEV_BACKUP_DIR")"
        fi
        if [[ -n "$warned" ]]; then
            row="$(_format_outcome_list "$warned" 16)"
            cnt="${row%%$'\t'*}"; txt="${row#*$'\t'}"
            printf '  - Packs with warnings (%s):      %s (scroll up, or run tuidev check)\n' "$cnt" "$txt"
        fi
        echo ""
    fi

    printf '%b\n' "${CYAN}${expect_hdr}${NC}"
    case "${_PLANNED_PACKS:-}" in
        *" core "*)
            echo "  - New zsh sessions load tuidev's managed block (~/.zshrc: Starship, aliases, ~/.local/bin on PATH); your own lines outside markers are untouched." ;;
        *)
            echo "  - Your shell config (~/.zshrc, starship.toml, gitconfig, login shell) was left untouched." ;;
    esac
    if _landed ai-clis; then
        echo "  - claude and codex run under their native sandboxes automatically (git push / gh writes prompt before running)."
    fi
    if _landed monitoring agents; then
        echo "  - agents samples sessions once/min and guards runaway agent memory in the background."
    fi
    if [[ "$DRY_RUN" == true ]]; then
        if _landed cooling && _apple_silicon; then
            echo "  - If this Mac has fans, a fan daemon tracks sustained SoC temp (switch modes with 'agents cool')."
        fi
    elif _landed cooling && _fan_daemon_installed; then
        echo "  - Apple Silicon fan daemon tracks sustained SoC temp (switch modes with 'agents cool')."
    fi
    echo ""
}

if [[ "$DRY_RUN" == true ]]; then print_header "Dry run complete: nothing was changed"
else print_header "Installation Complete"; fi
_print_install_summary

_print_next_steps() {
    local next_hdr="Next (Quick-Start Guide):"
    [[ "$DRY_RUN" != true ]] || next_hdr="Next, after a real run (Quick-Start Guide):"
    printf '%b\n' "${GREEN}${next_hdr}${NC}"
    case "${_PLANNED_PACKS:-}" in
        *" core "*)
            printf '%b\n' "  - Restart your shell:  ${YELLOW}exec zsh -l${NC}" ;;
    esac
    printf '%b\n' "  - Command palette:     ${YELLOW}tuidev${NC}  (everything tuidev can do; ${YELLOW}tuidev update${NC} for new releases)
  - Verify & optimize:   ${YELLOW}tuidev check${NC}   |   ${YELLOW}tuidev perf --fix${NC}   |   ${YELLOW}tuidev disk --fix --pick${NC}"
    case "${_PLANNED_PACKS:-}" in
        *" core "*)
            if [[ "${SUGGEST_KEY_ACTIVE:-right}" == tab ]]; then
                printf '%b\n' "  - Grey suggestion:     ${YELLOW}Tab${NC} accepts it (and completes when none shows); Right arrow too   |   ${YELLOW}tuidev install --suggest-key right${NC}  gives Tab back to completion"
            else
                printf '%b\n' "  - Grey suggestion:     ${YELLOW}Right arrow${NC} accepts it, Tab completes   |   ${YELLOW}tuidev install --suggest-key tab${NC}  makes Tab accept it"
            fi ;;
    esac
    if [[ -n "${TUIDEV_SHELL_MERGE_CMD:-}" ]]; then
        printf '%b\n' "  - Your zshrc lines:    ${YELLOW}${TUIDEV_SHELL_MERGE_CMD}${NC}  (no flags: it follows its own permission settings; the prompt has it show each diff and wait for your yes)"
    elif [[ -n "${TUIDEV_SHELL_MERGE_FILE:-}" ]]; then
        printf '%b\n' "  - Your zshrc lines:    the prompt for an agent is in ${YELLOW}$(tuidev_pretty_path "$TUIDEV_SHELL_MERGE_FILE")${NC}  (no claude or codex on PATH: paste it into the agent you use)"
    elif [[ "${TUIDEV_SHELL_COUNT:-0}" -gt 0 && "${AGENT_MERGE:-false}" != true ]]; then
        printf '%b\n' "  - Your zshrc lines:    ${TUIDEV_SHELL_COUNT} meet tuidev's block (listed above)   |   ${YELLOW}tuidev install --agent-merge${NC}  writes a prompt for Claude Code or Codex to sort them out with you"
    fi
    if _landed monitoring agents; then
        printf '%b\n' "  - Monitor agents:      ${YELLOW}agents${NC}   |   ${YELLOW}agents limits${NC}   |   ${YELLOW}agents watch${NC}"
    fi
    if _landed tmux tmux; then
        printf '%b\n' "  - Durable sessions:    ${YELLOW}t NAME${NC}  (attach or create)   |   ${YELLOW}tls${NC}  (list sessions)"
    fi
    if is_macos && _landed sandbox sbx; then
        printf '%b\n' "  - Seatbelt sandbox:    ${YELLOW}sbx -- CMD${NC}  (run any command under strict policy)"
    fi
    if is_macos && _landed ui; then
        printf '%b\n' "  - Terminal:            ${YELLOW}Ghostty${NC} (Cmd+Shift+, reloads config)"
    fi
    case "$_PLANNED_PACKS ${WITHOUT_PACKS[*]-} " in
        *" ai-clis "*) ;;
        *) printf '%b\n' "  - Agents, sandboxed:   ${YELLOW}tuidev install --pack ai-clis${NC}  adds the Claude Code and Codex configs" ;;
    esac
    if [[ "$DRY_RUN" != true && "$NO_CHECK" != true && $POST_CHECK_RC -ne 0 ]]; then
        printf '%b\n' "  - Fix check items:     ${YELLOW}tuidev check --fix${NC}  repairs what it safely can; ${YELLOW}tuidev check${NC} shows every probe"
    fi
}
_print_next_steps
[[ -z "$TUIDEV_TODOS" ]] || echo ""
print_todos
if (( TUIDEV_WARNINGS > 0 )); then
    echo ""
    print_info "$TUIDEV_WARNINGS warning$( ((TUIDEV_WARNINGS == 1)) || echo s ) above: scroll up, or run \`tuidev check\`"
fi
echo ""
printf '%b\n' "${CYAN}Docs (read with 'tuidev docs TOPIC'):${NC}
  tuidev docs profiles         what each bundle and pack installs
  tuidev docs sandboxing       native sandboxes, sbx, escape hatches
  tuidev docs remote           other machines, SSH, Tailscale, mosh
  tuidev docs agent-workflows  who needs you, what runs, cleanup, memory, history
  tuidev docs performance      what the OS does behind your agents, and what to change
"
[[ "$DRY_RUN" == true ]] || printf '%b\n' "${CYAN}Your profile manifest:${NC} $TUIDEV_PROFILE_FILE_DEFAULT
${CYAN}What was installed:${NC}    $TUIDEV_MANIFEST_FILE  (read by tuidev uninstall)"
