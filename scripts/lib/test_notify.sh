#!/bin/bash
# Unit tests for scripts/notify.sh, the notification helper the Claude Code
# hooks (and, opt-in, Codex) call.
# Run: bash scripts/lib/test_notify.sh  -> exit 0 on pass.
#
# Stub uname, terminal-notifier, osascript, agents, herdr, tmux, notify-send,
# curl, ioreg and lsappinfo on PATH record their arguments, one per line:
# nothing is shown, and this Mac's own lock, idle time, front app and Herdr
# focus never reach a test (ioreg and lsappinfo say "away" unless a test
# sets them). Timing checks bound a hang with a wide margin (a stub that
# hangs for a minute must be cut off well before), never how fast a run
# is: a loaded machine can take seconds to start a process.
# The timeout and escaping helpers notify.sh shares with lib/agents (it
# stands alone, so it carries its own copies) are run side by side. The last
# test runs the real agents under a fake claude process; it is skipped where
# ps can't report start times (a sandbox, BusyBox).

# Stubs are called indirectly; tests change settings inside ( … ).
# shellcheck disable=SC2016,SC2030,SC2031,SC2317,SC2329
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
NOTIFY="$REPO_DIR/scripts/notify.sh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
live_pid=""
cleanup() {
    [[ -z "$live_pid" ]] || kill "$live_pid" 2>/dev/null || true
    rm -rf "$tmp"
}
trap cleanup EXIT
mkdir -p "$tmp/bin" "$tmp/log" "$tmp/home"
# Only what a test sets reaches notify.sh (run passes these through).
unset TMUX HERDR_ENV SSH_CONNECTION NTFY_URL TN TN_FAIL TN_HANG TN_RC TN_OUT TN_ERR AGENTS_OUT STUB_UNAME \
    STUB_LOCKED STUB_IDLE STUB_FRONT STUB_PROBE_FAIL TUIDEV_NOTIFY_BANNER TUIDEV_NOTIFY_PRESENT_IDLE STDIN CLAUDE_PROJECT_DIR \
    AGENTS_DATA_DIR XDG_STATE_HOME AGENTS_HISTORY AGENTS_CONF HERDR_PANE_ID STUB_FOCUS STUB_HERDR \
    TUIDEV_STATE_DIR XDG_CONFIG_HOME TUIDEV_NOTIFY_BG_WAIT AGENTS_RUN_DIR \
    AGENTS_NOTIFY_QUIET AGENTS_NOTIFY_OFF STUB_HHMM TUIDEV_NOTIFY_PROJECT
# The project a notification names (TUIDEV_NOTIFY_PROJECT, which run passes
# on): none, so that what the tests below read is what they passed; "its
# project" further down unsets NAMED to get the session's own.
NAMED=""
# The pane a Herdr session runs in (Herdr sets HERDR_PANE_ID in each pane):
# run passes it on, and it is the herdr stub's focused pane unless a test
# says otherwise.
HERDR_PANE_ID=w1:p1

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# stub NAME BODY — a program that logs its arguments to log/NAME, then runs BODY.
stub() {
    printf '#!/bin/bash\nprintf "%%s\\n" "$@" > "%s/log/%s"\n%s\n' "$tmp" "$1" "$2" > "$tmp/bin/$1"
    chmod +x "$tmp/bin/$1"
}
# A hung terminal-notifier (TN_HANG) notes its pid, then sleeps a minute.
# TN_OUT and TN_ERR are what it prints (stdout, stderr), TN_RC its exit
# status; TN_FAIL alone fails it with 1.
TN_BODY='[[ -z "$TN_HANG" ]] || { echo $$ > "'"$tmp"'/tn.pid"; exec sleep 60; }
[[ -z "$TN_OUT" ]] || printf "%s\n" "$TN_OUT"
[[ -z "$TN_ERR" ]] || printf "%s\n" "$TN_ERR" >&2
[[ -z "$TN_RC" ]] || exit "$TN_RC"
[[ -z "$TN_FAIL" ]]'
stub uname 'echo "${STUB_UNAME:-Darwin}"'
stub terminal-notifier "$TN_BODY"
stub osascript 'exit 0'
stub agents 'printf "%s" "${AGENTS_OUT-}"; [[ -n "${AGENTS_OUT-}" ]]'
# herdr: `pane get PANE` (the focus probe) logs to log/herdr-pane and
# answers as Herdr 0.9.5 does, PANE focused when it is STUB_FOCUS (default
# w1:p1), under a title that spells "focused":true and another pane_id
# inside a string; any other call (the toast) logs to log/herdr.
# STUB_HERDR: fail (Herdr's error, exit 1), hang (a minute), other (it
# answers for another pane, focused).
herdr_stub() {
    sed "s|@LOG@|$tmp/log|g" > "$tmp/bin/herdr" <<'EOF'
#!/bin/bash
if [[ "$1 $2" == "pane get" ]]; then
    printf '%s\n' "$@" > "@LOG@/herdr-pane"
    case "${STUB_HERDR:-}" in
        fail)  echo '{"error":{"code":"pane_not_found","message":"pane not found"},"id":"cli:pane:get"}'; exit 1 ;;
        hang)  exec sleep 60 ;;
        other) set -- pane get w9:p9 ;;
    esac
    f=false
    [[ "$3" == "${STUB_FOCUS-w1:p1}" || "${STUB_HERDR:-}" == other ]] && f=true
    t='\"focused\":true \"pane_id\":\"w1:p1\"'
    printf '{"id":"cli:pane:get","result":{"pane":{"agent":"claude","agent_status":"blocked","focused":%s,"pane_id":"%s","tab_id":"w1:t1","terminal_title":"%s","workspace_id":"w1"},"type":"pane_info"}}\n' "$f" "$3" "$t"
    exit 0
fi
printf '%s\n' "$@" > "@LOG@/herdr"
EOF
    chmod +x "$tmp/bin/herdr"
}
herdr_stub
stub tmux 'exit 0'
stub notify-send 'exit 0'
stub curl 'exit 0'
# launchctl: this account has a desktop session, unless STUB_NOGUI (launchd's
# answer for a gui domain that is not there). Logged, so a test can tell it
# was asked. Linux runs get a DISPLAY, unless STUB_DISPLAY is empty.
stub launchctl '[[ -z "$STUB_NOGUI" ]] || { echo "Bootstrap failed: 125: Domain does not support specified action" >&2; exit 125; }'
# ioreg: the lock state (STUB_LOCKED, default No) and the seconds since the
# last input (STUB_IDLE, default 600: away). lsappinfo: the app in front
# (STUB_FRONT, a bundle id). STUB_PROBE_FAIL makes both fail.
stub ioreg '[[ -z "$STUB_PROBE_FAIL" ]] || exit 1
case "$*" in
    *IOConsoleLocked*) echo "  \"IOConsoleLocked\" = ${STUB_LOCKED:-No}" ;;
    *HIDIdleTime*) echo "    | |   \"HIDIdleTime\" = ${STUB_IDLE:-600}000000000" ;;
esac'
stub lsappinfo '[[ -z "$STUB_PROBE_FAIL" ]] || exit 1
case "$1" in
    front) echo "ASN:0x0-0x1a2b:" ;;
    info) printf "%s\n" "[ NULL ]  ASN:0x0-0x1a2b: (in front) " "    bundleID=\"${STUB_FRONT:-com.mitchellh.ghostty}\"" ;;
esac'
JQ="$(command -v jq || true)"
[[ -z "$JQ" ]] || ln -s "$JQ" "$tmp/bin/jq"

TOK="4242@Wed_Oct_14_08:00:00_2026"
# What agents root-of prints: the session, its app, the app's bundle id and
# the command a click runs (agents builds and quotes it: posted as is).
CLICK="'$tmp/bin/agents' jump --notify $TOK"
GHOSTTY="$TOK"$'\t'Ghostty$'\t'com.mitchellh.ghostty$'\t'"$CLICK"

# run [ARGS...] — notify.sh in a clean environment (only the stubs and the
# system's tools on PATH); its stdout and stderr go to $tmp/out, its exit
# status to $tmp/rc. VAR=value pairs from the caller's environment pass
# through env.
run() {
    rm -f "$tmp/log/"*
    set +e
    env -i HOME="$tmp/home" PATH="$tmp/bin:/usr/bin:/bin" \
        TUIDEV_TERMINAL_NOTIFIER="${TN-$tmp/bin/terminal-notifier}" \
        ${AGENTS_OUT+AGENTS_OUT="$AGENTS_OUT"} ${STUB_UNAME:+STUB_UNAME="$STUB_UNAME"} \
        ${TN_FAIL:+TN_FAIL=1} ${TN_HANG:+TN_HANG=1} ${TMUX:+TMUX="$TMUX"} ${HERDR_ENV:+HERDR_ENV="$HERDR_ENV"} \
        ${TN_RC:+TN_RC="$TN_RC"} ${TN_OUT:+TN_OUT="$TN_OUT"} ${TN_ERR:+TN_ERR="$TN_ERR"} \
        ${TUIDEV_STATE_DIR:+TUIDEV_STATE_DIR="$TUIDEV_STATE_DIR"} ${XDG_CONFIG_HOME:+XDG_CONFIG_HOME="$XDG_CONFIG_HOME"} \
        ${HERDR_PANE_ID:+HERDR_PANE_ID="$HERDR_PANE_ID"} ${STUB_FOCUS:+STUB_FOCUS="$STUB_FOCUS"} ${STUB_HERDR:+STUB_HERDR="$STUB_HERDR"} \
        ${SSH_CONNECTION:+SSH_CONNECTION="$SSH_CONNECTION"} ${NTFY_URL:+NTFY_URL="$NTFY_URL"} \
        ${STUB_LOCKED:+STUB_LOCKED="$STUB_LOCKED"} ${STUB_IDLE:+STUB_IDLE="$STUB_IDLE"} \
        ${STUB_FRONT:+STUB_FRONT="$STUB_FRONT"} ${STUB_PROBE_FAIL:+STUB_PROBE_FAIL=1} \
        ${TUIDEV_NOTIFY_BANNER:+TUIDEV_NOTIFY_BANNER="$TUIDEV_NOTIFY_BANNER"} \
        ${TUIDEV_NOTIFY_PRESENT_IDLE:+TUIDEV_NOTIFY_PRESENT_IDLE="$TUIDEV_NOTIFY_PRESENT_IDLE"} \
        ${CLAUDE_PROJECT_DIR:+CLAUDE_PROJECT_DIR="$CLAUDE_PROJECT_DIR"} \
        ${AGENTS_DATA_DIR:+AGENTS_DATA_DIR="$AGENTS_DATA_DIR"} ${XDG_STATE_HOME:+XDG_STATE_HOME="$XDG_STATE_HOME"} \
        ${AGENTS_HISTORY+AGENTS_HISTORY="$AGENTS_HISTORY"} ${AGENTS_CONF:+AGENTS_CONF="$AGENTS_CONF"} \
        ${TUIDEV_NOTIFY_BG_WAIT+TUIDEV_NOTIFY_BG_WAIT="$TUIDEV_NOTIFY_BG_WAIT"} ${AGENTS_RUN_DIR:+AGENTS_RUN_DIR="$AGENTS_RUN_DIR"} \
        ${AGENTS_NOTIFY_QUIET+AGENTS_NOTIFY_QUIET="$AGENTS_NOTIFY_QUIET"} ${AGENTS_NOTIFY_OFF+AGENTS_NOTIFY_OFF="$AGENTS_NOTIFY_OFF"} \
        ${STUB_HHMM:+STUB_HHMM="$STUB_HHMM"} ${NAMED+TUIDEV_NOTIFY_PROJECT="$NAMED"} \
        ${STUB_NOGUI:+STUB_NOGUI=1} DISPLAY="${STUB_DISPLAY-:0}" \
        /bin/bash "$NOTIFY" "$@" < "${STDIN:-/dev/null}" > "$tmp/out" 2>&1
    echo $? > "$tmp/rc"
    set -e
}
log() { cat "$tmp/log/$1" 2>/dev/null; }
called() { [[ -f "$tmp/log/$1" ]]; }
quiet() { [[ "$(cat "$tmp/rc")" == 0 && ! -s "$tmp/out" ]] || fail "$1: rc $(cat "$tmp/rc"), output: $(cat "$tmp/out")"; }
# arg OPTION — the value terminal-notifier got for OPTION.
arg() { awk -v o="$1" 'f { print; exit } $0 == o { f = 1 }' "$tmp/log/terminal-notifier"; }
# gone PID — true once PID has exited, waiting up to 20 s (a loaded machine
# can take that long to reap it).
gone() { local _; for _ in $(seq 400); do kill -0 "$1" 2>/dev/null || return 0; /bin/sleep 0.05; done; return 1; }

# --- A clickable banner -----------------------------------------------------------------
AGENTS_OUT="$GHOSTTY" run "Claude Code" "Needs your approval" "Permission"
quiet "clickable banner"
[[ "$(log agents)" =~ ^root-of$'\n'[0-9]+$ ]] || fail "agents root-of not asked about this process: $(log agents)"
[[ "$(arg -title)" == "Claude Code" && "$(arg -message)" == "Needs your approval" && "$(arg -subtitle)" == Permission && "$(arg -sound)" == Glass ]] \
    || fail "banner fields: $(log terminal-notifier)"
[[ "$(arg -group)" == "agents-$TOK" ]] || fail "group: $(arg -group)"
[[ "$(arg -activate)" == com.mitchellh.ghostty ]] || fail "activate: $(arg -activate)"
[[ "$(arg -execute)" == "$CLICK" ]] || fail "execute: $(arg -execute)"
! called osascript || fail "osascript as well as terminal-notifier"
pass "a session's banner: clickable (agents' own jump command), activates its terminal app, one per session (group)"

# Titles and messages are argv, never shell: the click runs only the jump.
AGENTS_OUT="$GHOSTTY" run "Claude 'x' \"y\" \$(touch $tmp/pwned) \`touch $tmp/pwned\`" "a; touch $tmp/pwned" "\$HOME"
quiet "hostile title"
[[ "$(arg -title)" == "Claude 'x' \"y\" \$(touch $tmp/pwned) \`touch $tmp/pwned\`" && "$(arg -message)" == "a; touch $tmp/pwned" && "$(arg -subtitle)" == "\$HOME" ]] \
    || fail "hostile title not passed as is: $(log terminal-notifier)"
cmd="$(arg -execute)"
[[ "$cmd" != *pwned* && "$cmd" != *Claude* && "$cmd" != *HOME* ]] || fail "a title reached the execute string: $cmd"
rm -f "$tmp/log/agents"
/bin/sh -c "$cmd" || true   # the stub fails: it has nothing to print
[[ "$(log agents)" == $'jump\n--notify\n'"$TOK" && ! -e "$tmp/pwned" ]] || fail "the click: $(log agents)"
pass "titles, messages and subtitles with quotes, \$() and backticks reach terminal-notifier as argv, never the click's shell"

# What agents leaves unknown ("-") is left out.
AGENTS_OUT="$TOK"$'\t-\t-\t'"$CLICK" run "T" "M"
[[ "$(arg -execute)" == "$CLICK" && "$(log terminal-notifier)" != *-activate* ]] || fail "no app: $(log terminal-notifier)"
AGENTS_OUT="$TOK"$'\tGhostty\tcom.mitchellh.ghostty\t-' run "T" "M"
[[ "$(log terminal-notifier)" != *-execute* && "$(log terminal-notifier)" != *-group* ]] || fail "no click command: $(log terminal-notifier)"
pass "no app: no -activate; no click command: a plain banner"

# terminal-notifier reads a value starting with [ ( { < or a quote as a
# property list (and drops the banner), one starting with - as an option.
AGENTS_OUT="$GHOSTTY" run "[Claude] x" '"quoted" y' "-sub"
[[ "$(arg -title)" == '\[Claude] x' && "$(arg -message)" == '\"quoted" y' && "$(arg -subtitle)" == ' -sub' ]] \
    || fail "not escaped for terminal-notifier: $(log terminal-notifier)"
[[ "$(log osascript)" == "" ]] || fail "osascript too"
TN="" run "[Claude] x" "(m" "{s"
[[ "$(log osascript)" == *$'end run\n[Claude] x\n(m\n{s\nGlass' ]] || fail "osascript's text escaped: $(log osascript)"
pass "a title, message or subtitle starting with [ ( { < or a quote is escaped for terminal-notifier (not for osascript), one starting with - too"

# No agent above this process: a plain banner.
AGENTS_OUT="" run "T" "M"
quiet "no agent"
[[ "$(arg -message)" == M && "$(log terminal-notifier)" != *-execute* && "$(log terminal-notifier)" != *-group* && "$(log terminal-notifier)" != *-activate* ]] \
    || fail "no agent ancestor: $(log terminal-notifier)"
# No agents command (the monitoring pack is not installed): a plain banner.
rm "$tmp/bin/agents"
AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "no agents"
[[ "$(arg -message)" == M && "$(log terminal-notifier)" != *-execute* ]] || fail "without agents: $(log terminal-notifier)"
# ... unless the pack put it in ~/.local/bin, which a hook's PATH may lack.
mkdir -p "$tmp/home/.local/bin"
printf '#!/bin/bash\nprintf "%%s" "$AGENTS_OUT"\n' > "$tmp/home/.local/bin/agents"; chmod +x "$tmp/home/.local/bin/agents"
AGENTS_OUT="$GHOSTTY" run "T" "M"
[[ "$(arg -execute)" == "$CLICK" ]] || fail "agents in HOME/.local/bin: $(log terminal-notifier)"
rm "$tmp/home/.local/bin/agents"
stub agents 'printf "%s" "${AGENTS_OUT-}"; [[ -n "${AGENTS_OUT-}" ]]'
pass "no agent session, or no agents command: a plain banner; agents is found in ~/.local/bin too"

# --- Without terminal-notifier ----------------------------------------------------------
TN="" AGENTS_OUT="$GHOSTTY" run "Claude Code" "Waiting \"for\" you" "Idle"
quiet "osascript"
! called terminal-notifier || fail "terminal-notifier used though absent"
[[ "$(log osascript)" == *$'end run\nClaude Code\nWaiting "for" you\nIdle\nGlass' ]] || fail "osascript argv: $(log osascript)"
! called agents || fail "agents asked though nothing can click"
TN_FAIL=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "terminal-notifier fails"
[[ "$(log osascript)" == *$'end run\nT\nM\n\nGlass' ]] || fail "no osascript after terminal-notifier failed: $(log osascript)"
pass "without terminal-notifier, or when it fails: osascript's banner, text as argv"

# --- Which channels -----------------------------------------------------------------------
TMUX=/tmp/x,1,0 AGENTS_OUT="$GHOSTTY" run "T" "M" "S"
quiet "tmux on a Mac"
[[ "$(log tmux)" == $'display-message\n-l\n[T] S: M' ]] || fail "tmux message: $(log tmux)"
[[ "$(arg -execute)" == *"jump --notify $TOK" ]] || fail "no clickable banner inside tmux on a Mac: $(log terminal-notifier)"
HERDR_ENV=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
[[ "$(log herdr)" == $'notification\nshow\nT\n--body\nM' ]] || fail "herdr toast: $(log herdr)"
called terminal-notifier || fail "no banner inside Herdr on a Mac"
HERDR_ENV=1 SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22" run "T" "M"
if ! called herdr || called terminal-notifier || called osascript; then fail "a banner on the Mac for a session reached over ssh"; fi
HERDR_ENV=1 SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22" AGENTS_OUT="$TOK"$'\t-\t-\t'"$CLICK" run "T" "M"
if called terminal-notifier || called osascript; then fail "a banner for an ssh session agents finds in no app here"; fi
SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22" run "T" "M"
called terminal-notifier || fail "over ssh with no toast or status line, the Mac's banner is the only channel"
pass "on a Mac, away from it, the banner fires inside Herdr and tmux too (not over ssh, where the toast or status line is enough)"

# --- At the Mac: the toast is the one alert ----------------------------------------------
HERDR_ENV=1 STUB_IDLE=5 AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "present in Herdr"
if ! called herdr || called terminal-notifier || called osascript; then fail "a banner while at the Mac with Ghostty in front: $(log terminal-notifier)"; fi
[[ "$(log herdr-pane)" == $'pane\nget\nw1:p1' ]] || fail "Herdr not asked about the session's pane: $(log herdr-pane)"
TMUX=/tmp/x,1,0 STUB_IDLE=5 AGENTS_OUT="$GHOSTTY" run "T" "M"
if ! called tmux || ! called terminal-notifier; then fail "tmux at the Mac: its status line is silent and brief, the banner stays"; fi
STUB_IDLE=5 AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "a plain Ghostty tab, at the Mac: the banner is its only alert"
pass "at the Mac (unlocked, input within 2 min, the session's terminal in front, its pane focused): inside Herdr, no banner; tmux and a plain tab keep it"

# Pane by pane: Herdr's focused pane must be the session's own.
HERDR_ENV=1 STUB_IDLE=5 STUB_FOCUS=w1:p2 AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "another pane focused"
if ! called herdr || ! called terminal-notifier; then fail "another Herdr pane focused: no banner: $(log herdr-pane)"; fi
HERDR_ENV=1 STUB_IDLE=5 STUB_HERDR=other AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "Herdr answered for another pane (focused): no banner"
HERDR_ENV=1 STUB_IDLE=5 STUB_HERDR=fail AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "herdr fails"
called terminal-notifier || fail "Herdr can't answer: no banner"
HERDR_ENV=1 HERDR_PANE_ID="" STUB_IDLE=5 AGENTS_OUT="$GHOSTTY" run "T" "M"
if called herdr-pane || ! called terminal-notifier; then fail "no HERDR_PANE_ID: Herdr asked, or no banner"; fi
HERDR_ENV=1 HERDR_PANE_ID='w1:p1"; touch x' STUB_IDLE=5 AGENTS_OUT="$GHOSTTY" run "T" "M"
if called herdr-pane || ! called terminal-notifier; then fail "a malformed HERDR_PANE_ID: Herdr asked, or no banner"; fi
HERDR_ENV=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
! called herdr-pane || fail "Herdr asked about focus while you are away (the cheap probes come first)"
start=$SECONDS
HERDR_ENV=1 STUB_IDLE=5 STUB_HERDR=hang AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "herdr hangs"
called terminal-notifier || fail "a hung Herdr: no banner"
[[ $((SECONDS - start)) -lt 40 ]] || fail "a hung herdr pane get held the hook $((SECONDS - start)) s (its stub sleeps 60)"
pass "inside Herdr, at the Mac: another pane or tab focused, Herdr failing, hanging or naming another pane, or no pane id: the banner"

HERDR_ENV=1 STUB_IDLE=5 STUB_FRONT=com.google.Chrome AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "another app in front: no banner"
HERDR_ENV=1 STUB_IDLE=5 STUB_FRONT=com.googlecode.iterm2 AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "another terminal than the session's in front: no banner"
HERDR_ENV=1 STUB_IDLE=5 AGENTS_OUT="" run "T" "M"
called terminal-notifier || fail "the session unknown to agents: no banner"
HERDR_ENV=1 STUB_IDLE=5 AGENTS_OUT="$TOK"$'\t-\t-\t'"$CLICK" run "T" "M"
called terminal-notifier || fail "a Herdr session no client shows (detached): no banner"
HERDR_ENV=1 STUB_IDLE=5 STUB_LOCKED=Yes AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "screen locked: no banner"
HERDR_ENV=1 STUB_IDLE=120 AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "idle 2 min: no banner"
HERDR_ENV=1 STUB_IDLE=5 STUB_PROBE_FAIL=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "a failed probe: no banner"
pass "another app in front, a session agents can't place (detached Herdr), a locked screen, 2 min idle or a failed probe: the banner, as before"

HERDR_ENV=1 STUB_IDLE=5 TUIDEV_NOTIFY_BANNER=always AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "TUIDEV_NOTIFY_BANNER=always: no banner"
HERDR_ENV=1 STUB_IDLE=5 TUIDEV_NOTIFY_PRESENT_IDLE=0 AGENTS_OUT="$GHOSTTY" run "T" "M"
called terminal-notifier || fail "TUIDEV_NOTIFY_PRESENT_IDLE=0: no banner"
HERDR_ENV=1 STUB_IDLE=200 TUIDEV_NOTIFY_PRESENT_IDLE=300 AGENTS_OUT="$GHOSTTY" run "T" "M"
! called terminal-notifier || fail "TUIDEV_NOTIFY_PRESENT_IDLE=300, idle 200 s: a banner"
pass "TUIDEV_NOTIFY_BANNER=always and TUIDEV_NOTIFY_PRESENT_IDLE=0 keep the banner; the idle limit is configurable"

# --- The hook's own message ----------------------------------------------------------------
if [[ -n "$JQ" ]]; then
    printf '%s' '{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission to use Bash"}' > "$tmp/hook.json"
    STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/p HERDR_ENV=1 AGENTS_OUT="$GHOSTTY" run "Claude Code" "Needs your approval" "Permission"
    quiet "hook message"
    [[ "$(log herdr)" == $'notification\nshow\nClaude Code\n--body\nPermission: Claude needs your permission to use Bash' ]] || fail "toast body: $(log herdr)"
    [[ "$(arg -message)" == "Claude needs your permission to use Bash" ]] || fail "banner message: $(arg -message)"
    STDIN="$tmp/hook.json" AGENTS_OUT="$GHOSTTY" run "T" "M"
    [[ "$(arg -message)" == M ]] || fail "stdin read outside a Claude Code hook: $(arg -message)"
    printf '%s' '{"message": 42}' > "$tmp/hook.json"
    STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/p AGENTS_OUT="$GHOSTTY" run "T" "M"
    [[ "$(arg -message)" == M ]] || fail "a non-string message: $(arg -message)"
    printf '%s' 'not json "message"' > "$tmp/hook.json"
    STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/p AGENTS_OUT="$GHOSTTY" run "T" "M"
    [[ "$(arg -message)" == M ]] || fail "not JSON: $(arg -message)"
    pass "under a Claude Code hook, its JSON message replaces the fixed one (toast and banner); any other stdin, or anything else, keeps it"
else
    echo "SKIP: no jq: the hook-message test not run"
fi

# A tmux server started over ssh keeps SSH_CONNECTION in its panes after you
# attach at the Mac: agents finding the session in a terminal app here wins.
TMUX=/tmp/x,1,0 SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22" AGENTS_OUT="$GHOSTTY" run "T" "M"
if ! called tmux || [[ "$(arg -execute)" != "$CLICK" ]]; then fail "stale SSH_CONNECTION, attached locally: no banner: $(log terminal-notifier)"; fi
[[ "$(log agents)" =~ ^root-of$'\n'[0-9]+$ ]] || fail "agents asked more than once: $(log agents)"
pass "a session agents finds in a terminal app on this Mac is local, whatever SSH_CONNECTION says (asked once)"

STUB_UNAME=Linux TMUX=/tmp/x,1,0 run "T" "M"
if ! called tmux || called notify-send || called terminal-notifier; then fail "Linux in tmux: tmux only"; fi
STUB_UNAME=Linux run "T" "M" "S"
if [[ "$(log notify-send)" != $'--app-name=T\nT\nS: M' ]] || called terminal-notifier; then fail "Linux desktop: $(log notify-send)"; fi
rm "$tmp/bin/notify-send"
STUB_UNAME=Linux NTFY_URL=https://ntfy.example/topic run "T" "M"
[[ "$(log curl)" == *"Title: T"$'\n--data-raw\nM\n'"https://ntfy.example/topic" ]] || fail "ntfy: $(log curl)"
stub notify-send 'exit 0'
pass "Linux unchanged: Herdr or tmux, else notify-send, else ntfy"

# --- No desktop session: no banner, no wait for one, ntfy next ----------------------------
# An SSH-only account on a Mac: terminal-notifier would wait out its timeout
# and pass for a banner, so ntfy never pushed.
STUB_NOGUI=1 NTFY_URL=https://ntfy.example/topic run "T" "M"
if called terminal-notifier || called osascript; then fail "a banner tried on a Mac with no desktop session"; fi
[[ "$(log curl)" == *"https://ntfy.example/topic" ]] || fail "no desktop session on a Mac: no ntfy push: $(log curl)"
[[ "$(log launchctl)" == print$'\n'gui/* ]] || fail "launchctl asked: $(log launchctl)"
STUB_NOGUI=1 run "T" "M"
if called terminal-notifier || called osascript || called curl; then fail "no desktop session, no ntfy: something shown"; fi
[[ "$(cat "$tmp/rc")" == 0 && ! -s "$tmp/out" ]] || fail "no desktop session: not silent"
STUB_NOGUI=1 TMUX=/tmp/x,1,0 NTFY_URL=https://ntfy.example/topic run "T" "M"
if ! called tmux || called terminal-notifier || called osascript || called curl; then fail "no desktop session in tmux: tmux alone"; fi
run "T" "M"
called terminal-notifier || fail "a desktop session: no banner"
state_nd="$tmp/nd-state"; mkdir -p "$state_nd/tuidev/agents"
STUB_NOGUI=1 XDG_STATE_HOME="$state_nd" run "T" "M" "S"
[[ "$(tail -1 "$state_nd/tuidev/agents/notify.tsv" | cut -f4-6)" == $'S\tnone\tnodesktop' ]] || fail "no desktop session: logged as $(tail -1 "$state_nd/tuidev/agents/notify.tsv")"
pass "a Mac account with no desktop session: no terminal-notifier or osascript, ntfy when set, tmux alone in tmux, logged as nodesktop"

STUB_UNAME=Linux STUB_DISPLAY="" NTFY_URL=https://ntfy.example/topic run "T" "M"
if called notify-send || called launchctl; then fail "notify-send on a headless Linux box"; fi
[[ "$(log curl)" == *"https://ntfy.example/topic" ]] || fail "headless Linux: no ntfy push: $(log curl)"
STUB_UNAME=Linux STUB_DISPLAY="" run "T" "M"
if called notify-send || called curl; then fail "headless Linux, no ntfy: something shown"; fi
pass "a Linux box with no DISPLAY or WAYLAND_DISPLAY: no notify-send, ntfy when set"

# --- Silent, exit 0, bounded --------------------------------------------------------------
for s in terminal-notifier osascript agents herdr tmux notify-send curl; do
    stub "$s" 'echo "noise on stdout"; echo "noise on stderr" >&2; exit 3'
done
for u in Darwin Linux; do
    STUB_UNAME=$u TMUX=/tmp/x,1,0 HERDR_ENV=1 NTFY_URL=https://ntfy.example/t run "T" "M"
    quiet "everything fails ($u)"
done
run; quiet "no arguments"; ! called terminal-notifier || fail "notified with no message"
run "T"; quiet "no message"
stub terminal-notifier "$TN_BODY"
stub osascript 'exit 0'
stub agents 'printf "%s" "${AGENTS_OUT-}"; [[ -n "${AGENTS_OUT-}" ]]'
# The stub hangs for a minute: the hook coming back well inside that, with
# the notifier gone, is the 5 s cut-off at work, however loaded the machine.
rm -f "$tmp/tn.pid"; start=$SECONDS
TN_HANG=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "terminal-notifier hangs"
[[ $((SECONDS - start)) -lt 40 ]] || fail "a hung terminal-notifier held the hook $((SECONDS - start)) s (its stub sleeps 60)"
tn_pid="$(cat "$tmp/tn.pid" 2>/dev/null)"
[[ -n "$tn_pid" ]] || fail "the hung terminal-notifier stub never ran"
gone "$tn_pid" || fail "the hung terminal-notifier ($tn_pid) outlived the hook"
! called osascript || fail "osascript after terminal-notifier timed out: a second banner"
pass "prints nothing and exits 0 whatever fails; a hung notifier is cut off (and killed), with no second banner"

# --- The notification log (notify.tsv, for agents report --view waits) -------------------
for s in tmux notify-send curl; do stub "$s" 'exit 0'; done   # working again
herdr_stub
state="$tmp/home/.local/state"
ntsv="$state/tuidev/agents/notify.tsv"
# nlast — the log's last line; nlines — how many it has.
nlast() { tail -1 "$ntsv" 2>/dev/null; }
nlines() { if [[ -f "$ntsv" ]]; then grep -c . "$ntsv"; else echo 0; fi; }
CLAUDE_PROJECT_DIR=/Users/NAME/code/billing AGENTS_OUT="$GHOSTTY" run "Claude Code" "Needs your approval" "Permission"
quiet "no data directory"
[[ ! -e "$state" ]] || fail "notify.sh created $(find "$state" | tr '\n' ' ')without the monitoring pack's data directory"
mkdir -p "$state/tuidev/agents"
before=$(date +%s)
CLAUDE_PROJECT_DIR=/Users/NAME/code/billing AGENTS_OUT="$GHOSTTY" run "Claude Code" "Needs your approval" "Permission"
quiet "a logged notification"
IFS=$'\t' read -r ts tok proj kind chans skip extra <<<"$(nlast)"
[[ "$ts" =~ ^[0-9]+$ && $ts -ge $before && $ts -le $(( $(date +%s) + 1 )) ]] || fail "log epoch: $(nlast)"
[[ "$tok|$proj|$kind|$chans|$skip|${extra:-}" == "$TOK|billing|Permission|banner|-|" ]] || fail "log line: $(nlast)"
if [[ "$(uname)" == Darwin ]]; then m="$(stat -f %Lp "$ntsv")"; else m="$(stat -c %a "$ntsv")"; fi
[[ "$m" == 600 ]] || fail "notify.tsv mode $m"
HERDR_ENV=1 STUB_IDLE=5 AGENTS_OUT="$GHOSTTY" run "Claude Code" "M" "Idle"
[[ "$(nlast | cut -f2,4-6)" == "$TOK"$'\tIdle\therdr\tpresent' ]] || fail "at the Mac in Herdr: $(nlast)"
HERDR_ENV=1 SSH_CONNECTION="10.0.0.1 1 10.0.0.2 22" run "T" "M"
[[ "$(nlast | cut -f2,4-6)" == $'-\t-\therdr\tremote' ]] || fail "over ssh, no session, no subtitle: $(nlast)"
TMUX=/tmp/x,1,0 AGENTS_OUT="$GHOSTTY" run "T" "M" "Agent Teams"
[[ "$(nlast | cut -f4-6)" == $'Agent Teams\ttmux,banner\t-' ]] || fail "tmux and a banner: $(nlast)"
TN="" run "T" "M"
[[ "$(nlast | cut -f5)" == osascript ]] || fail "osascript: $(nlast)"
STUB_UNAME=Linux run "T" "M"
[[ "$(nlast | cut -f5)" == notify-send ]] || fail "Linux desktop: $(nlast)"
stub osascript 'exit 3'; rm "$tmp/bin/notify-send"
TN_FAIL=1 run "T" "M"
[[ "$(nlast | cut -f5,6)" == $'none\t-' ]] || fail "nothing worked: $(nlast)"
stub osascript 'exit 0'; stub notify-send 'exit 0'
[[ "$(nlines)" == 7 ]] || fail "one line per notification: $(nlines)"
pass "notify.tsv: one line per notification (session, project, kind, channels, why the banner was skipped), only once the data directory exists"

CLAUDE_PROJECT_DIR=$'/Users/NAME/code/repo/.claude/worktrees/feat\tx' run "T" "M" $'Perm\tis\nsion'
IFS=$'\t' read -r _ _ proj kind chans skip extra <<<"$(nlast)"
[[ "$proj|$kind|${extra:-}" == "repo/feat x|Perm is sion|" && "$(grep -c . "$ntsv")" == 8 ]] || fail "control characters in a field: $(tail -2 "$ntsv")"
CLAUDE_PROJECT_DIR=/Users/NAME/code/app/ run "T" "M" "$(printf 'x%.0s' $(seq 1 120))"
[[ "$(nlast | cut -f3)" == app && "$(nlast | cut -f4)" == "$(printf 'x%.0s' $(seq 1 80))" ]] || fail "a long subtitle, a trailing slash: $(nlast)"
run "T" "M" "   "
[[ "$(nlast | cut -f4)" == - ]] || fail "a blank subtitle: $(nlast)"
run; run "T"
[[ "$(nlines)" == 10 ]] || fail "logged a call that showed nothing"
pass "notify.tsv fields: control characters as spaces, at most 80 characters, blank as -"

AGENTS_HISTORY=0 run "T" "M"
mkdir -p "$tmp/home/.config"
printf '# history\n  AGENTS_HISTORY="0"  # off\n' > "$tmp/home/.config/agents.conf"
run "T" "M"
[[ "$(nlines)" == 10 ]] || fail "logged with AGENTS_HISTORY=0: $(nlast)"
AGENTS_HISTORY=1 run "T" "M"
[[ "$(nlines)" == 11 ]] || fail "the environment's AGENTS_HISTORY=1 does not win over agents.conf"
printf 'AGENTS_HISTORY=1\nAGENTS_HISTORY=0\n' > "$tmp/conf"
AGENTS_CONF="$tmp/conf" run "T" "M"
[[ "$(nlines)" == 12 ]] || fail "AGENTS_CONF: the first AGENTS_HISTORY line wins, as agents reads it"
rm "$tmp/home/.config/agents.conf"
mkdir -p "$tmp/xdg/tuidev/agents" "$tmp/own"
XDG_STATE_HOME="$tmp/xdg" run "T" "M"
AGENTS_DATA_DIR="$tmp/own" run "T" "M"
[[ "$(nlines)" == 12 && -s "$tmp/xdg/tuidev/agents/notify.tsv" && -s "$tmp/own/notify.tsv" ]] || fail "XDG_STATE_HOME or AGENTS_DATA_DIR not followed"
chmod 500 "$state/tuidev/agents"
run "T" "M"; quiet "a data directory it can't write"
chmod 700 "$state/tuidev/agents"
rm -rf "$state" "$tmp/xdg" "$tmp/own"
pass "notify.tsv: off with AGENTS_HISTORY=0 (environment, then agents.conf); XDG_STATE_HOME and AGENTS_DATA_DIR as agents resolves them; silent when it can't write"

# --- Its project: two sessions' notifications can be told apart ---------------------------
unset NAMED
CLAUDE_PROJECT_DIR=/Users/NAME/code/billing AGENTS_OUT="$GHOSTTY" run "Claude Code" "Needs your approval" "Permission"
[[ "$(arg -title)" == "Claude Code" && "$(arg -subtitle)" == "Permission in billing" && "$(arg -message)" == "Needs your approval" ]] \
    || fail "the banner does not name the project: $(log terminal-notifier)"
CLAUDE_PROJECT_DIR=/Users/NAME/code/billing/.claude/worktrees/fix-tax run "Claude Code" "Waiting for your input" "Idle"
[[ "$(arg -subtitle)" == "Idle in billing/fix-tax" ]] || fail "a worktree's banner: $(arg -subtitle)"
CLAUDE_PROJECT_DIR=/Users/NAME/code/billing run "Claude Code" "Task completed"
[[ "$(arg -subtitle)" == billing ]] || fail "with no subtitle the project is the subtitle: $(arg -subtitle)"
# Without CLAUDE_PROJECT_DIR (Codex's notify, a script of yours) it is the
# working directory's name.
mkdir -p "$tmp/code/shop"
( cd "$tmp/code/shop" && run "Codex CLI" "Turn complete" "Done" )
[[ "$(arg -subtitle)" == "Done in shop" ]] || fail "the working directory's project: $(arg -subtitle)"
# The channels with no subtitle field carry it in front of the message.
CLAUDE_PROJECT_DIR=/Users/NAME/code/billing HERDR_ENV=1 STUB_IDLE=1 run "Claude Code" "Needs your approval" "Permission"
[[ "$(log herdr)" == $'notification\nshow\nClaude Code\n--body\nPermission in billing: Needs your approval' ]] || fail "the toast does not name the project: $(log herdr)"
CLAUDE_PROJECT_DIR=/Users/NAME/code/billing TN="" run "Claude Code" "Needs your approval" "Permission"
[[ "$(log osascript)" == *$'Claude Code\nNeeds your approval\nPermission in billing\nGlass' ]] || fail "osascript's banner does not name the project: $(log osascript)"
# TUIDEV_NOTIFY_PROJECT: another name, or none (tuidev's own "update").
NAMED="the shop" CLAUDE_PROJECT_DIR=/Users/NAME/code/billing run "T" "M" "Permission"
[[ "$(arg -subtitle)" == "Permission in the shop" ]] || fail "TUIDEV_NOTIFY_PROJECT names it: $(arg -subtitle)"
NAMED="" CLAUDE_PROJECT_DIR=/Users/NAME/code/billing run "tuidev" "9.9.9 is out" "Update"
[[ "$(arg -subtitle)" == Update ]] || fail "an empty TUIDEV_NOTIFY_PROJECT names none: $(arg -subtitle)"
NAMED=$'a\tb\nc' run "T" "M" "S"
[[ "$(arg -subtitle)" == "S in a b c" ]] || fail "control characters in a project's name: $(arg -subtitle)"
grep -q 'TUIDEV_NOTIFY_PROJECT="" "$HOME/.local/bin/notify.sh" "tuidev"' "$REPO_DIR/bin/tuidev" || fail "tuidev's update notification would name the directory it ran in"
# The log's kind stays the subtitle as passed: the waits report counts by it.
mkdir -p "$state/tuidev/agents"
CLAUDE_PROJECT_DIR=/Users/NAME/code/billing run "Claude Code" "Needs your approval" "Permission"
[[ "$(nlast | cut -f3,4)" == $'billing\tPermission' ]] || fail "the log's project and kind: $(nlast)"
pass "a notification names its session's project after the subtitle, on every channel; TUIDEV_NOTIFY_PROJECT names another or none"
NAMED=""

# --- Volume: kinds turned off, quiet hours ------------------------------------------------
stub date 'if [[ "$1" == +%H%M && -n "$STUB_HHMM" ]]; then echo "$STUB_HHMM"; else exec /bin/date "$@"; fi'
# shown — did the last run show anything, on any channel, or log it?
shown() { called terminal-notifier || called osascript || called herdr || called tmux || called notify-send || called curl; }
n0="$(nlines)"
AGENTS_NOTIFY_OFF="idle teammate" run "Claude Code" "Waiting for your input" "Idle"
if shown; then fail "a kind turned off was shown"; fi
quiet "a kind turned off"
AGENTS_NOTIFY_OFF="idle teammate" HERDR_ENV=1 TMUX=x NTFY_URL=https://ntfy.invalid/t run "Claude Code" "Teammate idle" "Agent Teams"
if shown; then fail "a kind turned off was shown in the terminal or pushed"; fi
[[ "$(nlines)" == "$n0" ]] || fail "a silenced notification was logged: $(nlast)"
AGENTS_NOTIFY_OFF="idle teammate" run "Claude Code" "Needs your approval" "Permission"
called terminal-notifier && [[ "$(nlines)" == $((n0 + 1)) ]] || fail "a kind that is not off was not shown"
for pair in "permission:Permission" "idle:Idle" "teammate:Agent Teams" "done:Done" "update:Update"; do
    AGENTS_NOTIFY_OFF="${pair%%:*}" run "T" "M" "${pair#*:}"
    if shown; then fail "AGENTS_NOTIFY_OFF=${pair%%:*} still shows '${pair#*:}'"; fi
    AGENTS_NOTIFY_OFF="cleanup memory" run "T" "M" "${pair#*:}"
    called terminal-notifier || fail "other kinds off silenced '${pair#*:}'"
done
AGENTS_NOTIFY_OFF="permission idle teammate done update" run "Build" "Tests passed" "CI"
called terminal-notifier || fail "a subtitle of your own was taken for a kind"
if [[ -n "$JQ" ]]; then
    # The hook's own type decides: a dialog to answer is a permission prompt,
    # whatever subtitle the hook entry passes.
    printf '{"session_id":"s1","notification_type":"elicitation_dialog","message":"A server asks"}' > "$tmp/hook.json"
    AGENTS_NOTIFY_OFF=idle STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/p run "Claude Code" "Waiting for your input" "Idle"
    called terminal-notifier || fail "a dialog to answer was silenced as idle"
    AGENTS_NOTIFY_OFF=permission STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/p run "Claude Code" "Waiting for your input" "Idle"
    if shown; then fail "a dialog to answer is not a permission prompt"; fi
fi
# Quiet hours: from the start up to the end, past midnight.
for t in 2200 2359 0000 0659; do
    AGENTS_NOTIFY_QUIET=22:00-07:00 STUB_HHMM="$t" run "Claude Code" "Needs your approval" "Permission"
    if shown; then fail "shown at $t inside 22:00-07:00"; fi
    quiet "quiet hours at $t"
done
for t in 0700 1200 2159; do
    AGENTS_NOTIFY_QUIET=22:00-07:00 STUB_HHMM="$t" run "Claude Code" "Needs your approval" "Permission"
    called terminal-notifier || fail "not shown at $t outside 22:00-07:00"
done
AGENTS_NOTIFY_QUIET=09:00-17:00 STUB_HHMM=1200 run "T" "M"
if shown; then fail "shown at noon inside 09:00-17:00"; fi
AGENTS_NOTIFY_QUIET=09:00-17:00 STUB_HHMM=0859 run "T" "M"
called terminal-notifier || fail "not shown before 09:00-17:00"
for bad in 22:00 25:00-07:00 "22:00-07:00; touch $tmp/pwned" 08:00-08:00 junk; do
    AGENTS_NOTIFY_QUIET="$bad" STUB_HHMM=0800 run "T" "M"
    called terminal-notifier || fail "a malformed window ('$bad') silenced a notification"
done
[[ ! -e "$tmp/pwned" ]] || fail "a quiet window was evaluated"
# From agents.conf, where agents reads them; the environment wins.
printf '# volume\nAGENTS_NOTIFY_QUIET=junk\n  AGENTS_NOTIFY_QUIET="22:00-07:00"  # nights\nAGENTS_NOTIFY_OFF=idle\n' > "$tmp/conf"
AGENTS_CONF="$tmp/conf" STUB_HHMM=2300 run "Claude Code" "Needs your approval" "Permission"
if shown; then fail "agents.conf's quiet hours not followed"; fi
AGENTS_CONF="$tmp/conf" STUB_HHMM=1200 run "Claude Code" "Waiting for your input" "Idle"
if shown; then fail "agents.conf's AGENTS_NOTIFY_OFF not followed"; fi
AGENTS_CONF="$tmp/conf" AGENTS_NOTIFY_QUIET="" AGENTS_NOTIFY_OFF="" STUB_HHMM=2300 run "Claude Code" "Waiting for your input" "Idle"
called terminal-notifier || fail "the environment's empty settings do not win over agents.conf"
[[ "$(nlines)" == $((n0 + 1 + 5 + 1 + ${JQ:+1} + 3 + 1 + 5 + 1)) ]] || fail "what was shown is logged, what was silenced is not: $(nlines) lines from $n0"
rm -f "$tmp/bin/date" "$tmp/conf"
rm -rf "$state"
pass "AGENTS_NOTIFY_OFF silences a kind and AGENTS_NOTIFY_QUIET the hours, on every channel and in the log, from the environment or agents.conf"

# --- A terminal-notifier that fails -------------------------------------------------------
# osascript's banner (Script Editor's: a click goes nowhere) is the fallback
# only when nothing else showed the notification: never on top of a Herdr
# toast. tmux's status line is silent and brief, so tmux alone still gets it.
mkdir -p "$state/tuidev/agents"
HERDR_ENV=1 TN_FAIL=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "a Herdr toast, terminal-notifier fails"
if ! called herdr || ! called terminal-notifier || called osascript; then fail "a Herdr toast, terminal-notifier failing: osascript's banner on top of the toast"; fi
[[ "$(nlast | cut -f5,6)" == $'herdr\t-' ]] || fail "a Herdr toast, terminal-notifier failing: $(nlast)"
HERDR_ENV=1 TN="" AGENTS_OUT="$GHOSTTY" run "T" "M"
if ! called herdr || called osascript; then fail "a Herdr toast, no terminal-notifier: osascript's banner on top of the toast"; fi
[[ "$(nlast | cut -f5)" == herdr ]] || fail "a Herdr toast, no terminal-notifier: $(nlast)"
TN_FAIL=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
called osascript || fail "nothing else showed it, terminal-notifier failing: no osascript"
[[ "$(nlast | cut -f5)" == osascript ]] || fail "terminal-notifier failing: $(nlast)"
TMUX=/tmp/x,1,0 TN_FAIL=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
if ! called tmux || ! called osascript; then fail "tmux alone, terminal-notifier failing: no osascript"; fi
[[ "$(nlast | cut -f5)" == tmux,osascript ]] || fail "tmux, terminal-notifier failing: $(nlast)"
TMUX=/tmp/x,1,0 TN="" run "T" "M"
[[ "$(nlast | cut -f5)" == tmux,osascript ]] || fail "tmux, no terminal-notifier: $(nlast)"
rm -rf "$state"
pass "terminal-notifier failing or missing: no osascript on top of a Herdr toast (logged as herdr); with nothing else, or tmux alone, osascript"

# The failure is recorded for tuidev check: run/notifier.fail under tuidev's
# state directory, which notify.sh never creates.
sd="$tmp/home/.config/tuidev"; nf="$sd/run/notifier.fail"
# beside — what run/ holds, one name after another.
beside() { find "$sd/run" -mindepth 1 -exec basename {} \; | LC_ALL=C sort | tr '\n' ' '; }
MSG="Claude needs your permission to use Bash"
[[ ! -e "$sd" ]] || fail "notify.sh created tuidev's state directory: $(find "$sd" | tr '\n' ' ')"
mkdir -p "$sd"
before=$(date +%s)
# As terminal-notifier 3.1.0 answers when macOS has its notifications off:
# status 3, the reason on stdout, nothing on stderr.
TN_RC=3 TN_OUT=$'\nNotifications are turned off for this application.\nEnable them in System Settings > Notifications' \
    AGENTS_OUT="$GHOSTTY" run "Claude Code" "$MSG" "Permission"
quiet "a recorded failure"
IFS=$'\t' read -r ts rc err out extra < "$nf" || fail "no state file after a failure: $(find "$sd" | tr '\n' ' ')"
[[ "$ts" =~ ^[0-9]+$ && $ts -ge $before && $ts -le $(( $(date +%s) + 1 )) ]] || fail "state epoch: $(cat "$nf")"
[[ "$rc|$err|$out|${extra:-}" == "3|-|Notifications are turned off for this application.|" && "$(grep -c . "$nf")" == 1 ]] || fail "state line: $(cat "$nf")"
if [[ "$(uname)" == Darwin ]]; then m="$(stat -f %Lp "$nf")"; else m="$(stat -c %a "$nf")"; fi
[[ "$m" == 600 ]] || fail "notifier.fail mode $m"
[[ "$(beside)" == "notifier.fail " ]] || fail "left beside the state file: $(beside)"
called osascript || fail "a recorded failure still falls back to osascript"
# stderr comes first; control characters become spaces, a long line is cut,
# and a line that repeats the message is dropped.
TN_FAIL=1 TN_ERR=$'sandbox\tfailed\x01: Operation not permitted\nConnection invalid' TN_OUT="$(printf 'x%.0s' $(seq 1 300))" run "Claude Code" "$MSG"
IFS=$'\t' read -r _ rc err out extra < "$nf"
[[ "$rc|$err|$out|${extra:-}" == "1|sandbox failed : Operation not permitted|$(printf 'x%.0s' $(seq 1 160))|" ]] || fail "state fields: $(cat "$nf")"
TN_RC=2 TN_ERR="terminal-notifier: could not post \"$MSG\"" TN_OUT="$(printf 'x%.0s' $(seq 1 150)) -message \[$MSG" run "Claude Code" "$MSG"
[[ "$(cut -f2- "$nf")" == $'2\t-\t-' ]] || fail "the message reached the state file: $(cat "$nf")"
if [[ -n "$JQ" ]]; then
    printf '%s' '{"message":"Claude wants to run rm -rf build"}' > "$tmp/hook.json"
    STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/p TN_FAIL=1 TN_ERR="bad value: Claude wants to run rm -rf build" run "Claude Code" "Needs your approval"
    [[ "$(cut -f2- "$nf")" == $'1\t-\t-' ]] || fail "the hook's own message reached the state file: $(cat "$nf")"
fi
pass "terminal-notifier failing: its exit status and the first line of its stderr and stdout are recorded (bounded, no control characters, never the message)"

# A timeout is not a failure: the record stays as it is, and no osascript.
cp "$nf" "$tmp/nf.before"
TN_HANG=1 AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "terminal-notifier hangs, a failure on record"
cmp -s "$nf" "$tmp/nf.before" || fail "a timeout changed the state file: $(cat "$nf")"
! called osascript || fail "osascript after terminal-notifier timed out"
[[ "$(beside)" == "notifier.fail " ]] || fail "a timeout left files: $(beside)"
# The next banner it posts clears the record; so does finding none installed.
AGENTS_OUT="$GHOSTTY" run "T" "M"
quiet "a banner after a failure"
[[ ! -e "$nf" && -z "$(beside)" ]] || fail "a posted banner left the failure on record: $(beside)"
TN_FAIL=1 run "T" "M"; [[ -s "$nf" ]] || fail "no state file"
TN="" run "T" "M"
[[ ! -e "$nf" ]] || fail "no terminal-notifier, and its failure still on record"
TN_HANG=1 run "T" "M"
[[ -z "$(beside)" ]] || fail "a timeout recorded a failure: $(beside)"
TN_FAIL=1 STUB_UNAME=Linux run "T" "M"
[[ -z "$(beside)" ]] || fail "a failure recorded on Linux, where terminal-notifier is never called"
pass "a timeout (124) leaves the record alone and shows no second banner; the next posted banner, or no terminal-notifier, removes it"

# TUIDEV_STATE_DIR and XDG_CONFIG_HOME say where; a directory it can't write
# costs the record, never the banner.
mkdir -p "$tmp/sd2" "$tmp/xdgc/tuidev"
TUIDEV_STATE_DIR="$tmp/sd2" TN_FAIL=1 run "T" "M"
XDG_CONFIG_HOME="$tmp/xdgc" TN_FAIL=1 run "T" "M"
[[ -s "$tmp/sd2/run/notifier.fail" && -s "$tmp/xdgc/tuidev/run/notifier.fail" && ! -e "$nf" ]] || fail "TUIDEV_STATE_DIR or XDG_CONFIG_HOME not followed"
chmod 500 "$sd/run"
AGENTS_OUT="$GHOSTTY" run "T" "M"; quiet "a run directory it can't write"
[[ "$(arg -execute)" == "$CLICK" ]] || fail "a run directory it can't write: no banner: $(log terminal-notifier)"
TN_FAIL=1 run "T" "M"; quiet "a failure it can't record"
called osascript || fail "a failure it can't record: no osascript"
chmod 700 "$sd/run"; rmdir "$sd/run"; chmod 500 "$sd"
run "T" "M"; quiet "a state directory it can't write"
called terminal-notifier || fail "a state directory it can't write: no banner"
chmod 700 "$sd"
rm -rf "$sd" "$tmp/sd2" "$tmp/xdgc"
pass "the record follows TUIDEV_STATE_DIR, then XDG_CONFIG_HOME; where it can't be written the banner is posted all the same"

# --- The helpers notify.sh shares with lib/agents -----------------------------------------
# helper FILE NAME — define the function NAME as FILE has it.
helper() {
    local prog="/^$2() {/,/^}/p"   # a variable: bash 3.2 misparses the braces inside "$( )"
    eval "$(sed -n "$prog" "$1")"
    declare -F "$2" >/dev/null || fail "no $2 in $1"
}
helper "$NOTIFY" with_timeout
helper "$NOTIFY" tn_text
helper "$REPO_DIR/lib/agents/util.sh" _agents_timeout
helper "$REPO_DIR/lib/agents/notify.sh" _agents_tn_text
mkdir -p "$tmp/sleep"
# shellcheck disable=SC2016  # the stub's own $$ and $@
printf '#!/bin/bash\necho $$ >> "%s"\nexec /bin/sleep "$@"\n' "$tmp/sleep.pids" > "$tmp/sleep/sleep"
chmod +x "$tmp/sleep/sleep"
for to in with_timeout _agents_timeout; do
    # A grandchild (here a sleep a shell started) holds the $( ) pipe open:
    # it is killed with the rest, and the timeout says 124.
    start=$SECONDS; rc=0
    out="$("$to" 1 bash -c 'echo started; sleep 60 & wait')" || rc=$?
    [[ $rc == 124 && "$out" == started && $((SECONDS - start)) -lt 30 ]] \
        || fail "$to: a grandchild outlived the timeout: rc $rc, '$out', $((SECONDS - start)) s"
    # A command that ends first (once the watcher's sleep runs) takes that
    # sleep with it.
    : > "$tmp/sleep.pids"; rc=0
    ( PATH="$tmp/sleep:$PATH"; "$to" 30 bash -c 'for _ in $(seq 400); do [ -s "$1" ] && break; /bin/sleep 0.05; done
        echo out; echo err >&2; exit 7' _ "$tmp/sleep.pids" ) > "$tmp/to.out" 2>&1 || rc=$?
    [[ $rc == 7 && "$(cat "$tmp/to.out")" == $'out\nerr' ]] || fail "$to: status or output: rc $rc, $(cat "$tmp/to.out")"
    pid="$(head -1 "$tmp/sleep.pids")"
    if [[ -z "$pid" ]] || ! gone "$pid"; then fail "$to: the watcher's sleep ($pid) outlived the command"; fi
    # Killed: 124, with nothing from bash about it.
    rc=0; out="$("$to" 1 sleep 60 2>&1)" || rc=$?
    [[ $rc == 124 && -z "$out" ]] || fail "$to: a killed command: rc $rc, '$out'"
done
pass "the timeout (notify.sh's and lib/agents'): kills grandchildren, takes its watcher's sleep along, 124 when it fired"
for m in '[x' '(x' '{x' '<x' '"x' "'x" '-x' 'x [y' '' 'plain'; do
    [[ "$(tn_text "$m")" == "$(_agents_tn_text "$m")" ]] || fail "notify.sh and lib/agents escape '$m' differently"
done
pass "notify.sh and lib/agents escape terminal-notifier text the same way"
helper "$NOTIFY" project_of
for d in /Users/NAME/code/app /Users/NAME/code/app/ /x/repo/.claude/worktrees/feat /x/repo/.claude/worktrees/feat/sub "$tmp/home" / ""; do
    want="$(HOME="$tmp/home" AGENTS_CONF=/nonexistent bash -c '. "$1"; agents_project "$2"' _ "$REPO_DIR/bin/agents" "$d")"
    [[ "$(HOME="$tmp/home" project_of "$d")" == "$want" ]] || fail "project of '$d': $(HOME="$tmp/home" project_of "$d"), agents says $want"
done
pass "notify.sh names a project as agents does (a worktree as REPO/NAME, \$HOME as ~)"
# Quiet hours: the window is read the same way by agents (its own banners).
helper "$NOTIFY" quiet_now
helper "$REPO_DIR/lib/agents/notify.sh" _agents_quiet_now
for w in 22:00-07:00 09:00-17:00 00:00-00:01 23:59-00:00 08:00-08:00 7:00-9:00 22:00 "" junk; do
    for t in 0000 0001 0659 0700 0859 0900 1200 1659 1700 2159 2200 2359 2400 900 ""; do
        a=0; quiet_now "$w" "$t" || a=1
        b=0; _agents_quiet_now "$w" "$t" || b=1
        [[ $a == "$b" ]] || fail "notify.sh and lib/agents read '$w' at '$t' differently"
    done
done
if ! quiet_now 22:00-07:00 0300 || quiet_now 22:00-07:00 0700 || ! quiet_now 23:59-00:00 2359 || quiet_now 08:00-08:00 0800; then fail "quiet_now"; fi
pass "notify.sh and lib/agents read a quiet window the same way (past midnight, the end not included)"

# --- A session that waits for its own background command (--turn-end) --------------------
# Claude Code's idle notification comes a minute after every turn end, also
# while a background command the session started still runs. The Stop hook
# (`notify.sh --turn-end`) notes those from its background_tasks; the idle
# notification is then held back: nothing shown, nothing logged.
if [[ -n "$JQ" ]]; then
    stub terminal-notifier "$TN_BODY"; stub osascript 'exit 0'; herdr_stub
    # A held notification waits for its hold to run out (held_later): here a
    # wait of minutes ends at once, so no test leaves one behind.
    printf '#!/bin/bash\n[[ "${1%%%%.*}" -le 100 ]] || exit 1\nexec /bin/sleep "$@"\n' > "$tmp/bin/sleep"; chmod +x "$tmp/bin/sleep"
    bs="$tmp/bgstate"; mkdir -p "$bs"
    SID=11111111-2222-3333-4444-555555555555
    note="$bs/run/bgwait/$SID"
    # stop_json LAST_MESSAGE [TYPE:ID...] — a Stop hook's JSON with those tasks in flight.
    stop_json() {
        local msg="$1" t tasks="[]"; shift
        for t in "$@"; do
            tasks="$(jq -c --arg t "${t%%:*}" --arg i "${t#*:}" '. + [{id: $i, type: $t, status: "running", description: "x", command: "make test"}]' <<<"$tasks")"
        done
        jq -nc --arg s "${STOP_SID-$SID}" --arg m "$msg" --argjson t "$tasks" \
            '{session_id: $s, transcript_path: "/x.jsonl", cwd: "/p", permission_mode: "auto", hook_event_name: "Stop",
              stop_hook_active: false, last_assistant_message: $m, background_tasks: $t, session_crons: []}' > "$tmp/stop.json"
    }
    # note_json TYPE [SESSION_ID] — a Notification hook's JSON.
    note_json() {
        jq -nc --arg t "$1" --arg s "${2-$SID}" '{session_id: $s, cwd: "/p", hook_event_name: "Notification",
            message: "Claude is waiting for your input", notification_type: $t}' > "$tmp/hook.json"
    }
    turn_end() { STDIN="$tmp/stop.json" TUIDEV_STATE_DIR="$bs" run --turn-end; }
    # idle [VAR=VALUE...] — the shipped idle hook's call, in Herdr and tmux, away from the Mac.
    idle() { STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/Users/NAME/code/billing TUIDEV_STATE_DIR="$bs" AGENTS_DATA_DIR="$tmp/bgdata" \
        HERDR_ENV=1 AGENTS_OUT="$GHOSTTY" run "Claude Code" "Waiting for your input" "Idle"; }
    # blines — the lines notify.sh logged (a data directory of this test's own).
    mkdir -p "$tmp/bgdata"
    blines() { if [[ -f "$tmp/bgdata/notify.tsv" ]]; then grep -c . "$tmp/bgdata/notify.tsv"; else echo 0; fi; }
    shown() { called terminal-notifier || called osascript || called herdr || called tmux || called notify-send || called curl; }

    stop_json "Started the build; I will report when it ends." shell:b1task001
    t0="$(date +%s)"; turn_end; t1="$(date +%s)"
    quiet "--turn-end"
    ! shown || fail "--turn-end notified: $(ls "$tmp/log")"
    [[ -f "$note" ]] || fail "--turn-end wrote no note: $(find "$bs" | tr '\n' ' ')"
    { IFS=$'\t' read -r upto at extra; IFS=$'\t' read -r id first; } < "$note"
    [[ "$at" =~ ^[0-9]+$ && $at -ge $t0 && $at -le $t1 && "$upto" == $((at + 300)) && -z "${extra:-}" && "$id|$first" == "b1task001|$at" && "$(grep -c . "$note")" == 2 ]] \
        || fail "the note: $(cat "$note")"
    if [[ "$(uname)" == Darwin ]]; then m="$(stat -f %Lp "$note")"; else m="$(stat -c %a "$note")"; fi
    [[ "$m" == 600 ]] || fail "note mode $m"
    note_json permission_prompt; idle
    [[ "$(blines)" == 1 ]] || fail "a shown notification was not logged: $(blines) lines"
    note_json idle_prompt; idle
    quiet "a held idle notification"
    ! shown || fail "an idle notification shown while the session waits for its own command: $(ls "$tmp/log")"
    [[ "$(blines)" == 1 ]] || fail "a held idle notification was logged: $(tail -1 "$tmp/bgdata/notify.tsv")"
    # Only the idle prompt, only that session: a permission prompt, a
    # question (the same hook entry, the same subtitle), another session's
    # idle prompt and one with no session id all show.
    for t in permission_prompt elicitation_dialog; do
        note_json "$t"; idle
        [[ "$(arg -message)" == "Claude is waiting for your input" && -f "$tmp/log/herdr" ]] || fail "$t held back: $(ls "$tmp/log")"
    done
    note_json idle_prompt 99999999-2222-3333-4444-555555555555; idle
    called terminal-notifier || fail "another session's idle notification held back"
    note_json idle_prompt ""; idle
    called terminal-notifier || fail "an idle notification with no session id held back"
    note_json idle_prompt; STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/p TUIDEV_STATE_DIR="$tmp/elsewhere" run "Claude Code" "Waiting for your input" "Idle"
    called terminal-notifier || fail "an idle notification held back by another state directory's note"
    [[ "$(blines)" == 5 ]] || fail "the shown ones were not all logged: $(blines) lines"
    pass "--turn-end notes the shell tasks in flight; that session's idle notification is held back (nothing shown, nothing logged), never a permission prompt, a question or another session's"

    # The next turn end with nothing of its own in flight removes the note:
    # none, or only what Claude Code already waits for itself (a subagent) or
    # what streams (a monitor); so does a failed turn (StopFailure).
    stop_json "All done." ; turn_end; quiet "--turn-end, nothing in flight"
    [[ ! -e "$note" ]] || fail "a turn end with nothing in flight kept the note"
    note_json idle_prompt; idle
    [[ "$(arg -message)" == "Claude is waiting for your input" && "$(arg -subtitle)" == Idle ]] || fail "the idle notification after the command ended: $(log terminal-notifier)"
    stop_json "Waiting for the reviewer." subagent:a1 monitor:b2mon0001 workflow:w1; turn_end
    [[ ! -e "$note" ]] || fail "a subagent, a monitor or a workflow counted as the session's own command: $(cat "$note")"
    stop_json "Started it." shell:b1task001; turn_end; [[ -f "$note" ]] || fail "no note to remove"
    jq -nc --arg s "$SID" '{session_id: $s, hook_event_name: "StopFailure", error: "rate_limit"}' > "$tmp/stop.json"; turn_end
    quiet "--turn-end, StopFailure"
    [[ ! -e "$note" ]] || fail "a failed turn kept the note"
    # A last message that asks you something is a request, whatever runs.
    for q in "The build runs. Should I also update the docs?" $'Started it.\n\n**Which one: A or B?**\n'; do
        stop_json "Started it." shell:b1task001; turn_end; [[ -f "$note" ]] || fail "no note to remove"
        stop_json "$q" shell:b1task001; turn_end
        [[ ! -e "$note" ]] || fail "a last message that ends in a question kept the note: $q"
    done
    stop_json "Is it done? Not yet: the build runs." shell:b1task001; turn_end
    [[ -f "$note" ]] || fail "a question mid-message counted as asking"
    pass "the note goes when a turn ends with no shell task in flight (a subagent, a monitor and a workflow are not one), when the turn failed, or when the last message ends in a question"

    # A command that has run longer than TUIDEV_NOTIFY_BG_WAIT (a dev server)
    # holds nothing back: a task keeps the turn end that first saw it.
    now="$(date +%s)"
    printf '%s\t%s\nb1task001\t%s\n' "$((now - 400))" "$((now - 700))" "$((now - 700))" > "$note"
    stop_json "Fixed the bug." shell:b1task001; turn_end
    { IFS=$'\t' read -r upto at; IFS=$'\t' read -r id first; } < "$note"
    [[ "$id|$first" == "b1task001|$((now - 700))" && "$upto" == $((now - 100)) ]] || fail "an old task's first-seen time or until: $(cat "$note")"
    note_json idle_prompt; idle
    called terminal-notifier || fail "a 12-minute-old background command held back the idle notification"
    # ... while a new one beside it does, for 5 minutes at most after the turn end.
    stop_json "Started the tests." shell:b1task001 shell:b2task002; turn_end
    { IFS=$'\t' read -r upto at; } < "$note"
    [[ "$upto" == $((at + 300)) && "$(sed -n 2,3p "$note" | cut -f1 | tr '\n' ' ')" == "b1task001 b2task002 " && "$(sed -n 2p "$note" | cut -f2)" == $((now - 700)) ]] \
        || fail "an old and a new task: $(cat "$note")"
    note_json idle_prompt; idle
    ! shown || fail "a new command beside an old one did not hold the idle notification back"
    # The limit is TUIDEV_NOTIFY_BG_WAIT seconds; 0 turns it off.
    rm -f "$note"; stop_json "Started it." shell:b3task003
    TUIDEV_NOTIFY_BG_WAIT=40 turn_end
    { IFS=$'\t' read -r upto at; } < "$note"
    [[ "$upto" == $((at + 40)) ]] || fail "TUIDEV_NOTIFY_BG_WAIT=40: $(cat "$note")"
    TUIDEV_NOTIFY_BG_WAIT=0 turn_end
    [[ ! -e "$note" ]] || fail "TUIDEV_NOTIFY_BG_WAIT=0 kept a note"
    TUIDEV_NOTIFY_BG_WAIT=soon turn_end
    [[ ! -e "$note" ]] || fail "a TUIDEV_NOTIFY_BG_WAIT that is no number wrote a note"
    # A note whose time has passed, or that can't be read as one, holds nothing.
    for bad in "$((now - 1))"$'\t'"$((now - 301))" "soon" ""; do
        printf '%s\nb1task001\t%s\n' "$bad" "$now" > "$note"
        note_json idle_prompt; idle
        called terminal-notifier || fail "a note reading '$bad' held the idle notification back"
    done
    rm -f "$note"
    pass "a command first seen running over TUIDEV_NOTIFY_BG_WAIT seconds ago (600) holds nothing back, a new one does for at most 5 minutes after its turn end; 0 turns it off; a stale or unreadable note counts for nothing"

    # Where the note lives, and what it never does: AGENTS_RUN_DIR, else
    # TUIDEV_STATE_DIR/run, else ~/.config/tuidev/run, only under a state
    # directory that is already there; an id unfit for a file name, no JSON
    # and an empty stdin write nothing. Always quiet, exit 0.
    stop_json "Started it." shell:b1task001
    STDIN="$tmp/stop.json" AGENTS_RUN_DIR="$bs/own/run" run --turn-end; quiet "--turn-end, no state directory"
    [[ ! -e "$bs/own" ]] || fail "--turn-end created a state directory: $(find "$bs/own" | tr '\n' ' ')"
    mkdir -p "$bs/own"
    STDIN="$tmp/stop.json" AGENTS_RUN_DIR="$bs/own/run" TUIDEV_STATE_DIR="$bs" run --turn-end
    [[ -f "$bs/own/run/bgwait/$SID" && ! -e "$note" ]] || fail "AGENTS_RUN_DIR not followed: $(find "$bs" -type f | tr '\n' ' ')"
    note_json idle_prompt; STDIN="$tmp/hook.json" CLAUDE_PROJECT_DIR=/p AGENTS_RUN_DIR="$bs/own/run" run "Claude Code" "Waiting for your input" "Idle"
    ! shown || fail "the note under AGENTS_RUN_DIR did not hold the idle notification back"
    rm -rf "$tmp/home/.config"; STDIN="$tmp/stop.json" run --turn-end
    [[ ! -e "$tmp/home/.config" ]] || fail "--turn-end created ~/.config/tuidev"
    mkdir -p "$tmp/home/.config/tuidev"; STDIN="$tmp/stop.json" run --turn-end
    [[ -f "$tmp/home/.config/tuidev/run/bgwait/$SID" ]] || fail "the default place: $(find "$tmp/home/.config" | tr '\n' ' ')"
    STDIN="$tmp/stop.json" XDG_CONFIG_HOME="$bs/xdg" run --turn-end
    [[ ! -e "$bs/xdg" ]] || fail "XDG_CONFIG_HOME: a state directory created"
    rm -rf "$tmp/home/.config" "$bs/own"
    STOP_SID="../../x" stop_json "Started it." shell:b1task001; turn_end; quiet "--turn-end, a path as session id"
    STOP_SID="" stop_json "Started it." shell:b1task001; turn_end; quiet "--turn-end, no session id"
    printf 'not json "session_id":"%s" "background_tasks":[{' "$SID" > "$tmp/stop.json"; turn_end; quiet "--turn-end, not JSON"
    : > "$tmp/stop.json"; turn_end; quiet "--turn-end, empty stdin"
    [[ -z "$(find "$bs" -type f)" && ! -e "$tmp/x" ]] || fail "a note written where none should be: $(find "$bs" -type f | tr '\n' ' ')"
    # A task id unfit for a line is left out; a payload of 300 kB is not parsed.
    stop_json "Started it." "shell:bad id" shell:b1task001; turn_end
    [[ "$(sed 1d "$note" | cut -f1)" == b1task001 ]] || fail "task ids: $(cat "$note")"
    printf '{"session_id":"%s","hook_event_name":"Stop","last_assistant_message":"%s","background_tasks":[{"id":"b1task001","type":"shell"}]}' \
        "$SID" "$(head -c 300000 /dev/zero | tr '\0' a)" > "$tmp/stop.json"   # printf: no argv limit
    turn_end; quiet "--turn-end, a 300 kB payload"
    [[ ! -e "$note" ]] || fail "a 300 kB payload was parsed"
    # Notes of sessions long gone are removed when one is written.
    mkdir -p "$bs/run/bgwait"; : > "$bs/run/bgwait/old-session"; : > "$bs/run/bgwait/yesterday"
    perl -e 'utime(time - 200000, time - 200000, $ARGV[0]); utime(time - 3600, time - 3600, $ARGV[1])' "$bs/run/bgwait/old-session" "$bs/run/bgwait/yesterday"
    stop_json "Started it." shell:b1task001; turn_end
    [[ -f "$note" && ! -e "$bs/run/bgwait/old-session" && -e "$bs/run/bgwait/yesterday" ]] || fail "old notes: $(ls "$bs/run/bgwait")"
    pass "the note follows AGENTS_RUN_DIR, TUIDEV_STATE_DIR, then ~/.config/tuidev, only under a state directory already there; bad ids, no JSON, a huge payload: nothing written, quiet, exit 0; day-old notes go"

    # agents hook wait-start reads the note as notify.sh does (lib/agents/hooks.sh).
    bgw() { HOME="$tmp/home" AGENTS_CONF=/nonexistent AGENTS_RUN_DIR="$bs/run" bash -c '. "$1"; _agents_hook_bg_wait "$2"' _ "$REPO_DIR/bin/agents" "$1"; }
    bgw "$SID" || fail "agents does not read notify.sh's note as waiting: $(cat "$note")"
    ! bgw other-session || fail "agents: a session without a note waits"
    printf '%s\t%s\nb1task001\t%s\n' "$((now - 1))" "$((now - 301))" "$now" > "$note"
    ! bgw "$SID" || fail "agents: a note whose time has passed still counts"
    rm -f "$note"
    pass "lib/agents reads the note the same way (agents hook wait-start opens no done wait for it)"

    # Held, not dropped: when the hold runs out with the note as it was and
    # nothing new in the session's transcript, no command's end woke the
    # session (a dev server never ends), so the notification shows then,
    # with its click, is logged, and agents opens the wait. A note a turn
    # end rewrote or removed, or a transcript that grew (the session is in a
    # turn), shows nothing.
    late_json() { jq -nc --arg s "$SID" --arg p "$tmp/transcript.jsonl" '{session_id: $s, cwd: "/p", hook_event_name: "Notification",
        transcript_path: $p, message: "Claude is waiting for your input", notification_type: "idle_prompt"}' > "$tmp/hook.json"; }
    # hold — a note that runs out in 3 s, and the idle notification it holds.
    hold() {
        : > "$tmp/transcript.jsonl"
        now="$(date +%s)"; printf '%s\t%s\nb1task001\t%s\n' "$((now + 3))" "$now" "$now" > "$note"
        late_json; idle
        ! shown || fail "the idle notification was not held: $(ls "$tmp/log")"
    }
    # later — true once the held notification showed, waiting up to 15 s.
    later() { local _; for _ in $(seq 150); do ! called terminal-notifier || return 0; /bin/sleep 0.1; done; return 1; }
    n0="$(blines)"; hold
    later || fail "a held idle notification never showed, with its command still running and nothing new in the session"
    for _ in $(seq 100); do { [[ "$(log agents)" == *wait-start* && "$(blines)" == $((n0 + 1)) ]] && break; } || /bin/sleep 0.1; done
    [[ "$(arg -message)" == "Claude is waiting for your input" && "$(arg -execute)" == "$CLICK" ]] || fail "the late notification: $(log terminal-notifier | tr '\n' ' ')"
    [[ "$(blines)" == $((n0 + 1)) ]] || fail "the late notification was not logged once: $(blines) lines, $n0 before"
    [[ "$(log agents | tr '\n' ' ')" == "hook wait-start --session=$TOK " ]] || fail "agents was not asked to open the wait: $(log agents | tr '\n' ' ')"
    [[ -z "$(find "$bs/run/bgwait" -name "$SID.held.*")" ]] || fail "the hold left its mark: $(ls "$bs/run/bgwait")"
    hold; stop_json "The tests pass." ; turn_end; /bin/sleep 5
    ! shown || fail "a held notification showed after the next turn end removed the note: $(ls "$tmp/log")"
    hold; now="$(date +%s)"; printf '%s\t%s\nb1task001\t%s\n' "$((now + 3))" "$((now + 1))" "$now" > "$note"; rm -f "$tmp/log/"*; /bin/sleep 5
    ! shown || fail "a held notification showed after a turn end rewrote the note: $(ls "$tmp/log")"
    hold; perl -e 'utime(time + 60, time + 60, $ARGV[0])' "$tmp/transcript.jsonl"; /bin/sleep 5
    ! shown || fail "a held notification showed while the session was in a turn (its transcript grew): $(ls "$tmp/log")"
    [[ -z "$(find "$bs/run/bgwait" -name "$SID.held.*")" && "$(blines)" == $((n0 + 1)) ]] || fail "a dropped hold left its mark or a log line: $(ls "$bs/run/bgwait"), $(blines) lines"
    rm -f "$note"
    pass "a held idle notification shows when its hold runs out and nothing happened (a dev server never ends): clickable, logged, the wait opened; never after a turn end or while the session is in a turn"

    # The shipped hooks, end to end: Stop's and StopFailure's second and only
    # entries run notify.sh --turn-end, the idle entry holds back.
    for f in "$REPO_DIR/configs/claude/settings.json" "$REPO_DIR/configs/claude/settings.linux.json"; do
        [[ "$(jq -c '[.hooks.Stop[1], .hooks.StopFailure[0]] | map([(.matcher // ""), (.hooks | length), .hooks[0].type, .hooks[0].command, .hooks[0].timeout])' "$f")" \
            == '[["",1,"command","\"$HOME/.local/bin/notify.sh\" --turn-end",10],["",1,"command","\"$HOME/.local/bin/notify.sh\" --turn-end",10]]' ]] \
            || fail "${f##*/}: Stop and StopFailure do not run notify.sh --turn-end: $(jq -c '[.hooks.Stop[1], .hooks.StopFailure]' "$f")"
        [[ "$(jq -c '.hooks.StopFailure | length' "$f")" == 1 && "$(jq -c '.hooks.Stop | length' "$f")" == 2 ]] || fail "${f##*/}: another Stop or StopFailure hook"
        [[ "$(jq -r '.hooks.Notification[1] | .matcher + " " + .hooks[0].command' "$f")" == "idle_prompt|elicitation_dialog \"\$HOME/.local/bin/notify.sh\" 'Claude Code' 'Waiting for your input' 'Idle'" ]] \
            || fail "${f##*/}: the idle notification entry: $(jq -c '.hooks.Notification[1]' "$f")"
    done
    S="$REPO_DIR/configs/claude/settings.json"
    mkdir -p "$tmp/home/.local/bin" "$tmp/home/.config/tuidev"; cp "$NOTIFY" "$tmp/home/.local/bin/notify.sh"; chmod +x "$tmp/home/.local/bin/notify.sh"
    # ship COMMAND JSON_FILE — a shipped hook command as Claude Code runs it.
    ship() {
        rm -f "$tmp/log/"*
        set +e
        env -i HOME="$tmp/home" PATH="$tmp/bin:/usr/bin:/bin" TUIDEV_TERMINAL_NOTIFIER="$tmp/bin/terminal-notifier" CLAUDE_PROJECT_DIR=/p \
            /bin/sh -c "$1" < "$2" > "$tmp/out" 2>&1
        echo $? > "$tmp/rc"
        set -e
    }
    stop_json "Started the build." shell:b1task001; ship "$(jq -r '.hooks.Stop[1].hooks[0].command' "$S")" "$tmp/stop.json"; quiet "the shipped Stop hook"
    [[ -f "$tmp/home/.config/tuidev/run/bgwait/$SID" ]] || fail "the shipped Stop hook wrote no note"
    note_json idle_prompt; ship "$(jq -r '.hooks.Notification[1].hooks[0].command' "$S")" "$tmp/hook.json"; quiet "the shipped idle hook, held"
    ! shown || fail "the shipped idle hook showed a notification while the session waits for its command"
    note_json permission_prompt; ship "$(jq -r '.hooks.Notification[0].hooks[0].command' "$S")" "$tmp/hook.json"
    [[ "$(arg -subtitle)" == "Permission in p" ]] || fail "the shipped permission hook (it names the project): $(log terminal-notifier)"
    jq -nc --arg s "$SID" '{session_id: $s, hook_event_name: "StopFailure", error: "server_error"}' > "$tmp/stop.json"
    ship "$(jq -r '.hooks.StopFailure[0].hooks[0].command' "$S")" "$tmp/stop.json"; quiet "the shipped StopFailure hook"
    [[ ! -e "$tmp/home/.config/tuidev/run/bgwait/$SID" ]] || fail "the shipped StopFailure hook kept the note"
    note_json idle_prompt; ship "$(jq -r '.hooks.Notification[1].hooks[0].command' "$S")" "$tmp/hook.json"
    [[ "$(arg -subtitle)" == "Idle in p" && "$(arg -message)" == "Claude is waiting for your input" ]] || fail "the shipped idle hook after a failed turn: $(log terminal-notifier)"
    rm -rf "$tmp/home/.local/bin" "$tmp/home/.config"
    pass "shipped settings (macOS and Linux): Stop and StopFailure run notify.sh --turn-end; the idle hook holds back after a turn end with a command running, and shows after a failed turn"
else
    echo "SKIP: no jq: the --turn-end tests not run"
fi

# --- Live: the real agents under a fake claude -------------------------------------------
if ps -o lstart= -p $$ >/dev/null 2>&1; then
    ln -sf "$REPO_DIR/bin/agents" "$tmp/bin/agents"
    stub terminal-notifier 'exit 0'
    rm -f "$tmp/log/"*
    # claude -> sh -c (the hook's shell) -> notify.sh, as Claude Code runs it.
    # Started twice removed, so it is no child of this test (which may itself
    # run under a claude: the outermost agent is the session).
    ( ( exec -a claude /bin/bash -c '
        echo $$ > "$5"
        env -i HOME="$1" PATH="$2:/usr/bin:/bin" TUIDEV_TERMINAL_NOTIFIER="$2/terminal-notifier" AGENTS_CONF=/nonexistent \
            /bin/sh -c "\"$3\" \"Claude Code\" \"Needs your approval\" Permission; :"
        echo done > "$4"
        sleep 120' _ "$tmp/home" "$tmp/bin" "$NOTIFY" "$tmp/live.done" "$tmp/live.pid" ) </dev/null >/dev/null 2>&1 & )
    for _ in $(seq 300); do [[ -s "$tmp/live.done" ]] && break; sleep 0.1; done
    live_pid="$(cat "$tmp/live.pid" 2>/dev/null)"
    [[ -s "$tmp/live.done" ]] || fail "live: notify.sh did not finish"
    start="$(LC_ALL=C ps -o lstart= -p "$live_pid" | awk '{ print $1 "_" $2 "_" $3 "_" $4 "_" $5 }')"
    [[ "$(arg -execute)" == "PATH='$tmp/bin:/usr/bin:/bin' '"*"/agents' jump --notify $live_pid@$start" && "$(arg -group)" == "agents-$live_pid@$start" ]] \
        || fail "live: the banner does not jump to the fake claude $live_pid@$start: $(log terminal-notifier)"
    kill "$live_pid" 2>/dev/null || true; live_pid=""
    pass "live: under a fake claude, through the hook's shell, the banner jumps to that claude's PID@START"
else
    echo "SKIP: ps can't report start times here (sandbox? BusyBox?): live notify test not run"
fi

echo "All notify tests passed."
