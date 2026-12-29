#!/usr/bin/env bash
# ============================================================================
# tuidev health check (`tuidev check`)
# ============================================================================
# Bundle/pack-aware health check. Probes are split into required vs. optional:
#
#   required  → failure is counted toward the pass/fail summary and the
#               script exits non-zero if any required probe fails.
#   optional  → failure prints a warning only; never affects the exit code.
#   n/a       → does not apply on this machine: a pack not active in the
#               install, a GUI app on an account with no desktop login (SSH
#               only). One info line, counted apart, never a warning or failure.
#
# Categories (checked only when the owning pack is active):
#
#   base     — tuidev on PATH (checked when core is not active)
#   core     — shell/CLI staples (on Linux without Homebrew, tools the distro
#              may not package are optional)
#   remote   — tailscale, mosh
#   sandbox  — Seatbelt (macOS only)
#   ui       — Ghostty (macOS only)
#   packs    — all other active packs (monitoring, cooling, secret, ai-clis,
#              release-age, ci, sandbox-container, tmux, fnm)
#   runtime  — what runs, not only what is installed: each active pack's jobs
#              loaded in launchd or systemd, the installed commands against
#              these files and PATH, hooks that start a program that is gone,
#              a terminal-notifier that fails when notify.sh calls it (macOS,
#              a warning), the manifest against the disk, and `agents doctor`
#              (the sampler, the memory guard). A failure here counts like a
#              required one; where a probe can't tell (an agent's sandbox, a
#              tool that is missing) it says "skipped" and counts as neither.
#
# Usage:
#   scripts/health_check.sh                      # auto-detect from profile
#   scripts/health_check.sh --bundle care        # check a specific bundle
#   scripts/health_check.sh --bundle guard
#   scripts/health_check.sh --bundle server
#   scripts/health_check.sh --bundle shell
#   scripts/health_check.sh --fix [--dry-run]    # repair what is safe to, then probe again
#
# Exit: 0 nothing failed (warnings or not), 1 a required or runtime probe
# failed (with --fix: still fails after the repairs), 2 a bad argument.
#
# Auto-detection reads ~/.config/tuidev/profile (version=4, bundles=, packs=).
# When absent, runs the base runtime check (tuidev on PATH).
# ============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/packs.sh disable=SC1091
. "$SCRIPT_DIR/lib/packs.sh"
# shellcheck source=lib/pkg.sh disable=SC1091
. "$SCRIPT_DIR/lib/pkg.sh"
# shellcheck source=lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/lib/config_write.sh"
# shellcheck source=lib/manifest.sh disable=SC1091
. "$SCRIPT_DIR/lib/manifest.sh"
# shellcheck source=lib/lock.sh disable=SC1091
. "$SCRIPT_DIR/lib/lock.sh"
# shellcheck source=lib/shell_clash.sh disable=SC1091
. "$SCRIPT_DIR/lib/shell_clash.sh"
# shellcheck source=lib/completions.sh disable=SC1091
. "$SCRIPT_DIR/lib/completions.sh"

REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# Cache uname once. Probes run dozens of times across the suite.
TUIDEV_OS="$(uname -s)"

# ---------------------------------------------------------------------------
# Counters
# ---------------------------------------------------------------------------

REQ_PASS=0
REQ_FAIL=0
OPT_WARN=0
RUN_FAIL=0
NA_COUNT=0

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------

BUNDLE="auto"
LABEL="auto"
ACTIVE_PACKS=()
FIX=false
BRIEF=false

usage() {
    cat <<EOF
Usage: tuidev check [--bundle care|guard|server|shell|auto] [--brief] [--fix [--dry-run]]

  --bundle B    Check a specific bundle (care, guard, server, shell, or auto).
                Default: 'auto' (reads bundles/packs from the tuidev profile;
                when absent, checks only the base runtime).
  --brief, -b   Only show failures, warnings, and the summary (hide passing lines).
  --fix         Repair each runtime failure that has a safe repair (load a
                job, start a unit, install a tuidev file again, apply these
                files' configs when the ones applied are another release's
                (tuidev update --configs, configs only: no package step,
                no release download), drop manifest records of files that are
                gone, take group and other write off zsh completion dirs you
                own), then probe again.
                Never sudo, never edits a file of yours (it only takes
                group and other write off completion dirs you own), never
                a hook that is not tuidev's; the rest is a command for you.
  --dry-run     With --fix: print what it would do, change nothing.
  -h, --help    Show this help.

Exit: 0 nothing failed, 1 a required or runtime probe failed (after --fix:
still fails), 2 a bad argument.
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --brief|-b)
            BRIEF=true
            shift
            ;;
        --fix)
            FIX=true
            shift
            ;;
        --dry-run|-n)
            DRY_RUN=true
            shift
            ;;
        --bundle)
            [[ $# -ge 2 ]] || { print_error "--bundle requires a value"; exit 2; }
            BUNDLE="$2"
            shift 2
            ;;
        --bundle=*)
            BUNDLE="${1#--bundle=}"
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            print_error "Unknown argument: $1"
            usage
            exit 2
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Profile manifest (scripts/lib/profile.sh)
# ---------------------------------------------------------------------------

_has_active_pack() {
    local needle="$1" p
    for p in ${ACTIVE_PACKS[@]+"${ACTIVE_PACKS[@]}"}; do
        [[ "$p" == "$needle" ]] && return 0
    done
    return 1
}

resolve_bundle() {
    load_tuidev_profile || true
    ACTIVE_PACKS=()

    local p
    if [[ "$BUNDLE" == "auto" ]]; then
        if [[ "$TUIDEV_PROFILE_FOUND" == true ]]; then
            while IFS= read -r p; do
                [[ -n "$p" ]] && ACTIVE_PACKS+=("$p")
            done < <(tuidev_active_packs)
            if [[ -n "${TUIDEV_BUNDLES:-}" ]]; then
                LABEL="$TUIDEV_BUNDLES"
            elif [[ ${#ACTIVE_PACKS[@]} -gt 0 ]]; then
                LABEL="custom"
            else
                LABEL="base"
            fi
        else
            LABEL="base"
        fi
    else
        if ! tuidev_is_valid_bundle "$BUNDLE"; then
            print_error "Invalid bundle: $BUNDLE (expected ${TUIDEV_VALID_BUNDLES[*]}|auto)"
            exit 2
        fi
        LABEL="$BUNDLE"
        while IFS= read -r p; do
            [[ -n "$p" ]] && ACTIVE_PACKS+=("$p")
        done < <(tuidev_bundle_packs "$BUNDLE")
    fi
}

# ---------------------------------------------------------------------------
# Required/optional probe helpers
# ---------------------------------------------------------------------------

# section TITLE — a section's header (not in --brief), and a fresh list of the
# Fix lines it printed.
FIX_SEEN=$'\n'
section() {
    [[ "${BRIEF:-false}" == true ]] || print_header "$1"
    FIX_SEEN=$'\n'
}

# print_fix CMD [NOTE...] — "Fix: CMD" under a failure, once a section: the
# first failure that needs CMD carries it (also in --brief). CMD is one
# command line that runs as printed; what explains it or offers another way
# goes in the NOTEs, each on a line of its own aligned under CMD. A CMD that
# starts with tuidev, where this shell can't run tuidev, comes after the line
# that makes it runnable (tuidev_reach_fix, once a run).
TUIDEV_REACH_SHOWN=false
print_fix() {
    local fix="$1" note
    shift
    [[ -n "$fix" ]] || return 0
    case "$FIX_SEEN" in *$'\n'"$fix"$'\n'*) return 0 ;; esac
    FIX_SEEN+="$fix"$'\n'
    if [[ "$fix" == "tuidev "* && "$TUIDEV_REACH_SHOWN" == false ]] && ! command -v tuidev >/dev/null 2>&1; then
        TUIDEV_REACH_SHOWN=true
        tuidev_reach_fix
    fi
    print_info "Fix: $fix"
    for note in "$@"; do print_info "     $note"; done
}

# sh_path PATH — PATH as a shell word: "$HOME/…" under the home directory
# (escaped for double quotes), else quoted as printf %q does.
sh_path() {
    local p="$1" rest
    if [[ "$p" == "$HOME"/* ]]; then
        rest="${p#"$HOME"/}"
        rest="${rest//\\/\\\\}"; rest="${rest//\"/\\\"}"; rest="${rest//\$/\\\$}"; rest="${rest//\`/\\\`}"
        # shellcheck disable=SC2016  # for the user's shell to expand
        printf '"$HOME/%s"\n' "$rest"
    else
        printf '%q\n' "$p"
    fi
}

# tuidev_reach_fix — tuidev is not on this shell's PATH: the Fix that makes
# it runnable. In ~/.local/bin, but that is not on PATH: the PATH line (a new
# terminal has it when tuidev's ~/.zshrc block adds it). Not there at all:
# this checkout's update.sh --configs, which installs it again.
tuidev_reach_fix() {
    local bin="$HOME/.local/bin" path_cmd
    path_cmd="$(tuidev_path_cmd "$bin")"
    if [[ -x "$bin/tuidev" ]]; then
        print_info "Fix: $path_cmd"
        if tuidev_zshrc_adds_local_bin; then
            print_info "     tuidev is in ~/.local/bin, which this shell's PATH lacks; a new terminal has it (tuidev's ~/.zshrc block adds it)"
        else
            print_info "     tuidev is in ~/.local/bin, which this shell's PATH lacks; add that line to your shell's startup file to keep it"
        fi
    else
        print_info "Fix: $(sh_path "$REPO_DIR/scripts/update.sh") --configs && $path_cmd"
        print_info "     it puts the tuidev command back in ~/.local/bin, and that directory on this shell's PATH"
    fi
}

# check_required NAME PROBE_CMD [FIX [NOTE...]]
#   Runs PROBE_CMD via `eval`. On success, counts a required pass.
#   On failure, counts a required fail and contributes to the non-zero exit;
#   a non-empty FIX is printed under it (print_fix: also in --brief).
check_required() {
    local name="$1"
    local probe="$2"
    local fix="${3:-}"
    shift 2; [[ $# -eq 0 ]] || shift
    if eval "$probe" >/dev/null 2>&1; then
        [[ "${BRIEF:-false}" == true ]] || print_success "$name"
        REQ_PASS=$((REQ_PASS + 1))
        return 0
    else
        print_error "$name (required)"
        print_fix "$fix" "$@"
        REQ_FAIL=$((REQ_FAIL + 1))
        return 1
    fi
}

# check_optional NAME PROBE_CMD [FIX [NOTE...]]
#   On failure, emits a warning (and its Fix under it when FIX is
#   non-empty) and never affects the exit code.
check_optional() {
    local name="$1"
    local probe="$2"
    local fix="${3:-}"
    shift 2; [[ $# -eq 0 ]] || shift
    if eval "$probe" >/dev/null 2>&1; then
        [[ "${BRIEF:-false}" == true ]] || print_success "$name"
        return 0
    else
        print_warning "$name (optional)"
        print_fix "$fix" "$@"
        OPT_WARN=$((OPT_WARN + 1))
        return 1
    fi
}

# check_na NAME WHY — a probe that does not apply on this machine: one info
# line (left out of --brief), counted apart, never a failure or a warning.
check_na() {
    [[ "${BRIEF:-false}" == true ]] || print_info "$1: not applicable here ($2)"
    NA_COUNT=$((NA_COUNT + 1))
}

# no_desktop_login — true on macOS when this account has no desktop session
# (an SSH-only login): launchd has no gui domain, so a GUI app can't be used
# and a LaunchAgent waits for the next login. Asked once a run. Inside a
# sandbox launchd answers otherwise, which is not "no login".
# no_gui_answer TEXT — is TEXT launchd's answer for a gui domain that is not
# there? "Could not find domain", or on newer macOS "125: Domain does not
# support specified action".
no_gui_answer() {
    [[ "$1" == *"Could not find domain"* || "$1" == *"Domain does not support specified action"* ]]
}
no_desktop_login() {
    if [[ -z "${HC_NOGUI:-}" ]]; then
        HC_NOGUI=false
        if [[ "$TUIDEV_OS" == Darwin ]] && command -v launchctl >/dev/null 2>&1 \
            && no_gui_answer "$(launchctl print "gui/$UID" 2>&1 >/dev/null)"; then
            HC_NOGUI=true
        fi
    fi
    [[ "$HC_NOGUI" == true ]]
}
NO_GUI_WHY="no desktop login for this account (SSH?)"

# check_gui FN NAME PROBE [FIX] — a GUI app: FN (check_required or check_optional)
# decides, except that with no desktop login a missing app does not apply.
check_gui() {
    if no_desktop_login && ! eval "$3" >/dev/null 2>&1; then
        check_na "$2" "$NO_GUI_WHY"
        return 0
    fi
    "$1" "$2" "$3" ${4:+"$4"}
}

# Convenience probe: command is on PATH. Invoked indirectly via
# check_required/check_optional which pass probe commands as strings.
# shellcheck disable=SC2329
have_cmd() {
    command -v "$1" >/dev/null 2>&1
}

# App bundle probe (macOS GUI apps). Returns non-zero on non-macOS.
# Invoked indirectly, like have_cmd.
# shellcheck disable=SC2317,SC2329
have_app() {
    [[ "$TUIDEV_OS" == "Darwin" ]] || return 1
    [[ -d "/Applications/$1.app" || -d "$HOME/Applications/$1.app" ]]
}

# ---------------------------------------------------------------------------
# Category: core
# ---------------------------------------------------------------------------

# A core tool is required unless this is Linux without Homebrew and the tool
# is one a distribution may not package (pkg.sh points apt users at its
# upstream installer instead).
core_tool_check_fn() {
    if is_linux && ! command_exists brew && [[ -n "$(pkg_manual_hint "$1")" ]]; then
        echo check_optional
    else
        echo check_required
    fi
}

check_runtime_base() {
    section "Base"

    if ! check_bin check_optional tuidev "tuidev on PATH"; then
        TUIDEV_REACH_SHOWN=true
        tuidev_reach_fix
    fi

    local brew_bin
    if [[ "$TUIDEV_OS" == "Darwin" ]] && ! have_cmd brew; then
        print_warning "Homebrew not on PATH"
        OPT_WARN=$((OPT_WARN + 1))
        for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew ""; do
            [[ -z "$brew_bin" || ! -x "$brew_bin" ]] || break
        done
        if [[ -n "$brew_bin" ]]; then
            print_fix "eval \"\$($brew_bin shellenv)\"" "add that line to your shell's startup file to keep it"
        else
            print_info "Homebrew is not installed: its installer is on https://brew.sh (tuidev doesn't run it for you)"
        fi
    fi

    check_na "core shell/CLI probes" "core pack not installed"
}

check_core() {
    section "Core (shell + CLI staples)"

    # Every hint the scripts print runs through it: first, so the Fix that
    # makes it runnable comes before the tuidev commands below.
    if ! check_bin check_optional tuidev "tuidev on PATH"; then
        TUIDEV_REACH_SHOWN=true
        tuidev_reach_fix
    fi

    local brew_bin
    if [[ "$TUIDEV_OS" == "Darwin" ]] && ! have_cmd brew; then
        print_warning "Homebrew not on PATH"
        OPT_WARN=$((OPT_WARN + 1))
        for brew_bin in /opt/homebrew/bin/brew /usr/local/bin/brew ""; do
            [[ -z "$brew_bin" || ! -x "$brew_bin" ]] || break
        done
        if [[ -n "$brew_bin" ]]; then
            if [[ -f "$HOME/.zshrc" ]] && grep -qxF "$(tuidev_block_begin tuidev-zshrc)" "$HOME/.zshrc"; then
                print_fix "eval \"\$($brew_bin shellenv)\"" "tuidev's ~/.zshrc block does this in every new terminal"
            else
                print_fix "eval \"\$($brew_bin shellenv)\"" "add that line to your shell's startup file to keep it"
            fi
        else
            print_info "Homebrew is not installed: its installer is on https://brew.sh (tuidev doesn't run it for you); then run: tuidev install --pack core"
        fi
    fi

    local formula bin
    while IFS= read -r formula; do
        bin="$(tuidev_formula_binary "$formula")"
        [[ -n "$bin" ]] || continue
        if [[ "$(core_tool_check_fn "$formula")" == check_optional ]]; then
            # Linux without Homebrew: tuidev install --pack core can't install it.
            check_optional "$bin on PATH" "have_cmd $bin" \
                || print_info "$bin: your distribution may not package it; its own install page: $(pkg_manual_hint "$formula")"
        else
            check_required "$bin on PATH" "have_cmd $bin" "tuidev install --pack core"
        fi
    done < <(pack_array core formulae)

    if have_cmd zsh; then
        check_compaudit
    else
        # tuidev installs no zsh (macOS ships it): the package manager's.
        check_required "zsh on PATH" "have_cmd zsh" \
            || print_info "tuidev installs no zsh: install it with your system's package manager, then run tuidev install again"
    fi

    # API tokens belong in the secret store, not in shell startup files
    # (docs/secrets.md). `secret scan` prints FILE:LINE: NAME, never a value.
    check_bin check_optional secret "secret on PATH" "tuidev install --pack core"
    if have_cmd secret; then
        local hits hit
        hits="$(secret scan 2>/dev/null)" || true
        if [[ -z "$hits" ]]; then
            [[ "$BRIEF" == true ]] || print_success "no token-looking exports in shell startup files"
        else
            print_warning "token-looking exports in shell startup files (move them: secret import --dry-run --remove FILE)"
            while IFS= read -r hit; do print_info "    $hit"; done <<< "$hits"
            OPT_WARN=$((OPT_WARN + 1))
        fi
    fi
}

# zsh's compaudit (scripts/lib/completions.sh): compinit leaves out each
# completion dir it reports. --fix takes group and other write off the ones
# that are yours (never sudo), then probes again; a failure names the command
# for the rest. Another user's dirs are theirs: a note, never a failure.
check_compaudit() {
    local fixed=false name="zsh completion directories pass compaudit"
    if [[ "$FIX" == true && -n "$(completions_audit)" ]]; then
        completions_plan
        if [[ -n "$COMPL_MINE_CMD" ]] && run_fix completions && [[ "$DRY_RUN" != true ]]; then
            fixed=true
        fi
    fi
    completions_plan
    if ! completions_pending; then
        REQ_PASS=$((REQ_PASS + 1))
        if (( ${#_COMPL_OTHER[@]} )); then
            [[ "$BRIEF" == true ]] || { print_success "$name, apart from another user's"; completions_notes; }
        else
            [[ "$BRIEF" == true ]] || print_success "$name"
        fi
        ! $fixed || print_info "open a new terminal to load the completions your shell skipped"
        return 0
    fi
    print_error "zsh completion directories fail compaudit, so your shell skips them and some tab completions are missing (required)"
    REQ_FAIL=$((REQ_FAIL + 1))
    if [[ -n "$COMPL_MINE_CMD" && -z "$COMPL_ROOT_CMD" && "$FIX" != true ]]; then
        print_fix "$REPLY" "or: tuidev check --fix"
    elif [[ -n "$COMPL_MINE_CMD" && "$FIX" != true ]]; then
        print_fix "$REPLY" "tuidev check --fix runs its chmod go-w part (never sudo)"
    else
        print_fix "$REPLY"
    fi
    completions_notes
    return 0
}

# ---------------------------------------------------------------------------
# Category: remote
# ---------------------------------------------------------------------------

check_remote() {
    local required="$1"   # "required" or "optional"
    section "Remote (Tailscale + mosh)"

    local fn="check_optional"
    [[ "$required" == "required" ]] && fn="check_required"

    # Tailscale: on macOS either the CLI or Tailscale.app counts (the CLI
    # symlink is created after Tailscale.app is launched once).
    if [[ "$TUIDEV_OS" == "Darwin" ]]; then
        "$fn" "Tailscale installed" "have_cmd tailscale || have_app Tailscale" "tuidev install --pack remote"
    else
        # tuidev does not install Tailscale on Linux (no third-party curl | sh);
        # the same pointer scripts/install/packs/remote.sh prints.
        "$fn" "tailscale on PATH" "have_cmd tailscale" \
            || print_info "Tailscale on Linux: install it with its official installer, https://tailscale.com/download/linux (tuidev doesn't run it for you)"
    fi
    "$fn" "mosh on PATH" "have_cmd mosh" "tuidev install --pack remote"
}

# ---------------------------------------------------------------------------
# Category: sandbox
# ---------------------------------------------------------------------------

check_sandbox() {
    local required="$1"
    section "Sandbox (Seatbelt)"

    if [[ "$TUIDEV_OS" != "Darwin" ]]; then
        [[ "${BRIEF:-false}" == true ]] || print_info "Seatbelt is macOS-only; skipping sandbox probes."
        return 0
    fi

    local fn="check_optional"
    [[ "$required" == "required" ]] && fn="check_required"

    # Is Seatbelt itself functional? Probe with an inline allow-default profile
    # — stable across macOS versions (the built-in `no-profile` name was
    # removed on recent releases). Seatbelt does not nest: run from inside a
    # sandbox (an agent's), sandbox_apply is refused, which says nothing about
    # Seatbelt itself, so that one answer is a skip. Any other failure counts.
    local out rc=0
    out="$(sandbox-exec -p '(version 1)(allow default)' /usr/bin/true 2>&1)" || rc=$?
    if [[ $rc -ne 0 && "$out" == *"sandbox_apply: Operation not permitted"* ]]; then
        [[ "${BRIEF:-false}" == true ]] || print_info "sandbox-exec works (inline smoke profile): skipped, already inside a sandbox (Seatbelt does not nest)"
    else
        "$fn" "sandbox-exec works (inline smoke profile)" "[[ $rc -eq 0 ]]"
    fi

    # Does the strict profile exist where the installer puts it?
    "$fn" "sandbox profile present ($TUIDEV_STATE_DIR/sandbox/strict.sb)" \
        "[[ -f \"$TUIDEV_STATE_DIR/sandbox/strict.sb\" ]]" "tuidev install --pack sandbox"

    # Is the `sbx` wrapper on PATH?
    check_bin "$fn" sbx "sbx wrapper on PATH" "tuidev install --pack sandbox"
}

# ---------------------------------------------------------------------------
# Category: ui (Ghostty)
# ---------------------------------------------------------------------------

check_ui() {
    local required="$1"
    section "UI (Ghostty)"

    if [[ "$TUIDEV_OS" != "Darwin" ]]; then
        [[ "$BRIEF" == true ]] || print_info "GUI apps are macOS-only; skipping UI probes."
        return 0
    fi

    local fn="check_optional"
    [[ "$required" == "required" ]] && fn="check_required"

    # Ghostty: either the app bundle or the ghostty binary counts. The app
    # is a core cask (core.sh CORE_CASKS); its config is the ui pack's.
    check_gui "$fn" "Ghostty installed" \
        "have_app Ghostty || have_cmd ghostty" "tuidev install --pack core"
    "$fn" "Ghostty config (~/.config/ghostty/config)" \
        "[[ -f \"$HOME/.config/ghostty/config\" ]]" "tuidev install --pack ui"
    check_ghostty_theme
}

# ---------------------------------------------------------------------------
# Category: shell: compinit more than once
# ---------------------------------------------------------------------------

# Each compinit call costs 20 to 100 ms on every new shell, and installers
# (oh-my-zsh, version managers, cloud SDKs) like to append their own after
# tuidev's. Counts the calls (a command word, not a comment or `autoload`) in
# ~/.zshrc and ~/.zshrc.local; the tuidev block counts once however many
# branches it has (it runs one). Warns only, with what to do; it never edits
# the file. With a ZDOTDIR (tuidev_zsh_dir: not an editor terminal's
# temporary one), its .zshrc is counted too, once when it is ~/.zshrc itself.
check_zshrc_compinit() {
    local f n total=0 begin end where="" tilde='~'
    local -a rcs
    begin="$(tuidev_block_begin tuidev-zshrc)"; end="$(tuidev_block_end tuidev-zshrc)"
    tuidev_zsh_dir
    rcs=("$HOME/.zshrc" "$HOME/.zshrc.local")
    [[ "$TUIDEV_ZSH_DIR" == "$HOME" || "$TUIDEV_ZSH_DIR/.zshrc" -ef "$HOME/.zshrc" ]] || rcs=("$TUIDEV_ZSH_DIR/.zshrc" "${rcs[@]}")
    for f in "${rcs[@]}"; do
        [[ -f "$f" ]] || continue
        n="$(LC_ALL=C awk -v b="$begin" -v e="$end" '
            $0 == b { inb = 1; if (!blk++) c++; next }
            $0 == e { inb = 0; next }
            inb { next }
            { s = $0; sub(/^[ \t]+/, "", s); if (s ~ /^#/) next; sub(/[ \t]#.*/, "", s) }
            s ~ /(^|[;&|({]|[ \t](then|else|do))[ \t]*compinit([ \t;)}]|$)/ { c++ }
            END { print c + 0 }' "$f")"
        [[ "$n" =~ ^[0-9]+$ && $n -gt 0 ]] || continue
        total=$((total + n)); where="${where:+$where, }${f/#"$HOME"/$tilde}: $n"
    done
    (( total > 1 )) || return 0
    print_header "Shell"
    print_warning "compinit runs $total times per new shell ($where): remove the ones an installer added after tuidev's, which already runs it once (each costs 20 to 100 ms; this check never edits the file)"
    OPT_WARN=$((OPT_WARN + 1))
}

# ---------------------------------------------------------------------------
# Category: shell: your own startup lines beside tuidev's block
# ---------------------------------------------------------------------------

# The list the installer printed before it wrote ~/.zshrc, again: what in
# your zsh startup files clashes with tuidev's block and which of the two
# wins (scripts/lib/shell_clash.sh: read with awk, never run, never edited).
# A line that keeps the block or your own file from loading is a warning;
# the rest are notes, left out of --brief. A second compinit is counted by
# check_zshrc_compinit below, not here.
check_shell_clashes() {
    local src="$REPO_DIR/configs/zsh/.zshrc"
    [[ -f "$src" ]] || return 0
    tuidev_shell_report check "$src" "$BRIEF"
    OPT_WARN=$((OPT_WARN + TUIDEV_SHELL_WARNS))
}

# ---------------------------------------------------------------------------
# Category: power (macOS): sleep disabled and nothing will restore it
# ---------------------------------------------------------------------------

# `agents awake lid` disables sleep (pmset disablesleep 1) for a while and a
# root guard turns it back on. macOS keeps the setting across a reboot, which
# kills the guard: then the Mac never sleeps, lid closed or not.
check_power() {
    if ! is_macos || ! have_cmd pmset; then return 0; fi
    section "Power (macOS)"
    if ! LC_ALL=C pmset -g 2>/dev/null | awk '$1 == "SleepDisabled" && $2 == 1 { f = 1 } END { exit !f }'; then
        [[ "$BRIEF" == true ]] || print_success "Sleep is enabled (a closed lid sleeps)"
        return 0
    fi
    if lid_guard_running; then
        [[ "$BRIEF" == true ]] || print_info "Sleep disabled by 'agents awake lid'; its guard turns it back on"
        return 0
    fi
    print_warning "${RED}Lid sleep is disabled and nothing will restore it${NC} (pmset disablesleep 1, no agents awake lid guard)"
    print_fix "sudo pmset -a disablesleep 0" "or: agents awake restore"
    OPT_WARN=$((OPT_WARN + 1))
}

# The guard `agents awake lid` recorded is still running: root's, and named
# agents-lid-guard.
lid_guard_running() {
    local pid
    read -r pid _ < "${AGENTS_RUN_DIR:-$TUIDEV_STATE_DIR/run}/lid" 2>/dev/null || return 1
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    LC_ALL=C ps -ww -o ruid=,args= -p "$pid" 2>/dev/null | awk 'NR == 1 && $1 == 0 { r = 1 } / agents-lid-guard / { g = 1 } END { exit !(r && g) }'
}

# ---------------------------------------------------------------------------
# Category: packs (optional, manifest-driven)
# ---------------------------------------------------------------------------

# The cooling pack's Fix, after its probe (cooling_check) failed: the daemon
# is root's and built at install. After an update that changed its source and
# could not ask for a password, the previous build keeps running; then a note
# says so.
check_cooling_daemon() {
    if pack_call cooling cooling_outdated >/dev/null 2>&1; then
        print_fix "tuidev install --pack cooling" "the fan daemon is older than this tuidev; rebuilding it asks for your password once"
    else
        print_fix "tuidev install --pack cooling"
    fi
}

check_packs() {
    section "Packs"

    local packs=() p
    for p in ${ACTIVE_PACKS[@]+"${ACTIVE_PACKS[@]}"}; do
        case "$p" in
            core|remote|sandbox|ui) continue ;;
            *) packs+=("$p") ;;
        esac
    done

    if [[ ${#packs[@]} -eq 0 ]]; then
        [[ "$BRIEF" == true ]] || print_info "No additional packs active."
        return 0
    fi

    # Each pack's own probe (<pack>_check in its file), else what it declares
    # (scripts/lib/packs.sh pack_check).
    local pack cooling_ok=true
    for pack in "${packs[@]}"; do
        case "$pack" in
            cooling) check_optional "pack: $pack" "pack_check $pack" || cooling_ok=false ;;
            *) check_optional "pack: $pack" "pack_check $pack" "tuidev install --pack $pack" ;;
        esac
    done

    case " ${packs[*]} " in
        *" cooling "*)
            if [[ "$TUIDEV_OS" == "Darwin" ]] && ! xcode-select -p >/dev/null 2>&1; then
                print_warning "Xcode Command Line Tools missing (needed to build the cooling fan daemon)"
                print_fix "xcode-select --install" "then: tuidev install --pack cooling"
                OPT_WARN=$((OPT_WARN + 1))
            fi
            $cooling_ok || check_cooling_daemon ;;
    esac

    # The monitoring pack: agents with its modules, and its SwiftBar plugin
    # (macOS), wherever the manifest put it.
    case " ${packs[*]} " in
        *" monitoring "*)
            check_optional "agents runs (its modules are in place)" agents_runs "tuidev install --pack monitoring"
            is_macos && check_optional "SwiftBar agents plugin" swiftbar_plugin_present "tuidev install --pack monitoring"
            is_macos && check_optional "terminal-notifier (a click on a notification jumps to its session)" "have_cmd terminal-notifier" "tuidev install --pack monitoring" ;;
    esac
    return 0
}

# check_ghostty_theme — a `theme = NAME` of yours in a Ghostty config tuidev
# manages does nothing: tuidev's blocks set background, foreground and the
# palette themselves, and in Ghostty a colour set in the config wins over the
# theme's, wherever the theme line stands. A note, not counted: nothing is
# broken, but the theme you chose is not the one you see.
check_ghostty_theme() {
    local conf="$HOME/.config/ghostty/config" theme tilde='~'
    [[ -f "$conf" ]] || return 0
    grep -qxF "$(tuidev_block_begin tuidev-ghostty)" "$conf" 2>/dev/null || return 0
    theme="$(awk '
        /^# >>> tuidev managed \(/ { own = 1; next }
        /^# <<< tuidev managed \(/ { own = 0; next }
        !own && /^[[:space:]]*theme[[:space:]]*=/ {
            v = $0; sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v); t = v
        }
        END { print t }' "$conf" 2>/dev/null)"
    [[ -n "$theme" ]] || return 0
    print_info "Ghostty: your theme = $theme in ${conf/#"$HOME"/$tilde} is not what you see: tuidev's block sets the colours itself, and Ghostty lets those win over a theme"
    print_info "         tuidev theme list shows the themes tuidev can apply (tuidev theme NAME)"
}

# Probe: agents finds and loads its modules (when not, `agents --help` names
# what is missing).
# shellcheck disable=SC2317,SC2329  # invoked through check_optional's eval
agents_runs() {
    have_cmd agents && agents --help >/dev/null
}

# Probe: the SwiftBar plugin the monitoring pack recorded is in place.
# shellcheck disable=SC2317,SC2329  # invoked through check_optional's eval
swiftbar_plugin_present() {
    local p
    while IFS= read -r p; do
        [[ -x "$p" ]] && return 0
    done < <(tuidev_manifest_values file | grep -E '/agents\.[0-9]+[smhd]\.sh$')
    return 1
}

# ---------------------------------------------------------------------------
# Category: runtime (what runs, not only what is installed)
# ---------------------------------------------------------------------------
#
# A probe sets P_STATUS (ok, warn, fail, skip, or none: nothing to say),
# P_DETAIL, P_FIX (the command for a person) and P_ACTION (the repair --fix
# runs, through run_fix; "" when there is none). runtime_row runs a probe,
# and with --fix repairs a failure that has an action and runs the probe
# again, then prints the row. Every probe is read-only: launchctl print,
# systemctl is-enabled/is-active, jq, cmp, diff, file tests.

TILDE='~'
RT_ACTIVE=" "        # the active packs, " a b "
RT_JOB_FILES=$'\n'   # the plists and units of the active packs' jobs
FIX_DONE=" "         # the repairs --fix already ran

# shellcheck disable=SC2329  # run through runtime_row
_p() { P_STATUS="$1" P_DETAIL="${2:-}" P_FIX="${3:-}" P_ACTION="${4:-}"; }

pack_active() { [[ "$RT_ACTIVE" == *" $1 "* ]]; }

# rt_active_init — RT_ACTIVE: the packs the install recorded (the profile
# file), never a forced --bundle: --fix repairs only what was chosen here.
# Empty without a recorded install. Once a run.
rt_active_init() {
    local p
    [[ -z "${RT_ACTIVE_SET:-}" ]] || return 0
    RT_ACTIVE=" " RT_ACTIVE_SET=1
    $TUIDEV_PROFILE_FOUND || return 0
    for p in $(tuidev_active_packs); do
        [[ "$RT_ACTIVE" == *" $p "* ]] || RT_ACTIVE+="$p "
    done
}

# runtime_has_missing NAME — ~/.local/bin/NAME is a file this install puts
# there and it is gone: Runtime reports that, with the repair, so the group's
# "NAME on PATH" row would be the same failure a second time.
runtime_has_missing() {
    $TUIDEV_PROFILE_FOUND || return 1
    [[ ! -e "$HOME/.local/bin/$1" ]] || return 1
    rt_active_init
    bin_source "$1"; [[ -f "$REPLY" ]] || return 1
    bin_owner "$1"
}

# check_bin FN NAME LABEL [FIX] — FN LABEL "have_cmd NAME" FIX, unless Runtime
# reports the missing file (runtime_has_missing): then one note (in --brief
# too: it stands where the failure used to) and false, nothing counted.
check_bin() {
    local fn="$1" name="$2" label="$3" fix="${4:-}"
    if ! have_cmd "$name" && runtime_has_missing "$name"; then
        print_info "$label: ~/.local/bin/$name is gone; Runtime below reports it, with the fix"
        return 1
    fi
    if [[ -n "$fix" ]]; then "$fn" "$label" "have_cmd $name" "$fix"; else "$fn" "$label" "have_cmd $name"; fi
}

runtime_row() {
    "$@"
    if [[ "$FIX" == true && ( "$P_STATUS" == fail || "$P_STATUS" == warn ) && -n "$P_ACTION" ]]; then
        if run_fix "$P_ACTION" && [[ "$DRY_RUN" != true ]]; then "$@"; fi
    fi
    report_row
}

report_row() {
    local fix="$P_FIX"
    [[ -z "$P_ACTION" || "$FIX" == true ]] || fix="${fix:+$fix; }tuidev check --fix does it"
    case "$P_STATUS" in
        ok)   [[ "$BRIEF" == true ]] || print_success "$P_DETAIL" ;;
        warn) print_warning "$P_DETAIL${fix:+ (fix: $fix)}"; OPT_WARN=$((OPT_WARN + 1)) ;;
        fail) print_error "$P_DETAIL${fix:+ (fix: $fix)}"; RUN_FAIL=$((RUN_FAIL + 1)) ;;
        skip) [[ "$BRIEF" == true ]] || print_info "$P_DETAIL" ;;
    esac
    return 0
}

# run_fix ACTION — one repair, once a run: pack:PACK:FN (the pack's own
# function, which writes its files through install_config and starts what it
# runs), cli and notify (~/.local/bin/tuidev and notify.sh, as every install
# writes them), prompt-sh (~/.local/bin/tuidev-sh, the prompt's shell link:
# tuidev_install_prompt_shell), configs (what tuidev update --configs does:
# fix_configs), systemd:UNIT (enable and start it), drop-gone and record-jobs
# (the manifest), completions (group and other write off zsh completion dirs
# of yours, never sudo; check_compaudit sets COMPL_MINE_CMD). Under --dry-run
# each prints what it would do.
run_fix() {
    local a="$1" rest
    [[ "$FIX_DONE" != *" $a "* ]] || return 0
    FIX_DONE+="$a "
    case "$a" in
        pack:*)    rest="${a#pack:}"
                   fix_quiet "the ${rest%%:*} pack's step for its $(fix_name "${rest#*:}") (${rest#*:})" \
                       pack_call "${rest%%:*}" "${rest#*:}" ;;
        cli)       fix_quiet "$TILDE/.local/bin/tuidev, from these files" fix_cli ;;
        notify)    fix_quiet "$TILDE/.local/bin/notify.sh, from these files" tuidev_install_notify "$REPO_DIR" ;;
        prompt-sh) fix_quiet "$TILDE/.local/bin/tuidev-sh, the prompt's shell link" tuidev_install_prompt_shell ;;
        configs)   fix_quiet "tuidev update --configs: these files' migrations and configs" fix_configs ;;
        systemd:*) print_step "--fix: start ${a#systemd:}"; run_cmd systemctl --user enable --now "${a#systemd:}" ;;
        drop-gone) print_step "--fix: drop the manifest records of files that are gone"; manifest_drop_gone ;;
        record-jobs) print_step "--fix: record tuidev's jobs in the manifest"; manifest_record_jobs ;;
        completions) fix_quiet "zsh completion dirs of yours: $COMPL_MINE_CMD" fix_completions_mine ;;
        *)         return 1 ;;
    esac
}

# fix_completions_mine — the completion dirs that are yours; root's keep
# their sudo Fix line, and leaving those is not a failed repair.
fix_completions_mine() {
    completions_repair --no-sudo && return 0
    [[ "$DRY_RUN" != true ]] || return 1
    (( ${#_COMPL_MINE[@]} == 0 ))
}

# fix_cli — ~/.local/bin/tuidev from these files. Not tuidev_install_cli:
# that also writes the installed version, which says the configs of this
# release were applied (an unfinished update is finished by that difference).
fix_cli() {
    install_config "$HOME/.local/bin/tuidev" "$REPO_DIR/bin/tuidev" --overwrite || return 1
    [[ "$DRY_RUN" == true ]] || chmod +x "$HOME/.local/bin/tuidev"
}

# fix_configs — what tuidev update --configs does, in a process of its own:
# these files' migrations, then their configs, the installed version last.
# This check's lock is handed to it and taken back. TUIDEV_FROM_CHECK=1
# keeps it to tuidev's own lines: a copy of them outside a block, in a
# file of yours, stays (update --configs offers to remove it).
# TUIDEV_CONFIGS_ONLY=1 keeps it to configs: the packs it re-runs install no
# package, download no release and run no sudo (pkg.sh, release.sh, brew.sh,
# the cooling, fnm and tmux packs); the version is still recorded.
fix_configs() {
    local rc=0 pending
    # A pending migration may install or download (it runs before the
    # configs, and a configs-only run can't skip it safely): left to update.
    # shellcheck source=lib/migrate.sh disable=SC1091
    pending="$( . "$SCRIPT_DIR/lib/migrate.sh" && tuidev_migrations_pending )" || pending=""
    if [[ -n "$pending" ]]; then
        print_warning "--fix: $(printf '%s\n' "$pending" | grep -c .) migration(s) to run first; run: tuidev update --configs"
        return 1
    fi
    tuidev_update_unlock
    TUIDEV_FROM_CHECK=1 TUIDEV_CONFIGS_ONLY=1 "${BASH:-bash}" "$REPO_DIR/scripts/update.sh" --configs --yes --no-check < /dev/null || rc=$?
    tuidev_update_lock >/dev/null 2>&1 \
        || print_warning "--fix: another tuidev update started meanwhile; the repairs after this one run without the lock"
    return "$rc"
}

# fix_quiet WHAT CMD... — run CMD, a step the installer runs (it writes
# through install_config): one line for it, and only its warnings after.
# Under --dry-run it says what it would run and runs nothing.
fix_quiet() {
    local what="$1" out line rc=0
    shift
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${YELLOW}[DRY RUN]${NC} $what"
        return 0
    fi
    print_step "--fix: $what"
    out="$("$@" 2>&1)" || rc=$?
    while IFS= read -r line; do
        case "$line" in *"⚠ "*|*"✗ "*) printf '    %s\n' "$line" ;; esac
    done <<< "$out"
    [[ $rc -eq 0 ]] || print_warning "    it ended with status $rc"
    return "$rc"
}

# What a pack function repairs, for the --fix line.
fix_name() {
    case "$1" in
        _monitoring_agents) echo "agents command and modules" ;;
        _monitoring_sampler) echo "sampler" ;;
        _monitoring_memguard) echo "memory guard" ;;
        _monitoring_linux_units) echo "sampler and memory guard units" ;;
        _core_install_secret) echo "secret command" ;;
        secret_install) echo "secret command" ;;
        sandbox_install) echo "sbx and Seatbelt profiles" ;;
        *) echo "$1" ;;
    esac
}

# --- Jobs: loaded in launchd, enabled and active in systemd -------------------

# launchd_state DOMAIN/LABEL — REPLY: loaded, unloaded, or "skip WHY". Inside
# an agent's Seatbelt sandbox launchd answers a loaded job with "Operation
# not permitted" (and one it does not have with "Could not find service").
# shellcheck disable=SC2329  # run through runtime_row
launchd_state() {
    local out rc=0
    if ! command -v launchctl >/dev/null 2>&1; then REPLY="skip launchctl is not here"; return 0; fi
    out="$(launchctl print "$1" 2>&1 >/dev/null)" || rc=$?
    if [[ $rc -eq 0 ]]; then REPLY=loaded
    elif [[ "$out" == *"Could not find service"* ]]; then REPLY=unloaded
    elif [[ "$out" == *"Operation not permitted"* ]]; then REPLY="skip launchd can't be asked from inside a sandbox"
    elif no_gui_answer "$out"; then REPLY="skip $NO_GUI_WHY: launchd loads it at your next login"
    else REPLY="skip launchctl print said: ${out%%$'\n'*}"
    fi
}

# systemd_ready — REPLY "" when a systemd user manager answers here, else why
# not (no systemctl; a container or a sandbox). Asked once a run.
# shellcheck disable=SC2329  # run through runtime_row
systemd_ready() {
    if [[ -z "${RT_SYSTEMD+x}" ]]; then
        RT_SYSTEMD=""
        if ! command -v systemctl >/dev/null 2>&1; then RT_SYSTEMD="systemctl is not here"
        elif ! systemctl --user show-environment >/dev/null 2>&1; then RT_SYSTEMD="no systemd user manager answers here (a container, or a sandbox)"
        fi
    fi
    REPLY="$RT_SYSTEMD"
    [[ -z "$REPLY" ]]
}

job_file() {
    case "$1" in
        launchd)        REPLY="$HOME/Library/LaunchAgents/$2.plist" ;;
        launchd-system) REPLY="/Library/LaunchDaemons/$2.plist" ;;
        *)              REPLY="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$2" ;;
    esac
}

# job_program FILE — REPLY: the program the job FILE (a plist or a unit)
# starts: the first of ProgramArguments or ExecStart (%h as $HOME), or the
# script when that is a shell; "" when it can't be told.
job_program() {
    local f="$1" a b
    REPLY=""
    [[ -r "$f" ]] || return 0
    case "$f" in
        *.plist) REPLY="$(awk '
                     /<key>ProgramArguments<\/key>/ { p = 1; next }
                     p && /<\/array>/ { exit }
                     p && /<string>/ { s = $0; sub(/.*<string>/, "", s); sub(/<\/string>.*/, "", s); a[++n] = s }
                     END { if (n) { x = a[1]; if (x ~ /\/(ba|z|da)?sh$/ && n > 1) x = a[2]; print x } }' "$f")" ;;
        *)       REPLY="$(awk '/^ExecStart=/ { sub(/^ExecStart=[-@+!:]*/, ""); print; exit }' "$f")"
                 read -r a b _ <<< "$REPLY"
                 case "${a##*/}" in bash|sh|zsh|dash) REPLY="$b" ;; *) REPLY="$a" ;; esac
                 REPLY="${REPLY//%h/$HOME}" ;;
    esac
    [[ "$REPLY" == /* ]] || REPLY=""
}

# job_program_gone NAME FILE ACTION — true, with a failure set, when the job
# FILE starts a program that is not there (the program's own repair when
# tuidev installs it, else ACTION).
# shellcheck disable=SC2329  # run through runtime_row
job_program_gone() {
    local prog act="$3"
    job_program "$2"; prog="$REPLY"
    [[ -n "$prog" && ! -e "$prog" ]] || return 1
    ! path_owner "$prog" || act="$REPLY"
    _p fail "$1 starts ${prog/#"$HOME"/$TILDE}, which is not there" "tuidev update --configs" "$act"
}

# probe_job PACK KIND NAME [FN] — one job a pack declares (pack_array PACK
# jobs). A fault is a failure: its file gone, or the program it starts gone.
# A job that is installed but not loaded, disabled or stopped is one you may
# have turned off (the units and docs/remote.md say how): a warning, with
# how to start it again; --fix starts it.
# shellcheck disable=SC2329  # run through runtime_row
probe_job() {
    local pack="$1" kind="$2" name="$3" fn="${4:-}" file shown act="" st unit
    job_file "$kind" "$name"; file="$REPLY"; shown="${file/#"$HOME"/$TILDE}"
    [[ -z "$fn" ]] || act="pack:$pack:$fn"
    case "$kind" in
        launchd|launchd-system)
            if [[ ! -f "$file" ]]; then
                # A LaunchDaemon that is not there is the pack's own check's to report.
                if [[ "$kind" == launchd ]]; then _p fail "$name: no LaunchAgent at $shown" "tuidev install --pack $pack" "$act"; else _p none; fi
                return 0
            fi
            ! job_program_gone "$name" "$file" "$act" || return 0
            if [[ "$kind" == launchd ]]; then launchd_state "gui/$UID/$name"; else launchd_state "system/$name"; fi
            case "$REPLY" in
                loaded)   _p ok "$name loaded (launchd)" ;;
                unloaded) if [[ "$kind" == launchd ]]; then
                              _p warn "$name is installed but not loaded (turned off?)" "launchctl bootstrap gui/$UID $shown" "$act"
                          else
                              _p warn "$name is installed but not loaded (turned off?)" "sudo launchctl bootstrap system $file"
                          fi ;;
                *)        _p skip "$name loaded: skipped: ${REPLY#skip }" ;;
            esac ;;
        systemd|systemd-enabled)
            if ! systemd_ready; then _p skip "$name enabled: skipped: $REPLY"; return 0; fi
            if [[ ! -f "$file" ]]; then _p fail "$name: no unit at $shown" "tuidev install --pack $pack" "$act"; return 0; fi
            unit="$file"; [[ "$name" != *.timer ]] || unit="${file%.timer}.service"
            ! job_program_gone "$name" "$unit" "$act" || return 0
            st="$(systemctl --user is-enabled "$name" 2>/dev/null)"
            if [[ "$st" != enabled ]]; then
                _p warn "$name is ${st:-not enabled} (turned off?)" "systemctl --user enable --now $name" "systemd:$name"
                return 0
            fi
            if [[ "$kind" == systemd ]]; then
                st="$(systemctl --user is-active "$name" 2>/dev/null)"
                if [[ "$st" != active ]]; then
                    _p warn "$name is enabled but ${st:-not active} (stopped?)" "systemctl --user enable --now $name" "systemd:$name"
                    return 0
                fi
                _p ok "$name enabled and active (systemd)"
            else
                _p ok "$name enabled (systemd)"
            fi ;;
        systemd-file)
            # The service half of a timer: there or not; nothing to ask systemd.
            if ! systemd_ready || [[ -f "$file" ]]; then _p none; return 0; fi
            _p fail "$name: no unit at $shown, so its timer starts nothing" "tuidev install --pack $pack" "$act" ;;
        *)  _p none ;;
    esac
}

# Each active pack's jobs for this platform, as "PACK KIND NAME [FN]" lines.
active_jobs() {
    local pack kind name fn
    for pack in $RT_ACTIVE; do
        while read -r kind name fn; do
            case "$kind" in
                launchd|launchd-system) [[ "$TUIDEV_OS" == Darwin ]] || continue ;;
                systemd|systemd-enabled|systemd-file) [[ "$TUIDEV_OS" == Linux ]] || continue ;;
                *) continue ;;
            esac
            printf '%s %s %s %s\n' "$pack" "$kind" "$name" "$fn"
        done < <(pack_array "$pack" jobs)
    done
}

check_jobs() {
    local pack kind name fn
    while read -r pack kind name fn; do
        [[ -n "$name" ]] || continue
        runtime_row probe_job "$pack" "$kind" "$name" "$fn"
    done <<< "$RT_JOBS"
}

# --- Versions: the installed commands against these files and PATH ----------

# bin_owner NAME — REPLY: the repair that installs NAME again; false when no
# active pack here installs it.
bin_owner() {
    case "$1" in
        tuidev)          REPLY=cli ;;
        notify.sh)       REPLY=notify ;;
        agents|mcp-lazy) pack_active monitoring || return 1; REPLY=pack:monitoring:_monitoring_agents ;;
        secret)          if pack_active secret; then REPLY=pack:secret:secret_install
                         elif pack_active core; then REPLY=pack:core:_core_install_secret
                         else return 1; fi ;;
        sbx)             [[ "$TUIDEV_OS" == Darwin ]] && pack_active sandbox || return 1
                         REPLY=pack:sandbox:sandbox_install ;;
        *)               return 1 ;;
    esac
}

# shellcheck disable=SC2329  # run through runtime_row
bin_source() {
    case "$1" in
        notify.sh) REPLY="$REPO_DIR/scripts/notify.sh" ;;
        *)         REPLY="$REPO_DIR/bin/$1" ;;
    esac
}

# probe_release — the configs applied here (the version the last install or
# update that ran to its end recorded) are these files' release. Not when
# the files moved without them (tuidev update --repo, a pull by hand, an
# update that stopped early): --fix applies them (configs).
# shellcheck disable=SC2329  # run through runtime_row
probe_release() {
    local files="" applied=""
    [[ -r "$REPO_DIR/VERSION" ]] && read -r files < "$REPO_DIR/VERSION"
    [[ -r "$TUIDEV_STATE_DIR/version" ]] && read -r applied < "$TUIDEV_STATE_DIR/version"
    if [[ -z "$files" ]]; then _p none
    elif [[ -z "$applied" ]]; then
        _p warn "tuidev $files: no installed version recorded ($TUIDEV_STATE_DIR/version)" "tuidev update --configs" configs
    elif [[ "$applied" != "$files" ]]; then
        _p warn "tuidev: the configs applied are $applied's, the files in $REPO_DIR are $files" "tuidev update --configs" configs
    else
        _p ok "tuidev $files: the configs applied are this release's"
    fi
}

# probe_bin_copy NAME — ~/.local/bin/NAME is the copy of these files (agents:
# its modules too). One the manifest records and that is gone is the
# manifest probe's to report.
# shellcheck disable=SC2329  # run through runtime_row
probe_bin_copy() {
    local name="$1" dest="$HOME/.local/bin/$1" src act n
    bin_source "$name"; src="$REPLY"
    [[ -f "$src" ]] || { _p none; return 0; }
    if ! bin_owner "$name"; then
        [[ -e "$dest" ]] || { _p none; return 0; }
        act=""
    else
        act="$REPLY"
    fi
    if [[ ! -e "$dest" ]]; then
        if tuidev_manifest_has file "$dest"; then _p none; else _p fail "$name: ~/.local/bin/$name is not installed" "tuidev update --configs" "$act"; fi
        return 0
    fi
    n=0
    cmp -s "$dest" "$src" || n=1
    if [[ "$name" == agents && -d "$REPO_DIR/lib/agents" && ! -d "$TUIDEV_LIB_DIR/agents" ]]; then
        n=$((n + 1))
    elif [[ "$name" == agents && -d "$REPO_DIR/lib/agents" ]]; then
        modules_differ; n=$((n + REPLY))
    fi
    if (( n == 0 )); then
        _p ok "$name: ~/.local/bin/$name is the one in these files"
    else
        _p warn "$name: ~/.local/bin/$name is not the one in $REPO_DIR ($n file(s) differ)" "tuidev update --configs" "$act"
    fi
}

# modules_differ — REPLY: how many of the files the monitoring pack installs
# from lib/agents (its own list, _monitoring_agents_files) differ from the
# installed ones or are missing there. Anything else in either tree (a
# .DS_Store in a clone, a module a release dropped) is not compared.
# shellcheck disable=SC2329  # run through runtime_row
modules_differ() {
    local rels a b
    REPLY=0
    rels="$(pack_call monitoring _monitoring_agents_files)" || return 0
    [[ -n "$rels" ]] || return 0
    a="$(cd "$REPO_DIR/lib/agents" && printf '%s\n' "$rels" | xargs cksum 2>/dev/null)"
    b="$(cd "$TUIDEV_LIB_DIR/agents" 2>/dev/null && printf '%s\n' "$rels" | xargs cksum 2>/dev/null)"
    REPLY="$(_B="$b" awk 'BEGIN { n = split(ENVIRON["_B"], l, "\n"); for (i = 1; i <= n; i++) have[l[i]] = 1 }
                          !($0 in have) { c++ } END { print c + 0 }' <<< "$a")"
}

# probe_bin_path NAME — PATH finds ~/.local/bin/NAME, not another copy first.
# shellcheck disable=SC2329  # run through runtime_row
probe_bin_path() {
    local name="$1" dest="$HOME/.local/bin/$1" first
    [[ -e "$dest" ]] || { _p none; return 0; }
    first="$(command -v "$name" 2>/dev/null)" || first=""
    if [[ -z "$first" ]]; then
        _p warn "$name: ~/.local/bin is not on PATH, so $name is not found" "put ~/.local/bin on PATH (the tuidev-zshrc block does)"
    elif [[ "$first" -ef "$dest" ]]; then
        _p none
    else
        _p warn "$name: PATH finds $first before ~/.local/bin/$name" "remove $first, or put ~/.local/bin earlier in PATH"
    fi
}

check_versions() {
    local name
    runtime_row probe_release
    for name in tuidev agents sbx secret mcp-lazy notify.sh; do
        runtime_row probe_bin_copy "$name"
    done
    for name in tuidev agents sbx secret; do
        runtime_row probe_bin_path "$name"
    done
}

# --- The prompt: Starship's version, the pin marks' shell, a mark drawn ------

# Starship 1.14 is the first with all that tuidev's starship.toml uses
# (custom modules' require_repo; negated detect_files and unsafe_no_escape
# are older).
TUIDEV_STARSHIP_MIN=1.14.0

# prompt_ours — Starship is installed and ~/.config/starship.toml has
# tuidev's block.
prompt_ours() {
    command -v starship >/dev/null 2>&1 || return 1
    grep -qF "$(tuidev_block_begin tuidev-starship)" "$HOME/.config/starship.toml" 2>/dev/null
}

# probe_starship_version — Starship is at least TUIDEV_STARSHIP_MIN.
# shellcheck disable=SC2329  # run through runtime_row
probe_starship_version() {
    local v
    _p none
    prompt_ours || return 0
    v="$(starship --version 2>/dev/null </dev/null | head -n 1)"; v="${v#starship }"; v="${v%%[!0-9.]*}"
    version_valid "$v" || return 0
    if version_newer "$TUIDEV_STARSHIP_MIN" "$v"; then
        _p warn "prompt: starship $v is older than $TUIDEV_STARSHIP_MIN, which tuidev's prompt config is written for: Starship warns about it, and the pin marks for subfolders run outside git repos too" \
            "update starship (brew upgrade starship, or https://starship.rs/guide/)"
    else
        _p ok "prompt: starship $v runs tuidev's prompt config"
    fi
}

# probe_prompt_shell — ~/.local/bin/tuidev-sh is tuidev's link to the shell it
# would pick now (tuidev_prompt_shell_target), and PATH finds it. Without it
# the marks still show: Starship falls back to sh.
# shellcheck disable=SC2329  # run through runtime_row
probe_prompt_shell() {
    local dest="$HOME/.local/bin/tuidev-sh" cur first slow="Starship's fallback sh runs the pin marks"
    _p none
    prompt_ours || return 0
    tuidev_prompt_shell_target
    if [[ -z "$REPLY" && ! -e "$dest" && ! -L "$dest" ]]; then
        _p ok "prompt: the pin marks run in Starship's fallback sh (no shell here runs as tuidev-sh: busybox's takes its job from its name)"
    elif [[ -z "$REPLY" ]] && tuidev_prompt_shell_ours "$dest"; then
        _p warn "prompt: ~/.local/bin/tuidev-sh is $(readlink "$dest"), which can't run under that name here" "tuidev update --configs" prompt-sh
    elif [[ -e "$dest" || -L "$dest" ]] && ! tuidev_prompt_shell_ours "$dest"; then
        _p warn "prompt: ~/.local/bin/tuidev-sh is not tuidev's link, and the pin marks run in it" "remove it, then: tuidev update --configs"
    elif [[ ! -L "$dest" ]]; then
        _p warn "prompt: no ~/.local/bin/tuidev-sh, so $slow" "tuidev update --configs" prompt-sh
    elif cur="$(readlink "$dest")"; [[ ! -x "$cur" ]]; then
        _p warn "prompt: ~/.local/bin/tuidev-sh points at $cur, which is not there, so $slow" "tuidev update --configs" prompt-sh
    elif [[ "$cur" != "$REPLY" ]]; then
        _p warn "prompt: ~/.local/bin/tuidev-sh is $cur, and $REPLY is the one to use here" "tuidev update --configs" prompt-sh
    elif first="$(command -v tuidev-sh 2>/dev/null)" && [[ "$first" -ef "$dest" ]]; then
        _p ok "prompt: the pin marks run in $cur"
    elif [[ -n "$first" ]]; then
        _p warn "prompt: PATH finds $first before ~/.local/bin/tuidev-sh, and the pin marks run in it" "remove $first, or put ~/.local/bin earlier in PATH"
    else
        _p warn "prompt: ~/.local/bin is not on PATH, so $slow" "put ~/.local/bin on PATH (the tuidev-zshrc block does)"
    fi
}

# probe_prompt_marks — Starship draws Node's pin mark (green, nf-oct-pin) in
# a scratch Node project with an .nvmrc, whatever TUIDEV_PIN says here.
# shellcheck disable=SC2329  # run through runtime_row
probe_prompt_marks() {
    local d out pin=$'\033[32m\xef\x90\xb5'
    _p none
    prompt_ours || return 0
    d="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-check.XXXXXX")" || return 0
    printf '{}\n' > "$d/package.json"; printf '22\n' > "$d/.nvmrc"
    out="$(cd "$d" && TUIDEV_PIN=both TUIDEV_PIN_LANGS=node STARSHIP_CONFIG="$HOME/.config/starship.toml" \
        STARSHIP_CACHE="$d/.cache" starship module custom.pin_node 2>/dev/null </dev/null)" || out=""
    rm -rf "$d"
    if [[ "$out" == *"$pin"* ]]; then
        _p ok "prompt: the pin marks draw (Node's, in a scratch project with an .nvmrc)"
    else
        _p warn "prompt: Starship draws no pin mark in a scratch Node project with an .nvmrc (your starship.toml's tuidev block may be an old one)" \
            "tuidev update --configs" configs
    fi
}

check_prompt() {
    runtime_row probe_starship_version
    runtime_row probe_prompt_shell
    runtime_row probe_prompt_marks
}

# --- Hooks that start a program that is not there ----------------------------

# hook_word S — REPLY: S's first shell word (its quotes removed), REST: what
# follows it.
hook_word() {
    local s="$1"
    case "$s" in
        \"*) s="${s#\"}"; REPLY="${s%%\"*}"; REST="${s#*\"}" ;;
        \'*) s="${s#\'}"; REPLY="${s%%\'*}"; REST="${s#*\'}" ;;
        *)   REPLY="${s%%[[:space:]\;\&\|\<\>\(\)]*}"; REST="${s#"$REPLY"}" ;;
    esac
}

# hook_program COMMAND — REPLY: the file COMMAND starts, when its first word
# is a path (absolute, ~ or $HOME), or an interpreter's script that is one;
# HOOK_MODE: exec (it must be executable) or read (an interpreter reads it).
# "" for anything else: a shell construct, a command found on PATH.
hook_program() {
    local c="$1"
    HOOK_MODE="exec"
    c="${c#"${c%%[![:space:]]*}"}"
    hook_word "$c"
    case "${REPLY##*/}" in
        bash|sh|zsh|dash|python|python3|node|perl|ruby)
            c="${REST#"${REST%%[![:space:]]*}"}"
            hook_word "$c"
            [[ "$REPLY" != -* ]] || REPLY=""
            HOOK_MODE="read" ;;
    esac
    case "$REPLY" in
        "$TILDE/"*)     REPLY="$HOME/${REPLY#"$TILDE/"}" ;;
        \$HOME/*)       REPLY="$HOME/${REPLY#\$HOME/}" ;;
        \$\{HOME\}/*)   REPLY="$HOME/${REPLY#\$\{HOME\}/}" ;;
    esac
    # An escaped space (My\ App) ends the word at a backslash: can't tell.
    [[ "$REPLY" == /* && "$REPLY" != *\\ ]] || REPLY=""
}

# tuidev_owned PATH — tuidev installed PATH: one of its commands, or a file
# the manifest records.
# shellcheck disable=SC2329  # run through runtime_row
tuidev_owned() {
    case "$1" in
        "$HOME/.local/bin/agents"|"$HOME/.local/bin/tuidev"|"$HOME/.local/bin/sbx"|"$HOME/.local/bin/secret"|\
        "$HOME/.local/bin/notify.sh"|"$HOME/.local/bin/mcp-lazy") return 0 ;;
    esac
    tuidev_manifest_has file "$1"
}

# probe_hook FILE WHAT PATH MODE — one hook's program is there.
# shellcheck disable=SC2329  # run through runtime_row
probe_hook() {
    local file="${1/#"$HOME"/$TILDE}" what="$2" path="$3" mode="$4" shown="${3/#"$HOME"/$TILDE}" why
    if [[ "$mode" == exec ]]; then
        [[ -f "$path" && -x "$path" ]] && { _p none; return 0; }
        if [[ -e "$path" ]]; then why="is not executable"; else why="is not there"; fi
    else
        [[ -f "$path" && -r "$path" ]] && { _p none; return 0; }
        why="is not there"
    fi
    if tuidev_owned "$path"; then
        if bin_owner "${path##*/}" && [[ "$path" == "$HOME/.local/bin/"* ]]; then
            _p fail "$file: the $what hook runs $shown, which $why" "tuidev update --configs" "$REPLY"
        else
            _p fail "$file: the $what hook runs $shown, which $why" "tuidev update --configs"
        fi
    else
        _p warn "$file: the $what hook runs $shown, which $why (not tuidev's: fix or remove it in $file yourself; tuidev never edits it)"
    fi
}

# hook_commands FILE — "WHAT<TAB>COMMAND" for each hook command (and the
# status line) in a Claude Code settings.json or a Codex hooks.json.
hook_commands() {
    jq -r '[((.hooks // {}) | objects | to_entries[] | .key as $e | .value | arrays | .[] | objects
              | (.hooks // []) | arrays | .[] | objects | .command? | strings | [$e, .]),
            (.statusLine? | objects | .command? | strings | ["statusLine", .])] | .[] | @tsv' "$1"
}

check_hook_file() {
    local file="$1" shown="${1/#"$HOME"/$TILDE}" list what cmd n=0 bad=0
    [[ -e "$file" ]] || return 0
    if [[ ! -r "$file" ]]; then print_info "$shown hooks: skipped: it can't be read here"; return 0; fi
    if ! list="$(hook_commands "$file" 2>/dev/null)"; then
        print_warning "$shown is not valid JSON (jq . $shown says where)"
        OPT_WARN=$((OPT_WARN + 1))
        return 0
    fi
    while IFS=$'\t' read -r what cmd; do
        [[ -n "$what" ]] || continue
        hook_program "$cmd"
        [[ -n "$REPLY" ]] || continue
        n=$((n + 1))
        runtime_row probe_hook "$file" "$what" "$REPLY" "$HOOK_MODE"
        [[ "$P_STATUS" == none ]] || bad=$((bad + 1))
    done <<< "$list"
    (( bad > 0 )) || print_success "$shown: every program its hooks start by path is there ($n)"
}

# Codex's notify program (config.toml, the top-level `notify = [...]`): its
# first word, when that is a path.
check_codex_notify() {
    local file="${CODEX_HOME:-$HOME/.codex}/config.toml" first
    [[ -r "$file" ]] || return 0
    first="$(awk '/^[ \t]*\[/ { exit } /^[ \t]*notify[ \t]*=[ \t]*\[/ { if (match($0, /"[^"]*"/)) print substr($0, RSTART + 1, RLENGTH - 2); exit }' "$file")"
    [[ -n "$first" ]] || return 0
    hook_program "\"$first\""
    HOOK_MODE="exec"
    [[ -n "$REPLY" ]] || return 0
    runtime_row probe_hook "$file" notify "$REPLY" exec
    [[ "$P_STATUS" != none ]] || print_success "${file/#"$HOME"/$TILDE}: its notify program is there"
}

check_hooks() {
    if ! command -v jq >/dev/null 2>&1; then
        print_info "hooks: skipped: jq is not installed"
        return 0
    fi
    check_hook_file "$HOME/.claude/settings.json"
    check_hook_file "${CODEX_HOME:-$HOME/.codex}/hooks.json"
    check_codex_notify
}

# --- Notifications: a terminal-notifier that is installed and fails -----------

# notifier_there — terminal-notifier is installed, found as notify.sh finds
# it: TUIDEV_TERMINAL_NOTIFIER when set (empty: none), else Homebrew's, else
# PATH's.
# shellcheck disable=SC2329  # run through runtime_row
notifier_there() {
    local d
    if [[ -n "${TUIDEV_TERMINAL_NOTIFIER+set}" ]]; then [[ -x "$TUIDEV_TERMINAL_NOTIFIER" ]]; return; fi
    for d in /opt/homebrew/bin /usr/local/bin; do
        [[ ! -x "$d/terminal-notifier" ]] || return 0
    done
    command -v terminal-notifier >/dev/null 2>&1
}

# probe_notifier — macOS: notify.sh recorded, within the last 7 days, that
# terminal-notifier failed when it was called ($TUIDEV_STATE_DIR/run/
# notifier.fail: epoch, exit status, the first line of its stderr and of
# its stdout; a banner it posts since removes the file). A warning with
# what it said: every banner is then osascript's (Script Editor's, a click
# goes nowhere). Only the record is read: no banner is posted to find out.
# A missing terminal-notifier is the monitoring pack's line (check_packs),
# not this one.
# shellcheck disable=SC2329  # run through runtime_row
probe_notifier() {
    local f="$TUIDEV_STATE_DIR/run/notifier.fail" ts="" rc="" err="" out="" now age said
    local then="so a notification is osascript's banner, which a click can't take to the session"
    _p none
    [[ "$TUIDEV_OS" == Darwin && -r "$f" ]] && notifier_there || return 0
    IFS=$'\t' read -r ts rc err out _ < "$f" || true
    now="$(date +%s)"
    [[ "$ts" =~ ^[0-9]{1,12}$ && "$rc" =~ ^[0-9]{1,3}$ && "$now" =~ ^[0-9]+$ ]] || return 0
    age=$(( now - 10#$ts ))
    (( age >= 0 && age <= 7 * 86400 )) || return 0
    if (( age < 3600 )); then age="$(( age / 60 )) min ago"
    elif (( age < 86400 )); then age="$(( age / 3600 )) h ago"
    else age="$(( age / 86400 )) d ago"
    fi
    # The file is notify.sh's, but it is printed: plain text of a bounded length.
    err="${err//[[:cntrl:]]/ }"; err="${err:0:160}"; out="${out//[[:cntrl:]]/ }"; out="${out:0:160}"
    [[ -n "${err// /}" && "$err" != - ]] || err=""
    [[ -n "${out// /}" && "$out" != - ]] || out=""
    said="$err${err:+${out:+; }}$out"
    if [[ "$said" == *"otifications are turned off"* ]]; then
        _p warn "terminal-notifier can't post banners: macOS has its notifications turned off (exit $rc, $age), $then" \
            "System Settings > Notifications > terminal-notifier > Allow notifications; if it is not listed there: brew reinstall terminal-notifier, then let one banner fire so macOS asks"
    else
        _p warn "terminal-notifier failed when notify.sh last called it (exit $rc, $age${said:+: $said}), $then" \
            "allow notifications for terminal-notifier in System Settings > Notifications, or brew reinstall terminal-notifier"
    fi
}

check_notifier() {
    runtime_row probe_notifier
}

# --- The manifest against the disk ----------------------------------------

# manifest_paths — "KIND<TAB>VALUE<TAB>PATH" for each record that names a
# path (file, dir, tool; a block's file).
manifest_paths() {
    awk '
        index($0, "#") == 1 { next }
        { k = $1; v = substr($0, length(k) + 2); p = v }
        k == "block" { p = substr(v, index(v, " ") + 1) }
        k == "file" || k == "dir" || k == "tool" || k == "block" { print k "\t" v "\t" p }
    ' "$TUIDEV_MANIFEST_FILE"
}

# path_owner PATH — REPLY: the repair that puts PATH back, for what an active
# pack installs and keeps (agents and its modules, tuidev's commands, the
# Seatbelt profiles); false for anything else.
path_owner() {
    case "$1" in
        "$HOME/.local/bin/agents"|"$HOME/.local/bin/mcp-lazy"|"$TUIDEV_LIB_DIR/agents/"*) bin_owner agents ;;
        "$HOME/.local/bin/tuidev"|"$HOME/.local/bin/notify.sh"|"$HOME/.local/bin/secret"|"$HOME/.local/bin/sbx")
            bin_owner "${1##*/}" ;;
        "$TUIDEV_STATE_DIR/sandbox/"*.sb) bin_owner sbx ;;
        "$HOME/.local/bin/tuidev-sh") REPLY=prompt-sh ;;
        *) return 1 ;;
    esac
}

# The records whose path is gone, as "ACTION<TAB>KIND<TAB>VALUE<TAB>PATH":
# ACTION the repair that puts it back, "-" for none (the record is dropped).
# The jobs of active packs are the job probe's.
manifest_gone() {
    local kind value path act
    while IFS=$'\t' read -r kind value path; do
        [[ -n "$path" && ! -e "$path" && ! -L "$path" ]] || continue
        [[ "$RT_JOB_FILES" != *$'\n'"$path"$'\n'* ]] || continue
        # The prompt's shell link is the prompt row's, where that row runs.
        [[ "$path" != "$HOME/.local/bin/tuidev-sh" ]] || ! prompt_ours || continue
        if path_owner "$path"; then act="$REPLY"; else act=-; fi
        printf '%s\t%s\t%s\t%s\n' "$act" "$kind" "$value" "$path"
    done < <(manifest_paths)
}

# A list, three at most and a count.
# shellcheck disable=SC2329  # run through runtime_row
some() {
    local n=0 out="" line
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        n=$((n + 1))
        (( n > 3 )) || out+="${out:+, }${line/#"$HOME"/$TILDE}"
    done <<< "$1"
    (( n <= 3 )) || out+=" and $((n - 3)) more"
    REPLY="$out"
}

# probe_restore ACTION — the files the manifest records that ACTION puts back.
# shellcheck disable=SC2329  # run through runtime_row
probe_restore() {
    local paths
    paths="$(manifest_gone | awk -F '\t' -v a="$1" '$1 == a { print $4 }')"
    if [[ -z "$paths" ]]; then _p none; return 0; fi
    some "$paths"
    _p fail "gone, though tuidev installed them: $REPLY" "tuidev update --configs" "$1"
}

# shellcheck disable=SC2329  # run through runtime_row
probe_gone() {
    local paths
    paths="$(manifest_gone | awk -F '\t' '$1 == "-" { print $4 }')"
    if [[ -z "$paths" ]]; then _p none; return 0; fi
    some "$paths"
    _p warn "the manifest records files that are gone: $REPLY (uninstall skips them; nothing else depends on them)" "" drop-gone
}

manifest_drop_gone() {
    local act kind value path
    while IFS=$'\t' read -r act kind value path; do
        [[ "$act" == - ]] || continue
        run_cmd tuidev_manifest_drop "$kind" "$value"
    done < <(manifest_gone)
}

# The jobs any pack declares, by file (pack_array of every pack: --fix only).
all_job_files() {
    local pack kind name fn
    for pack in "${TUIDEV_VALID_PACKS[@]}"; do
        while read -r kind name fn; do
            [[ -n "$name" ]] || continue
            job_file "$kind" "$name"; printf '%s\n' "$REPLY"
        done < <(pack_array "$pack" jobs)
    done
}

# The LaunchAgents and user units on disk that are jobs some pack ships
# (all_job_files: read only when one of those names is unrecorded) and that
# the manifest lacks. A file of yours that only shares the prefix is not
# tuidev's business, and is never named.
unrecorded_jobs() {
    local f dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user" cand="" known
    for f in "$HOME"/Library/LaunchAgents/dev.tuidev.*.plist "$dir"/tuidev-*.service "$dir"/tuidev-*.timer; do
        [[ -f "$f" ]] || continue
        tuidev_manifest_has file "$f" || cand+="$f"$'\n'
    done
    [[ -n "$cand" ]] || return 0
    known=$'\n'"$(all_job_files)"$'\n'
    while IFS= read -r f; do
        [[ -z "$f" || "$known" != *$'\n'"$f"$'\n'* ]] || printf '%s\n' "$f"
    done <<< "$cand"
}

# shellcheck disable=SC2329  # run through runtime_row
probe_unrecorded() {
    local files
    files="$(unrecorded_jobs)"
    if [[ -z "$files" ]]; then _p none; return 0; fi
    some "$files"
    _p warn "not in the manifest, so tuidev uninstall would leave them: $REPLY" "" record-jobs
}

manifest_record_jobs() {
    local f
    while IFS= read -r f; do
        [[ -z "$f" ]] || run_cmd tuidev_manifest_record file "$f"
    done <<< "$(unrecorded_jobs)"
}

check_manifest() {
    local act
    if ! tuidev_manifest_present; then
        [[ "$BRIEF" == true ]] || print_info "manifest: skipped: there is none ($TUIDEV_MANIFEST_FILE)"
        return 0
    fi
    for act in $(manifest_gone | awk -F '\t' '$1 != "-" { print $1 }' | sort -u); do
        runtime_row probe_restore "$act"
    done
    runtime_row probe_gone
    runtime_row probe_unrecorded
}

# --- agents doctor: the sampler, the memory guard (monitoring pack) ---------

# `agents doctor --tsv` does these probes (one implementation, in
# lib/agents/doctor.sh); its rows are counted here like the others.
check_doctor() {
    local a args=(doctor --tsv) out rc=0 status name detail fix
    pack_active monitoring || return 0
    # The agents you run: PATH's (a copy found before ~/.local/bin is
    # probe_bin_path's to report), else the installed one.
    a="$(command -v agents 2>/dev/null)" || a=""
    [[ -n "$a" || ! -x "$HOME/.local/bin/agents" ]] || a="$HOME/.local/bin/agents"
    if [[ -z "$a" ]]; then print_info "agents doctor: skipped: agents is not installed"; return 0; fi
    if [[ "$FIX" == true ]]; then args+=(--fix); [[ "$DRY_RUN" != true ]] || args+=(-n); fi
    out="$("$a" "${args[@]}" 2>/dev/null)" || rc=$?
    if [[ $rc -eq 2 && "$out" != *$'\t'* ]]; then
        print_info "agents doctor: skipped: this agents has no doctor (tuidev update --configs brings it)"
        return 0
    elif [[ -z "$out" ]]; then
        print_warning "agents doctor gave no answer (exit $rc; agents --help says why)"
        OPT_WARN=$((OPT_WARN + 1))
        return 0
    fi
    # A row whose repair is tuidev update --configs (a menu plugin from the
    # release before, say): --fix runs that (configs), then asks again.
    if [[ "$FIX" == true ]] && awk -F '\t' '($1 == "warn" || $1 == "fail") && $4 == "tuidev update --configs" { f = 1 } END { exit !f }' <<< "$out" \
        && run_fix configs && [[ "$DRY_RUN" != true ]]; then
        rc=0; out="$("$a" "${args[@]}" 2>/dev/null)" || rc=$?
    fi
    while IFS=$'\t' read -r status name detail fix; do
        # The sampler and the guard are LaunchAgents: with no desktop login
        # they wait for the next one, which is not a failure.
        if [[ "$status" == fail && ( "$name" == sampler || "$name" == "memory guard" ) ]] && no_desktop_login; then
            status=skip detail="$NO_GUI_WHY: launchd starts it at your next login"
        fi
        case "$status" in
            ok)     [[ "$BRIEF" == true ]] || print_success "$name: $detail" ;;
            warn)   print_warning "$name: $detail${fix:+ (fix: $fix)}"; OPT_WARN=$((OPT_WARN + 1)) ;;
            fail)   [[ "$FIX" == true || -z "$fix" ]] || fix="$fix; tuidev check --fix does it"
                    print_error "$name: $detail${fix:+ (fix: $fix)}"; RUN_FAIL=$((RUN_FAIL + 1)) ;;
            skip)   [[ "$BRIEF" == true ]] || print_info "$name: skipped: $detail" ;;
            did)    print_step "--fix: $detail ($name)" ;;
            would)  echo -e "${YELLOW}[DRY RUN]${NC} $detail ($name)" ;;
            failed) print_warning "--fix: $detail failed ($name)" ;;
        esac
    done <<< "$out"
}

check_runtime() {
    local p kind name
    [[ "$BRIEF" == true ]] || print_header "Runtime (what runs now)"
    # What runs is an install's: with none recorded there is nothing to compare.
    if ! $TUIDEV_PROFILE_FOUND; then
        [[ "$BRIEF" == true ]] || print_info "runtime: skipped: no install is recorded here ($TUIDEV_PROFILE_FILE_DEFAULT)"
        return 0
    fi
    rt_active_init
    RT_JOBS="$(active_jobs)"
    RT_JOB_FILES=$'\n'
    while read -r _ kind name _; do
        [[ -n "$name" ]] || continue
        job_file "$kind" "$name"; RT_JOB_FILES+="$REPLY"$'\n'
    done <<< "$RT_JOBS"
    check_jobs
    check_versions
    if pack_active core; then
        check_prompt
    else
        check_na "prompt/starship/tuidev-sh probes" "core pack not installed"
    fi
    check_hooks
    check_notifier
    check_manifest
    check_doctor
}

# --fix takes the install's lock (one install, update or repair at a time)
# and records what the packs' functions write, as an install does.
fix_begin() {
    [[ "$FIX" == true && "$DRY_RUN" != true ]] || return 0
    tuidev_update_lock || exit 1
    trap tuidev_update_unlock EXIT
    tuidev_manifest_enable
}

# ---------------------------------------------------------------------------
# Orchestration
# ---------------------------------------------------------------------------

show_banner() {
    [[ "$BRIEF" == true ]] && return 0
    print_header "Health check — $LABEL"
    print_info "Platform: $(uname -s) $(uname -r)"
    if $TUIDEV_PROFILE_FOUND; then
        print_info "Manifest: $TUIDEV_PROFILE_FILE_DEFAULT"
        [[ -n "$TUIDEV_PROFILE_INSTALLED_AT" ]] && print_info "Installed at: $TUIDEV_PROFILE_INSTALLED_AT"
        [[ -n "$TUIDEV_PROFILE_REPO" ]]         && print_info "Repo: $TUIDEV_PROFILE_REPO"
    else
        print_info "Manifest: (not found; checking base runtime)"
    fi
    if [[ -f "$TUIDEV_ENV_FILE_DEFAULT" ]]; then
        print_info "Env file: $TUIDEV_ENV_FILE_DEFAULT"
    fi
}

run_checks() {
    if _has_active_pack core; then
        check_core
    else
        check_runtime_base
    fi

    if _has_active_pack remote; then
        check_remote required
    else
        check_na "remote" "not part of this install: tuidev install --pack remote adds it"
    fi

    if _has_active_pack sandbox; then
        check_sandbox required
    elif [[ "$TUIDEV_OS" == "Darwin" ]]; then
        check_na "sandbox" "not part of this install: tuidev install --pack sandbox adds it"
    else
        check_na "sandbox" "macOS only"
    fi

    if _has_active_pack ui; then
        check_ui required
    elif [[ "$TUIDEV_OS" == "Darwin" ]]; then
        check_na "ui" "not part of this install: tuidev install --pack ui adds it"
    else
        check_na "ui" "macOS only"
    fi

    check_packs

    if _has_active_pack core; then
        check_shell_clashes
        check_zshrc_compinit
    else
        check_na "shell startup clash/compinit probes" "core pack not installed"
    fi
    check_power
    check_runtime
}

print_summary() {
    [[ "$BRIEF" == true ]] || print_header "Summary"
    printf '  Required passed:   %b%d%b\n' "$GREEN"  "$REQ_PASS" "$NC"
    printf '  Required failed:   %b%d%b\n' "$RED"    "$REQ_FAIL" "$NC"
    printf '  Runtime failed:    %b%d%b\n' "$RED"    "$RUN_FAIL" "$NC"
    printf '  Optional warnings: %b%d%b\n' "$YELLOW" "$OPT_WARN" "$NC"
    (( NA_COUNT == 0 )) || printf '  Not applicable:    %d (not counted)\n' "$NA_COUNT"
    echo

    if [[ $REQ_FAIL -eq 0 && $RUN_FAIL -eq 0 ]]; then
        printf '%bAll required and runtime checks passed (%s)%b\n' "$GREEN" "$LABEL" "$NC"
        return 0
    fi
    if [[ $REQ_FAIL -gt 0 ]]; then
        printf '%b%d required check(s) failed (%s)%b\n' "$RED" "$REQ_FAIL" "$LABEL" "$NC"
        printf '%bRun the installer for the missing packs or install the missing tools.%b\n' "$YELLOW" "$NC"
    fi
    if [[ $RUN_FAIL -gt 0 ]]; then
        printf '%b%d runtime check(s) failed%b\n' "$RED" "$RUN_FAIL" "$NC"
        if [[ "$FIX" == true && "$DRY_RUN" == true ]]; then
            printf '%bThat was a dry run: tuidev check --fix does what it printed.%b\n' "$YELLOW" "$NC"
        elif [[ "$FIX" == true ]]; then
            printf '%bWhat --fix could not repair is yours to run: the fix after each.%b\n' "$YELLOW" "$NC"
        else
            printf '%btuidev check --fix repairs what it safely can; the rest names its fix.%b\n' "$YELLOW" "$NC"
        fi
    fi
    return 1
}

main() {
    resolve_bundle
    fix_begin
    show_banner
    run_checks
    if print_summary; then
        exit 0
    else
        exit 1
    fi
}

# Sourced (scripts/lib/test_health_check.sh), it only defines the probes.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi
