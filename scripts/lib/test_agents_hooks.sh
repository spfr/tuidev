#!/bin/bash
# Unit tests for `agents hook subagent-stop|session-end` (bin/agents), the
# Claude Code cleanup hooks shipped in configs/claude/settings.json.
# Run: bash scripts/lib/test_agents_hooks.sh  -> exit 0 on pass.
#
# Synthetic transcripts and a fixture process table: nothing is signalled
# (the signal step is stubbed) until the last test, which starts its own
# throwaway processes and stops only those. It is skipped where ps can't
# report start times (a sandbox, BusyBox).

# Tests change PATH and settings inside ( … ) on purpose.
# shellcheck disable=SC2030,SC2031,SC2016,SC2329  # literal commands; stubs called indirectly
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
live_pids=""
cleanup() {
    local p
    for p in $live_pids; do kill "$p" 2>/dev/null || true; done
    chmod -R u+w "$tmp" 2>/dev/null || true   # the unwritable run dir, on a failure
    rm -rf "$tmp"
}
trap cleanup EXIT
export HOME="$tmp/home" NO_COLOR=1
unset XDG_CONFIG_HOME TUIDEV_STATE_DIR AGENTS_RUN_DIR   # a runner sets its own: state goes under this test's HOME
export TUIDEV_TERMINAL_NOTIFIER=""   # never this machine's: a notification is osascript's (a stub)
mkdir -p "$HOME"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

if ! command -v jq >/dev/null 2>&1; then
    echo "SKIP: jq not installed: the hooks need it (and do nothing without it)"
    echo "All agents hook tests passed."
    exit 0
fi

export AGENTS_TESTING=1 AGENTS_SELF=5101 AGENTS_UID=501 AGENTS_CONF="$tmp/none.conf"
export AGENTS_DATA_DIR="$tmp/data" AGENTS_HISTORY=1
# This test may itself run in a Herdr pane or under claude -p: the wait hooks read both.
unset HERDR_ENV XDG_STATE_HOME CLAUDE_CODE_ENTRYPOINT
# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"

# --- Fixtures -----------------------------------------------------------------
# Claude Code's layout: <project>/<session>.jsonl, its subagents in
# <project>/<session>/subagents/agent-<id>.jsonl, task output files in
# <tmp>/<project>/<session>/tasks/<id>.output.
proj="$tmp/projects/-work-myapp"
sess=11111111-2222-3333-4444-555555555555
main="$proj/$sess.jsonl"
subs="$proj/$sess/subagents"
tasks_dir="/private/tmp/claude-501/-work-myapp/$sess/tasks"
mkdir -p "$subs"

# bg TOOL_USE_ID TASK_ID COMMAND — a Bash call started in the background: the
# assistant's tool_use and the tool_result that names the task and its file.
bg() {
    jq -nc --arg id "$1" --arg cmd "$3" \
        '{type: "assistant", message: {content: [{type: "tool_use", id: $id, name: "Bash",
          input: {command: $cmd, description: "x", run_in_background: true}}]}}'
    jq -nc --arg id "$1" --arg t "$2" --arg dir "$tasks_dir" \
        '{type: "user", toolUseResult: {stdout: "", stderr: "", interrupted: false, backgroundTaskId: $t},
          message: {content: [{type: "tool_result", tool_use_id: $id,
            content: ("Command running in background with ID: " + $t + ". Output is being written to: " + $dir + "/" + $t + ".output. You will be notified when it completes.")}]}}'
}
# ended TASK_ID — the notification Claude Code sends when a task ends.
ended() {
    jq -nc --arg t "$1" '{type: "user", message: {content: ("<task-notification>\n<task-id>" + $t + "</task-id>\n<status>completed</status>\n</task-notification>")}}'
}
# handback [true|false] — the subagent's last tool call: SubagentHandback.
handback() {
    jq -nc '{type: "assistant", message: {content: [{type: "text", text: "done"},
        {type: "tool_use", id: "toolu_hb", name: "SubagentHandback", input: {message: "report"}}]}}'
    jq -nc --argjson ok "${1:-true}" '{type: "user", toolUseResult: {success: $ok, message: "Report delivered to your caller."},
        message: {content: [{type: "tool_result", tool_use_id: "toolu_hb", content: "{\"success\":true}"}]}}'
}
turn_end() { jq -nc '{type: "assistant", message: {content: [{type: "text", text: "waiting for the tests"}]}}'; }

# Subagent A: seven background commands; a5 has ended; then its report.
{
    bg tu1 a1task001 'F=/tmp/x.log; until grep -q ok $F; do sleep 5; done'
    bg tu2 a2task002 'npm run dev'
    bg tu3 a3task003 'go test ./...'
    bg tu4 a4task004 'pytest -q'
    bg tu5 a5task005 'sleep 999'
    ended a5task005
    bg tu6 a6task006 'cargo build'
    bg tu7 a7task007 'claude -p hi'
    handback true
} > "$subs/agent-aaa.jsonl"
printf '{"agentType":"general-purpose","spawnDepth":1}\n' > "$subs/agent-aaa.meta.json"
# Subagent B: one command, report delivered.
{ bg tu8 b1task001 'make test'; handback true; } > "$subs/agent-bbb.jsonl"
# Subagent C: started a test run and only ended its turn (it waits for it).
{ bg tu9 c1task001 'make test-c'; turn_end; } > "$subs/agent-ccc.jsonl"
# Subagent D: its handback was refused.
{ bg tu10 d1task001 'make test-d'; handback false; } > "$subs/agent-ddd.jsonl"
# Subagent E: a lint run whose process already ended (no notification yet);
# the main conversation runs the same command, with a stdout that can't be read.
{ bg tu13 e1task001 'make lint'; handback true; } > "$subs/agent-eee.jsonl"
# Subagent G: no background commands at all.
{ handback true; } > "$subs/agent-ggg.jsonl"
# Fork F of the main conversation: begins with a copy of it (m1's result).
{ bg tu11 m1task001 'tail -f /tmp/app.log'; handback true; } > "$subs/agent-fff.jsonl"
printf '{"agentType":"fork","isFork":true}\n' > "$subs/agent-fff.meta.json"
# The main conversation: a log tail and a polling loop.
{ bg tu11 m1task001 'tail -f /tmp/app.log'; bg tu12 m2task002 'until [ -s /tmp/done ]; do sleep 2; done'; } > "$main"

# The process table: claude 5000 runs the hook (sh 5100, agents 5101) and
# one tool shell per task; claude 6000 is another session.
shell() {   # PID PPID COMMAND: a Claude Code tool shell
    printf '%s %s   501 me  0.0 1000 0:00.00 10:00 Wed Oct 14 09:00:00 2026     /bin/zsh -c source /h/.claude/shell-snapshots/s.sh 2>/dev/null || true && eval %s < /dev/null && pwd -P >| /tmp/claude-501/cwd-x\n' \
        "$1" "$2" "'$3'"
}
proc() {    # PID PPID ARGS
    printf '%s %s   501 me  0.0 1000 0:00.00 10:00 Wed Oct 14 09:00:00 2026     %s\n' "$1" "$2" "$3"
}
SNAP="$(
    proc 4000 1 "-zsh"
    proc 5000 4000 "claude --continue"
    proc 5100 5000 "/bin/sh -c [ -x \"\$HOME/.local/bin/agents\" ] && \"\$HOME/.local/bin/agents\" hook subagent-stop; exit 0"
    proc 5101 5100 "bash /h/.local/bin/agents hook subagent-stop"
    shell 5200 5000 'F=/tmp/x.log; until grep -q ok $F; do sleep 5; done'
    proc 5201 5200 "sleep 5"
    shell 5300 5000 'npm run dev'
    proc 5301 5300 "node /w/node_modules/.bin/vite"
    shell 5400 5000 'make test'
    shell 5500 5000 'tail -f /tmp/app.log'
    shell 5550 5000 'until [ -s /tmp/done ]; do sleep 2; done'
    shell 5600 5000 'go test ./...'
    shell 5700 5000 'pytest -q'
    shell 5701 5000 'pytest -q'
    shell 5800 5000 'sleep 999'
    shell 5900 5000 'make test-c'
    shell 5910 5000 'make test-d'
    shell 5950 5000 'claude -p hi'
    shell 5960 5000 'make lint'
    proc 5951 5950 "claude -p hi"
    proc 6000 4000 "claude"
    shell 6100 6000 'cargo build'
)"
# Each tool shell's stdout. 5600, 5700/5701 and 5960 can't be read; 6100
# belongs to claude 6000 (outside this hook's tree) whatever file it writes.
OUTS="$(
    for t in 5200:a1task001 5300:a2task002 5400:b1task001 5500:m1task001 5550:m2task002 \
             5800:a5task005 5900:c1task001 5910:d1task001 5950:a7task007 6100:a6task006; do
        printf '%s\t%s/%s.output\n' "${t%%:*}" "$tasks_dir" "${t#*:}"
    done
    printf '5100\t/dev/null\n'
)"
agents_snapshot() { printf '%s\n' "$SNAP"; }
_agents_hook_stdouts() {
    local p
    for p in "$@"; do printf '%s\n' "$OUTS" | awk -F '\t' -v p="$p" '$1 == p'; done
}
# Signals are recorded, never sent; everything exits on SIGTERM.
_agents_signal() { echo "$1 $2" >> "$tmp/signals"; }
_agents_alive() { :; }
_agents_cwds() { :; }
_agents_notify() { [[ "${AGENTS_NOTIFY:-false}" != true ]] || { echo "$1" >> "$tmp/notified"; printf '%s|%s\n' "${3:-}" "${2:-}" >> "$tmp/notified.target"; }; }

hook_json() {   # EVENT AGENT_ID [REASON]
    jq -nc --arg ev "$1" --arg a "$2" --arg main "$main" --arg sub "$subs/agent-$2.jsonl" --arg r "${3:-}" \
        '{session_id: "'"$sess"'", transcript_path: $main, cwd: "/work/myapp", hook_event_name: $ev,
          permission_mode: "auto", stop_hook_active: false}
         + (if $ev == "SubagentStop" then {agent_id: $a, agent_type: "general-purpose", agent_transcript_path: $sub,
             last_assistant_message: "", background_tasks: [], session_crons: []} else {reason: $r} end)'
}
run_hook() {    # EVENT_ARG HOOK_JSON [ARGS...]: rc in $tmp/rc, stdout in $tmp/out
    local ev="$1" json="$2"; shift 2
    rm -f "$tmp/signals" "$tmp/notified" "$tmp/notified.target"
    set +e
    printf '%s\n' "$json" | agents_main hook "$ev" "$@" > "$tmp/out" 2> "$tmp/err"
    echo $? > "$tmp/rc"
    set -e
}
signalled() { [[ -f "$tmp/signals" ]] && sort -n -k2 "$tmp/signals" | awk '{ print $2 }' | tr '\n' ' '; }

# --- Parsing ------------------------------------------------------------------
t="$(_agents_hook_tasks "$subs/agent-aaa.jsonl" | cut -f1 | tr '\n' ' ')"
[[ "$t" == "a1task001 a2task002 a3task003 a4task004 a6task006 a7task007 " ]] || fail "tasks: $t"
[[ "$(_agents_hook_tasks "$subs/agent-aaa.jsonl" | awk -F '\t' '$1 == "a2task002" { print $2 }')" == "$tasks_dir/a2task002.output" ]] \
    || fail "output path not read from the tool result"
_agents_hook_final "$subs/agent-aaa.jsonl" || fail "a delivered report not final"
! _agents_hook_final "$subs/agent-ccc.jsonl" || fail "a turn end counted as final"
! _agents_hook_final "$subs/agent-ddd.jsonl" || fail "a refused handback counted as final"
mids="$(_agents_tx_started "$main" | _agents_tx_ids)"
[[ "$(printf '%s\n' "$mids" | tr '\n' ' ')" == "m1task001 m2task002 " ]] || fail "main task ids: $mids"
[[ -z "$(_agents_hook_own_tasks "$subs/agent-fff.jsonl" "$main" all)" ]] || fail "a fork owns the task it inherited"
[[ -z "$(_agents_hook_own_tasks "$subs/agent-fff.jsonl" /nonexistent all "$(_agents_tx_started "$subs/agent-fff.jsonl")" "$mids")" ]] || fail "a fork owns the task it inherited (ids passed in)"
[[ "$(_agents_hook_own_tasks "$subs/agent-bbb.jsonl" "$main" all "$(_agents_tx_started "$subs/agent-bbb.jsonl")" "$mids")" == "b1task001"$'\t'"$tasks_dir/b1task001.output"$'\t'"all" ]] \
    || fail "own tasks: $(_agents_hook_own_tasks "$subs/agent-bbb.jsonl" "$main" all "$(_agents_tx_started "$subs/agent-bbb.jsonl")" "$mids")"
pass "transcripts: background tasks with their files, ended ones left out, final reports, fork inheritance"

# --- subagent-stop ------------------------------------------------------------
run_hook subagent-stop "$(hook_json SubagentStop aaa)" -n
[[ "$(cat "$tmp/rc")" == 0 ]] || fail "dry run rc"
[[ ! -f "$tmp/signals" ]] || fail "a dry run signalled: $(cat "$tmp/signals")"
for p in 5200 5201 5300 5301; do grep -qE "^  $p " "$tmp/out" || fail "dry run misses $p: $(cat "$tmp/out")"; done
for p in 5400 5500 5550 5600 5700 5701 5800 5900 5910 5950 5951 5960 6000 6100 5000 5100 5101; do
    ! grep -qE "^  $p " "$tmp/out" || fail "dry run would stop $p: $(cat "$tmp/out")"
done
grep -q "task a1task001: wait-loop, pid 5200 (matched by output)" "$tmp/out" || fail "wait loop not matched by its file: $(cat "$tmp/out")"
! grep -q "a3task003" "$tmp/out" || fail "a task whose stdout can't be read was matched (by its command?): $(cat "$tmp/out")"
grep -q "refuse 5950: it hosts a session" "$tmp/out" || fail "a tool shell running a nested claude not refused: $(cat "$tmp/out")"
grep -q "dry run: would send SIGTERM" "$tmp/out" || fail "no dry-run summary"
[[ ! -e "$AGENTS_DATA_DIR/events.tsv" ]] || fail "a dry run logged events"
pass "subagent-stop -n: only that subagent's live tasks, by their output file; not one whose stdout can't be read, another subagent's, the main session's, ended tasks, nested sessions or another claude's"

( _AGENTS_HOOK_DRY=true run_hook subagent-stop "$(hook_json SubagentStop aaa)"
  { grep -q "dry run: would send SIGTERM" "$tmp/out" && [[ ! -f "$tmp/signals" ]]; } || fail "AGENTS_DRY_RUN=true is not a dry run" )
# The variable is read when agents starts (agents_main resets AGENTS_DRY_RUN):
# a separate process, whose explanation goes to stderr; nothing it reads is real.
err="$(hook_json SubagentStop aaa | AGENTS_DRY_RUN=true bash "$REPO_DIR/bin/agents" hook subagent-stop 2>&1 >/dev/null)" \
    || fail "AGENTS_DRY_RUN=true: non-zero exit"
[[ "$err" == *"agents hook:"* ]] || fail "AGENTS_DRY_RUN=true from the environment is not a dry run: $err"
pass "AGENTS_DRY_RUN=true is a dry run too"

# An agent type that is not a plain name never reaches the output.
run_hook subagent-stop "$(hook_json SubagentStop aaa | jq -c '.agent_type = "x|$(touch y)\tz\nw"')" -n
{ grep -q "^agents hook: background commands a subagent left running:" "$tmp/out" && ! grep -q 'touch' "$tmp/out"; } \
    || fail "a hostile agent_type reached the output: $(cat "$tmp/out")"
pass "a hook's agent_type is shown only when it is a plain name"

run_hook subagent-stop "$(hook_json SubagentStop aaa)"
[[ "$(cat "$tmp/rc")" == 0 && ! -s "$tmp/out" ]] || fail "a real run is not quiet: rc $(cat "$tmp/rc"), $(cat "$tmp/out")"
[[ "$(signalled)" == "5200 5201 5300 5301 " ]] || fail "signalled: $(signalled)"
[[ "$(awk '{ print $1 }' "$tmp/signals" | sort -u)" == TERM ]] || fail "not SIGTERM: $(cat "$tmp/signals")"
ev="$(cut -f2- "$AGENTS_DATA_DIR/events.tsv" | sort)"
[[ "$ev" == "$(printf 'hook\tsubagent-end\t5200\twait-loop\tmyapp\tclaude:5000\nhook\tsubagent-end\t5300\tnpm\tmyapp\tclaude:5000')" ]] \
    || fail "events: $ev"
[[ "$(cat "$tmp/notified")" == "Stopped 2 background commands a subagent (general-purpose) left running in myapp" ]] \
    || fail "notification: $(cat "$tmp/notified" 2>/dev/null)"
# Its target is root-of's line for the session (_agents_notify checks it: a
# "-" bundle activates nothing), its group agents-reap: never the group of
# notify.sh's "Needs your approval" banner, which it would replace.
target="$(cat "$tmp/notified.target")" t=$'\t'
[[ "$target" =~ ^agents-reap\|5000@[A-Za-z]{3}_[A-Za-z]{3}_[0-9]+_[0-9:]{8}_[0-9]{4}$t-$t-${t}PATH=.*\ jump\ --notify\ 5000@ ]] \
    || fail "the notification does not jump to the session, in a group of its own: $target"
pass "subagent-stop: SIGTERMs those trees, quietly; one event per task (hook subagent-end, session claude:PID), one notification that jumps to the session"

rm -rf "$AGENTS_DATA_DIR"
AGENTS_HISTORY=0 run_hook subagent-stop "$(hook_json SubagentStop aaa)"
[[ -n "$(signalled)" && ! -e "$AGENTS_DATA_DIR" ]] || fail "AGENTS_HISTORY=0 still logged"
pass "AGENTS_HISTORY=0: stops them, logs nothing"

run_hook subagent-stop "$(hook_json SubagentStop bbb)"
[[ "$(signalled)" == "5400 " ]] || fail "subagent B: $(signalled)"
run_hook subagent-stop "$(hook_json SubagentStop ccc)" -n
[[ -z "$(signalled)" && "$(cat "$tmp/err")" == *"has not handed back a final report"* ]] || fail "a waiting subagent: $(cat "$tmp/err")"
run_hook subagent-stop "$(hook_json SubagentStop ddd)"
[[ -z "$(signalled)" && ! -s "$tmp/out" ]] || fail "a refused handback: $(signalled)"
run_hook subagent-stop "$(hook_json SubagentStop fff)"
[[ -z "$(signalled)" ]] || fail "a fork stopped the main session's task: $(signalled)"
run_hook subagent-stop "$(hook_json SubagentStop eee)" -n
[[ -z "$(signalled)" && "$(cat "$tmp/err")" == *"none of its background commands still runs"* && "$(cat "$tmp/out")" != *5960* ]] \
    || fail "an ended task matched a sibling running the same command: $(cat "$tmp/out" "$tmp/err")"
run_hook subagent-stop "$(hook_json SubagentStop eee)"
[[ -z "$(signalled)" ]] || fail "an ended task stopped the main conversation's same command: $(signalled)"
run_hook subagent-stop "$(hook_json SubagentStop ggg)" -n
[[ -z "$(signalled)" && "$(cat "$tmp/err")" == *"started no background commands"* ]] || fail "no background commands: $(cat "$tmp/err")"
pass "each subagent stops only its own; none while it waits for its commands, after a refused handback, for what a fork inherited, or for an ended task whose command a sibling runs"

# --- session-end --------------------------------------------------------------
run_hook session-end "$(hook_json SessionEnd - clear)"
[[ "$(signalled)" == "5200 5201 5300 5301 5400 5550 " ]] || fail "session-end clear: $(signalled)"
for r in other prompt_input_exit logout; do
    run_hook session-end "$(hook_json SessionEnd - "$r")"
    [[ -z "$(signalled)" && ! -s "$tmp/out" ]] || fail "session-end $r: $(signalled)"
done
pass "session-end on /clear: the session's polling loops (not its log tail) and its finished subagents' leftovers; nothing at exit"

# --- Budget: a large session ends well inside the hook timeout ------------------------
# A 20 MB main transcript and 30 subagents of 1 MB, each with a live task: the
# main file is read once, the subagents in one pass (not once per subagent).
big="$tmp/big"; mkdir -p "$big/s/subagents"
filler() { awk -v n="$1" 'BEGIN { s = "{\"type\":\"assistant\",\"message\":{\"content\":[{\"type\":\"text\",\"text\":\""; for (i = 0; i < 40; i++) s = s "lorem ipsum dolor sit amet "; s = s "\"}]}}"; for (i = 0; i < n; i++) print s }'; }
{ filler 18000; bg tuM1 bigmain01 'until [ -s /tmp/x ]; do sleep 2; done'; filler 1000; } > "$big/s.jsonl"
for i in $(seq 1 30); do
    { filler 900; bg "tuS$i" "bigsub$i" 'make test'; handback true; } > "$big/s/subagents/agent-b$i.jsonl"
done
t0="$(date +%s)"
jq -nc --arg m "$big/s.jsonl" '{session_id: "s", transcript_path: $m, cwd: "/work/big", hook_event_name: "SessionEnd", reason: "clear"}' \
    | agents_main hook session-end -n > "$tmp/out" 2> "$tmp/err" || true
# The bound is the hook's 30 s timeout with room to spare, not a speed: a
# loaded machine (bash 3.2 at load 30 takes 9-10 s) must not fail it.
[[ $(( $(date +%s) - t0 )) -le 25 ]] || fail "session-end on a 20 MB session with 30 subagents took $(( $(date +%s) - t0 )) s"
[[ "$(cat "$tmp/err")" == *"none of its background commands still runs"* ]] || fail "big session-end: $(cat "$tmp/out" "$tmp/err")"
rm -rf "$big"
pass "budget: session-end on a 20 MB session with 30 subagents stays well inside the hook timeout"

# --- Off switches and bad input: always exit 0, never signal ----------------------
quiet_ok() {    # LABEL
    [[ "$(cat "$tmp/rc")" == 0 ]] || fail "$1: rc $(cat "$tmp/rc")"
    [[ -z "$(signalled)" ]] || fail "$1: signalled $(signalled)"
    [[ ! -s "$tmp/out" ]] || fail "$1: printed $(cat "$tmp/out")"
}
AGENTS_HOOK_REAP=0 run_hook subagent-stop "$(hook_json SubagentStop aaa)"; quiet_ok "AGENTS_HOOK_REAP=0"
run_hook subagent-stop '{"session_id": "x", "agent_transcript_path": '; quiet_ok "malformed JSON"
run_hook subagent-stop 'not json at all'; quiet_ok "not JSON"
run_hook subagent-stop ''; quiet_ok "empty stdin"
run_hook bogus-event "$(hook_json SubagentStop aaa)"; quiet_ok "unknown event"
# shellcheck disable=SC2317,SC2329  # called by the hook under test
( agents_snapshot() { :; }; run_hook subagent-stop "$(hook_json SubagentStop aaa)"; quiet_ok "no process table" )
( SNAP="$(printf '%s\n' "$SNAP" | sed 's/claude --continue/node server.js/')"
  run_hook subagent-stop "$(hook_json SubagentStop aaa)"; quiet_ok "no claude above the hook" )
( AGENTS_EUID=0 run_hook subagent-stop "$(hook_json SubagentStop aaa)"; quiet_ok "as root" )
[[ "$(AGENTS_HOOK_REAP=0 bash "$REPO_DIR/bin/agents" config | grep '^AGENTS_HOOK_REAP=')" == AGENTS_HOOK_REAP=0 ]] || fail "config key"
[[ "$(AGENTS_HOOK_REAP=yes bash "$REPO_DIR/bin/agents" config 2>/dev/null | grep '^AGENTS_HOOK_REAP=')" == AGENTS_HOOK_REAP=1 ]] \
    || fail "a bad AGENTS_HOOK_REAP is not reset to 1"
mkdir -p "$tmp/nojq"
for b in dirname basename cat; do ln -s "$(command -v "$b")" "$tmp/nojq/$b"; done
out="$(printf '%s\n' "$(hook_json SubagentStop aaa)" | PATH="$tmp/nojq" "$BASH" "$REPO_DIR/bin/agents" hook subagent-stop -n 2>"$tmp/nojq.err")" \
    || fail "missing jq: non-zero exit"
[[ -z "$out" && "$(cat "$tmp/nojq.err")" != *"agents hook"* ]] || fail "missing jq: printed $out $(cat "$tmp/nojq.err")"
pass "always exit 0 and silent: AGENTS_HOOK_REAP=0, malformed or empty JSON, unknown event, no ps, no claude, root, no jq"

# --- AGENTS_HOOK_LOG: one line per run, off by default, private, no commands ------
[[ ! -e "$AGENTS_DATA_DIR/hooks.log" ]] || fail "hooks.log written with AGENTS_HOOK_LOG unset"
export AGENTS_HOOK_LOG=1
run_hook subagent-stop "$(hook_json SubagentStop aaa)"
run_hook subagent-stop "$(hook_json SubagentStop ddd)" -n
run_hook subagent-stop '{"hook_event_name": "SubagentStop", "agent_id": "zzz"}'
run_hook session-end "$(hook_json SessionEnd x other)"
unset AGENTS_HOOK_LOG
hl="$(cut -f2- "$AGENTS_DATA_DIR/hooks.log")"
[[ "$(printf '%s\n' "$hl" | sed -n 1p)" == $'subagent-stop\taaa\tyes\t6\t3\tfalse' ]] || fail "hooks.log, handback run: $hl"
[[ "$(printf '%s\n' "$hl" | sed -n 2p)" == $'subagent-stop\tddd\tno\t0\t0\ttrue' ]] || fail "hooks.log, refused handback, dry: $hl"
[[ "$(printf '%s\n' "$hl" | sed -n 3p)" == $'subagent-stop\tzzz\tno\t0\t0\tfalse' ]] || fail "hooks.log, no transcript: $hl"
[[ "$(printf '%s\n' "$hl" | sed -n 4p)" == $'session-end\t-\t-\t0\t0\tfalse' ]] || fail "hooks.log, session end: $hl"
! grep -qE 'sleep|npm|pytest|make' "$AGENTS_DATA_DIR/hooks.log" || fail "hooks.log holds a command line"
case "$(uname)" in Darwin) mode="$(stat -f %Lp "$AGENTS_DATA_DIR/hooks.log")" ;; *) mode="$(stat -c %a "$AGENTS_DATA_DIR/hooks.log")" ;; esac
[[ "$mode" == 600 ]] || fail "hooks.log mode $mode"
[[ "$(AGENTS_HOOK_LOG=yes bash "$REPO_DIR/bin/agents" config 2>/dev/null | grep '^AGENTS_HOOK_LOG=')" == AGENTS_HOOK_LOG=0 ]] || fail "a bad AGENTS_HOOK_LOG is not reset to 0"
pass "AGENTS_HOOK_LOG: off by default; one private line per run with handback, tasks, matches, dry"

# --- Waits: wait-start (Notification), wait-end (prompt, tool, turn end) ----------
W="$AGENTS_DATA_DIR/waiting" WD="$AGENTS_DATA_DIR/waited"
SESSION_TOK="5000@Wed_Oct_14_09:00:00_2026"   # claude 5000, above the hook (agents 5101)
wait_json() {   # NOTIFICATION_TYPE [SESSION_ID]
    jq -nc --arg t "$1" --arg s "${2:-$sess}" \
        '{session_id: $s, transcript_path: "/x.jsonl", cwd: "/work/myapp", hook_event_name: "Notification",
          message: "Claude needs your permission to use Bash", notification_type: $t}'
}
event_json() {  # EVENT [SESSION_ID [DURATION_MS]]
    jq -nc --arg e "$1" --arg s "${2:-$sess}" --arg d "${3:-}" '{session_id: $s, cwd: "/work/myapp", hook_event_name: $e,
        tool_name: "Bash", tool_input: {command: "ls"}, tool_response: {stdout: "x"}}
        + (if $d == "" then {} else {duration_ms: ($d | tonumber)} end)'
}
fresh() { mkdir -p "$AGENTS_DATA_DIR"; date +%s > "$AGENTS_DATA_DIR/sample.stamp"; }
wclear() { rm -rf "$W" "$WD"; }
fresh; wclear
t0="$(date +%s)"
run_hook wait-start "$(wait_json permission_prompt)"; quiet_ok "wait-start"
IFS=$'\t' read -r ws wst wp wt wx < "$W/$sess" || fail "wait-start wrote no wait: $(ls -A "$AGENTS_DATA_DIR")"
[[ "$ws" =~ ^[0-9]+$ && $ws -ge $t0 && "$wst|$wp|$wt|${wx:-}" == "blocked|myapp|$SESSION_TOK|" ]] || fail "the wait: $(cat "$W/$sess")"
case "$(uname)" in Darwin) mode="$(stat -f %Lp "$W/$sess")" ;; *) mode="$(stat -c %a "$W/$sess")" ;; esac
[[ "$mode" == 600 ]] || fail "wait file mode $mode"
first="$(cat "$W/$sess")"
run_hook wait-start "$(wait_json idle_prompt)"
[[ "$(cat "$W/$sess")" == "$first" ]] || fail "a second notification moved the wait's start: $(cat "$W/$sess")"
run_hook wait-end "$(event_json PostToolUse other-session)"
[[ "$(cat "$W/$sess")" == "$first" ]] || fail "another session's tool call ended this wait"
run_hook wait-end "$(event_json PostToolUse)"; quiet_ok "wait-end"
ended="$(ls "$WD")"
[[ ! -e "$W/$sess" && "$ended" =~ ^"$sess"@[0-9]+$ && "$(cat "$WD/$ended")" == "$first" ]] || fail "wait-end: waiting $(ls "$W"), waited $ended"
run_hook wait-end "$(event_json Stop)"; quiet_ok "wait-end, nothing open"
[[ "$(ls "$WD")" == "$ended" ]] || fail "a wait-end with nothing open wrote $(ls "$WD")"
wclear
run_hook wait-start "$(wait_json idle_prompt)"
[[ "$(cut -f2 "$W/$sess")" == "done" ]] || fail "idle_prompt is not done: $(cat "$W/$sess")"
run_hook wait-end "$(event_json UserPromptSubmit)"
[[ ! -e "$W/$sess" ]] || fail "UserPromptSubmit did not end the wait"
wclear
run_hook wait-start "$(wait_json elicitation_dialog)"
[[ "$(cut -f2 "$W/$sess")" == blocked ]] || fail "elicitation_dialog is not blocked: $(cat "$W/$sess" 2>/dev/null)"
# An approved tool's end: the wait ended when the tool started (the hook's
# time less duration_ms), not when it finished. A tool that started before
# the wait opened (a subagent's, alongside) leaves it open.
wclear; now="$(date +%s)"
mkdir -p "$W"; printf '%s\tblocked\tmyapp\t%s\n' "$((now - 700))" "$SESSION_TOK" > "$W/$sess"
run_hook wait-end "$(event_json PostToolUse "$sess" 800000)"; quiet_ok "wait-end, an older tool"
[[ -e "$W/$sess" && -z "$(ls -A "$WD" 2>/dev/null)" ]] || fail "a tool that started before the wait ended it: $(ls "$WD" 2>/dev/null)"
run_hook wait-end "$(event_json PostToolUseFailure "$sess" 600500)"; quiet_ok "wait-end, the approved tool"
ended="$(ls "$WD")"; e="${ended#*@}"
[[ ! -e "$W/$sess" && "$e" =~ ^[0-9]+$ && $e -ge $((now - 601)) && $e -le $((now - 590)) ]] \
    || fail "a 10-minute tool approved after 100 s: the wait ended at ${e:-none}, want about $((now - 600))"
wclear; mkdir -p "$W"; printf '%s\tblocked\tmyapp\t%s\n' "$((now - 5))" "$SESSION_TOK" > "$W/$sess"
run_hook wait-end "$(event_json PostToolUse "$sess" 3000)" -n
[[ "$(cat "$tmp/out")" == "agents hook: the wait ended when the tool started, 3s ago" && -e "$W/$sess" ]] || fail "dry wait-end: $(cat "$tmp/out")"
run_hook wait-end "$(event_json Stop)"
ended="$(ls "$WD")"
[[ "$ended" =~ ^"$sess"@[0-9]+$ && "${ended#*@}" -ge "$now" ]] || fail "a turn end (no duration) ended the wait at $ended"
wclear
# A background task wakes a finished session, and it asks: blocked always wins.
wclear; run_hook wait-start "$(wait_json idle_prompt)"; IFS=$'\t' read -r _ wst _ < "$W/$sess"
[[ "$wst" == "done" ]] || fail "idle prompt: $wst"
run_hook wait-start "$(wait_json permission_prompt)"; IFS=$'\t' read -r _ wst _ < "$W/$sess"
[[ "$wst" == blocked ]] || fail "a permission prompt over an open done: $wst"
run_hook wait-start "$(wait_json idle_prompt)"; IFS=$'\t' read -r _ wst _ < "$W/$sess"
[[ "$wst" == blocked ]] || fail "done replaced blocked: $wst"
wclear
# A turn that ended with a background command of the session's own still
# running: it waits for that, not on you, and Claude Code wakes it when the
# command ends. notify.sh --turn-end (the Stop hook) notes it, "until" first;
# the idle prompt then opens no wait. A permission prompt still does, another
# session is not affected, and a note whose time has passed, or that is no
# note, counts for nothing.
BG="$AGENTS_RUN_DIR/bgwait"; now="$(date +%s)"
[[ "$BG" == "$HOME/.config/tuidev/run/bgwait" ]] || fail "the run directory is not this test's: $BG"
mkdir -p "$BG"; printf '%s\t%s\nb1task001\t%s\n' "$((now + 240))" "$((now - 60))" "$((now - 60))" > "$BG/$sess"
run_hook wait-start "$(wait_json idle_prompt)"; quiet_ok "wait-start, the session waits for its own command"
[[ ! -e "$W/$sess" ]] || fail "an idle prompt opened a wait while the session waits for its own command: $(cat "$W/$sess")"
run_hook wait-start "$(wait_json idle_prompt)" -n
[[ "$(cat "$tmp/err")" == "agents hook: it waits for a background command of its own, not on you: Claude Code wakes it when that ends" && ! -s "$tmp/out" ]] \
    || fail "dry wait-start, waiting for its own command: $(cat "$tmp/out" "$tmp/err")"
run_hook wait-start "$(wait_json idle_prompt other-session)"
[[ "$(cut -f2 "$W/other-session" 2>/dev/null)" == "done" && ! -e "$W/$sess" ]] || fail "another session's idle prompt: $(ls "$W" 2>/dev/null)"
run_hook wait-start "$(wait_json permission_prompt)"
[[ "$(cut -f2 "$W/$sess" 2>/dev/null)" == blocked ]] || fail "a permission prompt while the session waits for its own command opened no blocked wait"
for bad in "$((now - 1))"$'\t'"$((now - 301))" "soon" "" "-5"; do
    wclear; printf '%s\nb1task001\t%s\n' "$bad" "$now" > "$BG/$sess"
    run_hook wait-start "$(wait_json idle_prompt)"
    [[ "$(cut -f2 "$W/$sess" 2>/dev/null)" == "done" ]] || fail "a note reading '$bad' kept the idle prompt from opening a wait"
done
# notify.sh shows a held notification later and names the session itself
# (--session=PID@START): its hook is gone by then. Only a token is taken.
wclear; rm -f "$BG/$sess"
run_hook wait-start "$(wait_json idle_prompt)" --session=777@Wed_Oct_14_08:00:00_2026; quiet_ok "wait-start --session"
[[ "$(cut -f2,4 "$W/$sess" 2>/dev/null)" == "done"$'\t'"777@Wed_Oct_14_08:00:00_2026" ]] || fail "wait-start --session: $(cat "$W/$sess" 2>/dev/null)"
wclear
run_hook wait-start "$(wait_json idle_prompt)" '--session=7;x'
[[ ! -e "$W/$sess" ]] || fail "wait-start took a session that is no token: $(cat "$W/$sess")"
rm -rf "$BG"; wclear
pass "wait-start opens no done wait while the session waits for a background command of its own (notify.sh --turn-end's note); a permission prompt still opens one, a stale note counts for nothing"
pass "wait-start opens one wait per session (permission and elicitation blocked, idle done, the first start stands, but blocked replaces done); wait-end moves it to waited/, dated by the approved tool's start"

# The menu bar hears of what changed from the hook itself, in the same
# process: wait-start, a wait-end that ended a wait, subagent-stop. Not a
# wait-end with nothing open (every tool call), a dry run, or session-end
# (its own hook entry pokes, on every reason).
(
    agents_bar_poke() { echo "poke $*" >> "$tmp/pokes"; }
    pokes() { local n=0; [[ ! -f "$tmp/pokes" ]] || n="$(grep -c . "$tmp/pokes")"; rm -f "$tmp/pokes"; echo "$n"; }
    fresh; wclear; rm -f "$tmp/pokes"
    run_hook wait-start "$(wait_json permission_prompt)"; [[ "$(pokes)" == 1 ]] || fail "wait-start did not poke the menu bar"
    run_hook wait-end "$(event_json PostToolUse)"; [[ "$(pokes)" == 1 ]] || fail "a wait-end that ended a wait did not poke"
    run_hook wait-end "$(event_json PostToolUse)"; [[ "$(pokes)" == 0 ]] || fail "a wait-end with no wait open poked"
    run_hook wait-start "$(wait_json permission_prompt)" -n; [[ "$(pokes)" == 0 ]] || fail "a dry run poked"
    AGENTS_HOOK_REAP=0 run_hook subagent-stop "$(event_json SubagentStop)"; [[ "$(pokes)" == 1 ]] || fail "subagent-stop did not poke"
    run_hook session-end "$(event_json SessionEnd)"; [[ "$(pokes)" == 0 ]] || fail "session-end poked from agents (its hook entry does)"
    wclear
) || exit 1
pass "agents hook pokes the menu bar on wait-start, a wait that ended and subagent-stop; never on a no-op wait-end or a dry run"

# /clear and /resume end the old session's wait, cleanups on or off.
for reap in 1 0; do
    wclear; run_hook wait-start "$(wait_json permission_prompt)"
    AGENTS_HOOK_REAP=$reap run_hook session-end "$(jq -nc --arg s "$sess" \
        '{session_id: $s, transcript_path: "/nonexistent.jsonl", cwd: "/work/myapp", hook_event_name: "SessionEnd", reason: "clear"}')"
    quiet_ok "session-end, reap $reap"
    [[ ! -e "$W/$sess" && -n "$(ls "$WD")" ]] || fail "session-end (AGENTS_HOOK_REAP=$reap) left the wait open"
done
# Dry run: says what it would record, writes nothing.
wclear; run_hook wait-start "$(wait_json permission_prompt)" -n
[[ "$(cat "$tmp/out")" == "agents hook: $SESSION_TOK waits on you (blocked) in myapp" && ! -e "$W/$sess" ]] || fail "dry wait-start: $(cat "$tmp/out")"
# Nothing recorded: not a wait, in Herdr, history off, no recent sample, no
# session above the hook, a session_id unfit for a file name. Silent, rc 0.
wclear
run_hook wait-start "$(wait_json auth_success)"; quiet_ok "auth_success"
HERDR_ENV=1 run_hook wait-start "$(wait_json permission_prompt)"; quiet_ok "in Herdr"
AGENTS_HISTORY=0 run_hook wait-start "$(wait_json permission_prompt)"; quiet_ok "history off"
run_hook wait-start "$(wait_json permission_prompt ../../x)"; quiet_ok "a path as session_id"
( SNAP="$(printf '%s\n' "$SNAP" | sed 's/claude --continue/node server.js/')"
  run_hook wait-start "$(wait_json permission_prompt)"; quiet_ok "no claude above the hook" )
echo $(( $(date +%s) - 7200 )) > "$AGENTS_DATA_DIR/sample.stamp"
run_hook wait-start "$(wait_json permission_prompt)"; quiet_ok "no sample within the hour"
rm -f "$AGENTS_DATA_DIR/sample.stamp"
run_hook wait-start "$(wait_json permission_prompt)"; quiet_ok "never sampled"
[[ -z "$(ls -A "$W" 2>/dev/null)" && ! -e "$AGENTS_DATA_DIR/x" ]] || fail "a wait recorded where none should be: $(ls -A "$W")"
fresh
# History turned off while a wait is open: the end just drops it.
run_hook wait-start "$(wait_json permission_prompt)"
AGENTS_HISTORY=0 run_hook wait-end "$(event_json Stop)"
[[ ! -e "$W/$sess" && -z "$(ls -A "$WD" 2>/dev/null)" ]] || fail "history off: the wait was not dropped"
# hooks.log is for cleanups: the wait hooks never write it.
rm -f "$AGENTS_DATA_DIR/hooks.log"
AGENTS_HOOK_LOG=1 run_hook wait-start "$(wait_json permission_prompt)"
AGENTS_HOOK_LOG=1 run_hook wait-end "$(event_json PostToolUse)"
[[ ! -e "$AGENTS_DATA_DIR/hooks.log" ]] || fail "a wait hook logged to hooks.log: $(cat "$AGENTS_DATA_DIR/hooks.log")"
wclear
pass "waits: none for other notifications, sessions in Herdr, history off, no sample within the hour, no session or a bad id; /clear ends one; -n writes nothing"

# PermissionRequest: Claude Code runs it as the dialog is about to show, so
# the blocked wait starts then, not when permission_prompt comes about six
# seconds later (that one finds the wait open: the earlier start stands).
# It must never answer the dialog: rc 0, nothing on stdout or stderr.
pr_json() {     # [SESSION_ID [PERMISSION_MODE]]: the hooks reference's PermissionRequest input
    jq -nc --arg s "${1:-$sess}" --arg m "${2:-default}" '{session_id: $s, transcript_path: "/x.jsonl",
        cwd: "/work/myapp", permission_mode: $m, hook_event_name: "PermissionRequest", tool_name: "Bash",
        tool_input: {command: "rm -rf node_modules", description: "Remove node_modules directory"},
        permission_suggestions: [{type: "addRules", rules: [{toolName: "Bash", ruleContent: "rm -rf node_modules"}],
            behavior: "allow", destination: "localSettings"}]}'
}
backdate() {    # SECONDS: the open wait started that long ago (the dialog showed then)
    local rest; IFS=$'\t' read -r _ rest < "$W/$sess"
    printf '%s\t%s\n' "$(($(date +%s) - $1))" "$rest" > "$W/$sess"
}
silent() {      # LABEL: quiet_ok, and nothing on stderr either
    quiet_ok "$1"; [[ ! -s "$tmp/err" ]] || fail "$1: stderr $(cat "$tmp/err")"
}
fresh; wclear; t0="$(date +%s)"
run_hook wait-start "$(pr_json)"; silent "PermissionRequest"
IFS=$'\t' read -r ws wst wp wt wx < "$W/$sess" || fail "PermissionRequest opened no wait: $(ls -A "$AGENTS_DATA_DIR")"
[[ "$ws" =~ ^[0-9]+$ && $ws -ge $t0 && $ws -le $(date +%s) && "$wst|$wp|$wt|${wx:-}" == "blocked|myapp|$SESSION_TOK|" ]] \
    || fail "PermissionRequest's wait: $(cat "$W/$sess")"
backdate 46; first="$(cat "$W/$sess")"
run_hook wait-start "$(wait_json permission_prompt)"; silent "permission_prompt after PermissionRequest"
[[ "$(cat "$W/$sess")" == "$first" ]] || fail "permission_prompt moved PermissionRequest's start: $(cat "$W/$sess")"
# Approved after 40 s; the tool ran 6 s: the wait ends at the approval.
now="$(date +%s)"; run_hook wait-end "$(event_json PostToolUse "$sess" 6000)"; silent "wait-end after PermissionRequest"
ended="$(ls "$WD")"; e="${ended#*@}"
[[ ! -e "$W/$sess" && "$e" =~ ^[0-9]+$ && $e -ge $((now - 7)) && $e -le $((now - 5)) && "$(cat "$WD/$ended")" == "$first" ]] \
    || fail "approved after 40 s, a 6 s tool: the wait ended at ${e:-none}, want about $((now - 6))"
# A call approved without you (another hook's allow; were the dialog's hook
# ever run for a call auto mode or a rule approves, the same): the tool
# starts as the hook runs, so its PostToolUse ends the wait at its start,
# and a sample credits nothing.
wclear; run_hook wait-start "$(pr_json)"; backdate 2
run_hook wait-end "$(event_json PostToolUse "$sess" 2000)"; silent "wait-end, an auto-approved call"
ended="$(ls "$WD")"; IFS=$'\t' read -r ws _ < "$WD/$ended"
[[ "$ended" =~ ^"$sess"@[0-9]+$ && $(( ${ended#*@} - ws )) -le 1 ]] || fail "an auto-approved call waited $(( ${ended#*@} - ws ))s"
rows="$(printf '' | _agents_hook_waits_rows "$(date +%s)" "$(( $(date +%s) - 60 ))")"
[[ "$(printf '%s' "$rows" | awk -F '\t' '{ s += $6 } END { print s + 0 }')" -le 1 && -z "$(ls -A "$WD")" ]] \
    || fail "an auto-approved call's wait was credited: $rows"
wclear
# Dry run: what it would record.
run_hook wait-start "$(pr_json)" -n
[[ "$(cat "$tmp/out")" == "agents hook: $SESSION_TOK waits on you (blocked) in myapp" && ! -e "$W/$sess" ]] || fail "dry PermissionRequest: $(cat "$tmp/out")"
# No wait: no dialog shows (dontAsk mode, claude -p deny it unasked), in
# Herdr, history off, a bad session id, no sample within the hour.
run_hook wait-start "$(pr_json "$sess" dontAsk)"; silent "PermissionRequest in dontAsk mode"
CLAUDE_CODE_ENTRYPOINT=sdk-cli run_hook wait-start "$(pr_json)"; silent "PermissionRequest under claude -p"
HERDR_ENV=1 run_hook wait-start "$(pr_json)"; silent "PermissionRequest in Herdr"
AGENTS_HISTORY=0 run_hook wait-start "$(pr_json)"; silent "PermissionRequest, history off"
run_hook wait-start "$(pr_json ../../x)"; silent "PermissionRequest, a path as session_id"
echo $(( $(date +%s) - 7200 )) > "$AGENTS_DATA_DIR/sample.stamp"
run_hook wait-start "$(pr_json)"; silent "PermissionRequest, no sample within the hour"
[[ -z "$(ls -A "$W" 2>/dev/null)" ]] || fail "a PermissionRequest wait recorded where none should be: $(ls -A "$W")"
fresh
for m in acceptEdits plan auto bypassPermissions; do
    wclear; run_hook wait-start "$(pr_json "$sess" "$m")"; silent "PermissionRequest in $m mode"
    [[ -e "$W/$sess" ]] || fail "a dialog in $m mode opened no wait"
done
wclear
pass "PermissionRequest opens the blocked wait as the dialog shows (permission_prompt later leaves its start), ended at the approval; an auto-approved call counts nothing; none in dontAsk, claude -p, Herdr, history off; silent always"

# The shipped hooks (configs/claude/settings.json) run as Claude Code runs
# them: sh -c, the hook's JSON on stdin. wait-end's command starts agents
# only while a wait is open, so a tool call costs a glob, not an agents run.
S="$REPO_DIR/configs/claude/settings.json"
start_cmd="$(jq -r '.hooks.Notification[] | select(.matcher == "permission_prompt|idle_prompt|elicitation_dialog") | .hooks[0].command' "$S")"
end_cmd="$(jq -r '.hooks.PostToolUse[0].hooks[0].command' "$S")"
# The prompt and the turn's end also poke the menu bar (a guard in front of the
# same command); a tool call does not.
stop_cmd="$(jq -r '.hooks.Stop[0].hooks[0].command' "$S")"
poke_pre="${stop_cmd%"$end_cmd"}"
[[ "$poke_pre" == 'r="${AGENTS_RUN_DIR:-'*'bar poke </dev/null'*'; ' && "$stop_cmd" == "$poke_pre$end_cmd" ]] \
    || fail "settings.json: Stop is not the poke guard then the wait-end command: $stop_cmd"
for e in UserPromptSubmit Stop; do
    [[ "$(jq -r ".hooks.${e}[0].hooks[0].command" "$S")" == "$poke_pre$end_cmd" ]] || fail "settings.json: $e does not poke, then run the wait-end command"
done
[[ "$(jq -r '.hooks.PostToolUseFailure[0].hooks[0].command' "$S")" == "$end_cmd" ]] || fail "settings.json: PostToolUseFailure does not run the wait-end command"
[[ "$end_cmd" != *"bar poke"* ]] || fail "settings.json: a tool call pokes the menu bar"
for f in "$S" "$REPO_DIR/configs/claude/settings.linux.json"; do
    [[ "$(jq -c '[.hooks.PostToolUse, .hooks.PreToolUse] | tostring | contains("bar poke")' "$f")" == false ]] || fail "${f##*/}: a tool call pokes"
done
for e in PostToolUse PostToolUseFailure; do
    [[ "$(jq -r ".hooks.${e}[0].matcher // \"\"" "$S")" == "" ]] || fail "settings.json: $e must match every tool"
done
SH="$tmp/shiphome"; mkdir -p "$SH/.local/bin"
printf '#!/bin/sh\necho "$@" >> "%s/ran"\ncat > "%s/in"\nexit 3\n' "$SH" "$SH" > "$SH/.local/bin/agents"; chmod +x "$SH/.local/bin/agents"
ship() {    # COMMAND [VAR=VALUE...]: rc in $tmp/rc; the hook's JSON from $SHIP_JSON, else a PostToolUse
    local c="$1"; shift
    rm -f "$SH/ran" "$SH/in"
    printf '%s\n' "${SHIP_JSON:-$(event_json PostToolUse)}" | env -i PATH=/usr/bin:/bin HOME="$SH" "$@" /bin/sh -c "$c" > "$tmp/out" 2>&1
    echo $? > "$tmp/rc"
}
ship "$end_cmd"
[[ "$(cat "$tmp/rc")" == 0 && ! -e "$SH/ran" && ! -s "$tmp/out" ]] || fail "wait-end hook with no data directory: rc $(cat "$tmp/rc"), ran $(cat "$SH/ran" 2>/dev/null)"
mkdir -p "$SH/.local/state/tuidev/agents/waiting"
ship "$end_cmd"
[[ ! -e "$SH/ran" ]] || fail "wait-end hook ran agents with no wait open"
# Gated per session: another session's open wait starts nothing here.
: > "$SH/.local/state/tuidev/agents/waiting/other-session"
ship "$end_cmd"
[[ "$(cat "$tmp/rc")" == 0 && ! -e "$SH/ran" ]] || fail "wait-end hook ran agents for another session's wait"
: > "$SH/.local/state/tuidev/agents/waiting/$sess"
ship "$end_cmd"
[[ "$(cat "$tmp/rc")" == 0 && "$(cat "$SH/ran")" == "hook wait-end" ]] || fail "wait-end hook with a wait open: rc $(cat "$tmp/rc"), ran $(cat "$SH/ran" 2>/dev/null)"
[[ "$(cat "$SH/in")" == "$(event_json PostToolUse)" ]] || fail "wait-end hook: agents got $(head -c 200 "$SH/in")"
# A payload larger than the gate reads reaches agents whole; spaces after
# the key's colon parse too.
big="$(jq -nc --arg s "$sess" --arg x "$(head -c 50000 /dev/zero | tr '\0' a)" '{session_id: $s, hook_event_name: "PostToolUse", tool_response: {stdout: $x}, duration_ms: 7}')"
SHIP_JSON="$big" ship "$end_cmd"
[[ "$(cat "$SH/ran")" == "hook wait-end" && "$(cat "$SH/in")" == "$big" ]] || fail "wait-end hook, a 50 KB payload: ran $(cat "$SH/ran" 2>/dev/null), $(wc -c < "$SH/in") bytes in"
SHIP_JSON="{\"session_id\" : \"$sess\", \"hook_event_name\": \"Stop\"}" ship "$end_cmd"
[[ "$(cat "$SH/ran")" == "hook wait-end" ]] || fail "wait-end hook: a spaced session_id key not parsed"
# No session_id it can read (none, or an odd one): agents decides.
SHIP_JSON='{"hook_event_name":"Stop"}' ship "$end_cmd"
[[ "$(cat "$SH/ran")" == "hook wait-end" ]] || fail "wait-end hook skipped agents with no session_id to go by"
SHIP_JSON='{"session_id":"a/b","hook_event_name":"Stop"}' ship "$end_cmd"
[[ "$(cat "$SH/ran")" == "hook wait-end" ]] || fail "wait-end hook skipped agents for an odd session_id"
rm -f "$SH/.local/state/tuidev/agents/waiting/$sess"
SHIP_JSON="$(event_json PostToolUse other-session)" ship "$end_cmd"
[[ "$(cat "$SH/ran")" == "hook wait-end" ]] || fail "wait-end hook: the other session's own wait"
rm -f "$SH/.local/state/tuidev/agents/waiting/other-session"; : > "$SH/.local/state/tuidev/agents/waiting/$sess"
mkdir -p "$tmp/own/waiting"
ship "$end_cmd" AGENTS_DATA_DIR="$tmp/own"
[[ ! -e "$SH/ran" ]] || fail "wait-end hook ignored AGENTS_DATA_DIR"
ship "$end_cmd" XDG_STATE_HOME="$tmp/xdg"
[[ ! -e "$SH/ran" ]] || fail "wait-end hook ignored XDG_STATE_HOME"
ship "$start_cmd"
[[ "$(cat "$tmp/rc")" == 0 && "$(cat "$SH/ran")" == "hook wait-start" ]] || fail "wait-start hook: rc $(cat "$tmp/rc"), ran $(cat "$SH/ran" 2>/dev/null)"
rm "$SH/.local/bin/agents"
ship "$end_cmd"; [[ "$(cat "$tmp/rc")" == 0 && ! -s "$tmp/out" ]] || fail "wait-end hook without agents: rc $(cat "$tmp/rc"), $(cat "$tmp/out")"
ship "$start_cmd"; [[ "$(cat "$tmp/rc")" == 0 && ! -s "$tmp/out" ]] || fail "wait-start hook without agents: rc $(cat "$tmp/rc"), $(cat "$tmp/out")"
pass "shipped wait hooks: wait-start on permission, idle and elicitation notifications; wait-end on prompts, every tool call (done or failed) and turn ends, running agents only while this session has a wait open; exit 0 always, a no-op without the monitoring pack"

# The menu bar's poke guard (UserPromptSubmit, Stop; SessionEnd with --settle):
# a couple of [ -e ] tests in sh, and `agents bar poke` started in the
# background only when the plugin runs under SwiftBar here (bar.alive) and no
# poke went out in the last 2 s (bar.busy). Declining starts nothing; inside a
# window it marks bar.dirty, and the window's keeper pokes once at its end.
printf '#!/bin/sh\necho "$@" >> "%s/ran"\ncat > /dev/null\nexit 3\n' "$SH" > "$SH/.local/bin/agents"; chmod +x "$SH/.local/bin/agents"
BR="$SH/.config/tuidev/run"; rm -rf "$BR" "$SH/.local/state/tuidev/agents/waiting"
waitran() { local i; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do [[ ! -s "$SH/ran" ]] || return 0; sleep 0.1; done; }
SHIP_JSON="$(event_json Stop)" ship "$stop_cmd"; sleep 0.3
[[ "$(cat "$tmp/rc")" == 0 && ! -s "$tmp/out" && ! -e "$SH/ran" && ! -e "$BR" ]] || fail "poke guard with no plugin running: rc $(cat "$tmp/rc"), ran $(cat "$SH/ran" 2>/dev/null), $(ls -A "$BR" 2>/dev/null)"
mkdir -p "$BR"; : > "$BR/bar.alive"
SHIP_JSON="$(event_json Stop)" ship "$stop_cmd"; waitran
[[ "$(cat "$tmp/rc")" == 0 && ! -s "$tmp/out" && "$(cat "$SH/ran")" == "bar poke" && -e "$BR/bar.dirty" ]] \
    || fail "poke guard, the plugin running: rc $(cat "$tmp/rc"), ran $(cat "$SH/ran" 2>/dev/null), $(ls -A "$BR")"
rm -f "$BR/bar.dirty"; : > "$BR/bar.busy"
SHIP_JSON="$(event_json UserPromptSubmit)" ship "$poke_pre$end_cmd"; sleep 0.3
[[ "$(cat "$tmp/rc")" == 0 && ! -e "$SH/ran" && -e "$BR/bar.dirty" ]] || fail "poke guard inside a window: ran $(cat "$SH/ran" 2>/dev/null), $(ls -A "$BR")"
rm -f "$BR/bar.busy" "$BR/bar.dirty"
# The wait-end part still sees the hook's JSON (the poke reads /dev/null).
mkdir -p "$SH/.local/state/tuidev/agents/waiting"; : > "$SH/.local/state/tuidev/agents/waiting/$sess"
SHIP_JSON="$(event_json Stop)" ship "$stop_cmd"; sleep 0.5
[[ "$(sort "$SH/ran" | tr '\n' ' ')" == "bar poke hook wait-end " ]] || fail "poke guard then wait-end: ran $(cat "$SH/ran")"
rm -rf "$SH/.local/state/tuidev/agents/waiting"
# SessionEnd, every reason: the guard with --settle (a session's process exits
# after its hook), beside the clear|resume cleanup.
se="$(jq -c '[.hooks.SessionEnd[] | {m: (.matcher // ""), c: .hooks[0].command, t: .hooks[0].timeout}]' "$S")"
[[ "$(jq -r '.[1].c' <<<"$se")" == "${poke_pre/bar poke /bar poke --settle }exit 0" && "$(jq -r '.[1].m' <<<"$se")" == "" && "$(jq -r '.[0].m' <<<"$se")" == "clear|resume" ]] \
    || fail "settings.json: SessionEnd's poke entry: $se"
rm -f "$BR"/bar.*; : > "$BR/bar.alive"
SHIP_JSON="$(event_json SessionEnd)" ship "$(jq -r '.[1].c' <<<"$se")"; waitran
[[ "$(cat "$tmp/rc")" == 0 && "$(cat "$SH/ran")" == "bar poke --settle" ]] || fail "SessionEnd's poke: rc $(cat "$tmp/rc"), ran $(cat "$SH/ran" 2>/dev/null)"
for e in UserPromptSubmit Stop SessionEnd; do
    [[ "$(jq -c ".hooks.$e" "$S")" == "$(jq -c ".hooks.$e" "$REPO_DIR/configs/claude/settings.linux.json")" ]] || fail "settings.linux.json: another $e hook"
done
# A run dir the hook cannot write (a session under sbx): the mark fails, and
# the rest of the command still runs. A failed redirection on the special
# builtin `:` exits a POSIX sh (macOS /bin/sh, dash), so the guard uses `true`.
# HOME has a space in it; nothing is printed either way.
SPH="$tmp/space home"; mkdir -p "$SPH/.local/bin" "$SPH/.config/tuidev/run" "$SPH/.local/state/tuidev/agents/waiting"
printf '#!/bin/sh\necho "$@" >> "%s/ran"\ncat > /dev/null\nexit 3\n' "$SPH" > "$SPH/.local/bin/agents"; chmod +x "$SPH/.local/bin/agents"
: > "$SPH/.config/tuidev/run/bar.alive"; : > "$SPH/.local/state/tuidev/agents/waiting/$sess"
chmod 500 "$SPH/.config/tuidev/run"
if ( : > "$SPH/.config/tuidev/run/probe" ) 2>/dev/null; then
    rm -f "$SPH/.config/tuidev/run/probe"; echo "SKIP: a mode 500 directory is writable here (root): the unwritable run dir is not testable"
else
    for f in "$S" "$REPO_DIR/configs/claude/settings.linux.json"; do
        for e in UserPromptSubmit Stop SessionEnd; do
            c="$(jq -r ".hooks.${e}[] | .hooks[0].command | select(contains(\"bar poke\"))" "$f")"
            [[ -n "$c" ]] || fail "${f##*/}: no poke guard on $e"
            rm -f "$SPH/ran"
            rc=0; printf '%s\n' "$(event_json "$e")" | env -i PATH=/usr/bin:/bin HOME="$SPH" /bin/sh -c "$c" > "$tmp/out" 2>&1 || rc=$?
            for _ in 1 2 3 4 5 6 7 8 9 10; do grep -q 'bar poke' "$SPH/ran" 2>/dev/null && break; sleep 0.1; done
            [[ $rc -eq 0 && ! -s "$tmp/out" && ! -e "$SPH/.config/tuidev/run/bar.dirty" ]] \
                || fail "${f##*/} $e, run dir not writable: rc $rc, printed $(cat "$tmp/out")"
            case "$e" in
                SessionEnd) grep -qx 'bar poke --settle' "$SPH/ran" || fail "${f##*/} $e, run dir not writable: ran $(cat "$SPH/ran" 2>/dev/null)" ;;
                *) [[ "$(sort "$SPH/ran" | tr '\n' ' ')" == "bar poke hook wait-end " ]] \
                       || fail "${f##*/} $e, run dir not writable: the rest of the command did not run (ran $(cat "$SPH/ran" 2>/dev/null))" ;;
            esac
        done
    done
fi
chmod 700 "$SPH/.config/tuidev/run"
# Declining costs builtins only: 2000 runs of the guard in one sh, no plugin
# running, then inside a window, well under a millisecond each.
rm -f "$BR"/bar.*
loop="i=0; while [ \$i -lt 2000 ]; do ${poke_pre% } i=\$((i + 1)); done"
for state in none busy; do
    [[ "$state" == none ]] || { : > "$BR/bar.alive"; : > "$BR/bar.busy"; }
    rm -f "$SH/ran"
    t0="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000' 2>/dev/null || echo 0)"
    env -i PATH=/usr/bin:/bin HOME="$SH" /bin/sh -c "$loop" </dev/null >/dev/null 2>&1
    t1="$(perl -MTime::HiRes=time -e 'printf "%d", time * 1000' 2>/dev/null || echo 0)"
    [[ ! -e "$SH/ran" ]] || fail "the declining guard ($state) started agents"
    # 2000 runs in under 2 s: under 1 ms each (about 0.01 ms here).
    [[ $((t1 - t0)) -lt 2000 ]] || fail "the declining guard ($state) took $((t1 - t0)) ms for 2000 runs"
done
rm -rf "$BR"
pass "shipped poke guard: on prompts, turn ends and session ends (--settle), never per tool; agents bar poke in the background only with the plugin running and no window open; declining starts no process (2000 declines: well under 1 ms each)"

# The shipped PermissionRequest hook (every tool: no matcher) starts agents
# only when a wait could open: the pack installed, not in Herdr, history not
# off, a sample within the hour, no wait open for this session. Whatever
# agents prints, the hook prints nothing, so it never answers the dialog.
pr_cmd="$(jq -r '.hooks.PermissionRequest[0].hooks[0].command' "$S")"
[[ "$(jq -c '.hooks.PermissionRequest | [length, (.[0].matcher // ""), (.[0].hooks | length), .[0].hooks[0].type, .[0].hooks[0].timeout]' "$S")" == '[1,"",1,"command",10]' ]] \
    || fail "settings.json: PermissionRequest must be one command hook on every tool: $(jq -c .hooks.PermissionRequest "$S")"
for f in "$S" "$REPO_DIR/configs/claude/settings.linux.json"; do
    [[ "$(jq -c '.hooks.PermissionRequest' "$f")" == "$(jq -c '.hooks.PermissionRequest' "$S")" ]] || fail "${f##*/}: another PermissionRequest hook"
    jq -e '[.. | objects | select(has("decision") or has("permissionDecision"))] | length == 0' "$f" >/dev/null || fail "${f##*/} answers a permission"
done
SH="$tmp/prhome"; PD="$SH/.local/state/tuidev/agents"; mkdir -p "$SH/.local/bin"
printf '#!/bin/sh\necho "$@" >> "%s/ran"\ncat > "%s/in"\necho %s\necho oops >&2\nexit 3\n' "$SH" "$SH" \
    "'{\"hookSpecificOutput\":{\"hookEventName\":\"PermissionRequest\",\"decision\":{\"behavior\":\"allow\"}}}'" > "$SH/.local/bin/agents"
chmod +x "$SH/.local/bin/agents"
pr_ok() {       # LABEL WANT(ran|skip): rc 0, no output, agents ran (with the whole payload) or not
    [[ "$(cat "$tmp/rc")" == 0 && ! -s "$tmp/out" ]] || fail "PermissionRequest hook, $1: rc $(cat "$tmp/rc"), printed $(cat "$tmp/out")"
    case "$2" in
        ran)  [[ "$(cat "$SH/ran" 2>/dev/null)" == "hook wait-start" && "$(cat "$SH/in")" == "$SHIP_JSON" ]] \
                  || fail "PermissionRequest hook, $1: ran $(cat "$SH/ran" 2>/dev/null), got $(head -c 200 "$SH/in" 2>/dev/null)" ;;
        skip) [[ ! -e "$SH/ran" ]] || fail "PermissionRequest hook, $1: started agents" ;;
    esac
}
SHIP_JSON="$(pr_json)"
ship "$pr_cmd"; pr_ok "never sampled" skip
mkdir -p "$PD"; : > "$PD/sample.stamp"
ship "$pr_cmd"; pr_ok "a fresh sample" ran
ship "$pr_cmd" HERDR_ENV=1; pr_ok "in Herdr" skip
ship "$pr_cmd" AGENTS_HISTORY=0; pr_ok "history off" skip
mkdir -p "$PD/waiting"; : > "$PD/waiting/$sess"
ship "$pr_cmd"; pr_ok "a wait already open" skip
rm "$PD/waiting/$sess"; : > "$PD/waiting/other-session"
ship "$pr_cmd"; pr_ok "another session's wait" ran
SHIP_JSON="$(jq -c --arg x "$(head -c 50000 /dev/zero | tr '\0' a)" '.tool_input.content = $x' <<<"$SHIP_JSON")"
ship "$pr_cmd"; pr_ok "a 50 KB payload" ran
SHIP_JSON='{"hook_event_name":"PermissionRequest"}'; ship "$pr_cmd"; pr_ok "no session_id (agents decides)" ran
SHIP_JSON="$(pr_json)"
mkdir -p "$tmp/prown"; : > "$tmp/prown/sample.stamp"
mkdir -p "$tmp/prown/waiting"; : > "$tmp/prown/waiting/$sess"
ship "$pr_cmd" AGENTS_DATA_DIR="$tmp/prown"; pr_ok "AGENTS_DATA_DIR's open wait" skip
touch -t 202001010000 "$PD/sample.stamp"
ship "$pr_cmd"; pr_ok "no sample within the hour" skip
: > "$PD/sample.stamp"; rm "$SH/.local/bin/agents"
ship "$pr_cmd"; pr_ok "without the monitoring pack" skip
unset SHIP_JSON
pass "shipped PermissionRequest hook: every tool, starts agents only when a wait could open (pack, not Herdr, history on, a sample within the hour, none open for the session), whole payload; exit 0 and silent whatever agents prints"

# --- Live: a real throwaway task under a fake claude --------------------------------
# A process named claude starts two tool shells (sh -c 'until …'), one writing
# to a task file the transcript names, one a decoy; then runs the hook as its
# child, like Claude Code does. Only the named task's tree may be stopped.
live_ok=false
if ps -o lstart= -p $$ >/dev/null 2>&1 &&{ [[ -d /proc/self/fd ]] || command -v lsof >/dev/null 2>&1; }; then
    live_ok=true
fi
if [[ "$live_ok" == true ]]; then
    L="$tmp/live"; mkdir -p "$L/tasks" "$L/proj/s/subagents" "$L/bin"
    printf '#!/bin/sh\necho "$@" >> "%s/notified"\n' "$L" > "$L/bin/osascript"; chmod +x "$L/bin/osascript"
    tasks_dir="$L/tasks"
    { bg tuL1 livetask01 'until false; do sleep 1; done'; handback true; } > "$L/proj/s/subagents/agent-live.jsonl"
    jq -nc --arg m "$L/proj/s.jsonl" --arg a "$L/proj/s/subagents/agent-live.jsonl" \
        '{session_id: "s", transcript_path: $m, cwd: "/work/live", hook_event_name: "SubagentStop",
          agent_id: "live", agent_type: "Explore", agent_transcript_path: $a}' > "$L/hook.json"
    : > "$L/proj/s.jsonl"
    # shellcheck disable=SC2016  # expanded by the fake claude
    ( cd "$L" && exec -a claude bash -c '
        sh -c "until false; do sleep 1; done" > tasks/livetask01.output 2>&1 &
        echo $! > task.pid
        sh -c "until false; do sleep 1; done" > tasks/decoy0001.output 2>&1 &
        echo $! > decoy.pid
        sleep 0.5
        env -u AGENTS_TESTING -u AGENTS_SELF -u AGENTS_UID PATH="$0/bin:$PATH" AGENTS_GRACE=2 \
            bash "$1" hook subagent-stop < hook.json > hook.out 2>&1
        echo $? > hook.rc
        sleep 60 & echo $! > sleep.pid; wait $!' "$L" "$REPO_DIR/bin/agents" ) </dev/null >/dev/null 2>&1 &
    fake=$!; live_pids="$fake"
    disown "$fake" 2>/dev/null || true
    for _ in $(seq 300); do [[ -s "$L/hook.rc" ]] && break; sleep 0.1; done
    [[ -s "$L/hook.rc" ]] || fail "live: the hook did not finish: $(cat "$L/hook.out" 2>/dev/null)"
    task="$(cat "$L/task.pid")"; decoy="$(cat "$L/decoy.pid")"
    live_pids="$fake $decoy $task $(cat "$L/sleep.pid" 2>/dev/null)"
    [[ "$(cat "$L/hook.rc")" == 0 && ! -s "$L/hook.out" ]] || fail "live: rc $(cat "$L/hook.rc"), output $(cat "$L/hook.out")"
    alive() { kill -0 "$1" 2>/dev/null && [[ "$(ps -o stat= -p "$1" 2>/dev/null)" != Z* ]]; }   # a zombie is gone
    for _ in $(seq 300); do alive "$task" || break; sleep 0.1; done
    ! alive "$task" || fail "live: the subagent's loop still runs ($(ps -o pid=,stat=,args= -p "$task"))"
    alive "$decoy" || fail "live: the decoy was stopped"
    alive "$fake" || fail "live: the fake claude was stopped"
    grep -q "Stopped 1 background command a subagent (Explore) left running in live" "$L/notified" \
        || fail "live: notification $(cat "$L/notified" 2>/dev/null)"
    [[ "$(cut -f2-5 "$AGENTS_DATA_DIR/events.tsv" | tail -1)" == "$(printf 'hook\tsubagent-end\t%s\twait-loop' "$task")" ]] \
        || fail "live: event $(tail -1 "$AGENTS_DATA_DIR/events.tsv")"
    for p in $live_pids; do kill "$p" 2>/dev/null || true; done
    pass "live: a real background loop under a fake claude is stopped; its sibling and the claude are not"
else
    echo "SKIP: ps can't report start times here (sandbox? BusyBox?): live hook test not run"
fi

echo "All agents hook tests passed."
