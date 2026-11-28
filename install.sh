#!/bin/bash
# ============================================================================
# tuidev installer — layered, non-destructive, profile-aware.
# ============================================================================
#
# Usage:
#   ./install.sh [--profile minimal|desktop|remote|full]
#       [--core] [--remote] [--sandbox] [--ui] [--extras] [--pack NAME ...]
#       [--no-overwrite] [--adopt-existing] [--dry-run] [--yes] [--no-check]
#       [--list-packs]
#
# With no flags on a terminal it shows an interactive menu explaining what
# each profile and optional pack installs, lets you inspect details or customize
# packs, and offers a dry-run preview before changing anything. With no flags
# and no terminal it installs the default: desktop on macOS, minimal on Linux.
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

# _base_included_packs BASE_FLAGS — prints the optional pack names already
# covered by BASE_FLAGS (or by the existing profile when BASE_FLAGS is empty).
_base_included_packs() {
    local base="$1" p
    case "$base" in
        *"--profile full"*)
            # shellcheck disable=SC2086  # space-separated pack list on purpose
            printf '%s\n' $TUIDEV_FULL_PACKS ;;
        *"--profile remote"*)
            echo "tmux" ;;
    esac
    # Any explicit --pack NAME already in BASE_FLAGS.
    local prev=""
    for p in $base; do
        if [[ "$prev" == "--pack" ]]; then printf '%s\n' "$p"; fi
        prev="$p"
    done
    if [[ -z "$base" ]] && load_tuidev_profile 2>/dev/null; then
        tuidev_extra_packs "$TUIDEV_PROFILE_NAME"
    fi
}

# _pick_optional_packs BASE_FLAGS — interactive add-on picker on stderr.
# Sets REPLY to BASE_FLAGS plus any selected `--pack NAME` flags.
# Returns 0 on success (including empty selection when BASE_FLAGS is non-empty),
# or 1 when cancelled / nothing chosen with an empty base.
_pick_optional_packs() {
    local base="$1" included avail=() p idx=0 choice tok picked=""
    included=" $(_base_included_packs "$base" | tr '\n' ' ') "
    for p in "${TUIDEV_VALID_PACKS[@]}"; do
        case "$included" in *" $p "*) continue ;; esac
        avail+=("$p")
    done

    if [[ ${#avail[@]} -eq 0 ]]; then
        echo "  All optional packs are already included." >&2
        [[ -n "$base" ]] || return 1
        REPLY="$base"
        return 0
    fi

    {
        echo ""
        if [[ -n "$base" ]]; then
            echo "Optional add-on packs (not yet in this selection):"
        else
            echo "Optional packs not yet installed on this machine:"
        fi
        echo ""
        for p in "${avail[@]}"; do
            idx=$((idx + 1))
            printf '  %2d) %-18s %s\n' "$idx" "$p" "$(tuidev_pack_summary "$p")"
        done
        echo ""
        echo "  Enter numbers or pack names separated by spaces (e.g. 1 3 or nvim hunk),"
        echo "  'a' for all (uses nvim over vim), Enter for none, or q to cancel."
        printf '  Add packs: '
    } >&2

    read -r choice || [[ -n "$choice" ]] || return 1
    case "$choice" in
        q|Q) return 1 ;;
        "")
            [[ -n "$base" ]] || return 1
            REPLY="$base"
            return 0
            ;;
        a|A|all|ALL)
            for p in "${avail[@]}"; do
                # vim and nvim are alternatives; prefer nvim in "all" if available.
                if [[ "$p" == vim ]] && [[ " ${avail[*]} " == *" nvim "* ]]; then
                    continue
                fi
                picked="${picked:+$picked }--pack $p"
            done
            ;;
        *)
            # Normalize commas to spaces.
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
            done
            ;;
    esac

    if [[ -n "$base" && -n "$picked" ]]; then
        REPLY="$base $picked"
    elif [[ -n "$base" ]]; then
        REPLY="$base"
    elif [[ -n "$picked" ]]; then
        REPLY="$picked"
    else
        return 1
    fi
    return 0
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
        echo "  5) Custom                                       [pick a base + optional packs]"
        echo "     Optional add-ons — nvim, vim, herdr-core (phone app), hunk, containers."
        if [[ -n "$existing" ]]; then
            echo ""
            echo "  6) Add optional packs to current install        [--pack ...]"
            echo "     Pick from optional packs not yet installed on this machine."
        fi
        echo ""
        echo "  Tips: add + to customize a preset (e.g. 1+), type ? for full pack details."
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
        printf '  Proceed? [Y]es / [p]review first (--dry-run) / [n]o: ' >&2
        read -r _confirm_reply || _confirm_reply=n
        case "$_confirm_reply" in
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

# Reject a mistyped pack name up front, not halfway through the install.
for pack in "${EXTRA_PACKS[@]}"; do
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
print_info "write:    $WRITE_MODE"
print_info "dry-run:  $DRY_RUN"

# Build a clean re-run hint for any skipped prerequisites.
_RERUN_HINT="tuidev install"
[[ -n "$PROFILE" ]] && _RERUN_HINT="$_RERUN_HINT --profile $PROFILE"
if [[ -z "$PROFILE" ]]; then
    $PACKS_CORE    && _RERUN_HINT="$_RERUN_HINT --core"
    $PACKS_REMOTE  && _RERUN_HINT="$_RERUN_HINT --remote"
    $PACKS_SANDBOX && _RERUN_HINT="$_RERUN_HINT --sandbox"
    $PACKS_UI      && _RERUN_HINT="$_RERUN_HINT --ui"
    $PACKS_EXTRAS  && _RERUN_HINT="$_RERUN_HINT --extras"
    for _p in "${EXTRA_PACKS[@]}"; do _RERUN_HINT="$_RERUN_HINT --pack $_p"; done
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

# Source the pack, run its entrypoint, record it (scripts/lib/packs.sh).
_run_pack() {
    pack_run "$1"
    tuidev_manifest_record pack "$1"
}

$PACKS_CORE    && _run_pack core
$PACKS_REMOTE  && _run_pack remote
$PACKS_SANDBOX && _run_pack sandbox
$PACKS_UI      && _run_pack ui
$PACKS_EXTRAS  && _run_pack extras

for pack in "${EXTRA_PACKS[@]}"; do
    _run_pack "$pack"
done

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
    local p
    for p in "${EXTRA_PACKS[@]}"; do
        case " $TUIDEV_EXTRA_PACKS " in
            *" $p "*) ;;
            *) TUIDEV_EXTRA_PACKS="${TUIDEV_EXTRA_PACKS:+$TUIDEV_EXTRA_PACKS }$p" ;;
        esac
    done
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

if [[ "$DRY_RUN" == true ]]; then print_header "Dry run complete: nothing was changed"
else print_header "Installation Complete"; fi
printf '%b\n' "${GREEN}Next:${NC}
  - Restart your shell:  ${YELLOW}exec zsh -l${NC}
  - Verify health:       ${YELLOW}tuidev check${NC}   and   ${YELLOW}tuidev perf${NC}  (Spotlight, backups, limits)
  - Everything else:     ${YELLOW}tuidev${NC}  lists what you can do; ${YELLOW}tuidev update${NC} gets the next release"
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
printf '%b\n' "${CYAN}Docs:${NC}
  docs/profiles.md         what each profile and pack installs
  docs/sandboxing.md       native sandboxes, sbx, escape hatches
  docs/remote.md           other machines, links that open here, the phone
  docs/agent-workflows.md  who needs you, what runs, cleanup, memory, history
  docs/performance.md      what the OS does behind your agents, and what to change
"
# A dry run wrote neither file.
[[ "$DRY_RUN" == true ]] || printf '%b\n' "${CYAN}Your profile manifest:${NC} $TUIDEV_PROFILE_FILE_DEFAULT
${CYAN}What was installed:${NC}    $TUIDEV_MANIFEST_FILE  (read by tuidev uninstall)"
