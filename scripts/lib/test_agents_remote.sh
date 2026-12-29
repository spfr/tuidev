#!/bin/bash
# Unit tests for the other-machines commands: lib/agents/remote.sh (machines,
# `agents ports`, push, open) and forward.sh (`agents forward`).
# Run: bash scripts/lib/test_agents_remote.sh  -> exit 0 on pass.
#
# No network and no real ssh: AGENTS_SSH is a stand-in that records its
# arguments and plays the far end, AGENTS_OPEN records what would have been
# opened, AGENTS_BUSY_PORTS says which local ports are taken. No real Rex
# either: its hosts are a fixture, and rex, osascript and open are stand-ins
# on the PATH of the tests that reach them.

# Tests change variables inside ( … ) on purpose; the stand-ins for
# _agents_listeners, _agents_cwds and ps are called by the code under test;
# a $( ) in single quotes is a path that must stay unexpanded.
# shellcheck disable=SC2030,SC2031,SC2034,SC2329,SC2016,SC2013,SC2153,SC2010,SC2143
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
bg=""
srv=""
drop_tmp=""
trap '[[ -z "$bg" ]] || kill $bg 2>/dev/null; [[ -z "$srv" ]] || kill $srv 2>/dev/null; rm -rf "$tmp"; [[ -z "$drop_tmp" ]] || rm -rf "$drop_tmp"' EXIT
for v in XDG_CONFIG_HOME XDG_STATE_HOME TUIDEV_STATE_DIR AGENTS_HISTORY; do unset "$v"; done
export HOME="$tmp/home" NO_COLOR=1 TZ=UTC AGENTS_CONF="$tmp/none.conf" AGENTS_DATA_DIR="$tmp/data" AGENTS_RUN_DIR="$tmp/run"
export AGENTS_TESTING=1 AGENTS_REMOTE_HOSTS="devbox workbox"
NOW=1792170000
export AGENTS_NOW="$NOW" FAKE="$tmp/fake"
mkdir -p "$HOME" "$FAKE"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }
T=$'\t'

# The stand-in ssh. It logs each call's arguments ($FAKE/ssh.log, one line a
# call) and answers by what it was asked: a control command (-O), a forward
# (-L: "up" is a marker file per control socket), or a remote command.
cat > "$tmp/ssh" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE/ssh.log"
sock="" op="" fwd="" conf="" args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        -o|-S|-O|-L) [[ "$1" == -S ]] && sock="$2"; [[ "$1" == -O ]] && op="$2"; [[ "$1" == -L ]] && fwd="$2"; shift 2 ;;
        -G) conf=1; shift ;;
        -*) shift ;;
        *)  args+=("$1"); shift ;;
    esac
done
target="${args[0]}" cmd="${args[1]:-}"
# ssh -G: what your ssh config makes of a name (a file per name; none: nothing).
if [[ -n "$conf" ]]; then cat "$FAKE/G.${target//[^A-Za-z0-9._@-]/_}" 2>/dev/null; exit 0; fi
mark="$FAKE/up.${sock##*/}"
case "$op" in
    check) [[ -e "$mark" ]]; exit ;;
    exit)  rm -f "$mark"; exit 0 ;;
esac
if [[ -n "$fwd" ]]; then
    if [[ -e "$FAKE/refuse" ]]; then echo "Permission denied (publickey)." >&2; exit 255; fi
    : > "$mark"; exit 0
fi
case "$cmd" in
    *"link serve"*)  cat "$FAKE/serve.$target" 2>/dev/null || exit 255 ;;
    *"ports --tsv"*) cat "$FAKE/ports.$target" 2>/dev/null || exit 255 ;;
    *"map --rows"*)  cat "$FAKE/map.$target" 2>/dev/null || exit 255 ;;
    "ps -A -o pid=,ppid=") cat "$FAKE/ps.$target" 2>/dev/null || exit 255 ;;
    *'.local/bin/agents"'*) printf '%s|%s\n' "$target" "${args[*]:1}" >> "$FAKE/remote.log"; [[ ! -e "$FAKE/cancel" ]] || exit 1 ;;
    *"cat > "*)      name="${cmd##*/}"; cat > "$FAKE/pushed.$name"; echo "/srv/u/.cache/tuidev/drop/$name" ;;
    # A far end that swallows whatever stdin it is given, and sends its file
    # whole: the size cap and the caller's own stdin are this side's to keep.
    *"cat < "*)      cat >/dev/null; printf '%s\n' "$cmd" >> "$FAKE/fetch.log"; cat "$FAKE/file.$target" 2>/dev/null || exit 1 ;;
    *) exit 0 ;;
esac
EOF
cat > "$tmp/open" <<'EOF'
#!/bin/bash
printf '%s\n' "$1" >> "$FAKE/opened"
EOF
chmod +x "$tmp/ssh" "$tmp/open"
export AGENTS_SSH="$tmp/ssh" AGENTS_OPEN="$tmp/open" AGENTS_BUSY_PORTS=""

# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"
# Never a real banner on the machine that runs this: a refused click notifies
# when no terminal reads its stderr, which is how a harness runs.
_agents_notify() { :; }

opened() { cat "$FAKE/opened" 2>/dev/null || true; }
reset() { rm -f "$FAKE/opened" "$FAKE/ssh.log"; }
ssh_has_mux() {
    [[ "$1" == *"-o ControlMaster=auto -o ControlPath=$AGENTS_RUN_DIR/ssh/%C -o ControlPersist=120 -o ServerAliveInterval=15 -o ServerAliveCountMax=3"* ]]
}

# --- 1. Machines -------------------------------------------------------------------------
[[ "$(_agents_machines)" == "devbox${T}devbox${T}0"$'\n'"workbox${T}workbox${T}0" ]] || fail "machines: $(_agents_machines)"
_agents_machine devbox && [[ "$_AGENTS_M_TARGET" == devbox ]] || fail "a machine by its label"
_agents_machine me@otherbox && [[ "$_AGENTS_M_LABEL" == me_otherbox && "$_AGENTS_M_TARGET" == me@otherbox ]] || fail "any ssh host is a machine"
out="$(_agents_machine 2>&1)" && fail "two machines and no name was not a question"
[[ "$out" == *"which machine? (devbox workbox)"* ]] || fail "which machine: $out"
( AGENTS_REMOTE_HOSTS=devbox; _agents_machine && [[ "$_AGENTS_M_LABEL" == devbox ]] ) || fail "the only machine is the default"
for bad in "-oProxyCommand=x" "a b" 'x;y' ""; do
    [[ -z "$bad" ]] || { _agents_machine "$bad" 2>/dev/null && fail "accepted the ssh target '$bad'"; }
done
_agents_conf_valid AGENTS_REMOTE_HOSTS "devbox me@workbox ssh://me@box:2222" || fail "valid AGENTS_REMOTE_HOSTS refused"
_agents_conf_valid AGENTS_REMOTE_HOSTS "-oProxyCommand=x" && fail "an option as a host passed the config check"
out="$(AGENTS_REMOTE_HOSTS="devbox -oProxyCommand=x workbox" _agents_machines)"
[[ "$out" == "devbox${T}devbox${T}0"$'\n'"workbox${T}workbox${T}0" ]] || fail "AGENTS_REMOTE_HOSTS machines: $out"
pass "machines: AGENTS_REMOTE_HOSTS; a target that could be an option is never one"

# --- 1b. SSH multiplexing ------------------------------------------------------------------
mode_of() {
    if [[ "${OSTYPE:-}" == darwin* ]]; then /usr/bin/stat -f '%Lp' "$1"; else stat -c '%a' "$1"; fi
}
reset
_agents_ssh_mux devbox true || fail "_agents_ssh_mux failed"
line="$(cat "$FAKE/ssh.log")"
ssh_has_mux "$line" || fail "_agents_ssh_mux options: $line"
[[ "$line" == *"-o ClearAllForwardings=yes"* ]] || fail "_agents_ssh_mux did not clear forwardings: $line"
[[ "$(mode_of "$AGENTS_RUN_DIR/ssh")" == 700 ]] || fail "_agents_ssh_mux dir mode: $(mode_of "$AGENTS_RUN_DIR/ssh")"
( reset; : > "$tmp/notadir"
  AGENTS_RUN_DIR="$tmp/notadir" _agents_ssh_mux devbox true || exit 1
  line="$(cat "$FAKE/ssh.log")"
  [[ "$line" == *"-o ServerAliveInterval=15 -o ServerAliveCountMax=3"* && "$line" != *ControlMaster* && "$line" != *ControlPath* ]] ) \
    || fail "_agents_ssh_mux fallback lost keepalives or kept mux options: $(cat "$FAKE/ssh.log")"
( reset
  AGENTS_RUN_DIR="" _agents_ssh_mux devbox true || exit 1
  line="$(cat "$FAKE/ssh.log")"
  [[ "$line" == *"-o ServerAliveInterval=15 -o ServerAliveCountMax=3"* && "$line" != *ControlMaster* && "$line" != *ControlPath* ]] ) \
    || fail "_agents_ssh_mux empty AGENTS_RUN_DIR did not fall back cleanly: $(cat "$FAKE/ssh.log")"
( reset; mkdir -p "$tmp/symrun" "$tmp/symtarget"
  ln -s "$tmp/symtarget" "$tmp/symrun/ssh"
  AGENTS_RUN_DIR="$tmp/symrun" _agents_ssh_mux devbox true || exit 1
  line="$(cat "$FAKE/ssh.log")"
  [[ "$line" == *"-o ServerAliveInterval=15 -o ServerAliveCountMax=3"* && "$line" != *ControlMaster* && "$line" != *ControlPath* ]] ) \
    || fail "_agents_ssh_mux followed symlinked ssh dir: $(cat "$FAKE/ssh.log")"
reset
pass "ssh mux: shared ControlMaster socket (0700) with 15s keepalives (45s drop), and safe fallback"

# --- 2. Forwards ---------------------------------------------------------------------------
out="$(agents_forward open devbox 5173)" || fail "forward open failed: $out"
[[ "$out" == "http://localhost:5173  ->  devbox:5173" ]] || fail "forward open said: $out"
[[ "$(opened)" == "http://localhost:5173" ]] || fail "the forwarded port was not opened: $(opened)"
grep -q -- "-L 127.0.0.1:5173:localhost:5173 devbox" "$FAKE/ssh.log" || fail "not loopback to loopback: $(cat "$FAKE/ssh.log")"
grep -q -- "-o BatchMode=yes" "$FAKE/ssh.log" || fail "ssh could prompt"
grep -q -- "-o ForwardAgent=no -o ForwardX11=no" "$FAKE/ssh.log" || fail "the tunnel could forward your ssh agent"
! grep -q -- "ClearAllForwardings" "$FAKE/ssh.log" || fail "the tunnel's own -L would be cleared"
! grep -qF -- "ControlPath=$AGENTS_RUN_DIR/ssh/%C" "$FAKE/ssh.log" || fail "a forward shared the mux socket"
grep -q -- "-o ExitOnForwardFailure=yes" "$FAKE/ssh.log" || fail "ssh could hide a failed forward"
[[ "$(cat "$AGENTS_RUN_DIR/forward/f.5173")" == "5173${T}devbox${T}devbox${T}5173${T}$NOW${T}yours" ]] || fail "the record: $(cat "$AGENTS_RUN_DIR/forward/f.5173")"
reset
out="$(agents_forward open --no-open devbox 'http://127.0.0.1:5173/docs?a=1')" || fail "reuse failed"
[[ "$out" == "http://localhost:5173/docs?a=1  ->  devbox:5173" ]] || fail "a URL keeps its path: $out"
! grep -q -- "-L" "$FAKE/ssh.log" || fail "a live forward was opened again"
[[ -z "$(opened)" ]] || fail "--no-open opened"
# The same port of another machine: the next free local port. One in use
# here (3000) is skipped, and a port under 1024 starts at 10000 + PORT.
out="$(agents_forward open --no-open workbox 5173)"; [[ "$out" == "http://localhost:5174  ->  workbox:5173" ]] || fail "second machine: $out"
out="$(AGENTS_BUSY_PORTS="3000 3001" agents_forward open --no-open devbox 3000)"; [[ "$out" == "http://localhost:3002  ->  devbox:3000" ]] || fail "a busy local port: $out"
out="$(agents_forward open --no-open devbox https://localhost/)"; [[ "$out" == "https://localhost:10443/  ->  devbox:443" ]] || fail "a privileged port: $out"
for bad in "http://example.com:80/" "http://localhost:5173/a'b" "ftp://localhost/" "70000" "localhost:1" \
    "http://localhost:1@example.com/" "HTTP://localhost/" "http://localhost./" "http://[::ffff:127.0.0.1]/" \
    "http://localhost:0/" "http://localhost:123456/" "http://%6cocalhost/" 'http://localhost/$(id)' "http://localhost/a b"; do
    agents_forward open --no-open devbox "$bad" >/dev/null 2>&1 && fail "forwarded '$bad'"
done
out="$(agents_forward ls)"
[[ "$out" == *"http://localhost:5173   devbox:5173   active  0m"* && "$out" == *"workbox:5173  active"* ]] || fail "ls: $out"
# A forward whose ssh died is reported, replaced on the next open, and pruned.
rm -f "$FAKE/up.f.5173.sock"
[[ "$(agents_forward ls)" == *"devbox:5173   dead"* ]] || fail "a dead forward not shown as dead"
reset; agents_forward open --no-open devbox 5173 >/dev/null
grep -q -- "-L 127.0.0.1:5173:localhost:5173 devbox" "$FAKE/ssh.log" || fail "a dead forward was not reopened"
rm -f "$FAKE/up.f.5174.sock"
[[ "$(agents_forward close --dead)" == "closed localhost:5174 (workbox:5173)" ]] || fail "close --dead"
[[ "$(agents_forward close devbox 3000)" == "closed localhost:3002 (devbox:3000)" ]] || fail "close MACHINE PORT"
[[ "$(agents_forward close 5173)" == "closed localhost:5173 (devbox:5173)" ]] || fail "close LOCALPORT"
agents_forward close 5173 >/dev/null 2>&1 && fail "closing nothing succeeded"
agents_forward close --all >/dev/null
[[ "$(agents_forward ls)" == "no forwards"* ]] || fail "close --all left some: $(agents_forward ls)"
# ssh's own words when the tunnel does not come up; nothing recorded.
: > "$FAKE/refuse"
out="$(agents_forward open devbox 8080 2>&1)" && fail "a refused forward succeeded"
[[ "$out" == *"no tunnel to devbox:8080: Permission denied (publickey)."* && ! -e "$AGENTS_RUN_DIR/forward/f.8080" ]] || fail "refused: $out"
rm -f "$FAKE/refuse"
pass "forward: loopback only, the same port when free, reuse, dead ones replaced, close, ssh's error passed on"

# --- 2b. What a forward leads to: active, nothing answers, dead; the watcher's minute -------------
# The stand-in probe: logs each port it is asked about, says nothing is served
# on the ports in $FAKE/quiet, and takes a second with $FAKE/slow.
cat > "$tmp/probe" <<'EOF'
#!/bin/bash
printf '%s\n' "$1" >> "$FAKE/probe.log"
[[ ! -e "$FAKE/slow" ]] || sleep 1
# $FAKE/onprobe, when there is one, runs once, inside the first probe: what a click does in that second.
if [[ -f "$FAKE/onprobe" ]] && mkdir "$FAKE/onprobe.once" 2>/dev/null; then . "$FAKE/onprobe"; fi
case " $(cat "$FAKE/quiet" 2>/dev/null) " in *" $1 "*) exit 1 ;; esac
exit 0
EOF
chmod +x "$tmp/probe"
export NOW   # the onprobe snippets run in the probe's own process
onprobe() { rm -rf "$FAKE/onprobe.once"; printf '%s\n' "$1" > "$FAKE/onprobe"; }
noprobe() { rm -rf "$FAKE/onprobe" "$FAKE/onprobe.once"; }
misses() { cut -f1 "$fdir/f.$1.miss" 2>/dev/null; }
sweep_at() { AGENTS_NOW="$1" _agents_forward_sweep 2>"$tmp/sweep.err"; }
export AGENTS_PROBE="$tmp/probe"
quiet() { printf '%s\n' "$*" > "$FAKE/quiet"; }
probed() { cat "$FAKE/probe.log" 2>/dev/null | sort -n | tr '\n' ' '; }
fdir="$AGENTS_RUN_DIR/forward"
# A record says whose it is; an old one without the field is a request's at 47000 and above, unless
# its local port is its remote port (yours takes the same number first).
mkdir -p "$fdir"
printf '5173\tdevbox\tdevbox\t5173\t%s\n' "$NOW" > "$fdir/f.5173"
printf '47000\tdevbox\tdevbox\t3000\t%s\n' "$NOW" > "$fdir/f.47000"
printf '47001\tdevbox\tdevbox\t3001\t%s\tbogus\n' "$NOW" > "$fdir/f.47001"
printf '48080\tdevbox\tdevbox\t48080\t%s\n' "$NOW" > "$fdir/f.48080"
printf '3\n' > "$fdir/f.5173.miss"
[[ "$(_agents_forward_records)" == "47000${T}devbox${T}devbox${T}3000${T}$NOW${T}asked"$'\n'"48080${T}devbox${T}devbox${T}48080${T}$NOW${T}yours"$'\n'"5173${T}devbox${T}devbox${T}5173${T}$NOW${T}yours" ]] || fail "old records: $(_agents_forward_records)"
rm -f "$fdir"/f.*
( agents_forward_open devbox devbox 3000 asked && [[ "$(cut -f6 "$fdir/f.$_AGENTS_FWD_LPORT")" == asked ]] ) || fail "a request's record does not say asked: $(cat "$fdir"/f.*)"
agents_forward close --all >/dev/null
# Three states in ls, and every live forward probed at the same time (four probes of a second each).
for p in 5173 4000 4001 4002; do agents_forward open --no-open devbox "$p" >/dev/null; done
agents_forward open --no-open workbox 5173 >/dev/null   # localhost:5174
quiet 4000; rm -f "$FAKE/up.f.5174.sock" "$FAKE/probe.log"; : > "$FAKE/slow"
SECONDS=0
out="$(agents_forward ls | tr -s ' ')"
[[ $SECONDS -le 2 ]] || fail "ls probed one forward after another (${SECONDS}s)"
rm -f "$FAKE/slow"
[[ "$out" == *"http://localhost:5173 devbox:5173 active 0m"* && "$out" == *"http://localhost:4000 devbox:4000 nothing answers 0m"* && "$out" == *"http://localhost:5174 workbox:5173 dead 0m"* ]] || fail "ls, three states: $out"
[[ "$(probed)" == "4000 4001 4002 5173 " ]] || fail "ls probed a dead forward, or missed one: $(probed)"
# The map's rows: probed for agents map; the menu bar's board probes nothing and shows the watcher's mark.
( _agents_map_rows() { printf 'sys\tx\n'; }
  rm -f "$FAKE/probe.log"
  rows="$(_agents_map_all local)"
  [[ "$rows" == *"local${T}fwd${T}4000${T}devbox${T}4000${T}unanswered${T}0"* && "$rows" == *"local${T}fwd${T}5174${T}workbox${T}5173${T}dead${T}0"* && "$rows" == *"local${T}fwd${T}5173${T}devbox${T}5173${T}active${T}0"* ]] || fail "map rows, three states: $rows"
  list="$(NO_COLOR=1 _agents_map_list local | tr -s ' ')"
  [[ "$list" == *"local${T}fwd${T}4000${T} devbox :4000 http://localhost:4000 0m nothing answers"* && "$list" == *"local${T}fwd${T}5174${T} workbox :5173 http://localhost:5174 0m dead"* ]] || fail "map list, forwards: $list"
  rm -f "$FAKE/probe.log"
  bar="$(_agents_map_bar)"
  [[ ! -e "$FAKE/probe.log" ]] || fail "the menu bar's board probed: $(probed)"
  [[ "$bar" == *"fwd${T}4000${T}devbox${T}4000${T}active"* && "$bar" == *"fwd${T}5174${T}workbox${T}5173${T}dead"* ]] || fail "map bar without a mark: $bar"
  printf '1\t%s\n' "$((NOW - 10))" > "$fdir/f.4000.miss"
  [[ "$(_agents_map_bar)" == *"fwd${T}4000${T}devbox${T}4000${T}unanswered"* ]] || fail "map bar: the watcher's mark not shown: $(_agents_map_bar)"
  # A mark the watcher stopped keeping (older than 150 s, or without a time) says nothing.
  printf '1\t%s\n' "$((NOW - 200))" > "$fdir/f.4000.miss"
  [[ "$(_agents_map_bar)" == *"fwd${T}4000${T}devbox${T}4000${T}active"* ]] || fail "map bar: an old mark still shown: $(_agents_map_bar)"
  printf '1\n' > "$fdir/f.4000.miss"
  [[ "$(_agents_map_bar)" == *"fwd${T}4000${T}devbox${T}4000${T}active"* ]] || fail "map bar: a mark without a time shown: $(_agents_map_bar)"
  rm -f "$fdir/f.4000.miss" ) || exit 1
# A server's row whose forward leads nowhere says so; the board takes the state.
( _agents_map_all() { printf 'devbox\tport\t4000\t91\tnode\t/srv/a\nlocal\tfwd\t47000\tdevbox\t4000\tunanswered\t1\n'; }
  [[ "$(NO_COLOR=1 _agents_map_list)" == *"http://localhost:47000  (forwarded, nothing answers)"* ]] || fail "map: a server whose forward nothing answers: $(NO_COLOR=1 _agents_map_list)"
  [[ "$(_agents_map_bar)" == *"fwd${T}47000${T}devbox${T}4000${T}unanswered"* ]] || fail "map bar: unanswered refused: $(_agents_map_bar)" ) || exit 1
# close --dead: the dead and the unanswered, yours or not; what answers stays.
[[ "$(agents_forward close --dead)" == "closed localhost:4000 (devbox:4000)"$'\n'"closed localhost:5174 (workbox:5173)" ]] || fail "close --dead with three states"
[[ "$(_agents_forward_records | cut -f1 | tr '\n' ' ')" == "4001 4002 5173 " ]] || fail "close --dead closed what answers: $(_agents_forward_records)"
agents_forward close --all >/dev/null
# The watcher's minute (a minute apart: NOW, +60, +120). Requests' forwards: 47000 (goes quiet), 47001
# (quiet, then served again), 47002 (its ssh ends); yours: 4000 (quiet), 4001 (its ssh ends).
for p in 3000 3001 3002; do agents_forward_open devbox devbox "$p" asked || fail "asked forward to $p"; done
for p in 4000 4001; do agents_forward open --no-open devbox "$p" >/dev/null; done
quiet 47000 47001 4000
sweep_at "$NOW"
[[ "$(misses 47000) $(misses 47001) $(misses 4000)" == "1 1 1" && ! -s "$tmp/sweep.err" ]] || fail "sweep 1: one miss is kept and marked: $(ls "$fdir"; cat "$tmp/sweep.err")"
[[ "$(cat "$fdir/f.47000.miss")" == "1${T}$NOW" ]] || fail "sweep 1: the mark: $(cat "$fdir/f.47000.miss")"
# Two looks seconds apart (a watcher that restarts looks at once) are one miss, not two.
quiet 47000 4000
sweep_at "$((NOW + 5))"
[[ -e "$fdir/f.47000" && "$(cat "$fdir/f.47000.miss")" == "1${T}$NOW" && ! -s "$tmp/sweep.err" ]] || fail "a second look 5 s later counted as a miss: $(ls "$fdir"; cat "$fdir/f.47000.miss")"
sweep_at "$((NOW + 60))"
[[ ! -e "$fdir/f.47000" && ! -e "$fdir/f.47000.miss" && ! -e "$FAKE/up.f.47000.sock" ]] || fail "sweep 2: a request's forward that missed twice was kept: $(ls "$fdir")"
[[ "$(cat "$tmp/sweep.err")" == "agents forward: closed localhost:47000 (devbox:3000): nothing answered there twice in a row" ]] || fail "sweep 2: the watcher's line: $(cat "$tmp/sweep.err")"
[[ -e "$fdir/f.4000" && "$(misses 4000)" == 2 ]] || fail "sweep 2: yours was closed, or not marked: $(ls "$fdir")"
[[ -e "$fdir/f.47001" && ! -e "$fdir/f.47001.miss" ]] || fail "sweep 2: a served check did not clear the miss: $(ls "$fdir")"
quiet 47001 4000; rm -f "$FAKE/up.f.47002.sock" "$FAKE/up.f.4001.sock"
sweep_at "$((NOW + 120))"
[[ -e "$fdir/f.47001" && "$(misses 47001)" == 1 ]] || fail "sweep 3: a miss after a served check counted as the second: $(ls "$fdir")"
[[ ! -e "$fdir/f.47002" && -e "$fdir/f.4001" && -e "$fdir/f.4000" && "$(misses 4000)" == 3 ]] || fail "sweep 3: dead ones: $(ls "$fdir")"
[[ "$(cat "$tmp/sweep.err")" == "agents forward: closed localhost:47002 (devbox:3002): its ssh had ended" ]] || fail "sweep 3: the line for a dead one: $(cat "$tmp/sweep.err")"
# ls shows yours with its mark as nothing answers, now; the dead one of yours stays for you to close.
[[ "$(agents_forward ls | tr -s ' ')" == *"devbox:4000 nothing answers"*"devbox:4001 dead"* ]] || fail "ls after the sweeps: $(agents_forward ls)"
agents_forward close --all >/dev/null
[[ -z "$(ls "$fdir")" ]] || fail "close --all left files: $(ls "$fdir")"
# Each acts only on the forward it checked. In the second a probe takes, a click can close a dead
# forward and open a new one on the same local port, or reuse one (yours now): $FAKE/onprobe does
# that from inside the slow probe of another forward, after the dead one was found dead.
: > "$FAKE/slow"
agents_forward_open devbox devbox 3000 asked; agents_forward_open devbox devbox 3001 asked   # 47000 47001
rm -f "$FAKE/up.f.47000.sock" "$FAKE/ssh.log"
onprobe 'printf "47000\tdevbox\tdevbox\t3005\t%s\tasked\n" "$((NOW + 1))" > "$AGENTS_RUN_DIR/forward/f.47000"; : > "$FAKE/up.f.47000.sock"'
sweep_at "$((NOW + 200))"; noprobe
[[ "$(cut -f4 "$fdir/f.47000")" == 3005 && -e "$FAKE/up.f.47000.sock" && ! -s "$tmp/sweep.err" ]] || fail "race: the sweep closed the forward a click had just made on that port: $(cat "$fdir/f.47000" 2>&1; cat "$tmp/sweep.err")"
! grep -q 'f.47000.sock -O exit' "$FAKE/ssh.log" || fail "race: the sweep sent -O exit to the new forward"
agents_forward close --all >/dev/null
# A miss: not written into, nor counted as the second for, a forward made again meanwhile, or made yours.
for p in 3000 3001; do agents_forward_open devbox devbox "$p" asked; done                    # 47000 47001
printf '1\t%s\n' "$NOW" > "$fdir/f.47000.miss"; printf '1\t%s\n' "$NOW" > "$fdir/f.47001.miss"
quiet 47000 47001
onprobe 'rm -f "$AGENTS_RUN_DIR/forward/f.47000.miss" "$AGENTS_RUN_DIR/forward/f.47001.miss"
  printf "47000\tdevbox\tdevbox\t3000\t%s\tasked\n" "$((NOW + 1))" > "$AGENTS_RUN_DIR/forward/f.47000"
  printf "47001\tdevbox\tdevbox\t3001\t%s\tyours\n" "$NOW" > "$AGENTS_RUN_DIR/forward/f.47001"'
sweep_at "$((NOW + 60))"; noprobe
[[ -e "$fdir/f.47000" && -e "$fdir/f.47001" && ! -e "$fdir/f.47000.miss" && ! -e "$fdir/f.47001.miss" && ! -s "$tmp/sweep.err" ]] || fail "race: a miss reached a forward made again or made yours: $(ls "$fdir"; cat "$tmp/sweep.err")"
agents_forward close --all >/dev/null
# The same in a prune and in close --dead: a forward made again meanwhile is not closed.
agents_forward_open devbox devbox 3000 asked; quiet 47000
onprobe 'printf "47000\tdevbox\tdevbox\t3000\t%s\tasked\n" "$((NOW + 1))" > "$AGENTS_RUN_DIR/forward/f.47000"'
[[ -z "$(_agents_forward_prune devbox)" && -e "$fdir/f.47000" ]] || fail "race: a prune closed a forward made again meanwhile"
onprobe 'printf "47000\tdevbox\tdevbox\t3000\t%s\tasked\n" "$((NOW + 2))" > "$AGENTS_RUN_DIR/forward/f.47000"'
[[ -z "$(agents_forward close --dead)" && -e "$fdir/f.47000" ]] || fail "race: close --dead closed a forward made again meanwhile"
noprobe; rm -f "$FAKE/slow"
agents_forward close --all >/dev/null
# No forwards: a wake does nothing at all, not even a probe or an ssh.
rm -f "$FAKE/probe.log" "$FAKE/ssh.log"
_agents_forward_any && fail "forwards found where there are none: $(ls "$fdir")"
_agents_forward_sweep
[[ ! -e "$FAKE/probe.log" && ! -e "$FAKE/ssh.log" ]] || fail "a wake with no forwards did work"
rm -f "$FAKE/quiet"
# The real probe sends nothing and only watches the connection: closed at once is nothing served, a
# connection kept open or a server that speaks first is served, and so is nothing to connect to.
if command -v perl >/dev/null 2>&1; then
    cat > "$tmp/srv.pl" <<'EOF'
use IO::Socket::INET;
my ($mode, $out) = @ARGV;
my $s = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => 0, Listen => 5, ReuseAddr => 1) or die;
open(my $fh, ">", $out) or die; print $fh $s->sockport, "\n"; close $fh;
while (my $c = $s->accept) {
    if ($mode eq "close") { close $c; next }
    print $c "SSH-2.0-x\r\n" if $mode eq "speak";
    my $buf = ""; my $n = sysread($c, $buf, 100);
    open(my $g, ">>", "$out.got") or die; print $g length($buf), "\n"; close $g; close $c;
}
EOF
    srv=""
    for mode in close hold speak; do
        perl "$tmp/srv.pl" "$mode" "$tmp/port.$mode" & srv+=" $!"
    done
    for _ in $(seq 1 50); do [[ -s "$tmp/port.close" && -s "$tmp/port.hold" && -s "$tmp/port.speak" ]] && break; sleep 0.1; done
    _agents_forward_held "$(cat "$tmp/port.close")" && fail "the probe: a connection closed at once was served"
    _agents_forward_held "$(cat "$tmp/port.hold")" || fail "the probe: a connection held open was not served"
    _agents_forward_held "$(cat "$tmp/port.speak")" || fail "the probe: a server that speaks first was not served"
    for _ in $(seq 1 20); do [[ -s "$tmp/port.hold.got" ]] && break; sleep 0.1; done
    [[ "$(cat "$tmp/port.hold.got")" == 0 ]] || fail "the probe sent something: $(cat "$tmp/port.hold.got")"
    # shellcheck disable=SC2086  # a list of pids
    { kill $srv; wait $srv || true; } 2>/dev/null
    srv=""
    _agents_forward_held "$(cat "$tmp/port.close")" || fail "the probe: nothing to connect to was not counted as served"
else
    echo "SKIP: the real probe (no perl for a loopback server)"
fi
unset AGENTS_PROBE
pass "forward states: active, nothing answers and dead in ls and the map (probed at once; never for the menu bar), close --dead, the watcher's two misses"

# --- 6. Ports ------------------------------------------------------------------------------
_agents_listeners() { printf '%s 5173\n%s 9229\n' "$$" "$$"; }
_agents_cwds() { printf '%s\t%s\n' "$$" "$HOME/proj"; }
ps() { printf '%6s /usr/local/bin/node\n' "$$"; }   # as ps -o pid=,comm= prints it
out="$(agents_ports --tsv)"
[[ "$out" == "5173${T}$$${T}"*"${T}$HOME/proj"$'\n'"9229${T}$$${T}"* ]] || fail "ports --tsv: $out"
printf '8000\t77\tpython3\t/srv/app\n9000\tx;y\tev\033]0;PWNED\007il\t/srv/a\thttp://localhost:3000\nbad\t1\tsh\t/\n' > "$FAKE/ports.devbox"
agents_forward open --no-open devbox 8000 >/dev/null
out="$(agents_ports)"
[[ "$out" == *"MACHINE"*"PORT"*"OPEN AT"* ]] || fail "ports header: $out"
[[ "$out" == *"local     5173  node"*"http://localhost:5173"*"~/proj"* ]] || fail "local row: $out"
[[ "$out" == *"devbox    8000  python3"*"http://localhost:8000"*"/srv/app"* ]] || fail "remote row with its forward: $out"
[[ "$out" == *"workbox      -  no answer (ssh workbox)"* ]] || fail "a machine that did not answer: $out"
# What another machine says about itself is text: no escape reaches the
# terminal, and a column it adds does not become where the port opens.
[[ "$out" != *$'\033'* && "$out" != *$'\007'* && "$out" == *"devbox    9000  ev]0;PWNEDil"* ]] || fail "control characters from a machine's row: $(printf '%s' "$out" | cat -v)"
[[ "$(printf '%s\n' "$out" | grep ' 9000 ')" != *"http://"* && "$out" != *bad* ]] || fail "a machine's row faked its OPEN AT column: $out"
( AGENTS_REMOTE_HOSTS="local .."; [[ "$(_agents_machines | cut -f1 | tr '\n' ' ')" == "m-local " ]] ) || fail "a machine could be labelled local, or be the host .."
l=""; _agents_label l ".."; [[ "$l" == "m-.." ]] || fail "a label could be the directory .."
! agents_ports devbox | grep -q '^local ' || fail "ports MACHINE listed this machine"
# A port a forward holds here is not one of this machine's servers.
_agents_listeners() { printf '%s 5173\n%s 8000\n' "$$" "$$"; }
[[ "$(agents_ports --tsv)" != *8000* ]] || fail "a forward listed as a local server"
reset; agents_ports --go devbox 8000 >/dev/null; agents_ports --go local 5173 >/dev/null
[[ "$(opened)" == "http://localhost:8000"$'\n'"http://localhost:5173" ]] || fail "ports --go: $(opened)"
agents_forward close --all >/dev/null
pass "ports: this machine and the others, each with where it opens; --go forwards and opens"

# --- 7. Files ------------------------------------------------------------------------------
reset; printf 'png-bytes' > "$tmp/shot 1.png"
out="$(agents_push -m devbox "$tmp/shot 1.png" 2>/dev/null)" || fail "push failed"
[[ "$out" == "/srv/u/.cache/tuidev/drop/shot_1.png" && "$(cat "$FAKE/pushed.shot_1.png")" == "png-bytes" ]] || fail "push: $out"
ssh_has_mux "$(cat "$FAKE/ssh.log")" || fail "agents push did not use _agents_ssh_mux: $(cat "$FAKE/ssh.log")"
agents_push -m devbox "$tmp/absent" >/dev/null 2>&1 && fail "pushed a missing file"
agents_push "$tmp/shot 1.png" >/dev/null 2>&1 && fail "pushed without knowing which machine"
reset; printf 'hello\n' > "$FAKE/file.devbox"
out="$(agents_remote_open devbox /srv/app/report.html)" || fail "open failed"
[[ "$out" == "$AGENTS_DATA_DIR/remote/devbox/report.html" && "$(opened)" == "$out" ]] || fail "open: $out / $(opened)"
ssh_has_mux "$(cat "$FAKE/ssh.log")" || fail "agents open did not use _agents_ssh_mux: $(cat "$FAKE/ssh.log")"
reset; out="$(agents_remote_open devbox /srv/app/tool.sh 2>&1)"
[[ -z "$(opened)" && "$out" == *"fetched, not opened"* ]] || fail "a script was opened: $out"
out="$(agents_push -m devbox "$tmp/"'$(id) -rf;.png' 2>/dev/null)" || true
: > "$tmp/"'$(id) -rf;.png'; out="$(agents_push -m devbox "$tmp/"'$(id) -rf;.png' 2>/dev/null)"
[[ "$out" == "/srv/u/.cache/tuidev/drop/__id__-rf_.png" ]] || fail "a hostile file name reached the far shell: $out"
for bad in 'relative.md' '/a/$(id).md' "/a/b'c.md" '/a/dir/'; do
    agents_remote_open devbox "$bad" >/dev/null 2>&1 && fail "fetched the path '$bad'"
done
( _AGENTS_OPEN_MAX=3; agents_remote_open devbox /srv/big.txt >/dev/null 2>&1 ) && fail "fetched past the size cap"
[[ ! -e "$AGENTS_DATA_DIR/remote/devbox/big.txt" && ! -e "$AGENTS_DATA_DIR/remote/devbox/big.txt.part" ]] || fail "an oversized file was kept"
pass "push and open: plain names in the drop folder; only a viewer's formats open, under the size cap"

# --- 8. The map ------------------------------------------------------------------------------
# The marks of kinds of sessions are tested below; the rows here are read without them.
export AGENTS_GLYPHS=off
_agents_map_rows() {
    printf 'sys\tcpu 12%% · memory 60%% free · 1 session · 1 left behind\n'
    printf 'proc\t500@Mon_1\tclaude         500    3.0   1.0G   1h00m  app                    working · claude\n'
    printf 'proc\t501@Mon_1\t  mcp          501    0.0    30M   1h00m  chrome-devtools        npm exec chrome-devtools-mcp\n'
    printf 'proc\t502@Mon_1\t  tool         502    1.0    20M      2m  main                   npm run dev\n'
    printf 'port\t5173\t%s\tnode\t%s/proj\n' "$$" "$HOME"
}
{ printf 'sys\tcpu 40%% · memory 20%% free · 2 sessions · 0 left behind\n'
  printf 'proc\t77@Tue_2\tcodex           77   90.0   2.0G   3h00m  api                    tests\n'
  printf 'proc\t78;reboot\tstale           78    0.0     1M     1m  x                      evil\n'
  printf 'proc\t79@Tue_3\tstale           79    0.0     1M     1m  x                      es\033]0;T\007c\n'
  printf 'port\t8000\t91\tpython3\t/srv/app\n'
  printf 'fwd\t31337\tdevbox\t8000\tactive\t1\n'
  printf 'fwd\t1234\033]0;T\007\tfake\t1\tactive\t1\n'
  printf 'file\t/srv/app/report.html\tapi\n'
  printf 'file\t/srv/app/$(id).html\tapi\n'
  printf 'port\t80;id\t91\tsh\t/srv\n'; } > "$FAKE/map.devbox"
printf 'sys\tneeds tuidev there (./install.sh --pack monitoring)\n' > "$FAKE/map.workbox"
agents_forward open --no-open devbox 8000 >/dev/null
# (Runs of spaces squeezed: the columns' widths are not what is tested.)
list="$(NO_COLOR=1 agents_map --list | tr -s ' ')"
# Grouped by what you would do: previews and dev servers first, then what was
# left behind, the sessions (one line each), and the machines.
order="$(NO_COLOR=1 agents_map --list | cut -f4 | grep -E '^[A-Z]{4}' | sed 's/  .*//' | tr '\n' '|')"
[[ "$order" == "PREVIEWS AND DEV SERVERS|FILES SESSIONS JUST WROTE|LEFT BEHIND|SESSIONS|MACHINES|" ]] || fail "map: the groups: $order"
# A file a session wrote: enter fetches it from its machine and opens it here; a path of another shape is no row.
[[ "$list" == *"devbox${T}file${T}/srv/app/report.html${T} devbox report.html"*"api"* && "$list" != *'$(id)'* ]] || fail "map: the files group: $list"
reset; printf '<h1>report</h1>\n' > "$FAKE/file.devbox"
agents_map --act go devbox file /srv/app/report.html || fail "map: enter on a remote file failed"
[[ "$(opened)" == "$AGENTS_DATA_DIR/remote/devbox/report.html" ]] || fail "map: a remote file was not fetched and opened: $(opened)"
for bad in '/srv/app/run.command' '/srv/$(id).html' 'relative.md'; do
    agents_map --act go devbox file "$bad" >/dev/null 2>&1 && fail "map: opened the file '$bad'"
done
[[ "$list" == *"local${T}port${T}5173:$$${T} local :5173 node proj"*"http://localhost:5173"* ]] || fail "map: a local server row: $list"
# A remote server with a forward already here says where it opens; one session's command says whose it is.
[[ "$list" == *"devbox${T}port${T}8000:91${T} devbox :8000 python3 app"*"http://localhost:8000 (forwarded)"* ]] || fail "map: a remote server with its forward: $list"
[[ "$list" == *"local${T}proc${T}500@Mon_1${T} local claude app working"*"1.0G 1h00m 1 mcp · 1 command"* ]] || fail "map: a session row: $list"
[[ "$list" == *"devbox${T}proc${T}77@Tue_2${T} devbox codex api"* ]] || fail "map: another machine's session: $list"
[[ "$list" == *"devbox${T}proc${T}79@Tue_3${T} devbox stale x"* ]] || fail "map: what was left behind: $list"
[[ "$list" != *"501@Mon_1"* ]] || fail "map: a session's helpers are listed without --all"
[[ "$(NO_COLOR=1 agents_map --list --all | tr -s ' ')" == *"local${T}proc${T}501@Mon_1${T} "*"mcp chrome-devtools"* ]] || fail "map --all: no helpers: $(NO_COLOR=1 agents_map --list --all)"
[[ "$list" == *"local${T}head${T}-${T} local cpu 12% · memory 60% free · 1 session · 1 left behind"* ]] || fail "map: this machine's line: $list"
[[ "$list" == *"workbox${T}head${T}-${T} workbox needs tuidev there"* ]] || fail "map: a machine without it: $list"
[[ "$list" != *FORWARDS* ]] || fail "map: a forward shown on its server's row is listed again"
# A forward is this machine's to report: one another machine sends changes nothing here.
[[ "$list" != *31337* && "$list" != *fake* ]] || fail "map: another machine's fwd row was taken: $list"
# The menu bar's copy of the board: the same rows under the same checks, written
# only when asked (the menu opening), and not again while it is fresh.
bar="$(_agents_map_bar)"
[[ "$bar" == *"mach${T}local${T}cpu 12% · memory 60% free"* && "$bar" == *"mach${T}workbox${T}needs tuidev there"* ]] || fail "map bar: the machines: $bar"
[[ "$bar" == *"port${T}local${T}5173${T}node${T}proj${T}-${T}-"* && "$bar" == *"port${T}devbox${T}8000${T}python3${T}app${T}8000${T}-"* ]] || fail "map bar: the servers: $bar"
[[ "$bar" == *"left${T}devbox${T}1"* && "$bar" == *"fwd${T}8000${T}devbox${T}8000${T}active"* ]] || fail "map bar: leftovers and forwards: $bar"
[[ "$bar" != *31337* && "$bar" != *reboot* && "$bar" != *"80;id"* && "$bar" != *$'\033'* && "$bar" != *$'\007'* ]] || fail "map bar: a hostile row got through: $(printf '%s' "$bar" | cat -v)"
[[ -z "$(_agents_map_tsv)" ]] || fail "map tsv: rows before anything was loaded"
AGENTS_NOW=1000 agents_map --cache
[[ "$(sed -n 1p "$AGENTS_RUN_DIR/map.tsv")" == "at${T}1000" && ! -e "$AGENTS_RUN_DIR/map.lock" ]] || fail "map --cache: $(cat "$AGENTS_RUN_DIR/map.tsv" 2>&1)"
AGENTS_NOW=1010 agents_map --cache
[[ "$(sed -n 1p "$AGENTS_RUN_DIR/map.tsv")" == "at${T}1000" ]] || fail "map --cache: loaded again while fresh"
AGENTS_NOW=1030 agents_map --cache
[[ "$(_agents_map_tsv | sed -n 1p)" == "map${T}at${T}1030" && "$(_agents_map_tsv)" == *"map${T}port${T}devbox${T}8000${T}"* ]] || fail "map tsv: $(_agents_map_tsv)"
mkdir "$AGENTS_RUN_DIR/map.lock"; printf '%s %s\n' "$$" "$(_agents_start "$$" 2>/dev/null || echo -)" > "$AGENTS_RUN_DIR/map.lock/holder"
AGENTS_NOW=2000 agents_map --cache
[[ "$(sed -n 1p "$AGENTS_RUN_DIR/map.tsv")" == "at${T}1030" ]] || fail "map --cache: wrote while another run held the lock"
rm -rf "$AGENTS_RUN_DIR/map.lock"
agents_forward open --no-open devbox 9999 >/dev/null
[[ "$(NO_COLOR=1 agents_map --list | tr -s ' ')" == *"FORWARDS"*"local${T}fwd${T}9999${T} devbox :9999 http://localhost:9999"* ]] || fail "map: a forward to no listed server: $(NO_COLOR=1 agents_map --list)"
agents_forward close 9999 >/dev/null
[[ "$(unset NO_COLOR; agents_map --list)" == *$'\033[1m'"PREVIEWS"* ]] || fail "map: no bold group titles with colors on"
# What another machine sends is text: an id of another shape is no row, and no escape gets through.
[[ "$list" != *reboot* && "$list" != *"80;id"* && "$list" != *$'\033'* && "$list" != *$'\007'* ]] || fail "map: a hostile row got through: $(printf '%s' "$list" | cat -v)"
[[ "$(agents_map | head -1)" == "PREVIEWS AND DEV SERVERS"* ]] || fail "map without a terminal is not the plain list"
# The keys: each acts on the row's own machine, and only on an id of the right shape.
reset; rm -f "$FAKE/remote.log"
agents_map --act stop devbox proc 77@Tue_2 >/dev/null; agents_map --act sweep devbox head - >/dev/null
# Stopping a server on another machine closes its forward here at once, yours too, and says so; then
# that machine's requested forwards that nothing answers go too (the process may have held them).
# Matched by the machine's label alone: another machine whose ssh target is spelled "devbox", and
# another machine's same port, keep theirs.
printf '18001\tother\tdevbox\t8000\t%s\tyours\n' "$NOW" > "$AGENTS_RUN_DIR/forward/f.18001"; : > "$FAKE/up.f.18001.sock"
agents_forward open --no-open workbox 8000 >/dev/null                                       # 8001
agents_forward_open devbox devbox 3000 asked; agents_forward_open devbox devbox 3001 asked   # 47000 47001
out="$(AGENTS_PROBE="$tmp/probe"; printf '47000\n' > "$FAKE/quiet"; agents_map --act stop devbox port 8000:91)"
rm -f "$FAKE/quiet"
[[ "$out" == "closed localhost:8000 (devbox:8000)"$'\n'"closed localhost:47000 (devbox:3000)" && ! -e "$AGENTS_RUN_DIR/forward/f.8000" ]] || fail "map: stopping a server: $out"
[[ "$(_agents_forward_records | cut -f1 | tr '\n' ' ')" == "18001 47001 8001 " ]] || fail "map: stopping a server closed another machine's forward: $(_agents_forward_records)"
agents_forward close --all >/dev/null
[[ "$(sed 's/"$HOME\/.local\/bin\/agents" //' "$FAKE/remote.log")" == "devbox|kill 77@Tue_2"$'\n'"devbox|reap"$'\n'"devbox|kill 91" ]] || fail "map: stop and sweep on another machine: $(cat "$FAKE/remote.log")"
[[ "$(grep -c -- ' -t ' "$FAKE/ssh.log")" -eq 3 ]] || fail "map: a stop elsewhere had no terminal for its question"
for bad in '77;reboot' '$(id)' '77@a b' ''; do
    agents_map --act stop devbox proc "$bad" >/dev/null 2>&1 && fail "map: acted on the id '$bad'"
done
agents_map --act stop devbox port '8000:-' >/dev/null 2>&1 && fail "map: stopped a server without knowing its process"
[[ "$(wc -l < "$FAKE/remote.log" | tr -d ' ')" -eq 3 ]] || fail "map: refused ids reached a machine: $(cat "$FAKE/remote.log")"
# After a sweep or a stopped process there, that machine's requested forwards that nothing answers
# close; yours and those that answer stay, and so does every other machine's.
( AGENTS_PROBE="$tmp/probe"; rm -f "$FAKE/remote.log"
  for p in 3000 3001; do agents_forward_open devbox devbox "$p" asked; done          # 47000 47001
  agents_forward_open workbox workbox 3000 asked                                       # 47002
  agents_forward open --no-open devbox 4000 >/dev/null
  printf '47000 47002 4000\n' > "$FAKE/quiet"
  out="$(agents_map --act sweep devbox head -)"
  [[ "$out" == "closed localhost:47000 (devbox:3000)" ]] || fail "map: after a sweep: $out"
  [[ -e "$AGENTS_RUN_DIR/forward/f.47001" && -e "$AGENTS_RUN_DIR/forward/f.47002" && -e "$AGENTS_RUN_DIR/forward/f.4000" ]] || fail "map: after a sweep, closed too much: $(ls "$AGENTS_RUN_DIR/forward")"
  printf '47001\n' > "$FAKE/quiet"
  [[ "$(agents_map --act stop devbox proc 77@Tue_2)" == "closed localhost:47001 (devbox:3001)" ]] || fail "map: after a stopped process"
  # A stop or sweep that was cancelled, or failed, there: every forward stays.
  agents_forward_open devbox devbox 3000 asked; agents_forward open --no-open devbox 8000 >/dev/null
  printf '47000 8000\n' > "$FAKE/quiet"; : > "$FAKE/cancel"
  agents_map --act stop devbox port 8000:91 > "$tmp/cancel.out" 2>&1 && fail "map: a cancelled stop succeeded"
  agents_map --act stop devbox proc 77@Tue_2 >> "$tmp/cancel.out" 2>&1 && fail "map: a cancelled kill succeeded"
  agents_map --act sweep devbox head - >> "$tmp/cancel.out" 2>&1 && fail "map: a cancelled sweep succeeded"
  rm -f "$FAKE/cancel"
  [[ "$(_agents_forward_records | cut -f1 | tr '\n' ' ')" == "4000 47000 47002 8000 " && "$(cat "$tmp/cancel.out")" != *closed* ]] || fail "map: a cancelled stop or sweep closed forwards: $(cat "$tmp/cancel.out"; _agents_forward_records)"
  rm -f "$FAKE/quiet"; agents_forward close --all >/dev/null ) || exit 1
agents_forward open --no-open devbox 8000 >/dev/null
reset; agents_map --act go devbox port 8000:91 >/dev/null; agents_map --act go local fwd 8000 >/dev/null
[[ "$(opened)" == "http://localhost:8000"$'\n'"http://localhost:8000" ]] || fail "map: enter on a server and a forward: $(opened)"
[[ "$(agents_map --act stop local fwd 8000)" == "closed localhost:8000 (devbox:8000)" ]] || fail "map: ctrl-k on a forward"
[[ -z "$(agents_map --preview - head -)" && "$(agents_map --preview devbox head -)" == *"sweep"* && "$(agents_map --preview devbox port 8000:91)" == *"forward it here"* ]] || fail "map: preview text"
# One copy of the checks: the list and the menu bar's board take a row, or
# refuse it, the same way (awk/lib_maprows.awk). Every row here is from devbox.
(
    big=""; i=0; while [[ $i -lt 49 ]]; do big+="a"; i=$((i + 1)); done
    ok48="${big%a}"
    # id<TAB>what: the stale rows' ids; each valid one is a row of LEFT BEHIND and counts in the bar's "left".
    {
        printf 'sys\tcpu 1%% \342\200\256evil\342\200\250 \342\201\247x\342\201\251 \302\233[31m ok\n'
        for id in 11@a 22@Mon_1:2 33 "44@$ok48"; do printf 'proc\t%s\tstale          1    0.0     1M     1m  x                      ok\n' "$id"; done
        for id in 12345678901 "55@$big" 66@ '66@a b' '77;x' '@88' 'ab' '99@a/b' "5$(printf '\033')"; do printf 'proc\t%s\tstale          1    0.0     1M     1m  x                      bad\n' "$id"; done
        # A row whose text starts with a control character is no stale row of its own in either.
        printf 'proc\t111@z\t\001  stale        1    0.0     1M     1m  x                      child\n'
        for p in 3000 4000; do printf 'port\t%s\t12\tnode\t/srv/p%s\n' "$p" "$p"; done
        for p in 123456 99x; do printf 'port\t%s\t12\tnode\t/srv/bad\n' "$p"; done
        printf 'port\t5000\t12345678901\tnode\t/srv/p5000\n'
        # A forward from this machine (local) needs every field; devbox's own are no rows.
        printf 'fwd\t31337\tdevbox\t8000\tactive\t1\n'
    } | awk '{ print "devbox\t" $0 }' > "$tmp/hostile.rows"
    {
        printf 'local\tfwd\t41000\tdevbox\t8000\tactive\t5\n'
        printf 'local\tfwd\t41001\tdevbox\t8001\tdead\n'
        printf 'local\tfwd\t41002\tdevbox\t8002\tactive\tx\n'
        printf 'local\tfwd\t41003\tdev box\t8003\tactive\t5\n'
        printf 'local\tfwd\t41004\tdevbox\t8004\tsideways\t5\n'
        printf 'local\tfwd\t410050\tdevbox\t8005\tactive\t5\n'
        printf 'local\tfwd\t41006\tdevbox\t8006\tactive\t1234567890\n'
    } >> "$tmp/hostile.rows"
    _agents_map_all() { cat "$tmp/hostile.rows"; }
    h_list="$(NO_COLOR=1 _agents_map_list | LC_ALL=C tr -d '\r')"
    h_bar="$(_agents_map_bar)"
    # procs: the same ids in both (the bar counts what the list shows under LEFT BEHIND)
    got="$(printf '%s\n' "$h_list" | awk -F '\t' '$2 == "proc" { print $3 }' | tr '\n' ' ')"
    [[ "$got" == "11@a 22@Mon_1:2 33 44@$ok48 " ]] || fail "map: ids the list took: $got"
    [[ "$h_bar" == *"left${T}devbox${T}4"$'\n'* || "$h_bar" == *"left${T}devbox${T}4" ]] || fail "map bar: not the same four stale rows: $h_bar"
    # ports: 3000 and 4000 (and 5000 with no process id); neither takes 123456 or 99x
    lp="$(printf '%s\n' "$h_list" | awk -F '\t' '$2 == "port" { sub(/:.*/, "", $3); print $3 }' | tr '\n' ' ')"
    bp="$(printf '%s\n' "$h_bar" | awk -F '\t' '$1 == "port" { print $3 }' | tr '\n' ' ')"
    [[ "$lp" == "3000 4000 5000 " && "$bp" == "$lp" ]] || fail "map: ports differ: list '$lp', bar '$bp'"
    [[ "$h_list" == *"5000:-"* ]] || fail "map: a process id of the wrong shape was kept: $h_list"
    # forwards: only local's own, with every field of its shape: 41000 alone
    lf="$(printf '%s\n' "$h_list" | awk -F '\t' '$2 == "fwd" { print $3 }' | tr '\n' ' ')"
    bf="$(printf '%s\n' "$h_bar" | awk -F '\t' '$1 == "fwd" { print $2 }' | tr '\n' ' ')"
    [[ "$lf" == "41000 " && "$bf" == "$lf" ]] || fail "map: forwards differ: list '$lf', bar '$bf'"
    [[ "$h_list" != *31337* && "$h_bar" != *31337* ]] || fail "map: a forward devbox sent was taken"
    # text: no control character, no C1, no bidi or line separator, in either
    for out in "$h_list" "$h_bar"; do
        [[ "$(printf '%s' "$out" | LC_ALL=C grep -c $'\342\200[\250-\256]\\|\342\201[\246-\251]\\|\302[\200-\237]\\|[\001-\010\013-\037\177]')" -eq 0 ]] \
            || fail "map: a control or bidi character got through: $(printf '%s' "$out" | cat -v)"
    done
    [[ "$(printf '%s\n' "$h_list" | tr -s ' ')" == *"cpu 1% evil x [31m ok"* ]] || fail "map: the machine's line: $h_list"
    [[ "$(printf '%s\n' "$h_bar" | tr -s ' ')" == *"mach${T}devbox${T}cpu 1% evil x [31m ok"* ]] || fail "map bar: the machine's line: $h_bar"
)
unset AGENTS_GLYPHS
# Marks: the table's own, one display column each, in front of the session's kind and of "by KIND" on a
# server it owns; the columns stay where they are (a mark is several bytes: padded by display width).
dwidth() { printf '%s' "$1" | LC_ALL=C tr -d '\200-\277' | wc -c | tr -d ' '; }
g_rows() { printf '%s\n' "$1" | cut -f4; }
glist="$(unset AGENTS_GLYPHS; NO_COLOR=1 agents_map --list)"
[[ "$(g_rows "$glist" | tr -s ' ')" == *"local ✳ claude app"* ]] || fail "map: no mark on the claude session: $(g_rows "$glist")"
[[ "$(g_rows "$glist" | tr -s ' ')" == *"devbox ⬡ codex api"* ]] || fail "map: marks: $(g_rows "$glist")"
# Aligned: the project column starts at the same display column in the header and in every session row,
# with a mark, with an empty one, and with the marks off.
for g in "" "agent=" "claude=C codex=" "off"; do
    gl2="$(AGENTS_GLYPHS="$g" NO_COLOR=1 agents_map --list | cut -f4)"
    want=""
    while IFS= read -r line; do
        case "$line" in
            *MACHINE*AGENT*PROJECT*) pre="${line%%PROJECT*}" ;;
            *claude*" app "*working*) pre="${line%% app *} " ;;
            *codex*" api "*) pre="${line%% api *} " ;;
            *) continue ;;
        esac
        w="$(dwidth "$pre")"
        [[ -n "$want" ]] || want="$w"
        [[ "$w" == "$want" ]] || fail "map: the project column moved ($w, not $want) with AGENTS_GLYPHS='$g': $line"
    done <<<"$gl2"
    [[ -n "$want" ]] || fail "map: no session rows with AGENTS_GLYPHS='$g'"
done
# A mark of your own; the kind of the row is only a key into the table.
[[ "$(AGENTS_GLYPHS="claude=C" NO_COLOR=1 agents_map --list | cut -f4 | tr -s ' ')" == *"local C claude app"* ]] || fail "map: AGENTS_GLYPHS=claude=C"
off="$(AGENTS_GLYPHS=off NO_COLOR=1 agents_map --list | cut -f4)"
[[ "$off" != *✳* && "$off" != *⬡* && "$(printf '%s\n' "$off" | tr -s ' ')" == *"local claude app"* ]] || fail "map: marks off is not today's list: $off"
(
    # A server a session started says whose it is, with that session's mark.
    _agents_map_all() {
        printf 'local\tproc\t500@a\tclaude         500    3.0   1.0G   1h00m  app                    working · claude\n'
        printf 'local\tproc\t502@a\t  tool         502    1.0    20M      2m  main                   npm run dev\n'
        printf 'local\tport\t5173\t502\tnode\t/srv/proj\n'
    }
    [[ "$(NO_COLOR=1 _agents_map_list | cut -f4 | tr -s ' ')" == *"· by ✳ claude app"* ]] || fail "map: the mark on a server's owner"
    [[ "$(AGENTS_GLYPHS=off NO_COLOR=1 _agents_map_list | cut -f4 | tr -s ' ')" == *"· by claude app"* ]] || fail "map: a server's owner without marks"
)
(
    # A kind the table does not name takes the "agent" mark; one that tries to be more than a key stays a word.
    _agents_map_all() {
        printf 'devbox\tproc\t7@a\tmystery         7    0.0     1M     1m  proj                   working · x\n'
        printf 'devbox\tproc\t8@a\t$(id)           8    0.0     1M     1m  proj2                  working · x\n'
    }
    [[ "$(NO_COLOR=1 _agents_map_list | cut -f4 | tr -s ' ')" == *"devbox ◆ mystery proj"* ]] || fail "map: the mark of a kind the table lacks"
    [[ "$(AGENTS_GLYPHS=off NO_COLOR=1 _agents_map_list | cut -f4 | tr -s ' ')" == *"devbox mystery proj"* ]] || fail "map: no mark, a kind the table lacks"
    [[ "$(AGENTS_GLYPHS='mystery=$(id)' NO_COLOR=1 _agents_map_list | cut -f4)" != *"uid="* ]] || fail "map: the table's text was run"
)
# A long path, a recognisable end first: a binary in a temp directory shows its name, then where it is; a file its
# name, its session, and a path cut in the middle.
(
    _agents_map_all() {
        printf 'local\tproc\t9@a\tstale           9    0.0     1M     1m  x                      /var/folders/vr/abcdef123/T/go-build3158750540/b001/web.test ··\n'
        printf 'local\tproc\t10@a\tstale          10    0.0     1M     1m  x                      /usr/bin/short -v\n'
        printf 'local\tfile\t/srv/some/deeply/nested/project/directory/with/many/levels/reports/final-report.html\tapi\n'
    }
    t="$(NO_COLOR=1 _agents_map_list | cut -f4)"
    [[ "$t" == *"  web.test  /var/folders/"*"/b001/ ··"* && "$t" != *"/var/folders/vr/abcdef123/T/go-build3158750540/b001/web.test"* ]] || fail "map: the temp binary: $t"
    [[ "$t" == *"/usr/bin/short -v"* ]] || fail "map: a short path was changed: $t"
    line="$(printf '%s\n' "$t" | grep 'final-report.html .*api ')" || fail "map: the file row: $t"
    last="${line##* }"
    [[ "$last" == /srv/*…*/reports/final-report.html && "$(dwidth "$last")" -eq 50 ]] || fail "map: the file path is not cut in the middle: $line"
)
unset AGENTS_GLYPHS
# This machine's own rows: a session, and of the listeners only the dev server
# (not the session's own port, not an app's).
# shellcheck source=../../lib/agents/map.sh disable=SC1091
. "$REPO_DIR/lib/agents/map.sh"
agents_collect() { printf 'agent\t900\tclaude\t3600\t3.0\t-\t1048576\t-\tMon_1\t-\t-\tworking\t-\tclaude\tapp\t-\n'; }
agents_system() { printf '1.0\t8\t60\tnormal\t-\t-\n'; }
_agents_cpu_pct() { echo 12; }
_agents_listeners() { printf '900 5000\n%s 5173\n4242 7000\n' "$$"; }
_agents_cwds() { printf '900\t%s/app\n%s\t%s/proj\n4242\t%s/x\n' "$HOME" "$$" "$HOME" "$HOME"; }
ps() { printf '  900 /usr/local/bin/claude\n%6s /usr/local/bin/node\n 4242 /Applications/Thing.app/Contents/MacOS/Thing\n' "$$"; }
# Files this machine's sessions wrote: from the transcript's Write and Edit calls.
if command -v jq >/dev/null 2>&1; then
    mkdir -p "$tmp/w"; printf '# plan\n' > "$tmp/w/plan.md"; printf 'x\n' > "$tmp/w/build.sh"
    { echo '{"type":"user"}'
      printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"%s"}}]}}\n' "$tmp/w/plan.md" "$tmp/w/build.sh" "$tmp/w/gone.md" "$tmp/w/plan.md"
    } > "$tmp/tx.jsonl"
    _agents_session_of() { printf 'session\tabc\ntranscript\t%s\n' "$tmp/tx.jsonl"; }
    [[ "$(agents_collect | _agents_map_files)" == "file${T}$tmp/w/plan.md${T}app" ]] || fail "map files: $(agents_collect | _agents_map_files)"
fi
rows="$(_agents_map_rows)"
[[ "$(printf '%s\n' "$rows" | sed -n 1p)" == "sys${T}cpu 12% · memory 60% free · 1 session · 0 left behind" ]] || fail "map rows: the machine's line: $rows"
[[ "$rows" == *"proc${T}900@Mon_1${T}claude"* ]] || fail "map rows: the session: $rows"
[[ "$(printf '%s\n' "$rows" | grep -c '^port')" -eq 1 && "$rows" == *"port${T}5173${T}$$${T}node${T}$HOME/proj"* ]] || fail "map rows: only the dev server is a server: $rows"
pass "map: every machine's sessions, leftovers and servers in one list; stop and sweep run on the row's machine, on checked ids only"

# What a test run listens on is no preview: a Go test binary (its httptest
# server), a cargo test binary, a worker of node's test runner, and a helper
# server a test binary starts. What stays: a server `go run` built into a
# go-build temp directory, one a session's tool shell started seconds ago on
# a port the system picked, and one under a session that a test started (a
# session's tree is its own).
prec() { printf '%s %s 501 me 0.0 1000 0:00.01 00:05 Mon Oct 12 08:00:00 2026 %s\n' "$1" "$2" "$3"; }
agents_snapshot() {
    prec 900 1 "claude"
    prec 5000 900 "/bin/zsh -c go test -race ./..."
    prec 5001 5000 "go test -race ./..."
    prec 5002 5001 "/var/folders/xx/T/go-build381/b901/api.test -test.testlogfile=/var/folders/xx/T/go-build381/b901/testlog.txt -test.paniconexit0 -test.timeout=20m0s"
    prec 5003 5002 "$HOME/api/bin/stub-upstream --port 0"
    prec 5004 1 "$HOME/shop/target/debug/deps/shop-754cc3c5d872f4af"
    prec 5005 1 "node --test"
    prec 5006 5005 "/usr/local/bin/node --test-timeout=0 $HOME/web/a.test.js"
    prec 5007 900 "go run ./cmd/server"
    prec 5008 5007 "/var/folders/xx/T/go-build382/b001/exe/server"
    prec 5009 900 "/bin/zsh -c python3 -m http.server 0"
    prec 5010 5009 "python3 -m http.server 0"
    prec 5011 5002 "claude -p check"
    prec 5012 5011 "node $HOME/e2e/node_modules/.bin/vite"
}
_agents_listeners() { printf '900 5000\n%s 5173\n4242 7000\n5002 57674\n5003 57675\n5004 57676\n5006 57677\n5008 8080\n5010 57678\n5012 5174\n' "$$"; }
_agents_cwds() {
    printf '900\t%s/app\n%s\t%s/proj\n4242\t%s/x\n' "$HOME" "$$" "$HOME" "$HOME"
    printf '5002\t%s/api\n5003\t%s/api\n5004\t%s/shop\n5006\t%s/web\n5008\t%s/api\n5010\t%s/site\n5012\t%s/e2e\n' "$HOME" "$HOME" "$HOME" "$HOME" "$HOME" "$HOME" "$HOME"
}
ps() {
    printf '  900 /usr/local/bin/claude\n%6s /usr/local/bin/node\n 4242 /Applications/Thing.app/Contents/MacOS/Thing\n' "$$"
    printf ' 5002 /var/folders/xx/T/go-build381/b901/api.test\n 5003 %s/api/bin/stub-upstream\n 5004 %s/shop/target/debug/deps/shop-754cc3c5d872f4af\n' "$HOME" "$HOME"
    printf ' 5006 /usr/local/bin/node\n 5008 /var/folders/xx/T/go-build382/b001/exe/server\n 5010 /usr/local/bin/python3\n 5012 /usr/local/bin/node\n'
}
rows="$(_agents_map_rows)"
got="$(printf '%s\n' "$rows" | awk -F '\t' '$1 == "port" { printf "%s:%s ", $2, $4 }')"
[[ "$got" == "5173:node 5174:node 8080:server 57678:python3 " ]] || fail "map rows: a test run's listener is a preview, or a real server is not: $got"
# `agents ports` is what listens, not what to look at: the tests' ports stay there.
[[ "$(agents_ports --tsv | grep -cE 'api[.]test|shop-754cc3c5d872f4af')" -eq 2 ]] || fail "agents ports dropped a test's listener: $(agents_ports --tsv)"
# The list and the menu bar's board read those rows: neither names the test.
t="$(_agents_map_list local)"
[[ "$t" == *":8080 "*"server"* && "$t" != *"api.test"* && "$t" != *":57674"* ]] || fail "map list: the test binary is a preview: $t"
b="$(_agents_map_bar)"
[[ "$b" == *"port${T}local${T}8080${T}server${T}api"* && "$b" != *"api.test"* && "$b" != *57674* ]] || fail "menu bar board: the test binary is a dev server: $b"
# A process table that can't be read hides nothing.
( agents_snapshot() { :; }
  [[ "$(_agents_map_rows | grep -c '^port')" -eq 8 ]] ) || fail "map rows: no process table, and a listener was dropped"
pass "map: a test run's listeners (go test, cargo test, node --test, what a test starts) are not previews; a go run server and a seconds-old one are"

# --- 8b. A host Rex knows is a machine -----------------------------------------------------------
# Rex's hosts (`rex hosts --json`) join the machine list: one already there
# under another name (ssh resolves both to the same user, host and port) or
# under the same label gains the label Rex has for it, the rest are machines
# of their own, by their ssh:// address. Never: a host without one, a label
# or an address that could be an option, this machine itself.
if command -v jq >/dev/null 2>&1; then
    cat > "$tmp/rex-hosts.json" <<'EOF'
{"home":{"label":"","this_machine":true,"reached":true},"warnings":[],"hosts":[
 {"host":{"label":"me@devbox.example","endpoints":["ssh://me@devbox.example"],"id":"host:1"},"from":"home","held":false},
 {"host":{"label":"workbox","endpoints":["ssh://other@elsewhere.example"]},"from":"home"},
 {"host":{"label":"Side box","endpoints":["unix:///tmp/x.sock","ssh://me@sidebox.example:2222/"]}},
 {"host":{"label":"nossh","endpoints":["https://nossh.example:7297"]}},
 {"host":{"label":"-oProxyCommand=x","endpoints":["ssh://evil.example"]}},
 {"host":{"label":"evil","endpoints":["ssh://-oProxyCommand=x"]}},
 {"host":{"label":"path","endpoints":["ssh://me@pathbox.example/tmp/rex.sock"]}},
 {"host":{"label":"a\tb","endpoints":["ssh://tabbox.example"]}},
 {"host":{"label":"selfbox","endpoints":["ssh://me@SelfBox.example"]}},
 {"host":{"endpoints":["ssh://nolabel.example"]}}
]}
EOF
    _agents_rex_hosts_raw() { cat "$tmp/rex-hosts.json"; }
    _agents_self_host() { echo selfbox; }
    [[ "$(_agents_rex_hosts)" == "me@devbox.example${T}me@devbox.example"$'\n'"workbox${T}other@elsewhere.example"$'\n'"Side box${T}ssh://me@sidebox.example:2222"$'\n'"selfbox${T}me@SelfBox.example" ]] \
        || fail "Rex's hosts: $(_agents_rex_hosts)"
    # The host Rex lists under this machine's own id is this machine, whatever
    # its name or address; AGENTS_REX_HOSTS=0 leaves Rex's hosts out.
    ( _agents_rex_self_id() { echo 1; }
      [[ "$(_agents_rex_hosts | cut -f1 | tr '\n' ' ')" == "workbox Side box selfbox " ]] ) || fail "Rex's own id for this machine did not leave it out"
    [[ -z "$(AGENTS_REX_HOSTS=0 _agents_rex_hosts)" ]] || fail "AGENTS_REX_HOSTS=0 still lists Rex's hosts"
    _agents_conf_valid AGENTS_REX_HOSTS 0 || fail "AGENTS_REX_HOSTS=0 refused"
    _agents_conf_valid AGENTS_REX_HOSTS yes && fail "AGENTS_REX_HOSTS=yes passed the config check"
    [[ -z "$(_agents_rex_remote_pane devbox devbox 0)$(_agents_rex_remote_pane devbox devbox 1)" ]] || fail "pid 0 or 1 matched a Rex pane"
    # Your ssh config's alias "devbox" is the host Rex has under its full name.
    printf 'user me\nhostname devbox.example\nport 22\n' > "$FAKE/G.devbox"
    printf 'user me\nhostname devbox.example\nport 22\n' > "$FAKE/G.me@devbox.example"
    reset
    out="$(_agents_machines)"
    [[ "$out" == "devbox${T}devbox${T}0${T}me@devbox.example"$'\n'"workbox${T}workbox${T}0${T}workbox"$'\n'"Side_box${T}ssh://me@sidebox.example:2222${T}0${T}Side box" ]] \
        || fail "machines with Rex's hosts: $out"
    grep -q -- "-G " "$FAKE/ssh.log" || fail "ssh was not asked what a name resolves to"
    ! grep -v -- "-G " "$FAKE/ssh.log" | grep -q . || fail "listing machines connected somewhere: $(cat "$FAKE/ssh.log")"
    _agents_machine devbox && [[ "$_AGENTS_M_REX" == "me@devbox.example" && "$_AGENTS_M_TARGET" == devbox ]] || fail "a machine's Rex host: $_AGENTS_M_REX"
    _agents_machine "me@devbox.example" && [[ "$_AGENTS_M_LABEL" == devbox ]] || fail "a machine by the label Rex has for it: $_AGENTS_M_LABEL"
    _agents_machine "Side box" && [[ "$_AGENTS_M_LABEL" == Side_box && "$_AGENTS_M_REX" == "Side box" ]] || fail "a Rex host of its own: $_AGENTS_M_LABEL"
    _agents_machine me@otherbox && [[ -z "$_AGENTS_M_REX" ]] || fail "any ssh host has no Rex host: $_AGENTS_M_REX"
    # Without ssh's word, only the same label or the same address is the same machine.
    rm -f "$FAKE"/G.*
    [[ "$(_agents_machines | cut -f1 | tr '\n' ' ')" == "devbox workbox me_devbox.example Side_box " ]] || fail "machines, ssh resolving nothing: $(_agents_machines)"
    [[ "$(AGENTS_REMOTE_HOSTS="me@devbox.example" _agents_machines | sed -n 1p)" == "me_devbox.example${T}me@devbox.example${T}0${T}me@devbox.example" ]] || fail "the same address is the same machine"
    # No Rex host: nothing is asked of ssh, and a line has three fields, as before.
    ( _agents_rex_hosts_raw() { :; }; reset
      [[ "$(_agents_machines)" == "devbox${T}devbox${T}0"$'\n'"workbox${T}workbox${T}0" && ! -e "$FAKE/ssh.log" ]] ) || fail "machines without a Rex host changed"
    printf 'user me\nhostname devbox.example\nport 22\n' > "$FAKE/G.devbox"
    printf 'user me\nhostname devbox.example\nport 22\n' > "$FAKE/G.me@devbox.example"

    # The map says which machine is a Rex host; the menu bar's board carries
    # it as the mach row's fourth field. Only this machine's own word counts:
    # a "rex" row another machine sent is dropped.
    export AGENTS_GLYPHS=off
    _agents_map_rows() { printf 'sys\tcpu 12%% · memory 60%% free · 1 session · 0 left behind\n'; }
    printf 'rex\tfake-host\n' >> "$FAKE/map.devbox"
    list="$(NO_COLOR=1 agents_map --list | tr -s ' ')"
    [[ "$list" == *"devbox${T}head${T}-${T} devbox cpu 40% · memory 20% free · 2 sessions · 0 left behind · Rex host me@devbox.example"* ]] || fail "map: a Rex host's line: $list"
    [[ "$list" == *"workbox${T}head${T}-${T} workbox needs tuidev there (./install.sh --pack monitoring) · Rex host workbox"* && "$list" == *"Side_box${T}head${T}-${T} Side_box no answer (ssh ssh://me@sidebox.example:2222) · Rex host Side box"* ]] \
        || fail "map: the other Rex hosts: $list"
    [[ "$list" != *fake-host* && "$list" == *"local${T}head${T}-${T} local cpu 12% · memory 60% free · 1 session · 0 left behind"$'\n'* ]] || fail "map: a rex row another machine sent, or one for this machine: $list"
    [[ "$(NO_COLOR=1 agents_map --list devbox | tr -s ' ')" == *"devbox cpu 40%"*"· Rex host me@devbox.example"* ]] || fail "map of one machine: its Rex host"
    bar="$(_agents_map_bar)"
    [[ "$bar" == *"mach${T}local${T}cpu 12% · memory 60% free · 1 session · 0 left behind${T}-"$'\n'* && "$bar" == *"mach${T}devbox${T}cpu 40% · memory 20% free · 2 sessions · 0 left behind${T}me@devbox.example"$'\n'* && "$bar" != *fake-host* ]] \
        || fail "map bar: rex_host on the mach row: $bar"

    # Enter on a session of a Rex host: its pane, found in Rex's own listing
    # of that host (sessions, blocks, each block's process), focused there,
    # then that session shown by Rex here. The stand-in rex plays the host.
    mkdir -p "$tmp/rbin" "$tmp/rlog"
    rstub() { printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/rlog/%s"\n%s\n' "$tmp" "$1" "$2" > "$tmp/rbin/$1"; chmod +x "$tmp/rbin/$1"; }
    rstub rex '[[ ! -e "'"$tmp"'/rex-down" || "$*" != *" -S "* ]] || { echo "Error: connecting to Rex server" >&2; exit 4; }
case "$*" in
    *"-S me@devbox.example ls --json")     echo "{\"sessions\":[{\"session_id\":\"session:0a1\",\"label\":\"one\"},{\"session_id\":\"session:0b2\",\"label\":\"two\"},{\"session_id\":\"session:x;y\"}]}" ;;
    *"block ls -s session:0a1 --json")     echo "{\"blocks\":[{\"block_id\":\"block:0c1\"}]}" ;;
    *"block ls -s session:0b2 --json")     echo "{\"blocks\":[{\"block_id\":\"block:0c2\"},{\"block_id\":\"block:0c3\"},{\"block_id\":\"block:bad id\"}]}" ;;
    *"-b block:0c1 process")               echo "{\"child\":{\"pid\":9},\"foreground\":{\"pid\":10}}" ;;
    *"-b block:0c2 process")               echo "{\"child\":{\"pid\":70},\"foreground\":{\"pid\":77}}" ;;
    *"-b block:0c3 process")               echo "{\"child\":{\"pid\":300},\"foreground\":{\"pid\":300}}" ;;
    *"session inspect"*)                   echo "{\"label\":\"api work\"}" ;;
    *" -S "*"client ls --json")            echo "{\"clients\":[{\"client_id\":\"client:0-theirs\",\"info\":{\"kind\":\"app\",\"label\":\"Other Mac\"},\"session_ids\":[\"session:0b2\"]},{\"client_id\":\"client:0-mine\",\"info\":{\"kind\":\"app\",\"label\":\"My Mac\"}}]}" ;;
    *"client ls --json")                   echo "{\"clients\":[{\"client_id\":\"client:0-local\",\"info\":{\"kind\":\"app\",\"label\":\"My Mac\"}}]}" ;;
    *" capture "*)                         printf "line one\\nline two\\nline \\033]0;T\\007three\\n" ;;
esac
exit 0'
    rstub osascript '[[ -e "'"$tmp"'/as-none" ]] && echo none || echo "ok id"'
    rstub open 'exit 0'
    rlog() { cat "$tmp/rlog/$1" 2>/dev/null || true; }
    rclear() { rm -f "$tmp/rlog"/* "$FAKE/remote.log"; reset; }
    R5="--autostart=false --timeout 5s -S me@devbox.example"
    (
        PATH="$tmp/rbin:$PATH"; export PAGER=cat
        # The foreground process of a pane is the session.
        rclear; out="$(agents_map --act go devbox proc 77@Tue_2)" || fail "go to a Rex host's session failed: $out"
        [[ "$out" == "Rex session:0b2 on me@devbox.example" ]] || fail "go to a Rex host's session said: $out"
        [[ "$(rlog rex | sed -n 1p)" == "$R5 ls --json" ]] || fail "Rex's sessions were not asked of the host, without starting a server: $(rlog rex)"
        [[ "$(rlog rex | grep -c ' block call ')" -eq 3 && "$(rlog rex)" != *"x;y"* && "$(rlog rex)" != *"bad id"* ]] || fail "each block's process, and no id of another shape: $(rlog rex)"
        [[ "$(rlog rex)" == *$'\n'"$R5 focus -s session:0b2 block:0c2"$'\n'"$R5 session inspect session:0b2 --json" ]] || fail "the pane was not focused on its host: $(rlog rex)"
        [[ "$(rlog osascript)" == *'tell application "Rex"'*"whose id contains (item 2 of argv)"*"remote is true"*"session:0b2 0b2 api work" ]] || fail "the remote session is not shown by Rex: $(rlog osascript)"
        [[ ! -e "$FAKE/remote.log" && -z "$(rlog open)" && -z "$(grep -v -- '-G ' "$FAKE/ssh.log")" ]] || fail "a session shown in Rex was also peeked at, or its machine connected to: $(cat "$FAKE/remote.log" "$FAKE/ssh.log" 2>/dev/null)"
        # A session under a pane's shell: by its ancestors over there.
        rclear; printf '  78   301\n 301   300\n 300     1\n  77    70\n' > "$FAKE/ps.devbox"
        out="$(agents_map --act go devbox proc 78@Tue_3)"
        [[ "$out" == "Rex session:0b2 on me@devbox.example" && "$(rlog rex)" == *"$R5 focus -s session:0b2 block:0c3"* ]] || fail "a session under a pane's shell: $out / $(rlog rex)"
        grep -q "devbox ps -A -o pid=,ppid=" "$FAKE/ssh.log" || fail "its ancestors were not asked of its machine: $(cat "$FAKE/ssh.log")"
        # Rex's AppleScript does not answer: Go to Session, asked of this Mac's
        # own Rex among the apps attached to that host, then Rex forward.
        rclear; : > "$tmp/as-none"
        out="$(agents_map --act go devbox proc 77@Tue_2)"
        rm -f "$tmp/as-none"
        [[ "$(rlog rex)" == *$'\n'"--autostart=false --timeout 2s client ls --json"$'\n'"$R5 client ls --json"$'\n'"$R5 -C client:0-mine do session.select session_id=session:0b2" ]] \
            || fail "Go to Session was not asked of this Mac's Rex: $(rlog rex)"
        [[ "$out" == "Rex session:0b2 on me@devbox.example" ]] || fail "without Rex's AppleScript: $out"
        if [[ "${OSTYPE:-}" == darwin* ]]; then [[ "$(rlog open)" == "-a Rex" ]] || fail "Rex was not brought forward: $(rlog open)"; fi
        # No pane of Rex holds it (a session in tmux or Herdr there), or Rex
        # there does not answer this rex: a peek at it, as on any machine.
        rclear; out="$(agents_map --act go devbox proc 500)"
        [[ "$(rlog rex)" != *focus* && -z "$(rlog osascript)" ]] || fail "a session in no pane of Rex was focused: $(rlog rex)"
        [[ "$(sed 's/"$HOME\/.local\/bin\/agents" //' "$FAKE/remote.log")" == "devbox|peek 500 60" ]] || fail "no pane of Rex: not peeked at: $(cat "$FAKE/remote.log" 2>&1)"
        rclear; : > "$tmp/rex-down"
        agents_map --act go devbox proc 77@Tue_2 >/dev/null
        [[ "$(rlog rex)" != *focus* && -z "$(rlog osascript)$(rlog open)" && "$(sed 's/"$HOME\/.local\/bin\/agents" //' "$FAKE/remote.log")" == "devbox|peek 77@Tue_2 60" ]] \
            || fail "a Rex host that does not answer: $(rlog rex) / $(cat "$FAKE/remote.log" 2>&1)"
        rm -f "$tmp/rex-down"
        # A machine that is no Rex host: Rex is never asked. (A process reads
        # the machine list once a machine: this one is asked afresh.)
        ( _agents_rex_hosts_raw() { :; }; _AGENTS_MAP_T=""; rclear
          agents_map --act go devbox proc 77@Tue_2 >/dev/null
          [[ -z "$(rlog rex)" && -s "$FAKE/remote.log" ]] ) || fail "a machine that is no Rex host asked Rex: $(rlog rex)"
        # ctrl-p: that machine's own peek first (its tmux or Herdr pane); when
        # it has none, the pane of Rex, read from here, as plain text.
        rclear; out="$(agents_map --act peek devbox proc 77@Tue_2)"
        [[ -z "$(rlog rex)" && "$(sed 's/"$HOME\/.local\/bin\/agents" //' "$FAKE/remote.log")" == "devbox|peek 77@Tue_2 200" ]] || fail "peek: the machine's own first: $(rlog rex)"
        rclear; : > "$FAKE/cancel"
        out="$(agents_map --act peek devbox proc 77@Tue_2)"
        rm -f "$FAKE/cancel"
        [[ "$(rlog rex)" == *"$R5 capture -s session:0b2 -b block:0c2 --trim" ]] || fail "peek: Rex's pane was not read: $(rlog rex)"
        [[ "$out" == *"Rex block:0c2 on me@devbox.example · pid 77"*"line one"$'\n'"line two"$'\n'"line ]0;Tthree" && "$out" != *$'\033'* && "$out" != *$'\007'* ]] || fail "peek: Rex's pane: $(printf '%s' "$out" | cat -v)"
        # The join key of a session on another machine, read-only.
        rclear; out="$(agents_map --rex devbox 77@Tue_2)" || fail "map --rex failed: $out"
        [[ "$out" == '{"machine":"devbox","rex_host":"me@devbox.example","rex_session":"session:0b2","rex_block":"block:0c2"}' ]] || fail "map --rex: $out"
        [[ "$(rlog rex)" != *focus* && -z "$(rlog osascript)$(rlog open)" ]] || fail "map --rex changed what Rex shows: $(rlog rex)"
        out="$(agents_map --rex devbox 500)" && fail "map --rex: a session in no pane of Rex succeeded"
        [[ "$out" == '{"machine":"devbox","rex_host":"me@devbox.example","rex_session":null,"rex_block":null}' ]] || fail "map --rex, no pane: $out"
        out="$( _agents_rex_hosts_raw() { :; }; _AGENTS_MAP_T=""; agents_map --rex devbox 77 )" && fail "map --rex: no Rex host succeeded"
        [[ "$out" == '{"machine":"devbox","rex_host":null,"rex_session":null,"rex_block":null}' ]] || fail "map --rex, no Rex host: $out"
        agents_map --rex local 77 >/dev/null 2>&1 && fail "map --rex took this machine"
        agents_map --rex devbox '77;id' >/dev/null 2>&1 && fail "map --rex took the id '77;id'"
        exit 0
    ) || exit 1
    unset AGENTS_GLYPHS
    rm -f "$FAKE"/G.* "$FAKE/ps.devbox"
    _agents_rex_hosts_raw() { :; }
    pass "a Rex host is a machine: one line with the machine it already is; enter focuses its pane on the host and shows it in Rex, else peeks; map --rex is its join key"
fi

# --- 10. The menu bar: closed reads this machine, open loads the rest ------------------------------
menu_sh="$REPO_DIR/configs/swiftbar/agents.10s.sh"
mkdir -p "$tmp/mbin" "$tmp/sbcache"
{ printf 'sys\t5\t1.0\t8\t60\tnormal\t-\t-\n'
  printf 'map\tat\t%s\n' "$(date +%s)"
  printf 'map\tmach\tlocal\tcpu 5%% · 1 session\t-\nmap\tmach\tdevbox\tcpu 40%% · 2 sessions\tme@devbox.example\nmap\tmach\tbad|box;x\tevil\n'
  printf 'map\tport\tlocal\t5173\tnode\tshop\t-\t-\nmap\tport\tdevbox\t8000\tpython3\tapp\t-\tstale\nmap\tport\tdevbox\t80;id\tsh\tx\t-\t-\n'
  printf 'map\tleft\tdevbox\t2\nmap\tfwd\t47000\tdevbox\t3000\tactive\nmap\tfwd\t47001\tdevbox\t3001\tunanswered\n'; } > "$tmp/menu.tsv"
# shellcheck disable=SC2016  # the stub's own variables
printf '#!/bin/bash\necho "$*" >> "%s/calls"\n[[ "$1" != tsv ]] || cat "%s/menu.tsv"\n' "$tmp/mbin" "$tmp" > "$tmp/mbin/agents"
printf '#!/bin/bash\necho "$*" >> "%s/calls"\n' "$tmp/mbin" > "$tmp/mbin/open"
chmod +x "$tmp/mbin/agents" "$tmp/mbin/open"
mbar() { PATH="$tmp/mbin:$PATH" AGENTS_BIN="$tmp/mbin/agents" SWIFTBAR_PLUGIN_CACHE_PATH="$tmp/sbcache" SWIFTBAR_PLUGIN_PATH="$menu_sh" "$@" bash "$menu_sh"; }
menu="$(mbar env)"
# One row that says it, orange for what was left behind; the rest one level down.
[[ "$menu" == *$'\n'"Machines (1) · 2 dev servers · 2 left behind | sfimage=desktopcomputer sfconfig=eyJyZW5kZXJpbmdNb2RlIjoiUGFsZXR0ZSIsImNvbG9ycyI6WyIjRkY5RjBBIl19 bash=\"$tmp/mbin/agents\" param1=open-term terminal=false param2=map symbolize=false"$'\n'"--"* ]] \
    || fail "menu: the machines row: $(printf '%s\n' "$menu" | grep -i machines)"
# The forwards' heading opens the list of them (agents forward ls).
[[ "$menu" == *$'\n'"--Forwards open here (2) | sfimage=arrow.left.arrow.right bash=\"$tmp/mbin/agents\" param1=open-term terminal=false param2=--hold param3=forward param4=ls"$'\n'* ]] || fail "menu: the forwards' heading: $(printf '%s\n' "$menu" | grep 'Forwards open')"
[[ "$menu" == *"shop :5173 · node | sfimage=globe href=http://localhost:5173"* ]] || fail "menu: a local server is not a link: $menu"
[[ "$(printf '%s\n' "$menu" | grep 'app :8000')" == "--app :8000 · python3 · on devbox · left behind |"*"param1=forward param2=open param3=devbox param4=8000"* ]] || fail "menu: a remote server does not forward: $(printf '%s\n' "$menu" | grep 8000)"
[[ "$menu" == *$'\n'"--Forwards open here (2) | "*$'\n'"----localhost:47000 → devbox:3000 | href=http://localhost:47000"* && "$menu" == *"param2=map param3=devbox"* ]] || fail "menu: forwards and the machine's row: $menu"
[[ "$(printf '%s\n' "$menu" | grep 47001)" == "----localhost:47001 → devbox:3001 · nothing answers | href=http://localhost:47001 sfimage=arrow.left.arrow.right symbolize=false"$'\n'"----Close localhost:47001 | "*"param1=forward param2=close param3=47001 sfimage=xmark.circle symbolize=false" ]] || fail "menu: a forward nothing answers: $(printf '%s\n' "$menu" | grep 47001)"
[[ "$menu" != *"80;id"* && "$menu" != *"box;x"* ]] || fail "menu: a row of another shape got in"
# A mach row's fourth field (the label Rex has for a machine that is one of its hosts) is not menu text.
[[ "$menu" == *$'\n'"--devbox · cpu 40% · 2 sessions | sfimage=desktopcomputer "*"param2=map param3=devbox"* && "$menu" != *"me@devbox.example"* ]] || fail "menu: a machine's row with a Rex host: $(printf '%s\n' "$menu" | grep devbox)"
# Its timer asked agents for the snapshot and nothing else.
[[ "$(cat "$tmp/mbin/calls")" == tsv ]] || fail "menu: a timed refresh ran more than agents tsv: $(cat "$tmp/mbin/calls")"
# Opening it prints the last output without asking anything, then loads the board and refreshes.
[[ -s "$tmp/sbcache/last" ]] || fail "menu: the last output was not kept"
: > "$tmp/mbin/calls"
[[ "$(mbar env SWIFTBAR_PLUGIN_REFRESH_REASON=MenuOpen)" == "$menu" ]] || fail "menu: opening did not print the last output"
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ "$(wc -l < "$tmp/mbin/calls" | tr -d ' ')" -ge 2 ]] && break; sleep 0.1; done
[[ "$(cat "$tmp/mbin/calls")" == "map --cache"$'\n'"bar poke" ]] || fail "menu: opening did not load the board and refresh: $(cat "$tmp/mbin/calls")"
# A machine's long summary is cut, a label that reads as an option is no row, and a
# run that ends in a refusal is shown but never kept for the next open.
long="$(printf 'x%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34 35 36 37 38 39 40 41 42 43 44 45 46 47 48 49 50 51 52 53 54 55 56 57 58 59 60 61 62 63 64 65 66 67 68 69 70)"
printf 'map\tmach\tworkbox\t%s\nmap\tmach\t--rows\tevil\n' "$long" >> "$tmp/menu.tsv"
menu2="$(mbar env)"
[[ "$menu2" == *"workbox · xxxxx"*"xxx... |"* && "$menu2" != *"$long"* && "$menu2" != *"--rows"* ]] || fail "menu: a long summary or an option-like label got through: $(printf '%s\n' "$menu2" | grep -e workbox -e rows)"
[[ ! -e "$tmp/sbcache/last.nomap" ]] || fail "menu: the section is on, yet the next open is told not to load"
printf 'conf\tAGENTS_BAR_SECTIONS\tneeds system\n' >> "$tmp/menu.tsv"; mbar env >/dev/null; : > "$tmp/mbin/calls"
[[ -e "$tmp/sbcache/last.nomap" ]] || fail "menu: no marker with the machines section turned off"
mbar env SWIFTBAR_PLUGIN_REFRESH_REASON=MenuOpen >/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ ! -s "$tmp/mbin/calls" ]] || break; sleep 0.1; done
sleep 0.2
[[ "$(cat "$tmp/mbin/calls")" == "bar poke" ]] || fail "menu: opening with the machines section off asked them, or did not refresh: $(cat "$tmp/mbin/calls")"
grep -v 'AGENTS_BAR_SECTIONS' "$tmp/menu.tsv" > "$tmp/menu.tsv.n" && mv "$tmp/menu.tsv.n" "$tmp/menu.tsv"; mbar env >/dev/null
kept="$(cat "$tmp/sbcache/last")"
# shellcheck disable=SC2016  # the stub's own variables
printf '#!/bin/bash\n[[ "$1" != tsv ]] || exit 1\n' > "$tmp/mbin/agents-down"; chmod +x "$tmp/mbin/agents-down"
[[ "$(PATH="$tmp/mbin:$PATH" AGENTS_BIN="$tmp/mbin/agents-down" SWIFTBAR_PLUGIN_CACHE_PATH="$tmp/sbcache" bash "$menu_sh")" == *"agents tsv failed"* && ! -e "$tmp/sbcache/last" ]] || fail "menu: a failed run left a last output for the next open"
[[ -n "$kept" && -z "$(ls "$tmp/sbcache" | grep '^last\.[0-9]')" ]] || fail "menu: a temporary output file was left: $(ls "$tmp/sbcache")"
# The saved stdout does not reach a background job: the output ends when the run does.
# shellcheck disable=SC2016  # the stub's own variables
printf '#!/bin/bash\ncase "$1" in tsv) printf "sys\\t5\\t1.0\\t8\\t60\\tnormal\\t-\\t-\\nhist\\tdue\\t0\\t-\\t0\\n" ;; sample) sleep 5 ;; esac\n' > "$tmp/mbin/agents-slow"; chmod +x "$tmp/mbin/agents-slow"
SECONDS=0
out="$(PATH="$tmp/mbin:$PATH" AGENTS_BIN="$tmp/mbin/agents-slow" SWIFTBAR_PLUGIN_CACHE_PATH="$tmp/sbcache" bash "$menu_sh")"
[[ -n "$out" && $SECONDS -lt 4 ]] || fail "menu: its output waited ${SECONDS}s for a background job"
# Without a board (nothing loaded yet) there is no section, and no last output means a full run.
grep -v '^map' "$tmp/menu.tsv" > "$tmp/menu.tsv.n" && mv "$tmp/menu.tsv.n" "$tmp/menu.tsv"; rm -f "$tmp/sbcache/last"
[[ "$(mbar env SWIFTBAR_PLUGIN_REFRESH_REASON=MenuOpen)" != *"Machines"* ]] || fail "menu: a machines section with nothing loaded"
pass "the menu bar: its timer reads this machine only; opening shows the last output at once and loads the machines behind it, then a poke refreshes it"

echo "All agents remote tests passed."
