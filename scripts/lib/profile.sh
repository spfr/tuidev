#!/bin/bash
# The globals defined below are the lib's public interface; consumers read
# them after calling load_tuidev_profile. Shellcheck would flag each one
# as unused from the lib's local perspective, which is wrong.
# shellcheck disable=SC2034
#
# scripts/lib/profile.sh - single source of truth for ~/.config/tuidev/profile (v4).
#
# Sources ui.sh itself. Idempotent. bash 3.2-clean.
#
# Exposes:
#   load_tuidev_profile [PATH]              read the v4 profile into globals
#   tuidev_profile_write [PATH]             write those globals back (atomic)
#   tuidev_profile_add_pack PACK [PATH]     edit packs= in place
#   tuidev_profile_remove_pack PACK [PATH]  (other lines untouched)
#   tuidev_profile_add_bundle BUNDLE [PATH] edit bundles= in place
#   tuidev_profile_remove_bundle BUNDLE [PATH] (other lines untouched)
#   tuidev_active_packs                     packs minus excluded_packs, one per line
#   tuidev_has_pack NAME                    true when NAME is active
#   tuidev_is_excluded NAME                 NAME is in excluded_packs (--without)
#   tuidev_is_valid_bundle NAME
#   tuidev_is_valid_pack NAME
#   tuidev_is_excludable_pack NAME          any valid pack
#   tuidev_is_valid_suggest_key VALUE       right or tab (--suggest-key)
#   tuidev_bundle_summary NAME
#   tuidev_bundle_packs NAME                one per line
#   tuidev_bundle_flags NAME                one line
#   tuidev_pack_summary NAME
#   tuidev_pack_tag NAME
#   tuidev_pack_blurb NAME
#
# Globals populated (always reset, even on missing manifest):
#   TUIDEV_PROFILE_VERSION       "4" or ""
#   TUIDEV_BUNDLES               space-separated string of bundle names
#   TUIDEV_BUNDLES_ARR           array form of the above
#   TUIDEV_PACKS                 space-separated string of pack names
#   TUIDEV_PACKS_ARR             array form of the above
#   TUIDEV_EXCLUDED_PACKS        space-separated string of packs opted out (--without)
#   TUIDEV_EXCLUDED_PACKS_ARR    array form of the above
#   TUIDEV_PROFILE_SUGGEST_KEY   "right" | "tab" | ""
#   TUIDEV_PROFILE_INSTALLED_AT  ISO 8601 timestamp from installer
#   TUIDEV_PROFILE_REPO          repo path recorded at install time
#   TUIDEV_PROFILE_FOUND         true if the manifest file was read
#
# Also exports TUIDEV_REPO from the manifest's repo= path, when TUIDEV_REPO is
# unset and that directory still exists.
#
# Manifest format (written by install.sh):
#   version=4
#   bundles=care guard
#   packs=monitoring cooling sandbox secret ai-clis release-age ci
#   excluded_packs=cooling      # omitted when empty
#   suggest_key=right           # omitted when unset
#   installed_at=2026-12-28T00:00:00Z
#   repo=/path/to/tuidev

if [[ -n "${_TUIDEV_PROFILE_LIB_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_PROFILE_LIB_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"

TUIDEV_PROFILE_FILE_DEFAULT="$TUIDEV_STATE_DIR/profile"
TUIDEV_ENV_FILE_DEFAULT="$TUIDEV_STATE_DIR/env"

# Valid bundle names — job-based groups selectable via --bundle NAME.
TUIDEV_VALID_BUNDLES=(care guard server shell)
TUIDEV_PRIMARY_BUNDLES=(care guard server shell)

# All 13 packs — every one lives at scripts/install/packs/<name>.sh.
TUIDEV_VALID_PACKS=(monitoring cooling sandbox secret ai-clis release-age ci sandbox-container remote tmux core ui fnm)

# Plain-English one-line description for every bundle.
tuidev_bundle_summary() {
    case "$1" in
        care)   echo "Mac / workstation care: agent monitor & memory guard, Apple Silicon fan control (no shell changes)" ;;
        guard)  echo "Security & sandbox guard: Seatbelt sbx (macOS), secret, Claude Code & Codex sandboxes, 3-day release-age, CI checks (no shell changes)" ;;
        server) echo "Always-on / headless server: Tailscale, mosh, SSH, Seatbelt (macOS), tmux durable sessions, agent monitor (no shell changes)" ;;
        shell)  echo "Modern shell + desktop: zsh, Starship, modern CLI tools, Ghostty (macOS), secret, fnm (Node)" ;;
        *)      echo "" ;;
    esac
}

# Print the pack names belonging to bundle NAME, one per line.
tuidev_bundle_packs() {
    case "$1" in
        care)   printf '%s\n' monitoring cooling ;;
        guard)  printf '%s\n' sandbox secret ai-clis release-age ci ;;
        server) printf '%s\n' remote sandbox tmux monitoring ;;
        shell)  printf '%s\n' core ui fnm ;;
        *)      return 1 ;;
    esac
}

# Print the canonical install.sh flags for bundle NAME on one line.
tuidev_bundle_flags() {
    case "$1" in
        care)   echo "--pack monitoring --pack cooling" ;;
        guard)  echo "--pack sandbox --pack secret --pack ai-clis --pack release-age --pack ci" ;;
        server) echo "--pack remote --pack sandbox --pack tmux --pack monitoring" ;;
        shell)  echo "--pack core --pack ui --pack fnm" ;;
        *)      return 1 ;;
    esac
}

# True when NAME is one of the valid bundles.
tuidev_is_valid_bundle() {
    local b
    for b in "${TUIDEV_VALID_BUNDLES[@]}"; do
        [[ "$1" == "$b" ]] && return 0
    done
    return 1
}

# Plain-English one-line description for every pack.
# Shared by install.sh's chooser, --list-packs, and docs/tests.
tuidev_pack_summary() {
    case "$1" in
        monitoring)        echo "agents CLI/limits/reports, memory guard, sampler, bottom, SwiftBar menu bar & clickable alerts (macOS)" ;;
        cooling)           echo "Apple Silicon fan daemon built with swiftc; keeps MacBooks cool under agent load (asks for sudo once)" ;;
        sandbox)           echo "Seatbelt profiles and the sbx wrapper to keep commands away from your keys (macOS only)" ;;
        secret)            echo "OS secret-store CLI (bin/secret -> ~/.local/bin/secret) for API tokens instead of dotfiles" ;;
        ai-clis)           echo "Claude Code and Codex sandbox settings + git/gh write prompts (configures CLIs, does not install them)" ;;
        release-age)       echo "3-day minimum release age for npm, bun and uv to block freshly hijacked packages" ;;
        ci)                echo "Pre-commit workflow & secret scanners: actionlint, zizmor, betterleaks" ;;
        sandbox-container) echo "Tier 2 container sandbox (uses Apple container, Podman, or Docker)" ;;
        remote)            echo "Tailscale, mosh, SSH client config, and sshd hardening snippets" ;;
        tmux)              echo "tmux + TPM (tmux-resurrect, tmux-continuum) for durable terminal sessions" ;;
        core)              echo "zsh, Starship prompt, modern CLI tools (rg, fd, fzf, bat, eza, delta, gh, jq, yq, zoxide), Ghostty (macOS), secret" ;;
        ui)                echo "Ghostty terminal configuration (macOS only)" ;;
        fnm)               echo "Fast Node Manager (fnm) + latest LTS Node, auto-switching on cd" ;;
        *)                 echo "" ;;
    esac
}

# Short category/platform tag for the interactive toggle wizard.
tuidev_pack_tag() {
    case "$1" in
        monitoring)        echo "agents" ;;
        cooling)           echo "Apple Silicon · sudo" ;;
        sandbox)           echo "macOS" ;;
        secret)            echo "security" ;;
        ai-clis)           echo "agents" ;;
        release-age)       echo "security" ;;
        ci)                echo "git checks" ;;
        sandbox-container) echo "containers" ;;
        remote)            echo "SSH/VPN" ;;
        tmux)              echo "mux" ;;
        core)              echo "shell" ;;
        ui)                echo "macOS" ;;
        fnm)               echo "Node" ;;
        *)                 echo "" ;;
    esac
}

# Crisp 1-line explanation + when-to-skip guidance for the interactive toggle wizard.
tuidev_pack_blurb() {
    case "$1" in
        monitoring)        echo "agents CLI/limits/reports, memory guard, sampler & SwiftBar menu bar" ;;
        cooling)           echo "Apple Silicon fan control under agent load (asks for sudo once)" ;;
        sandbox)           echo "Seatbelt profiles + sbx wrapper to keep commands off keys (macOS only)" ;;
        secret)            echo "Store API tokens in the OS keychain/keyring instead of plaintext dotfiles" ;;
        ai-clis)           echo "Claude Code & Codex sandbox settings + git/gh write prompts" ;;
        release-age)       echo "3-day minimum release age for npm, bun & uv against hijacked packages" ;;
        ci)                echo "Pre-commit workflow & secret scanners: actionlint, zizmor, betterleaks" ;;
        sandbox-container) echo "Tier 2 container sandbox (Apple container, Podman, or Docker)" ;;
        remote)            echo "Tailscale, mosh & SSH config (skip on single-machine setups)" ;;
        tmux)              echo "Durable terminal sessions + TPM (skip if Ghostty tabs are enough)" ;;
        core)              echo "zsh, Starship, modern CLIs (rg, fd, fzf, delta, gh, jq), Ghostty (macOS), secret" ;;
        ui)                echo "Ghostty terminal configuration (macOS only)" ;;
        fnm)               echo "Fast Node Manager + latest LTS Node, auto-switching on cd" ;;
        *)                 echo "" ;;
    esac
}

# True when NAME is a valid pack.
tuidev_is_valid_pack() {
    local p
    for p in "${TUIDEV_VALID_PACKS[@]}"; do
        [[ "$1" == "$p" ]] && return 0
    done
    return 1
}

# True when NAME can be opted out via --without NAME (any valid pack).
tuidev_is_excludable_pack() {
    tuidev_is_valid_pack "$1"
}

# True if VALUE names a key for --suggest-key / suggest_key=.
tuidev_is_valid_suggest_key() {
    case "$1" in right|tab) return 0 ;; esac
    return 1
}

load_tuidev_profile() {
    local file="${1:-$TUIDEV_PROFILE_FILE_DEFAULT}"

    # Always reset so repeated calls reflect the current file state.
    TUIDEV_PROFILE_VERSION=""
    TUIDEV_BUNDLES=""
    TUIDEV_BUNDLES_ARR=()
    TUIDEV_PACKS=""
    TUIDEV_PACKS_ARR=()
    TUIDEV_EXCLUDED_PACKS=""
    TUIDEV_EXCLUDED_PACKS_ARR=()
    TUIDEV_PROFILE_SUGGEST_KEY=""
    TUIDEV_PROFILE_INSTALLED_AT=""
    TUIDEV_PROFILE_REPO=""
    TUIDEV_PROFILE_FOUND=false

    if [[ ! -f "$file" ]]; then
        return 1
    fi
    TUIDEV_PROFILE_FOUND=true

    local line key value
    while IFS= read -r line || [[ -n "$line" ]]; do
        # Strip comments + surrounding whitespace.
        line="${line%%#*}"
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        [[ -z "$line" ]] && continue

        if [[ "$line" == *=* ]]; then
            key="${line%%=*}"
            value="${line#*=}"
        else
            continue
        fi

        # Trim field whitespace.
        key="${key#"${key%%[![:space:]]*}"}"
        key="${key%"${key##*[![:space:]]}"}"
        value="${value#"${value%%[![:space:]]*}"}"
        value="${value%"${value##*[![:space:]]}"}"

        # Strip surrounding quotes.
        if [[ ${#value} -ge 2 ]] && [[ "${value:0:1}" == "${value: -1}" ]] \
            && [[ "${value:0:1}" == '"' || "${value:0:1}" == "'" ]]; then
            value="${value:1:${#value}-2}"
        fi

        case "$key" in
            version)       TUIDEV_PROFILE_VERSION="$value" ;;
            bundles)
                TUIDEV_BUNDLES="${value//,/ }"
                # shellcheck disable=SC2206
                TUIDEV_BUNDLES_ARR=($TUIDEV_BUNDLES)
                ;;
            packs)
                TUIDEV_PACKS="${value//,/ }"
                # shellcheck disable=SC2206
                TUIDEV_PACKS_ARR=($TUIDEV_PACKS)
                ;;
            excluded_packs)
                TUIDEV_EXCLUDED_PACKS="${value//,/ }"
                # shellcheck disable=SC2206
                TUIDEV_EXCLUDED_PACKS_ARR=($TUIDEV_EXCLUDED_PACKS)
                ;;
            suggest_key)
                ! tuidev_is_valid_suggest_key "$value" || TUIDEV_PROFILE_SUGGEST_KEY="$value"
                ;;
            installed_at)  TUIDEV_PROFILE_INSTALLED_AT="$value" ;;
            repo)
                TUIDEV_PROFILE_REPO="$value"
                # Only fills a gap: install.sh's own root (already set) must
                # win, or a moved checkout's old path is written back forever.
                [[ -z "${TUIDEV_REPO:-}" && -d "$value" ]] && export TUIDEV_REPO="$value"
                ;;
        esac
    done < "$file"

    return 0
}

# True when the loaded profile records NAME in excluded_packs (`--without NAME`).
tuidev_is_excluded() {
    [[ -n "$1" ]] || return 1
    case " ${TUIDEV_EXCLUDED_PACKS:-} " in *" $1 "*) return 0 ;; esac
    return 1
}

# Print the set of active packs for the loaded profile, one per line:
# packs minus any pack in excluded_packs (deduplicated).
tuidev_active_packs() {
    local p seen=" "
    # ${arr[@]+...}: bash 3.2 under `set -u` rejects an empty "${arr[@]}".
    for p in ${TUIDEV_PACKS_ARR[@]+"${TUIDEV_PACKS_ARR[@]}"}; do
        [[ -n "$p" ]] || continue
        tuidev_is_excluded "$p" && continue
        case "$seen" in *" $p "*) continue ;; esac
        seen+="$p "
        echo "$p"
    done
    return 0
}

# True when NAME is currently active (in packs and not excluded).
tuidev_has_pack() {
    local name="$1" p
    [[ -n "$name" ]] || return 1
    tuidev_is_excluded "$name" && return 1
    for p in ${TUIDEV_PACKS_ARR[@]+"${TUIDEV_PACKS_ARR[@]}"}; do
        [[ "$p" == "$name" ]] && return 0
    done
    return 1
}

# Writes the v4 profile globals back out atomically (no-op under DRY_RUN).
tuidev_profile_write() {
    local file="${1:-$TUIDEV_PROFILE_FILE_DEFAULT}"
    if [[ "$DRY_RUN" == true ]]; then
        print_info "[DRY RUN] would write profile manifest $file"
        return 0
    fi
    mkdir -p "$(dirname "$file")" || return 1
    local tmp
    tmp="$(mktemp "${TMPDIR:-/tmp}/tuidev-profile.XXXXXX")" || return 1
    {
        echo "version=4"
        [[ -z "$TUIDEV_BUNDLES" ]] || echo "bundles=$TUIDEV_BUNDLES"
        echo "packs=$TUIDEV_PACKS"
        [[ -z "$TUIDEV_EXCLUDED_PACKS" ]] || echo "excluded_packs=$TUIDEV_EXCLUDED_PACKS"
        [[ -z "${TUIDEV_PROFILE_SUGGEST_KEY:-}" ]] || echo "suggest_key=$TUIDEV_PROFILE_SUGGEST_KEY"
        echo "installed_at=$TUIDEV_PROFILE_INSTALLED_AT"
        echo "repo=$TUIDEV_PROFILE_REPO"
    } > "$tmp" && mv "$tmp" "$file"
}

# _tuidev_profile_set_packs FILE LIST — rewrite only the first packs= line
# (appending one if absent); every other line is kept byte-for-byte.
_tuidev_profile_set_packs() {
    local file="$1" list="$2" tmp
    tmp="$(mktemp "${TMPDIR:-/tmp}/tuidev-profile.XXXXXX")" || return 2
    awk -v v="$list" '
        /^packs=/ && !done { print "packs=" v; done=1; next }
        { print }
        END { if (!done) print "packs=" v }
    ' "$file" > "$tmp" && cat "$tmp" > "$file"
    local rc=$?
    rm -f "$tmp"
    return $rc
}

# Appends PACK to packs=. Exit 0 = added, 1 = already recorded, 2 = error.
tuidev_profile_add_pack() {
    local pack="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}"
    [[ -f "$file" ]] || return 2
    load_tuidev_profile "$file" || return 2
    local p
    for p in ${TUIDEV_PACKS_ARR[@]+"${TUIDEV_PACKS_ARR[@]}"}; do
        [[ "$p" == "$pack" ]] && return 1
    done
    _tuidev_profile_set_packs "$file" "${TUIDEV_PACKS:+$TUIDEV_PACKS }$pack" || return 2
}

# Drops PACK from packs=. Exit 0 = removed, 1 = not recorded, 2 = error.
tuidev_profile_remove_pack() {
    local pack="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}"
    [[ -f "$file" ]] || return 2
    load_tuidev_profile "$file" || return 2
    local p kept="" found=false
    for p in ${TUIDEV_PACKS_ARR[@]+"${TUIDEV_PACKS_ARR[@]}"}; do
        if [[ "$p" == "$pack" ]]; then found=true; else kept="${kept:+$kept }$p"; fi
    done
    $found || return 1
    _tuidev_profile_set_packs "$file" "$kept" || return 2
}

# _tuidev_profile_set_bundles FILE LIST — rewrite only the first bundles= line
# (omitting it when empty); every other line is kept byte-for-byte.
_tuidev_profile_set_bundles() {
    local file="$1" list="$2" tmp
    tmp="$(mktemp "${TMPDIR:-/tmp}/tuidev-profile.XXXXXX")" || return 2
    awk -v v="$list" '
        /^bundles=/ {
            if (!done && v != "") { print "bundles=" v; done=1 }
            next
        }
        { print }
        END { if (!done && v != "") print "bundles=" v }
    ' "$file" > "$tmp" && cat "$tmp" > "$file"
    local rc=$?
    rm -f "$tmp"
    return $rc
}

# Appends BUNDLE to bundles=. Exit 0 = added, 1 = already recorded, 2 = error.
tuidev_profile_add_bundle() {
    local bundle="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}"
    [[ -f "$file" ]] || return 2
    load_tuidev_profile "$file" || return 2
    local b
    for b in ${TUIDEV_BUNDLES_ARR[@]+"${TUIDEV_BUNDLES_ARR[@]}"}; do
        [[ "$b" == "$bundle" ]] && return 1
    done
    _tuidev_profile_set_bundles "$file" "${TUIDEV_BUNDLES:+$TUIDEV_BUNDLES }$bundle" || return 2
}

# Drops BUNDLE from bundles= (omits line when empty). Exit 0 = removed, 1 = not recorded, 2 = error.
tuidev_profile_remove_bundle() {
    local bundle="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}"
    [[ -f "$file" ]] || return 2
    load_tuidev_profile "$file" || return 2
    local b kept="" found=false
    for b in ${TUIDEV_BUNDLES_ARR[@]+"${TUIDEV_BUNDLES_ARR[@]}"}; do
        if [[ "$b" == "$bundle" ]]; then found=true; else kept="${kept:+$kept }$b"; fi
    done
    $found || return 1
    _tuidev_profile_set_bundles "$file" "$kept" || return 2
}
