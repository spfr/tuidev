#!/bin/bash
# Unit tests for fan control: lib/agents/cool.sh (the daemon's status file,
# `agents cool`, the tsv's cool row), the menu's Fans line and `temp` title
# token, and tuidev-fan's curve, takeover and hand-back (lib/fan/tuidev-fan.swift,
# built here when swiftc is around; its `curve` and `selftest` commands need
# no fans and no root).
# Run: bash scripts/lib/test_agents_cool.sh  -> exit 0 on pass.
#
# Everything runs in temp dirs with a fixed clock (AGENTS_NOW), a stand-in
# daemon plist and status file (AGENTS_FAN_PLIST, AGENTS_FAN_DIR): no SMC is
# touched and nothing runs as root.

# Tests change variables inside ( … ) on purpose; the stub's $1 is its own;
# a stand-in _agents_notify is called by agents_cool, not by name here.
# shellcheck disable=SC2030,SC2031,SC2034,SC2329
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
for v in XDG_CONFIG_HOME XDG_STATE_HOME TUIDEV_STATE_DIR AGENTS_HISTORY; do unset "$v"; done
export HOME="$tmp/home" NO_COLOR=1 TZ=UTC AGENTS_CONF="$tmp/none.conf" AGENTS_DATA_DIR="$tmp/data" AGENTS_RUN_DIR="$tmp/run"
export AGENTS_TESTING=1 AGENTS_NO_HERDR=1
export AGENTS_FAN_PLIST="$tmp/dev.tuidev.fan.plist" AGENTS_FAN_DIR="$tmp/fan"
NOW=1792170000   # Fri 2026-10-16 17:00:00 UTC
export AGENTS_NOW="$NOW"
mkdir -p "$HOME" "$AGENTS_FAN_DIR"

# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }
T=$'\t'

# status UPDATED CONTROL — the daemon's status file, as tuidev-fan writes it.
status() {
    printf '%s\n' "updated${T}$1${T}2" "proto${T}2" "mode${T}auto${T}60${T}95" "soc${T}78.6${T}83.0" "pressure${T}0" \
        "control${T}$2${T}0" "fan${T}0${T}3502${T}3500${T}1350${T}5777${T}manual" \
        "fan${T}1${T}3484${T}3500${T}1350${T}5777${T}manual" > "$AGENTS_FAN_DIR/status"
}
# old_status UPDATED CONTROL — the same, as a daemon built before the proto
# line wrote it.
old_status() {
    status "$@"
    grep -v "^proto${T}" "$AGENTS_FAN_DIR/status" > "$AGENTS_FAN_DIR/status.old"
    mv "$AGENTS_FAN_DIR/status.old" "$AGENTS_FAN_DIR/status"
}

# --- 1. Not installed ------------------------------------------------------------------
[[ "$(agents_cool_state)" == "absent${T}-${T}-${T}-${T}-${T}-${T}-${T}-${T}-${T}-" ]] || fail "absent state: $(agents_cool_state)"
out="$(agents_cool 2>&1)" && fail "agents cool succeeded without the daemon"
[[ "$out" == *"--pack cooling"* ]] || fail "absent: no install hint: $out"
[[ -z "$(_agents_cool_row)" ]] || fail "a cool row without the pack: $(_agents_cool_row)"
pass "not installed: absent, no tsv row, and agents cool says how to install it"

# --- 2. Running, and stopped ---------------------------------------------------------------
touch "$AGENTS_FAN_PLIST"
status $((NOW - 3)) tuidev
[[ "$(agents_cool_state)" == "on${T}auto${T}78${T}tuidev${T}3502,3484${T}60${T}95${T}0${T}-${T}-" ]] || fail "on state: $(agents_cool_state)"
out="$(agents_cool status)" || fail "status failed: $out"
[[ "$out" == *"tuidev holds them · mode auto (60–95 °C)"* && "$out" == *"SoC: 78 °C"* && "$out" == *"fan 1: 3484 rpm"* ]] || fail "status text: $out"
status $((NOW - 45)) tuidev
[[ "$(agents_cool_state)" == "stale${T}auto${T}"* ]] || fail "stale state: $(agents_cool_state)"
out="$(agents_cool 2>&1)" && fail "a stopped daemon reported as fine"
[[ "$out" == *"isn't running"* && "$out" == *"launchctl bootstrap"* ]] || fail "stale text: $out"
rm -f "$AGENTS_FAN_DIR/status"
[[ "$(agents_cool_state)" == "stale${T}"* ]] || fail "installed with no status file is not stale"
pass "running: mode, SoC, fans; a status older than 30 s (or none) is stale"

# --- 2b. The daemon can't take the fans -----------------------------------------------------
# Its status file says why (an `error` line); agents cool repeats it and fails.
REFUSED="fan control failed 3 times, retrying in 5 min: F1Md: the SMC took the write, but it still reads 0 (macOS kept the fan)"
status $((NOW - 3)) macos
printf '%s\n' "error${T}$REFUSED" >> "$AGENTS_FAN_DIR/status"
[[ "$(agents_cool_state)" == "on${T}auto${T}78${T}macos${T}3502,3484${T}60${T}95${T}0${T}$REFUSED${T}-" ]] || fail "error state: $(agents_cool_state)"
rc=0; out="$(agents_cool status)" || rc=$?
[[ $rc -eq 1 ]] || fail "a daemon that can't take the fans reported as fine ($rc)"
[[ "$out" == *"macOS runs them · mode auto"* && "$out" == *"the daemon can't run the fans: $REFUSED"* ]] || fail "error text: $out"
[[ "$(_agents_cool_row)" == "cool${T}on${T}auto${T}"*"${T}$REFUSED${T}-" ]] || fail "error not in the tsv row: $(_agents_cool_row)"
# An error with the fans still tuidev's is a hand-back that failed: never
# "macOS runs them".
STUCK="release failed: F0Md: IOKit error 0xe00002c2"
status $((NOW - 3)) tuidev
printf '%s\n' "error${T}$STUCK" >> "$AGENTS_FAN_DIR/status"
rc=0; out="$(agents_cool status)" || rc=$?
[[ $rc -eq 1 ]] || fail "a daemon that can't hand the fans back reported as fine ($rc)"
[[ "$out" == *"tuidev holds them"* && "$out" == *"the daemon can't hand the fans back to macOS: $STUCK"* && "$out" != *"can't run the fans"* ]] \
    || fail "hand-back error text: $out"
pass "refused: agents cool says why the daemon doesn't hold the fans (or can't hand them back), and fails"

# --- 2c. A daemon older than this agents ------------------------------------------------------
# Its status file has no proto line, and it never cleared its error line
# after one failure: the line is not read. agents cool says the daemon is old
# and how to rebuild it, once, and a healthy one doesn't fail.
old_status $((NOW - 3)) macos
printf '%s\n' "error${T}$REFUSED" >> "$AGENTS_FAN_DIR/status"
[[ "$(agents_cool_state)" == "on${T}auto${T}78${T}macos${T}3502,3484${T}60${T}95${T}0${T}old-daemon${T}-" ]] || fail "old daemon state: $(agents_cool_state)"
rc=0; out="$(agents_cool status 2>&1)" || rc=$?
[[ $rc -eq 0 ]] || fail "an old daemon's stale error fails agents cool ($rc): $out"
[[ "$out" == *"macOS runs them · mode auto"* && "$out" != *"can't run the fans"* && "$out" != *"SMC took the write"* && "$out" != *"not applied"* ]] \
    || fail "an old daemon's stale error is shown: $out"
[[ "$(printf '%s\n' "$out" | grep -c 'older than this tuidev')" == 1 && "$out" == *"tuidev install --pack cooling"* ]] || fail "old daemon: no rebuild hint, or more than one: $out"
[[ "$(_agents_cool_row)" == "cool${T}on${T}auto${T}"*"${T}0${T}old-daemon${T}-" ]] || fail "old daemon not in the tsv row: $(_agents_cool_row)"
old_status $((NOW - 3)) tuidev
rc=0; out="$(agents_cool status 2>&1)" || rc=$?
[[ $rc -eq 0 && "$out" == *"tuidev holds them"* && "$out" == *"older than this tuidev"* ]] || fail "a healthy old daemon ($rc): $out"
# A proto below 2, or one that is no number, is an old daemon's too.
status $((NOW - 3)) macos
sed "s/^proto${T}2\$/proto${T}1/" "$AGENTS_FAN_DIR/status" > "$AGENTS_FAN_DIR/status.old" && mv "$AGENTS_FAN_DIR/status.old" "$AGENTS_FAN_DIR/status"
[[ "$(agents_cool_state)" == *"${T}old-daemon${T}-" ]] || fail "proto 1 is not old: $(agents_cool_state)"
status $((NOW - 3)) macos
[[ "$(agents_cool_state)" == *"${T}0${T}-${T}-" ]] || fail "a current daemon reads as old: $(agents_cool_state)"
# Proto 3 (the stall guard's) reads as current too.
sed "s/^proto${T}2\$/proto${T}3/" "$AGENTS_FAN_DIR/status" > "$AGENTS_FAN_DIR/status.new" && mv "$AGENTS_FAN_DIR/status.new" "$AGENTS_FAN_DIR/status"
[[ "$(agents_cool_state)" == "on${T}auto${T}78${T}macos${T}3502,3484${T}60${T}95${T}0${T}-${T}-" ]] || fail "proto 3 reads as old: $(agents_cool_state)"
pass "old daemon: its error line is not read, agents cool says how to rebuild it and exits 0, the tsv row says old-daemon"

# --- 2d. Fans that are still spinning up -------------------------------------------------------
# Just taken from rest, a fan's tachometer reads 0 until it turns: held (manual)
# with a target and below half its minimum, it is "starting", never "0 rpm".
# spinning UPDATED CONTROL ACTUAL0 ACTUAL1 [PROTO] — both fans held at 3100
# rpm, by a daemon with the stall guard (proto 3) unless PROTO says otherwise.
spinning() {
    printf '%s\n' "updated${T}$1${T}2" "proto${T}${5:-3}" "mode${T}quiet${T}70${T}100" "soc${T}86.2${T}86.9" "pressure${T}0" \
        "control${T}$2${T}0" "fan${T}0${T}$3${T}3100${T}1350${T}5777${T}manual" \
        "fan${T}1${T}$4${T}3100${T}1350${T}5777${T}manual" > "$AGENTS_FAN_DIR/status"
}
spinning $((NOW - 3)) tuidev 0 0
[[ "$(agents_cool_state)" == "on${T}quiet${T}86${T}tuidev${T}0,0${T}70${T}100${T}0${T}-${T}3100,3100" ]] || fail "starting state: $(agents_cool_state)"
rc=0; out="$(agents_cool status)" || rc=$?
[[ $rc -eq 0 && "$out" == *"tuidev holds them · mode quiet"* && "$out" == *"fan 0: starting (target 3100 rpm)"* && "$out" == *"fan 1: starting (target 3100 rpm)"* \
    && "$out" != *": 0 rpm"* ]] || fail "starting fans read as stopped ($rc): $out"
[[ "$(_agents_cool_row)" == "cool${T}on${T}quiet${T}"*"${T}-${T}3100,3100" ]] || fail "starting not in the tsv row: $(_agents_cool_row)"
# One spun up, one not; the line is half the minimum (1350 / 2).
spinning $((NOW - 3)) tuidev 674 675
[[ "$(agents_cool_state)" == *"${T}674,675${T}"*"${T}3100,-" ]] || fail "half the minimum: $(agents_cool_state)"
out="$(agents_cool status)"
[[ "$out" == *"fan 0: starting (target 3100 rpm)"* && "$out" == *"fan 1: 675 rpm"* ]] || fail "one starting, one turning: $out"
# A fan that reads manual while the daemon holds nothing is no takeover: its 0 stands.
spinning $((NOW - 3)) macos 0 2900
[[ "$(agents_cool_state)" == *"${T}-${T}-" ]] || fail "starting without the daemon holding the fans: $(agents_cool_state)"
out="$(agents_cool status)"
[[ "$out" == *"fan 0: 0 rpm"* && "$out" == *"fan 1: 2900 rpm"* && "$out" != *starting* ]] || fail "stray manual fan reads as starting: $out"
# An auto fan (macOS's) at 0 is idle, not starting.
spinning $((NOW - 3)) tuidev 0 0
sed "s/${T}manual\$/${T}auto/" "$AGENTS_FAN_DIR/status" > "$AGENTS_FAN_DIR/status.new" && mv "$AGENTS_FAN_DIR/status.new" "$AGENTS_FAN_DIR/status"
[[ "$(agents_cool_state)" == *"${T}0,0${T}"*"${T}-${T}-" ]] || fail "an auto fan at 0 is starting: $(agents_cool_state)"
# A daemon without the stall guard (proto 2) never gives a dead fan up, so
# its fans show their rpm, 0 included, as before.
spinning $((NOW - 3)) tuidev 0 0 2
[[ "$(agents_cool_state)" == "on${T}quiet${T}86${T}tuidev${T}0,0${T}70${T}100${T}0${T}-${T}-" ]] || fail "proto 2 shows starting: $(agents_cool_state)"
out="$(agents_cool status)"
[[ "$out" == *"fan 0: 0 rpm"* && "$out" == *"fan 1: 0 rpm"* && "$out" != *starting* ]] || fail "proto 2: $out"
# A stall whose hand-back the SMC refused, as the daemon writes it (its
# selftest checks the same lines): the fans are still held, manual, at 0 rpm
# with a target, nobody turning them. That is never "starting".
STALL="fan 0 read 0 rpm for 30 s at a target of 5777 rpm: gave the fans up to macOS, retrying in 5 min"
STALL_STUCK="release failed: F0Md: the SMC refused it (0x82); $STALL"
printf '%s\n' "updated${T}$((NOW - 3))${T}2" "proto${T}3" "mode${T}max${T}60${T}95" "soc${T}50.0${T}50.0" "pressure${T}0" \
    "input${T}sustained" "control${T}tuidev${T}0" "fan${T}0${T}0${T}5777${T}1350${T}5777${T}manual" \
    "fan${T}1${T}1400${T}5777${T}1350${T}5777${T}manual" "error${T}$STALL_STUCK" > "$AGENTS_FAN_DIR/status"
[[ "$(agents_cool_state)" == "on${T}max${T}50${T}tuidev${T}0,1400${T}60${T}95${T}0${T}$STALL_STUCK${T}-" ]] || fail "refused hand-back after a stall: $(agents_cool_state)"
rc=0; out="$(agents_cool status)" || rc=$?
[[ $rc -eq 1 && "$out" == *"fan 0: 0 rpm"* && "$out" != *starting* && "$out" == *"the daemon can't hand the fans back to macOS: $STALL_STUCK"* ]] \
    || fail "refused hand-back after a stall reads as starting, or hides why ($rc): $out"
STALL_ROW="$(_agents_cool_row)"
pass "starting: a held fan below half its minimum reads starting (target N rpm), in agents cool and the tsv row; not with an error, from a proto 2 daemon, or for an auto or stray fan at 0"

# --- 3. Switching the mode -------------------------------------------------------------------
printf 'auto\n' > "$AGENTS_FAN_DIR/mode"
out="$(agents_cool max)" || fail "max failed"
[[ "$(cat "$AGENTS_FAN_DIR/mode")" == max ]] || fail "max not written"
# The switch is asked for, not confirmed: the daemon may be refused the fans.
[[ "$out" == "Fans: asked for full speed"* && "$out" == *"agents cool shows whether the fans follow"* && "$out" != *"applies it"* ]] \
    || fail "the switch promises what only the daemon knows: $out"
# The banner (--notify) is posted before the daemon has tried: for every mode
# it says what was asked, like the terminal line. A stand-in records it; no
# real notification is posted.
for mode in cool auto quiet max off; do
    : > "$tmp/banner"
    out="$( _agents_notify() { printf '%s\n' "$1" >> "$tmp/banner"; }; agents_cool "$mode" --notify )" || fail "$mode --notify failed"
    banner="$(cat "$tmp/banner")"
    [[ "$banner" == "Fans: asked "* && "$(printf '%s\n' "$banner" | wc -l)" -eq 1 && "$out" == "$banner (the daemon acts on it at once;"* ]] \
        || fail "$mode: the banner announces what the daemon has not done yet: '$banner' (terminal: $out)"
done
[[ "$banner" == "Fans: asked to leave them to macOS" ]] || fail "off banner: $banner"
: > "$tmp/banner"; ( _agents_notify() { echo x >> "$tmp/banner"; }; agents_cool max >/dev/null )
[[ ! -s "$tmp/banner" ]] || fail "a banner without --notify"
agents_cool quiet >/dev/null || fail "quiet failed"
[[ "$(cat "$AGENTS_FAN_DIR/mode")" == quiet ]] || fail "quiet not written"
agents_cool off >/dev/null || fail "off failed"
[[ "$(cat "$AGENTS_FAN_DIR/mode")" == off ]] || fail "off not written"
rc=0; agents_cool loud >/dev/null 2>&1 || rc=$?
[[ $rc -eq 2 ]] || fail "a bad mode was not a usage error ($rc)"
[[ "$(cat "$AGENTS_FAN_DIR/mode")" == off ]] || fail "a bad mode changed the file"
chmod 0444 "$AGENTS_FAN_DIR/mode"
if [[ ! -w "$AGENTS_FAN_DIR/mode" ]]; then   # root writes anyway
    out="$(agents_cool auto 2>&1)" && fail "an unwritable mode file succeeded"
    [[ "$out" == *"root:admin 0664"* ]] || fail "unwritable: $out"
fi
chmod 0644 "$AGENTS_FAN_DIR/mode"
pass "cool|auto|quiet|max|off write the mode file and say what was asked (the banner too); a bad mode or an unwritable file changes nothing"

# --- 4. The menu ---------------------------------------------------------------------------
cat > "$tmp/agents-stub" <<EOF
#!/bin/bash
case "\$1" in tsv) cat "$tmp/tsv" ;; esac
EOF
chmod +x "$tmp/agents-stub"
menu() { AGENTS_BIN="$tmp/agents-stub" bash "$REPO_DIR/configs/swiftbar/agents.10s.sh"; }
sys="sys${T}12${T}2.1${T}14${T}40${T}normal${T}80${T}charging"
printf '%s\n' "$sys" "thermal${T}0${T}nominal" "cool${T}on${T}auto${T}78${T}tuidev${T}3502,3610${T}60${T}95${T}0" \
    "conf${T}AGENTS_BAR_TITLE${T}count temp" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fans 3610 rpm · SoC 78 °C · balanced | sfimage=fan"* ]] || fail "menu Fans line: $(printf '%s\n' "$m" | grep -i fan)"
[[ "$m" == *"--Balanced (from 60 °C) | "*"param1=cool param2=auto param3=--notify checked=true"* ]] || fail "Balanced not checked: $m"
# checked=true is a parameter, never part of an item's text.
[[ "$(printf '%s\n' "$m" | grep -c 'checked=true |')" == 0 ]] || fail "checked=true in an item's text"
[[ "$(printf '%s\n' "$m" | grep 'param1=cool' | grep -c 'checked=true')" == 1 ]] || fail "not exactly one fan mode checked"
[[ "$m" == *"--Now: minimum at 60 °C, full speed at 95 °C"* ]] || fail "range line"
[[ "$m" == *"--Cool: palms first (from 55 °C) | "*"param2=cool param3=--notify"* && "$m" == *"--Quiet (from 70 °C) | "*"param2=quiet"* ]] || fail "Cool/Quiet items: $m"
[[ "$m" == *"--Max: full speed | "*"param1=cool param2=max param3=--notify"* ]] || fail "Max item: $m"
[[ "$(printf '%s\n' "$m" | head -1)" == *":thermometer.medium: 78°"* ]] || fail "temp title token: $(printf '%s\n' "$m" | head -1)"
printf '%s\n' "$sys" "cool${T}on${T}auto${T}55${T}macos${T}1350,1458${T}60${T}95${T}0" > "$tmp/tsv"
[[ "$(menu)" == *"Fans 1458 rpm · SoC 55 °C · balanced (macOS below 60 °C)"* ]] || fail "auto below the curve"
# The same row with the ERROR field "-" (what agents writes) reads the same.
printf '%s\n' "$sys" "cool${T}on${T}auto${T}55${T}macos${T}1350,1458${T}60${T}95${T}0${T}-" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fans 1458 rpm · SoC 55 °C · balanced (macOS below 60 °C) | sfimage=fan"* && "$m" != *"not applied"* && "$m" != *"fan control failing"* ]] \
    || fail "a healthy row with the ERROR field: $(printf '%s\n' "$m" | grep -i fan)"
# The daemon can't take the fans: the mode is set and not applied, with why.
printf '%s\n' "$sys" "cool${T}on${T}max${T}72${T}macos${T}1521,1642${T}60${T}95${T}0${T}$REFUSED | x" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fans 1642 rpm · SoC 72 °C · max · not applied | sfimage=fan"* ]] || fail "refused Fans line: $(printf '%s\n' "$m" | grep -i fan)"
[[ "$m" == *"--The daemon can't run the fans: macOS runs them | size=11"* && "$m" == *"--$REFUSED ¦ x | symbolize=false size=11"* ]] \
    || fail "refused: no reason in the menu: $(printf '%s\n' "$m" | grep -i -A3 'not applied')"
[[ "$m" == *"· fan control failing | sfimage=fan"* ]] || fail "refused: the System line doesn't say so: $(printf '%s\n' "$m" | grep CPU)"
[[ "$m" == *"--Max: full speed | "*"checked=true"* ]] || fail "refused: the mode is no longer checked"
printf '%s\n' "$sys" "cool${T}on${T}auto${T}72${T}macos${T}1521,1642${T}60${T}95${T}0${T}$REFUSED" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"· SoC 72 °C · balanced · not applied | sfimage=fan"* && "$m" != *"macOS below"* ]] || fail "refused in auto: $(printf '%s\n' "$m" | grep -i fan)"
# A hand-back that failed (the fans still tuidev's): not "macOS runs them".
printf '%s\n' "$sys" "cool${T}on${T}off${T}48${T}tuidev${T}3500,3480${T}60${T}95${T}0${T}$STUCK" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fans 3500 rpm · SoC 48 °C · macOS · not applied | sfimage=fan"* && "$m" == *"--The daemon can't hand the fans back to macOS | size=11"* \
    && "$m" == *"--$STUCK | symbolize=false size=11"* && "$m" != *"can't run the fans"* ]] \
    || fail "hand-back failure in the menu: $(printf '%s\n' "$m" | grep -i -A3 'not applied')"
# An old daemon: nothing is said to fail, and a plain row says how to rebuild it.
printf '%s\n' "$sys" "cool${T}on${T}max${T}72${T}macos${T}1521,1642${T}60${T}95${T}0${T}old-daemon" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fans 1642 rpm · SoC 72 °C · max | sfimage=fan bash=\"$tmp/agents-stub\" param1=open-term terminal=false param2=--hold param3=cool param4=status"$'\n'* &&"$m" != *"not applied"* && "$m" != *"fan control failing"* && "$m" != *"can't run the fans"* ]] \
    || fail "old daemon: the Fans line warns: $(printf '%s\n' "$m" | grep -i fan)"
[[ "$m" == *"--Update the fan daemon (older than this tuidev): tuidev install --pack cooling | size=11"* && "$m" == *"--Max: full speed | "*"checked=true"* ]] \
    || fail "old daemon: no hint row: $(printf '%s\n' "$m" | grep -i -A3 '^Fans')"
printf '%s\n' "$sys" "cool${T}on${T}auto${T}55${T}macos${T}1350,1458${T}60${T}95${T}0${T}old-daemon" > "$tmp/tsv"
[[ "$(menu)" == *"· balanced (macOS below 60 °C) | sfimage=fan bash=\"$tmp/agents-stub\" param1=open-term terminal=false param2=--hold param3=cool param4=status"$'\n'* ]] || fail "old daemon in auto: $(menu | grep -i '^Fans')"
printf '%s\n' "$sys" "cool${T}on${T}auto${T}55${T}macos${T}1350,1458${T}60${T}95${T}0${T}-" > "$tmp/tsv"
[[ "$(menu)" != *"Update the fan daemon"* ]] || fail "a current daemon gets the update hint"
# Fans spinning up: none turning yet reads starting with the target; one
# turning stands for them all, as before.
printf '%s\n' "$sys" "cool${T}on${T}quiet${T}86${T}tuidev${T}0,0${T}70${T}100${T}0${T}-${T}3100,3100" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fans starting (target 3100 rpm) · SoC 86 °C · quiet | sfimage=fan"* && "$m" != *"Fans 0 rpm"* ]] || fail "starting in the menu: $(printf '%s\n' "$m" | grep -i '^Fans')"
printf '%s\n' "$sys" "cool${T}on${T}quiet${T}86${T}tuidev${T}0,2900${T}70${T}100${T}0${T}-${T}3100,-" > "$tmp/tsv"
[[ "$(menu)" == *"Fans 2900 rpm · SoC 86 °C · quiet | sfimage=fan"* ]] || fail "one fan turning: $(menu | grep -i '^Fans')"
# The refused hand-back after a stall (2d), through agents' own row: not starting.
printf '%s\n' "$sys" "$STALL_ROW" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fans 1400 rpm · SoC 50 °C · max · not applied | sfimage=fan"* && "$m" != *starting* && "$m" == *"--The daemon can't hand the fans back to macOS | size=11"* ]] \
    || fail "refused hand-back after a stall in the menu: $(printf '%s\n' "$m" | grep -i -A2 '^Fans')"
# Even a row that sends STARTING with an error is read as none starting.
printf '%s\n' "$sys" "cool${T}on${T}max${T}50${T}tuidev${T}0,0${T}60${T}95${T}0${T}$STALL_STUCK${T}5777,5777" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fans 0 rpm · SoC 50 °C · max · not applied | sfimage=fan"* && "$m" != *starting* ]] || fail "starting with an error in the menu: $(printf '%s\n' "$m" | grep -i '^Fans')"
printf '%s\n' "$sys" "cool${T}stale${T}auto${T}-${T}-${T}-${T}60${T}95${T}-" > "$tmp/tsv"
m="$(menu)"
[[ "$m" == *"Fan control stopped"* && "$m" != *"--Balanced"* ]] || fail "stale menu: $m"
printf '%s\n' "$sys" "cool${T}absent${T}-${T}-${T}-${T}-${T}-${T}-${T}-" > "$tmp/tsv"
[[ "$(menu)" != *Fan* ]] || fail "a Fans line without the cooling pack"
pass "menu: Fans line with Cool/Balanced/Quiet/Max/Off under System, not applied (with why) when the daemon can't take them or hand them back, an update hint for an old daemon, stopped when stale, none without the pack; temp token"

# --- 5. The curve (tuidev-fan curve) --------------------------------------------------------
# The module cache goes to the temp dir: a sandbox denies the default one.
if [[ "$(uname)" == Darwin ]] && command -v swiftc >/dev/null 2>&1 \
    && swiftc -O -swift-version 5 -module-cache-path "$tmp/mc" "$REPO_DIR/lib/fan/tuidev-fan.swift" -o "$tmp/tuidev-fan" 2>"$tmp/swiftc.err"; then
    c() { "$tmp/tuidev-fan" curve "$@"; }
    [[ "$(c 59 0)" == macos && "$(c 60 0)" == 1350 && "$(c 80 0)" == 3880 && "$(c 95 0)" == 5777 && "$(c 104 0)" == 5777 ]] \
        || fail "curve: 59→$(c 59 0) 60→$(c 60 0) 80→$(c 80 0) 95→$(c 95 0)"
    # Presets: cool 55–85 °C, quiet 70–100 °C, whatever fan.conf says.
    [[ "$(c 54 0 cool)" == macos && "$(c 75 0 cool)" == 4301 && "$(c 85 0 cool)" == 5777 ]] || fail "cool preset: $(c 75 0 cool)"
    [[ "$(c 69 0 quiet)" == macos && "$(c 75 0 quiet)" == 2088 && "$(c 100 0 quiet)" == 5777 ]] || fail "quiet preset: $(c 75 0 quiet)"
    [[ "$(c 50 2)" == 5777 ]] || fail "heavy thermal pressure is not full speed: $(c 50 2)"
    [[ "$(c 50 0 max)" == 5777 && "$(c 99 0 off)" == macos ]] || fail "max/off modes"
    # Engaged (a previous target): hysteresis keeps it to 55 °C, and the
    # target falls at most 150 rpm a tick; it never falls below the minimum.
    [[ "$(c 57 0 auto 60 95 1350 5777 2000)" == 1850 && "$(c 54 0 auto 60 95 1350 5777 2000)" == macos ]] || fail "hysteresis"
    [[ "$(c 61 0 auto 60 95 1350 5777 1400)" == 1476 && "$(c 58 0 auto 60 95 1350 5777 1400)" == 1350 ]] \
        || fail "rise/floor: $(c 61 0 auto 60 95 1350 5777 1400) $(c 58 0 auto 60 95 1350 5777 1400)"
    rc=0; c nan 0 >/dev/null 2>&1 || rc=$?
    [[ $rc -eq 2 && "$(c 70 0 auto 60 60 1350 5777)" == 5777 ]] || fail "nan ($rc) or low = high did not hold"
    pass "curve: balanced 60–95 °C, cool 55–85, quiet 70–100; macOS below, full at heavy pressure, hysteresis and a gentle fall"

    # --- 6. Takeover and hand-back (tuidev-fan selftest) ------------------------------------
    # The daemon's own ticks against a scripted SMC inside the binary: a fan
    # macOS yields on a later write, one it keeps for all 50 (every fan asked
    # for is written back, whatever it reads), one it yields late, a
    # hand-back the SMC refuses, and a held fan that never spins up (handed
    # back after the grace period, not taken again until the back-off is
    # over). No hardware is read or written.
    out="$("$tmp/tuidev-fan" selftest 2>&1)" || fail "tuidev-fan selftest: $out"
    [[ "$out" == "selftest: ok" ]] || fail "tuidev-fan selftest said: $out"
    pass "selftest: taken on write N; a failed takeover hands every fan back, a late one after two ticks; a refused hand-back is retried; a fan stopped 30 s is handed back and backs off"
else
    # With swiftc here, say why it did not build: a skip must not hide an error.
    echo "SKIP: tuidev-fan curve and selftest (needs macOS and swiftc)$(sed -n '1s/^/: /p' "$tmp/swiftc.err" 2>/dev/null)"
fi

echo "all cool tests passed"
