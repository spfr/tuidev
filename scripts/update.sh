#!/usr/bin/env bash
# ============================================================================
# tuidev - Update Script (profile-aware, macOS and Linux)
# ============================================================================
# Reads the installer-written profile ($TUIDEV_STATE_DIR/profile, normally
# ~/.config/tuidev/profile) and scopes updates (brew or apt/dnf/pacman packages, managed config
# blocks, repo pulls, security audit) to the packs that were actually installed.
# bash 3.2-clean: runs under the /bin/bash macOS ships.
#
# Usage:
#   ./scripts/update.sh                    # interactive menu
#   ./scripts/update.sh --check            # preview only
#   ./scripts/update.sh --packages         # upgrade packages for active packs (and herdr, herdr-core)
#   ./scripts/update.sh --configs          # re-apply managed blocks + pack configs
#   ./scripts/update.sh --migrations       # run pending one-shot migrations
#   ./scripts/update.sh --repo             # git pull the repo
#   ./scripts/update.sh --security         # security audit (tailscale/ssh/seatbelt)
#   ./scripts/update.sh --all              # packages + configs + repo
#   ./scripts/update.sh --dry-run          # preview any of the above
#
# The tui-update shell helper just execs this script, so every
# flag combination reachable here is reachable from zsh as well.
# ============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"

# ----------------------------------------------------------------------------
# Shared libraries. ui.sh: print_*, run_cmd, TUIDEV_STATE_DIR. config_write.sh:
# managed blocks. packs.sh (+ profile.sh): the profile and pack discovery.
# ----------------------------------------------------------------------------

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/lib/config_write.sh"
# shellcheck source=lib/packs.sh disable=SC1091
. "$SCRIPT_DIR/lib/packs.sh"
# shellcheck source=lib/migrate.sh disable=SC1091
. "$SCRIPT_DIR/lib/migrate.sh"
# shellcheck source=lib/manifest.sh disable=SC1091
. "$SCRIPT_DIR/lib/manifest.sh"
# shellcheck source=lib/gitconfig.sh disable=SC1091
. "$SCRIPT_DIR/lib/gitconfig.sh"
# shellcheck source=lib/pkg.sh disable=SC1091
. "$SCRIPT_DIR/lib/pkg.sh"
# shellcheck source=lib/herdr.sh disable=SC1091
. "$SCRIPT_DIR/lib/herdr.sh"
# shellcheck source=lib/herdr_core.sh disable=SC1091
. "$SCRIPT_DIR/lib/herdr_core.sh"
# shellcheck source=lib/fnm.sh disable=SC1091
. "$SCRIPT_DIR/lib/fnm.sh"
# shellcheck source=lib/uv.sh disable=SC1091
. "$SCRIPT_DIR/lib/uv.sh"
# shellcheck source=lib/perf.sh disable=SC1091
. "$SCRIPT_DIR/lib/perf.sh"
# shellcheck source=lib/version.sh disable=SC1091
. "$SCRIPT_DIR/lib/version.sh"
# shellcheck source=lib/lock.sh disable=SC1091
. "$SCRIPT_DIR/lib/lock.sh"

# print_section is a variant not defined in ui.sh; add locally.
print_section() { echo ""; echo -e "${CYAN}▶ $1${NC}"; }

# ----------------------------------------------------------------------------
# Argument parsing
# ----------------------------------------------------------------------------

MODE=""              # check|packages|configs|migrations|repo|self|security|perf|all|menu
NON_INTERACTIVE=false
NO_CHECK=false

set_mode() {
    if [[ -n "$MODE" && "$MODE" != "$1" ]]; then
        print_error "Conflicting modes: --$MODE and --$1"
        exit 2
    fi
    MODE="$1"
}

usage() {
    cat <<EOF
Usage: tuidev update [MODE] [OPTIONS]

With no mode, tuidev update updates tuidev itself (--self); scripts/update.sh
run on its own opens a menu of these modes.

Modes (pick one):
  --check             Preview outdated packages and config drift; mutate nothing
  --packages          upgrade packages (brew, apt, dnf, pacman) of active packs,
                      and Herdr's release binary (herdr update --handoff),
                      and the herdr-core tuidev installed (herdr-core update)
  --configs           Re-apply repo managed blocks and pack-owned configs
                      (runs pending migrations first)
  --migrations        Run pending one-shot migrations only
  --repo              Bring tuidev's own files up to date: git pull in a clone,
                      the latest release in an install made with get.sh
  --self              tuidev itself: --repo, then migrations and configs
                      (what \`tuidev update\` runs; packages are left alone)
  --security          Audit tailscale/ssh perms/seatbelt profiles
  --perf              Performance audit (Spotlight, Time Machine, limits, git),
                      then offer the fixes that need no root
  --all               packages + configs + repo + performance report (NOT security)
  --ask               say what is installed and what is out, then ask (tuidev update only)
  --rollback          back to the release before this one (tuidev update only)

Options:
  --dry-run           Print commands instead of executing them (honored in every mode)
  --yes, -y           Assume yes to prompts (non-interactive)
  --no-check          Skip the post-update health check summary
  --help, -h          Show this help
EOF
}

ORIG_ARGS=("$@")   # --all re-runs itself with these after a pull

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check|-c)         set_mode check; shift ;;
        --packages|-p)      set_mode packages; shift ;;
        --configs|-C)       set_mode configs; shift ;;
        --migrations|-m)    set_mode migrations; shift ;;
        --repo|-r)          set_mode repo; shift ;;
        --self)             set_mode self; NON_INTERACTIVE=true; shift ;;
        --security)         set_mode security; shift ;;
        --perf)             set_mode perf; shift ;;
        --all|-a)           set_mode all; NON_INTERACTIVE=true; shift ;;
        --dry-run|-d)       DRY_RUN=true; shift ;;
        --yes|-y)           NON_INTERACTIVE=true; shift ;;
        --no-check)         NO_CHECK=true; shift ;;
        --help|-h)          usage; exit 0 ;;
        *) print_error "Unknown option: $1"; usage; exit 2 ;;
    esac
done

[[ -z "$MODE" ]] && MODE=menu

confirm() {
    if [[ "$NON_INTERACTIVE" == true ]]; then return 0; fi
    local reply
    tuidev_drain_input   # keys typed while the step before ran are not an answer
    read -r -p "  $1 (y/N) " -n 1 reply
    echo ""
    [[ "$reply" =~ ^[Yy]$ ]]
}

# ----------------------------------------------------------------------------
# Profile manifest — scripts/lib/profile.sh owns the parsing and the
# TUIDEV_PACK_* / TUIDEV_EXTRA_PACKS globals; tuidev_active_packs lists them.
# ----------------------------------------------------------------------------

# (Re)read the profile. Called again after migrations, which may edit it.
# shellcheck disable=SC2034  # profile.sh globals, read by tuidev_active_packs
load_profile() {
    if ! load_tuidev_profile; then
        print_warning "tuidev profile manifest not found at $TUIDEV_PROFILE_FILE_DEFAULT"
        print_info   "Treating as legacy install — every built-in pack counts as active."
        TUIDEV_PACK_CORE=true; TUIDEV_PACK_REMOTE=true; TUIDEV_PACK_SANDBOX=true
        TUIDEV_PACK_UI=true;   TUIDEV_PACK_EXTRAS=true
    fi

    # The env file carries TUIDEV_REPO for the repo-sync step.
    if [[ -f "$TUIDEV_ENV_FILE_DEFAULT" ]]; then
        # shellcheck disable=SC1090
        source "$TUIDEV_ENV_FILE_DEFAULT"
    fi
    return 0
}

# ----------------------------------------------------------------------------
# Managed-block drift detection
#
# The installer writes idempotent blocks like
#     # >>> tuidev managed (ID) >>>
#     ...content...
#     # <<< tuidev managed (ID) <<<
# into user-owned dotfiles. This script compares the block in the live file
# against the source-of-truth content in the repo and reports / re-applies.
#
# The mapping below is intentionally small — cross-cutting files only. Pack
# scripts own their own files (ghostty, ssh, etc.) and should
# expose an `install_config` we can re-invoke; drift for those is handled
# separately via `pack_reapply_configs`.
# ----------------------------------------------------------------------------

# Format: dest_path|source_path|block_id
# Block IDs must match exactly what install.sh (and --pack tmux) writes. If
# this list drifts from install.sh's cross-cutting config section, drift detection
# misclassifies in-sync files as legacy-no-block installs.
MANAGED_BLOCKS=(
    "$HOME/.zshrc|$REPO_DIR/configs/zsh/.zshrc|tuidev-zshrc"
    "$HOME/.config/starship.toml|$REPO_DIR/configs/starship/starship.toml|tuidev-starship"
    "$HOME/.config/tmux/tmux.conf|$REPO_DIR/configs/tmux/tmux.conf|tuidev-tmux"
    "$HOME/.config/herdr/config.toml|$REPO_DIR/configs/herdr/keys.toml|tuidev-keys"
    "$HOME/.config/herdr/config.toml|$REPO_DIR/configs/herdr/sidebar.toml|tuidev-sidebar"
)

# tmux.conf belongs to --pack tmux: check (and re-apply) its block only where
# that pack is active or the block is already in the file, so an update never
# creates a tmux.conf on a machine without the pack.
# The Herdr keys block names the tuidev.link plugin's actions, so only
# --pack herdr, which links that plugin first, ever creates it: an update
# refreshes it where it already is. So does the sidebar block, which the pack
# adds only while your config has no [ui.sidebar.spaces] or [ui.sidebar.agents]
# of its own (an update never rewrites its block beside either: a duplicate table).
managed_block_applies() {
    local dest="$1" id="$2"
    case "$id" in
        tuidev-zshrc|tuidev-starship)
            grep -qx core <<<"$(tuidev_active_packs)" && return 0 ;;
        tuidev-tmux) grep -qx tmux <<<"$(tuidev_active_packs)" && return 0 ;;
        tuidev-keys) ;;
        tuidev-sidebar) ! herdr_has_own_sidebar "$dest" || return 1 ;;
        *)           return 0 ;;
    esac
    [[ -f "$dest" ]] && grep -qxF "$(tuidev_block_begin "$id")" "$dest" 2>/dev/null
}

# Best-effort "source of truth" — the entire file, modulo its own managed
# markers if any. The installer writes these source files as bare content,
# but we defer to read_managed_block when markers are present (defensive).
extract_source_block() {
    local file="$1" id="$2"
    [[ -f "$file" ]] || return 1
    if grep -qxF "$(tuidev_block_begin "$id")" "$file" 2>/dev/null; then
        read_managed_block "$file" "$id"
    else
        cat "$file"
    fi
}

# Detect source-content duplication in the region of FILE that lies OUTSIDE
# the managed block ID. This catches the "upgrade from pre-managed-block era"
# foot-gun where an older installer wrote the whole source into the file
# directly, and a newer installer then appended the same content again inside
# markers — producing TOML duplicate-key errors (starship), stale tmux
# directives, alias/function collisions in zshrc, etc.
#
# Prints:
#   "exact-pre"    — the source's lines appear verbatim, as whole lines, before the block
#   "exact-post"   — the same, after the block
#   "partial-pre"  — 5+ consecutive non-blank source lines appear before the block
#   "partial-post" — same, after the block
# (Empty output means no duplication detected.) Checks pre-block first, then
# post-block — reports whichever it sees first. An exact copy is what
# config_write.sh's tuidev_outside_copy_lines finds, so what is reported is
# exactly what remove_outside_copy removes.
detect_outside_duplication() {
    local dest="$1" id="$2" src="$3" begin end
    begin="$(tuidev_block_begin "$id")"
    end="$(tuidev_block_end "$id")"

    [[ -f "$dest" && -f "$src" ]] || return 0
    grep -qF "$begin" "$dest" 2>/dev/null || return 0

    local source_content signature pre post
    source_content="$(cat "$src")"
    [[ -z "$source_content" ]] && return 0

    if [[ -n "$(tuidev_outside_copy_lines "$dest" "$id" "$src" pre)" ]]; then
        echo "exact-pre"; return 0
    fi
    if [[ -n "$(tuidev_outside_copy_lines "$dest" "$id" "$src" post)" ]]; then
        echo "exact-post"; return 0
    fi

    pre="$(awk -v begin="$begin" '$0 == begin {exit} {print}' "$dest")"
    post="$(awk -v end="$end" 'p; $0 == end {p=1}' "$dest")"

    # First 5 consecutive non-blank lines of source — a fingerprint that's
    # extremely unlikely to appear in genuine user content by coincidence.
    signature="$(awk 'NF {print; if (++n == 5) exit}' <<< "$source_content")"

    if [[ -n "$signature" ]]; then
        if [[ -n "$pre" && "$pre" == *"$signature"* ]]; then
            echo "partial-pre"; return 0
        fi
        if [[ -n "$post" && "$post" == *"$signature"* ]]; then
            echo "partial-post"; return 0
        fi
    fi
}

# Prints drift report for each entry in MANAGED_BLOCKS. Populates DRIFT_ITEMS
# with entries that need re-applying and DRIFT_LEGACY with files that exist
# but have no block (→ need an install run: _adopt_cmd). DRIFT_DUPLICATE catches the
# harder case: block is present but source content is also duplicated outside
# it (from a pre-managed-block install that was later upgraded).
DRIFT_ITEMS=()
DRIFT_LEGACY=()
DRIFT_DUPLICATE=()

# _adopt_cmd ID — the install run that writes block ID into a file that has
# none: --configs only refreshes a block that is there. The installer writes
# the shell's blocks on every run, tmux.conf's with its pack.
_adopt_cmd() {
    case "$1" in
        tuidev-tmux) echo "tuidev install --pack tmux" ;;
        *)           echo "tuidev install --core" ;;
    esac
}

detect_drift() {
    DRIFT_ITEMS=()
    DRIFT_LEGACY=()
    DRIFT_DUPLICATE=()

    local entry dest src id current desired diff_out
    for entry in "${MANAGED_BLOCKS[@]}"; do
        IFS='|' read -r dest src id <<<"$entry"
        managed_block_applies "$dest" "$id" || continue

        if [[ ! -f "$src" ]]; then
            print_warning "Source missing, skipping drift check: $src"
            continue
        fi

        if [[ ! -f "$dest" ]]; then
            print_info "$dest (not present; pack install will create it)"
            DRIFT_ITEMS+=("$entry")
            continue
        fi

        if ! grep -qxF "$(tuidev_block_begin "$id")" "$dest" 2>/dev/null; then
            print_warning "$dest — no managed block found (legacy install)"
            print_info   "  to convert it: $(_adopt_cmd "$id") adds the block, then tuidev update --configs removes the copy outside it"
            DRIFT_LEGACY+=("$entry")
            continue
        fi

        current="$(read_managed_block "$dest" "$id" 2>/dev/null || true)"
        desired="$(extract_source_block   "$src"  "$id" 2>/dev/null || true)"

        if [[ "$current" == "$desired" ]]; then
            print_success "$dest (block '$id' in sync)"
        else
            print_warning "$dest — managed block '$id' drifted:"
            diff_out="$(diff -u <(printf '%s\n' "$current") <(printf '%s\n' "$desired") || true)"
            # Indent the diff for readability.
            printf '%s\n' "$diff_out" | sed 's/^/      /'
            DRIFT_ITEMS+=("$entry")
        fi

        # Orthogonal to in-block drift: pre-/post-block content may duplicate
        # the source (legacy-install artifact). An in-sync block that still
        # has this duplication will pass the previous check but break TOML
        # parsing or trigger alias/function collisions, so report separately.
        local dup_kind
        dup_kind="$(detect_outside_duplication "$dest" "$id" "$src")"
        case "$dup_kind" in
            exact-*)
                print_warning "$dest — source content duplicated OUTSIDE managed block ($dup_kind)"
                print_info   "  this breaks parsers that reject duplicate keys (TOML) and"
                print_info   "  causes alias/function collisions in zsh. Safe to auto-clean: only that copy goes."
                DRIFT_DUPLICATE+=("${entry}|${dup_kind}")
                ;;
            partial-*)
                print_warning "$dest — partial source duplication OUTSIDE block ($dup_kind)"
                print_info   "  5+ contiguous source lines appear outside the managed block."
                print_info   "  Review $dest manually — auto-clean skipped (may contain user edits)."
                DRIFT_DUPLICATE+=("${entry}|${dup_kind}")
                ;;
        esac
    done
}

reapply_drift() {
    if [[ ${#DRIFT_ITEMS[@]} -eq 0 ]]; then
        print_success "Nothing to re-apply"
        return 0
    fi

    local entry dest src id
    for entry in "${DRIFT_ITEMS[@]}"; do
        IFS='|' read -r dest src id <<<"$entry"
        write_managed_block "$dest" "$id" "$(extract_source_block "$src" "$id")" || true
    done
}

# _pack_reapply PACK — its entrypoint, as an update re-runs a pack
# (TUIDEV_REAPPLY=1: installed, but a container runtime is not started from
# inside an update), in a subshell so it cannot clobber this script's state.
# Its output goes to the terminal as usual; the follow-ups it recorded
# (print_todo) come back to this shell for the list at the end of the run.
_pack_reapply() {
    local todos line rc=0
    { todos="$( (
        set +u; TUIDEV_REAPPLY=1; export TUIDEV_REAPPLY
        r=0; pack_run "$1" >&4 || r=$?
        printf '%s' "$TUIDEV_TODOS"
        exit "$r"
    ) )" || rc=$?; } 4>&1
    while IFS= read -r line; do print_todo "$line"; done <<< "$todos"
    return "$rc"
}

# Re-run each enabled pack's entrypoint (built-in and extra packs alike, via
# scripts/lib/packs.sh). Packs are idempotent — installs short-circuit on
# "already present" and install_config preserves user state — so this is safe
# on every `update --configs`. Each runs in a subshell so it cannot clobber
# this script's state.
pack_reapply_configs() {
    local p
    for p in $(tuidev_active_packs); do
        if ! pack_script "$p" >/dev/null; then
            print_warning "pack '$p' is recorded but no longer exists — skipping"
        elif [[ "$DRY_RUN" == true ]]; then
            echo -e "${YELLOW}  [DRY RUN]${NC} $(pack_entrypoint "$p") (pack=$p)"
        else
            _pack_reapply "$p" || print_warning "pack $p reported an error (continuing)"
        fi
    done
}

# ----------------------------------------------------------------------------
# Mode: --check / --packages  (brew, or apt/dnf/pacman via scripts/lib/pkg.sh)
# ----------------------------------------------------------------------------

# outdated_subset formula|cask NAME... — print the NAMEs brew reports outdated.
# Uses `brew outdated --json=v2` when jq is available for precision, falls
# back to a line match otherwise. Returns 2 when brew itself fails.
outdated_subset() {
    local kind="$1"; shift
    (( $# == 0 )) && return 0
    command_exists brew || return 0

    local flag="--formula" json status=0
    [[ "$kind" == cask ]] && flag="--cask"

    if command_exists jq; then
        json="$(HOMEBREW_NO_AUTO_UPDATE=1 brew outdated "$flag" --json=v2 2>/dev/null)" || status=$?
        if [[ $status -eq 0 && -n "$json" ]]; then
            printf '%s\n' "$@" \
                | jq -Rr --argjson blob "$json" '
                    . as $n
                    | (($blob.formulae // []) + ($blob.casks // []))[]
                    | select((.name // "") == $n or (.token // "") == $n or (.full_name // "") == $n)
                    | (.name // .token)
                '
            return 0
        fi
    fi

    local outdated_list w
    outdated_list="$(HOMEBREW_NO_AUTO_UPDATE=1 brew outdated "$flag" --quiet 2>/dev/null)" || return 2
    for w in "$@"; do
        grep -qxF "$w" <<<"$outdated_list" && printf '%s\n' "$w"
    done
    return 0
}

# ----------------------------------------------------------------------------
# Per-pack update reporting — shared by profile packs and extra packs
# ----------------------------------------------------------------------------

# Accumulators summed across packs by _report_brew_group and
# _report_native_group; read by the run_packages_mode summary. Reset at the
# top of run_packages_mode. NATIVE_OUTDATED collects apt/dnf/pacman names so
# they upgrade in one batch (one sudo) after every pack is reported.
PKG_OUTDATED_TOTAL=0
PKG_UNKNOWN=0
NATIVE_OUTDATED=()

# Report (and, outside --check, optionally upgrade) one brew group for a pack.
#   $1 header  section label, e.g. "core updates" / "core cask updates"
#   $2 noun    confirm-prompt noun, e.g. "core formula(e)" / "core cask(s)"
#   $3 kind    "formula" | "cask"
#   $4.. items tracked names (no-op when empty)
_report_brew_group() {
    local header="$1" noun="$2" kind="$3"; shift 3
    (( $# == 0 )) && return 0
    local tracked=$#

    local raw status=0 o
    raw="$(outdated_subset "$kind" "$@")" || status=$?
    local outdated=()
    while IFS= read -r o; do
        [[ -n "$o" ]] && outdated+=("$o")
    done <<<"$raw"

    echo ""
    if [[ $status -ne 0 ]]; then
        echo -e "  ${BOLD}${header}${NC} (${tracked} tracked, status unknown):"
        print_warning "brew outdated probe failed; status unknown"
        PKG_UNKNOWN=$((PKG_UNKNOWN + 1))
        return 0
    fi

    echo -e "  ${BOLD}${header}${NC} (${tracked} tracked, ${#outdated[@]} outdated):"
    if (( ${#outdated[@]} == 0 )); then
        print_success "all up to date"
        return 0
    fi
    for o in "${outdated[@]}"; do
        printf "    ${CYAN}•${NC} %s\n" "$o"
    done
    PKG_OUTDATED_TOTAL=$((PKG_OUTDATED_TOTAL + ${#outdated[@]}))

    [[ "$MODE" == "check" ]] && return 0
    confirm "Upgrade ${#outdated[@]} ${noun}?" || return 0
    for o in "${outdated[@]}"; do
        if [[ "$kind" == cask ]]; then
            run_cmd brew upgrade --cask "$o" || print_warning "Failed to upgrade cask $o"
        else
            run_cmd brew upgrade "$o" || print_warning "Failed to upgrade $o"
        fi
    done
}

# Report one pack's apt/dnf/pacman packages: only those the manager has
# installed count as tracked (a tool installed another way, or one the distro
# lacks, is not ours to upgrade). Upgrades are batched by run_packages_mode.
#   $1 header  section label   $2 mgr  apt|dnf|pacman   $3.. Homebrew names
_report_native_group() {
    local header="$1" mgr="$2"; shift 2
    local tracked=() outdated=() item
    while IFS= read -r item; do
        [[ -n "$item" ]] && tracked+=("$item")
    done < <(pkg_native_tracked "$mgr" "$@")

    echo ""
    if (( ${#tracked[@]} == 0 )); then
        echo -e "  ${BOLD}${header}${NC} (none installed via ${mgr})"
        return 0
    fi
    local raw status=0
    raw="$(pkg_native_outdated "$mgr" "${tracked[@]}")" || status=$?
    while IFS= read -r item; do
        [[ -n "$item" ]] && outdated+=("$item")
    done <<<"$raw"

    if [[ $status -ne 0 ]]; then
        echo -e "  ${BOLD}${header}${NC} (${#tracked[@]} tracked via ${mgr}, status unknown):"
        print_warning "${mgr} outdated probe failed; status unknown"
        PKG_UNKNOWN=$((PKG_UNKNOWN + 1))
    else
        echo -e "  ${BOLD}${header}${NC} (${#tracked[@]} tracked via ${mgr}, ${#outdated[@]} outdated):"
    fi
    if (( ${#outdated[@]} == 0 )); then
        [[ $status -ne 0 ]] && return 0
        print_success "all up to date"
        return 0
    fi
    for item in "${outdated[@]}"; do
        printf "    ${CYAN}•${NC} %s\n" "$item"
        case " ${NATIVE_OUTDATED[*]-} " in
            *" $item "*) ;;
            *) NATIVE_OUTDATED+=("$item"); PKG_OUTDATED_TOTAL=$((PKG_OUTDATED_TOTAL + 1)) ;;
        esac
    done
}

# Report every package a pack declares (scripts/lib/packs.sh pack_array):
# formulae always, casks on macOS. $2 is pkg_manager's answer.
report_pack_updates() {
    local pack="$1" mgr="$2" item
    local formulae=() casks=()
    while IFS= read -r item; do formulae+=("$item"); done < <(pack_array "$pack" formulae)
    if is_macos; then
        while IFS= read -r item; do casks+=("$item"); done < <(pack_array "$pack" casks)
    fi

    if (( ${#formulae[@]} + ${#casks[@]} == 0 )); then
        print_info "${pack} updates: (no packages declared)"
        return 0
    fi
    if [[ "$mgr" != brew ]]; then
        (( ${#formulae[@]} > 0 )) && _report_native_group "${pack} updates" "$mgr" "${formulae[@]}"
        return 0
    fi
    if (( ${#formulae[@]} > 0 )); then
        _report_brew_group "${pack} updates" "${pack} formula(e)" formula "${formulae[@]}"
    fi
    if (( ${#casks[@]} > 0 )); then
        _report_brew_group "${pack} cask updates" "${pack} cask(s)" cask "${casks[@]}"
    fi
}

# Apple's `container` ships as a signed pkg, not through Homebrew, so no pack
# array covers it. Name the installed version and Apple's own updater (it
# needs sudo and a stopped service); never run it for the user.
report_apple_container() {
    is_macos || return 0
    command -v container >/dev/null 2>&1 || return 0
    local ver
    ver="$(container --version 2>/dev/null | awk '{print $4}')"
    echo ""
    echo -e "  ${BOLD}Apple container${NC} (${ver:-unknown}, pkg-installed, not tracked by brew):"
    # shellcheck disable=SC2016  # printed for you to run, not expanded here
    print_info 'upgrade from a real terminal (needs sudo): container system stop && update-container.sh, then "$(tuidev home)/scripts/container.sh" up'
}

# Herdr updates itself (scripts/lib/herdr.sh): the release binary gets
# `herdr update`, with --handoff while a server runs and no supervisor would
# fight it; a server a systemd user unit runs is handed over by the unit's own
# reload instead, after the release binary is put in place; never brew. A Homebrew herdr (HERDR_FORMULAE is gone) is switched
# to the release binary, retried on every run until that succeeds.
report_herdr_update() {
    case " $(tuidev_active_packs | tr '\n' ' ') " in *" herdr "*) ;; *) return 0 ;; esac
    local kind ver
    kind="$(herdr_install_kind)"
    echo ""
    case "$kind" in
        direct)
            ver="$("$(herdr_direct_path)" --version 2>/dev/null | awk '{ print $2 }')" || ver=""
            echo -e "  ${BOLD}herdr${NC} (${ver:-unknown}, release binary, updates itself):"
            if [[ "$MODE" == "check" ]]; then
                if [[ -n "$(herdr_systemd_units)" ]]; then
                    print_info "--packages installs the new release, then runs systemctl --user reload for each herdr unit whose reload hands over (never herdr update --handoff)"
                else
                    print_info "--packages runs herdr update (--handoff while a server runs: its panes keep running)"
                fi
                return 0
            fi
            confirm "Update herdr?" || return 0
            herdr_self_update
            _herdr_after_update ;;
        brew)
            echo -e "  ${BOLD}herdr${NC} (Homebrew, which can't update itself or hand a running server over):"
            if [[ "$MODE" == "check" ]]; then
                print_info "--packages installs the release binary in $(herdr_direct_path) in its place"
                return 0
            fi
            confirm "Switch herdr to its release binary?" || return 0
            tuidev_manifest_enable
            herdr_switch_to_direct \
                || print_warning "herdr: the release binary is not installed yet; tuidev update --packages (or tuidev install --pack herdr) tries again"
            tuidev_manifest_disable
            [[ "$(herdr_install_kind)" != direct ]] || _herdr_after_update ;;
        other)
            echo -e "  ${BOLD}herdr${NC} ($(command -v herdr), installed another way): update it the way it was installed" ;;
        none)
            echo -e "  ${BOLD}herdr${NC}: not installed (tuidev install --pack herdr)" ;;
    esac
}

# herdr-core updates itself too (scripts/lib/herdr_core.sh): a release
# install in ~/.local/bin (tuidev's, or one Herdr's installer or app put
# there) gets `herdr-core update`, which swaps the binary and restarts a
# running core with its terminals kept. One from elsewhere is left to what
# installed it.
report_herdr_core_update() {
    case " $(tuidev_active_packs | tr '\n' ' ') " in *" herdr-core "*) ;; *) return 0 ;; esac
    local kind ver
    kind="$(herdr_core_install_kind)"
    ver="$(herdr_core_version "$(herdr_core_path)")" || ver=""
    echo ""
    case "$kind" in
        tuidev|release)
            # A release install in ~/.local/bin updates itself the same way
            # whoever put it there (tuidev, Herdr's installer or its app), as
            # herdr's direct kind does.
            # tuidev can't tell Herdr's Linux binary from one built and
            # copied in by hand, so the question says what goes in its place.
            local from="installed by tuidev" ask="Update herdr-core?"
            if [[ "$kind" == release ]]; then
                from="not installed by tuidev: Herdr's installer or app"
                ask="Update herdr-core (Herdr's latest release replaces $(herdr_core_path))?"
            fi
            echo -e "  ${BOLD}herdr-core${NC} (${ver:-unknown}, ${from}, updates itself):"
            if [[ "$MODE" == "check" ]]; then
                print_info "--packages runs herdr-core update (a running core restarts; its terminals keep running)"
                return 0
            fi
            confirm "$ask" || return 0
            herdr_core_self_update ;;
        other)
            echo -e "  ${BOLD}herdr-core${NC} ($(command -v herdr-core 2>/dev/null || herdr_core_path), installed another way): update it the way it was installed" ;;
        none)
            echo -e "  ${BOLD}herdr-core${NC}: not installed (tuidev install --pack herdr-core)" ;;
    esac
}

# _herdr_after_update — herdr itself changed (or was asked to): a server
# still on the old binary is named with what moves it (never touched here),
# and since a new server may fetch newer agent manifests, it fetches them
# now and tuidev's detection overrides follow them (the herdr pack's step).
_herdr_after_update() {
    local herdr
    [[ "$DRY_RUN" != true ]] || return 0
    herdr="$(herdr_direct_path)"; [[ -x "$herdr" ]] || return 0
    herdr_stale_server_note
    herdr_refresh_manifests "$herdr" || true
    tuidev_manifest_enable
    herdr_detection_sync "$herdr" "$REPO_DIR/configs/herdr/agent-detection"
    tuidev_manifest_disable
}

# Node through fnm: brew upgrades fnm (FNM_FORMULAE), never the Node versions
# it installed, so security releases never reached them. Install the newest
# patch of each installed major and move the default along within its major;
# never switch majors or remove a version a project may pin exactly. Runs
# whenever fnm is installed, with or without the fnm pack in the profile.
report_node_update() {
    local fnm stale count old major have latest
    fnm="$(fnm_bin)"
    [[ -n "$fnm" ]] || return 0
    echo ""
    if ! stale="$(fnm_stale "$fnm")"; then
        echo -e "  ${BOLD}Node via fnm${NC} (status unknown):"
        print_warning "could not list Node releases from nodejs.org"
        PKG_UNKNOWN=$((PKG_UNKNOWN + 1))
        return 0
    fi
    old="$(fnm_superseded "$fnm" | tr '\n' ' ')"
    count=0
    [[ -n "$stale" ]] && count="$(printf '%s\n' "$stale" | wc -l | tr -d ' ')"
    echo -e "  ${BOLD}Node via fnm${NC} (${count} major(s) behind):"
    if [[ -n "$stale" ]]; then
        while read -r major have latest; do
            printf "    ${CYAN}•${NC} Node %s: %s → %s\n" "$major" "$have" "$latest"
        done <<<"$stale"
        PKG_OUTDATED_TOTAL=$((PKG_OUTDATED_TOTAL + count))
    else
        print_success "every installed major is on its latest patch"
    fi
    [[ -n "$old" ]] && print_info "older patches still installed: ${old% }; remove the ones no project pins with: fnm uninstall VERSION"

    [[ "$MODE" == "check" ]] && return 0
    if [[ -n "$stale" ]] && confirm "Install the latest patch of ${count} Node major(s)?"; then
        while read -r major have latest; do
            run_cmd "$fnm" install "$latest" || print_warning "fnm install $latest failed"
        done <<<"$stale"
    fi
    _node_default_follow "$fnm"
}

# Point fnm's default at the newest installed patch of the default's major.
_node_default_follow() {
    local def major newest
    def="$(fnm_default "$1")"
    [[ -n "$def" ]] || return 0
    major="${def#v}"; major="${major%%.*}"
    newest="$(fnm_newest "$1" "$major")"
    [[ -n "$newest" && "$newest" != "$def" ]] || return 0
    confirm "Move the default Node from $def to $newest?" || return 0
    if run_cmd "$1" default "$newest"; then
        print_success "default Node: $def → $newest"
    else
        print_warning "fnm default $newest failed"
    fi
}

# uv and the Pythons it manages (scripts/lib/uv.sh). Homebrew's uv is the
# extras pack's formula; the standalone installer's updates itself. Its
# Pythons move to their minor's latest patch after uv itself, which is what
# learns of new builds. Runs whenever uv is installed.
report_uv_update() {
    local kind self stale count managed have latest updated=false
    kind="$(uv_install_kind)"
    [[ "$kind" == none ]] && return 0
    echo ""
    case "$kind" in
        standalone)
            if ! self="$(uv_self_check)"; then
                echo -e "  ${BOLD}uv${NC} (standalone, status unknown):"
                print_warning "uv self update --dry-run failed (no network, or GitHub's rate limit: set UV_GITHUB_TOKEN)"
                PKG_UNKNOWN=$((PKG_UNKNOWN + 1))
            elif [[ -n "$self" ]]; then
                echo -e "  ${BOLD}uv${NC} (standalone, updates itself):"
                read -r have latest <<<"$self"
                printf "    ${CYAN}•${NC} uv %s → %s\n" "$have" "$latest"
                PKG_OUTDATED_TOTAL=$((PKG_OUTDATED_TOTAL + 1))
                if [[ "$MODE" != "check" ]] && confirm "Update uv?"; then
                    if run_cmd uv self update; then updated=true; else print_warning "uv self update failed"; fi
                fi
            else
                echo -e "  ${BOLD}uv${NC} (standalone):"
                print_success "up to date"
            fi ;;
        brew)  echo -e "  ${BOLD}uv${NC} (Homebrew): upgraded with the extras pack's formulae" ;;
        other) echo -e "  ${BOLD}uv${NC} ($(command -v uv), installed another way): update it the way it was installed" ;;
    esac

    managed="$(uv_python_managed)"
    [[ -n "$managed" ]] || return 0
    if ! stale="$(uv_python_stale)"; then
        print_warning "uv python list failed; managed Pythons not checked"
        PKG_UNKNOWN=$((PKG_UNKNOWN + 1))
        return 0
    fi
    count=0
    [[ -n "$stale" ]] && count="$(printf '%s\n' "$stale" | wc -l | tr -d ' ')"
    echo -e "  ${BOLD}uv-managed Python${NC} (${count} behind, as far as this uv knows):"
    if [[ -n "$stale" ]]; then
        while read -r have latest; do
            printf "    ${CYAN}•${NC} %s → %s\n" "$have" "$latest"
        done <<<"$stale"
        PKG_OUTDATED_TOTAL=$((PKG_OUTDATED_TOTAL + count))
    else
        print_success "every installed minor is on its latest patch"
    fi
    [[ "$MODE" == "check" ]] && return 0
    # A uv just updated may know newer builds than the list above.
    [[ -n "$stale" || "$updated" == true ]] || return 0
    confirm "Upgrade uv-managed Pythons to their latest patch?" || return 0
    run_cmd uv python upgrade || print_warning "uv python upgrade failed"
}

run_packages_mode() {
    print_section "Checking pack-scoped package updates"

    local mgr
    if ! mgr="$(pkg_manager)"; then
        print_warning "no supported package manager (brew, apt-get, dnf, pacman) — skipping package updates"
        report_herdr_update
        report_herdr_core_update
        report_node_update
        report_uv_update
        return 0
    fi

    case "$MODE:$mgr" in
        check:brew)  print_info "Using local Homebrew metadata; run --packages to refresh and upgrade." ;;
        check:apt)   print_info "Using cached apt lists; --packages refreshes them when it can run as root." ;;
        check:*)     print_info "Using cached ${mgr} metadata." ;;
        *:brew)      run_cmd brew update --quiet || true ;;
        *)           pkg_native_refresh "$mgr" || print_info "Using cached ${mgr} lists (refreshing needs root)." ;;
    esac

    PKG_OUTDATED_TOTAL=0
    PKG_UNKNOWN=0
    NATIVE_OUTDATED=()

    # Built-in and extra packs are reported the same way, so fnm's
    # FNM_FORMULAE and hunk's HUNK_FORMULAE are tracked just like core's.
    local pack any_pack=false
    for pack in $(tuidev_active_packs); do
        any_pack=true
        report_pack_updates "$pack" "$mgr"
    done

    if [[ "$any_pack" != true ]]; then
        print_warning "No active packs detected; nothing to update"
        return 0
    fi

    report_apple_container
    report_herdr_update
    report_herdr_core_update
    report_node_update
    report_uv_update

    if [[ "$MODE" != "check" && ${#NATIVE_OUTDATED[@]} -gt 0 ]]; then
        echo ""
        # pacman only gets the full-system command (no partial upgrades).
        if [[ "$mgr" == pacman ]]; then
            pkg_native_upgrade "$mgr" "${NATIVE_OUTDATED[@]}" || true
        elif confirm "Upgrade ${#NATIVE_OUTDATED[@]} package(s) via ${mgr}?"; then
            pkg_native_upgrade "$mgr" "${NATIVE_OUTDATED[@]}" \
                || print_warning "${mgr} upgrade did not complete"
        fi
    fi

    echo ""
    if [[ "$MODE" == "check" ]]; then
        if [[ $PKG_UNKNOWN -gt 0 ]]; then
            print_warning "${PKG_UNKNOWN} package group(s) could not be checked"
        elif [[ $PKG_OUTDATED_TOTAL -eq 0 ]]; then
            print_success "All pack-tracked packages up to date"
        else
            print_info "${PKG_OUTDATED_TOTAL} package(s) have updates available — run without --check to apply"
        fi
    fi
}

# ----------------------------------------------------------------------------
# Mode: --migrations
#
# One-shot fixups for machines installed by an older tuidev — the things
# idempotent pack re-runs can never repair, because the artifact's source is
# gone from the repo. See scripts/migrations/README.md for the contract.
#
# Runs before --configs re-applies anything, so a migration that repairs the
# shape of a file is done before drift detection reads it. A failure stops the
# whole run: the machine is in a known-bad state and re-applying configs on top
# would only obscure it.
# ----------------------------------------------------------------------------

run_migrations_mode() {
    print_section "One-shot migrations"

    if [[ "$MODE" == "check" ]]; then
        tuidev_run_migrations --list
        return 0
    fi

    if ! tuidev_run_migrations; then
        _migration_failed
        exit 1
    fi
    # A migration may have edited the profile (e.g. added a pack); later
    # steps in this same run must see that, not the pre-migration copy.
    load_profile >/dev/null
}

# _migration_failed — what state a failed migration leaves, and the two ways
# out. In a release install get.sh has already pointed `current` at the new
# files when this runs, so the install is split between two versions.
_migration_failed() {
    local files installed
    files="$(cat "$REPO_DIR/VERSION" 2>/dev/null)" || files=""
    installed="$(_installed_version)"
    _GAP_SAID=true
    print_error "Migration failed — stopping before any further changes."
    if version_valid "$files" && version_valid "$installed" && [[ "$files" != "$installed" ]]; then
        print_info "  State: the update from $installed to $files stopped partway. tuidev's files are $files ($REPO_DIR);"
        print_info "  the migrations before this one ran, and the configs are still the ones $installed applied."
    else
        print_info "  State: the migrations before this one ran; configs were not re-applied."
    fi
    print_info "  Fix what the migration said, then run tuidev update again: it retries the migration and finishes."
    if tuidev_is_release "$REPO_DIR"; then
        print_info "  Or go back: tuidev update --rollback (the migrations that ran are not undone)."
    else
        print_info "  Or go back: check out the commit you were on in $REPO_DIR, then tuidev update --configs."
    fi
}

# ----------------------------------------------------------------------------
# Mode: --configs
# ----------------------------------------------------------------------------

run_configs_mode() {
    print_section "Checking managed-block drift"
    detect_drift

    # Summary of exact vs partial duplicates — used both for --check preview
    # and to gate the auto-clean prompt below.
    local exact_dupes=0 partial_dupes=0 item dest src id
    for item in ${DRIFT_DUPLICATE[@]+"${DRIFT_DUPLICATE[@]}"}; do
        case "${item##*|}" in
            exact-*)   exact_dupes=$((exact_dupes+1));;
            partial-*) partial_dupes=$((partial_dupes+1));;
        esac
    done

    if [[ "$MODE" == "check" ]]; then
        if [[ ${#DRIFT_LEGACY[@]} -gt 0 ]]; then
            print_warning "${#DRIFT_LEGACY[@]} file(s) need adoption (the commands are above)"
        fi
        if [[ ${#DRIFT_ITEMS[@]} -gt 0 ]]; then
            print_info "${#DRIFT_ITEMS[@]} managed block(s) drifted — run without --check to re-apply"
        fi
        if [[ $exact_dupes -gt 0 ]]; then
            print_warning "${exact_dupes} file(s) have source content duplicated outside the managed block — run without --check to clean"
        fi
        if [[ $partial_dupes -gt 0 ]]; then
            print_warning "${partial_dupes} file(s) have partial source duplication — manual review required"
        fi
        return 0
    fi

    # tuidev check --fix (TUIDEV_FROM_CHECK=1) changes tuidev's own lines
    # only: a copy of them outside the block is in a file of yours.
    if [[ $exact_dupes -gt 0 && "${TUIDEV_FROM_CHECK:-}" == 1 ]]; then
        print_info "${exact_dupes} file(s) of yours have a copy of tuidev's lines outside its block, left as they are: tuidev update --configs offers to remove it"
    elif [[ $exact_dupes -gt 0 ]]; then
        if confirm "Clean ${exact_dupes} file(s) with exact duplicate content outside managed block? (backups saved)"; then
            for item in ${DRIFT_DUPLICATE[@]+"${DRIFT_DUPLICATE[@]}"}; do
                local entry_part="${item%|*}" dup_kind="${item##*|}"
                case "$dup_kind" in
                    exact-*)
                        IFS='|' read -r dest src id <<<"$entry_part"
                        # Only the copy goes; a read-only file, or one that
                        # changed since, is left with a warning.
                        remove_outside_copy "$dest" "$id" "$src" "${dup_kind#exact-}" || true
                        ;;
                esac
            done
        fi
    fi

    if [[ ${#DRIFT_ITEMS[@]} -gt 0 ]]; then
        if confirm "Re-apply ${#DRIFT_ITEMS[@]} managed block(s)?"; then
            reapply_drift
        fi
    fi

    print_section "Re-syncing pack-owned configs"
    # Anything the re-sync installs (a formula a pack gained since the last
    # release, a config file that was missing) belongs in the manifest too.
    tuidev_manifest_enable
    pack_reapply_configs
    # New git defaults reach existing machines too (unset keys only). Each
    # warns and goes on: under set -e a failed step here would end the run
    # before the version below is recorded, and tuidev check would then say
    # the configs applied are the previous release's.
    if grep -qx core <<<"$(tuidev_active_packs)"; then
        tuidev_git_defaults || print_warning "git defaults not set (continuing)"
    fi
    # So is the hooks' notify.sh (install.sh writes it outside any pack).
    tuidev_install_notify "$REPO_DIR" || print_warning "$HOME/.local/bin/notify.sh not installed (continuing; tuidev check --fix tries again)"
    if grep -qx core <<<"$(tuidev_active_packs)"; then
        # And the prompt's shell link, pointed at dash where there is one now.
        tuidev_install_prompt_shell || print_warning "$HOME/.local/bin/tuidev-sh not linked (continuing; the prompt's pin marks run in sh)"
    fi
    # And the tuidev command, with the version these files are.
    tuidev_install_cli "$REPO_DIR" || print_warning "$HOME/.local/bin/tuidev not installed (continuing; tuidev check --fix tries again)"
    tuidev_manifest_disable
    print_success "Pack configs re-applied"
}

# ----------------------------------------------------------------------------
# Mode: --repo
# ----------------------------------------------------------------------------

# Report how the checkout at $1 stands against its upstream (--check only).
_report_repo_status() {
    if ! git -C "$1" rev-parse --verify --quiet '@{u}' >/dev/null 2>&1; then
        print_warning "No upstream branch configured — cannot check for updates"
        return 0
    fi
    # A failed (or dry-run) fetch leaves the last-fetched upstream, so a
    # match then means "not behind as of the last fetch", not up to date.
    local stale=""
    # Bare fetch: the branch's own remote, which is what @{u} lives on.
    if [[ "$DRY_RUN" == true ]]; then
        run_cmd git -C "$1" fetch --quiet
        stale="dry run, not fetched"
    elif ! git -C "$1" fetch --quiet; then
        print_warning "git fetch failed — comparing with the last fetched upstream"
        stale="fetch failed"
    fi
    local counts ahead behind
    if ! counts="$(git -C "$1" rev-list --left-right --count 'HEAD...@{u}' 2>/dev/null)"; then
        print_warning "Could not compare with upstream; status unknown"
        return 0
    fi
    read -r ahead behind <<<"$counts"
    if [[ "$behind" == 0 && "$ahead" == 0 ]]; then
        if [[ -n "$stale" ]]; then
            print_warning "Repo matches the last fetched upstream ($stale); status unknown"
        else
            print_success "Repo up to date"
        fi
    elif [[ "$behind" == 0 ]]; then
        print_info "Repo is $ahead commit(s) ahead of upstream${stale:+ ($stale)}"
    else
        print_warning "Repo is $behind commit(s) behind upstream${stale:+ ($stale)}"
        [[ "$ahead" != 0 ]] && print_warning "…and $ahead local commit(s) ahead: a fast-forward pull will fail"
        git -C "$1" log --oneline "HEAD..@{u}" 2>/dev/null | head -5 | sed 's/^/      /'
    fi
}

# _release_latest DIR ARGS... — DIR's own `tuidev latest ARGS`, about DIR.
_release_latest() { local dir="$1"; shift; TUIDEV_REPO="$dir" "$dir/bin/tuidev" latest "$@"; }

# _release_is_latest DIR VERSION — true when one request says VERSION is the
# latest release and it is also the one last applied here. Without an answer
# it is false, and the download decides.
_release_is_latest() {
    local known=0
    _release_latest "$1" --refresh --newer >/dev/null 2>&1 || known=$?
    [[ "$known" == 1 && "$(_installed_version)" == "$2" ]]
}

# _installed_version — the version the last install or update that ran to
# its end applied here ($TUIDEV_STATE_DIR/version, tuidev_install_cli); ""
# when none is recorded.
_installed_version() { cat "$TUIDEV_STATE_DIR/version" 2>/dev/null || true; }

# _version_gap_note — when tuidev's files here are another release than the
# one whose configs were last applied (a --repo run, a pull by hand, an
# update that stopped before its configs), say so and how to finish: once a
# run, and not after a message that said it already (_GAP_SAID). It is what
# `tuidev check` would otherwise report as "the configs applied are X's".
_GAP_SAID=false
_version_gap_note() {
    local files installed
    [[ "$_GAP_SAID" != true ]] || return 0
    files="$(cat "$REPO_DIR/VERSION" 2>/dev/null)" || files=""
    installed="$(_installed_version)"
    version_valid "$files" && version_valid "$installed" && [[ "$files" != "$installed" ]] || return 0
    _GAP_SAID=true
    echo ""
    print_warning "tuidev's files are $files, and the configs applied here are still $installed's: tuidev update --configs applies these (tuidev check --fix does too)"
}

# _update_exit — the EXIT trap of a run that changes things: an update that
# ends early (a failed step under set -e, a failed migration, no network)
# says whether that left the configs behind the files, then the lock goes.
_update_exit() {
    local rc=$?
    [[ $rc -eq 0 ]] || _version_gap_note || true
    tuidev_update_unlock
    return "$rc"
}

# _release_finishing FILES INSTALLED — when the files' version is not the one
# last installed (an update stopped between get.sh moving `current` and its
# configs, a migration failing, or a --repo run), say so and return true:
# --self and --all finish it now, with these files' migrations and configs.
_release_finishing() {
    if ! version_valid "$1" || ! version_valid "$2" || [[ "$1" == "$2" ]]; then return 1; fi
    _GAP_SAID=true
    if [[ "$MODE" == repo ]]; then
        print_warning "the update to $1 is not finished (installed: $2): tuidev update finishes it"
    else
        print_info "finishing the update to $1 (installed: $2): its migrations and configs come next"
    fi
}

# _not_updated WHAT — end the run: tuidev itself was not updated. A
# --self or --all that cannot fetch or fast-forward stops here, rather than
# apply the old files' migrations and configs and call that an update.
_not_updated() {
    echo ""
    print_error "not updated: $1"
    exit 1
}

# _run_release_mode DIR — run_repo_mode for an install without git. --check
# and --dry-run only say which release is the latest. Otherwise DIR's own
# get.sh fetches it, checks it and moves `current` to it, and --all or --self
# hand over to the new release's update.sh, as after a pull. The release this
# process runs from stays on disk (get.sh keeps the one before it), so its
# files stay readable until it exits.
#
# A download that fails ends the run (_not_updated), unless the files here
# are a release whose update never finished (its VERSION is not the one
# recorded as installed: a migration failed after get.sh moved `current`):
# then their migrations and configs finish it, which needs no download.
_run_release_mode() {
    local dir="$1" before after latest installed home="${TUIDEV_HOME:-}"
    before="$(cat "$dir/VERSION" 2>/dev/null)" || before=""
    installed="$(_installed_version)"
    echo -e "  ${BLUE}Release:${NC} ${before:-unknown} in $dir"
    # The release that handed over to this process fetched it already.
    [[ -z "${TUIDEV_UPDATE_REEXEC:-}" ]] || return 0
    if [[ "$MODE" == check || "$DRY_RUN" == true ]]; then
        latest="$(_release_latest "$dir" --refresh 2>/dev/null)" || latest=""
        print_info "${latest:-could not ask for the latest release}"
        return 0
    fi
    if _release_is_latest "$dir" "$before"; then
        print_success "tuidev ${before:-?} is the latest release"
        return 0
    fi
    # Into the home this install lives in, whatever TUIDEV_HOME says today.
    ! tuidev_release_home "$dir" || home="$REPLY"
    if ! TUIDEV_HOME="$home" bash "$dir/get.sh" --fetch >/dev/null; then
        if [[ "$MODE" != repo ]] && _release_finishing "$before" "$installed"; then
            print_warning "could not fetch a newer release; this run finishes the one on disk"
            return 0
        fi
        _not_updated "could not reach or verify the latest release at ${TUIDEV_RELEASE_URL:-https://github.com/spfr/tuidev/releases} (still on ${before:-this version})"
    fi
    after="$(cat "$dir/VERSION" 2>/dev/null)" || after=""
    if [[ -z "$after" || "$before" == "$after" ]]; then
        _release_finishing "$before" "$installed" || print_success "tuidev ${before:-?} is the latest release"
        return 0
    fi
    print_success "tuidev $before → $after (tuidev whatsnew $before lists what changed; tuidev update --rollback goes back)"
    TUIDEV_UPDATED_FROM="$before"
    [[ ( "$MODE" == all || "$MODE" == self ) && -x "$dir/scripts/update.sh" ]] || return 0
    TUIDEV_UPDATE_REEXEC=1 TUIDEV_UPDATED_FROM="$before" exec "$dir/scripts/update.sh" ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}
}

run_repo_mode() {
    print_section "Repository sync"

    local target="${TUIDEV_REPO:-$REPO_DIR}"
    # .git can be a directory (normal clone) or a file (worktree/submodule).
    # A recorded path can go stale when the checkout moves; this one is real.
    if [[ ! -e "$target/.git" && "$target" != "$REPO_DIR" ]] && ! tuidev_is_release "$target" \
       && { [[ -e "$REPO_DIR/.git" ]] || tuidev_is_release "$REPO_DIR"; }; then
        print_warning "Recorded repo $target is not a git checkout; using $REPO_DIR (to update the record, run its installer once more: $REPO_DIR/install.sh with the flags you installed with)"
        target="$REPO_DIR"
    fi
    if tuidev_is_release "$target"; then
        _run_release_mode "$target"
        return 0
    fi
    if [[ ! -e "$target/.git" ]]; then
        print_warning "No git checkout at $target — skipping"
        return 0
    fi

    echo -e "  ${BLUE}Repo:${NC} $target"

    if [[ "$MODE" == "check" ]]; then
        _report_repo_status "$target"
    else
        local before after
        before="$(git -C "$target" rev-parse HEAD 2>/dev/null)" || true
        # git said why above (offline, no upstream, local commits): the old
        # files' migrations and configs are not an update.
        run_cmd git -C "$target" pull --ff-only \
            || _not_updated "could not reach or fast-forward the upstream of $target (still on $(cat "$target/VERSION" 2>/dev/null || echo "?") at ${before:0:7}). On a detached HEAD or a branch of your own, 'tuidev update --configs' applies this checkout as it is"
        after="$(git -C "$target" rev-parse HEAD 2>/dev/null)" || true
        # --all pulls first, and a pull that brought new code hands over to it:
        # the migrations and configs applied next must be the ones just pulled,
        # not the ones this (older) process loaded. Once only.
        if [[ ( "$MODE" == all || "$MODE" == self ) && -n "$after" && "$before" != "$after" && -z "${TUIDEV_UPDATE_REEXEC:-}" \
              && -x "$target/scripts/update.sh" ]]; then
            print_info "tuidev updated (${before:0:7} → ${after:0:7}): continuing with the new version"
            TUIDEV_UPDATE_REEXEC=1 exec "$target/scripts/update.sh" ${ORIG_ARGS[@]+"${ORIG_ARGS[@]}"}
        fi
        # --repo moves the files only. A new VERSION is _version_gap_note's
        # to report; commits within one release are said here.
        if [[ "$MODE" == repo && -n "$after" && "$before" != "$after" && "$DRY_RUN" != true \
              && "$(cat "$target/VERSION" 2>/dev/null)" == "$(_installed_version)" ]]; then
            print_info "tuidev's files moved (${before:0:7} → ${after:0:7}); their configs are not applied yet: tuidev update --configs applies them"
        fi
    fi

    print_section "git clean --dry-run (untracked / ignored)"
    # A listing only: a file that vanishes while git walks the tree (a build or
    # a test running there) must not fail the update.
    run_cmd git -C "$target" clean -ndx || print_info "could not list untracked files (the tree changed while git read it)"
}

# ----------------------------------------------------------------------------
# Mode: --security
# ----------------------------------------------------------------------------

check_ssh_perms() {
    local ssh_dir="$HOME/.ssh"
    [[ -d "$ssh_dir" ]] || { print_info "No $ssh_dir — skipping ssh perms check"; return 0; }

    local mode
    mode="$(file_mode "$ssh_dir" || echo '?')"
    if [[ "$mode" == "700" ]]; then
        print_success "$ssh_dir is 0700"
    else
        print_warning "$ssh_dir mode is $mode (expected 700)"
    fi

    local f
    while IFS= read -r -d '' f; do
        mode="$(file_mode "$f" || echo '?')"
        if [[ "$mode" == "600" || "$mode" == "400" ]]; then
            print_success "$(basename "$f") is $mode"
        else
            print_warning "$f mode is $mode (expected 600)"
        fi
    done < <(find "$ssh_dir" -maxdepth 1 -type f -print0 2>/dev/null)
}

check_seatbelt_drift() {
    # Paths must match scripts/install/sandbox.sh: installed to
    # $TUIDEV_STATE_DIR/sandbox/ from configs/sandbox/profiles/*.sb.
    local sb_src="$REPO_DIR/configs/sandbox/profiles"
    local sb_dest="$TUIDEV_STATE_DIR/sandbox"
    if [[ ! -d "$sb_src" ]]; then
        print_info "No Seatbelt profiles in repo — skipping"
        return 0
    fi
    if [[ ! -d "$sb_dest" ]]; then
        print_info "No installed Seatbelt profiles at $sb_dest — skipping"
        return 0
    fi

    local f rel
    while IFS= read -r -d '' f; do
        rel="${f#"$sb_src"/}"
        if [[ ! -f "$sb_dest/$rel" ]]; then
            print_warning "Missing installed profile: $rel"
            continue
        fi
        if ! diff -q "$f" "$sb_dest/$rel" >/dev/null 2>&1; then
            print_warning "Seatbelt drift: $rel"
            diff -u "$sb_dest/$rel" "$f" 2>/dev/null | sed 's/^/      /'
        else
            print_success "Seatbelt $rel in sync"
        fi
    done < <(find "$sb_src" -type f -print0 2>/dev/null)
}

run_security_mode() {
    print_section "Tailscale"
    if command -v tailscale >/dev/null 2>&1; then
        run_cmd tailscale status || print_warning "tailscale status reported non-zero"
    else
        print_info "tailscale not installed — skipping"
    fi

    print_section "SSH permissions"
    check_ssh_perms

    print_section "Seatbelt profiles"
    check_seatbelt_drift
}

# ----------------------------------------------------------------------------
# Mode: --perf  (scripts/lib/perf.sh; docs/performance.md)
# ----------------------------------------------------------------------------

# run_perf_mode [report] — the audit. With `report` (in --check and --all) it
# only reports, and leaves out what is fine; --perf lists everything and then
# offers each fix that needs no root.
run_perf_mode() {
    print_section "Performance"
    perf_collect
    if [[ "${1:-}" == report ]]; then
        perf_report --brief
        return 0
    fi
    perf_report
    # A CONFIRM fix alone is still offered: a terminal is asked about it.
    if (( PERF_AUTO_TOTAL + PERF_CONFIRM_TOTAL > 0 )); then
        tuidev_manifest_enable
        # The shared fix flow (scripts/lib/fix.sh): a terminal is asked about
        # each fix; --yes applies the SAFE ones and nothing else.
        # shellcheck disable=SC2034  # read by scripts/lib/fix.sh
        if [[ -t 0 ]]; then FIX_TTY=true; fi
        fix_begin true "$NON_INTERACTIVE"
        perf_apply
    fi
}

# ----------------------------------------------------------------------------
# Interactive menu (default when no flags given)
# ----------------------------------------------------------------------------

run_menu() {
    print_section "Select an action"
    cat <<EOF
    1) Check for updates (preview only)
    2) Update packages (active packs only)
    3) Re-apply configs (managed blocks + pack configs)
    4) Update tuidev's own files (git pull, or the latest release)
    5) Security audit
    6) Update all (packages + configs + repo)
    7) Run pending migrations
    8) Performance audit (and fixes that need no root)
    q) Quit
EOF
    local reply
    read -r -p "  Choice: " -n 1 reply
    echo ""
    case "$reply" in
        1) MODE=check;          run_mode ;;
        2) MODE=packages;       run_mode ;;
        3) MODE=configs;        run_mode ;;
        4) MODE=repo;           run_mode ;;
        5) MODE=security;       run_mode ;;
        6) MODE=all;            run_mode ;;
        7) MODE=migrations;     run_mode ;;
        8) MODE=perf;           run_mode ;;
        q|Q|"") print_info "No action selected." ;;
        *) print_error "Unknown choice: $reply"; exit 2 ;;
    esac
}

# ----------------------------------------------------------------------------
# Dispatch
# ----------------------------------------------------------------------------

# One update at a time (scripts/lib/lock.sh), held until this process exits;
# an exec hand-over to a newer update.sh keeps it. A preview takes none.
take_update_lock() {
    [[ "$MODE" != check && "$DRY_RUN" != true ]] || return 0
    tuidev_update_lock || exit 1
    trap _update_exit EXIT
}

# Packs newly added to the user's profile in a newer release. Where the
# recorded profile is full, which is every pack tuidev ships, --self and
# --all install them (install_new_packs), saying which; packs this machine
# left out with --without are not among them. --check and --dry-run only
# say so. Any other profile gets the exact command to add them.
check_profile_new_packs() {
    local missing
    missing="$(tuidev_profile_missing_packs | tr '\n' ' ')"
    missing="${missing% }"
    [[ -n "$missing" ]] || return 0
    print_section "New packs in profile '${TUIDEV_PROFILE_NAME}'"
    if [[ "$TUIDEV_PROFILE_NAME" == full ]]; then
        if [[ "$MODE" == check ]]; then
            print_info "Added to 'full' since your install: $missing. tuidev update installs them (packs you left out with --without stay out)."
        else
            print_info "Added to 'full' since your install: $missing. Installing them now (packs you left out with --without stay out)."
            # shellcheck disable=SC2086  # a word list on purpose
            install_new_packs $missing
        fi
        return 0
    fi
    print_info "Added to '${TUIDEV_PROFILE_NAME}' since your install: $missing"
    # Name each pack: a pack-only install adds exactly these and leaves the
    # packs this machine excluded (--without) alone.
    local p flags=""
    for p in $missing; do
        case "$p" in
            core|remote|sandbox|ui|extras) flags="$flags --$p" ;;
            *)                             flags="$flags --pack $p" ;;
        esac
    done
    print_info "Add them anytime: tuidev install$flags"
}

# install_new_packs PACK... — each as an install of it runs it (its
# entrypoint, what it writes in the manifest), in the order given
# (TUIDEV_FULL_PACKS': monitoring before herdr-core, whose job runs agents),
# then recorded in the profile: extra_packs, or its group's line for a
# built-in one. Each warns and goes on.
install_new_packs() {
    local p
    tuidev_manifest_enable
    for p in "$@"; do
        if ! pack_script "$p" >/dev/null; then
            print_warning "pack '$p' is not in these files; skipping"
            continue
        fi
        if [[ "$DRY_RUN" == true ]]; then
            echo -e "${YELLOW}  [DRY RUN]${NC} $(pack_entrypoint "$p") (pack=$p), then $p recorded in $TUIDEV_PROFILE_FILE_DEFAULT"
            continue
        fi
        print_step "installing the new pack: $p"
        _pack_reapply "$p" || print_warning "pack $p reported an error (continuing)"
        tuidev_manifest_record pack "$p" || true
        _profile_record_pack "$p" \
            || print_warning "could not record $p in $TUIDEV_PROFILE_FILE_DEFAULT (continuing; the next update offers it again)"
    done
    tuidev_manifest_disable
    load_profile >/dev/null
}

# _profile_record_pack PACK — PACK in the profile, its other lines kept.
# shellcheck disable=SC2034  # profile.sh globals, read by tuidev_profile_write
_profile_record_pack() {
    local rc=0
    case "$1" in
        core|remote|sandbox|ui|extras)
            load_tuidev_profile || return 1
            case "$1" in
                core)    TUIDEV_PACK_CORE=true ;;
                remote)  TUIDEV_PACK_REMOTE=true ;;
                sandbox) TUIDEV_PACK_SANDBOX=true ;;
                ui)      TUIDEV_PACK_UI=true ;;
                extras)  TUIDEV_PACK_EXTRAS=true ;;
            esac
            tuidev_profile_write ;;
        *)  tuidev_profile_add_pack "$1" || rc=$?
            [[ $rc -le 1 ]] ;;   # 1: it was recorded already
    esac
}

# Brief post-update health verification for real updates on a valid recorded
# profile. Non-fatal so optional/runtime warnings never fail `tuidev update`.
run_post_update_check() {
    [[ "$DRY_RUN" != true && "$NO_CHECK" != true ]] || return 0
    [[ "$TUIDEV_PROFILE_FOUND" == true ]] || return 0
    [[ "$TUIDEV_PROFILE_NAME" == custom ]] || tuidev_is_valid_profile "$TUIDEV_PROFILE_NAME" || return 0
    [[ -x "$REPO_DIR/scripts/health_check.sh" ]] || return 0
    print_section "Health check (brief)"
    "$REPO_DIR/scripts/health_check.sh" --brief || true
}

run_mode() {
    take_update_lock
    case "$MODE" in
        check)
            # In --check, we run everything in read-only mode.
            run_packages_mode
            run_migrations_mode
            run_configs_mode
            run_repo_mode
            check_profile_new_packs
            run_perf_mode report
            ;;
        packages)      run_packages_mode ;;
        migrations)    run_migrations_mode ;;
        configs)       run_migrations_mode; run_configs_mode ;;
        repo)          run_repo_mode ;;
        self)
            run_repo_mode          # first, as in --all
            run_migrations_mode
            run_configs_mode
            check_profile_new_packs
            run_post_update_check
            ;;
        security)      run_security_mode ;;
        perf)          run_perf_mode ;;
        all)
            run_repo_mode          # first: what follows must come from the pulled code
            run_packages_mode
            run_migrations_mode
            run_configs_mode
            check_profile_new_packs
            run_perf_mode report
            run_post_update_check
            ;;
        *) print_error "Unhandled mode: $MODE"; exit 2 ;;
    esac
}

# ----------------------------------------------------------------------------
# Main
# ----------------------------------------------------------------------------

print_header "tuidev Update"

echo -e "  ${BLUE}Repo:${NC}    $REPO_DIR"
echo -e "  ${BLUE}Date:${NC}    $(date '+%Y-%m-%d %H:%M:%S')"
[[ "$DRY_RUN" == true ]] && echo -e "  ${YELLOW}Mode:${NC}    dry-run"

load_profile

if $TUIDEV_PROFILE_FOUND; then
    echo -e "  ${BLUE}Profile:${NC} ${TUIDEV_PROFILE_NAME:-?}"
    echo -e "  ${BLUE}Packs:${NC}   $(tuidev_active_packs | paste -sd, -)"
fi

case "$MODE" in
    menu)
        if ! $TUIDEV_PROFILE_FOUND; then
            print_info "No profile manifest — interactive menu treats install as legacy"
        fi
        run_menu
        ;;
    *)
        run_mode
        ;;
esac

# --repo, --packages and the other modes that apply no configs, and a hand
# pull before them, leave the files ahead of the configs: say so.
_version_gap_note

# A preview updated nothing: its header says so.
if [[ "$MODE" == check ]]; then print_header "Check complete: nothing was changed"
elif [[ "$DRY_RUN" == true ]]; then print_header "Dry run complete: nothing was changed"
else print_header "Update Complete"; fi
if [[ -n "${TUIDEV_UPDATED_FROM:-}" ]]; then
    _cur_ver="$(cat "$REPO_DIR/VERSION" 2>/dev/null || true)"
    echo -e "  ${GREEN}Updated tuidev ${TUIDEV_UPDATED_FROM}${_cur_ver:+ → $_cur_ver}.${NC} See what changed: ${CYAN}tuidev whatsnew ${TUIDEV_UPDATED_FROM}${NC}"
fi
if [[ "$MODE" == "check" ]]; then
    echo -e "  Run ${CYAN}tuidev update --all${NC} to apply updates."
else
    echo -e "  ${GREEN}Done.${NC}"
fi
echo ""
# What the packs this run applied asked of the human (print_todo).
if [[ -n "$TUIDEV_TODOS" ]]; then print_todos; echo ""; fi
