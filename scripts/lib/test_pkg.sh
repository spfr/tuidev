#!/bin/bash
# Unit tests for scripts/lib/pkg.sh (package-manager dispatch) and
# scripts/lib/packs.sh (pack discovery). Package managers are stub binaries on
# a throwaway PATH; nothing is installed and the real HOME is never touched.
# Run: bash scripts/lib/test_pkg.sh  -> exit 0 on pass.
set -eo pipefail

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
export TUIDEV_NO_COLOR=1
export TUIDEV_MANIFEST_FILE="$tmp/manifest"

# shellcheck source=pkg.sh disable=SC1091
. "$LIB_DIR/pkg.sh"
# shellcheck source=packs.sh disable=SC1091
. "$LIB_DIR/packs.sh"

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

# Only the stub dir plus the handful of real tools the libs use — CI runners
# ship real apt-get/dpkg in /usr/bin, which must not leak into these tests.
mkdir -p "$tmp/bin" "$tmp/sys"
for t in awk grep tr cat mkdir dirname; do
    ln -s "$(command -v "$t")" "$tmp/sys/$t"
done
SYS_PATH="$tmp/sys"
log="$tmp/calls.log"; installed="$tmp/installed"; : > "$installed"

stub() {  # stub NAME [BODY] — records "name args", then runs BODY
    printf '#!/bin/bash\necho "%s $*" >> "%s"\n%s\n' "$1" "$log" "${2:-}" > "$tmp/bin/$1"
    chmod +x "$tmp/bin/$1"
}
unstub() { rm -f "$tmp/bin/$1"; }

# shellcheck disable=SC2329,SC2317  # invoked indirectly by the libs
uname() { echo Linux; }
# shellcheck disable=SC2329,SC2317
id() { echo 0; }   # root: no sudo needed
_TUIDEV_PKG_REFRESHED=1   # skip `apt-get update` noise in the log

# --- pkg_manager ------------------------------------------------------------
mgr() { PATH="$tmp/bin:$SYS_PATH" pkg_manager; }
mgr >/dev/null && fail "no manager should return 1"
stub pacman; [[ "$(mgr)" == pacman ]] || fail "pacman alone"
stub dnf;    [[ "$(mgr)" == dnf ]]    || fail "dnf beats pacman"
stub apt-get; [[ "$(mgr)" == apt ]]   || fail "apt beats dnf"
stub brew;   [[ "$(mgr)" == brew ]]   || fail "brew beats apt"
unstub brew; unstub dnf; unstub pacman
pass "pkg_manager order: brew > apt-get > dnf > pacman"

# --- apt: probe, one batched install, record what landed --------------------
# apt-cache: fd-find, mosh and yq have candidates; nosuch does not.
# shellcheck disable=SC2016  # stub bodies expand in the stub, not here
stub apt-cache 'case "$2" in nosuch) echo "  Candidate: (none)" ;; *) echo "  Candidate: 1.0" ;; esac'
stub dpkg "grep -qx \"\$2\" '$installed' && echo 'Status: install ok installed'"
stub apt-get "shift 2; printf '%s\n' \"\$@\" >> '$installed'"
tuidev_manifest_enable
: > "$log"
rc=0; PATH="$tmp/bin:$SYS_PATH" pkg_install fd yq mosh nosuch >/dev/null || rc=$?
[[ $rc == 1 ]] || fail "unavailable packages should return 1, got $rc"
grep -qx 'apt-get install -y fd-find mosh' "$log" || fail "batched install: $(cat "$log")"
[[ "${PKG_UNAVAILABLE[*]}" == "yq nosuch" ]] || fail "unavailable: ${PKG_UNAVAILABLE[*]}"
tuidev_manifest_has apt fd-find || fail "fd-find not recorded"
tuidev_manifest_has apt yq && fail "Debian's different yq must never be taken"
pass "apt: renames, refuses Debian yq, batches, records what landed"
[[ "$(_pkg_native_name apt dust) $(_pkg_native_name apt bottom) $(_pkg_native_name pacman dust)" == "du-dust btm dust" ]] \
    || fail "Debian renames for dust/bottom"
pass "apt: du-dust and btm renames"
: > "$log"
PATH="$tmp/bin:$SYS_PATH" pkg_install terminal-notifier htop >/dev/null || fail "a macOS-only formula failed pkg_install on Linux"
grep -qx 'apt-get install -y htop' "$log" || fail "macOS-only formula not skipped: $(cat "$log")"
[[ -z "${PKG_UNAVAILABLE[*]}" ]] || fail "a macOS-only formula listed as unavailable: ${PKG_UNAVAILABLE[*]}"
: > "$log"
PATH="$tmp/bin:$SYS_PATH" pkg_install terminal-notifier >/dev/null || fail "only macOS-only formulae: not a failure"
[[ ! -s "$log" ]] || fail "only macOS-only formulae: something ran: $(cat "$log")"
pass "macOS-only formulae (terminal-notifier) are skipped on Linux, quietly"

: > "$log"
PATH="$tmp/bin:$SYS_PATH" pkg_install fd mosh >/dev/null || fail "already-present packages are success"
grep -q 'apt-get install' "$log" && fail "reinstalled present packages"
pass "apt: already-present packages are skipped"

: > "$log"
DRY_RUN=true PATH="$tmp/bin:$SYS_PATH" pkg_install jq >/dev/null || true
grep -q 'apt-get install' "$log" && fail "DRY_RUN ran apt-get"
tuidev_manifest_has apt jq && fail "DRY_RUN recorded"
pass "apt: DRY_RUN changes nothing"

# TUIDEV_CONFIGS_ONLY=1 (tuidev check --fix re-applying configs): nothing
# installed, no package manager or sudo asked anything, quiet, status 0.
stub sudo
: > "$log"
out="$(TUIDEV_CONFIGS_ONLY=1 PATH="$tmp/bin:$SYS_PATH" pkg_install jq nosuch 2>&1)" || fail "configs only: pkg_install failed: $out"
[[ ! -s "$log" && -z "$out" ]] || fail "configs only: something ran or was said: $(cat "$log") $out"
tuidev_manifest_has apt jq && fail "configs only: recorded a package"
unstub sudo
pass "TUIDEV_CONFIGS_ONLY: pkg_install installs nothing, asks no manager or sudo, and is quiet"

# Not root and no passwordless sudo: print the commands, never prompt.
# shellcheck disable=SC2329,SC2317
id() { echo 1000; }
: > "$log"
out="$(PATH="$tmp/bin:$SYS_PATH" pkg_install jq 2>&1)" && fail "no-sudo path should return 1"
grep -q 'apt-get install' "$log" && fail "ran apt-get without privileges"
[[ "$out" == *"sudo apt-get install -y jq"* ]] || fail "no-sudo hint missing: $out"
: > "$log"
out="$(PATH="$tmp/bin:$SYS_PATH" pkg_install mosh 2>&1)" || fail "present package without sudo should succeed: $out"
[[ "$out" == *"passwordless sudo"* ]] && fail "warned about sudo for a present package: $out"
out="$(PATH="$tmp/bin:$SYS_PATH" pkg_install mosh jq 2>&1)" && fail "missing package without sudo should return 1"
[[ "$out" == *"sudo apt-get install -y jq"* && "$out" != *"-y mosh"* ]] || fail "hint should name only missing packages: $out"
out="$(PATH="$tmp/bin:$SYS_PATH" pkg_install nosuch 2>&1)" && fail "unavailable package without sudo should return 1"
[[ "$out" == *"sudo apt-get install"* || "$out" == *"passwordless sudo"* ]] && fail "suggested installing a package apt lacks: $out"
[[ "$out" == *"not available from apt"* ]] || fail "unavailable package not reported: $out"
# shellcheck disable=SC2329,SC2317
id() { echo 0; }
pass "apt: without root or sudo -n, prints the command for missing packages only"

# --- update helpers (apt) ---------------------------------------------------
# mosh 1.0 → 1.1 available, fd-find current, jq absent, yq is Debian's.
# shellcheck disable=SC2016
stub apt-cache 'case "$2" in
    mosh)    printf "  Installed: 1.0\n  Candidate: 1.1\n" ;;
    fd-find) printf "  Installed: 2.0\n  Candidate: 2.0\n" ;;
    *)       printf "  Installed: (none)\n  Candidate: 1.0\n" ;;
esac'
stub dpkg "case \"\$1\" in --compare-versions) [[ \"\$2\" < \"\$4\" ]] ;; *) grep -qx \"\$2\" '$installed' && echo 'Status: install ok installed' ;; esac"
echo yq >> "$installed"
got="$(PATH="$tmp/bin:$SYS_PATH" pkg_native_tracked apt fd mosh jq yq | tr '\n' ' ')"
[[ "$got" == "fd mosh " ]] || fail "tracked: $got"
got="$(PATH="$tmp/bin:$SYS_PATH" pkg_native_outdated apt fd mosh | tr '\n' ' ')" || fail "apt probe rc"
[[ "$got" == "mosh " ]] || fail "outdated: $got"
rc=0; PATH="$tmp/bin:$SYS_PATH" pkg_native_outdated apt jq >/dev/null || rc=$?
[[ $rc == 2 ]] || fail "a tracked package apt can't answer for should be status unknown (2), got $rc"
pass "apt: tracked skips absent and different-tool packages; outdated compares versions; failures return 2"

# mosh was installed as a dependency: its auto mark must survive the upgrade.
# shellcheck disable=SC2016
stub apt-mark '[[ "$1" == showauto ]] && echo mosh; exit 0'
: > "$log"
PATH="$tmp/bin:$SYS_PATH" pkg_native_upgrade apt fd mosh >/dev/null || fail "upgrade as root"
grep -qx 'apt-get install --only-upgrade -y fd-find mosh' "$log" || fail "upgrade cmd: $(cat "$log")"
grep -qx 'apt-mark auto mosh' "$log" || fail "auto mark not restored: $(cat "$log")"
: > "$log"
DRY_RUN=true PATH="$tmp/bin:$SYS_PATH" pkg_native_upgrade apt mosh >/dev/null || true
grep -q 'apt-get' "$log" && fail "DRY_RUN upgraded"
# shellcheck disable=SC2329,SC2317
id() { echo 1000; }
out="$(PATH="$tmp/bin:$SYS_PATH" pkg_native_upgrade apt mosh 2>&1)" && fail "no-sudo upgrade should return 1"
grep -q 'apt-get' "$log" && fail "upgraded without privileges"
[[ "$out" == *"sudo apt-get install --only-upgrade -y mosh"* ]] || fail "no-sudo upgrade hint: $out"
PATH="$tmp/bin:$SYS_PATH" pkg_native_refresh apt && fail "refresh without root should return 1"
# shellcheck disable=SC2329,SC2317
id() { echo 0; }
unstub apt-mark
pass "apt: upgrade batches --only-upgrade, keeps auto marks, honors DRY_RUN, prints the command without sudo"

# dnf: one check-update for every name; 100 = updates listed, 1 = error.
# shellcheck disable=SC2016
stub dnf '[[ "$1 $2" == "-q check-update" ]] || exit 0
[[ -n "${DNF_FAIL:-}" ]] && exit 1
echo "vim-enhanced.aarch64  2:9.1-1.fc41  updates"; exit 100'
[[ "$(PATH="$tmp/bin:$SYS_PATH" pkg_native_outdated dnf vim-enhanced tmux)" == vim-enhanced ]] || fail "dnf outdated"
[[ "$(grep -c 'check-update' "$log")" == 1 ]] || fail "dnf should probe once: $(cat "$log")"
rc=0; DNF_FAIL=1 PATH="$tmp/bin:$SYS_PATH" pkg_native_outdated dnf tmux >/dev/null || rc=$?
[[ $rc == 2 ]] || fail "dnf probe error should be status unknown, got $rc"
# pacman: -Qu lists "name old -> new"; an error: line means unknown, and
# upgrades are only ever the full-system command.
# shellcheck disable=SC2016
stub pacman '[[ -n "${PAC_FAIL:-}" ]] && { echo "error: could not lock database" >&2; exit 1; }
[[ "$1" == -Qu ]] && echo "tmux 3.4-1 -> 3.5-1"; exit 0'
[[ "$(PATH="$tmp/bin:$SYS_PATH" pkg_native_outdated pacman vim tmux)" == tmux ]] || fail "pacman outdated"
rc=0; PAC_FAIL=1 PATH="$tmp/bin:$SYS_PATH" pkg_native_outdated pacman tmux >/dev/null || rc=$?
[[ $rc == 2 ]] || fail "pacman probe error should be status unknown, got $rc"
: > "$log"
out="$(PATH="$tmp/bin:$SYS_PATH" pkg_native_upgrade pacman tmux 2>&1)" && fail "pacman upgrade is hint-only"
[[ "$out" == *"sudo pacman -Syu"* ]] || fail "pacman hint: $out"
grep -q '^pacman -S' "$log" && fail "ran a partial pacman upgrade"
unstub dnf; unstub pacman
pass "dnf / pacman: batched probes, errors are status unknown, pacman never upgrades a subset"

unstub apt-get
PATH="$tmp/bin:$SYS_PATH" pkg_install mosh >/dev/null 2>&1 && fail "no manager should return 1"
[[ "${PKG_UNAVAILABLE[*]}" == mosh ]] || fail "no-manager unavailable list"
pass "no package manager: warns, returns 1, never dies"

# --- packs.sh ---------------------------------------------------------------
got="$(pack_array core formulae | tr '\n' ' ')"
[[ "$got" == *" ripgrep "* && "$got" == *" git-delta "* ]] || fail "core formulae: $got"
[[ "$(pack_array core casks)" == ghostty ]] || fail "core casks"
[[ "$(pack_array sandbox-container formulae)" == podman ]] || fail "hyphenated pack array"
[[ "$(pack_array monitoring formulae | tr '\n' ' ')" == "bottom terminal-notifier " ]] \
    || fail "monitoring formulae (the macOS-only one included, on any OS): $(pack_array monitoring formulae)"
[[ -z "$(pack_array ai-clis formulae)" ]] || fail "a config-only pack should declare nothing"
[[ -z "$(pack_array no-such-pack formulae)" ]] || fail "unknown pack should print nothing"
pass "pack_array reads <PACK>_FORMULAE / <PACK>_CASKS, hyphens included"

[[ "$(pack_script core)" == */scripts/install/packs/core.sh ]] || fail "core pack path"
[[ "$(pack_script ui)" == */scripts/install/packs/ui.sh ]] || fail "ui pack path"
[[ "$(pack_script sandbox)" == */scripts/install/packs/sandbox.sh ]] || fail "sandbox pack path"
[[ "$(pack_script remote)" == */scripts/install/packs/remote.sh ]] || fail "remote pack path"
[[ "$(pack_script monitoring)" == */scripts/install/packs/monitoring.sh ]] || fail "monitoring pack path"
pack_script herdr >/dev/null && fail "dropped herdr pack should have no script"
pack_script no-such-pack >/dev/null && fail "unknown pack should have no script"
[[ "$(pack_entrypoint sandbox-container)" == sandbox_container_install ]] || fail "entrypoint"
pass "pack_script / pack_entrypoint"

got="$(pack_binaries core | tr '\n' ' ')"
[[ "$got" == *" rg "* && "$got" == *" fd "* ]] || fail "core binaries: $got"
[[ "$(pack_binaries core | grep -c zsh-)" == 0 ]] || fail "zsh plugins have no binary"
[[ "$(tuidev_cask_app ghostty)" == Ghostty ]] || fail "cask ghostty"
[[ "$(tuidev_cask_app swiftbar)" == SwiftBar ]] || fail "cask swiftbar"
[[ "$(tuidev_cask_app tailscale-app)" == Tailscale ]] || fail "cask tailscale-app"
pass "formula → binary and cask → app mapping (Ghostty, SwiftBar, Tailscale)"

# --- pre-existing .app & Linux PATH binary detection ----------------------
mkdir -p "$tmp/Apps/Ghostty.app/Contents" "$tmp/manual_bin"
: > "$tmp/Apps/Ghostty.app/Contents/Info.plist"
printf '#!/bin/sh\necho "0.0.0"\n' > "$tmp/manual_bin/starship"
printf '#!/bin/sh\necho "python yq 3.2"\n' > "$tmp/manual_bin/yq"
chmod +x "$tmp/manual_bin/starship" "$tmp/manual_bin/yq"

stub brew "exit 0"
: > "$log"
TUIDEV_OUTCOME_PKG_EXISTING=""
_TUIDEV_BREW_CASK_CACHED=1 _TUIDEV_INSTALLED_CASKS=""
# shellcheck disable=SC2329,SC2317
out="$(is_macos() { return 0; }; TUIDEV_APP_DIRS="$tmp/Apps" PATH="$tmp/bin:$SYS_PATH" brew_install_cask ghostty 2>&1)"
[[ "$out" == *"already installed at"*"Ghostty.app"* && "$out" == *"keeping your copy"* ]] \
    || fail "pre-installed Ghostty.app not reported cleanly: $out"
grep -q 'brew install' "$log" && fail "brew install ran despite pre-existing Ghostty.app: $(cat "$log")"
tuidev_manifest_has cask ghostty && fail "pre-existing Ghostty.app recorded in manifest"
# Also check outcome tracking in current shell.
(
    # shellcheck disable=SC2329,SC2317
    is_macos() { return 0; }
    TUIDEV_OUTCOME_PKG_EXISTING=""
    TUIDEV_APP_DIRS="$tmp/Apps" PATH="$tmp/bin:$SYS_PATH" brew_install_cask ghostty >/dev/null
    [[ "$TUIDEV_OUTCOME_PKG_EXISTING" == *ghostty* ]]
) || fail "TUIDEV_OUTCOME_PKG_EXISTING did not record ghostty"
pass "brew_install_cask detects pre-installed Ghostty.app without running brew or recording manifest"

# TUIDEV_CONFIGS_ONLY=1: a missing formula or cask is not installed, quietly.
: > "$log"
# shellcheck disable=SC2329,SC2317
out="$(is_macos() { return 0; }; brew_has_formula() { return 1; }; brew_has_cask() { return 1; }
       TUIDEV_CONFIGS_ONLY=1 TUIDEV_APP_DIRS="$tmp/none" PATH="$tmp/bin:$SYS_PATH" brew_install_formula nosuchtool 2>&1
       TUIDEV_CONFIGS_ONLY=1 TUIDEV_APP_DIRS="$tmp/none" PATH="$tmp/bin:$SYS_PATH" brew_install_cask nosuchapp 2>&1)"
grep -q 'brew install' "$log" && fail "configs only: brew install ran: $(cat "$log")"
[[ -z "$out" ]] || fail "configs only: brew helpers said: $out"
tuidev_manifest_has formula nosuchtool && fail "configs only: a formula recorded"
pass "TUIDEV_CONFIGS_ONLY: brew_install_formula and brew_install_cask install nothing, quietly"

# An emptied leftover directory is not an app; ~/Applications counts.
mkdir -p "$tmp/Empty/Ghostty.app" "$tmp/Home/Applications/Ghostty.app/Contents"
TUIDEV_APP_DIRS="$tmp/Empty" tuidev_cask_find_app ghostty >/dev/null && fail "an empty Ghostty.app directory counted as installed"
: > "$tmp/Home/Applications/Ghostty.app/Contents/Info.plist"
[[ "$(HOME="$tmp/Home" TUIDEV_APP_DIRS="$tmp/Empty:$tmp/Home/Applications" tuidev_cask_find_app ghostty)" == "$tmp/Home/Applications/Ghostty.app" ]] \
    || fail "app under ~/Applications not found"
pass "tuidev_cask_find_app needs Contents/Info.plist and looks past an empty directory to ~/Applications"

unstub brew
: > "$log"
stub apt-cache 'echo "  Candidate: 1.0"'
stub dpkg "echo ''"
stub apt-get "exit 0"
out="$(PATH="$tmp/manual_bin:$tmp/bin:$SYS_PATH" pkg_install starship yq 2>&1)" && fail "fake python yq should still fail pkg_install"
[[ "$out" == *"starship (already installed at $tmp/manual_bin/starship)"* ]] || fail "PATH starship not recognized: $out"
grep -q 'apt-get' "$log" && fail "apt-get called for PATH starship: $(cat "$log")"
[[ "${PKG_UNAVAILABLE[*]}" != *starship* ]] || fail "PATH starship listed unavailable"
pass "_pkg_install_native detects pre-installed PATH binaries while rejecting foreign yq"

unstub apt-get; unstub apt-cache; unstub dpkg
PATH="$tmp/manual_bin:$SYS_PATH" pkg_install starship >/dev/null || fail "no-manager should succeed when tool is already on PATH"
pass "pkg_install without a package manager succeeds when tools are already on PATH"
PATH="$tmp/manual_bin:$SYS_PATH" pkg_install yq >/dev/null 2>&1 && fail "manager none accepted a Python yq"
[[ "${PKG_UNAVAILABLE[*]}" == yq ]] || fail "Python yq not unavailable with no manager: ${PKG_UNAVAILABLE[*]}"
mkdir -p "$tmp/real_bin"; printf '#!/bin/sh\necho "yq (https://github.com/mikefarah/yq/) version v4.0"\n' > "$tmp/real_bin/yq"; chmod +x "$tmp/real_bin/yq"
PATH="$tmp/real_bin:$SYS_PATH" pkg_install yq >/dev/null || fail "mikefarah yq refused with no manager"
pass "pkg_install without a manager refuses a Python yq and takes mikefarah's"

# --- yq under dnf and pacman: install first, then probe the result -----------
# Fedora's `yq` and Arch's `go-yq` are mikefarah's; a Python yq ahead on PATH
# is not. Debian's (apt) stays refused before any install (tested above).
mkdir -p "$tmp/instbin" "$tmp/pyfirst"
for t in cp chmod; do ln -s "$(command -v "$t")" "$tmp/sys/$t"; done
printf '#!/bin/sh\necho "yq (https://github.com/mikefarah/yq/) version v4.44"\n' > "$tmp/instbin/yq.real"
printf '#!/bin/sh\necho "yq 3.2.3"\n' > "$tmp/pyfirst/yq"; chmod +x "$tmp/pyfirst/yq"
ynames="$tmp/ynames"
unstub apt-get; unstub apt-cache; unstub dpkg; unstub dnf
# shellcheck disable=SC2016
stub dnf 'case "$1 $2" in "-q info") exit 0 ;; "install -y") shift 2; echo "$*" >> '"'$ynames'"'; cp '"'$tmp/instbin/yq.real'"' '"'$tmp/instbin/yq'"'; chmod +x '"'$tmp/instbin/yq'"'; echo "$*" >> '"'$installed'"' ;; esac'
stub rpm "grep -qx \"\$2\" '$installed'"
# shellcheck disable=SC2016
stub pacman 'case "$1" in -Si) exit 0 ;; -Qi) grep -qx "$2" '"'$installed'"' ;; -S) shift 2; shift; echo "$*" >> '"'$ynames'"'; cp '"'$tmp/instbin/yq.real'"' '"'$tmp/instbin/yq'"'; chmod +x '"'$tmp/instbin/yq'"'; echo "$*" >> '"'$installed'"' ;; esac'
for m in dnf pacman; do
    : > "$installed"; : > "$ynames"; rm -f "$tmp/instbin/yq"; PKG_UNAVAILABLE=()
    rc=0; PATH="$tmp/bin:$tmp/instbin:$SYS_PATH" _pkg_install_native "$m" yq >/dev/null 2>&1 || rc=$?
    [[ $rc == 0 && ${#PKG_UNAVAILABLE[@]} == 0 ]] || fail "$m: a fresh yq install was refused (rc=$rc, unavailable: ${PKG_UNAVAILABLE[*]})"
    want=yq; [[ "$m" == pacman ]] && want=go-yq
    [[ "$(cat "$ynames")" == "$want" ]] || fail "$m: installed '$(cat "$ynames")', wanted $want"
    # A Python yq ahead on PATH: installed, then refused.
    : > "$installed"; : > "$ynames"; rm -f "$tmp/instbin/yq"; PKG_UNAVAILABLE=()
    rc=0; PATH="$tmp/bin:$tmp/pyfirst:$tmp/instbin:$SYS_PATH" _pkg_install_native "$m" yq >/dev/null 2>&1 || rc=$?
    [[ $rc == 1 && "${PKG_UNAVAILABLE[*]}" == yq ]] || fail "$m: a Python yq was accepted (rc=$rc, unavailable: ${PKG_UNAVAILABLE[*]})"
done
unstub dnf; unstub pacman; unstub rpm
pass "dnf and pacman: yq is installed first (go-yq on Arch) and only a non-mikefarah result is refused"

echo "All pkg + packs lib tests passed."
