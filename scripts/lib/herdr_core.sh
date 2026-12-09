#!/bin/bash
# scripts/lib/herdr_core.sh - herdr-core (`hc`), the runtime Herdr's phone app
# talks to: installed from its own release server, kept current by its own
# updater, and removed by uninstall.sh.
#
# Source after ui.sh. Idempotent; safe to source multiple times.
#
#   . "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
#   . "$(dirname "${BASH_SOURCE[0]}")/herdr_core.sh"
#
# Exposes:
#   herdr_core_path              where tuidev installs it: ~/.local/bin/herdr-core
#                                (HERDR_CORE_INSTALL_DIR moves the directory)
#   herdr_core_target [OS ARCH]  the release target: macos-aarch64, linux-x86_64, …
#   herdr_core_manifest_url      the release manifest: latest.json, or the one
#                                of TUIDEV_HERDR_CORE_VERSION
#   herdr_core_install_kind      tuidev (at herdr_core_path, recorded in the
#                                manifest), release (there, put by Herdr's own
#                                installer or app; on macOS only its link into
#                                the bundle), other (elsewhere: a package
#                                manager, a link, a plain file on macOS), none
#   herdr_core_version BIN       the version BIN reports (0.1.23), or nothing
#   herdr_core_install_release   download, verify and install it; on failure
#                                HERDR_CORE_INSTALL_ERROR says why, in one
#                                line. Under TUIDEV_CONFIGS_ONLY=1 (tuidev
#                                check --fix) it downloads nothing, says so,
#                                sets HERDR_CORE_SKIPPED=true and returns 0
#   herdr_core_self_update       herdr-core update (its own updater)
#   herdr_core_running_from P…   a running process was started from one of P
#                                (a path; one ending in / is a directory), or
#                                by the bare name herdr-core or hc (a PATH
#                                lookup that may be one of them), or the
#                                process list can't be read
#   herdr_core_is_tool PATH      PATH is one of herdr-core's `tool` records
#   herdr_core_remove_tool PATH  uninstall.sh's removal of one of them
#
# The install follows herdr-core's own installer
# (https://releases.herdr.dev/core/install.sh), which is never piped into a
# shell: the manifest is read with jq, the archive is checked against the
# sha256 the manifest lists, and on macOS the app bundle in it must pass
# codesign's check for Herdr's signing identity before it installs itself
# (`--hc-install-bundle`): ~/.local/bin/herdr-core then links into
# ~/.local/share/herdr-core. On macOS nothing from the archive runs before
# codesign has accepted that bundle, and an archive without one, root, or a
# directory outside your home is refused: no unsigned binary is installed.
# Elsewhere the binary is copied in beside the destination and renamed over
# it. `hc` is linked to it only where no `hc` exists. Nothing starts a core:
# the pack's job does. Under DRY_RUN it only says what it would fetch: no
# network, no writes. https only.

if [[ -n "${_TUIDEV_HERDR_CORE_LOADED:-}" ]]; then
    return 0
fi
_TUIDEV_HERDR_CORE_LOADED=1

# shellcheck source=./ui.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/ui.sh"
# shellcheck source=./manifest.sh disable=SC1091
. "$(dirname "${BASH_SOURCE[0]}")/manifest.sh"

HERDR_CORE_RELEASES="https://releases.herdr.dev"
# The signature Herdr's installer requires of Herdr Core.app.
HERDR_CORE_REQUIREMENT='=identifier "dev.herdr.core" and anchor apple generic and certificate leaf[subject.OU] = "2W9652Q7QR"'
: "${_HERDR_CORE_CODESIGN:=/usr/bin/codesign}"   # tests point it at a stand-in
# shellcheck disable=SC2034  # read by the herdr-core pack
HERDR_CORE_INSTALL_ERROR=""   # why herdr_core_install_release failed, one line
# shellcheck disable=SC2034  # read by the herdr-core pack
HERDR_CORE_SKIPPED=false      # it downloaded nothing: a configs-only run

herdr_core_path() { printf '%s/herdr-core\n' "${HERDR_CORE_INSTALL_DIR:-$HOME/.local/bin}"; }

# An Apple silicon Mac reports x86_64 to a shell under Rosetta; the native
# build is the one to install there.
# shellcheck disable=SC2120 # OS and ARCH are optional; only the tests pass them
herdr_core_target() {
    local os="${1:-$(uname -s)}" arch="${2:-}"
    if [[ -z "$arch" ]]; then
        arch="$(uname -m)"
        [[ "$os" == Darwin && "$arch" == x86_64 && "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]] && arch=arm64
    fi
    case "$os" in Darwin) os=macos ;; Linux) os=linux ;; *) return 1 ;; esac
    case "$arch" in x86_64|amd64) arch=x86_64 ;; arm64|aarch64) arch=aarch64 ;; *) return 1 ;; esac
    printf '%s-%s\n' "$os" "$arch"
}

herdr_core_manifest_url() {
    local v="${TUIDEV_HERDR_CORE_VERSION:-}" ok='^[0-9]+\.[0-9]+\.[0-9]+([-+.][0-9A-Za-z.-]+)?$'
    v="${v#v}"
    if [[ -z "$v" ]]; then
        printf '%s/core/latest.json\n' "$HERDR_CORE_RELEASES"
    elif [[ "$v" =~ $ok ]]; then
        printf '%s/core/%s/manifest.json\n' "$HERDR_CORE_RELEASES" "$v"
    else
        return 1
    fi
}

# Follow symlinks without readlink -f (bash 3.2, older BSD readlink).
_herdr_core_resolve() {
    local p="$1" link n=0
    while [[ -L "$p" && $n -lt 16 ]]; do
        link="$(readlink "$p")"
        case "$link" in /*) p="$link" ;; *) p="$(dirname "$p")/$link" ;; esac
        n=$((n + 1))
    done
    printf '%s\n' "$p"
}

# herdr_core_bundle_dir BIN — the ~/.local/share/herdr-core a macOS install's
# BIN links into, or status 1.
herdr_core_bundle_dir() {
    local link
    [[ -L "$1" ]] || return 1
    link="$(readlink "$1")"
    case "$link" in
        /*/share/herdr-core/*) printf '%s/share/herdr-core\n' "${link%%/share/herdr-core/*}" ;;
        *) return 1 ;;
    esac
}

# _herdr_core_link_ours LINK — LINK is one herdr-core's installers make: to
# `herdr-core` beside it, or into a share/herdr-core bundle.
_herdr_core_link_ours() {
    local t
    [[ -L "$1" ]] || return 1
    t="$(readlink "$1")"
    case "$t" in herdr-core|*/share/herdr-core/*) return 0 ;; esac
    return 1
}

herdr_core_install_kind() {
    local p found
    p="$(herdr_core_path)"
    if [[ -x "$p" ]] && { [[ ! -L "$p" ]] || _herdr_core_link_ours "$p"; }; then
        if tuidev_manifest_values tool | grep -qxF -- "$p"; then echo tuidev; return 0; fi
        # Herdr's installer and app link into their signed bundle on macOS:
        # a plain file there is someone's own build. Elsewhere its binary is
        # a plain file, as a build copied in would be.
        if [[ -L "$p" ]] || ! is_macos; then echo release; return 0; fi
    fi
    found="$(command -v herdr-core 2>/dev/null)" || found=""
    if [[ -n "$found" || -x "$p" ]]; then echo other; else echo none; fi
}

herdr_core_version() {
    { "$1" --version 2>/dev/null < /dev/null || true; } | awk 'NR == 1 { print $NF }'
}

_herdr_core_timeout() {
    local secs="$1"; shift
    if command_exists timeout; then timeout "$secs" "$@"
    elif command_exists gtimeout; then gtimeout "$secs" "$@"
    else "$@"
    fi
}

# _herdr_core_fetch DEST TARGET MANIFEST_URL — the download and install, run
# in a subshell of its own so its EXIT trap removes the temp dir however it
# ends (an interrupt included) and touches no trap of the installer's. One
# line on fd 3 says how it went: `ok` or `err REASON`.
_herdr_core_fetch() {
    local dest="$1" target="$2" murl="$3" bindir url want got entry core bundle bundled err
    local url_ok="^https://releases\\.herdr\\.dev/core/[0-9A-Za-z._+-]+/herdr-core-${target}\\.tar\\.gz\$"
    local curl_opts=(-fsSL --proto "=https" --proto-redir "=https" --retry 2 --connect-timeout 10)
    bindir="$(dirname "$dest")"
    _HC_TMP="" _HC_PART=""
    trap 'rm -rf "$_HC_TMP"; [[ -z "$_HC_PART" ]] || rm -f "$_HC_PART"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    _hc_err() { printf 'err %s\n' "$1" >&3; return 1; }

    _HC_TMP="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-hc.XXXXXX")" || { _hc_err "could not create a temp dir"; return 1; }
    if ! curl "${curl_opts[@]}" --max-time 30 -o "$_HC_TMP/manifest.json" "$murl" 2> "$_HC_TMP/err"; then
        err="$(grep -v '^[[:space:]]*$' "$_HC_TMP/err" 2>/dev/null | head -n 1)" || err=""
        _hc_err "could not read $murl${err:+: $err}"; return 1
    fi
    entry="$(jq -r --arg t "$target" '[(.targets[$t].url // ""), (.targets[$t].sha256 // "")] | join(" ")' \
        "$_HC_TMP/manifest.json" 2>/dev/null)" || { _hc_err "$murl is not a herdr-core release manifest"; return 1; }
    url="${entry%% *}" want="${entry#* }"
    want="$(printf '%s' "$want" | tr 'A-F' 'a-f')"
    if [[ -z "$url" ]]; then _hc_err "$murl lists no herdr-core build for $target"; return 1; fi
    if ! [[ "$want" =~ ^[0-9a-f]{64}$ ]]; then _hc_err "$murl lists no sha256 for $target; refusing to install it unverified"; return 1; fi
    if ! [[ "$url" =~ $url_ok ]]; then _hc_err "unexpected download URL for herdr-core: $url"; return 1; fi

    # ?src=install: what Herdr's installer sends, for its download counter.
    if ! curl "${curl_opts[@]}" --max-time 300 -o "$_HC_TMP/hc.tar.gz" "$url?src=install" 2> "$_HC_TMP/err"; then
        err="$(grep -v '^[[:space:]]*$' "$_HC_TMP/err" 2>/dev/null | head -n 1)" || err=""
        _hc_err "download of $url failed${err:+: $err}"; return 1
    fi
    got="$(file_sha256 "$_HC_TMP/hc.tar.gz")"
    if [[ "$got" != "$want" ]]; then
        _hc_err "herdr-core checksum mismatch (expected $want, got ${got:-none}); nothing installed"; return 1
    fi
    if ! mkdir "$_HC_TMP/x" || ! tar -xzf "$_HC_TMP/hc.tar.gz" -C "$_HC_TMP/x" 2> "$_HC_TMP/err"; then
        _hc_err "could not unpack $url"; return 1
    fi
    core="$_HC_TMP/x/herdr-core"
    bundle="$_HC_TMP/x/Herdr Core.app"
    bundled="$bundle/Contents/MacOS/herdr-core"
    if is_macos; then
        # macOS: only the signed bundle (herdr_core_install_release has
        # already refused root and a directory outside your home), and
        # nothing from the archive runs before codesign has accepted it.
        [[ -d "$bundle" && ! -L "$bundle" && -f "$bundled" && ! -L "$bundled" && -x "$bundled" ]] \
            || { _hc_err "the archive holds no Herdr Core.app; refusing an unsigned herdr-core on macOS; nothing installed"; return 1; }
        mkdir -p "$bindir" || { _hc_err "could not create $bindir"; return 1; }
        { "$_HERDR_CORE_CODESIGN" --verify --strict -R "$HERDR_CORE_REQUIREMENT" "$bundle" \
            && "$_HERDR_CORE_CODESIGN" --verify --strict -R "$HERDR_CORE_REQUIREMENT" "$bundled"; } > /dev/null 2>&1 \
            || { _hc_err "codesign did not accept Herdr Core.app as signed by Herdr; nothing installed (under a sandbox, sbx or an agent CLI's, codesign cannot check any signature: run it from a plain shell)"; return 1; }
        if ! "$bundled" --hc-install-bundle "$bundled" "$dest" > /dev/null 2> "$_HC_TMP/err" < /dev/null 3>&- 4>&-; then
            err="$(grep -v '^[[:space:]]*$' "$_HC_TMP/err" 2>/dev/null | head -n 1)" || err=""
            _hc_err "installing Herdr Core.app failed${err:+: $err}"; return 1
        fi
    else
        [[ -f "$core" && ! -L "$core" ]] || { _hc_err "the archive holds no herdr-core"; return 1; }
        mkdir -p "$bindir" || { _hc_err "could not create $bindir"; return 1; }
        if ! "$core" --version > /dev/null 2>&1 < /dev/null 3>&- 4>&-; then
            # A temp dir mounted noexec: try it on the destination's filesystem.
            if ! _HC_PART="$(mktemp "$bindir/.herdr-core.XXXXXX")" || ! cp "$core" "$_HC_PART" || ! chmod 755 "$_HC_PART"; then
                _hc_err "could not stage herdr-core in $bindir"; return 1
            fi
            core="$_HC_PART"
            "$core" --version > /dev/null 2>&1 < /dev/null 3>&- 4>&- \
                || { _hc_err "the downloaded herdr-core does not run on this machine"; return 1; }
        fi
        if [[ -z "$_HC_PART" ]]; then
            if ! _HC_PART="$(mktemp "$bindir/.herdr-core.XXXXXX")" || ! cp "$core" "$_HC_PART"; then
                _hc_err "could not copy herdr-core into $bindir"; return 1
            fi
        fi
        if ! chmod 755 "$_HC_PART" || ! mv -f "$_HC_PART" "$dest"; then
            _hc_err "could not put herdr-core in place at $dest"; return 1
        fi
        _HC_PART=""
    fi
    if [[ ! -x "$dest" ]] || ! "$dest" --version > /dev/null 2>&1 < /dev/null 3>&- 4>&-; then
        _hc_err "$dest does not run after the install"; return 1
    fi
    # `hc` too, unless another program already has the name.
    if ! command -v hc > /dev/null 2>&1 && [[ ! -e "$bindir/hc" && ! -L "$bindir/hc" ]]; then
        ln -s herdr-core "$bindir/hc" 2> /dev/null || true
    fi
    printf 'ok\n' >&3
}

herdr_core_install_release() {
    local dest bindir target murl result rc=0 hc_before=false share how="its sha256 checked"
    HERDR_CORE_INSTALL_ERROR="" HERDR_CORE_SKIPPED=false
    dest="$(herdr_core_path)"
    bindir="$(dirname "$dest")"
    # tuidev check --fix: configs only, nothing downloaded.
    if [[ "${TUIDEV_CONFIGS_ONLY:-}" == 1 ]]; then
        # shellcheck disable=SC2034  # read by the herdr-core pack
        HERDR_CORE_SKIPPED=true
        print_info "herdr-core: not downloaded by a configs-only run (tuidev check --fix); tuidev install --pack herdr-core installs it"
        return 0
    fi
    if ! target="$(herdr_core_target)"; then
        HERDR_CORE_INSTALL_ERROR="herdr-core publishes no build for $(uname -s) $(uname -m)"
        return 1
    fi
    if ! murl="$(herdr_core_manifest_url)"; then
        HERDR_CORE_INSTALL_ERROR="TUIDEV_HERDR_CORE_VERSION=$TUIDEV_HERDR_CORE_VERSION is not a version (X.Y.Z)"
        return 1
    fi
    # macOS: Herdr Core.app installs itself into your home, as you.
    if is_macos; then
        if [[ "$(id -u)" == 0 ]]; then
            HERDR_CORE_INSTALL_ERROR="not installing herdr-core as root: on macOS Herdr Core.app installs into your own home; run it as your user"
            return 1
        fi
        if [[ "$bindir" != "$HOME"/* ]]; then
            HERDR_CORE_INSTALL_ERROR="not installing herdr-core in $bindir: on macOS Herdr Core.app installs only under your home (HERDR_CORE_INSTALL_DIR)"
            return 1
        fi
    fi
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${YELLOW}[DRY RUN]${NC} read $murl, download herdr-core ($target) from it, check its sha256$(is_macos && echo " and Herdr Core.app's signature"), install as $dest"
        return 0
    fi
    local t
    for t in curl jq tar; do
        command_exists "$t" || { HERDR_CORE_INSTALL_ERROR="installing herdr-core needs $t"; return 1; }
    done
    [[ -e "$bindir/hc" || -L "$bindir/hc" ]] && hc_before=true
    { result="$( (_herdr_core_fetch "$dest" "$target" "$murl") 3>&1 1>&4 )" || rc=$?; } 4>&1
    if [[ $rc -ne 0 || "$result" != ok ]]; then
        result="${result#err }"
        # shellcheck disable=SC2034  # read by the herdr-core pack
        HERDR_CORE_INSTALL_ERROR="${result:-the install stopped (status $rc)}"
        return 1
    fi
    # Tools, not files: uninstall removes them only when asked, and never
    # while a core runs from them. The link, then hc, then the bundle.
    tuidev_manifest_record tool "$dest"
    if [[ "$hc_before" == false ]] && _herdr_core_link_ours "$bindir/hc"; then
        tuidev_manifest_record tool "$bindir/hc"
    fi
    if share="$(herdr_core_bundle_dir "$dest")"; then
        tuidev_manifest_record tool "$share"
        how="its sha256 and Herdr Core.app's signature checked"
    fi
    print_success "herdr-core $(herdr_core_version "$dest") installed to $dest ($how)"
}

# herdr-core's own updater: the latest release, swapped in the planned way, and
# a running core restarted (its terminals keep running).
herdr_core_self_update() {
    local bin
    bin="$(herdr_core_path)"
    if [[ "$DRY_RUN" == true ]]; then
        echo -e "${YELLOW}[DRY RUN]${NC} $bin update < /dev/null"
        return 0
    fi
    _herdr_core_timeout 600 "$bin" update < /dev/null \
        || print_warning "herdr-core update did not finish cleanly (continuing; its output says what is left)"
    return 0
}

# A core started by its bare name (`hc server`, found on PATH) counts too:
# which file that is can't be told from here, so uninstall keeps the binary.
herdr_core_running_from() {
    local table
    table="$(ps -A -o args= 2>/dev/null)" || return 0
    printf '%s\n' "$table" | awk '
        BEGIN { for (i = 1; i < ARGC; i++) w[i] = ARGV[i]; n = ARGC - 1; ARGC = 1 }
        {
            sub(/^[ \t]+/, "")
            if ($0 ~ /^(herdr-core|hc)([ \t]|$)/) { found = 1; exit }
            for (i = 1; i <= n; i++) {
                p = w[i]
                if (p == "") continue
                if (substr(p, length(p)) == "/") { if (index($0, p) == 1) { found = 1; exit } }
                else if ($0 == p || index($0, p " ") == 1) { found = 1; exit }
            }
        }
        END { exit found ? 0 : 1 }' "$@"
}

# The binary is still there after its own record was handled (in a dry run,
# only when that record said it is kept).
_HERDR_CORE_KEPT=false
_herdr_core_bin_stays() {
    [[ "$_HERDR_CORE_KEPT" == true ]] && return 0
    [[ "$DRY_RUN" != true ]] && [[ -e "$1" || -L "$1" ]]
}

herdr_core_is_tool() {
    case "$1" in */bin/herdr-core|*/bin/hc|*/share/herdr-core) return 0 ;; esac
    return 1
}

# herdr_core_remove_tool PATH — one record, removed only while nothing is
# left that needs it: the binary (or its link) not while a core runs from it,
# `hc` and the bundle only once that binary is gone. What is kept is named.
herdr_core_remove_tool() {
    local path="$1" bin share real
    case "$path" in
        */bin/herdr-core)
            [[ -e "$path" || -L "$path" ]] || return 0
            if [[ -L "$path" ]] && ! _herdr_core_link_ours "$path"; then
                print_info "kept $path: it links somewhere herdr-core's installers don't"
                _HERDR_CORE_KEPT=true
                return 0
            fi
            real="$(_herdr_core_resolve "$path")"
            share="$(herdr_core_bundle_dir "$path")" || share=""
            if herdr_core_running_from "$path" "$(dirname "$path")/hc" "$real" ${share:+"$share/"}; then
                print_warning "kept $path: a herdr-core core runs from it. Once you have stopped it (herdr-core server stop): rm $path"
                _HERDR_CORE_KEPT=true
                return 0
            fi
            run_cmd rm -f "$path"
            [[ "$DRY_RUN" == true ]] || print_success "removed $path" ;;
        */bin/hc)
            _herdr_core_link_ours "$path" || return 0
            bin="$(dirname "$path")/herdr-core"
            if _herdr_core_bin_stays "$bin"; then
                print_info "kept $path (herdr-core is kept)"
                return 0
            fi
            run_cmd rm -f "$path"
            [[ "$DRY_RUN" == true ]] || print_success "removed $path" ;;
        */share/herdr-core)
            [[ -d "$path" && ! -L "$path" ]] || return 0
            case "$path" in "$HOME"/*) ;; *) print_info "kept $path: outside your home"; return 0 ;; esac
            bin="${path%/share/herdr-core}/bin/herdr-core"
            if _herdr_core_bin_stays "$bin" || herdr_core_running_from "$path/"; then
                print_info "kept $path (herdr-core is kept)"
                return 0
            fi
            run_cmd rm -rf "$path"
            [[ "$DRY_RUN" == true ]] || print_success "removed $path" ;;
    esac
    return 0
}
