#!/bin/bash
# ============================================================================
# tuidev installer — layered, non-destructive, profile-aware.
# ============================================================================
#
# Usage:
#   ./install.sh [--bundle NAME ...] [--profile minimal|desktop|remote|full]
#       [--core] [--remote] [--sandbox] [--ui] [--extras]
#       [--pack NAME ...] [--without NAME ...] [--suggest-key right|tab]
#       [--no-overwrite] [--adopt-existing] [--agent-merge] [--dry-run] [--yes]
#       [--no-check] [--list-bundles] [--list-packs]
#
# With no flags on a terminal it shows an interactive menu explaining what
# each bundle, profile, and optional pack installs, lets you toggle any tool
# on or off with short explanations, and offers a dry-run preview before
# changing anything.
# With no flags and no terminal it re-runs the profile or packs this machine
# recorded (and its exclusions); on a new machine it installs the default:
# desktop on macOS, minimal on Linux.
#
# Bundles (job-based sets; care, guard, server and fleet leave your shell alone):
#   care      → monitoring + cooling
#   guard     → sandbox + secret + ai-clis + release-age + ci
#   server    → remote + sandbox + tmux + monitoring
#   shell     → core + ui
#   fleet     → monitoring + herdr + herdr-core + orchestration
#
# Profiles (select a pack set):
#   minimal   → core
#   desktop   → core + ui + sandbox          (macOS laptop/desktop baseline)
#   remote    → core + remote + sandbox + --pack tmux   (headless/Tailscale node)
#   full      → desktop + remote + extras + every optional pack:
#               ai-clis orchestration monitoring cooling herdr herdr-core
#               tmux nvim vim hunk fnm release-age ci sandbox-container secret
#               (the complete setup on a Mac)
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
#                wait 3 days before installing a new version), secret
#                (OS secret-store CLI in ~/.local/bin/secret)
#
# Options:
#   --without NAME         exclude a pack from a profile (repeatable, e.g.
#                          `--profile full --without herdr --without cooling`);
#                          kept on later runs of the same profile until
#                          `--pack NAME` (or --ui, --remote, ...) names it again
#   --suggest-key right|tab
#                          the key that accepts zsh's grey inline suggestion:
#                          right (default; Tab completes) or tab (Tab accepts
#                          a suggestion, and completes when none shows). Asked
#                          once at a terminal, recorded, kept on later runs
#   --list-bundles         list every bundle with descriptions and flags
#   --list-packs           list every bundle, profile and pack with descriptions
#   --yes, -y              skip interactive confirmation and bootstrap prompts
#   --no-check             skip the automatic `tuidev check` at the end
#   --no-overwrite,
#   --adopt-existing       leave existing config files untouched entirely
#   --agent-merge          after the normal install, write a prompt that lists
#                          what in your own zsh startup files clashes with
#                          tuidev's block, and print the command that hands it
#                          to Claude Code or Codex (no flags: the agent starts
#                          in its usual mode and follows its own permission
#                          settings). tuidev starts nothing and
#                          sends nothing; the prompt has the agent show each
#                          edit as a diff and wait for your yes
#   --dry-run, -d          preview the changes without mutating anything
#
# Config write policy:
#   By default, tuidev writes managed blocks into your shell config files
#   wrapped in '# >>> tuidev managed (ID) >>>' markers; content outside
#   the block is preserved. Use --no-overwrite to leave existing files
#   untouched entirely. Before it writes ~/.zshrc, the installer reads your
#   zsh startup files (it never runs them) and lists what in them clashes
#   with its block, and which of the two wins; `tuidev check` lists it again.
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
BUNDLES_SELECTED=()
PACKS_CORE=false
PACKS_REMOTE=false
PACKS_SANDBOX=false
PACKS_UI=false
PACKS_EXTRAS=false
EXTRA_PACKS=()
WITHOUT_PACKS=()
EXPLICIT_PACKS=" "           # packs this run's flags name: --pack NAME, --remote/--sandbox/--ui/--extras
SUGGEST_KEY=""               # --suggest-key right|tab; empty: the recorded value, the question, or right
WRITE_MODE="managed-block"   # or "adopt-existing"
AGENT_MERGE=false            # --agent-merge: a prompt for an agent CLI about the zshrc clashes
CHOOSE_ONLY=false            # --choose: ask, print the flags, install nothing
LIST_BUNDLES=false           # --list-bundles: print bundles, exit 0
LIST_PACKS=false             # --list-packs: print bundles + profiles + packs, exit 0
YES=false                    # --yes / -y: skip interactive confirmations
NO_CHECK=false               # --no-check: skip post-install health check

usage() { print_usage "$TUIDEV_REPO/install.sh" "tuidev install"; }

# _set_flag FLAG VALUE — one value-taking flag (--profile, --pack, --without,
# --suggest-key), from `--flag VALUE` or `--flag=VALUE`. A missing value, or a
# next word that is another flag, is reported as missing, never taken as the
# value.
_set_flag() {
    local flag="$1" val="$2"
    if [[ -z "$val" || "$val" == -* ]]; then
        case "$flag" in
            --bundle)  die "--bundle: missing bundle name (run --list-bundles to see valid bundles)" ;;
            --profile) die "--profile: missing value (minimal|desktop|remote|full)" ;;
            --pack)    die "--pack: missing pack name (run --list-packs to see valid packs)" ;;
            --suggest-key) die "--suggest-key: missing value (right|tab)" ;;
            *)         die "--without: missing pack name (run --list-packs to see packs)" ;;
        esac
    fi
    case "$flag" in
        --bundle)
            tuidev_is_valid_bundle "$val" \
                || die "unknown --bundle: $val  (valid: ${TUIDEV_VALID_BUNDLES[*]})"
            case " ${BUNDLES_SELECTED[*]-} " in *" $val "*) ;; *) BUNDLES_SELECTED+=("$val") ;; esac ;;
        --profile) PROFILE="$val" ;;
        --pack)
            case " ${EXTRA_PACKS[*]-} " in *" $val "*) ;; *) EXTRA_PACKS+=("$val") ;; esac
            case "$EXPLICIT_PACKS" in *" $val "*) ;; *) EXPLICIT_PACKS+="$val " ;; esac ;;
        --without)
            [[ "$val" != core ]] || die "--without core: core is always installed (every profile and pack builds on it)"
            tuidev_is_excludable_pack "$val" \
                || die "unknown --without pack: $val (valid: remote sandbox ui extras ${TUIDEV_VALID_PACKS[*]})"
            case " ${WITHOUT_PACKS[*]-} " in *" $val "*) ;; *) WITHOUT_PACKS+=("$val") ;; esac ;;
        --suggest-key)
            tuidev_is_valid_suggest_key "$val" || die "unknown suggest key: $val  (use right|tab)"
            SUGGEST_KEY="$val" ;;
    esac
}

# _parse_flags FLAGS... — the command line, and the flags a first-run answer
# stands for, which so take the same path as typed ones.
_parse_flags() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --bundle|--profile|--pack|--without|--suggest-key)
                               _set_flag "$1" "${2-}"; shift 2 ;;
            --bundle=*|--profile=*|--pack=*|--without=*|--suggest-key=*)
                               _set_flag "${1%%=*}" "${1#*=}"; shift ;;
            --core)            PACKS_CORE=true; shift ;;
            --remote|--sandbox|--ui|--extras)
                               case "$1" in
                                   --remote)  PACKS_REMOTE=true ;;
                                   --sandbox) PACKS_SANDBOX=true ;;
                                   --ui)      PACKS_UI=true ;;
                                   --extras)  PACKS_EXTRAS=true ;;
                               esac
                               case "$EXPLICIT_PACKS" in *" ${1#--} "*) ;; *) EXPLICIT_PACKS+="${1#--} " ;; esac
                               shift ;;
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

# _reset_selection — forget what to install (not how: --dry-run, --yes,
# --suggest-key, ...), before the flags of a menu answer are parsed in place
# of the old ones.
_reset_selection() {
    PROFILE=""
    BUNDLES_SELECTED=()
    PACKS_CORE=false PACKS_REMOTE=false PACKS_SANDBOX=false PACKS_UI=false PACKS_EXTRAS=false
    EXTRA_PACKS=() WITHOUT_PACKS=() EXPLICIT_PACKS=" "
}

# --help, --list-bundles and --list-packs answer whatever else is on the line,
# in any order: `--list-packs --without bogus` lists, as `--help` helps.
for _arg in "$@"; do
    case "$_arg" in
        -h|--help)      usage; exit 0 ;;
        --list-bundles) LIST_BUNDLES=true ;;
        --list-packs)   LIST_PACKS=true ;;
    esac
done
unset _arg
$LIST_PACKS || $LIST_BUNDLES || _parse_flags "$@"
# The --without names typed on the command line: carried into a menu answer.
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
    echo "Only --bundle shell (and profiles) include core and edit ~/.zshrc,"
    echo "starship.toml, git defaults, and your login shell. The other bundles"
    echo "install only their tools plus ~/.local/bin/tuidev and ~/.local/bin/notify.sh."
    echo ""
}

_print_pack_catalog() {
    local b p
    echo ""
    echo "Bundles (job-based sets via --bundle NAME; non-shell bundles leave ~/.zshrc alone):"
    for b in "${TUIDEV_VALID_BUNDLES[@]}"; do
        printf '  %-10s  %s\n' "$b" "$(tuidev_bundle_summary "$b")"
    done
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
    echo ""
    echo "Leave any pack but core out of a profile or bundle with --without NAME (repeatable),"
    echo "  e.g. --profile full --without herdr --without cooling. Later runs of the"
    echo "  same profile keep it out until --pack NAME (or --ui, --remote, ...) names it."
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

# What this machine recorded (the profile file), read once before anything is
# asked or written: the profile it ran, the packs it left out (--without) and
# the suggestion key it chose (empty: never chosen).
REC_FOUND=false
REC_PROFILE=""
REC_BUNDLES=""
REC_EXCLUDED=""
REC_SUGGEST_KEY=""
if load_tuidev_profile 2>/dev/null; then
    REC_FOUND=true
    REC_PROFILE="$TUIDEV_PROFILE_NAME"
    REC_BUNDLES="$TUIDEV_BUNDLES"
    REC_EXCLUDED="$TUIDEV_EXCLUDED_PACKS"
    REC_SUGGEST_KEY="$TUIDEV_PROFILE_SUGGEST_KEY"
fi

# _rec_excluded_for PROFILE — " NAME ... ": the recorded exclusions that hold
# for a run of PROFILE (all of them for the recorded profile, else none).
_rec_excluded_for() {
    if $REC_FOUND && [[ -n "$1" && "$1" == "$REC_PROFILE" ]]; then
        printf ' %s \n' "$REC_EXCLUDED"
    else
        printf ' \n'
    fi
}

# _base_profile BASE_FLAGS — the profile BASE_FLAGS names, or nothing.
_base_profile() {
    local tok prev=""
    for tok in $1; do
        if [[ "$prev" == --profile ]]; then printf '%s\n' "$tok"; return 0; fi
        prev="$tok"
    done
}

# _base_named BASE_FLAGS explicit|without|bundle — " NAME ... ": the packs
# BASE_FLAGS names with --pack NAME or --remote/--sandbox/--ui/--extras
# (explicit), with --without NAME (without), or with --bundle NAME (bundle).
_base_named() {
    local tok prev="" out=" "
    for tok in $1; do
        case "$2:$prev:$tok" in
            explicit:--pack:*)   out+="$tok " ;;
            explicit:*:--remote|explicit:*:--sandbox|explicit:*:--ui|explicit:*:--extras)
                                 out+="${tok#--} " ;;
            without:--without:*) out+="$tok " ;;
            bundle:--bundle:*)   out+="$tok " ;;
        esac
        prev="$tok"
    done
    printf '%s\n' "$out"
}

# _cli_without_flags — " --without NAME ..." for each --without typed on the
# command line, so a menu answer carries them.
_cli_without_flags() {
    local w out=""
    for w in ${CLI_WITHOUT[@]+"${CLI_WITHOUT[@]}"}; do out="$out --without $w"; done
    printf '%s' "$out"
}

# _base_included_packs BASE_FLAGS — prints the pack names already covered by
# BASE_FLAGS (or by the existing profile when BASE_FLAGS is empty). For
# --profile bases, core is implied (not emitted here) so wizard toggles never
# emit --without core; --bundle shell and explicit --core do emit core so
# non-profile bundles can toggle core on/off.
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
            --bundle:*)  tuidev_bundle_packs "$p" ;;
            --pack:*)    printf '%s\n' "$p" ;;
            --without:*) ;;
            *)
                case "$p" in
                    --core|--remote|--sandbox|--ui|--extras) printf '%s\n' "${p#--}" ;;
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

# The cooling pack's fan daemon (COOLING_PLIST in packs/cooling.sh): the
# LaunchDaemon is there only once the daemon is installed. An Intel or a
# fanless Mac finishes that pack without one.
_FAN_PLIST=/Library/LaunchDaemons/dev.tuidev.fan.plist
_fan_daemon_installed() { is_macos && [[ -f "$_FAN_PLIST" ]]; }
_apple_silicon() { is_macos && [[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]]; }

# _wizard_pack_present PACK [ACTIVE_SET] — read-only probe: is PACK (or its primary app/CLI)
# already present on this machine?
_wizard_pack_present() {
    local p="$1" active="${2:-}"
    if [[ -n "$active" ]] && [[ "$active" == *" $p "* ]]; then
        return 0
    fi
    # Each probe looks for what only that pack puts here: Ghostty comes with
    # core, any `agents` or ~/.claude/settings.json may be someone else's.
    case "$p" in
        ui)
            is_macos && tuidev_cask_find_app rectangle >/dev/null ;;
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
        monitoring)    [[ -x "$HOME/.local/bin/agents" && -d "$TUIDEV_LIB_DIR/agents" ]] ;;
        ai-clis)       [[ -f "$HOME/.codex/rules/tuidev.rules" ]] ;;
        orchestration) [[ -f "$HOME/.claude/rules/tuidev-orchestration.md" ]] ;;
        cooling)       _fan_daemon_installed ;;
        ci)            command_exists actionlint && command_exists zizmor && command_exists betterleaks ;;
        secret)        command_exists secret ;;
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

# Canonical pack order shared by _render_toggle_wizard and _pick_optional_packs.
_WIZARD_PACKS=(
    orchestration monitoring herdr tmux cooling ai-clis
    sandbox secret fnm release-age ci
    core ui remote extras
    nvim vim herdr-core hunk sandbox-container
)

# _render_toggle_wizard SET_STR [BASE_FLAGS] — renders the grouped checklist on stderr.
_render_toggle_wizard() {
    local set_str="$1" base="${2:-}" c_ok="" c_off="" c_dim="" c_hdr="" c_nc="" active_set=""
    local core_locked=false
    [[ -z "$(_base_profile "$base")" ]] || core_locked=true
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
                0)  printf '%b\n' "${c_hdr}  Agents & Workflow${c_nc}" ;;
                6)  printf '\n%b\n' "${c_hdr}  Security, Dev & Supply-Chain${c_nc}" ;;
                11) printf '\n%b\n' "${c_hdr}  Shell & Desktop Packs${c_nc}" ;;
                15) printf '\n%b\n' "${c_hdr}  Editors & Add-ons${c_nc}" ;;
            esac
            if [[ "$p" == core ]] && $core_locked; then
                printf '   -  %b[✓]%b %-18s %b%-20s%b %s\n' "$c_ok" "$c_nc" "core" "$c_dim" "(always on)" "$c_nc" "$(tuidev_pack_blurb core)"
                continue
            fi
            if [[ "$set_str" == *" $p "* ]]; then
                mark="${c_ok}[✓]${c_nc}"
            else
                mark="${c_off}[ ]${c_nc}"
            fi
            if [[ "$p" == core ]]; then
                tag="(optional shell)"
            else
                tag="($(tuidev_pack_tag "$p"))"
            fi
            blurb="$(tuidev_pack_blurb "$p")"
            badge=""
            if _wizard_pack_present "$p" "$active_set"; then
                badge=" ${c_ok}[detected]${c_nc}"
            fi
            printf '  %2d) %b %-18s %b%-20s%b %s%b\n' "$((i + 1))" "$mark" "$p" "$c_dim" "$tag" "$c_nc" "$blurb" "$badge"
        done
        echo ""
        if $core_locked; then
            if $has_cooling && is_macos; then
                printf '  Selected: core + %d pack(s) (includes sudo once for cooling).\n' "$count"
            else
                printf '  Selected: core + %d pack(s).\n' "$count"
            fi
        elif $has_cooling && is_macos; then
            printf '  Selected: %d pack(s) (includes sudo once for cooling%s).\n' "$count" "$( $has_core && echo "" || echo "; shell untouched" )"
        elif $has_core; then
            printf '  Selected: %d pack(s) (includes shell config).\n' "$count"
        else
            printf '  Selected: %d pack(s) (shell untouched).\n' "$count"
        fi
        echo "  Toggle # or name (e.g. '3 5' or 'herdr'), -NAME off, +NAME on, 'a' all, 'r' reset,"
        echo "  '? NAME' info, Enter confirm, 'q' cancel."
    } >&2
}

# _emit_flags_from_set BASE_FLAGS SET_STR — builds canonical install flags.
# A pack this machine excluded before (same profile) that SET_STR checks is
# named again (--pack NAME / --ui ...), which ends that exclusion; a --without
# the base carried for a pack outside the profile is kept unless checked.
# When the base is a non-core bundle (no --profile), core may be toggled off
# cleanly; dropping core from a bundle that includes it (e.g. shell) emits
# explicit pack flags so --without core is never produced.
_emit_flags_from_set() {
    local base="$1" set_str="$2" base_prof base_bundles out="" base_set=" " p b rec base_wo use_bundles=false
    base_prof="$(_base_profile "$base")"
    base_bundles="$(_base_named "$base" bundle)"
    base_wo="$(_base_named "$base" without)"
    if [[ -n "$base_prof" ]]; then
        base_set="$(_flags_to_pack_set "--profile $base_prof")"
        rec="$(_rec_excluded_for "$base_prof")"
        out="--profile $base_prof"
        for p in $base_set; do
            [[ "$p" != core ]] || continue
            case "$set_str" in *" $p "*) ;; *) out="$out --without $p" ;; esac
        done
        for p in ui sandbox remote extras; do
            case "$set_str" in *" $p "*)
                if [[ "$base_set" != *" $p "* || "$rec" == *" $p "* ]]; then out="$out --$p"; fi ;;
            esac
        done
        for p in "${TUIDEV_VALID_PACKS[@]}"; do
            case "$set_str" in *" $p "*)
                if [[ "$base_set" != *" $p "* || "$rec" == *" $p "* ]]; then out="$out --pack $p"; fi ;;
            esac
        done
    else
        # Keep --bundle NAME when we didn't drop core from a bundle that has it
        # and at least one pack remains selected.
        if [[ -n "${base_bundles// /}" && -n "${set_str// /}" ]]; then
            local b_flags="" b_set=""
            for b in $base_bundles; do b_flags="${b_flags:+$b_flags }--bundle $b"; done
            b_set="$(_flags_to_pack_set "$b_flags")"
            if [[ "$b_set" != *" core "* || "$set_str" == *" core "* ]]; then
                use_bundles=true
                out="$b_flags"
                base_set="$b_set"
            fi
        fi
        if $use_bundles; then
            for p in $base_set; do
                [[ "$p" != core ]] || continue
                case "$set_str" in *" $p "*) ;; *) out="$out --without $p" ;; esac
            done
            for p in core ui sandbox remote extras; do
                case "$set_str" in *" $p "*)
                    if [[ "$base_set" != *" $p "* ]]; then out="$out --$p"; fi ;;
                esac
            done
            for p in "${TUIDEV_VALID_PACKS[@]}"; do
                case "$set_str" in *" $p "*)
                    if [[ "$base_set" != *" $p "* ]]; then out="$out --pack $p"; fi ;;
                esac
            done
        else
            for p in core ui sandbox remote extras; do
                case "$set_str" in *" $p "*) out="${out:+$out }--$p" ;; esac
            done
            for p in "${TUIDEV_VALID_PACKS[@]}"; do
                case "$set_str" in *" $p "*) out="${out:+$out }--pack $p" ;; esac
            done
        fi
    fi
    if [[ -n "$out" ]]; then
        for p in $base_wo; do
            case "$set_str" in *" $p "*) continue ;; esac
            case " $out " in *" --without $p "*) ;; *) out="$out --without $p" ;; esac
        done
    fi
    printf '%s\n' "$out"
}

# _pick_add_packs — add-only picker for existing installs (option 7).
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
        echo "  All bundles and optional packs are already installed." >&2
        return 1
    fi

    {
        echo ""
        if [[ ${#avail_packs[@]} -gt 0 ]]; then
            echo "Optional packs not yet installed on this machine:"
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
        echo "  Enter numbers or pack/bundle names separated by spaces (e.g. 1 3 or nvim care),"
        echo "  'a' for all optional packs (uses nvim over vim), or q to cancel."
        printf '  Add packs/bundles: '
    } >&2

    read -r choice || [[ -n "$choice" ]] || return 1
    case "$choice" in
        q|Q|"") return 1 ;;
        a|A|all|ALL)
            for p in "${avail_packs[@]}"; do
                if [[ "$p" == vim ]] && [[ " ${avail_packs[*]} " == *" nvim "* ]]; then continue; fi
                picked="${picked:+$picked }--pack $p"
            done ;;
        *)
            choice="${choice//,/ }"
            # Split into an array, never globbed: '*' or '?x' stay words.
            read -r -a toks <<< "$choice"
            for tok in ${toks[@]+"${toks[@]}"}; do
                local chosen="" kind=""
                # At most 3 digits: a longer number wraps in $(( )) and could
                # land on item 1; it is an unknown selection instead.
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

# _pick_optional_packs BASE_FLAGS — interactive toggle wizard on stderr.
# Sets REPLY to canonical install flags. Returns 0 on success, 1 when cancelled
# (or, with no terminal, when the answer names nothing it knows).
_pick_optional_packs() {
    local base="$1"
    if [[ -z "$base" ]]; then
        _pick_add_packs
        return $?
    fi
    _WIZARD_RAN=true
    local core_locked=false
    [[ -z "$(_base_profile "$base")" ]] || core_locked=true
    local init_set set_str choice tok raw op target sum notes rec named p known unknown toks=()
    init_set="$(_flags_to_pack_set "$base")"
    # Re-running the recorded profile: what this machine left out starts
    # unchecked, unless the base names that pack again.
    rec="$(_rec_excluded_for "$(_base_profile "$base")")"
    named="$(_base_named "$base" explicit)"
    for p in $rec; do
        case "$named" in *" $p "*) continue ;; esac
        init_set="${init_set//" $p "/ }"
    done
    set_str="$init_set"
    # Shown once, under the first list; then answers to '? NAME' and unknown
    # names, below the list they refer to.
    notes="  Unchecking a pack leaves it out of this run; it does not uninstall one already installed (tuidev uninstall does)."

    while :; do
        _render_toggle_wizard "$set_str" "$base"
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
                    [[ "$tok" != core ]] || ! $core_locked || continue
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
                # Split into an array, never globbed: '*' or '?x' stay words.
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
                        if [[ "$target" == core ]] && $core_locked; then
                            unknown="${unknown:+$unknown }$raw"
                            continue
                        fi
                    elif [[ "$tok" == core ]] && ! $core_locked; then
                        target=core
                    elif tuidev_is_excludable_pack "$tok"; then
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
                    # No one to ask again: an answer of unknown names only is
                    # a refusal, not a confirmation of the unchanged set.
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
        echo "     zsh, Starship prompt, modern CLI tools, Ghostty & Rectangle (macOS), secret."
        echo ""
        if is_macos; then
            echo "  4) Always-on / headless server                  [--bundle server]"
        else
            echo "  4) Always-on / headless server (recommended)    [--bundle server]"
        fi
        echo "     Tailscale, mosh, SSH, Seatbelt (macOS), tmux durable sessions, and agent"
        echo "     monitor. Leaves your shell config alone."
        echo ""
        echo "  5) Full workstation                             [--profile full]"
        echo "     Every pack in one pass: shell + desktop, remote, extras, agents, Herdr,"
        echo "     editors, CI checks, 3-day release-age, and Apple Silicon fan control."
        echo ""
        echo "  6) Custom                                       [toggle bundles & packs]"
        echo "     Pick a base preset, then check/uncheck any pack (including core)."
        if [[ -n "$existing" ]]; then
            echo ""
            echo "  7) Add packs or bundles to current install      [--pack ... / --bundle ...]"
            echo "     Pick from bundles and optional packs not yet installed on this machine."
        fi
        echo ""
        echo "  Tips: add + to toggle tools in a preset (e.g. 1+), type ? for full catalog."
        echo "  Every choice can be previewed (--dry-run) and undone (tuidev uninstall)."
        echo ""
    } >&2
}

# _choose_install — ask what this machine should get: the menu on stderr, the
# answer from stdin, the flags it stands for in REPLY. False for "q" or no
# answer. Enter takes the first choice that fits the OS.
_choose_install() {
    local def=1 answer="" existing="" max_choice=6 attempts=0 base_pick=""
    is_macos || def=4

    if ! $TUIDEV_FRESH_INSTALL && load_tuidev_profile 2>/dev/null; then
        local active_str
        active_str="$(tuidev_active_packs | tr '\n' ' ')"
        active_str="${active_str% }"
        existing="profile=${TUIDEV_PROFILE_NAME:-custom}"
        [[ -z "${TUIDEV_BUNDLES// /}" ]] || existing="$existing, bundles=${TUIDEV_BUNDLES// /, }"
        [[ -z "$active_str" ]] || existing="$existing (${active_str// /, })"
        [[ -z "${TUIDEV_EXCLUDED_PACKS// /}" ]] || existing="$existing, left out: ${TUIDEV_EXCLUDED_PACKS}"
        max_choice=7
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
            1)  REPLY="--bundle care"; return 0 ;;
            2)  REPLY="--bundle guard"; return 0 ;;
            3)  REPLY="--bundle shell"; return 0 ;;
            4)  REPLY="--bundle server"; return 0 ;;
            5)  REPLY="--profile full"; return 0 ;;
            1+) _pick_optional_packs "--bundle care$(_cli_without_flags)"; return $? ;;
            2+) _pick_optional_packs "--bundle guard$(_cli_without_flags)"; return $? ;;
            3+) _pick_optional_packs "--bundle shell$(_cli_without_flags)"; return $? ;;
            4+) _pick_optional_packs "--bundle server$(_cli_without_flags)"; return $? ;;
            5+) _pick_optional_packs "--profile full$(_cli_without_flags)"; return $? ;;
            6|c|C)
                printf '  Base: 1) care  2) guard  3) shell  4) server  5) full [%s]: ' "$def" >&2
                if ! read -r base_pick && [[ -z "$base_pick" ]]; then return 1; fi
                case "${base_pick:-$def}" in
                    1) _pick_optional_packs "--bundle care$(_cli_without_flags)"; return $? ;;
                    2) _pick_optional_packs "--bundle guard$(_cli_without_flags)"; return $? ;;
                    3) _pick_optional_packs "--bundle shell$(_cli_without_flags)"; return $? ;;
                    4) _pick_optional_packs "--bundle server$(_cli_without_flags)"; return $? ;;
                    5) _pick_optional_packs "--profile full$(_cli_without_flags)"; return $? ;;
                    *) return 1 ;;
                esac
                ;;
            7|a|A)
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
        printf '  Invalid choice "%s" — enter 1-%s, 1+-5+, ? for details, or q to quit.\n' "$answer" "$max_choice" >&2
    done
}

# --choose (get.sh uses it): the question alone. Otherwise the question is
# asked when no flag says what to install and someone is there to answer.
_no_packs_named() {
    [[ -z "$PROFILE" ]] && ! $PACKS_CORE && ! $PACKS_REMOTE && ! $PACKS_SANDBOX \
        && ! $PACKS_UI && ! $PACKS_EXTRAS && [[ ${#EXTRA_PACKS[@]} -eq 0 ]] \
        && [[ ${#BUNDLES_SELECTED[@]} -eq 0 ]]
}

# _selection_set — " NAME ... ": the groups (core aside) and packs the flags
# select, before any --without takes one out. A --without, or an exclusion
# this machine recorded, means something only for a pack in it.
_selection_set() {
    local s=" " p
    $PACKS_REMOTE  && s+="remote "
    $PACKS_SANDBOX && s+="sandbox "
    $PACKS_UI      && s+="ui "
    $PACKS_EXTRAS  && s+="extras "
    for p in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do s+="$p "; done
    printf '%s\n' "$s"
}

# _menu_reply — the menu's answer (REPLY) with the command line's --without
# names added, unless the toggle wizard gave it: that one started from them,
# and what it returns is what was left checked.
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
# --suggest-key alone on a machine with a record changes that one setting: the
# record says what to install (re-run below), so the menu is not shown. The
# same for --agent-merge alone, which adds its prompt to a re-run.
_setting_only() { { [[ -n "$SUGGEST_KEY" ]] || $AGENT_MERGE; } && $REC_FOUND; }
CHOSE_INTERACTIVELY=false
CHOSEN_FLAGS=""
if _no_packs_named && [[ -t 0 ]] && [[ "$YES" != true ]] && ! _setting_only; then
    _choose_install || { print_info "nothing installed"; exit 0; }
    _menu_reply
    CHOSE_INTERACTIVELY=true
    CHOSEN_FLAGS="$REPLY"
    _reset_selection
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

# No flag says what to install and no one was asked (no terminal, or --yes):
# re-run what this machine recorded, exclusions included. A machine with no
# record gets the default below.
_REUSED_RECORD=false
_NO_FLAGS="no flags given"
{ [[ -z "$SUGGEST_KEY" ]] && ! $AGENT_MERGE; } || _NO_FLAGS="no profile or pack named"
if _no_packs_named && $REC_FOUND; then
    if tuidev_is_valid_profile "$REC_PROFILE"; then
        print_info "$_NO_FLAGS — re-running this machine's recorded profile: --profile $REC_PROFILE"
        PROFILE="$REC_PROFILE"
    elif load_tuidev_profile 2>/dev/null && [[ -n "$(tuidev_active_packs)" ]]; then
        # A pack-only install (profile=custom): the packs it recorded. Those
        # it left out are selected too, and taken out again below with the
        # other recorded exclusions (which say so); the line names the rest.
        _flags="" _rec_ex=" $TUIDEV_EXCLUDED_PACKS "
        TUIDEV_EXCLUDED_PACKS="" TUIDEV_EXCLUDED_PACKS_ARR=()
        for _p in $(tuidev_active_packs); do
            case "$_p" in
                core)    PACKS_CORE=true;    _f="--core" ;;
                remote)  PACKS_REMOTE=true;  _f="--remote" ;;
                sandbox) PACKS_SANDBOX=true; _f="--sandbox" ;;
                ui)      PACKS_UI=true;      _f="--ui" ;;
                extras)  PACKS_EXTRAS=true;  _f="--extras" ;;
                *)       tuidev_is_valid_pack "$_p" || continue
                         EXTRA_PACKS+=("$_p"); _f="--pack $_p" ;;
            esac
            case "$_rec_ex" in *" $_p "*) ;; *) _flags="$_flags $_f" ;; esac
        done
        print_info "$_NO_FLAGS — re-running this machine's recorded packs:$_flags"
        _REUSED_RECORD=true
        unset _p _f _flags _rec_ex
    fi
fi

# Bundle → pack-flag resolution. Bundles expand to built-in and optional
# packs without implying core (only --bundle shell includes core).
for _b in ${BUNDLES_SELECTED[@]+"${BUNDLES_SELECTED[@]}"}; do
    tuidev_is_valid_bundle "$_b" \
        || die "unknown --bundle: $_b  (valid: ${TUIDEV_VALID_BUNDLES[*]})"
    while IFS= read -r _p; do
        case "$_p" in
            core)    PACKS_CORE=true ;;
            remote)  PACKS_REMOTE=true ;;
            sandbox) PACKS_SANDBOX=true ;;
            ui)      PACKS_UI=true ;;
            extras)  PACKS_EXTRAS=true ;;
            "")      ;;
            *)       case " ${EXTRA_PACKS[*]-} " in *" $_p "*) ;; *) EXTRA_PACKS+=("$_p") ;; esac ;;
        esac
    done < <(tuidev_bundle_packs "$_b")
done
unset _b _p

# Profile → pack-flag resolution. Profile is a convenience, not a wall.
case "$PROFILE" in
    minimal) PACKS_CORE=true ;;
    desktop) PACKS_CORE=true; PACKS_UI=true; PACKS_SANDBOX=true ;;
    remote)  PACKS_CORE=true; PACKS_REMOTE=true; PACKS_SANDBOX=true
             # Durable sessions are what a remote node is for (--pack tmux).
             case " ${EXTRA_PACKS[*]-} " in *" tmux "*) ;; *) EXTRA_PACKS+=(tmux) ;; esac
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
    "")      # no profile — require at least one explicit pack or bundle flag
             if ! $PACKS_CORE && ! $PACKS_REMOTE && ! $PACKS_SANDBOX \
                && ! $PACKS_UI && ! $PACKS_EXTRAS && [[ ${#EXTRA_PACKS[@]} -eq 0 ]] \
                && [[ ${#BUNDLES_SELECTED[@]} -eq 0 ]]; then
                 if is_macos; then
                     print_info "$_NO_FLAGS — defaulting to --profile desktop"
                     PROFILE="desktop"
                     PACKS_CORE=true; PACKS_UI=true; PACKS_SANDBOX=true
                 else
                     print_info "$_NO_FLAGS — defaulting to --profile minimal"
                     PROFILE="minimal"
                     PACKS_CORE=true
                 fi
             fi
             ;;
    *) die "unknown profile: $PROFILE  (use minimal|desktop|remote|full)" ;;
esac

# What this run selects before any --without (_selection_set).
_SELECTED="$(_selection_set)"

# Re-running the recorded profile or bundle keeps out what it left out, unless
# this run's flags name that pack again (--pack NAME, --ui, ..., or checked in
# the menu): then it is installed and no longer recorded as excluded. A recorded
# exclusion of a pack this selection does not have is not this run's to keep.
_KEPT_EXCL=""
_BUNDLE_RERUN=false
if [[ -z "$PROFILE" && ${#BUNDLES_SELECTED[@]} -gt 0 && -n "$REC_BUNDLES" ]]; then
    for _b in "${BUNDLES_SELECTED[@]}"; do
        case " $REC_BUNDLES " in *" $_b "*) _BUNDLE_RERUN=true; break ;; esac
    done
    unset _b
fi
if $_REUSED_RECORD || $_BUNDLE_RERUN || { [[ -n "$PROFILE" ]] && [[ "$PROFILE" == "$REC_PROFILE" ]]; }; then
    _hint=""
    for _x in $REC_EXCLUDED; do
        tuidev_is_excludable_pack "$_x" || continue
        case "$_SELECTED" in *" $_x "*) ;; *) continue ;; esac
        case "$EXPLICIT_PACKS" in *" $_x "*) continue ;; esac
        case " ${WITHOUT_PACKS[*]-} " in *" $_x "*) continue ;; esac
        WITHOUT_PACKS+=("$_x")
        _KEPT_EXCL="${_KEPT_EXCL:+$_KEPT_EXCL }$_x"
        case "$_x" in
            remote|sandbox|ui|extras) _hint="${_hint:+$_hint, }--$_x" ;;
            *)                        _hint="${_hint:+$_hint, }--pack $_x" ;;
        esac
    done
    [[ -z "$_KEPT_EXCL" ]] \
        || print_info "still left out, as recorded: $_KEPT_EXCL (to add one back, name it: $_hint)"
    unset _x _hint
fi

# Apply explicit opt-outs (--without NAME), saying when one undoes a flag of
# the same run or names a pack this selection never had (that one is not
# recorded either: _write_profile).
if [[ ${#WITHOUT_PACKS[@]} -gt 0 ]]; then
    for _w in "${WITHOUT_PACKS[@]}"; do
        case " $_KEPT_EXCL " in *" $_w "*) continue ;; esac
        if [[ "$EXPLICIT_PACKS" == *" $_w "* ]]; then
            case "$_w" in
                remote|sandbox|ui|extras) _f="--$_w" ;;
                *)                        _f="--pack $_w" ;;
            esac
            print_info "--without $_w cancels $_f: $_w is left out"
        elif [[ "$_SELECTED" != *" $_w "* ]]; then
            print_info "--without $_w: $_w is not part of this selection; nothing to leave out"
        fi
    done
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
    unset _w _p _f _skip _kept_extra
    # A pack-only run (--pack NAME, --ui, ...) installs just what it names:
    # with all of it excluded again there is nothing to do.
    if ! $PACKS_CORE && ! $PACKS_REMOTE && ! $PACKS_SANDBOX \
        && ! $PACKS_UI && ! $PACKS_EXTRAS && [[ ${#EXTRA_PACKS[@]} -eq 0 ]]; then
        die "nothing left to install after --without ${WITHOUT_PACKS[*]}"
    fi
fi

# A pack this machine had left out that this run installs after all (named
# again, or another profile includes it) is no longer recorded as excluded.
_back=""
for _x in $REC_EXCLUDED; do
    case "$_x" in
        remote)  $PACKS_REMOTE  || continue ;;
        sandbox) $PACKS_SANDBOX || continue ;;
        ui)      $PACKS_UI      || continue ;;
        extras)  $PACKS_EXTRAS  || continue ;;
        *)       case " ${EXTRA_PACKS[*]-} " in *" $_x "*) ;; *) continue ;; esac ;;
    esac
    _back="${_back:+$_back }$_x"
done
[[ -z "$_back" ]] || print_info "no longer left out (this run installs it): $_back"
unset _x _back

# Reject a mistyped pack name up front, not halfway through the install.
for pack in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do
    tuidev_is_valid_pack "$pack" \
        || die "unknown --pack: $pack  (valid: ${TUIDEV_VALID_PACKS[*]})"
done

# The key that accepts zsh's grey inline suggestion (configs/zsh/.zshrc reads
# TUIDEV_SUGGEST_KEY from the env file): --suggest-key, else what this machine
# recorded, else the question below, else right.

# _ask_suggest_key — the question on stderr, the answer from stdin, right or
# tab in REPLY. Enter takes right. False for no answer (end of input, or three
# answers that are neither).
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

# _resolve_suggest_key — sets SUGGEST_KEY_RECORD, what the profile will hold
# (empty on a machine that has not chosen), and SUGGEST_KEY_ACTIVE (right or
# tab). The question is asked once, of a person: at a terminal, with nothing
# recorded and no --suggest-key, never under --yes or --dry-run. Only a flag
# or an answer is recorded, so a machine installed with no one there is still
# asked the first time someone is.
_resolve_suggest_key() {
    SUGGEST_KEY_RECORD="${SUGGEST_KEY:-$REC_SUGGEST_KEY}"
    if [[ -z "$SUGGEST_KEY_RECORD" && -t 0 && "$YES" != true && "$DRY_RUN" != true ]]; then
        if _ask_suggest_key; then SUGGEST_KEY_RECORD="$REPLY"; fi
    fi
    SUGGEST_KEY_ACTIVE="${SUGGEST_KEY_RECORD:-right}"
}

# One install or update at a time (scripts/lib/lock.sh), until this exits.
# A dry run changes nothing and takes none.
if [[ "$DRY_RUN" != true ]]; then
    tuidev_update_lock || exit 1
    trap tuidev_update_unlock EXIT
fi

# Asked here: what to install is settled and valid, and no other install runs.
# Non-core installs never prompt for --suggest-key (only when passed explicitly).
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

# A profile's or bundle's ui off macOS is an expected skip; a --ui typed here is a warning.
if $PACKS_UI && ! is_macos; then
    case "$EXPLICIT_PACKS" in
        *" ui "*) print_warning "--ui is macOS-only; skipping on $(uname)" ;;
        *)        print_info "ui is macOS-only; skipping it on $(uname)" ;;
    esac
    PACKS_UI=false
fi

print_info "profile:  ${PROFILE:-custom}"
[[ ${#BUNDLES_SELECTED[@]} -gt 0 ]] && print_info "--bundle: ${BUNDLES_SELECTED[*]}"
print_info "packs:    core=$PACKS_CORE remote=$PACKS_REMOTE sandbox=$PACKS_SANDBOX ui=$PACKS_UI extras=$PACKS_EXTRAS"
[[ ${#EXTRA_PACKS[@]} -gt 0 ]] && print_info "--pack:   ${EXTRA_PACKS[*]}"
[[ ${#WITHOUT_PACKS[@]} -gt 0 ]] && print_info "--without: ${WITHOUT_PACKS[*]}"
print_info "write:    $WRITE_MODE"
print_info "dry-run:  $DRY_RUN"

# Build a clean re-run hint for any skipped prerequisites.
_RERUN_HINT="tuidev install"
if [[ -n "$PROFILE" || ${#BUNDLES_SELECTED[@]} -gt 0 ]]; then
    _hint_base=""
    if [[ -n "$PROFILE" ]]; then
        _RERUN_HINT="$_RERUN_HINT --profile $PROFILE"
        _hint_base="--profile $PROFILE"
    fi
    for _b in ${BUNDLES_SELECTED[@]+"${BUNDLES_SELECTED[@]}"}; do
        _RERUN_HINT="$_RERUN_HINT --bundle $_b"
        _hint_base="${_hint_base:+$_hint_base }--bundle $_b"
    done
    _base_set="$(_flags_to_pack_set "$_hint_base")"
    if [[ -z "$PROFILE" ]] && $PACKS_CORE && [[ "$_base_set" != *" core "* ]]; then
        _RERUN_HINT="$_RERUN_HINT --core"
    fi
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
    unset _p _b _on _base_set _hint_base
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

# _pack_order — _RUN_PACKS: the packs this run installs, in order. Built-in
# groups first, then the optional packs as named, except that herdr-core
# (whose job runs `agents`) waits for monitoring (which installs it) whenever
# both are in the run, whatever order the flags came in.
_pack_order() {
    local p held=false
    _RUN_PACKS=()
    $PACKS_CORE    && _RUN_PACKS+=(core)
    $PACKS_REMOTE  && _RUN_PACKS+=(remote)
    $PACKS_SANDBOX && _RUN_PACKS+=(sandbox)
    $PACKS_UI      && _RUN_PACKS+=(ui)
    $PACKS_EXTRAS  && _RUN_PACKS+=(extras)
    for p in ${EXTRA_PACKS[@]+"${EXTRA_PACKS[@]}"}; do
        if [[ "$p" == herdr-core && " ${EXTRA_PACKS[*]} " == *" monitoring "* \
              && " ${_RUN_PACKS[*]-} " != *" monitoring "* ]]; then
            held=true
            continue
        fi
        _RUN_PACKS+=("$p")
        if [[ "$p" == monitoring ]] && $held; then _RUN_PACKS+=(herdr-core); held=false; fi
    done
    return 0
}

# _dispatch_packs — source each pack in _RUN_PACKS and run its entrypoint.
# Packs warn and continue, never exit, so a pack runs with errexit off (one
# failed step never aborts the later packs or the summary); the warnings it
# printed while it ran, or a failed status, are how a partial failure shows.
# Sets _PLANNED_PACKS, _PACKS_OK (ran, warned about nothing) and
# _PACKS_WARNED (ran with warnings or a failed status, or missing). A pack
# whose script or entrypoint is missing is not recorded as installed.
# Variables are _dp_-prefixed: the packs run inside this function.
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
            _PACKS_WARNED+="$_dp_pack "   # pack_run said what is missing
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
# Cross-cutting configuration files
# ----------------------------------------------------------------------------
#
# These are written here (not in packs) because they span multiple packs
# or are fundamental to the shell experience. Packs install *tools*; this
# section writes *settings*.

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

if [[ "$PACKS_CORE" == true ]]; then
    print_header "Configuring the shell"

    # ~/.zshrc is the one file here that people have already filled: what in their
    # own startup files clashes with the block is said first (read, never run),
    # then the block is written as ever (scripts/lib/shell_clash.sh). No question
    # is asked, so a run without a terminal does the same. --agent-merge comes
    # after the write: tuidev's own install is in place whatever an agent does.
    tuidev_shell_install "$TUIDEV_REPO/configs/zsh/.zshrc" "$WRITE_MODE"
    if $AGENT_MERGE; then
        if [[ "$WRITE_MODE" == adopt-existing ]]; then
            print_info "--agent-merge: nothing to merge under --adopt-existing (tuidev's block is not written into an existing ~/.zshrc)"
        else
            tuidev_shell_agent_merge "$TUIDEV_REPO/configs/zsh/.zshrc"
        fi
    fi
    _install_cross_cutting "$HOME/.config/starship.toml"   "$TUIDEV_REPO/configs/starship/starship.toml"       tuidev-starship

    # tmux.conf (and TPM) belong to `--pack tmux`, Neovim's config to `--pack nvim`,
    # and the Claude Code / Codex configs to `--pack ai-clis`; none is written here.

    # --- zsh completion dirs ---
    # compinit leaves out each dir zsh's compaudit calls insecure (and tuidev
    # check fails on it). After the packs, so the Homebrew completion dirs exist:
    # group and other write off yours, off root's through sudo only where it
    # can't hang, a to-do naming the command for whatever is left, and a note
    # for another user's, which are never changed (lib/completions.sh).
    completions_install_step || true

    # --- Git defaults ---

    tuidev_git_defaults

    # --- Local bin helpers ---
    tuidev_install_notify "$TUIDEV_REPO"
    tuidev_install_prompt_shell || print_warning "$HOME/.local/bin/tuidev-sh not linked (the prompt's pin marks run in sh)"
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
            login_shell_was="$(tuidev_login_shell)"
            if ! chsh -s "$zsh_path"; then
                print_warning "could not change default shell (chsh failed)."
                print_info "Run this yourself when convenient:"
                print_info "    chsh -s $zsh_path"
                print_todo "Make zsh your login shell: chsh -s $zsh_path"
            else
                # Recorded once, so uninstall.sh can print the command that puts it back.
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
# Default theme
# ----------------------------------------------------------------------------
# The shipped starship config selects palette "tuidev", but the palette table
# itself is written by scripts/theme.sh. Without this step every prompt warns
# "Could not find color palette: tuidev" until a theme is applied. Respect an
# already-chosen theme; only seed the default on machines with no theme state.
# Skip seeding when no themed layer (core, ui, tmux, herdr) is selected.
_NEED_THEME=false
if $PACKS_CORE || $PACKS_UI; then
    _NEED_THEME=true
else
    case " ${EXTRA_PACKS[*]-} " in
        *" tmux "*|*" herdr "*) _NEED_THEME=true ;;
    esac
fi
if $_NEED_THEME && [[ "$DRY_RUN" != true && ! -f "$TUIDEV_STATE_DIR/theme" ]]; then
    if ! "$TUIDEV_REPO/scripts/theme.sh" apply tokyo-night; then
        print_warning "could not apply the default theme; run: tuidev theme tokyo-night"
    fi
fi
unset _NEED_THEME

# ----------------------------------------------------------------------------
# Profile manifest
# ----------------------------------------------------------------------------

# Installs are additive: merge with any existing record so a pack-only run
# (./install.sh --pack NAME) doesn't erase what earlier runs installed. Groups
# only ever flip to true; extra_packs is a union; the recorded profile name is
# kept unless --profile was passed this run.
#
# excluded_packs: a recorded exclusion stays until a run installs that pack.
# A run of a profile (the same or another one) keeps only those its selection
# has, and those that keep a pack the record still lists (extra_packs, a
# group) out of tuidev check and update; so a switch drops the old profile's
# exclusions that mean nothing now. A pack-only run keeps them all. A
# --without is recorded only for a pack this run selected (_SELECTED): one
# that left nothing out changes nothing.
# suggest_key: kept as recorded unless this run chose one (_resolve_suggest_key).
# A dry run says what it would record, and writes nothing.
# shellcheck disable=SC2034  # profile.sh globals, read by tuidev_profile_write
_write_profile() {
    load_tuidev_profile || true   # resets the globals when there is no record
    local by_profile=false
    [[ -z "$PROFILE" ]] || by_profile=true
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
    for p in ${BUNDLES_SELECTED[@]+"${BUNDLES_SELECTED[@]}"}; do
        case " $TUIDEV_BUNDLES " in
            *" $p "*) ;;
            *) TUIDEV_BUNDLES="${TUIDEV_BUNDLES:+$TUIDEV_BUNDLES }$p" ;;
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
        if $by_profile; then
            case "$_SELECTED" in
                *" $ex "*) ;;
                *) case "$ex" in
                       remote)  $TUIDEV_PACK_REMOTE  || continue ;;
                       sandbox) $TUIDEV_PACK_SANDBOX || continue ;;
                       ui)      $TUIDEV_PACK_UI      || continue ;;
                       extras)  $TUIDEV_PACK_EXTRAS  || continue ;;
                       *)       case " $TUIDEV_EXTRA_PACKS " in *" $ex "*) ;; *) continue ;; esac ;;
                   esac ;;
            esac
        fi
        kept="${kept:+$kept }$ex"
    done
    for p in ${WITHOUT_PACKS[@]+"${WITHOUT_PACKS[@]}"}; do
        case "${_SELECTED:- }" in *" $p "*) ;; *) continue ;; esac
        case " $kept " in *" $p "*) ;; *) kept="${kept:+$kept }$p" ;; esac
    done
    TUIDEV_EXCLUDED_PACKS="$kept"
    # The recorded suggestion key stays (the load above read it) unless this
    # run chose one: a re-run, a profile switch and a pack-only run keep it.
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

# Shell-sourceable env file: the zsh helpers (tui-update, …) read this to
# locate the repo, and the managed ~/.zshrc reads TUIDEV_SUGGEST_KEY from it.
# Written from the profile just written, so the two never disagree.
_write_env() {
    {
        echo "# Auto-generated by install.sh — do not edit by hand."
        echo "export TUIDEV_REPO=\"$TUIDEV_REPO\""
        echo "export TUIDEV_PROFILE=\"$TUIDEV_PROFILE_NAME\""
        echo "export TUIDEV_SUGGEST_KEY=\"${TUIDEV_PROFILE_SUGGEST_KEY:-right}\""
    } > "$TUIDEV_ENV_FILE_DEFAULT"
    print_success "shell env written: $TUIDEV_ENV_FILE_DEFAULT"
}

if [[ "$DRY_RUN" != true ]]; then
    _write_profile
    _write_env
    tuidev_manifest_record profile "$TUIDEV_PROFILE_NAME"
    for _b in ${BUNDLES_SELECTED[@]+"${BUNDLES_SELECTED[@]}"}; do
        tuidev_manifest_record bundle "$_b"
    done
    unset _b
else
    _write_profile   # what it would record; writes nothing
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
        # The items hold a literal "~/" (tuidev_pretty_path): the tilde in
        # each pattern is quoted, or the shell expands it to $HOME.
        case "$line" in
            */.local/lib/tuidev/agents/*)        label="~/.local/lib/tuidev/agents/*" ;;
            */.local/lib/tuidev/herdr-plugins/*) label="herdr tuidev.link plugin" ;;
            "~"/.config/nvim/*)                  label="~/.config/nvim/*" ;;
            "~"/.claude/agents/*)                label="~/.claude/agents/*" ;;
            "~"/.codex/agents/*)                 label="~/.codex/agents/*" ;;
            "~"/.claude/skills/*)                label="~/.claude/skills/*" ;;
            "~"/.agents/skills/*)                label="~/.agents/skills/*" ;;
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

# _landed PACK [CMD] — may the summary speak of PACK as in place? A dry run
# describes the plan: PACK was planned. A real run: PACK ran and CMD is on
# PATH now (a pack that gave up, such as herdr without its binary, returns 0
# after a TODO), or, with no CMD, PACK ran without a warning.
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
    if _landed herdr herdr; then
        echo "  - herdr keeps agent panes running across disconnects with a live sidebar (ctrl+b prefix)."
    fi
    # The cooling pack finishes cleanly with no daemon on an Intel or a
    # fanless Mac: speak of fan control only where its LaunchDaemon is (a
    # dry run: where it could be).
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
# _print_next_steps — the quick-start lines: the always-steps, then one per
# pack that is in place (a dry run: planned), then the offers.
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
    # One line, always when core is included: which key takes zsh's grey suggestion.
    case "${_PLANNED_PACKS:-}" in
        *" core "*)
            if [[ "${SUGGEST_KEY_ACTIVE:-right}" == tab ]]; then
                printf '%b\n' "  - Grey suggestion:     ${YELLOW}Tab${NC} accepts it (and completes when none shows); Right arrow too   |   ${YELLOW}tuidev install --suggest-key right${NC}  gives Tab back to completion"
            else
                printf '%b\n' "  - Grey suggestion:     ${YELLOW}Right arrow${NC} accepts it, Tab completes   |   ${YELLOW}tuidev install --suggest-key tab${NC}  makes Tab accept it"
            fi ;;
    esac
    # Lines of the user's own that clash with the block (listed under
    # "Configuring the shell"): the command --agent-merge wrote a prompt for
    # (or, with no agent CLI on PATH, the prompt file), else the offer of it.
    # Never started from here (scripts/lib/agent_handoff.sh, print only).
    if [[ -n "${TUIDEV_SHELL_MERGE_CMD:-}" ]]; then
        printf '%b\n' "  - Your zshrc lines:    ${YELLOW}${TUIDEV_SHELL_MERGE_CMD}${NC}  (no flags: it follows its own permission settings; the prompt has it show each diff and wait for your yes)"
    elif [[ -n "${TUIDEV_SHELL_MERGE_FILE:-}" ]]; then
        printf '%b\n' "  - Your zshrc lines:    the prompt for an agent is in ${YELLOW}$(tuidev_pretty_path "$TUIDEV_SHELL_MERGE_FILE")${NC}  (no claude or codex on PATH: paste it into the agent you use)"
    elif [[ "${TUIDEV_SHELL_COUNT:-0}" -gt 0 && "${AGENT_MERGE:-false}" != true ]]; then
        printf '%b\n' "  - Your zshrc lines:    ${TUIDEV_SHELL_COUNT} meet tuidev's block (listed above)   |   ${YELLOW}tuidev install --agent-merge${NC}  writes a prompt for Claude Code or Codex to sort them out with you"
    fi
    if _landed monitoring agents; then
        printf '%b\n' "  - Monitor agents:      ${YELLOW}agents${NC}   |   ${YELLOW}agents board${NC}   |   ${YELLOW}agents watch${NC}"
    fi
    if _landed herdr herdr; then
        printf '%b\n' "  - Agent multiplexer:   ${YELLOW}herdr${NC}  (ctrl+b a palette, ctrl+b space board, ctrl+b m map)"
    fi
    if _landed tmux tmux; then
        printf '%b\n' "  - Durable sessions:    ${YELLOW}t NAME${NC}  (attach or create)   |   ${YELLOW}tls${NC}  (list sessions)"
    fi
    if is_macos && _landed sandbox sbx; then
        printf '%b\n' "  - Seatbelt sandbox:    ${YELLOW}sbx -- CMD${NC}  (run any command under strict policy)"
    fi
    if is_macos && _landed ui; then
        printf '%b\n' "  - Terminal & windows:  ${YELLOW}Ghostty${NC} (Cmd+Shift+, reloads config)   |   ${YELLOW}Rectangle${NC}"
    fi
    # An offer, not a step this run left undone: it stays out of the numbered
    # list, and is not made to a machine that left ai-clis out on purpose.
    case "$_PLANNED_PACKS ${WITHOUT_PACKS[*]-} " in
        *" ai-clis "*) ;;
        *) printf '%b\n' "  - Agents, sandboxed:   ${YELLOW}tuidev install --pack ai-clis${NC}  adds the Claude Code and Codex configs" ;;
    esac
    if [[ "$DRY_RUN" != true && "$NO_CHECK" != true && $POST_CHECK_RC -ne 0 ]]; then
        printf '%b\n' "  - Fix check items:     ${YELLOW}tuidev check --fix${NC}  repairs what it safely can; ${YELLOW}tuidev check${NC} shows every probe"
    fi
}
_print_next_steps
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
