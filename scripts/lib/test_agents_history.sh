#!/bin/bash
# Unit tests for bin/agents job types, history sampling, `agents report` and
# the menu's Today row, which holds where the CPU goes.
# Run: bash scripts/lib/test_agents_history.sh  -> exit 0 on pass.
#
# Everything runs against fixture `ps` text, a fixed clock and temp dirs:
# nothing real is sampled, except one live smoke test where `ps` works.

# Tests change variables inside ( … ) on purpose, for one call; the settings
# they set are read by the sourced bin/agents, and the stubs (date,
# agents_snapshot…) are called by it.
# shellcheck disable=SC2030,SC2031,SC2034,SC2329
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" NO_COLOR=1 AGENTS_CONF="$tmp/none.conf" AGENTS_DATA_DIR="$tmp/data" AGENTS_RUN_DIR="$tmp/run"
export AGENTS_TESTING=1 AGENTS_NO_HERDR=1
unset CLAUDE_CONFIG_DIR CODEX_HOME   # the token scan reads only $HOME's transcripts (none)
# Herdr's and tuidev's folders under this HOME, whatever the machine running the test sets.
unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME TUIDEV_STATE_DIR TUIDEV_REPO TUIDEV_HOME
mkdir -p "$HOME"

# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }
# perm FILE — its mode bits, as 700 or 600.
perm() { if [[ "$(uname)" == Darwin ]]; then stat -f %Lp "$1"; else stat -c %a "$1"; fi; }
# The fixtures' user is uid 501 ("me"); this process is pid 9999, outside them.
AGENTS_UID=501 AGENTS_SELF=9999

# A fixed clock: `date` answers from FAKE_NOW / FAKE_DAY for the formats
# bin/agents asks for, and falls through to the real one otherwise.
FAKE_NOW=1760400000 FAKE_DAY=2026-10-14
# shellcheck disable=SC2317,SC2329  # called by the functions under test
date() {
    case "$*" in
        '+%s %Y-%m-%d') echo "$FAKE_NOW $FAKE_DAY" ;;
        '+%s %z')       echo "$FAKE_NOW +0000" ;;
        +%s)            echo "$FAKE_NOW" ;;
        *)              command date "$@" ;;
    esac
}

# psl PID PPID PCPU RSS CPUTIME ETIME HH:MM:SS ARGS — one `ps` fixture line.
psl() { printf '%5s %5s   501 me    %5s %7s %10s %11s Wed Oct 14 %s 2026     %s\n' "$@"; }
# cc CMD — a Claude Code tool shell running CMD.
cc() { printf "/bin/zsh -c source /Users/NAME/.claude/shell-snapshots/snapshot-zsh-1-x.sh 2>/dev/null || true && eval '%s' < /dev/null && pwd -P >| /tmp/cwd-1" "$1"; }

# 1. Job classification.
fixture="$(
    psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd
    psl 90 1 0.0 3000 0:00.10 05:00:00 04:00:00 -zsh
    psl 100 90 5.0 600000 1:00.00 01:00:00 08:00:00 claude
    psl 101 100 0.0 3000 0:00.10 02:00 08:58:00 "$(cc 'cd /Users/NAME/repo && go test ./... 2>&1 | tail -30')"
    psl 102 101 1.0 90000 0:01.00 02:00 08:58:00 "go test ./..."
    psl 103 102 99.0 180000 1:50.00 01:55 08:58:05 "/tmp/go-build1/b001/web.test -test.paniconexit0"
    psl 104 102 50.0 80000 0:20.00 00:30 08:59:30 "/usr/local/go/pkg/tool/darwin_arm64/compile -o /tmp/x.a"
    psl 110 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'uv run pytest -q tests/')"
    psl 111 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'pnpm test')"
    psl 112 111 30.0 90000 0:10.00 01:00 08:59:00 "node /Users/NAME/repo/node_modules/.bin/vitest run"
    psl 113 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'cargo test --workspace')"
    psl 114 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'make test')"
    psl 120 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'cargo build --release')"
    psl 121 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'GOOS=linux go build ./...')"
    psl 122 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'npx tsc --noEmit')"
    psl 123 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'npm run build')"
    psl 124 123 20.0 90000 0:05.00 01:00 08:59:00 "node /Users/NAME/repo/node_modules/.bin/vite build"
    psl 125 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'make -j8')"
    psl 126 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'next build')"
    psl 130 100 0.0 3000 0:00.10 30:00 08:30:00 "$(cc 'npm run dev')"
    psl 131 130 2.0 90000 0:05.00 30:00 08:30:00 "node /Users/NAME/repo/node_modules/.bin/vite"
    psl 132 131 0.5 20000 0:01.00 30:00 08:30:00 "/Users/NAME/repo/node_modules/@esbuild/darwin-arm64/bin/esbuild --service=0.21.5 --ping"
    psl 133 100 0.0 3000 0:00.10 30:00 08:30:00 "$(cc 'node dist/server.js')"
    psl 134 100 0.0 3000 0:00.10 30:00 08:30:00 "$(cc 'make serve')"
    psl 135 100 0.0 3000 0:00.10 30:00 08:30:00 "bash -lc 'next dev -p 3000'"
    psl 140 100 0.0 90000 0:00.50 01:00:00 08:00:01 "npm exec chrome-devtools-mcp@latest"
    psl 141 140 0.0 110000 0:00.40 01:00:00 08:00:02 "node /Users/NAME/.npm/_npx/abc/node_modules/chrome-devtools-mcp/build/index.js"
    psl 142 141 8.0 300000 0:30.00 01:00:00 08:00:03 "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome --remote-debugging-pipe --user-data-dir=/tmp/p"
    psl 143 142 4.0 200000 0:20.00 01:00:00 08:00:03 "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/1/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer) --type=renderer"
    psl 144 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'npx playwright test')"
    psl 145 144 40.0 150000 0:20.00 01:00 08:59:00 "/Users/NAME/Library/Caches/ms-playwright/chromium_headless_shell-1187/chrome-mac/headless_shell --headless"
    psl 150 100 0.0 1900 0:00.00 01:00 08:59:00 "caffeinate -i -t 300"
    psl 151 100 0.0 2000 0:00.10 52:00 08:08:00 "$(cc 'until [ -s /tmp/x ]; do sleep 5; done')"
    psl 152 151 0.0 1000 0:00.00 00:02 08:59:58 "sleep 5"
    psl 153 100 0.0 2000 0:00.10 00:02 08:59:58 "$(cc 'git status')"
    psl 154 100 0.0 2000 0:00.10 03:00 08:57:00 "bash -lc 'claude -p hi'"
    psl 155 154 2.0 300000 0:03.00 03:00 08:57:00 "claude -p hi"
    psl 156 155 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'go vet ./...')"
    psl 157 100 0.0 50000 0:00.10 01:00:00 08:00:01 "node /Users/NAME/.local/lib/example-agent-mcp.cjs"
    psl 158 100 0.0 3000 0:00.10 01:00 08:59:00 "$(cc 'just test')"
    psl 200 1 0.0 90000 0:00.50 50:00 08:10:00 "npm exec @playwright/mcp@latest"
    psl 201 200 0.0 80000 0:00.40 50:00 08:10:00 "node /Users/NAME/.npm/_npx/def/node_modules/@playwright/mcp/cli.js"
    psl 202 201 3.0 150000 0:10.00 50:00 08:10:00 "/Users/NAME/Library/Caches/ms-playwright/chromium-1187/chrome-mac/chrome-headless-shell --headless"
)"
recs="$(printf '%s\n' "$fixture" | AGENTS_SELF=9999 AGENTS_UID=501 AGENTS_JOBS_PROC=1 agents_classify "" "")"
job_of() { printf '%s\n' "$recs" | awk -F '\t' -v p="$1" '$1 == "jp" && $2 == p { print $5 }'; }
for pair in 100:agent 101:test 102:test 103:test 104:test 110:test 111:test 112:test 113:test 114:test \
    120:build 121:build 122:build 123:build 124:build 125:build 126:build \
    130:server 131:server 132:server 133:server 134:server 135:server \
    140:mcp 141:mcp 142:browser 143:browser 144:test 145:browser 157:mcp \
    150:other 151:wait 152:wait 153:other 154:other 155:agent 156:build 158:other \
    200:mcp 201:mcp 202:browser; do
    got="$(job_of "${pair%%:*}")"
    [[ "$got" == "${pair#*:}" ]] || fail "job of pid ${pair%%:*}: '$got', want ${pair#*:}"
done
[[ -z "$(job_of 1)$(job_of 90)" ]] || fail "processes outside agent and stale trees got a job"
pass "jobs: test, build, server, browser, mcp, agent, wait, other from representative command lines"
pass "jobs: descendants share their command's job (go test's compile and test binary); browsers and agents keep their own"

# The job records: one per unit and job, with the root, its kind and the unit.
jrow() { printf '%s\n' "$recs" | awk -F '\t' -v u="$1" -v j="$2" '$1 == "job" && $11 == u && $3 == j'; }
row="$(jrow 101 test)"
[[ "$(cut -f2 <<<"$row")/$(cut -f5 <<<"$row")/$(cut -f8 <<<"$row")/$(cut -f10 <<<"$row")/$(cut -f12 <<<"$row")" == "100/150.0/4/own/claude" ]] \
    || fail "job record of go test's unit: $row"
row="$(jrow 140 browser)"
[[ "$(cut -f5 <<<"$row")/$(cut -f10 <<<"$row")" == "12.0/sub" ]] || fail "MCP's browser record: $row"
row="$(jrow 200 mcp)"
[[ "$(cut -f2 <<<"$row")/$(cut -f12 <<<"$row")/$(cut -f10 <<<"$row")" == "200/-/own" ]] || fail "stale tree's job record: $row"
[[ -z "$(printf '%s\n' "$fixture" | AGENTS_SELF=9999 AGENTS_UID=501 agents_classify "" "" | awk -F '\t' '$1 == "jp"')" ]] \
    || fail "per-process jp lines without AGENTS_JOBS_PROC"
pass "job records: per unit and job, own vs. sub, root kind (- for a stale tree)"

# Your own patterns are appended to the built-in ones, and validated.
(
    AGENTS_JOB_TEST='(^| )just test( |$)'; _agents_job_env
    got="$(printf '%s\n' "$fixture" | AGENTS_SELF=9999 AGENTS_UID=501 AGENTS_JOBS_PROC=1 agents_classify "" "" | awk -F '\t' '$1 == "jp" && $2 == 158 { print $5 }')"
    [[ "$got" == test ]] || fail "AGENTS_JOB_TEST not applied: $got"
)
_agents_conf_valid AGENTS_JOB_BUILD '(^| )just build( |$)' || fail "a good job pattern rejected"
_agents_conf_valid AGENTS_JOB_BUILD '' || fail "an empty job pattern rejected"
! _agents_conf_valid AGENTS_JOB_BUILD '(unclosed' || fail "a pattern that does not compile accepted"
[[ -z "$(_agents_conf_valid AGENTS_JOB_BUILD '(unclosed' 2>&1)" ]] || fail "checking a bad pattern printed to stderr"
! _agents_conf_valid AGENTS_JOB_BUILD $'tab\there' || fail "a pattern with a tab accepted"
# Checked by the awk that uses it: bash's regcomp may take [[:<:]] (macOS),
# while awk only warns about it on stderr and exits 0.
! _agents_conf_valid AGENTS_JOB_BUILD '[[:<:]]foo' || fail "a pattern awk can't compile ([[:<:]]) accepted"
_agents_conf_valid AGENTS_JOB_TEST '(^| )(just|task) test( |$)|[.]spec[.]ts$' || fail "a normal ERE rejected"
[[ "$(AGENTS_JOB_TEST='[[:<:]]foo' bash "$REPO_DIR/bin/agents" config 2>&1 | grep -c 'bad AGENTS_JOB_TEST')" == 1 ]] \
    || fail "a bad AGENTS_JOB_TEST in the environment is not reported"
printf 'AGENTS_JOB_SERVER="(^| )foreman start( |$)"\nAGENTS_JOB_MCP=(broken\n' > "$tmp/jobs.conf"
out="$(AGENTS_CONF="$tmp/jobs.conf" bash "$REPO_DIR/bin/agents" config 2>"$tmp/jobs.err")"
[[ "$out" == *'AGENTS_JOB_SERVER=(^| )foreman start( |$)'* ]] || fail "job pattern from the config file: $out"
grep -q 'bad value for AGENTS_JOB_MCP' "$tmp/jobs.err" || fail "a broken job pattern in the config file is not reported"
! grep -q 'regular expression' "$tmp/jobs.err" || fail "bash's regcomp error reached stderr: $(cat "$tmp/jobs.err")"
pass "AGENTS_JOB_<JOB> patterns extend the defaults; broken ones are reported and ignored"

# agents json: each entry's job, and the jobs summary.
cwds="$(printf '%s\t%s\n' 100 /Users/NAME/repo 200 "$HOME/repo" 101 /Users/NAME/repo)"
enr="$(printf '%s\n' "$recs" | agents_enrich "$cwds" "")"
[[ -n "$(printf '%s\n' "$enr" | awk -F '\t' '$1 == "job" && $2 == 100 && $15 == "repo"')" ]] || fail "job records do not carry the root's project"
json="$(printf '%s\n' "$enr" | agents_json)"
if command -v jq >/dev/null 2>&1; then
    printf '%s' "$json" | jq -e '.agents[0].job == "agent"' >/dev/null || fail "json: agent job"
    printf '%s' "$json" | jq -e '[.agents[0].activity.tools[] | select(.pid == 101) | .job] == ["test"]' >/dev/null || fail "json: tool job"
    printf '%s' "$json" | jq -e '[.agents[0].activity.mcp[] | select(.name == "chrome-devtools") | .job] == ["mcp"]' >/dev/null || fail "json: mcp job"
    printf '%s' "$json" | jq -e '.agents[0].activity.child_sessions[0].job == "agent"' >/dev/null || fail "json: nested session job"
    printf '%s' "$json" | jq -e '.stale[0].job == "mcp"' >/dev/null || fail "json: stale job"
    printf '%s' "$json" | jq -e '.jobs[0].job == "test" and (.jobs[0].sessions[0].project == "repo") and (.jobs | map(.job) | index("browser") != null)' >/dev/null \
        || fail "json: jobs summary $(printf '%s' "$json" | jq -c .jobs)"
    printf '%s' "$json" | jq -e '[.jobs[] | select(.job == "mcp") | .sessions[] | select(.kind == null)] | length == 1' >/dev/null || fail "json: a stale tree's kind is not null"
    pass "agents json: job on agents, tools, MCP servers, nested sessions and stale trees; jobs summary (checked with jq)"
else
    [[ "$json" == *'"jobs":[{"job":"test"'* ]] || fail "json jobs summary: $json"
    pass "agents json: jobs summary (jq not installed: shape only)"
fi

# 2. Sampling: cputime deltas across samples, keyed by pid@start.
agents_snapshot() { cat "$tmp/snap"; }
# shellcheck disable=SC2317,SC2329  # called by the functions under test
_agents_keep_pids() { :; }
_agents_cwds() { local p; for p in "$@"; do case "$p" in 300|500) printf '%s\t%s\n' "$p" /Users/NAME/code/app ;; 400) printf '%s\t%s\n' "$p" /Users/NAME/code/svc ;; esac; done; }
{
    psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd
    psl 290 1 0.0 3000 0:00.10 05:00:00 04:00:00 -zsh
    psl 300 290 5.0 600000 1:00.00 01:00:00 08:00:00 claude
    psl 301 300 0.0 3000 0:00.10 05:00 08:55:00 "$(cc 'go test ./...')"
    psl 302 301 99.0 180000 0:10.00 04:00 08:56:00 "/tmp/go-build1/b001/app.test -test.v"
    psl 303 300 0.0 90000 0:05.00 01:00:00 08:00:01 "npm exec x-mcp@latest"
    psl 400 290 1.0 300000 0:30.00 30:00 08:30:00 codex
    psl 401 400 0.0 3000 0:02.00 01:00 08:59:00 "bash -lc 'cargo build'"
    psl 500 1 0.0 50000 0:01.00 50:00 08:10:00 "npx -y some-mcp"
} > "$tmp/snap"
agents_sample || fail "first sample failed"
[[ ! -s "$AGENTS_DATA_DIR/history.tsv" ]] || fail "the first sample (the baseline) wrote rows: $(cat "$AGENTS_DATA_DIR/history.tsv")"
[[ "$(head -1 "$AGENTS_DATA_DIR/sample.state")" == "$FAKE_NOW" ]] || fail "sample.state has no epoch header"
grep -q $'^302@Wed_Oct_14_08:56:00_2026\t10\t1$' "$AGENTS_DATA_DIR/sample.state" || fail "sample.state does not key cputime by pid@start (agent 1)"
grep -q $'^500@Wed_Oct_14_08:10:00_2026\t1\t0$' "$AGENTS_DATA_DIR/sample.state" || fail "a stale tree never seen under an agent is marked as seen"
[[ "$(cat "$AGENTS_DATA_DIR/sample.stamp")" == "$FAKE_NOW" ]] || fail "sample.stamp"
[[ ! -e "$AGENTS_DATA_DIR/sample.lock" ]] || fail "sample left its lock behind"

FAKE_NOW=$((FAKE_NOW + 60))
{
    psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd
    psl 290 1 0.0 3000 0:00.10 05:00:00 04:00:00 -zsh
    psl 300 290 5.0 600000 1:12.00 01:01:00 08:00:00 claude
    psl 301 300 0.0 3000 0:00.10 06:00 08:55:00 "$(cc 'go test ./...')"
    psl 302 301 99.0 180000 0:50.00 05:00 08:56:00 "/tmp/go-build1/b001/app.test -test.v"
    psl 303 300 3.0 90000 0:02.00 00:10 09:00:50 "$(cc 'npm run dev')"
    psl 304 300 0.0 90000 5:00.00 01:00:00 08:01:00 "$(cc 'tsc --watch')"
    psl 400 290 1.0 300000 0:33.00 31:00 08:30:00 codex
    psl 402 400 50.0 300000 0:15.00 00:20 09:00:40 "bash -lc 'cargo build'"
    psl 500 1 0.0 50000 0:04.00 51:00 08:10:00 "npx -y some-mcp"
} > "$tmp/snap"
agents_sample || fail "second sample failed"
hist_rows="$(cut -f2- "$AGENTS_DATA_DIR/history.tsv" | sort)"
want="$(printf '%s\n' \
    $'agent\tapp\tclaude\t12\t600000\t1' \
    $'agent\tsvc\tcodex\t3\t300000\t1' \
    $'build\tsvc\tcodex\t15\t300000\t1' \
    $'mcp\tapp\t-\t3\t50000\t1' \
    $'server\tapp\tclaude\t2\t90000\t1' \
    $'test\tapp\tclaude\t40\t183000\t2' | sort)"
[[ "$hist_rows" == "$want" ]] || fail "history rows:"$'\n'"$hist_rows"$'\n'"want:"$'\n'"$want"
[[ "$(cut -f1 "$AGENTS_DATA_DIR/history.tsv" | sort -u)" == "$FAKE_NOW" ]] || fail "history rows carry the sample's epoch"
pass "sample: CPU since the last sample per job, project and session; new processes count whole, first-seen old ones from now on"
pass "sample: a reused pid (new start time) starts afresh; ended processes drop out; rows without CPU are left out"
[[ "$(cat "$AGENTS_DATA_DIR/today.tsv")" == "$FAKE_DAY"$'\t75\ntest\t40\nagent\t15\nbuild\t15\nmcp\t3\nserver\t2' ]] \
    || fail "today.tsv: $(cat "$AGENTS_DATA_DIR/today.tsv")"
FAKE_NOW=$((FAKE_NOW + 60)) FAKE_DAY=2026-10-15
agents_sample || fail "third sample failed"
[[ "$(head -1 "$AGENTS_DATA_DIR/today.tsv")" == "2026-10-15"$'\t0' ]] || fail "today.tsv not reset on a new day: $(head -1 "$AGENTS_DATA_DIR/today.tsv")"
pass "today.tsv: today's totals, busiest job first, reset at midnight"

# Waits: each sample appends the sessions Herdr shows blocked or done,
# credited the time since the last sample, at most 5 minutes.
(
    AGENTS_DATA_DIR="$tmp/waits" herdr_out=""
    # shellcheck disable=SC2317,SC2329  # called by the functions under test
    agents_snapshot() { cat "$tmp/snap.w"; }
    # shellcheck disable=SC2317,SC2329
    _agents_herdr() { [[ "$1" == sync ]] && printf '%s' "$herdr_out"; }
    {
        psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd
        psl 290 1 0.0 3000 0:00.10 05:00:00 04:00:00 -zsh
        psl 300 290 5.0 600000 1:00.00 01:00:00 08:00:00 claude
        psl 400 290 1.0 300000 0:30.00 30:00 08:30:00 codex
        psl 500 1 0.0 50000 0:01.00 50:00 08:10:00 "npx -y some-mcp"
    } > "$tmp/snap.w"
    herdr_out=$'claude\tblocked\t/Users/NAME/code/app\ncodex\tdone\t/Users/NAME/code/svc\n'
    agents_sample || fail "waits: first sample"
    FAKE_NOW=$((FAKE_NOW + 90)); agents_sample || fail "waits: second sample"
    FAKE_NOW=$((FAKE_NOW + 7200)); agents_sample || fail "waits: a sample after a sleep"
    herdr_out=$'claude\tworking\t/Users/NAME/code/app\ncodex\tidle\t/Users/NAME/code/svc\n'
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "waits: a sample with nobody waiting"
    t0=$((FAKE_NOW - 7350))
    want="$(printf '%s\n' \
        "$t0"$'\tapp\tclaude\tblocked\t300@Wed_Oct_14_08:00:00_2026\t60' \
        "$t0"$'\tsvc\tcodex\tdone\t400@Wed_Oct_14_08:30:00_2026\t60' \
        "$((t0 + 90))"$'\tapp\tclaude\tblocked\t300@Wed_Oct_14_08:00:00_2026\t90' \
        "$((t0 + 90))"$'\tsvc\tcodex\tdone\t400@Wed_Oct_14_08:30:00_2026\t90' \
        "$((t0 + 7290))"$'\tapp\tclaude\tblocked\t300@Wed_Oct_14_08:00:00_2026\t300' \
        "$((t0 + 7290))"$'\tsvc\tcodex\tdone\t400@Wed_Oct_14_08:30:00_2026\t300')"
    [[ "$(cat "$AGENTS_DATA_DIR/waits.tsv")" == "$want" ]] || fail "waits.tsv:"$'\n'"$(cat "$AGENTS_DATA_DIR/waits.tsv")"$'\n'"want:"$'\n'"$want"
    [[ "$(perm "$AGENTS_DATA_DIR/waits.tsv")" == 600 ]] || fail "waits.tsv mode $(perm "$AGENTS_DATA_DIR/waits.tsv")"
    # A sample in the same second credits nothing; a clock that went back, nothing.
    herdr_out=$'claude\tblocked\t/Users/NAME/code/app\n'
    agents_sample; FAKE_NOW=$((FAKE_NOW - 30)); agents_sample
    [[ "$(grep -c . "$AGENTS_DATA_DIR/waits.tsv")" == 6 ]] || fail "waits credited with no time passed: $(tail -2 "$AGENTS_DATA_DIR/waits.tsv")"
)
pass "sample: waits.tsv gets each session Herdr shows blocked or done, credited the time since the last sample (60 s for the first, at most 5 min)"

# Waits Claude Code's hooks recorded (agents hook wait-start|wait-end, for
# sessions outside Herdr): credited like Herdr's, the part of each interval
# the wait was open; ended ones and those of exited sessions removed.
(
    AGENTS_DATA_DIR="$tmp/hwaits" herdr_out=""
    # shellcheck disable=SC2317,SC2329  # called by the functions under test
    agents_snapshot() { cat "$tmp/snap.w"; }
    # shellcheck disable=SC2317,SC2329
    _agents_herdr() { [[ "$1" == sync ]] && printf '%s' "$herdr_out"; }
    w="$AGENTS_DATA_DIR/waiting" d="$AGENTS_DATA_DIR/waited"
    C=300@Wed_Oct_14_08:00:00_2026
    mkdir -p "$w" "$d"
    rows() { cat "$AGENTS_DATA_DIR/waits.tsv" 2>/dev/null; }
    # A wait opened 30 s before the first sample: 30 s, not the first sample's 60.
    printf '%s\tblocked\tapp\t%s\n' "$((FAKE_NOW - 30))" "$C" > "$w/sid-a"
    # A wait of a session that has exited (no such agent): removed, never counted.
    printf '%s\tdone\tgone\t%s\n' "$((FAKE_NOW - 30))" "999@Wed_Oct_14_07:00:00_2026" > "$w/sid-gone"
    # Not a wait file (a write in progress, a stray): left alone.
    printf '%s\tblocked\tx\t%s\n' "$((FAKE_NOW - 30))" "$C" > "$w/sid-a.4242"
    t0=$FAKE_NOW
    agents_sample || fail "hook waits: first sample"
    [[ "$(rows)" == "$t0"$'\tapp\tclaude\tblocked\t'"$C"$'\t30' ]] || fail "hook waits, first sample: $(rows)"
    [[ -f "$w/sid-a" && ! -e "$w/sid-gone" && -f "$w/sid-a.4242" ]] || fail "hook waits: open wait dropped, or an exited session's kept: $(ls "$w")"
    # Still open 90 s later: the whole interval.
    FAKE_NOW=$((FAKE_NOW + 90)); agents_sample
    [[ "$(rows | tail -1)" == "$((t0 + 90))"$'\tapp\tclaude\tblocked\t'"$C"$'\t90' ]] || fail "hook waits, open: $(rows | tail -1)"
    # Ended 20 s into the next interval: 20 s, then the file goes.
    mv "$w/sid-a" "$d/sid-a@$((FAKE_NOW + 20))"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample
    [[ "$(rows | tail -1)" == "$((t0 + 150))"$'\tapp\tclaude\tblocked\t'"$C"$'\t20' && ! -e "$d/sid-a@$((t0 + 110))" ]] \
        || fail "hook waits, ended: $(rows | tail -1), $(ls "$d")"
    # Opened and ended between two samples: just its own 15 s.
    printf '%s\tdone\tapp\t%s\n' "$((FAKE_NOW + 10))" "$C" > "$d/sid-b@$((FAKE_NOW + 25))"
    # Ended before the last sample (no menu then): nothing, and removed.
    printf '%s\tdone\tapp\t%s\n' "$((FAKE_NOW - 500))" "$C" > "$d/sid-c@$((FAKE_NOW - 400))"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample
    [[ "$(rows | tail -1)" == "$((t0 + 210))"$'\tapp\tclaude\tdone\t'"$C"$'\t15' && "$(grep -c . "$AGENTS_DATA_DIR/waits.tsv")" == 4 ]] \
        || fail "hook waits, within one interval / before the last sample: $(rows)"
    [[ -z "$(ls "$d")" ]] || fail "hook waits: ended waits kept: $(ls "$d")"
    # An open wait after the Mac slept: at most 5 minutes, like Herdr's.
    printf '%s\tblocked\tapp\t%s\n' "$((FAKE_NOW - 30))" "$C" > "$w/sid-d"
    FAKE_NOW=$((FAKE_NOW + 7200)); agents_sample
    [[ "$(rows | tail -1)" == "$((t0 + 7410))"$'\tapp\tclaude\tblocked\t'"$C"$'\t300' ]] || fail "hook waits, after a sleep: $(rows | tail -1)"
    # Herdr counts the same session this sample: its row only, never both.
    herdr_out=$'claude\tblocked\t/Users/NAME/code/app\n'
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample
    [[ "$(rows | tail -1 | cut -f2-)" == $'app\tclaude\tblocked\t'"$C"$'\t60' && "$(grep -c . "$AGENTS_DATA_DIR/waits.tsv")" == 6 ]] \
        || fail "hook waits: counted twice with Herdr: $(rows | tail -2)"
    [[ -f "$w/sid-d" ]] || fail "hook waits: Herdr's count removed the hook's open wait"
    # A sample that sees no agent at all (a ps that shows only its own
    # processes): the open wait is neither credited nor removed.
    herdr_out=""; cp "$tmp/snap.w" "$tmp/snap.w.all"
    psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd > "$tmp/snap.w"
    n="$(grep -c . "$AGENTS_DATA_DIR/waits.tsv")"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample
    [[ -f "$w/sid-d" && "$(grep -c . "$AGENTS_DATA_DIR/waits.tsv")" == "$n" ]] || fail "hook waits, no agent seen: $(ls "$w"), $(rows | tail -1)"
    cp "$tmp/snap.w.all" "$tmp/snap.w"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample
    [[ -f "$w/sid-d" && "$(rows | tail -1 | cut -f2-)" == $'app\tclaude\tblocked\t'"$C"$'\t60' ]] || fail "hook waits, agents seen again: $(rows | tail -1)"
)
pass "sample: the hooks' waits (sessions outside Herdr) are credited like Herdr's, the part of each interval they were open (at most 5 min), never twice with Herdr; ended and exited ones removed, none when the sample sees no agent"

# The lock: a sample while another one runs returns at once, writing nothing.
mkdir "$AGENTS_DATA_DIR/sample.lock"
before="$(cat "$AGENTS_DATA_DIR/sample.stamp")"
FAKE_NOW=$((FAKE_NOW + 60))
agents_sample || fail "a locked-out sample failed"
[[ "$(cat "$AGENTS_DATA_DIR/sample.stamp")" == "$before" ]] || fail "a second sample ran while one held the lock"
rmdir "$AGENTS_DATA_DIR/sample.lock"
pass "sample: one at a time (lock dir)"

# A sample when nothing happened (no agent, no command, no changed
# transcript) writes the stamp and the baseline and skips the rest; anything
# that did happen runs it in full.
(
    AGENTS_DATA_DIR="$tmp/quiet"; HOME="$tmp/quiet-home"; mkdir -p "$HOME"
    : > "$tmp/scans"; scans() { wc -l < "$tmp/scans" | tr -d " "; }
    # shellcheck disable=SC2317,SC2329  # called by the functions under test
    agents_snapshot() { cat "$tmp/snap.quiet"; }
    _agents_tokens_scan() { echo x >> "$tmp/scans"; touch "$AGENTS_DATA_DIR/tokens.stamp"; echo 1 > "$AGENTS_DATA_DIR/tokens.full"; }
    {
        psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd
        psl 300 1 5.0 600000 1:00.00 01:00:00 08:00:00 claude
    } > "$tmp/snap.quiet"
    FAKE_NOW=1760400000
    agents_sample || fail "quiet: first sample"      # an agent: in full
    sc="$(scans)"
    printf '%s\n' "$(psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd)" > "$tmp/snap.quiet"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "quiet: the agent is gone"   # nothing left to count: quiet
    [[ "$(scans)" == "$sc" ]] || fail "the sample after the agent left ran in full"
    [[ "$(cat "$AGENTS_DATA_DIR/sample.state")" == "$FAKE_NOW" ]] || fail "the agent's processes stayed in sample.state"
    rows="$(wc -l < "$AGENTS_DATA_DIR/history.tsv")"; sc="$(scans)"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "quiet: a quiet sample"
    [[ "$(scans)" == "$sc" ]] || fail "a quiet sample ran the token scan"
    [[ "$(cat "$AGENTS_DATA_DIR/sample.stamp")" == "$FAKE_NOW" && "$(cat "$AGENTS_DATA_DIR/sample.state")" == "$FAKE_NOW" ]] \
        || fail "a quiet sample did not write the stamp and the baseline"
    [[ "$(wc -l < "$AGENTS_DATA_DIR/history.tsv")" == "$rows" ]] || fail "a quiet sample appended rows"
    _agents_sample_due $((FAKE_NOW + 30)) && fail "a quiet sample must count as a sample (not due again)"
    # A transcript changed since the last scan: in full.
    # The stamp a minute back: BusyBox find compares -newer in whole seconds.
    touch -t "$(date -r $(($(date +%s) - 60)) +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$(($(date +%s) - 60))" +%Y%m%d%H%M.%S)" "$AGENTS_DATA_DIR/tokens.stamp"
    mkdir -p "$HOME/.claude/projects/p/x"; echo '{}' > "$HOME/.claude/projects/p/x.jsonl"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "quiet: a changed transcript"
    [[ "$(scans)" == $((sc + 1)) ]] || fail "a changed transcript did not run the scan"
    # An agent running: in full; a hook wait to credit: in full.
    sc="$(scans)"; psl 700 1 5.0 90000 1:00.00 01:00 08:58:00 claude >> "$tmp/snap.quiet"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "quiet: an agent"
    [[ "$(scans)" == $((sc + 1)) ]] || fail "a running agent did not run the scan"
    printf '%s\n' "$(psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd)" > "$tmp/snap.quiet"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "quiet: the agent ended"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample; sc="$(scans)"
    mkdir -p "$AGENTS_DATA_DIR/waiting"; echo x > "$AGENTS_DATA_DIR/waiting/abc"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "quiet: an open hook wait"
    [[ "$(scans)" == $((sc + 1)) ]] || fail "an open hook wait did not run the scan"
)
pass "sample: with no agent, command, run or changed transcript, only the stamp and baseline are written; any of them runs it in full"

# Provenance for auto-reap: a process seen under an agent keeps that mark
# once its session ends and it is orphaned; one never seen there has none.
(
    AGENTS_DATA_DIR="$tmp/prov"
    # shellcheck disable=SC2317,SC2329  # called by the functions under test
    agents_snapshot() { cat "$tmp/snap.prov"; }
    {
        psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd
        psl 300 1 5.0 600000 1:00.00 01:00:00 08:00:00 claude
        psl 303 300 0.0 90000 0:05.00 01:00:00 08:00:01 "npm exec x-mcp@latest"
        psl 500 1 0.0 50000 0:01.00 50:00 08:10:00 "caffeinate -dims"
    } > "$tmp/snap.prov"
    agents_sample || fail "provenance: first sample"
    {
        psl 1 0 0.0 20000 10:00.00 13-16:00:00 08:00:00 /sbin/launchd
        psl 303 1 0.0 90000 0:05.00 01:01:00 08:00:01 "npm exec x-mcp@latest"
        psl 500 1 0.0 50000 0:01.00 51:00 08:10:00 "caffeinate -dims"
    } > "$tmp/snap.prov"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "provenance: second sample"
    FAKE_NOW=$((FAKE_NOW + 60)); agents_sample || fail "provenance: third sample"
    st="$AGENTS_DATA_DIR/sample.state"
    grep -q $'^303@Wed_Oct_14_08:00:01_2026\t5\t1$' "$st" || fail "an orphan lost its agent provenance: $(cat "$st")"
    grep -q $'^500@Wed_Oct_14_08:10:00_2026\t1\t0$' "$st" || fail "a user's own orphan got agent provenance: $(cat "$st")"
)
pass "sample.state: pid@start seen under an agent stays marked after it is orphaned; your own orphan is never marked"

# Private: the data dir is 700 and its files 600, and an older, open one is
# made private on the next write.
[[ "$(perm "$AGENTS_DATA_DIR")" == 700 ]] || fail "data dir mode $(perm "$AGENTS_DATA_DIR")"
for f in history.tsv sample.state today.tsv sample.stamp; do
    [[ "$(perm "$AGENTS_DATA_DIR/$f")" == 600 ]] || fail "$f mode $(perm "$AGENTS_DATA_DIR/$f")"
done
(
    AGENTS_DATA_DIR="$tmp/open"; mkdir -p "$AGENTS_DATA_DIR"; chmod 755 "$AGENTS_DATA_DIR"
    printf 'x\n' > "$AGENTS_DATA_DIR/events.tsv"; chmod 644 "$AGENTS_DATA_DIR/events.tsv"
    agents_event kill manual 1 x app -
    [[ "$(perm "$AGENTS_DATA_DIR")/$(perm "$AGENTS_DATA_DIR/events.tsv")" == 700/600 ]] \
        || fail "an open data dir not made private: $(perm "$AGENTS_DATA_DIR")/$(perm "$AGENTS_DATA_DIR/events.tsv")"
    rm -rf "$AGENTS_DATA_DIR"; agents_event kill manual 1 x app -
    [[ "$(perm "$AGENTS_DATA_DIR")/$(perm "$AGENTS_DATA_DIR/events.tsv")" == 700/600 ]] || fail "a new data dir is not private"
)
pass "history is private: data dir 700, files 600; an open one is fixed on the next write"

# Events and prune share a lock: an event waits for a prune (never lost), a
# prune skips the day when it can't have the lock, a leftover lock is taken.
(
    AGENTS_DATA_DIR="$tmp/elock"; mkdir -p "$AGENTS_DATA_DIR"
    mkdir "$AGENTS_DATA_DIR/events.lock"
    ( sleep 0.3; printf '%s\treap\tstale\t9\tz\tapp\t-\n' "$FAKE_NOW" >> "$AGENTS_DATA_DIR/events.tsv"; rmdir "$AGENTS_DATA_DIR/events.lock" ) &
    agents_event kill manual 1 x app -
    wait
    [[ "$(cut -f4 "$AGENTS_DATA_DIR/events.tsv" | tr '\n' ' ')" == "9 1 " ]] || fail "an event did not wait for the lock: $(cat "$AGENTS_DATA_DIR/events.tsv")"
    [[ ! -e "$AGENTS_DATA_DIR/events.lock" ]] || fail "agents_event left its lock"
    old=$((FAKE_NOW - 31 * 86400))
    printf '%s\tkill\tmanual\t2\tx\tapp\t-\n' "$old" >> "$AGENTS_DATA_DIR/events.tsv"
    mkdir "$AGENTS_DATA_DIR/events.lock"
    _agents_history_prune "$FAKE_NOW" 2026-10-20
    [[ "$(grep -c . "$AGENTS_DATA_DIR/events.tsv")" == 3 && -d "$AGENTS_DATA_DIR/events.lock" ]] || fail "prune rewrote events.tsv without the lock"
    touch -t 202001010000 "$AGENTS_DATA_DIR/events.lock"
    agents_event kill manual 3 y app -
    [[ "$(cut -f4 "$AGENTS_DATA_DIR/events.tsv" | tail -1)" == 3 && ! -e "$AGENTS_DATA_DIR/events.lock" ]] || fail "a leftover lock was not taken over"
    _agents_history_prune "$FAKE_NOW" 2026-10-21
    [[ "$(cut -f4 "$AGENTS_DATA_DIR/events.tsv" | tr '\n' ' ')" == "9 1 3 " ]] || fail "prune under the lock: $(cat "$AGENTS_DATA_DIR/events.tsv")"
)
pass "events and prune share a lock: an event waits, a prune without the lock leaves events.tsv, a leftover lock is taken over"

# hist line and the due check.
[[ "$(_agents_hist_line)" == $'hist\tdue\t0\t-\t0' ]] || fail "hist line on a new day, a minute after: $(_agents_hist_line)"
agents_sample
[[ "$(_agents_hist_line | cut -f2)" == ok ]] || fail "hist line right after a sample"
pass "tsv hist line: due a minute after the last sample, then ok"

# A sample ends by refreshing the menu's top insight from the run ledger.
(
    FAKE_NOW=$((FAKE_NOW + 12 * 3600)); AGENTS_DATA_DIR="$tmp/insight"; mkdir -p "$AGENTS_DATA_DIR"
    awk -F '\t' -v OFS='\t' -v n="$FAKE_NOW" '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { $1 = n - $1; $2 = n - $2 } { print }' \
        "$SCRIPT_DIR/testdata/agents-runs.tsv" > "$AGENTS_DATA_DIR/runs.tsv"
    agents_sample || fail "insight: sample failed"
    IFS=$'\t' read -r was until view text < "$AGENTS_DATA_DIR/insight.txt" || fail "insight: no insight.txt after a sample"
    [[ "$was" == "$FAKE_NOW" && "$until" == $((FAKE_NOW + 3600)) && " $_AGENTS_REPORT_VIEWS " == *" $view "* && -n "$text" ]] \
        || fail "insight.txt after a sample: $(cat "$AGENTS_DATA_DIR/insight.txt")"
    [[ "$(perm "$AGENTS_DATA_DIR/insight.txt")" == 600 && ! -e "$AGENTS_DATA_DIR/sample.lock" ]] || fail "insight.txt mode, or the lock left behind"
)
pass "sample: writes insight.txt (the menu's top insight) from the run ledger"

# 3. Prune: at most once a day, history and events older than AGENTS_HISTORY_DAYS.
pd="$tmp/prune"; mkdir -p "$pd"
old=$((FAKE_NOW - 31 * 86400)) new=$((FAKE_NOW - 86400))
printf '%s\ttest\tapp\tclaude\t5\t1\t1\n%s\ttest\tapp\tclaude\t7\t1\t1\n' "$old" "$new" > "$pd/history.tsv"
printf '%s\treap\tstale\t1\tnpx\tapp\t-\n%s\treap\tstale\t2\tnpx\tapp\t-\n' "$old" "$new" > "$pd/events.tsv"
printf '%s\tsubagent-stop\ta\tyes\t1\t1\tfalse\n%s\tsubagent-stop\tb\tno\t0\t0\tfalse\n' "$old" "$new" > "$pd/hooks.log"
printf '%s\tapp\tclaude\tblocked\t1@x\t60\n%s\tapp\tclaude\tdone\t1@x\t60\n' "$old" "$new" > "$pd/waits.tsv"
printf '%s\t-\tapp\tIdle\tbanner\t-\n%s\t-\tapp\tPermission\therdr\tpresent\n' "$old" "$new" > "$pd/notify.tsv"
(
    AGENTS_DATA_DIR="$pd"
    _agents_history_prune "$FAKE_NOW" 2026-10-15
    [[ "$(cut -f1 "$pd/history.tsv")" == "$new" && "$(cut -f1 "$pd/events.tsv")" == "$new" ]] || fail "prune: $(cat "$pd/history.tsv" "$pd/events.tsv")"
    [[ "$(cut -f1 "$pd/hooks.log")" == "$new" ]] || fail "prune kept an old hooks.log line: $(cat "$pd/hooks.log")"
    [[ "$(cut -f1 "$pd/waits.tsv")/$(cut -f1 "$pd/notify.tsv")" == "$new/$new" ]] || fail "prune kept an old wait or notification: $(cat "$pd/waits.tsv" "$pd/notify.tsv")"
    [[ "$(cat "$pd/prune.stamp")" == 2026-10-15 ]] || fail "prune stamp"
    printf '%s\tkill\tmanual\t3\tx\tapp\t-\n' "$old" >> "$pd/events.tsv"
    _agents_history_prune "$FAKE_NOW" 2026-10-15
    [[ "$(grep -c . "$pd/events.tsv")" == 2 ]] || fail "pruned twice in one day"
    AGENTS_HISTORY_DAYS=60 _agents_history_prune "$FAKE_NOW" 2026-10-16
    [[ "$(grep -c . "$pd/events.tsv")" == 2 ]] || fail "AGENTS_HISTORY_DAYS=60 dropped a 31-day-old line"
)
for f in "$pd"/*.prune.*; do [[ ! -e "$f" ]] || fail "prune left a temp file: $f"; done
pass "prune: once a day, older than AGENTS_HISTORY_DAYS, atomic rewrite"

# 4. AGENTS_HISTORY=0 records nothing.
(
    AGENTS_HISTORY=0 AGENTS_DATA_DIR="$tmp/off"
    agents_sample; agents_event kill manual 1 x app claude
    [[ ! -e "$tmp/off" ]] || fail "AGENTS_HISTORY=0 created the data dir"
    [[ "$(_agents_hist_line)" == $'hist\toff\t0\t-\t0' ]] || fail "hist line with history off"
    ! _agents_sample_due || fail "a sample is due with history off"
    [[ "$(agents_report)" == *"history is off"* ]] || fail "report with history off and no data"
)
pass "AGENTS_HISTORY=0: no sample, no event, menu line off, report says so"

# 5. agents report, human and JSON, on fixture data.
rd="$tmp/report"; mkdir -p "$rd"
now=1760400000   # a midnight, UTC (the fake clock's offset is +0000)
{
    printf '%s\ttest\tapp\tclaude\t3600\t100\t2\n' $((now - 3600 * 2))        # 22:00
    printf '%s\tbuild\tapp\tclaude\t1800\t100\t1\n' $((now - 3600 * 2))
    printf '%s\tagent\tsvc\tcodex\t1800\t100\t1\n' $((now - 3600 * 5))        # 19:00
    printf '%s\tmcp\tapp\t-\t180\t100\t1\n' $((now - 600))                    # 23:50
    printf '%s\ttest\told\tclaude\t9999\t100\t1\n' $((now - 3 * 86400))       # outside 24h
} > "$rd/history.tsv"
{
    printf '%s\treap\tstale\t11\tnpx\tapp\t-\n' $((now - 100))
    printf '%s\tauto\tstale\t12\tnpx\tapp\t-\n' $((now - 200))
    printf '%s\thook\tsession-end\t13\tchrome-devtools-mcp\tsvc\tcodex\n' $((now - 300))
    printf '%s\tkill\tmanual\t14\tclaude\tapp\tclaude\n' $((now - 400))
    printf '%s\treap\tstale\t15\tnpx\told\t-\n' $((now - 3 * 86400))
} > "$rd/events.tsv"
FAKE_NOW=$now
out="$(AGENTS_DATA_DIR="$rd" agents_report)"
[[ "$out" == *"CPU 2.05 CPU-h of agent work"* ]] || fail "report total:"$'\n'"$out"
[[ "$out" == *$'\n'"  test                 1.00    49%  "* ]] || fail "report job line:"$'\n'"$out"
[[ "$out" == *$'\n'"  app                          1.55    76%  test 65%"* ]] || fail "report project line:"$'\n'"$out"
[[ "$out" != *old* ]] || fail "report counts rows outside the window"
[[ "$out" == *"SESSIONS       claude 1.50 · codex 0.50 · stale 0.05"* ]] || fail "report sessions:"$'\n'"$out"
[[ "$out" == *"BUSIEST HOURS  22:00 1.50 · 19:00 0.50 · 23:00 0.05"* ]] || fail "report hours:"$'\n'"$out"
[[ "$out" == *"CLEANUPS (4)"* && "$out" == *"why          stale 2 · manual 1 · session-end 1"* ]] || fail "report cleanups:"$'\n'"$out"
[[ "$out" == *"how          auto 1 · hook 1 · kill 1 · reap 1"* && "$out" == *"left behind  app 2 · svc 1"* ]] || fail "report cleanup kinds and projects:"$'\n'"$out"
pass "report: CPU-h by job with %, projects with their main job, sessions, busiest hours, cleanups"
json="$(AGENTS_DATA_DIR="$rd" agents_report --since 7d --json)"
if command -v jq >/dev/null 2>&1; then
    printf '%s' "$json" | jq -e '.schema_version == 1 and .window == "7d" and .cpu_s == 17379' >/dev/null || fail "report json totals: $json"
    printf '%s' "$json" | jq -e '.jobs[0] == {"job":"test","cpu_s":13599,"pct":78.2}' >/dev/null || fail "report json jobs: $(printf '%s' "$json" | jq -c .jobs)"
    printf '%s' "$json" | jq -e '(.projects[] | select(.project == "app") | .main_job) == "test"' >/dev/null || fail "report json projects"
    printf '%s' "$json" | jq -e '(.sessions[] | select(.session == null) | .cpu_s) == 180' >/dev/null || fail "report json: stale session not null"
    printf '%s' "$json" | jq -e '.cleanups.total == 5 and (.cleanups.projects[0] == {"project":"app","count":2})' >/dev/null || fail "report json cleanups: $(printf '%s' "$json" | jq -c .cleanups)"
    pass "report --json: the same data as one object (checked with jq)"
else
    [[ "$json" == '{"schema_version":1,'*'"cpu_s":17379,'* ]] || fail "report json: $json"
    pass "report --json (jq not installed: shape only)"
fi
out="$(AGENTS_DATA_DIR="$rd" agents_report --since today)"
[[ "$out" == *"today"* && "$out" == *"no CPU samples in this window"* ]] || fail "report --since today (midnight UTC):"$'\n'"$out"
rc=0; agents_report --since 3x 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "bad --since accepted"
rc=0; agents_report --bogus 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "unknown report option accepted"
[[ "$(AGENTS_DATA_DIR="$tmp/empty" agents_report)" == *"no history yet; it starts with the first sample, once a minute"* ]] || fail "report without history"
pass "report: --since today, bad options refused, a friendly line without history"

# 6. The menu's Today row and where the CPU goes, from a fixture `agents tsv`.
FAKE_NOW=1760400000
enr2="$(agents_snapshot | AGENTS_SELF=9999 AGENTS_UID=501 agents_classify "" "" | agents_enrich "$(_agents_cwds 300 400 500)" "")"
printf '%s\n' "$enr2" > "$tmp/tsv"
printf 'hist\tdue\t3600\ttest\t1800\n' >> "$tmp/tsv"
# shellcheck disable=SC2016  # $1 belongs to the stub
printf '#!/bin/bash\ncase "$1" in tsv) cat "%s" ;; sample) echo sampled >> "%s" ;; esac\n' "$tmp/tsv" "$tmp/sampled" > "$tmp/agents-stub"
chmod +x "$tmp/agents-stub"
menu="$(AGENTS_BIN="$tmp/agents-stub" bash "$REPO_DIR/configs/swiftbar/agents.10s.sh")"
section="$(printf '%s\n' "$menu" | awk '/^Today:/ { on = 1 } on && /^---$/ { exit } on')"
[[ -n "$section" ]] || fail "no Today row:"$'\n'"$menu"
[[ "$(printf '%s\n' "$menu" | grep -n -m1 '^Running (' | cut -d: -f1)" -lt "$(printf '%s\n' "$menu" | grep -n -m1 '^Today:' | cut -d: -f1)" ]] \
    || fail "Today is not after the sessions"
[[ "$(printf '%s\n' "$section" | head -1)" == "Today: 1.0 CPU-h · tests 50% | sfimage=chart.bar.xaxis bash=\"$tmp/agents-stub\" param1=open-term terminal=false param2=--hold param3=report param4=--since param5=today symbolize=false" ]] || fail "today row:"$'\n'"$section"
[[ "$(printf '%s\n' "$section" | sed -n 2p)" == "--Where the CPU goes | size=11" ]] || fail "the job breakdown is not first in Today's submenu:"$'\n'"$section"
first="$(printf '%s\n' "$section" | sed -n 3p)"
# A job's total is a heading over its sessions: plain, with no click of its own.
[[ "$first" == "--tests · 99% · 178M | sfimage=checkmark.seal symbolize=false" ]] || fail "busiest job line: $first"
[[ "$section" == *$'\n'"----app · claude · 99% · 178M | bash=\"$tmp/agents-stub\" terminal=false param1=jump param2=--notify param3=300@Wed_Oct_14_08:00:00_2026 symbolize=false"* ]] \
    || fail "session under a job:"$'\n'"$section"
[[ "$section" == *$'\n'"--builds · 50% · 380M | sfimage=hammer "* ]] || fail "builds line:"$'\n'"$section"
[[ "$section" == *$'\n'"----some · app · stale · 0% · 48M | bash="*"param1=reveal param2=500@Wed_Oct_14_08:10:00_2026 symbolize=false"* ]] || fail "stale tree under MCP servers:"$'\n'"$section"
[[ "$section" == *$'\n'"--Open report | bash=\"$tmp/agents-stub\" param1=open-term terminal=false param2=--hold param3=report param4=--since param5=today sfimage="* ]] || fail "Open report:"$'\n'"$section"
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$tmp/sampled" ]] && break; sleep 0.2; done
[[ -s "$tmp/sampled" ]] || fail "the menu did not start agents sample when one was due"
pass "menu: one Today row; its submenu lists jobs busiest first with their sessions, and Open report"
pass "menu: a due sample starts agents sample in the background"
# Params carry only fixed words and PID@START tokens.
bad="$(printf '%s\n' "$section" | grep 'param' | grep -vE 'param1=(reveal|open-term|jump|kill) ' || true)"
[[ -z "$bad" ]] || fail "unexpected actions: $bad"
bad="$(printf '%s\n' "$section" | grep -oE 'param2=[^ ]+' | grep -vE '^param2=([0-9]+@[A-Za-z0-9_:]+|--hold|--notify|show|-y)$' || true)"
[[ -z "$bad" ]] || fail "a param that is not a token: $bad"
pass "menu: job actions are reveal PID@START and open-term report only"

rm -f "$tmp/sampled"
printf '%s\n' "$enr2" | awk -F '\t' '$1 != "job"' > "$tmp/tsv"
printf 'hist\toff\t0\t-\t0\n' >> "$tmp/tsv"
menu="$(AGENTS_BIN="$tmp/agents-stub" bash "$REPO_DIR/configs/swiftbar/agents.10s.sh")"
[[ "$menu" != *"Where the CPU goes"* ]] || fail "jobs section shown with nothing to show"
printf 'hist\tok\t0\t-\t0\n' >> "$tmp/tsv"
menu="$(AGENTS_BIN="$tmp/agents-stub" bash "$REPO_DIR/configs/swiftbar/agents.10s.sh")"
[[ "$menu" == *"Today: nothing recorded yet"* ]] || fail "today line before the first numbers"
printf 'hist\tok\t300\tbuild\t240\n' >> "$tmp/tsv"
menu="$(AGENTS_BIN="$tmp/agents-stub" bash "$REPO_DIR/configs/swiftbar/agents.10s.sh")"
[[ "$menu" == *$'\n'"Today: 5 CPU-min · builds 80% |"* ]] || fail "today line under an hour: $(printf '%s\n' "$menu" | grep Today)"
sleep 0.3
[[ ! -e "$tmp/sampled" ]] || fail "sample started while not due"
printf '%s\n' "$enr2" > "$tmp/tsv"; printf 'conf\tAGENTS_BAR_SECTIONS\tagents\n' >> "$tmp/tsv"
menu="$(AGENTS_BIN="$tmp/agents-stub" bash "$REPO_DIR/configs/swiftbar/agents.10s.sh")"
[[ "$menu" != *"Where the CPU goes"* ]] || fail "Today shown although AGENTS_BAR_SECTIONS leaves it out"
pass "menu: no Today row without jobs or history; AGENTS_BAR_SECTIONS can leave it out"

# 7. The pack's sampler (`agents sample --scheduled`): a sample only when
# one is due, nothing with AGENTS_SAMPLER=0, and auto-reap where no menu
# runs it. The sample and the reap are runs of agents of their own: a stand-in
# at AGENTS_PATH logs them.
sd="$tmp/sched"; mkdir -p "$sd"
cat > "$tmp/fake-agents" <<'EOF'
#!/bin/sh
echo "$*" >> "$SCHED_LOG"
EOF
chmod +x "$tmp/fake-agents"
export SCHED_LOG="$tmp/sched.log"
# sched [VAR=VALUE...] — agents_sample_scheduled at FAKE_NOW in a subshell,
# with the settings given; what it started lands in $SCHED_LOG, its status in $rc.
sched() {
    : > "$SCHED_LOG"; rc=0
    ( for kv in "$@"; do export "${kv?}"; done
      AGENTS_PATH="$tmp/fake-agents" AGENTS_DATA_DIR="$sd" AGENTS_RUN_DIR="$sd/run" AGENTS_NOW="$FAKE_NOW"
      agents_sample_scheduled ) || rc=$?
}
calls() { tr '\n' '|' < "$SCHED_LOG"; }
echo $((FAKE_NOW - 10)) > "$sd/sample.stamp"
sched; [[ $rc -eq 0 && -z "$(calls)" ]] || fail "a sample 10 s old: nothing to do, got rc $rc, $(calls)"
echo $((FAKE_NOW - 60)) > "$sd/sample.stamp"
sched; [[ "$(calls)" == "sample|" ]] || fail "a sample 60 s old: one sample, got $(calls)"
rm -f "$sd/sample.stamp"
sched; [[ "$(calls)" == "sample|" ]] || fail "no sample yet: one sample, got $(calls)"
sched AGENTS_SAMPLER=0; [[ $rc -eq 0 && -z "$(calls)" ]] || fail "AGENTS_SAMPLER=0 still ran: $(calls)"
sched AGENTS_HISTORY=0; [[ -z "$(calls)" ]] || fail "AGENTS_HISTORY=0 still sampled: $(calls)"
pass "sample --scheduled: a sample only when none ran for 55 s (or ever); nothing with AGENTS_SAMPLER=0 or AGENTS_HISTORY=0"

# Auto-reap, as the menu starts it, where no menu runs and a sample saw
# something under an agent (sample.state); its throttle is reap's own.
echo $((FAKE_NOW - 10)) > "$sd/sample.stamp"
printf '%s\n101@x\t1\t1\n' "$FAKE_NOW" > "$sd/sample.state"
sched AGENTS_AUTO_REAP=1; [[ "$(calls)" == "reap --auto --throttle --notify|" ]] || fail "auto-reap with no menu: $(calls)"
sched AGENTS_AUTO_REAP=0; [[ -z "$(calls)" ]] || fail "auto-reap off still reaped: $(calls)"
( _agents_bar_target() { return 0; }; sched AGENTS_AUTO_REAP=1; [[ -z "$(calls)" ]] ) || fail "auto-reap ran beside a menu that runs it: $(calls)"
printf '%s\n102@y\t3\t0\n' "$FAKE_NOW" > "$sd/sample.state"
sched AGENTS_AUTO_REAP=1; [[ -z "$(calls)" ]] || fail "auto-reap with nothing seen under an agent: $(calls)"
sched AGENTS_AUTO_REAP=1 AGENTS_HISTORY=0; [[ "$(calls)" == "reap --auto --throttle --notify|" ]] || fail "auto-reap with history off (nothing says): $(calls)"
echo $((FAKE_NOW - 60)) > "$sd/sample.stamp"; printf '%s\n101@x\t1\t1\n' "$FAKE_NOW" > "$sd/sample.state"
sched AGENTS_AUTO_REAP=1; [[ "$(calls)" == "sample|reap --auto --throttle --notify|" ]] || fail "a due sample, then auto-reap: $(calls)"
pass "sample --scheduled: auto-reap (AGENTS_AUTO_REAP=1) after the sample, unless a menu runs it or no sample saw anything under an agent"

# Herdr detection: the sampler runs the repo's sync (a stand-in that logs
# "sync") when tuidev's override is behind Herdr's remote manifest, or the
# remote is fetched with tuidev's rules not in yet; it looks every 5 minutes,
# with file reads only, and syncs once for a given state (again after a day).
hr="$tmp/hrepo"; mkdir -p "$hr/configs/herdr/agent-detection" "$hr/scripts"
: > "$hr/configs/herdr/agent-detection/agy.rules.toml"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho sync >> "$SCHED_LOG"\nexit "${SYNC_RC:-0}"\n' > "$hr/scripts/herdr_detection.sh"
hremote="$HOME/.local/state/herdr/agent-detection/remote"; hconf="$HOME/.config/herdr/agent-detection"; hcov="$HOME/.config/tuidev/herdr-detection"
remote() { mkdir -p "$hremote"; printf 'id = "agy"\nversion = "%s"\n\n[[rules]]\nid = "x"\nversion = "not this"\n' "$1" > "$hremote/agy.toml"; }
override() { mkdir -p "$hconf"; printf '%s\n# a comment\n# tuidev-remote-version: %s\n\nid = "agy"\nversion = "%s"\n' "$_AGENTS_DETECT_MARK" "$1" "$1" > "$hconf/agy.toml"; }
look() { rm -f "$sd/run/detect.stamp"; sched TUIDEV_REPO="$hr"; }
echo $((FAKE_NOW - 10)) > "$sd/sample.stamp"; rm -rf "${sd:?}/run" "$HOME/.local/state/herdr" "$HOME/.config/herdr" "$hcov"
sched TUIDEV_REPO="$hr"; [[ -z "$(calls)" && ! -e "$sd/run/detect.stamp" ]] || fail "detect: no Herdr manifests, yet it looked: $(calls)"
remote 2026.12.01.1
sched TUIDEV_REPO="$hr"; [[ "$(calls)" == "sync|" ]] || fail "detect: a fetched remote, no override: $(calls)"
[[ "$(sed -n 2p "$sd/run/detect.tried")" == "missing agy 2026.12.01.1" ]] || fail "detect.tried: $(cat "$sd/run/detect.tried")"
sched TUIDEV_REPO="$hr"; [[ -z "$(calls)" ]] || fail "detect: looked again within 5 minutes: $(calls)"
look; [[ -z "$(calls)" ]] || fail "detect: the same state synced twice within a day: $(calls)"
# A day later.
{ echo $((FAKE_NOW - 86400)); echo "missing agy 2026.12.01.1"; } > "$sd/run/detect.tried"
look; [[ "$(calls)" == "sync|" ]] || fail "detect: the same state a day later: $(calls)"
override 2026.12.01.1; look
[[ -z "$(calls)" && ! -e "$sd/run/detect.tried" ]] || fail "detect: a current override: $(calls) $(cat "$sd/run/detect.tried" 2>&1)"
remote 2026.12.03.1; look; [[ "$(calls)" == "sync|" ]] || fail "detect: a stale override: $(calls)"
[[ "$(sed -n 2p "$sd/run/detect.tried")" == "stale agy 2026.12.01.1 2026.12.03.1" ]] || fail "detect.tried, stale: $(cat "$sd/run/detect.tried")"
printf 'id = "agy"\nversion = "mine"\n' > "$hconf/agy.toml"; look; [[ -z "$(calls)" ]] || fail "detect: a hand-written override: $(calls)"
rm -f "$hconf/agy.toml"; mkdir -p "$hcov"; echo "2026.12.03.1 1-2" > "$hcov/agy.covered"; look
[[ -z "$(calls)" ]] || fail "detect: a remote found to read the screens itself: $(calls)"
remote 2026.12.04.1; look; [[ "$(calls)" == "sync|" ]] || fail "detect: a newer remote than the one found covering: $(calls)"
sched TUIDEV_REPO="$tmp/nowhere" TUIDEV_HOME="$tmp/nowhere"; [[ -z "$(calls)" ]] || fail "detect: no tuidev files: $(calls)"
# An update holds the lock (the script exits 75): that is no attempt. Nothing
# is recorded, so the next look retries; an earlier record stays as it was.
rm -f "$sd/run/detect.tried"
rm -f "$sd/run/detect.stamp"; sched TUIDEV_REPO="$hr" SYNC_RC=75
[[ "$(calls)" == "sync|" && ! -e "$sd/run/detect.tried" ]] || fail "detect: lock busy recorded an attempt: $(calls) $(cat "$sd/run/detect.tried" 2>&1)"
look; [[ "$(calls)" == "sync|" ]] || fail "detect: the look after a busy lock did not retry: $(calls)"
[[ -r "$sd/run/detect.tried" ]] || fail "detect: a real run recorded nothing"
{ echo $((FAKE_NOW - 86400 - 5)); echo "missing agy 2026.12.01.1"; } > "$sd/run/detect.tried"; before="$(cat "$sd/run/detect.tried")"
rm -f "$sd/run/detect.stamp"; sched TUIDEV_REPO="$hr" SYNC_RC=75
[[ "$(calls)" == "sync|" && "$(cat "$sd/run/detect.tried")" == "$before" ]] || fail "detect: lock busy changed an earlier record: $(cat "$sd/run/detect.tried")"
# The installed release is run, not the clone TUIDEV_REPO names.
rel="$tmp/hhome/current"; mkdir -p "$rel/configs/herdr/agent-detection" "$rel/scripts"
: > "$rel/configs/herdr/agent-detection/agy.rules.toml"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho release >> "$SCHED_LOG"\n' > "$rel/scripts/herdr_detection.sh"
rm -f "$sd/run/detect.stamp" "$sd/run/detect.tried"; sched TUIDEV_REPO="$hr" TUIDEV_HOME="$tmp/hhome"
[[ "$(calls)" == "release|" ]] || fail "detect: a clone beside a release: $(calls)"
rm -rf "$tmp/hhome" "$sd/run/detect.tried"; look; [[ "$(calls)" == "sync|" ]] || fail "detect: a clone install without a release: $(calls)"
herdr_mark="$(sed -n "s/^HERDR_DETECT_MARK='\(.*\)'$/\1/p" "$REPO_DIR/scripts/lib/herdr.sh")"
[[ -n "$herdr_mark" && "$herdr_mark" == "$_AGENTS_DETECT_MARK" ]] || fail "agents' override mark is not herdr.sh's: $herdr_mark"
rm -rf "$HOME/.local/state/herdr" "$HOME/.config/herdr" "$hcov" "${sd:?}/run"
pass "sample --scheduled: a stale or missing Herdr detection override runs the repo's sync, once a state (again after a day), looked at every 5 minutes; nothing without Herdr's manifests"

# The real command: the fast path's no-op writes nothing and prints nothing;
# a bad option is refused.
nd="$tmp/sched-real"; mkdir -p "$nd"; command date +%s > "$nd/sample.stamp"   # the real clock: a real run
out="$(AGENTS_DATA_DIR="$nd" AGENTS_RUN_DIR="$nd/run" bash "$REPO_DIR/bin/agents" sample --scheduled 2>&1)" || fail "sample --scheduled failed: $out"
[[ -z "$out" && "$(ls "$nd")" == sample.stamp ]] || fail "the no-op printed or wrote: $out / $(ls "$nd")"
rc=0; out="$(AGENTS_DATA_DIR="$nd" bash "$REPO_DIR/bin/agents" sample --bogus 2>&1)" || rc=$?
[[ $rc -eq 2 && "$out" == "usage: agents sample [--scheduled]" ]] || fail "sample --bogus: rc $rc, $out"
pass "agents sample --scheduled: a no-op writes and prints nothing; a bad option is refused"

# 8. How old the newest sample is: one dim line in agents, report and
# limits once it is 10 minutes old (or none ran), with what starts a
# sampler here; nothing while it is fresh or with history off.
noon=$((FAKE_NOW + 43200))
line() { ( for kv in "$@"; do export "${kv?}"; done; AGENTS_DATA_DIR="$sd" TZ=UTC _agents_sampler_line "$noon"; printf '%s' "$REPLY" ); }
echo $((noon - 30)) > "$sd/sample.stamp"
[[ -z "$(line)" ]] || fail "a fresh sample: $(line)"
echo $((noon - 700)) > "$sd/sample.stamp"
[[ "$(line OSTYPE=darwin25)" == "no sampler has run since 11:48: tuidev install --pack monitoring starts one" ]] || fail "stale on macOS: $(line OSTYPE=darwin25)"
[[ "$(line OSTYPE=linux-gnu)" == "no sampler has run since 11:48: tuidev install --pack monitoring starts one" ]] || fail "stale on Linux, no timer: $(line OSTYPE=linux-gnu)"
mkdir -p "$tmp/xdg/systemd/user"; : > "$tmp/xdg/systemd/user/tuidev-sample.timer"
[[ "$(line OSTYPE=linux-gnu XDG_CONFIG_HOME="$tmp/xdg")" == "no sampler has run since 11:48: systemctl --user enable --now tuidev-sample.timer starts one" ]] \
    || fail "stale on Linux with the timer installed: $(line OSTYPE=linux-gnu XDG_CONFIG_HOME="$tmp/xdg")"
[[ "$(line AGENTS_SAMPLER=0)" == "no sampler has run since 11:48: AGENTS_SAMPLER=0 in agents.conf; agents watch samples while it runs" ]] || fail "stale, sampler off: $(line AGENTS_SAMPLER=0)"
[[ "$(line OSTYPE=linux-gnu)" != *menu* && "$(line AGENTS_SAMPLER=0)" != *menu* ]] || fail "the line names a menu"
echo $((noon - 2 * 86400)) > "$sd/sample.stamp"
[[ "$(line)" == "no sampler has run since Oct 12 12:00: "* ]] || fail "stale since another day: $(line)"
rm -f "$sd/sample.stamp"
[[ "$(line)" == "no sampler has run yet: tuidev install --pack monitoring starts one" ]] || fail "never sampled: $(line)"
[[ -z "$(line AGENTS_HISTORY=0)" ]] || fail "history off still says: $(line AGENTS_HISTORY=0)"
out="$(AGENTS_DATA_DIR="$sd" AGENTS_WIDTH=44 AGENTS_SAMPLER=0 _agents_sampler_say "$noon")"
[[ "$(printf '%s\n' "$out" | awk 'length > 44' | wc -l | tr -d ' ')" == 0 && "$out" == *$'\n  '* ]] || fail "folded to 44 columns: $out"
pass "the sampler line: none while fresh or with history off; stale and never, with the fix for this platform and setting, never a menu; folded to the width"

# The views: agents report ends with when its data is from, and the JSON of
# report and limits carries sampled_at (null when no sample ran).
echo $((FAKE_NOW - 30)) > "$sd/sample.stamp"
out="$(AGENTS_DATA_DIR="$sd" TZ=UTC agents_report)"
[[ "$out" == *$'\n'"data as of Oct 13 23:59" && "$out" != *"no sampler"* ]] || fail "report, fresh: $out"
[[ "$(AGENTS_DATA_DIR="$sd" agents_report --json)" == *'"sampled_at":'$((FAKE_NOW - 30))','* ]] || fail "report json sampled_at: $(AGENTS_DATA_DIR="$sd" agents_report --json)"
[[ "$(AGENTS_DATA_DIR="$sd" agents_report --view runs --json)" == *'"sampled_at":'$((FAKE_NOW - 30))* ]] || fail "report view json sampled_at"
[[ "$(AGENTS_DATA_DIR="$sd" agents_limits --json)" == *'"sampled_at":'$((FAKE_NOW - 30))','* ]] || fail "limits json sampled_at: $(AGENTS_DATA_DIR="$sd" agents_limits --json)"
echo $((FAKE_NOW - 3600)) > "$sd/sample.stamp"
out="$(AGENTS_DATA_DIR="$sd" TZ=UTC agents_report)"
[[ "$out" == *$'\n'"data as of Oct 13 23:00"$'\n'"no sampler has run since Oct 13 23:00: "* ]] || fail "report, stale: $out"
[[ "$(AGENTS_DATA_DIR="$sd" agents_limits)" == *"no sampler has run since "* ]] || fail "limits, stale: $(AGENTS_DATA_DIR="$sd" agents_limits)"
rm -f "$sd/sample.stamp"
[[ "$(AGENTS_DATA_DIR="$sd" agents_report --json)" == *'"sampled_at":null,'* ]] || fail "report json without a sample"
[[ "$(AGENTS_DATA_DIR="$sd" agents_limits --json)" == *'"sampled_at":null,'* ]] || fail "limits json without a sample"
[[ "$(AGENTS_DATA_DIR="$sd" agents_limits --json)" != *"no sampler"* ]] || fail "limits json printed the text line"
pass "report: data as of HH:MM, and the stale line; report and limits JSON: sampled_at (null without a sample), no text line"

# 9. Live smoke test, last (it drops the stubs): one real sample into a temp
# dir, where ps works.
unset -f agents_snapshot _agents_keep_pids _agents_cwds date
if ps -o lstart= -p $$ >/dev/null 2>&1; then
    AGENTS_DATA_DIR="$tmp/live" bash "$REPO_DIR/bin/agents" sample || fail "live agents sample failed"
    [[ -s "$tmp/live/sample.state" && -s "$tmp/live/sample.stamp" ]] || fail "live sample wrote no state"
    AGENTS_DATA_DIR="$tmp/live" bash "$REPO_DIR/bin/agents" report >/dev/null || fail "live report failed"
    pass "live: agents sample and report run against this machine"
else
    echo "SKIP: ps unavailable here (sandbox?): live sample not run"
fi

echo "All agents history tests passed."
