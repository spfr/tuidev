#!/bin/bash
# Tests for scripts/install/packs/herdr-core.sh: the LaunchAgent (macOS) and
# the systemd user timer (Linux) that start herdr-core at login and again
# every 5 minutes, uninstall.sh removing the timer, and the AGENTS_HC_AUTO
# shell fragment (its behaviour is in test_agents_hc.sh). Then herdr-core
# itself (scripts/lib/herdr_core.sh): installed from a stand-in release
# server (a curl that serves a manifest and archives from a temp dir) as the
# signed bundle on macOS and a copied binary on Linux, refused on a checksum
# mismatch, a failed codesign or (macOS) an archive without the bundle, with
# nothing in the archive run before codesign, never downloaded by tuidev
# check --fix's configs repair, never downloaded again once installed, never
# started, updated by update.sh --packages, removed by uninstall.sh only when
# no core runs from it. A throwaway HOME; stand-in launchctl, systemctl,
# loginctl, uname, curl, codesign and ps that log their calls; and is_macos
# stubbed per case: nothing real is loaded, enabled, fetched or installed.
# Run: bash scripts/lib/test_herdr_core_pack.sh  -> exit 0 on pass.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PACK="$REPO_DIR/scripts/install/packs/herdr-core.sh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

unset XDG_CONFIG_HOME
export HOME="$tmp/home" TUIDEV_NO_COLOR=1 NO_COLOR=1 DRY_RUN=false USER="${USER:-tester}"
export TUIDEV_STATE_DIR="$HOME/.config/tuidev" TUIDEV_MANIFEST_ENABLED=1
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"
mkdir -p "$HOME/.local/bin" "$tmp/stub"
LOG="$tmp/launchctl.log"; export LOG
PLIST="$HOME/Library/LaunchAgents/dev.tuidev.hc.plist"

# launchctl: logs "args"; `print` of a job answers success only when LOADED=1,
# and of the login's own domain (gui/UID) always: the tests run as a desktop login.
cat > "$tmp/stub/launchctl" <<'EOF2'
#!/bin/sh
if [ "$1" = print ]; then
    case "$2" in gui/*/*) echo "$*" >> "$LOG"; [ "${LOADED:-0}" = 1 ]; exit $? ;; *) exit 0 ;; esac
fi
echo "$*" >> "$LOG"
exit 0
EOF2
chmod +x "$tmp/stub/launchctl"
SAFE_PATH="$tmp/stub:/usr/bin:/bin:/usr/sbin:/sbin"

# Linux: systemctl logs "args" (NO_SYSTEMD=1: no user manager, as in a
# container), loginctl answers Linger=$LINGER, uname says Linux.
SCTL_LOG="$tmp/systemctl.log"; export SCTL_LOG
mkdir -p "$tmp/linux"
cat > "$tmp/linux/systemctl" <<'EOF2'
#!/bin/sh
[ "${NO_SYSTEMD:-0}" = 1 ] && { echo "Failed to connect to bus: No medium found" >&2; exit 1; }
echo "$*" >> "$SCTL_LOG"
exit 0
EOF2
cat > "$tmp/linux/loginctl" <<'EOF2'
#!/bin/sh
echo "loginctl $*" >> "$SCTL_LOG"
[ "$1" = show-user ] && echo "Linger=${LINGER:-no}"
exit 0
EOF2
cat > "$tmp/linux/uname" <<'EOF2'
#!/bin/sh
case "$1" in -m) echo aarch64 ;; *) echo Linux ;; esac
EOF2
chmod +x "$tmp/linux"/*
LINUX_PATH="$tmp/linux:$SAFE_PATH"
UNITS="$HOME/.config/systemd/user"
SVC="$UNITS/tuidev-hc.service" TMR="$UNITS/tuidev-hc.timer"

# macOS: uname says Darwin arm64, whatever runs the tests.
mkdir -p "$tmp/mac"
# shellcheck disable=SC2016  # expands in the stand-in
printf '#!/bin/sh\ncase "$1" in -m) echo arm64 ;; *) echo Darwin ;; esac\n' > "$tmp/mac/uname"
chmod +x "$tmp/mac/uname"
MAC_PATH="$tmp/mac:$SAFE_PATH"

# The release server: curl logs each URL and serves $FIX/manifest.json for a
# manifest, $FIX/NAME for .../NAME, and a 404 for anything else. No network.
FIX="$tmp/fix" CURL_LOG="$tmp/curl.log" HC_LOG="$tmp/hc.log" CS_LOG="$tmp/codesign.log"
# ORDER_LOG: every run of codesign and of either binary in an archive, in
# order (--version included), to tell what ran before codesign checked it.
ORDER_LOG="$tmp/order.log"
export FIX CURL_LOG HC_LOG CS_LOG ORDER_LOG
cat > "$tmp/stub/curl" <<'EOF2'
#!/bin/sh
out="" url=""
while [ $# -gt 0 ]; do
    case "$1" in -o) out="$2"; shift 2 ;; http://*|https://*) url="$1"; shift ;; *) shift ;; esac
done
echo "$url" >> "$CURL_LOG"
path="${url%%\?*}"
case "$path" in */latest.json|*/manifest.json) src="$FIX/manifest.json" ;; *) src="$FIX/${path##*/}" ;; esac
[ -f "$src" ] || { echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; }
cp "$src" "$out"
EOF2
# codesign: logs its arguments; CODESIGN_FAIL=1 refuses.
cat > "$tmp/codesign" <<'EOF2'
#!/bin/sh
printf '%s|' "$@" >> "$CS_LOG"; echo >> "$CS_LOG"
echo codesign >> "$ORDER_LOG"
[ "${CODESIGN_FAIL:-0}" != 1 ]
EOF2
chmod +x "$tmp/stub/curl" "$tmp/codesign"
export _HERDR_CORE_CODESIGN="$tmp/codesign"
# jq, wherever it lives, beside the stand-ins.
p="$(command -v jq)" || fail "these tests need jq"
ln -s "$p" "$tmp/stub/jq"
# Downloads' temp dirs go here, to be checked for leftovers.
export TMPDIR="$tmp/t"; mkdir -p "$TMPDIR"

sha256_of() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1"; else sha256sum "$1"; fi | cut -d' ' -f1; }

# make_release TARGET plain|bundle [SHA256]: an archive for TARGET, and a
# manifest that lists it with its sha256 (or SHA256). The binaries answer
# --version and log every other call to HC_LOG; the bundle's installs itself
# as Herdr's does (~/.local/share/herdr-core, links in ~/.local/bin).
make_release() {
    local target="$1" mode="$2" sha="${3:-}" b="$tmp/build" name
    rm -rf "$b" "$FIX"; mkdir -p "$b" "$FIX"
    name="herdr-core-$target.tar.gz"
    cat > "$b/herdr-core" <<'EOF2'
#!/bin/sh
echo "top $*" >> "$ORDER_LOG"
case "$1" in --version|-V) echo "hc 0.1.23" ;; *) echo "core $*" >> "$HC_LOG" ;; esac
EOF2
    if [[ "$mode" == bundle ]]; then
        mkdir -p "$b/Herdr Core.app/Contents/MacOS"
        cat > "$b/Herdr Core.app/Contents/MacOS/herdr-core" <<'EOF2'
#!/bin/sh
echo "bundle $*" >> "$ORDER_LOG"
case "$1" in
    --version) echo "hc 0.1.23" ;;
    --hc-install-bundle)
        app="$(cd "$(dirname "$2")/../.." && pwd)" share="$HOME/.local/share/herdr-core"
        mkdir -p "$share/active" "$(dirname "$3")"
        cp -R "$app" "$share/active/"
        ln -s "$share/active/Herdr Core.app" "$share/current"
        ln -s "$share/current/Contents/MacOS/herdr-core" "$3"
        [ -e "$(dirname "$3")/hc" ] || ln -s "$share/current/Contents/MacOS/herdr-core" "$(dirname "$3")/hc"
        echo "bundle $1" >> "$HC_LOG" ;;
    *) echo "core $*" >> "$HC_LOG" ;;
esac
EOF2
    fi
    chmod -R 755 "$b"
    (cd "$b" && tar -czf "$FIX/$name" .)
    [[ -n "$sha" ]] || sha="$(sha256_of "$FIX/$name")"
    printf '{"version":"0.1.23","generation":1,"targets":{"%s":{"url":"https://releases.herdr.dev/core/0.1.23/%s","sha256":"%s"}}}\n' \
        "$target" "$name" "$sha" > "$FIX/manifest.json"
}

# run_pack MAC(true|false): the pack in a subshell, its output in $out. On
# macOS PATH has the Darwin uname, off it the Linux stand-ins.
# EXTRA_PATH: a dir of stand-ins put first on that PATH.
run_pack() {
    local mac="$1" path="$MAC_PATH"
    [[ "$mac" == true ]] || path="$LINUX_PATH"
    path="${EXTRA_PATH:+$EXTRA_PATH:}$path"
    out="$(
        PATH="$path"
        # shellcheck source=../install/packs/herdr-core.sh disable=SC1091
        . "$PACK"
        # shellcheck disable=SC2329  # called by the pack
        if [[ "$mac" == true ]]; then is_macos() { return 0; }; else is_macos() { return 1; }; fi
        herdr_core_install 2>&1
        printf 'TODOS: %s\n' "${TUIDEV_TODOS:-}"
    )" || fail "pack exited non-zero: $out"
}
reset() { rm -rf "$HOME/Library" "$HOME/.config/systemd" "$TUIDEV_STATE_DIR" "$HOME/.local/bin"/* "$HOME/.local/share" "$FIX"
    : > "$LOG"; : > "$SCTL_LOG"; : > "$CURL_LOG"; : > "$HC_LOG"; : > "$CS_LOG"; : > "$ORDER_LOG"; }
agents_only() { printf '#!/bin/sh\n' > "$HOME/.local/bin/agents"; chmod +x "$HOME/.local/bin/agents"; }
no_leftovers() {
    [[ -z "$(ls -A "$TMPDIR")" ]] || fail "$1: temp files left: $(ls -A "$TMPDIR")"
    local f
    for f in "$HOME/.local/bin"/.herdr-core*; do
        [[ ! -e "$f" ]] || fail "$1: a partial download left in ~/.local/bin: $f"
    done
}
fake_bins() { printf '#!/bin/sh\necho "herdr-core 1.0"\n' > "$HOME/.local/bin/herdr-core"
    printf '#!/bin/sh\n' > "$HOME/.local/bin/agents"; chmod +x "$HOME/.local/bin"/*; }

# 1. Dry run: nothing written, no launchctl, still says what it would do.
reset; fake_bins
DRY_RUN=true run_pack true
[[ ! -e "$HOME/Library" ]] || fail "dry run wrote under HOME/Library"
[[ ! -e "$TUIDEV_MANIFEST_FILE" ]] || fail "dry run wrote the manifest"
[[ ! -e "$TUIDEV_STATE_DIR/shell.d" ]] || fail "dry run wrote the shell fragment"
[[ ! -s "$LOG" ]] || fail "dry run ran launchctl: $(cat "$LOG")"
grep -q "installing herdr-core at login" <<< "$out" || fail "dry run did not say what it would do: $out"
grep -q "herdr-core pack complete" <<< "$out" || fail "dry run: no completion line"
pass "dry run writes nothing, runs no launchctl, prints the plan"

# 2. Real run on macOS.
reset; fake_bins
run_pack true
[[ -f "$PLIST" ]] || fail "plist not installed"
if grep -q '@[A-Z]*@' "$PLIST"; then fail "unfilled placeholder: $(grep '@[A-Z]*@' "$PLIST")"; fi
if command -v plutil >/dev/null 2>&1; then
    plutil -lint "$PLIST" >/dev/null || fail "plutil -lint failed"
fi
flat="$(tr -d ' \t\n' < "$PLIST")"
want="<array><string>/bin/bash</string><string>$HOME/.local/bin/agents</string><string>hc</string><string>up</string><string>-q</string></array>"
case "$flat" in *"$want"*) ;; *) fail "program arguments wrong: $flat" ;; esac
case "$flat" in *"<key>RunAtLoad</key><true/>"*) ;; *) fail "RunAtLoad not true" ;; esac
case "$flat" in *"<key>StartInterval</key><integer>300</integer>"*) ;; *) fail "no StartInterval of 300 s" ;; esac
case "$flat" in *"<key>AbandonProcessGroup</key><true/>"*) ;; *) fail "AbandonProcessGroup not true" ;; esac
case "$flat" in *"<key>ProcessType</key><string>Standard</string>"*) ;; *) fail "ProcessType not Standard" ;; esac
case "$flat" in *"<key>KeepAlive</key>"*) fail "KeepAlive present" ;; esac
grep -qxF "file $PLIST" "$TUIDEV_MANIFEST_FILE" || fail "plist not in the manifest"
grep -qx "bootstrap gui/$(id -u) $PLIST" "$LOG" || fail "no bootstrap: $(cat "$LOG")"
[[ ! -e "$HOME/.config/systemd" && ! -s "$SCTL_LOG" ]] || fail "macOS path installed or enabled a systemd unit"
pass "macOS install: plist filled (every 5 minutes, not KeepAlive), linted, recorded, bootstrapped"

# The AGENTS_HC_AUTO fragment: tuidev's own file in shell.d, recorded, valid zsh.
FRAG="$TUIDEV_STATE_DIR/shell.d/hc-auto.zsh"
cmp -s "$FRAG" "$REPO_DIR/configs/zsh/hc-auto.zsh" || fail "fragment not installed as shipped"
grep -qxF "file $FRAG" "$TUIDEV_MANIFEST_FILE" || fail "fragment not in the manifest (uninstall would leave it)"
if command -v zsh >/dev/null 2>&1; then zsh -n "$FRAG" || fail "fragment is not valid zsh"; fi
grep -q "AGENTS_HC_AUTO=1" <<< "$out" || fail "the pack does not say how to turn it on: $out"
pass "the hc-auto shell fragment is installed, recorded for uninstall, and the pack says how to turn it on"

# 3. Second run: idempotent; a loaded job is booted out first, so a changed
# plist (a new interval) applies without a migration.
sum1="$(cksum < "$PLIST")"; : > "$LOG"
LOADED=1 run_pack true
[[ "$(cksum < "$PLIST")" == "$sum1" ]] || fail "plist changed on the second run"
[[ "$(grep -cxF "file $PLIST" "$TUIDEV_MANIFEST_FILE")" == 1 ]] || fail "manifest record duplicated"
job="gui/$(id -u)/dev.tuidev.hc"
b="$(grep -nx "bootout $job" "$LOG" | head -1 | cut -d: -f1)"
s="$(grep -nx "bootstrap gui/$(id -u) $PLIST" "$LOG" | head -1 | cut -d: -f1)"
{ [[ -n "$b" && -n "$s" ]] && [[ "$b" -lt "$s" ]]; } || fail "no bootout before bootstrap: $(cat "$LOG")"
pass "second run is idempotent and boots out before bootstrapping"

# 4. No herdr-core, and the release server can't be reached: a warning with
# the reason and the URL, a to-do, and the rest of the pack all the same.
reset; agents_only
run_pack true
grep -q "herdr-core was not installed: could not read https://releases.herdr.dev/core/latest.json: curl: (22)" <<< "$out" \
    || fail "no warning with the reason: $out"
grep -q "https://herdr.dev/core/" <<< "$out" || fail "warning lacks the URL"
grep -q "Install herdr-core: tuidev install --pack herdr-core" <<< "$out" || fail "no to-do: $out"
grep -q "herdr-core pack complete" <<< "$out" || fail "did not complete"
[[ -f "$PLIST" && ! -e "$HOME/.local/bin/herdr-core" ]] || fail "the job not installed, or a herdr-core appeared"
no_leftovers "an unreachable server"
pass "herdr-core that can't be downloaded warns with the reason and the URL, and the pack completes"

# 5. No agents: warns, still installs the plist (the job fails once, no retry).
reset; printf '#!/bin/sh\necho herdr-core\n' > "$HOME/.local/bin/herdr-core"; chmod +x "$HOME/.local/bin/herdr-core"
run_pack true
grep -q "monitoring" <<< "$out" || fail "no monitoring hint: $out"
grep -q "herdr-core pack complete" <<< "$out" || fail "did not complete"
[[ -f "$PLIST" ]] || fail "plist not installed without agents"
pass "missing agents warns (monitoring brings it) and still installs the plist"

# 6. Linux with systemd, lingering off: the timer and service installed as
# shipped, recorded, enabled; the linger command printed; no plist.
reset; fake_bins
LINGER=no run_pack false
[[ ! -e "$HOME/Library" ]] || fail "Linux path wrote a plist"
[[ ! -s "$LOG" ]] || fail "Linux path ran launchctl"
for u in tuidev-hc.service tuidev-hc.timer; do
    cmp -s "$UNITS/$u" "$REPO_DIR/configs/agents/$u" || fail "$u not installed as shipped"
    grep -qxF "file $UNITS/$u" "$TUIDEV_MANIFEST_FILE" || fail "$u not in the manifest"
done
r="$(grep -nx -- "--user daemon-reload" "$SCTL_LOG" | head -1 | cut -d: -f1)"
e="$(grep -nx -- "--user enable --now tuidev-hc.timer" "$SCTL_LOG" | head -1 | cut -d: -f1)"
{ [[ -n "$r" && -n "$e" ]] && [[ "$r" -lt "$e" ]]; } || fail "no daemon-reload, then enable --now: $(cat "$SCTL_LOG")"
if grep -q "tuidev-hc.service" "$SCTL_LOG"; then fail "the service itself was touched: $(cat "$SCTL_LOG")"; fi
grep -qF "sudo loginctl enable-linger $USER" <<< "$out" || fail "no linger command: $out"
grep -q "claude and /login" <<< "$out" || fail "no login line: $out"
grep -q "systemctl --user disable --now tuidev-hc.timer" <<< "$out" || fail "no off switch: $out"
grep -q "herdr-core pack complete" <<< "$out" || fail "Linux: did not complete"
[[ -f "$TUIDEV_STATE_DIR/shell.d/hc-auto.zsh" ]] || fail "Linux: no hc-auto fragment"
pass "Linux: timer and service installed as shipped, recorded, enabled; linger off prints the sudo command"

# The units: a one-shot run of agents hc up -q every 5 minutes, the core in a
# unit of its own (herdr-core's doing), nothing that restarts or stops it.
for want in "Type=oneshot" "ExecStart=/bin/bash %h/.local/bin/agents hc up -q" \
            "KillMode=process" "SuccessExitStatus=1"; do
    grep -qxF "$want" "$SVC" || fail "service lacks $want"
done
for want in "OnStartupSec=15s" "OnUnitActiveSec=5min" "WantedBy=timers.target"; do
    grep -qxF "$want" "$TMR" || fail "timer lacks $want"
done
if grep -Eq '^(Restart|ExecStop|RemainAfterExit)=' "$SVC"; then fail "the service restarts, stops or stays: $(grep -E '^(Restart|ExecStop|RemainAfterExit)=' "$SVC")"; fi
pass "the service runs agents hc up -q once, in no restart loop; the timer runs it every 5 minutes"

# 7. Lingering on: nothing about it. A second run changes nothing.
sum1="$(cat "$SVC" "$TMR" | cksum)"; : > "$SCTL_LOG"
LINGER=yes run_pack false
if grep -q "enable-linger" <<< "$out"; then fail "linger on, and the command was printed: $out"; fi
[[ "$(cat "$SVC" "$TMR" | cksum)" == "$sum1" ]] || fail "units changed on the second run"
[[ "$(grep -cxF "file $SVC" "$TUIDEV_MANIFEST_FILE")" == 1 ]] || fail "manifest record duplicated"
grep -qx -- "--user enable --now tuidev-hc.timer" "$SCTL_LOG" || fail "second run did not enable: $(cat "$SCTL_LOG")"
pass "Linux: lingering on prints nothing about it; a second run is idempotent"

# 8. The units go under XDG_CONFIG_HOME.
reset; fake_bins
XDG_CONFIG_HOME="$tmp/xdg" LINGER=yes run_pack false
[[ -f "$tmp/xdg/systemd/user/tuidev-hc.timer" && ! -e "$UNITS" ]] || fail "units not under XDG_CONFIG_HOME"
rm -rf "$tmp/xdg"
pass "Linux: the units follow XDG_CONFIG_HOME"

# 9. No systemd (a container): a warning and the commands, never a failure.
reset; fake_bins
NO_SYSTEMD=1 run_pack false
grep -q "no systemd user manager" <<< "$out" || fail "no warning without systemd: $out"
grep -q "systemctl --user enable --now tuidev-hc.timer" <<< "$out" || fail "no by-hand command: $out"
grep -q "agents hc up after each boot" <<< "$out" || fail "no agents hc up fallback: $out"
[[ ! -s "$SCTL_LOG" ]] || fail "systemd asked without a user manager: $(cat "$SCTL_LOG")"
grep -q "herdr-core pack complete" <<< "$out" || fail "no systemd: did not complete"
pass "Linux without systemd: warns, prints what to run, completes"

# 10. Linux dry run: nothing written, nothing enabled, the plan printed.
reset; fake_bins
DRY_RUN=true LINGER=no run_pack false
[[ ! -e "$HOME/.config/systemd" && ! -e "$TUIDEV_MANIFEST_FILE" ]] || fail "Linux dry run wrote files"
if grep -q "enable" "$SCTL_LOG"; then fail "Linux dry run enabled: $(cat "$SCTL_LOG")"; fi
grep -q "DRY RUN.*systemctl --user enable --now tuidev-hc.timer" <<< "$out" || fail "Linux dry run plan: $out"
pass "Linux dry run writes nothing, enables nothing, prints the plan"

# 11. uninstall.sh disables the timer and removes both units, and never
# stops the service: the core and its agents run on.
reset; fake_bins
LINGER=yes run_pack false; : > "$SCTL_LOG"
# No package manager to ask, and no sudo: uninstall.sh looks at this
# machine's /Library for the cooling pack's root daemon, and must not reach it.
for t in brew sudo; do printf '#!/bin/sh\nexit 1\n' > "$tmp/linux/$t"; chmod +x "$tmp/linux/$t"; done
u_out="$(cd "$tmp" && PATH="$LINUX_PATH" bash "$REPO_DIR/uninstall.sh" --all </dev/null 2>&1)" || fail "uninstall.sh: $(tail -20 <<< "$u_out")"
rm -f "$tmp/linux/brew" "$tmp/linux/sudo"
[[ ! -e "$SVC" && ! -e "$TMR" ]] || fail "uninstall left a unit: $(ls "$UNITS")"
grep -qx -- "--user disable --now tuidev-hc.timer" "$SCTL_LOG" || fail "timer not disabled: $(cat "$SCTL_LOG")"
grep -qx -- "--user daemon-reload" "$SCTL_LOG" || fail "no daemon-reload after the removal: $(cat "$SCTL_LOG")"
if grep -q "tuidev-hc.service" "$SCTL_LOG"; then fail "uninstall touched the service: $(cat "$SCTL_LOG")"; fi
pass "uninstall disables the timer, removes both units, leaves the core alone"

# 12. Sourcing runs and prints nothing; the file never exits.
# shellcheck source=../install/packs/herdr-core.sh disable=SC1091
src_out="$(PATH="$SAFE_PATH"; . "$PACK" 2>&1)" || fail "sourcing failed"
[[ -z "$src_out" ]] || fail "sourcing printed: $src_out"
if grep -Eq '(^|[^_[:alnum:]])exit[[:space:]]' "$PACK"; then fail "pack calls exit"; fi
pass "sourcing is silent; no exit"

# 13. install.sh dry run, under both bash and /bin/bash, with no herdr-core.
reset; agents_only
for sh in bash /bin/bash; do
    # PATH without this machine's own herdr-core, and with the stand-in curl.
    o="$(cd "$REPO_DIR" && PATH="$SAFE_PATH" "$sh" ./install.sh --pack herdr-core --dry-run < /dev/null 2>&1)" \
        || fail "install.sh under $sh failed: $o"
    grep -q "herdr-core pack complete" <<< "$o" || fail "install.sh under $sh: no completion line"
    grep -q "DRY RUN.*read https://releases.herdr.dev/core/latest.json, download herdr-core" <<< "$o" \
        || fail "install.sh under $sh: no herdr-core download step: $o"
done
pass "install.sh --pack herdr-core --dry-run under bash and /bin/bash, the download named"

# --- herdr-core itself --------------------------------------------------------
BIN="$HOME/.local/bin/herdr-core" HCL="$HOME/.local/bin/hc" SHARE="$HOME/.local/share/herdr-core"

# 14. Dry run without herdr-core: the download named, nothing fetched or written.
reset; agents_only; make_release macos-aarch64 bundle
DRY_RUN=true run_pack true
grep -q "DRY RUN.*read https://releases.herdr.dev/core/latest.json, download herdr-core (macos-aarch64).*signature, install as $BIN" <<< "$out" \
    || fail "dry run: no download step: $out"
[[ ! -s "$CURL_LOG" && ! -s "$CS_LOG" && ! -s "$HC_LOG" ]] || fail "dry run fetched or ran something: $(cat "$CURL_LOG" "$CS_LOG" "$HC_LOG")"
[[ ! -e "$BIN" && ! -e "$SHARE" && ! -e "$TUIDEV_MANIFEST_FILE" ]] || fail "dry run wrote herdr-core or the manifest"
no_leftovers "dry run"
pass "herdr-core dry run: says what it would fetch, fetches and writes nothing"

# 15. macOS: the signed bundle, checked, installed by itself, recorded, not started.
reset; agents_only; make_release macos-aarch64 bundle
run_pack true
[[ -L "$BIN" && -x "$BIN" && "$("$BIN" --version)" == "hc 0.1.23" ]] || fail "bundle not installed: $out"
[[ "$(readlink "$BIN")" == "$SHARE/current/Contents/MacOS/herdr-core" ]] || fail "link: $(readlink "$BIN")"
[[ "$(sed -n 1p "$CURL_LOG")" == "https://releases.herdr.dev/core/latest.json" ]] || fail "manifest URL: $(cat "$CURL_LOG")"
[[ "$(sed -n 2p "$CURL_LOG")" == "https://releases.herdr.dev/core/0.1.23/herdr-core-macos-aarch64.tar.gz?src=install" ]] \
    || fail "download URL: $(cat "$CURL_LOG")"
# The bundle, then the binary it runs, each against Herdr's identity.
cs_req='--verify|--strict|-R|=identifier "dev.herdr.core" and anchor apple generic and certificate leaf[subject.OU] = "2W9652Q7QR"|'
case "$(sed -n 1p "$CS_LOG")" in "$cs_req"*"/Herdr Core.app|") ;; *) fail "codesign not asked for Herdr's identity on the bundle: $(cat "$CS_LOG")" ;; esac
case "$(sed -n 2p "$CS_LOG")" in
    "$cs_req"*"/Herdr Core.app/Contents/MacOS/herdr-core|") ;;
    *) fail "codesign not asked for Herdr's identity on the binary: $(cat "$CS_LOG")" ;;
esac
[[ "$(cat "$HC_LOG")" == "bundle --hc-install-bundle" ]] || fail "the core ran more than its install: $(cat "$HC_LOG")"
# Nothing from the archive ran before codesign, and its unsigned top-level
# binary never ran at all.
[[ "$(sed -n 1p "$ORDER_LOG")" == codesign && "$(sed -n 2p "$ORDER_LOG")" == codesign \
    && "$(sed -n 3p "$ORDER_LOG")" == "bundle --hc-install-bundle "* ]] \
    || fail "codesign was not the first thing to run: $(cat "$ORDER_LOG")"
if grep -q '^top ' "$ORDER_LOG"; then fail "macOS ran the archive's unsigned top-level herdr-core: $(cat "$ORDER_LOG")"; fi
for p in "$BIN" "$HCL" "$SHARE"; do grep -qxF "tool $p" "$TUIDEV_MANIFEST_FILE" || fail "not recorded: tool $p"; done
grep -q "herdr-core 0.1.23 installed to $BIN (its sha256 and Herdr Core.app's signature checked)" <<< "$out" || fail "no success line: $out"
grep -q "Not started now" <<< "$out" || fail "does not say it is not started: $out"
[[ -f "$PLIST" ]] || fail "the job was not installed"
grep -q "herdr-core pack complete" <<< "$out" || fail "the rest of the pack did not run"
no_leftovers "bundle install"
pass "macOS: manifest, sha256, codesign with Herdr's identity, the bundle installs itself; recorded; no core started; no temp left"

# 16. Installed: a re-run (every tuidev update) downloads nothing.
: > "$CURL_LOG"; : > "$HC_LOG"
LOADED=1 run_pack true
[[ ! -s "$CURL_LOG" && ! -s "$HC_LOG" ]] || fail "re-run fetched or ran something: $(cat "$CURL_LOG" "$HC_LOG")"
grep -q "herdr-core 0.1.23: $BIN (herdr-core update keeps it current)" <<< "$out" || fail "re-run: $out"
pass "an installed herdr-core is not downloaded again"

# 17. uninstall.sh: everything kept while a core runs from it, then removed.
# (Its tool step is the same on every platform; Linux stand-ins as in 11.)
cp "$TUIDEV_MANIFEST_FILE" "$tmp/manifest.keep"
mkdir -p "$tmp/ps"
# shellcheck disable=SC2016  # expands in the stand-in
printf '#!/bin/sh\nprintf "%%s\\n" "$PS_OUT"\n' > "$tmp/ps/ps"; chmod +x "$tmp/ps/ps"
for t in brew sudo; do printf '#!/bin/sh\nexit 1\n' > "$tmp/linux/$t"; chmod +x "$tmp/linux/$t"; done
u_out="$(cd "$tmp" && PS_OUT="$HCL --hc-launchd /tmp/hc-launchd-1/ready" PATH="$tmp/ps:$LINUX_PATH" bash "$REPO_DIR/uninstall.sh" --all </dev/null 2>&1)" \
    || fail "uninstall.sh: $(tail -20 <<< "$u_out")"
[[ -L "$BIN" && -L "$HCL" && -d "$SHARE" ]] || fail "uninstall removed herdr-core while a core ran from it: $u_out"
grep -q "kept $BIN: a herdr-core core runs from it" <<< "$u_out" || fail "no kept warning: $u_out"
mkdir -p "$TUIDEV_STATE_DIR"; cp "$tmp/manifest.keep" "$TUIDEV_MANIFEST_FILE"
u_out="$(cd "$tmp" && PS_OUT="/usr/bin/login -p" PATH="$tmp/ps:$LINUX_PATH" bash "$REPO_DIR/uninstall.sh" --all </dev/null 2>&1)" \
    || fail "uninstall.sh: $(tail -20 <<< "$u_out")"
rm -f "$tmp/linux/brew" "$tmp/linux/sudo"
[[ ! -e "$BIN" && ! -L "$BIN" && ! -e "$HCL" && ! -L "$HCL" && ! -e "$SHARE" ]] || fail "uninstall left herdr-core: $(ls -la "$HOME/.local/bin" "$HOME/.local/share" 2>&1)"
pass "uninstall keeps herdr-core, hc and the bundle while a core runs from them, removes all three once none does"

# 17b. A core started by its bare name (from PATH) may be any of them: it
# counts as running from them. A longer name, or the word as an argument, does not.
rf() ( PATH="$tmp/ps:$SAFE_PATH"
    # shellcheck source=./herdr_core.sh disable=SC1091
    . "$SCRIPT_DIR/herdr_core.sh"; PS_OUT="$1" herdr_core_running_from "$BIN" "$HCL" )
for args in "hc server" "hc" "herdr-core --hc-launchd /tmp/x" "herdr-core" "  hc server"; do
    rf "$args" || fail "a core started as '$args' does not count as running"
done
for args in "hcx server" "herdr-core-helper x" "vim hc" "/usr/bin/login -p" "/opt/hc server"; do
    if rf "$args"; then fail "'$args' counts as a core running from herdr-core"; fi
done
pass "herdr_core_running_from: a bare herdr-core or hc counts (uninstall keeps the binary); other names do not"

# 18. codesign refuses the bundle: nothing installed, the pack goes on.
reset; agents_only; make_release macos-aarch64 bundle
CODESIGN_FAIL=1 run_pack true
grep -q "herdr-core was not installed: codesign did not accept Herdr Core.app as signed by Herdr" <<< "$out" || fail "no refusal: $out"
[[ ! -e "$BIN" && ! -L "$BIN" && ! -e "$SHARE" && ! -s "$HC_LOG" ]] || fail "an unsigned bundle was installed or run: $(cat "$HC_LOG")"
[[ "$(cat "$ORDER_LOG")" == codesign ]] || fail "something from a refused archive ran: $(cat "$ORDER_LOG")"
if grep -q '^tool ' "$TUIDEV_MANIFEST_FILE"; then fail "recorded a tool that is not there"; fi
[[ -f "$PLIST" ]] || fail "the job was not installed"
grep -q "herdr-core pack complete" <<< "$out" || fail "the pack stopped"
no_leftovers "codesign refused"
pass "a bundle codesign refuses is not installed, nor run; the pack completes"

# 18b. macOS: an archive with no Herdr Core.app (only the unsigned binary) is
# refused before anything in it runs; nothing installed, the pack goes on.
reset; agents_only; make_release macos-aarch64 plain
run_pack true
grep -q "herdr-core was not installed: the archive holds no Herdr Core.app; refusing an unsigned herdr-core on macOS; nothing installed" <<< "$out" \
    || fail "no refusal of an archive without the bundle: $out"
[[ ! -s "$ORDER_LOG" && ! -s "$CS_LOG" && ! -s "$HC_LOG" ]] || fail "something from the archive ran: $(cat "$ORDER_LOG" "$CS_LOG")"
[[ ! -e "$BIN" && ! -L "$BIN" && ! -e "$HCL" && ! -L "$HCL" && ! -e "$SHARE" ]] || fail "an unsigned herdr-core was installed: $(ls -la "$HOME/.local/bin")"
if grep -q '^tool ' "$TUIDEV_MANIFEST_FILE"; then fail "recorded a tool that is not there"; fi
grep -q "herdr-core pack complete" <<< "$out" || fail "the pack stopped"
no_leftovers "no bundle"
pass "macOS: an archive without Herdr Core.app is refused, nothing in it run, nothing installed"

# 18c. macOS, as root or into a directory outside your home: refused before
# any download.
reset; agents_only; make_release macos-aarch64 bundle
mkdir -p "$tmp/root"
# shellcheck disable=SC2016  # expands in the stand-in
printf '#!/bin/sh\n[ "$1" = -u ] && { echo 0; exit 0; }\nexec /usr/bin/id "$@"\n' > "$tmp/root/id"; chmod +x "$tmp/root/id"
EXTRA_PATH="$tmp/root" run_pack true
grep -q "herdr-core was not installed: not installing herdr-core as root" <<< "$out" || fail "root: no refusal: $out"
[[ ! -s "$CURL_LOG" && ! -s "$ORDER_LOG" && ! -e "$BIN" && ! -L "$BIN" ]] || fail "root: downloaded, ran or installed: $(cat "$CURL_LOG" "$ORDER_LOG")"
reset; agents_only; make_release macos-aarch64 bundle
HERDR_CORE_INSTALL_DIR="$tmp/elsewhere" run_pack true
grep -q "herdr-core was not installed: not installing herdr-core in $tmp/elsewhere: on macOS Herdr Core.app installs only under your home" <<< "$out" \
    || fail "outside home: no refusal: $out"
[[ ! -s "$CURL_LOG" && ! -s "$ORDER_LOG" && ! -e "$tmp/elsewhere" ]] || fail "outside home: downloaded, ran or installed: $(cat "$CURL_LOG" "$ORDER_LOG")"
pass "macOS: root, or a directory outside your home, is refused before any download"

# 19. A checksum mismatch (Linux): refused, nothing installed or left.
reset; agents_only; make_release linux-aarch64 plain "$(printf 'a%.0s' {1..64})"
LINGER=yes run_pack false
grep -q "herdr-core was not installed: herdr-core checksum mismatch (expected a\{64\}, got [0-9a-f]\{64\}); nothing installed" <<< "$out" \
    || fail "no checksum refusal: $out"
[[ ! -e "$BIN" && ! -L "$HCL" && ! -s "$HC_LOG" ]] || fail "a mismatched download was installed or run"
grep -q "herdr-core pack complete" <<< "$out" || fail "the pack stopped"
no_leftovers "checksum mismatch"
pass "a download whose sha256 doesn't match the manifest is refused, nothing left behind"

# 20. Linux: the binary copied in (no bundle, no codesign), hc linked to it,
# both recorded, not started.
reset; agents_only; make_release linux-aarch64 plain
LINGER=yes run_pack false
[[ -f "$BIN" && ! -L "$BIN" && -x "$BIN" ]] || fail "binary not installed: $out"
cmp -s "$BIN" "$tmp/build/herdr-core" || fail "installed binary differs from the release's"
[[ -L "$HCL" && "$(readlink "$HCL")" == herdr-core ]] || fail "hc not linked to herdr-core"
[[ "$(sed -n 2p "$CURL_LOG")" == "https://releases.herdr.dev/core/0.1.23/herdr-core-linux-aarch64.tar.gz?src=install" ]] \
    || fail "download URL: $(cat "$CURL_LOG")"
[[ ! -s "$CS_LOG" && ! -s "$HC_LOG" && ! -e "$SHARE" ]] || fail "Linux ran codesign, the core, or made a bundle dir"
for p in "$BIN" "$HCL"; do grep -qxF "tool $p" "$TUIDEV_MANIFEST_FILE" || fail "not recorded: tool $p"; done
if grep -q "^tool .*/share/" "$TUIDEV_MANIFEST_FILE"; then fail "Linux recorded a bundle dir"; fi
grep -q "herdr-core 0.1.23 installed to $BIN (its sha256 checked)" <<< "$out" || fail "no success line: $out"
grep -q "herdr-core pack complete" <<< "$out" || fail "the pack stopped"
no_leftovers "Linux install"
pass "Linux: the binary copied into ~/.local/bin, hc linked, both recorded, no core started"

# 21. update.sh --check names herdr-core update; --packages runs it for a
# release install in ~/.local/bin, whether tuidev or Herdr's installer put it there.
export TUIDEV_REPO="$tmp/repo"; git init -q "$TUIDEV_REPO"
printf 'profile=custom\ncore=false\nremote=false\nsandbox=false\nui=false\nextras=false\nextra_packs=herdr-core\n' > "$TUIDEV_STATE_DIR/profile"
for t in sudo apt-get apt-cache dpkg; do printf '#!/bin/sh\nexit 1\n' > "$tmp/linux/$t"; chmod +x "$tmp/linux/$t"; done
run_update() { (cd "$tmp" && PATH="$LINUX_PATH" bash "$REPO_DIR/scripts/update.sh" "$@" < /dev/null 2>&1); }
: > "$HC_LOG"; : > "$CURL_LOG"
out="$(run_update --check)" || fail "update --check: $out"
[[ "$out" == *"herdr-core (0.1.23, installed by tuidev, updates itself)"* && "$out" == *"--packages runs herdr-core update"* ]] \
    || fail "--check: $out"
[[ ! -s "$HC_LOG" && ! -s "$CURL_LOG" ]] || fail "--check ran or fetched something: $(cat "$HC_LOG" "$CURL_LOG")"
out="$(run_update --packages --yes)" || fail "update --packages: $out"
grep -qx "core update" "$HC_LOG" || fail "--packages did not run herdr-core update: $(cat "$HC_LOG") $out"
[[ ! -s "$CURL_LOG" ]] || fail "--packages downloaded herdr-core itself"
grep -vxF "tool $BIN" "$TUIDEV_MANIFEST_FILE" > "$tmp/m" && mv "$tmp/m" "$TUIDEV_MANIFEST_FILE"
: > "$HC_LOG"
out="$(run_update --packages --yes)" || fail "update --packages (not tuidev's): $out"
[[ "$out" == *"herdr-core (0.1.23, not installed by tuidev: Herdr's installer or app, updates itself)"* ]] || fail "not tuidev's: $out"
grep -qx "core update" "$HC_LOG" || fail "--packages did not update Herdr's own release install: $(cat "$HC_LOG") $out"
for t in sudo apt-get apt-cache dpkg; do rm -f "$tmp/linux/$t"; done
pass "update.sh: --check names herdr-core update, --packages runs it for any release install in ~/.local/bin"

# 21b. herdr_core_install_kind: an unrecorded plain file is Herdr's release
# on Linux, but on macOS (where Herdr links into its signed bundle) a build of
# the user's own: other. Recorded, it is tuidev's either way.
kind_of() { (  # kind_of MAC
    # shellcheck source=./herdr_core.sh disable=SC1091
    . "$REPO_DIR/scripts/lib/herdr_core.sh"
    # shellcheck disable=SC2329
    if [[ "$1" == true ]]; then is_macos() { return 0; }; else is_macos() { return 1; }; fi
    herdr_core_install_kind
); }
reset; mkdir -p "$HOME/.local/bin" "$HOME/.local/share/herdr-core/Herdr Core.app/Contents/MacOS"
printf '#!/bin/sh\n' > "$BIN"; chmod +x "$BIN"
[[ "$(kind_of false)" == release ]] || fail "Linux, unrecorded plain file: $(kind_of false)"
[[ "$(kind_of true)" == other ]] || fail "macOS, unrecorded plain file: $(kind_of true)"
mkdir -p "$TUIDEV_STATE_DIR"; printf 'tool %s\n' "$BIN" > "$TUIDEV_MANIFEST_FILE"
[[ "$(kind_of true)" == tuidev ]] || fail "macOS, recorded plain file: $(kind_of true)"
rm -f "$BIN" "$TUIDEV_MANIFEST_FILE"
cp /bin/sh "$HOME/.local/share/herdr-core/Herdr Core.app/Contents/MacOS/herdr-core"
ln -s "$HOME/.local/share/herdr-core/Herdr Core.app/Contents/MacOS/herdr-core" "$BIN"
[[ "$(kind_of true)" == release ]] || fail "macOS, unrecorded link into the bundle: $(kind_of true)"
pass "herdr_core_install_kind: a plain unrecorded file is release on Linux, other on macOS; Herdr's bundle link is release"

# 22. tuidev check --fix's configs repair (fix_configs: update.sh --configs
# with TUIDEV_CONFIGS_ONLY=1) on Linux, with packs that would install
# packages through sudo (ci) and download releases (herdr, herdr-core): no
# sudo, no curl, no package manager; the configs are written and the version
# recorded. A plain update --configs, which does install, shows the
# stand-ins are reached.
reset; agents_only; mkdir -p "$TUIDEV_STATE_DIR"
printf 'profile=custom\ncore=false\nremote=false\nsandbox=false\nui=false\nextras=false\nextra_packs=herdr-core herdr ci\n' > "$TUIDEV_STATE_DIR/profile"
SUDO_LOG="$tmp/sudo.log"; export SUDO_LOG
# shellcheck disable=SC2016  # expands in the stand-ins
printf '#!/bin/sh\necho "sudo $*" >> "$SUDO_LOG"\n[ "$1" = -n ] && shift\nexec "$@"\n' > "$tmp/linux/sudo"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "apt-get $*" >> "$SUDO_LOG"\n' > "$tmp/linux/apt-get"
printf '#!/bin/sh\necho "  Candidate: 1.0"\n' > "$tmp/linux/apt-cache"
printf '#!/bin/sh\nexit 1\n' > "$tmp/linux/dpkg"
chmod +x "$tmp/linux/sudo" "$tmp/linux/apt-get" "$tmp/linux/apt-cache" "$tmp/linux/dpkg"
fix_configs_run() (
    PATH="$LINUX_PATH"
    # shellcheck source=./ui.sh disable=SC1091
    . "$SCRIPT_DIR/ui.sh"
    # shellcheck source=./lock.sh disable=SC1091
    . "$SCRIPT_DIR/lock.sh"
    eval "$(sed -n '/^fix_configs() {/,/^}/p' "$REPO_DIR/scripts/health_check.sh")"
    rc=0
    cd "$tmp" && tuidev_update_lock > /dev/null || exit 1
    fix_configs 2>&1 || rc=$?
    tuidev_update_unlock
    exit "$rc"
)
: > "$SUDO_LOG"; : > "$CURL_LOG"
out="$(LINGER=yes fix_configs_run)" || fail "fix_configs: $(tail -20 <<< "$out")"
[[ ! -s "$SUDO_LOG" ]] || fail "--fix's configs repair ran sudo or a package manager: $(cat "$SUDO_LOG")"
[[ ! -s "$CURL_LOG" ]] || fail "--fix's configs repair downloaded: $(cat "$CURL_LOG")"
[[ ! -e "$BIN" && ! -L "$BIN" && ! -e "$HOME/.local/bin/herdr" ]] || fail "--fix's configs repair installed herdr or herdr-core"
if grep -q '^tool ' "$TUIDEV_MANIFEST_FILE"; then fail "--fix's configs repair recorded a tool: $(grep '^tool ' "$TUIDEV_MANIFEST_FILE")"; fi
[[ -f "$TMR" && -f "$TUIDEV_STATE_DIR/shell.d/hc-auto.zsh" ]] || fail "--fix's configs repair did not write the configs: $out"
[[ "$(cat "$TUIDEV_STATE_DIR/version" 2>/dev/null)" == "$(cat "$REPO_DIR/VERSION")" ]] || fail "--fix's configs repair did not record the version: $out"
if grep -q "⚠ \(herdr not installed\|herdr-core was not installed\|some ci tools\)" <<< "$out"; then fail "a pack warned about an install it skipped: $(grep '⚠' <<< "$out")"; fi
# The same run without TUIDEV_CONFIGS_ONLY asks sudo and both release servers.
: > "$SUDO_LOG"; : > "$CURL_LOG"
out="$(cd "$tmp" && LINGER=yes PATH="$LINUX_PATH" bash "$REPO_DIR/scripts/update.sh" --configs --yes --no-check < /dev/null 2>&1)" \
    || fail "update --configs: $(tail -20 <<< "$out")"
for want in "sudo -n:$SUDO_LOG" "releases.herdr.dev:$CURL_LOG" "api.github.com:$CURL_LOG"; do
    grep -q "${want%%:*}" "${want#*:}" || fail "a plain update --configs did not reach ${want%%:*}: $(cat "$SUDO_LOG" "$CURL_LOG")"
done
rm -f "$tmp/linux/sudo" "$tmp/linux/apt-get" "$tmp/linux/apt-cache" "$tmp/linux/dpkg"
pass "tuidev check --fix's configs repair: configs written, version recorded; no sudo, package manager or download"
