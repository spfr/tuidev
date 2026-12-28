#!/bin/bash
# The globals defined below are the lib's public interface; consumers read
# them after calling load_tuidev_profile. Shellcheck would flag each one
# as unused from the lib's local perspective, which is wrong.
# shellcheck disable=SC2034
#
# scripts/lib/profile.sh - single source of truth for ~/.config/tuidev/profile.
#
# Sources ui.sh itself. Idempotent.
#
# Exposes:
#   load_tuidev_profile [PATH]        read the profile manifest into globals
#   tuidev_profile_write [PATH]       write those globals back (atomic)
#   tuidev_profile_add_pack PACK [PATH]     edit extra_packs in place
#   tuidev_profile_remove_pack PACK [PATH]  (other lines untouched)
#   tuidev_profile_add_bundle BUNDLE [PATH]    edit bundles in place
#   tuidev_profile_remove_bundle BUNDLE [PATH] (other lines untouched)
#   tuidev_extra_packs [PROFILE]      optional packs (remote implies tmux),
#                                     minus excluded_packs
#   tuidev_active_packs               built-in + optional packs, one per line,
#                                     minus excluded_packs
#   tuidev_is_excluded NAME           NAME is in excluded_packs (--without)
#   tuidev_is_valid_profile NAME / tuidev_is_valid_pack NAME
#   tuidev_is_valid_bundle NAME / tuidev_bundle_summary NAME
#   tuidev_bundle_packs NAME / tuidev_bundle_flags NAME
#   tuidev_is_valid_suggest_key VALUE right or tab (--suggest-key)
#
# Globals populated (always reset, even on missing manifest):
#   TUIDEV_PROFILE_NAME      "minimal" | "desktop" | "remote" | "full" | "custom" | ""
#   TUIDEV_PACK_CORE         true|false   — core pack enabled
#   TUIDEV_PACK_REMOTE       true|false   — remote pack enabled
#   TUIDEV_PACK_SANDBOX      true|false   — sandbox pack enabled
#   TUIDEV_PACK_UI           true|false   — ui pack enabled
#   TUIDEV_PACK_EXTRAS       true|false   — extras pack enabled
#   TUIDEV_EXTRA_PACKS       space-separated string of optional pack names
#   TUIDEV_EXTRA_PACKS_ARR   array form of the above
#   TUIDEV_EXCLUDED_PACKS    space-separated string of packs opted out (--without)
#   TUIDEV_EXCLUDED_PACKS_ARR array form of the above
#   TUIDEV_BUNDLES           space-separated string of bundle names
#   TUIDEV_BUNDLES_ARR       array form of the above
#   TUIDEV_PROFILE_SUGGEST_KEY   "right" | "tab" | "" — the key that accepts
#                            zsh's grey suggestion; "" (no line, or a value
#                            that is neither) means right, and never asked
#   TUIDEV_PROFILE_INSTALLED_AT  ISO 8601 timestamp from installer
#   TUIDEV_PROFILE_REPO      repo path recorded at install time
#   TUIDEV_PROFILE_FOUND     true if the manifest file was read
#
# Also exports TUIDEV_REPO from the manifest's repo= path, when TUIDEV_REPO is
# unset and that directory still exists.
#
# Manifest format (written by install.sh):
#   profile=desktop
#   core=true
#   remote=false
#   sandbox=true
#   ui=true
#   extras=false
#   extra_packs=herdr tmux
#   excluded_packs=cooling       (only when a run used --without)
#   suggest_key=tab              (only once chosen: --suggest-key, or the
#                                installer's question at a terminal)
#   bundles=care guard           (only when a run used --bundle)
#   installed_at=2026-04-14T18:51:20Z
#   repo=/path/to/mactui_setup

if [[ -n "${_TUIDEV_PROFILE_LIB_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_PROFILE_LIB_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"

TUIDEV_PROFILE_FILE_DEFAULT="$TUIDEV_STATE_DIR/profile"
TUIDEV_ENV_FILE_DEFAULT="$TUIDEV_STATE_DIR/env"

# Valid bundle names — job-based groups selectable via --bundle NAME.
TUIDEV_VALID_BUNDLES=(care guard server shell fleet)
# Primary bundles highlighted first in the interactive chooser.
TUIDEV_PRIMARY_BUNDLES=(care guard server shell)

# Valid profile names — shared across install/update/health/test. One place.
TUIDEV_VALID_PROFILES=(minimal desktop remote full)
# The optional packs --profile full adds to desktop + remote + extras: all of
# them, so full is everything tuidev ships.
TUIDEV_FULL_PACKS="ai-clis orchestration monitoring cooling herdr herdr-core tmux nvim vim hunk fnm release-age ci sandbox-container secret"

# Valid pack names (non-profile packs exposed via --pack NAME).
TUIDEV_VALID_PACKS=(ai-clis orchestration nvim vim tmux herdr herdr-core sandbox-container fnm hunk monitoring cooling release-age ci secret)

# Plain-English one-line description for every bundle.
tuidev_bundle_summary() {
    case "$1" in
        care)   echo "Mac / workstation care: agent monitor & memory guard, Apple Silicon fan control (no shell changes)" ;;
        guard)  echo "Security & sandbox guard: Seatbelt sbx (macOS), secret, Claude Code & Codex sandboxes, 3-day release-age, CI checks (no shell changes)" ;;
        server) echo "Always-on / headless server: Tailscale, mosh, SSH, Seatbelt (macOS), tmux durable sessions, agent monitor (no shell changes)" ;;
        shell)  echo "Modern shell + desktop: zsh, Starship, modern CLI tools, Ghostty & Rectangle (macOS), secret" ;;
        fleet)  echo "Multi-agent fleet: agent monitor, Herdr multiplexer, phone app (herdr-core), orchestration (no shell changes)" ;;
        *)      echo "" ;;
    esac
}

# Print the pack names belonging to bundle NAME, one per line.
tuidev_bundle_packs() {
    case "$1" in
        care)   printf '%s\n' monitoring cooling ;;
        guard)  printf '%s\n' sandbox secret ai-clis release-age ci ;;
        server) printf '%s\n' remote sandbox tmux monitoring ;;
        shell)  printf '%s\n' core ui ;;
        fleet)  printf '%s\n' monitoring herdr herdr-core orchestration ;;
        *)      return 1 ;;
    esac
}

# Print the canonical install.sh flags for bundle NAME on one line.
tuidev_bundle_flags() {
    case "$1" in
        care)   echo "--pack monitoring --pack cooling" ;;
        guard)  echo "--sandbox --pack secret --pack ai-clis --pack release-age --pack ci" ;;
        server) echo "--remote --sandbox --pack tmux --pack monitoring" ;;
        shell)  echo "--core --ui" ;;
        fleet)  echo "--pack monitoring --pack herdr --pack herdr-core --pack orchestration" ;;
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

# Plain-English one-line description for every built-in and optional pack.
# Shared by install.sh's chooser, --list-packs, and docs/tests.
tuidev_pack_summary() {
    case "$1" in
        core)              echo "zsh, Starship prompt, modern CLI tools (rg, fd, fzf, bat, eza, delta, gh, jq, yq, zoxide), Ghostty (macOS), secret" ;;
        ui)                echo "Ghostty config and Rectangle window manager (macOS only)" ;;
        sandbox)           echo "Seatbelt profiles and the sbx wrapper to keep commands away from your keys (macOS only)" ;;
        remote)            echo "Tailscale, mosh, SSH client config, and sshd hardening snippets" ;;
        extras)            echo "Quality-of-life CLIs: lazygit, uv, atuin, glow, dust, broot, hyperfine, procs, tealdeer, tokei, xh" ;;
        ai-clis)           echo "Claude Code and Codex sandbox settings + git/gh write prompts (configures CLIs, does not install them)" ;;
        orchestration)     echo "Multi-agent orchestration policy, tiered subagents, and delegation skill for Claude Code and Codex" ;;
        monitoring)        echo "agents CLI/board/reports, memory guard, sampler, link watcher, bottom, SwiftBar menu bar & clickable alerts (macOS)" ;;
        cooling)           echo "Apple Silicon fan daemon built with swiftc; keeps MacBooks cool under agent load (asks for sudo once)" ;;
        herdr)             echo "Herdr agent-aware terminal multiplexer + tuidev.link plugin (cross-machine sidebar, popups, Ctrl-click links)" ;;
        herdr-core)        echo "Reach your agents from Herdr's iOS/Android phone app (keeps herdr-core running at login)" ;;
        tmux)              echo "tmux + TPM (tmux-resurrect, tmux-continuum) for durable terminal sessions" ;;
        fnm)               echo "Fast Node Manager (fnm) + latest LTS Node, auto-switching on cd" ;;
        nvim)              echo "Neovim + tuidev's LazyVim terminal editor config" ;;
        vim)               echo "Plain Vim with a lightweight zero-plugin vimrc (alternative to nvim for servers)" ;;
        hunk)              echo "Review-first terminal diff viewer for agent-written changesets (Homebrew)" ;;
        ci)                echo "Pre-commit workflow & secret scanners: actionlint, zizmor, betterleaks" ;;
        release-age)       echo "3-day minimum release age for npm, bun and uv to block freshly hijacked packages" ;;
        secret)            echo "OS secret-store CLI (bin/secret -> ~/.local/bin/secret) for API tokens instead of dotfiles" ;;
        sandbox-container) echo "Tier 2 container sandbox (uses Apple container, Podman, or Docker)" ;;
        *)                 echo "" ;;
    esac
}

# Plain-English one-line description for each profile.
tuidev_profile_summary() {
    case "$1" in
        full)    echo "Complete agent workstation: core, ui, sandbox, remote, extras + every optional pack (Herdr and its phone app included)" ;;
        desktop) echo "macOS desktop baseline: core, ui (Ghostty, Rectangle), sandbox (sbx)" ;;
        remote)  echo "Always-on / headless box: core, remote (Tailscale, mosh, SSH), sandbox (macOS), tmux" ;;
        minimal) echo "Terminal layer only: core (zsh, Starship, CLI tools, secret)" ;;
        *)       echo "" ;;
    esac
}

# Short category/platform tag for the interactive toggle wizard.
tuidev_pack_tag() {
    case "$1" in
        core)              echo "always on" ;;
        ui)                echo "macOS" ;;
        sandbox)           echo "macOS" ;;
        remote)            echo "SSH/VPN" ;;
        extras)            echo "CLIs" ;;
        ai-clis)           echo "agents" ;;
        orchestration)     echo "agents" ;;
        monitoring)        echo "agents" ;;
        herdr)             echo "agents · mux" ;;
        herdr-core)        echo "phone app" ;;
        cooling)           echo "Apple Silicon · sudo" ;;
        tmux)              echo "mux" ;;
        fnm)               echo "Node" ;;
        release-age)       echo "security" ;;
        secret)            echo "security" ;;
        ci)                echo "git checks" ;;
        nvim)              echo "editor" ;;
        vim)               echo "editor" ;;
        hunk)              echo "diff" ;;
        sandbox-container) echo "containers" ;;
        *)                 echo "" ;;
    esac
}

# Crisp 1-line explanation + when-to-skip guidance for the interactive toggle wizard.
tuidev_pack_blurb() {
    case "$1" in
        core)              echo "zsh, Starship, modern CLIs (rg, fd, fzf, delta, gh, jq), Ghostty (macOS), secret" ;;
        ui)                echo "Ghostty config + Rectangle window manager (macOS only)" ;;
        sandbox)           echo "Seatbelt profiles + sbx wrapper to keep commands off keys (macOS only)" ;;
        remote)            echo "Tailscale, mosh & SSH config (skip on single-machine setups)" ;;
        extras)            echo "lazygit, uv, atuin, glow, dust, broot, hyperfine, procs, tldr, tokei, xh" ;;
        ai-clis)           echo "Claude Code & Codex sandbox settings + git/gh write prompts" ;;
        orchestration)     echo "Multi-agent policy, tiered subagents & delegation skill" ;;
        monitoring)        echo "agents CLI/board/reports, memory guard, sampler & SwiftBar menu bar" ;;
        herdr)             echo "Agent multiplexer + cross-machine sidebar (skip if Ghostty/tmux enough)" ;;
        herdr-core)        echo "Reach agents from Herdr's phone app (login daemon; needs the monitoring pack)" ;;
        cooling)           echo "Apple Silicon fan control under agent load (asks for sudo once)" ;;
        tmux)              echo "Durable terminal sessions + TPM (skip if you only use Herdr/Ghostty)" ;;
        fnm)               echo "Fast Node Manager + latest LTS Node, auto-switching on cd" ;;
        release-age)       echo "3-day minimum release age for npm, bun & uv against hijacked packages" ;;
        secret)            echo "Store API tokens in the OS keychain/keyring instead of plaintext dotfiles" ;;
        ci)                echo "Pre-commit workflow & secret scanners: actionlint, zizmor, betterleaks" ;;
        nvim)              echo "Neovim + LazyVim terminal editor config" ;;
        vim)               echo "Plain Vim with zero-plugin vimrc (lightweight server alternative)" ;;
        hunk)              echo "Review-first terminal diff viewer for agent changesets (Homebrew)" ;;
        sandbox-container) echo "Tier 2 container sandbox (Apple container, Podman, or Docker)" ;;
        *)                 echo "" ;;
    esac
}

# True when NAME can be opted out via --without NAME: the groups remote,
# sandbox, ui and extras, and every optional pack (TUIDEV_VALID_PACKS). core
# is neither, so it is refused (install.sh names core in its own message).
tuidev_is_excludable_pack() {
    case "$1" in
        remote|sandbox|ui|extras) return 0 ;;
        *) tuidev_is_valid_pack "$1" ;;
    esac
}

# tuidev_profile_missing_packs — print packs that the loaded profile now
# includes by default (e.g. a new pack added to --profile full in a newer
# release) that are not yet recorded in the user's profile manifest (and were
# not explicitly excluded via --without).
tuidev_profile_missing_packs() {
    $TUIDEV_PROFILE_FOUND || return 0
    local active excluded p
    active=" $(tuidev_active_packs | tr '\n' ' ') "
    excluded=" ${TUIDEV_EXCLUDED_PACKS:-} "
    case "$TUIDEV_PROFILE_NAME" in
        full)
            for p in core remote sandbox ui extras $TUIDEV_FULL_PACKS; do
                # ui/sandbox/cooling are macOS-only; don't nag Linux users for ui/sandbox
                if ! is_macos; then
                    case "$p" in ui|sandbox) continue ;; esac
                fi
                case "$excluded" in *" $p "*) continue ;; esac
                case "$active" in *" $p "*) ;; *) printf '%s\n' "$p" ;; esac
            done
            ;;
        remote)
            for p in core remote tmux; do
                case "$excluded" in *" $p "*) continue ;; esac
                case "$active" in *" $p "*) ;; *) printf '%s\n' "$p" ;; esac
            done
            ;;
    esac
    return 0
}

load_tuidev_profile() {
    local file="${1:-$TUIDEV_PROFILE_FILE_DEFAULT}"

    # Always reset so repeated calls reflect the current file state.
    TUIDEV_PROFILE_NAME=""
    TUIDEV_PACK_CORE=false
    TUIDEV_PACK_REMOTE=false
    TUIDEV_PACK_SANDBOX=false
    TUIDEV_PACK_UI=false
    TUIDEV_PACK_EXTRAS=false
    TUIDEV_EXTRA_PACKS=""
    TUIDEV_EXTRA_PACKS_ARR=()
    TUIDEV_EXCLUDED_PACKS=""
    TUIDEV_EXCLUDED_PACKS_ARR=()
    TUIDEV_BUNDLES=""
    TUIDEV_BUNDLES_ARR=()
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

        # Accept key=value (preferred) or key: value (legacy-friendly).
        if [[ "$line" == *=* ]]; then
            key="${line%%=*}"
            value="${line#*=}"
        elif [[ "$line" == *:* ]]; then
            key="${line%%:*}"
            value="${line#*:}"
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
            profile)       TUIDEV_PROFILE_NAME="$value" ;;
            core)          [[ "$value" == true ]] && TUIDEV_PACK_CORE=true ;;
            remote)        [[ "$value" == true ]] && TUIDEV_PACK_REMOTE=true ;;
            sandbox)       [[ "$value" == true ]] && TUIDEV_PACK_SANDBOX=true ;;
            ui)            [[ "$value" == true ]] && TUIDEV_PACK_UI=true ;;
            extras)        [[ "$value" == true ]] && TUIDEV_PACK_EXTRAS=true ;;
            extra_packs)
                # Accept either comma- or space-separated lists.
                TUIDEV_EXTRA_PACKS="${value//,/ }"
                # shellcheck disable=SC2206
                TUIDEV_EXTRA_PACKS_ARR=($TUIDEV_EXTRA_PACKS)
                ;;
            excluded_packs)
                TUIDEV_EXCLUDED_PACKS="${value//,/ }"
                # shellcheck disable=SC2206
                TUIDEV_EXCLUDED_PACKS_ARR=($TUIDEV_EXCLUDED_PACKS)
                ;;
            bundles)
                # Accept either comma- or space-separated lists.
                TUIDEV_BUNDLES="${value//,/ }"
                # shellcheck disable=SC2206
                TUIDEV_BUNDLES_ARR=($TUIDEV_BUNDLES)
                ;;
            suggest_key)
                # An unknown value reads as none recorded (right, the default).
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

# tuidev_is_excluded NAME — true when the loaded profile records NAME in
# excluded_packs (`--without NAME`). Every list derived from the profile skips
# such a pack, so nothing checks, re-applies or re-installs it.
tuidev_is_excluded() {
    [[ -n "$1" ]] || return 1
    case " ${TUIDEV_EXCLUDED_PACKS:-} " in *" $1 "*) return 0 ;; esac
    return 1
}

# tuidev_extra_packs [PROFILE]
# Print the optional packs in effect, one per line: extra_packs, plus tmux for
# the remote profile (install.sh --profile remote adds --pack tmux, but a
# manifest written before 3.0 may not list it). PROFILE defaults to the loaded
# profile's name. Packs in excluded_packs are left out, the derived tmux too.
# The one place that expansion lives.
tuidev_extra_packs() {
    local profile="${1-$TUIDEV_PROFILE_NAME}" p has_tmux=false
    # ${arr[@]+...}: bash 3.2 under `set -u` rejects an empty "${arr[@]}".
    for p in ${TUIDEV_EXTRA_PACKS_ARR[@]+"${TUIDEV_EXTRA_PACKS_ARR[@]}"}; do
        [[ -n "$p" ]] || continue
        [[ "$p" == tmux ]] && has_tmux=true
        tuidev_is_excluded "$p" && continue
        echo "$p"
    done
    if [[ "$profile" == remote ]] && ! $has_tmux && ! tuidev_is_excluded tmux; then
        echo tmux
    fi
    return 0
}

# Convenience: print the set of packs active for the loaded profile, one per
# line. Combines built-in packs that are true + tuidev_extra_packs, minus any
# pack in excluded_packs.
tuidev_active_packs() {
    $TUIDEV_PACK_CORE                                         && echo core
    $TUIDEV_PACK_REMOTE  && ! tuidev_is_excluded remote       && echo remote
    $TUIDEV_PACK_SANDBOX && ! tuidev_is_excluded sandbox      && echo sandbox
    $TUIDEV_PACK_UI      && ! tuidev_is_excluded ui           && echo ui
    $TUIDEV_PACK_EXTRAS  && ! tuidev_is_excluded extras       && echo extras
    tuidev_extra_packs "$TUIDEV_PROFILE_NAME"
}

# Convenience: true if PROFILE_NAME arg is one of the valid profiles.
tuidev_is_valid_profile() {
    local p
    for p in "${TUIDEV_VALID_PROFILES[@]}"; do
        [[ "$1" == "$p" ]] && return 0
    done
    return 1
}

# Convenience: true if NAME is an optional pack (`--pack NAME`).
tuidev_is_valid_pack() {
    local p
    for p in "${TUIDEV_VALID_PACKS[@]}"; do
        [[ "$1" == "$p" ]] && return 0
    done
    return 1
}

# True if VALUE names a key for --suggest-key / suggest_key=: what accepts the
# grey inline suggestion in zsh (configs/zsh/.zshrc reads TUIDEV_SUGGEST_KEY).
tuidev_is_valid_suggest_key() {
    case "$1" in right|tab) return 0 ;; esac
    return 1
}

# tuidev_profile_write [PATH]
# Writes the globals load_tuidev_profile populates back out, in the canonical
# key order. Callers load (or reset), adjust the globals, then write. Atomic
# (temp file + mv); a no-op under DRY_RUN.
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
        echo "profile=${TUIDEV_PROFILE_NAME:-custom}"
        echo "core=$TUIDEV_PACK_CORE"
        echo "remote=$TUIDEV_PACK_REMOTE"
        echo "sandbox=$TUIDEV_PACK_SANDBOX"
        echo "ui=$TUIDEV_PACK_UI"
        echo "extras=$TUIDEV_PACK_EXTRAS"
        echo "extra_packs=$TUIDEV_EXTRA_PACKS"
        [[ -z "$TUIDEV_EXCLUDED_PACKS" ]] || echo "excluded_packs=$TUIDEV_EXCLUDED_PACKS"
        [[ -z "${TUIDEV_PROFILE_SUGGEST_KEY:-}" ]] || echo "suggest_key=$TUIDEV_PROFILE_SUGGEST_KEY"
        [[ -z "$TUIDEV_BUNDLES" ]] || echo "bundles=$TUIDEV_BUNDLES"
        echo "installed_at=$TUIDEV_PROFILE_INSTALLED_AT"
        echo "repo=$TUIDEV_PROFILE_REPO"
    } > "$tmp" && mv "$tmp" "$file"
}

# _tuidev_profile_set_packs FILE LIST — rewrite only the first extra_packs=
# line (appending one if absent); every other line is kept byte-for-byte.
_tuidev_profile_set_packs() {
    local file="$1" list="$2" tmp
    tmp="$(mktemp "${TMPDIR:-/tmp}/tuidev-profile.XXXXXX")" || return 2
    awk -v v="$list" '
        /^extra_packs=/ && !done { print "extra_packs=" v; done=1; next }
        { print }
        END { if (!done) print "extra_packs=" v }
    ' "$file" > "$tmp" && cat "$tmp" > "$file"
    local rc=$?
    rm -f "$tmp"
    return $rc
}

# tuidev_profile_add_pack PACK [PATH]
# Appends PACK to extra_packs. Exit 0 = added, 1 = already recorded,
# 2 = no profile file (or a write error).
tuidev_profile_add_pack() {
    local pack="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}"
    [[ -f "$file" ]] || return 2
    load_tuidev_profile "$file" || return 2
    local p
    for p in ${TUIDEV_EXTRA_PACKS_ARR[@]+"${TUIDEV_EXTRA_PACKS_ARR[@]}"}; do
        [[ "$p" == "$pack" ]] && return 1
    done
    _tuidev_profile_set_packs "$file" "${TUIDEV_EXTRA_PACKS:+$TUIDEV_EXTRA_PACKS }$pack" || return 2
}

# tuidev_profile_remove_pack PACK [PATH]
# Drops PACK from extra_packs. Exit 0 = removed, 1 = was not recorded,
# 2 = no profile file (or a write error).
tuidev_profile_remove_pack() {
    local pack="$1" file="${2:-$TUIDEV_PROFILE_FILE_DEFAULT}"
    [[ -f "$file" ]] || return 2
    load_tuidev_profile "$file" || return 2
    local p kept="" found=false
    for p in ${TUIDEV_EXTRA_PACKS_ARR[@]+"${TUIDEV_EXTRA_PACKS_ARR[@]}"}; do
        if [[ "$p" == "$pack" ]]; then found=true; else kept="${kept:+$kept }$p"; fi
    done
    $found || return 1
    _tuidev_profile_set_packs "$file" "$kept" || return 2
}

# _tuidev_profile_set_bundles FILE LIST — rewrite only the first bundles=
# line (appending one if absent when LIST is non-empty, or omitting it when
# LIST is empty); every other line is kept byte-for-byte.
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

# tuidev_profile_add_bundle BUNDLE [PATH]
# Appends BUNDLE to bundles. Exit 0 = added, 1 = already recorded,
# 2 = no profile file (or a write error).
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

# tuidev_profile_remove_bundle BUNDLE [PATH]
# Drops BUNDLE from bundles (omits bundles= line when empty). Exit 0 = removed,
# 1 = was not recorded, 2 = no profile file (or a write error).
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
