#!/bin/bash
# shellcheck disable=SC2015,SC2016  # "A && B || fail" fails on either, as meant; stubs expand when they run
# Tests for scripts/mem.sh (tuidev mem) and scripts/tune.sh (tuidev tune):
# the tiers of the memory fixes, that only agents' own two commands ever
# run, and that tune passes the same flags to each audit and stops on quit.
# Run: bash scripts/lib/test_mem.sh  -> exit 0 on pass.
#
# `agents` is a stub that answers from files and records how it was called;
# no real process is looked at or stopped. tune runs against stub audits.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

export HOME="$tmp/home" TUIDEV_NO_COLOR=1 TUIDEV_STATE_DIR="$tmp/home/.config/tuidev"
unset DRY_RUN AGENT_HANDOFF_CLI TUIDEV_HANDOFF_PART TUIDEV_HANDOFF_AGENT TUIDEV_FIX_QUIT_FILE XDG_CONFIG_HOME
mkdir -p "$HOME" "$tmp/bin" "$tmp/state"
export PATH="$tmp/bin:/usr/bin:/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# The stub: doctor --tsv and reap -n print a file each; mem restart mends
# the guard's row; reap -y empties the reap plan. Every call is recorded.
cat > "$tmp/bin/agents" <<EOF
#!/bin/bash
echo "\$*" >> "$tmp/state/calls"
if [[ -t 0 ]]; then echo "stdin is a terminal: \$*" >> "$tmp/state/calls"; fi
case "\$*" in
    "doctor --tsv") cat "$tmp/state/doctor"; ! grep -q '^fail' "$tmp/state/doctor" ;;   # exit 1 on a failed row, as agents does
    "reap -n")      cat "$tmp/state/reap"
                    if [[ -e "$tmp/state/reap.next" ]]; then mv "$tmp/state/reap.next" "$tmp/state/reap"; fi
                    [[ ! -e "$tmp/state/reap.fail" ]] ;;
    "mem show")     printf 'MEMORY  32%% used of 48.0G\nGUARD   on\n\nINCIDENTS\n  an old incident\n' ;;
    "mem restart")  printf 'ok\tmemory guard\ton (pid 77)\t\n' > "$tmp/state/doctor" ;;
    "reap -y")      echo "no stale processes" > "$tmp/state/reap" ;;
    *)              echo "unexpected: \$*" >> "$tmp/state/calls"; exit 9 ;;
esac
EOF
chmod +x "$tmp/bin/agents"
guard_stopped() { printf 'ok\tsampler\tfine\t\nfail\tmemory guard\tinstalled, but no guard runs\tagents mem restart\n' > "$tmp/state/doctor"; }
guard_on()      { printf 'ok\tmemory guard\ton (pid 77)\t\n' > "$tmp/state/doctor"; }
reap_two() {
    printf '  4242   node · stale: its agent is gone · safe to stop\n  4250   sleep · stale · safe to stop\ndry run: would send SIGTERM to 2 process(es), then SIGKILL to any left after 5s\nleft out: 1 flagged "check first" (agents reap --all includes them; agents why PID explains one)\n' > "$tmp/state/reap"
}
reap_none() { echo "no stale processes" > "$tmp/state/reap"; }
calls() { cat "$tmp/state/calls" 2>/dev/null || true; }
mem() { "$SCRIPT_DIR/../mem.sh" "$@"; }

# 1. The report: the guard, the leftovers, each fix with its tier. Reading
#    runs agents' read-only commands and nothing else.
guard_stopped; reap_two
out="$(mem < /dev/null 2>&1)"
[[ "$out" == *"MEMORY  32% used"* && "$out" != *"an old incident"* ]] || fail "the memory header: $out"
[[ "$out" == *"⚠ Memory guard: installed, but no guard runs"*"⚠ Leftover processes: 2 that agents calls safe to stop"*"4242   node"* ]] || fail "the report: $out"
[[ "$out" == *"fix (SAFE, --fix does this): agents mem restart"*"fix (CONFIRM, --fix asks at a terminal): agents reap -y"*"undo: none: a stopped process is not started again"* ]] \
    || fail "the fixes and their tiers: $out"
[[ "$out" == *'fix (NEVER automated: they may be doing work only you can judge): agents why PID'* ]] || fail "the check-first leftovers are not NEVER: $out"
[[ "$(calls | sort -u | tr '\n' ',')" == "doctor --tsv,mem show,reap -n," ]] || fail "the report ran something else: $(calls)"
pass "report: the guard, the leftovers and each fix's tier; only agents' read-only commands run"

# 1b. doctor exits 1 when another of its rows failed (the sampler): the
#     guard's row is still read. A row that is neither ok nor failed (no
#     guard installed) is information, with the command that brings one.
printf 'fail\tsampler\tno sampler has run yet\tx\nok\tmemory guard\ton (pid 77)\t\n' > "$tmp/state/doctor"; reap_none
out="$(mem < /dev/null 2>&1)"
[[ "$out" == *"✓ Memory guard: on (pid 77)"* && "$out" != *"has no row"* ]] || fail "a failed sampler row hid the guard's: $out"
printf 'warn\tmemory guard\tnothing runs one here (dev.tuidev.memguard is not installed)\ttuidev install --pack monitoring\n' > "$tmp/state/doctor"
out="$(mem < /dev/null 2>&1)"
[[ "$out" == *"ℹ Memory guard: nothing runs one here (dev.tuidev.memguard is not installed)"*"fix: tuidev install --pack monitoring"* && "$out" != *"⚠"* ]] \
    || fail "no guard installed: $out"
guard_stopped; reap_two; : > "$tmp/state/calls"
pass "the guard's row is read when doctor exits 1; no guard installed is information with the command"

# 1c. A long list is shown whole: the fix stops every process on it.
{ for p in $(seq 4300 4349); do printf '  %s   node · stale · safe to stop\n' "$p"; done
  echo "dry run: would send SIGTERM to 50 process(es), then SIGKILL to any left after 5s"; } > "$tmp/state/reap"
out="$(mem < /dev/null 2>&1)"
[[ "$out" == *"    4300   node"* && "$out" == *"    4349   node"* && "$out" == *"would send SIGTERM to 50 process(es)"* ]] || fail "a long list was cut: $out"
reap_two
pass "report: a list of 50 leftovers is shown whole, the count line included"

# 2. --fix without a terminal: the plan and the command to run; nothing runs.
: > "$tmp/state/calls"
out="$(mem --fix 2>&1 <<< "y")"
[[ "$out" == *"Plan: the fixes --fix offers"*"[SAFE] agents mem restart"*"[CONFIRM] agents reap -y"*"asks: only at a terminal; --yes never runs it"*"Not a terminal and no --yes: nothing changed. Run 'tuidev mem --fix' in a terminal"* ]] \
    || fail "--fix without a terminal: $out"
! grep -qx "mem restart\|reap -y" <<<"$(calls)" || fail "--fix without a terminal ran a fix: $(calls)"
pass "no terminal, no --yes: the plan and the command to run; nothing runs"

# 3. --dry-run: what would run; nothing runs, nothing is logged.
: > "$tmp/state/calls"
out="$(mem --dry-run < /dev/null 2>&1)"
[[ "$out" == *"[DRY RUN] agents mem restart"*"[DRY RUN] agents reap -y"*"Dry run: nothing changed"* ]] || fail "--dry-run: $out"
! grep -qx "mem restart\|reap -y" <<<"$(calls)" && [[ ! -e "$TUIDEV_STATE_DIR/disk.log" ]] || fail "--dry-run ran or logged: $(calls)"
out="$(mem --dry-run --yes < /dev/null 2>&1)"
[[ "$out" == *"[DRY RUN] agents mem restart"*"skipped (CONFIRM): agents reap -y"* && "$out" != *"[DRY RUN] agents reap -y"* ]] || fail "--dry-run --yes: $out"
pass "--dry-run: the commands are printed, nothing runs or is logged; with --yes it shows what --yes would skip"

# 4. --fix --yes: the SAFE fix alone. The CONFIRM one is skipped with its
#    line, the change is logged with its undo, and the checks run again.
: > "$tmp/state/calls"
out="$(mem --fix --yes 2>&1 <<< "y")"
grep -qx "mem restart" <<<"$(calls)" || fail "--fix --yes did not restart the guard: $(calls)"
! grep -q "reap -y\|reap --all\|unexpected\|stdin is a terminal" <<<"$(calls)" || fail "--fix --yes ran a CONFIRM fix, or something else: $(calls)"
[[ "$out" == *"skipped (CONFIRM): agents reap -y: it runs only after a yes typed at a terminal (--yes does not cover it). Run 'tuidev mem --fix' in a terminal, without --yes."* ]] \
    || fail "the skipped reap was not said: $out"
[[ "$out" == *"1 of 2 applied"*"Measured again"*"memory guard: fail before, ok now"*"leftover processes safe to stop: 2 before, 2 now"* ]] || fail "no before and after: $out"
grep -qE '^[0-9TZ:-]+	mem	mem	agents mem restart	0	-	-	none needed; AGENTS_MEM_GUARD=off' "$TUIDEV_STATE_DIR/disk.log" || fail "not logged with its undo: $(cat "$TUIDEV_STATE_DIR/disk.log")"
pass "--fix --yes: restarts the guard (SAFE), never reaps (CONFIRM), logs the undo and measures again"

# 5. Only "check first" leftovers: nothing to run, whatever the flags.
guard_on
echo 'nothing safe to stop; left out: 3 flagged "check first" (agents reap --all includes them; agents why PID explains one)' > "$tmp/state/reap"
: > "$tmp/state/calls"
out="$(mem --fix --yes < /dev/null 2>&1)"
[[ "$out" == *"✓ Memory guard: on (pid 77)"*'none safe to stop; 3 flagged "check first"'*"Nothing here can be fixed for you"* ]] || fail "check-first only: $out"
[[ "$(calls | sort -u | tr '\n' ',')" == "doctor --tsv,mem show,reap -n," ]] || fail "check-first leftovers were touched: $(calls)"
# A process table that cannot be read is said, not called clean.
echo "agents: cannot read the process table" > "$tmp/state/reap"; touch "$tmp/state/reap.fail"
out="$(mem < /dev/null 2>&1)"
[[ "$out" == *"Leftover processes: could not be read: agents: cannot read the process table"* && "$out" != *"✓ Leftover"* ]] || fail "an unreadable process table: $out"
rm "$tmp/state/reap.fail"
pass "\"check first\" leftovers are NEVER run; an unreadable process table is said"

# 6. At a terminal (a pty from script(1), where there is one): a typed yes
#    runs agents reap -y, and agents itself is given no terminal to ask at.
guard_on; reap_two
cat > "$tmp/at-tty.sh" <<EOF
export HOME="$HOME" TUIDEV_NO_COLOR=1 TUIDEV_STATE_DIR="$TUIDEV_STATE_DIR" PATH="$PATH"
if [[ -t 0 && -t 1 ]]; then touch "$tmp/tty.ok"; fi
"$SCRIPT_DIR/../mem.sh" --fix
EOF
with_tty() {
    if script -q /dev/null true >/dev/null 2>&1 < /dev/null; then
        { sleep 1.5; printf '%b' "$1"; sleep 1; } | script -q /dev/null bash "$tmp/at-tty.sh" >/dev/null 2>&1 || true
    else
        { sleep 1.5; printf '%b' "$1"; sleep 1; } | script -qec "bash '$tmp/at-tty.sh'" /dev/null >/dev/null 2>&1 || true
    fi
}
: > "$tmp/state/calls"; rm -f "$tmp/tty.ok"
with_tty 'n\n'
if [[ ! -e "$tmp/tty.ok" ]]; then
    pass "at a terminal: skipped, script(1) gives no pty here"
else
    ! grep -qx "reap -y" <<<"$(calls)" || fail "a no ran the reap: $(calls)"
    with_tty 'a\n'
    ! grep -qx "reap -y" <<<"$(calls)" || fail "'all' ran a CONFIRM fix: $(calls)"
    with_tty 'y\n'
    grep -qx "reap -y" <<<"$(calls)" || fail "a typed yes did not run the reap: $(calls)"
    ! grep -q "stdin is a terminal: reap -y\|unexpected" <<<"$(calls)" || fail "agents was given the terminal: $(calls)"
    pass "at a terminal: no and 'all' leave the leftovers; a typed yes runs agents reap -y, with no terminal of its own"
    # The yes was for the list shown: when agents would stop other processes
    # by the time it is typed, nothing is stopped.
    reap_two
    printf '  5555   python · stale · safe to stop\ndry run: would send SIGTERM to 1 process(es), then SIGKILL to any left after 5s\n' > "$tmp/state/reap.next"
    : > "$tmp/state/calls"
    with_tty 'y\n'
    [[ "$(grep -cx 'reap -n' "$tmp/state/calls")" -ge 2 ]] || fail "the plan was not read again after the yes: $(calls)"
    [[ "$(grep -cx 'reap -y' "$tmp/state/calls")" == 0 ]] || fail "a yes to one list stopped another: $(calls)"
    rm -f "$tmp/state/reap.next"
    pass "at a terminal: a yes stops nothing when agents' list changed since it was shown"
fi

# 7. --agent: the findings and the rules in a prompt file; nothing started.
printf '#!/bin/bash\necho started >> "%s/state/agent.calls"\n' "$tmp" > "$tmp/bin/claude"; chmod +x "$tmp/bin/claude"
guard_stopped; reap_two; : > "$tmp/state/calls"
out="$(mem --agent 2>&1 <<< "y")"
f="$(find "$TUIDEV_STATE_DIR/handoff" -name 'mem-*.md' 2>/dev/null | head -n 1)"
[[ -n "$f" && "$out" == *"Prompt written: $f"*'claude "$(cat '* && ! -e "$tmp/state/agent.calls" ]] || fail "--agent: $out"
grep -q "\[CONFIRM\] agents reap -y" "$f" && grep -q "\[NEVER\] 1 leftover process(es) flagged" "$f" && grep -q "Ask me before each deletion or change" "$f" \
    || fail "the prompt lacks the findings or the rules: $(cat "$f")"
! grep -qx "mem restart\|reap -y" <<<"$(calls)" || fail "--agent ran a fix: $(calls)"
rm -rf "$TUIDEV_STATE_DIR/handoff"
pass "--agent: a prompt with the findings and the rules, the command printed, nothing started or fixed"

# 7b. The audit's exit is its own: a prompt that cannot be written is one
#     line, and an agent that exits non-zero is the agent's outcome.
touch "$tmp/not-a-dir"
rc=0; out="$(TUIDEV_STATE_DIR="$tmp/not-a-dir" mem --agent 2>&1 < /dev/null)" || rc=$?
[[ "$rc" == 0 && "$out" == *"The prompt could not be written under"*"nothing was handed off."* && "$out" != *"agent_handoff:"* ]] \
    || fail "an unwritable handoff folder: exit $rc: $out"
printf '#!/bin/bash\necho started >> "%s/state/agent.calls"\nexit 7\n' "$tmp" > "$tmp/bin/claude"
cat > "$tmp/agent-tty.sh" <<EOF
export HOME="$HOME" TUIDEV_NO_COLOR=1 TUIDEV_STATE_DIR="$TUIDEV_STATE_DIR" PATH="$PATH" AGENT_HANDOFF_CLI=claude
if [[ -t 0 && -t 1 ]]; then touch "$tmp/tty.ok"; fi
rc=0; "$SCRIPT_DIR/../mem.sh" --agent || rc=\$?
echo "\$rc" > "$tmp/agent.rc"
EOF
rm -f "$tmp/tty.ok" "$tmp/agent.rc" "$tmp/state/agent.calls"
if script -q /dev/null true >/dev/null 2>&1 < /dev/null; then
    { sleep 1.5; printf 'y\n'; sleep 1.5; } | script -q /dev/null bash "$tmp/agent-tty.sh" >/dev/null 2>&1 || true
else
    { sleep 1.5; printf 'y\n'; sleep 1.5; } | script -qec "bash '$tmp/agent-tty.sh'" /dev/null >/dev/null 2>&1 || true
fi
if [[ ! -e "$tmp/tty.ok" ]]; then
    pass "the audit's exit is its own: an unwritable folder is one line, exit 0 (the agent's exit: skipped, script(1) gives no pty here)"
else
    [[ -e "$tmp/state/agent.calls" && "$(cat "$tmp/agent.rc" 2>/dev/null)" == 0 ]] \
        || fail "an agent that exits 7 changed mem's exit: $(cat "$tmp/agent.rc" 2>/dev/null) $(cat "$tmp/state/agent.calls" 2>/dev/null)"
    pass "the audit's exit is its own: an unwritable folder is one line, an agent that exits 7 leaves exit 0"
fi
rm -rf "$TUIDEV_STATE_DIR/handoff" "$tmp/state/agent.calls"
printf '#!/bin/bash\necho started >> "%s/state/agent.calls"\n' "$tmp" > "$tmp/bin/claude"

# 8. Without the monitoring pack: said, exit 0, nothing run.
mkdir -p "$tmp/copy"; cp -R "$SCRIPT_DIR/.." "$tmp/copy/scripts"
rc=0; out="$(PATH="/usr/bin:/bin" "$tmp/copy/scripts/mem.sh" --fix --yes < /dev/null 2>&1)" || rc=$?
[[ "$rc" == 0 && "$out" == *"comes with the monitoring pack: tuidev install --pack monitoring"* ]] || fail "without agents: $rc $out"
rc=0; mem --bogus >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "a bad option exit $rc"
pass "without agents it says which pack has it and exits 0; a bad option exits 2"

# 9. tuidev tune: the same flags to each audit, in order; --quick to disk
#    alone; --agent collects each audit's findings into one prompt.
T="$tmp/tune/scripts"
mkdir -p "$T/lib"
cp "$SCRIPT_DIR/../tune.sh" "$T/"; cp "$SCRIPT_DIR/ui.sh" "$SCRIPT_DIR/fix.sh" "$SCRIPT_DIR/agent_handoff.sh" "$T/lib/"
for a in perf mem disk; do
    cat > "$T/$a.sh" <<EOF
#!/bin/bash
echo "$a \$*" >> "$tmp/state/tune.calls"
case " \$* " in *" --agent "*) printf '## $a findings\n\n- [NEVER] $a item\n\n' >> "\$TUIDEV_HANDOFF_PART" ;; esac
if [[ -e "$tmp/state/quit-in-$a" ]]; then : > "\$TUIDEV_FIX_QUIT_FILE"; fi
if [[ -e "$tmp/state/fail-in-$a" ]]; then exit 3; fi
exit 0
EOF
    chmod +x "$T/$a.sh"
done
tune_calls() { tr '\n' ',' < "$tmp/state/tune.calls"; }
"$T/tune.sh" < /dev/null > /dev/null 2>&1 || fail "tune failed"
[[ "$(tune_calls)" == "perf ,mem ,disk ," ]] || fail "tune's report run: $(tune_calls)"
: > "$tmp/state/tune.calls"
"$T/tune.sh" --fix --yes --quick < /dev/null > /dev/null 2>&1 || fail "tune --fix --yes failed"
[[ "$(tune_calls)" == "perf --fix --yes,mem --fix --yes,disk --fix --yes --quick," ]] || fail "tune's flags: $(tune_calls)"
: > "$tmp/state/tune.calls"
"$T/tune.sh" --dry-run < /dev/null > /dev/null 2>&1 || fail "tune --dry-run failed"
[[ "$(tune_calls)" == "perf --dry-run,mem --dry-run,disk --dry-run," ]] || fail "tune --dry-run: $(tune_calls)"
# A failing audit does not stop the next; a quit does.
: > "$tmp/state/tune.calls"; touch "$tmp/state/fail-in-perf"
out="$("$T/tune.sh" --fix < /dev/null 2>&1)" || fail "tune failed when an audit did"
[[ "$(tune_calls)" == "perf --fix,mem --fix,disk --fix," && "$out" == *"tuidev perf ended with exit 3"* ]] || fail "a failing audit: $(tune_calls) $out"
rm "$tmp/state/fail-in-perf"; : > "$tmp/state/tune.calls"; touch "$tmp/state/quit-in-perf"
out="$("$T/tune.sh" --fix < /dev/null 2>&1)"
[[ "$(tune_calls)" == "perf --fix," && "$out" == *"You quit: tuidev mem was not run."*"You quit: tuidev disk was not run."* ]] || fail "quit did not stop tune: $(tune_calls) $out"
rm "$tmp/state/quit-in-perf"; : > "$tmp/state/tune.calls"
out="$("$T/tune.sh" --agent 2>&1 <<< "y")"
f="$(find "$TUIDEV_STATE_DIR/handoff" -name 'tune-*.md' 2>/dev/null | head -n 1)"
[[ -n "$f" && "$(tune_calls)" == "perf --agent,mem --agent,disk --agent," && "$out" == *"Prompt written: $f"*'claude "$(cat '* ]] || fail "tune --agent: $(tune_calls) $out"
[[ "$(grep -c '^## .* findings$' "$f")" == 3 ]] && grep -q "No sudo" "$f" && [[ "$(grep -c 'Ask me before each deletion or change' "$f")" == 1 ]] \
    || fail "tune's prompt is not the rules once and three sections: $(cat "$f")"
[[ ! -e "$tmp/state/agent.calls" ]] || fail "tune --agent started an agent"
: > "$tmp/state/tune.calls"; rc=0
out="$(TUIDEV_STATE_DIR="$tmp/not-a-dir" "$T/tune.sh" --agent 2>&1 < /dev/null)" || rc=$?
[[ "$rc" == 0 && "$out" == *"nothing was handed off."* ]] || fail "tune --agent with an unwritable handoff folder: exit $rc: $out"
rc=0; "$T/tune.sh" --bogus >/dev/null 2>&1 || rc=$?
[[ "$rc" == 2 ]] || fail "tune: a bad option exit $rc"
[[ -z "$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'tuidev-tune.*' -newer "$tmp/bin/agents" 2>/dev/null)" ]] || fail "tune left its work folder behind"
pass "tune: perf, mem, disk with the same flags; --quick to disk alone; a quit stops the run; --agent is one prompt, nothing started"

# 10. tune at a terminal (a pty from script(1), where there is one): a y
#     typed while the audits ran does not answer tune's last question.
cat > "$T/perf.sh" <<EOF
#!/bin/bash
echo "perf \$*" >> "$tmp/state/tune.calls"
sleep 1.5
printf '## perf findings\n\n- [NEVER] perf item\n\n' >> "\$TUIDEV_HANDOFF_PART"
exit 0
EOF
cat > "$tmp/tune-tty.sh" <<EOF
export HOME="$HOME" TUIDEV_NO_COLOR=1 TUIDEV_STATE_DIR="$TUIDEV_STATE_DIR" PATH="$PATH"
if [[ -t 0 && -t 1 ]]; then touch "$tmp/tty.ok"; fi
"$T/tune.sh" --fix
touch "$tmp/tune.done"
EOF
rm -rf "$tmp/tty.ok" "$tmp/tune.done" "$TUIDEV_STATE_DIR/handoff"
if script -q /dev/null true >/dev/null 2>&1 < /dev/null; then
    { sleep 0.3; printf 'y\n'; sleep 3.5; } | script -q /dev/null bash "$tmp/tune-tty.sh" >/dev/null 2>&1 || true
else
    { sleep 0.3; printf 'y\n'; sleep 3.5; } | script -qec "bash '$tmp/tune-tty.sh'" /dev/null >/dev/null 2>&1 || true
fi
if [[ ! -e "$tmp/tty.ok" ]]; then
    pass "tune typed ahead: skipped, script(1) gives no pty here"
else
    [[ -e "$tmp/tune.done" ]] || fail "tune at a terminal did not finish"
    [[ ! -e "$TUIDEV_STATE_DIR/handoff" ]] || fail "a y typed while the audits ran answered tune's hand-off question"
    pass "tune typed ahead: a y typed while the audits ran answers nothing"
fi

echo ""
echo "All mem and tune tests passed."
