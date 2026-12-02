#!/bin/bash
# Tests for desktop agent app monitoring (Codex Desktop, Antigravity IDE):
#   - Codex Desktop rollout scanning, originator/source filtering, caching (#v3),
#     completed_at/started_at & UserMessage parsing, CLI-pane cwd deduplication,
#     and active + recent-review (Option A, no Parked) state mapping; a rollout
#     first seen mid-write appears once its session_meta line is whole; a long
#     non-ASCII prompt is cut at a character, never inside one
#   - Antigravity IDE SQLite WAL snapshot reading (lock-free, mid-copy safety),
#     step WAITING -> blocked, active/not_fully_idle -> working, recent idle -> done
#     (older idle omitted), subagent/killed/antigravity-cli/bad-ID exclusions,
#     file:// URI decoding, a step index of -1, tabs in workspace_uris; no
#     snapshot copy outlives its query (success, mid-copy change, SIGTERM) and
#     a stale one is swept
#   - AGENTS_DESKTOP=0 toggle and config validation
#   - agents, agents ls, agents json, agents tsv + SwiftBar menu output (Copy path,
#     Open in Finder, zero Parked desktop items), agents cwd <desk-key>
#   - agents jump --app validation and launch
# Run: bash scripts/lib/test_agents_desktop.sh -> exit 0 on pass.

# Stubs are called by the sourced functions; settings change per case.
# shellcheck disable=SC2016,SC2030,SC2031,SC2034,SC2317,SC2329
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-desktop.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

for v in $(compgen -v AGENTS_) XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME TUIDEV_STATE_DIR CLAUDE_CONFIG_DIR CODEX_HOME; do
    unset "$v"
done
export HOME="$tmp/home" TMPDIR="$tmp/tmp" LC_ALL=C TZ=UTC NO_COLOR=1
export AGENTS_TESTING=1 AGENTS_NO_HERDR=1 AGENTS_CONF="$tmp/none.conf"
export AGENTS_RUN_DIR="$tmp/run" AGENTS_DATA_DIR="$tmp/data"
export AGENTS_UID=501 AGENTS_SELF=99999
mkdir -p "$HOME" "$TMPDIR" "$AGENTS_RUN_DIR" "$AGENTS_DATA_DIR"

# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"
_agents_utf8() { return 0; }

# Fixed clock: 2026-10-14 09:00:00 UTC -> 1791968400
# Verify via _agents_strftime or date.
NOW=1791968400
export AGENTS_NOW="$NOW"
date() {
    case "$*" in
        '+%s %Y-%m-%d') echo "$NOW 2026-10-14" ;;
        '+%s %z')       echo "$NOW +0000" ;;
        +%s)            echo "$NOW" ;;
        +%Y-%m-%d)      echo 2026-10-14 ;;
        *)              command date "$@" ;;
    esac
}
# Make _agents_strftime deterministic under both bash 3.2 and 4+ for tests.
_agents_strftime() {
    local _fmt="$2" _ep="${3:-$NOW}"
    case "$_fmt" in
        '%Y/%m/%d')
            if [[ $_ep -eq $NOW ]]; then printf -v "$1" '%s' "2026/10/14"
            else printf -v "$1" '%s' "2026/10/13"; fi ;;
        %s) printf -v "$1" '%s' "$_ep" ;;
        %z) printf -v "$1" '%s' "+0000" ;;
        %Y-%m-%d) printf -v "$1" '%s' "2026-10-14" ;;
        *) printf -v "$1" '%s' "$(command date -u -r "$_ep" "+$_fmt" 2>/dev/null || command date -u -d "@$_ep" "+$_fmt" 2>/dev/null)" ;;
    esac
}

# Stubbed machine probes (no real ps/lsof/tmux).
PS_FIX='    1     0     0 root               0.0  20000 10:00.00 13-16:00:00 Wed Sep 30 16:57:15 2026     /sbin/launchd'
agents_snapshot() { printf '%s\n' "$PS_FIX"; }
_agents_listeners() { :; }
_agents_keep_pids() { :; }
_agents_tmux_up() { return 1; }
_agents_cwds() {
    if [[ "${1:-}" == --stdout ]]; then shift; fi
    for p in "$@"; do
        [[ "$p" == 2000 ]] && printf '2000\t%s/work/cli-codex\n' "$HOME"
    done
}
_agents_tsv_machine() { printf '1.0\t8\t50\tnormal\t-\t-\nthermal\t0\tnominal\npower\tautomatic\nlid\toff\t-\t0\t0\n\n'; }

# Helper to set mtime of a file relative to NOW (in seconds ago).
set_mtime_ago() {
    local file="$1" ago="$2" ts stamp
    ts=$((NOW - ago))
    stamp="$(command date -u -r "$ts" '+%Y%m%d%H%M.%S' 2>/dev/null || command date -u -d "@$ts" '+%Y%m%d%H%M.%S' 2>/dev/null)"
    touch -t "$stamp" "$file"
}

# utf8_ok TEXT — TEXT is valid UTF-8 (iconv refuses a character cut short).
# HAVE_ICONV: only where iconv is there and does refuse one.
utf8_ok() { printf '%s' "$1" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1; }
HAVE_ICONV=""
if command -v iconv >/dev/null 2>&1 && utf8_ok "ok" && ! utf8_ok "$(printf 'a\346\227')"; then HAVE_ICONV=1; fi
# rep TEXT N — TEXT, N times.
rep() { local o="" i; for ((i = 0; i < $2; i++)); do o+="$1"; done; printf '%s' "$o"; }
# snaps_left — the snapshot dirs in the run dir, one per line.
snaps_left() { local d; for d in "$AGENTS_RUN_DIR"/sqlsnap.*; do [[ ! -e "$d" && ! -L "$d" ]] || printf '%s\n' "$d"; done; }
desk_rows_now() { agents_collect | awk -F '\t' '$1 == "desk"'; }

# --- 1. Config validation ----------------------------------------------------
_agents_conf_valid AGENTS_DESKTOP 1 || fail "AGENTS_DESKTOP=1 rejected"
_agents_conf_valid AGENTS_DESKTOP 0 || fail "AGENTS_DESKTOP=0 rejected"
! _agents_conf_valid AGENTS_DESKTOP 2 || fail "AGENTS_DESKTOP=2 accepted"
! _agents_conf_valid AGENTS_DESKTOP yes || fail "AGENTS_DESKTOP=yes accepted"
[[ "$AGENTS_DESKTOP" == 1 ]] || fail "AGENTS_DESKTOP default is not 1: $AGENTS_DESKTOP"
pass "AGENTS_DESKTOP defaults to 1 and validates 0/1 only"

# --- 2. Codex Desktop rollout fixtures ---------------------------------------
CSESS="$HOME/.codex/sessions/2026/10/14"
CSESS_OLD="$HOME/.codex/sessions/2026/10/01"
mkdir -p "$CSESS" "$CSESS_OLD"

# 2a. Active working thread (< 5m ago), with IDE prompt wrapper.
f_work="$CSESS/rollout-2026-10-14T08-55-00-11111111-1111-4111-8111-111111111111.jsonl"
cat > "$f_work" <<EOF
{"timestamp":"2026-10-14T08:55:00.000Z","type":"session_meta","payload":{"id":"11111111-1111-4111-8111-111111111111","timestamp":"2026-10-14T08:55:00.000Z","cwd":"$HOME/work/app-one","originator":"Codex Desktop","source":"cli"}}
{"timestamp":"2026-10-14T08:58:00.000Z","type":"event_msg","payload":{"type":"task_started"}}
{"timestamp":"2026-10-14T08:58:01.000Z","type":"event_msg","payload":{"type":"user_message","message":"# Context\n\n## My request for Codex:\nFix the flaky cache test"}}
EOF
set_mtime_ago "$f_work" 60

# 2b. Quiet open thread (10m ago, < 30m review window -> unknown / quiet).
f_quiet="$CSESS/rollout-2026-10-14T08-40-00-22222222-2222-4222-8222-222222222222.jsonl"
cat > "$f_quiet" <<EOF
{"timestamp":"2026-10-14T08:40:00.000Z","type":"session_meta","payload":{"id":"22222222-2222-4222-8222-222222222222","timestamp":"2026-10-14T08:40:00.000Z","cwd":"$HOME/work/app-quiet","originator":"Codex Desktop"}}
{"timestamp":"2026-10-14T08:41:00.000Z","type":"event_msg","payload":{"type":"task_started"}}
{"timestamp":"2026-10-14T08:41:01.000Z","type":"event_msg","payload":{"type":"user_message","message":"Wait for user input"}}
EOF
set_mtime_ago "$f_quiet" 600

# 2b2. Stale quiet open thread (40m ago, >= 30m -> excluded, no zombie row).
f_quiet_old="$CSESS/rollout-2026-10-14T08-20-00-22222222-2222-4222-8222-222222222223.jsonl"
cat > "$f_quiet_old" <<EOF
{"timestamp":"2026-10-14T08:20:00.000Z","type":"session_meta","payload":{"id":"22222222-2222-4222-8222-222222222223","timestamp":"2026-10-14T08:20:00.000Z","cwd":"$HOME/work/app-quiet-old","originator":"Codex Desktop"}}
{"timestamp":"2026-10-14T08:21:00.000Z","type":"event_msg","payload":{"type":"task_started"}}
EOF
set_mtime_ago "$f_quiet_old" 2400

# 2c. Done thread (10m ago -> review).
f_done="$CSESS/rollout-2026-10-14T08-49-00-33333333-3333-4333-8333-333333333333.jsonl"
cat > "$f_done" <<EOF
{"timestamp":"2026-10-14T08:45:00.000Z","type":"session_meta","payload":{"id":"33333333-3333-4333-8333-333333333333","timestamp":"2026-10-14T08:45:00.000Z","cwd":"$HOME/work/app-done","originator":"Codex Desktop"}}
{"timestamp":"2026-10-14T08:46:00.000Z","type":"event_msg","payload":{"type":"task_started"}}
{"timestamp":"2026-10-14T08:46:01.000Z","type":"event_msg","payload":{"type":"user_message","message":"Refactor billing"}}
{"timestamp":"2026-10-14T08:50:00.000Z","type":"event_msg","payload":{"type":"task_complete"}}
EOF
set_mtime_ago "$f_done" 600
mkdir -p "$HOME/work/app-done"

# 2c2. Recent item_completed/UserMessage thread (completed_at 2m ago -> review with extracted title).
f_item="$CSESS/rollout-2026-10-14T08-58-00-33333333-3333-4333-8333-333333333334.jsonl"
done_recent=$((NOW - 120))
cat > "$f_item" <<EOF
{"timestamp":"2026-10-14T08:55:00.000Z","type":"session_meta","payload":{"id":"33333333-3333-4333-8333-333333333334","timestamp":"2026-10-14T08:55:00.000Z","cwd":"$HOME/work/app-item","originator":"Codex Desktop"}}
{"timestamp":"2026-10-14T08:55:01.000Z","type":"event_msg","payload":{"type":"item_completed","turn_id":"turn-1","item":{"type":"UserMessage","id":"item-1","content":[{"type":"text","text":"Fix imported UI prompt"}]}}}
{"timestamp":"2026-10-14T08:58:00.000Z","type":"event_msg","payload":{"type":"task_complete","completed_at":$done_recent}}
EOF
set_mtime_ago "$f_item" 120

# 2c3. Externally imported rollout with fresh mtime/envelope timestamp (60s ago)
#      but old inner payload.completed_at (5h ago) -> excluded!
f_imported="$CSESS/rollout-2026-10-14T08-59-00-33333333-3333-4333-8333-333333333335.jsonl"
done_5h=$((NOW - 18000))
cat > "$f_imported" <<EOF
{"timestamp":"2026-10-14T08:59:00.000Z","type":"session_meta","payload":{"id":"33333333-3333-4333-8333-333333333335","timestamp":"2026-10-14T08:59:00.000Z","cwd":"$HOME/work/app-imported","originator":"Codex Desktop"}}
{"timestamp":"2026-10-14T08:59:00.000Z","type":"event_msg","payload":{"type":"item_completed","turn_id":"external-import-turn-1","item":{"type":"UserMessage","id":"item-1","content":[{"type":"text","text":"Old imported chat"}]}}}
{"timestamp":"2026-10-14T08:59:00.000Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"external-import-turn-1","completed_at":$done_5h}}
EOF
set_mtime_ago "$f_imported" 60

# 2c4. Old done thread (40m ago, >= 30m review window) -> excluded.
f_done_old="$CSESS/rollout-2026-10-14T08-20-00-33333333-3333-4333-8333-333333333336.jsonl"
cat > "$f_done_old" <<EOF
{"timestamp":"2026-10-14T08:19:00.000Z","type":"session_meta","payload":{"id":"33333333-3333-4333-8333-333333333336","timestamp":"2026-10-14T08:19:00.000Z","cwd":"$HOME/work/app-done-old","originator":"Codex Desktop"}}
{"timestamp":"2026-10-14T08:20:00.000Z","type":"event_msg","payload":{"type":"task_complete"}}
EOF
set_mtime_ago "$f_done_old" 2400

# 2d. Aborted thread -> excluded (never placed in Parked).
f_abort="$CSESS/rollout-2026-10-14T08-20-00-44444444-4444-4444-8444-444444444444.jsonl"
cat > "$f_abort" <<EOF
{"timestamp":"2026-10-14T08:20:00.000Z","type":"session_meta","payload":{"id":"44444444-4444-4444-8444-444444444444","timestamp":"2026-10-14T08:20:00.000Z","cwd":"$HOME/work/app-abort","originator":"Codex Desktop"}}
{"timestamp":"2026-10-14T08:21:00.000Z","type":"event_msg","payload":{"type":"turn_aborted"}}
EOF
set_mtime_ago "$f_abort" 2400

# 2e. Non-desktop originator (codex_cli_rs) -> skipped & cached SKIP=1.
f_cli="$CSESS/rollout-2026-10-14T08-50-00-55555555-5555-4555-8555-555555555555.jsonl"
cat > "$f_cli" <<EOF
{"timestamp":"2026-10-14T08:50:00.000Z","type":"session_meta","payload":{"id":"55555555-5555-4555-8555-555555555555","timestamp":"2026-10-14T08:50:00.000Z","cwd":"$HOME/work/other","originator":"codex_cli_rs","source":"cli"}}
{"timestamp":"2026-10-14T08:50:01.000Z","type":"event_msg","payload":{"type":"task_started"}}
EOF
set_mtime_ago "$f_cli" 30

# 2f. Internal subagent thread -> skipped.
f_sub="$CSESS/rollout-2026-10-14T08-50-00-66666666-6666-4666-8666-666666666666.jsonl"
cat > "$f_sub" <<EOF
{"timestamp":"2026-10-14T08:50:00.000Z","type":"session_meta","payload":{"id":"66666666-6666-4666-8666-666666666666","timestamp":"2026-10-14T08:50:00.000Z","cwd":"$HOME/work/sub","originator":"Codex Desktop","source":{"subagent":{"parent":"1111"}}}}
{"timestamp":"2026-10-14T08:50:01.000Z","type":"event_msg","payload":{"type":"task_started"}}
EOF
set_mtime_ago "$f_sub" 30

# 2g. Old (> 24h) thread -> excluded by window.
f_old="$CSESS_OLD/rollout-2026-10-01T08-00-00-77777777-7777-4777-8777-777777777777.jsonl"
cat > "$f_old" <<EOF
{"timestamp":"2026-10-01T08:00:00.000Z","type":"session_meta","payload":{"id":"77777777-7777-4777-8777-777777777777","timestamp":"2026-10-01T08:00:00.000Z","cwd":"$HOME/work/ancient","originator":"Codex Desktop"}}
EOF
set_mtime_ago "$f_old" 100000

# 2h. Thread matching live CLI codex cwd -> deduped out when CLI process runs there.
f_dedup="$CSESS/rollout-2026-10-14T08-59-00-88888888-8888-4888-8888-888888888888.jsonl"
cat > "$f_dedup" <<EOF
{"timestamp":"2026-10-14T08:59:00.000Z","type":"session_meta","payload":{"id":"88888888-8888-4888-8888-888888888888","timestamp":"2026-10-14T08:59:00.000Z","cwd":"$HOME/work/cli-codex","originator":"Codex Desktop"}}
{"timestamp":"2026-10-14T08:59:01.000Z","type":"event_msg","payload":{"type":"task_started"}}
EOF
set_mtime_ago "$f_dedup" 20

PS_FIX=$'    1     0     0 root               0.0  20000 10:00.00 13-16:00:00 Wed Sep 30 16:57:15 2026     /sbin/launchd\n 2000     1   501 me                 1.0 300000  01:00.00    00:30:00 Wed Oct 14 08:30:00 2026     codex'

recs="$(agents_collect)"
[[ "$recs" == *$'\nprobe\tlisten\tok' ]] || fail "probe listen not last line of agents_collect: $(printf '%s\n' "$recs" | tail -3)"
desk_lines="$(printf '%s\n' "$recs" | awk -F '\t' '$1 == "desk"')"

[[ "$desk_lines" == *"codex:11111111-1111-4111-8111-111111111111"$'\t'"codex"$'\t'"Codex"$'\t'"working"$'\t'*$'\t'"$HOME/work/app-one"$'\t'"app-one"$'\t'"Fix the flaky cache test"$'\t'"working"* ]] \
    || fail "Codex working row unexpected: $desk_lines"
[[ "$desk_lines" == *"codex:22222222-2222-4222-8222-222222222222"$'\t'"codex"$'\t'"Codex"$'\t'"unknown"$'\t'*$'\t'"quiet"* ]] \
    || fail "Codex quiet row unexpected: $desk_lines"
[[ "$desk_lines" == *"codex:33333333-3333-4333-8333-333333333333"$'\t'"codex"$'\t'"Codex"$'\t'"done"$'\t'*$'\t'"Refactor billing"$'\t'"done"* ]] \
    || fail "Codex done row unexpected: $desk_lines"
[[ "$desk_lines" == *"codex:33333333-3333-4333-8333-333333333334"$'\t'"codex"$'\t'"Codex"$'\t'"done"$'\t'*$'\t'"Fix imported UI prompt"$'\t'"done"* ]] \
    || fail "Codex item_completed UserMessage row unexpected: $desk_lines"

[[ "$desk_lines" != *"22222223"* ]] || fail "stale quiet open thread not excluded"
[[ "$desk_lines" != *"33333335"* ]] || fail "old imported completed_at thread not excluded"
[[ "$desk_lines" != *"33333336"* ]] || fail "old done (>30m) thread not excluded"
[[ "$desk_lines" != *"44444444"* ]] || fail "aborted thread not excluded"
[[ "$desk_lines" != *"55555555"* ]] || fail "codex_cli_rs thread not skipped"
[[ "$desk_lines" != *"66666666"* ]] || fail "internal subagent thread not skipped"
[[ "$desk_lines" != *"77777777"* ]] || fail "old >24h thread not excluded"
[[ "$desk_lines" != *"88888888"* ]] || fail "live CLI codex cwd thread not deduped"

# Cache check: #v3 header written, SKIP=1 persisted, an unversioned or older
# cache is invalidated and re-parsed, and unchanged mtime/size reuses the cache.
[[ "$(head -1 "$AGENTS_RUN_DIR/desk-codex.cache")" == "#v3" ]] || fail "Codex cache missing #v3 header"
grep -q $'55555555.*\t1\t' "$AGENTS_RUN_DIR/desk-codex.cache" || fail "CLI thread not cached as SKIP=1"
grep -q $'66666666.*\t1\t' "$AGENTS_RUN_DIR/desk-codex.cache" || fail "subagent thread not cached as SKIP=1"

printf '%s\t9999999999\t1\t0\t33333333-3333-4333-8333-333333333335\t-\t-\tdone\t0\t0\t-\n' "$f_imported" > "$AGENTS_RUN_DIR/desk-codex.cache"
desk_rebuilt="$(agents_collect | awk -F '\t' '$1 == "desk"')"
[[ "$(head -1 "$AGENTS_RUN_DIR/desk-codex.cache")" == "#v3" && "$desk_rebuilt" != *"33333335"* ]] \
    || fail "legacy unversioned Codex cache was not invalidated cleanly: $desk_rebuilt"
# A #v2 cache's SKIP=1 could mean "no session_meta yet": never reused.
printf '#v2\n%s\t9999999999\t1\t1\t33333333-3333-4333-8333-333333333333\t-\t-\tunknown\t0\t0\t-\n' "$f_done" > "$AGENTS_RUN_DIR/desk-codex.cache"
desk_rebuilt="$(desk_rows_now)"
[[ "$(head -1 "$AGENTS_RUN_DIR/desk-codex.cache")" == "#v3" && "$desk_rebuilt" == *"codex:33333333-3333-4333-8333-333333333333"* ]] \
    || fail "a #v2 Codex cache was reused: $desk_rebuilt"

# Second call with same mtime/size uses cache (replace parser to prove it isn't invoked).
(
    _agents_codex_parse_file() { echo "FAIL: parser called on warm cache" >&2; return 1; }
    recs2="$(agents_collect)"
    [[ "$(printf '%s\n' "$recs2" | grep -c '^desk'$'\t')" == 4 ]] || fail "warm cache count mismatch"
) || fail "warm cache test failed"

# Append completion to f_work and bump mtime -> updates to done.
printf '{"timestamp":"2026-10-14T08:59:30.000Z","type":"event_msg","payload":{"type":"task_complete"}}\n' >> "$f_work"
set_mtime_ago "$f_work" 10
desk_lines="$(agents_collect | awk -F '\t' '$1 == "desk"')"
[[ "$desk_lines" == *"codex:11111111-1111-4111-8111-111111111111"$'\t'"codex"$'\t'"Codex"$'\t'"done"$'\t'* ]] \
    || fail "appended task_complete did not update cached thread: $desk_lines"
# Reset f_work back to working for downstream view tests.
grep -v task_complete "$f_work" > "$f_work.tmp" && mv "$f_work.tmp" "$f_work"
set_mtime_ago "$f_work" 60

pass "Codex Desktop: working, quiet, done, idle, filtering, CLI dedup, and incremental cache"

# A rollout that is not a desktop thread stays skipped as it grows, without
# being read again: its session_meta line said so.
desk_rows_now >/dev/null        # f_work changed above: the cache is warm again
printf '{"timestamp":"2026-10-14T08:59:40.000Z","type":"event_msg","payload":{"type":"task_complete"}}\n' >> "$f_cli"
set_mtime_ago "$f_cli" 15
(
    _agents_codex_parse_file() { : > "$tmp/parsed"; return 1; }
    [[ "$(desk_rows_now)" != *"55555555"* ]] || fail "a grown CLI rollout became a desktop row"
    [[ ! -e "$tmp/parsed" ]] || fail "a rollout known not to be a desktop thread was parsed again"
) || exit 1
grep -q "^$f_cli"$'\t[0-9]*\t[0-9]*\t1\t' "$AGENTS_RUN_DIR/desk-codex.cache" || fail "grown CLI rollout lost its SKIP=1"

# A rollout first seen while Codex is still writing its session_meta line (no
# originator yet): not a desktop thread yet (SKIP=2), and it must appear once
# the line is whole.
part_id="abcdef01-0000-4000-8000-000000000001"
f_part="$CSESS/rollout-2026-10-14T08-59-30-$part_id.jsonl"
printf '{"timestamp":"2026-10-14T08:59:30.000Z","type":"session_meta","payload":{"id":"%s","timestamp":"2026-10-14T08:59:30.000Z","cwd":"%s/work/app-part"' "$part_id" "$HOME" > "$f_part"
set_mtime_ago "$f_part" 30
[[ "$(desk_rows_now)" != *"$part_id"* ]] || fail "a half-written rollout became a row"
grep -q "^$f_part"$'\t[0-9]*\t[0-9]*\t2\t' "$AGENTS_RUN_DIR/desk-codex.cache" || fail "half-written rollout not cached as SKIP=2: $(grep "$part_id" "$AGENTS_RUN_DIR/desk-codex.cache")"
# Unchanged: not read again.
(
    _agents_codex_parse_file() { : > "$tmp/parsed"; return 1; }
    desk_rows_now >/dev/null
    [[ ! -e "$tmp/parsed" ]] || fail "an unchanged half-written rollout was parsed again"
) || exit 1
printf ',"originator":"Codex Desktop","source":"vscode"}}\n{"timestamp":"2026-10-14T08:59:40.000Z","type":"event_msg","payload":{"type":"task_started"}}\n' >> "$f_part"
set_mtime_ago "$f_part" 20
desk_lines="$(desk_rows_now)"
[[ "$desk_lines" == *"codex:$part_id"$'\t'"codex"$'\t'"Codex"$'\t'"working"$'\t'*$'\t'"$HOME/work/app-part"$'\t'"app-part"$'\t'* ]] \
    || fail "a rollout first seen mid-write stayed hidden once its session_meta line was whole: $desk_lines"
# The same for a file with no session_meta line at all yet, and for a whole
# line that names no originator (pending until a line follows it: then for good).
none_id="abcdef01-0000-4000-8000-000000000002"
f_none="$CSESS/rollout-2026-10-14T08-59-31-$none_id.jsonl"
printf '{"timestamp":"2026-10-14T08:59:31.000Z","ty' > "$f_none"
set_mtime_ago "$f_none" 30
desk_rows_now >/dev/null
grep -q "^$f_none"$'\t[0-9]*\t[0-9]*\t2\t' "$AGENTS_RUN_DIR/desk-codex.cache" || fail "a rollout with no session_meta yet not cached as SKIP=2"
printf 'pe":"session_meta","payload":{"id":"%s","cwd":"%s/work/app-none"}}\n' "$none_id" "$HOME" >> "$f_none"
set_mtime_ago "$f_none" 25
desk_lines="$(desk_rows_now)"
[[ "$desk_lines" != *"$none_id"* ]] || fail "a session_meta without an originator became a row"
grep -q "^$f_none"$'\t[0-9]*\t[0-9]*\t2\t' "$AGENTS_RUN_DIR/desk-codex.cache" || fail "a last line without an originator was skipped for good"
printf '{"timestamp":"2026-10-14T08:59:41.000Z","type":"event_msg","payload":{"type":"task_started"}}\n' >> "$f_none"
set_mtime_ago "$f_none" 20
desk_lines="$(desk_rows_now)"
[[ "$desk_lines" != *"$none_id"* ]] || fail "a thread with no originator became a row"
grep -q "^$f_none"$'\t[0-9]*\t[0-9]*\t1\t' "$AGENTS_RUN_DIR/desk-codex.cache" || fail "a whole session_meta with no originator not cached as SKIP=1"
rm -f "$f_none"
pass "Codex Desktop: a rollout first seen mid-write appears once its session_meta line is whole; a non-desktop one stays skipped unread"

# A long non-ASCII prompt is cut at a character: LC_ALL=C cuts by bytes, and
# half a character is not UTF-8 (agents json, the menu). Three offsets, so the
# cut falls after 0, 1 and 2 bytes of a three-byte character.
wide="$(printf '\346\227\245')"
for n in 0 1 2; do
    f_u="$CSESS/rollout-2026-10-14T08-57-0$n-abcdef02-0000-4000-8000-00000000000$n.jsonl"
    printf '{"timestamp":"2026-10-14T08:57:00.000Z","type":"session_meta","payload":{"id":"abcdef02-0000-4000-8000-00000000000%s","cwd":"%s/work/app-utf8","originator":"Codex Desktop"}}\n{"timestamp":"2026-10-14T08:57:01.000Z","type":"event_msg","payload":{"type":"task_started"}}\n{"timestamp":"2026-10-14T08:57:02.000Z","type":"event_msg","payload":{"type":"user_message","message":"%s%s"}}\n' \
        "$n" "$HOME" "$(rep a "$n")" "$(rep "$wide" 80)" > "$f_u"
    set_mtime_ago "$f_u" 100
done
desk_lines="$(desk_rows_now)"
for n in 0 1 2; do
    ti="$(printf '%s\n' "$desk_lines" | awk -F '\t' -v k="codex:abcdef02-0000-4000-8000-00000000000$n" '$2 == k { print $10 }')"
    [[ "$ti" == "$(rep a "$n")$wide$wide"*"$wide..." && ${#ti} -le 120 && ${#ti} -ge 115 ]] || fail "long non-ASCII Codex title (offset $n, ${#ti} bytes): $ti"
    [[ $(( (${#ti} - 3 - n) % 3 )) -eq 0 ]] || fail "Codex title cut inside a character (offset $n, ${#ti} bytes)"
    [[ -z "$HAVE_ICONV" ]] || utf8_ok "$ti" || fail "Codex title is not valid UTF-8 (offset $n)"
done
pass "Codex Desktop: a long non-ASCII prompt is cut at a character boundary (valid UTF-8)"

# --- 3. Antigravity Desktop (SQLite WAL snapshots) ---------------------------
if command -v sqlite3 >/dev/null 2>&1; then
    AGY_DIR="$HOME/.gemini/antigravity"
    mkdir -p "$AGY_DIR/conversations"
    sum_db="$AGY_DIR/conversation_summaries.db"

    # Build summaries DB in WAL mode. abab7777 is as the app stores a
    # conversation nobody typed into yet (last_user_input_step_index -1, the
    # column's default), with a tab and a line feed in workspace_uris; acac8888
    # has a long non-ASCII title (cut after one byte of a two-byte character).
    agy_long="$(rep "$(printf '\303\251')" 100)"
    sqlite3 "$sum_db" >/dev/null <<SQL
PRAGMA journal_mode=WAL;
CREATE TABLE conversation_summaries (
    conversation_id TEXT PRIMARY KEY,
    title TEXT,
    preview TEXT,
    workspace_uris TEXT,
    status TEXT,
    not_fully_idle INTEGER,
    last_modified_time TEXT,
    last_user_input_time TEXT,
    step_count INTEGER,
    last_user_input_step_index INTEGER DEFAULT -1,
    parent_conversation_id TEXT,
    nesting_depth INTEGER,
    killed INTEGER,
    app_data_dir TEXT
);
INSERT INTO conversation_summaries VALUES
    ('aaaa1111-1111-4111-8111-111111111111', 'Approve migration', '', '["file:///Users/NAME/work/my%20app/"]', 'CASCADE_RUN_STATUS_IDLE', 0, '2026-10-14 08:58:00.000000+00:00', '2026-10-14 08:57:00+00:00', 5, 2, '', 0, 0, 'antigravity'),
    ('bbbb2222-2222-4222-8222-222222222222', 'Swarm subagent run', '', '["file://$HOME/work/swarm-proj"]', 'CASCADE_RUN_STATUS_IDLE', 1, '2026-10-14 08:59:00+00:00', '2026-10-14 08:55:00+00:00', 4, 1, '', 0, 0, ''),
    ('cccc3333-3333-4333-8333-333333333333', 'Finished chat', '', '["file://$HOME/work/idle-proj"]', 'CASCADE_RUN_STATUS_IDLE', 0, '2026-10-14 08:50:00+00:00', '0001-01-01 00:00:00+00:00', 3, 1, '', 0, 0, 'antigravity'),
    ('cccc3334-3333-4333-8333-333333333334', 'Old idle chat', '', '["file://$HOME/work/old-idle-proj"]', 'CASCADE_RUN_STATUS_IDLE', 0, '2026-10-14 07:00:00+00:00', '0001-01-01 00:00:00+00:00', 3, 1, '', 0, 0, 'antigravity'),
    ('dddd4444-4444-4444-8444-444444444444', 'Subagent child', '', '[]', 'CASCADE_RUN_STATUS_RUNNING', 0, '2026-10-14 08:59:00+00:00', '', 2, 0, 'aaaa1111-1111-4111-8111-111111111111', 1, 0, 'antigravity'),
    ('eeee5555-5555-4555-8555-555555555555', 'Killed conv', '', '[]', 'CASCADE_RUN_STATUS_RUNNING', 0, '2026-10-14 08:59:00+00:00', '', 2, 0, '', 0, 1, 'antigravity'),
    ('ffff6666-6666-4666-8666-666666666666', 'CLI conv', '', '[]', 'CASCADE_RUN_STATUS_RUNNING', 0, '2026-10-14 08:59:00+00:00', '', 2, 0, '', 0, 0, 'antigravity-cli'),
    ('../evil-path', 'Traversal', '', '[]', 'CASCADE_RUN_STATUS_RUNNING', 0, '2026-10-14 08:59:00+00:00', '', 2, 0, '', 0, 0, 'antigravity'),
    ('abab7777-7777-4777-8777-777777777777', 'Fresh ask', '', '["file://$HOME/work/tab' || char(9) || 'dir' || char(10) || 'x"]', 'CASCADE_RUN_STATUS_IDLE', 0, '2026-10-14 08:57:30+00:00', '', 1, -1, '', 0, 0, 'antigravity'),
    ('acac8888-8888-4888-8888-888888888888', '$agy_long', '', '[]', 'CASCADE_RUN_STATUS_RUNNING', 0, '2026-10-14 08:56:00+00:00', '', 1, 0, '', 0, 0, 'antigravity');
SQL
    mkdir -p "$HOME/work/swarm-proj"

    # Step DBs: aaaa1111 has status=9 at idx=3 (>= asked_step 2 -> blocked); cccc3333 has status=9 at idx=0 (< asked_step 1 -> done within review window).
    sqlite3 "$AGY_DIR/conversations/aaaa1111-1111-4111-8111-111111111111.db" >/dev/null <<SQL
PRAGMA journal_mode=WAL;
CREATE TABLE steps (idx INTEGER, status INTEGER);
INSERT INTO steps VALUES (0, 3), (2, 3), (3, 9);
SQL
    sqlite3 "$AGY_DIR/conversations/cccc3333-3333-4333-8333-333333333333.db" >/dev/null <<SQL
PRAGMA journal_mode=WAL;
CREATE TABLE steps (idx INTEGER, status INTEGER);
INSERT INTO steps VALUES (0, 9), (1, 3);
SQL
    sqlite3 "$AGY_DIR/conversations/abab7777-7777-4777-8777-777777777777.db" >/dev/null <<SQL
PRAGMA journal_mode=WAL;
CREATE TABLE steps (idx INTEGER, status INTEGER);
INSERT INTO steps VALUES (0, 9);
SQL

    # Record mtime before scan to verify snapshot never mutates live DBs.
    before_stat="$(_agents_stat_mz "$sum_db")"
    recs_agy="$(agents_collect)"
    after_stat="$(_agents_stat_mz "$sum_db")"
    [[ "$before_stat" == "$after_stat" ]] || fail "Antigravity live DB stat changed after scan"
    [[ -z "$(snaps_left)" ]] || fail "a snapshot copy outlived its scan: $(snaps_left)"

    desk_agy="$(printf '%s\n' "$recs_agy" | awk -F '\t' '$1 == "desk" && $3 == "agy"')"
    [[ "$desk_agy" == *"agy:aaaa1111-1111-4111-8111-111111111111"$'\t'"agy"$'\t'"Antigravity"$'\t'"blocked"$'\t'*$'\t'"/Users/NAME/work/my app"$'\t'"my app"$'\t'"Approve migration"$'\t'"approval"* ]] \
        || fail "Antigravity blocked/URI-decode row unexpected: $desk_agy"
    [[ "$desk_agy" == *"agy:bbbb2222-2222-4222-8222-222222222222"$'\t'"agy"$'\t'"Antigravity"$'\t'"working"$'\t'*$'\t'"Swarm subagent run"$'\t'"working"* ]] \
        || fail "Antigravity not_fully_idle working row unexpected: $desk_agy"
    [[ "$desk_agy" == *"agy:cccc3333-3333-4333-8333-333333333333"$'\t'"agy"$'\t'"Antigravity"$'\t'"done"$'\t'*$'\t'"Finished chat"$'\t'"done"* ]] \
        || fail "Antigravity recent-idle done row unexpected: $desk_agy"
    [[ "$desk_agy" != *"cccc3334"* && "$desk_agy" != *"dddd4444"* && "$desk_agy" != *"eeee5555"* && "$desk_agy" != *"ffff6666"* && "$desk_agy" != *"evil"* ]] \
        || fail "Antigravity exclusion rule leaked: $desk_agy"

    # A step index of -1 (nobody typed yet) counts from step 0, so its pending
    # approval is seen; a tab or line feed in workspace_uris stays in its field.
    [[ "$desk_agy" == *"agy:abab7777-7777-4777-8777-777777777777"$'\t'"agy"$'\t'"Antigravity"$'\t'"blocked"$'\t'*$'\t'"$HOME/work/tab dir x"$'\t'"tab dir x"$'\t'"Fresh ask"$'\t'"approval"* ]] \
        || fail "Antigravity step index -1 / control characters in workspace_uris: $desk_agy"
    [[ "$(awk -F '\t' '$1 ~ /^abab7777/ { print NF, $NF }' "$AGENTS_RUN_DIR/desk-agy.summaries")" == "8 0" ]] \
        || fail "summary row for a -1 step index: $(grep '^abab7777' "$AGENTS_RUN_DIR/desk-agy.summaries")"
    [[ "$(printf '%s\n' "$desk_agy" | awk -F '\t' 'NF != 11')" == "" ]] || fail "an Antigravity desk row without 11 fields: $desk_agy"
    # A long non-ASCII title is cut at a character.
    ti="$(printf '%s\n' "$desk_agy" | awk -F '\t' '$2 == "agy:acac8888-8888-4888-8888-888888888888" { print $10 }')"
    [[ "$ti" == "$(rep "$(printf '\303\251')" 58)..." ]] || fail "long non-ASCII Antigravity title (${#ti} bytes): $ti"
    [[ -z "$HAVE_ICONV" ]] || utf8_ok "$ti" || fail "Antigravity title is not valid UTF-8"

    # Mid-copy change guard: _agents_sqlite_snap returns 2 if before != after,
    # and the copy it had made by then is gone.
    (
        _agents_db_stamp() {
            if [[ ! -f "$tmp/snap_toggle" ]]; then : > "$tmp/snap_toggle"; echo "100:1000:0:0"
            else snaps_left > "$tmp/snap_seen"; echo "100:1001:0:0"; fi
        }
        rc=0; _agents_sqlite_snap "$sum_db" 67108864 "SELECT 1;" >/dev/null || rc=$?
        [[ $rc -eq 2 ]] || fail "mid-copy change did not return 2: $rc"
    ) || fail "mid-copy guard failed"
    [[ -s "$tmp/snap_seen" ]] || fail "mid-copy guard: no snapshot copy was there to remove"
    [[ -z "$(snaps_left)" ]] || fail "a snapshot copy outlived a mid-copy change: $(snaps_left)"

    # A scan ended by a signal while it reads the copy removes it too, and the
    # caller's own traps are as they were.
    : > "$tmp/snap_seen"
    (
        trap 'echo outer' USR1
        _agents_timeout() { snaps_left > "$tmp/snap_seen"; sh -c 'kill -TERM "$PPID"'; return 0; }
        rc=0; _agents_sqlite_snap "$sum_db" 67108864 "SELECT 1;" >/dev/null || rc=$?
        [[ $rc -ne 0 ]] || fail "a snapshot query ended by SIGTERM returned 0"
        [[ "$(trap -p USR1)" == *"echo outer"* && -z "$(trap -p EXIT)$(trap -p TERM)" ]] || fail "_agents_sqlite_snap changed its caller's traps: $(trap -p)"
    ) || fail "snapshot cleanup on a signal failed"
    [[ -s "$tmp/snap_seen" ]] || fail "signal cleanup: no snapshot copy was there to remove"
    [[ -z "$(snaps_left)" ]] || fail "a snapshot copy outlived a SIGTERM: $(snaps_left)"

    # What a kill -9 left behind is swept by the next scan once it is stale (5
    # minutes); a fresh one may be another scan's, and stays.
    mkdir -p "$AGENTS_RUN_DIR/sqlsnap.stale1" "$AGENTS_RUN_DIR/sqlsnap.fresh1"
    : > "$AGENTS_RUN_DIR/sqlsnap.stale1/db.sqlite"
    set_mtime_ago "$AGENTS_RUN_DIR/sqlsnap.stale1" 600
    set_mtime_ago "$AGENTS_RUN_DIR/sqlsnap.fresh1" 20
    agents_collect >/dev/null
    [[ "$(snaps_left)" == "$AGENTS_RUN_DIR/sqlsnap.fresh1" ]] || fail "stale snapshot sweep: $(snaps_left)"
    rmdir "$AGENTS_RUN_DIR/sqlsnap.fresh1"

    pass "Antigravity Desktop: WAL snapshot, blocked/working/idle, URI decode, exclusions, mid-copy guard"
    pass "Antigravity Desktop: step index -1, control characters in workspace_uris, a long non-ASCII title"
    pass "Antigravity Desktop: no snapshot copy outlives its query (success, mid-copy change, SIGTERM); a stale one is swept"
else
    echo "SKIP: sqlite3 not available; Antigravity WAL tests skipped"
fi

# --- 4. AGENTS_DESKTOP=0 disables desktop rows -------------------------------
recs_off="$(AGENTS_DESKTOP=0 agents_collect)"
[[ "$recs_off" != *$'\ndesk\t'* ]] || fail "AGENTS_DESKTOP=0 still emitted desk rows"
[[ "$recs_off" == *$'\nprobe\tlisten\tok' ]] || fail "AGENTS_DESKTOP=0: probe listen not the last line"
(
    _agents_desktop_rows() { : > "$tmp/desk_called"; }
    AGENTS_DESKTOP=0 agents_collect >/dev/null
    [[ ! -e "$tmp/desk_called" ]] || fail "AGENTS_DESKTOP=0 still ran the desktop scan"
) || exit 1
pass "AGENTS_DESKTOP=0 suppresses all desktop rows"

# --- 5. End-to-end views: agents, agents ls, agents json, SwiftBar -----------
triage_out="$(agents_main triage)"
[[ "$triage_out" == *"TO REVIEW"* && "$triage_out" == *"RUNNING"* ]] || fail "triage missing groups: $triage_out"
[[ "$triage_out" == *"Codex"* && "$triage_out" != *"agents show codex:"* ]] || fail "triage desktop formatting wrong: $triage_out"
[[ "$triage_out" != *"0 parked"* && "$triage_out" != *"1 parked"* ]] || fail "desktop rows leaked into parked: $triage_out"

ls_out="$(agents_main ls)"
[[ "$ls_out" == *"desktop"* && "$ls_out" == *"Codex"* ]] || fail "agents ls missing desktop rows: $ls_out"

json_out="$(agents_main json)"
if command -v jq >/dev/null 2>&1; then
    printf '%s' "$json_out" | jq -e '.schema_version == 1 and (.desktop | length) >= 4 and (.desktop[0].observe_only == true) and (.desktop[] | select(.id == "codex:33333333-3333-4333-8333-333333333333") | .triage.state == "review")' >/dev/null \
        || fail "agents json desktop validation failed: $json_out"
    if command -v sqlite3 >/dev/null 2>&1; then
        printf '%s' "$json_out" | jq -e 'any(.desktop[]; .kind == "agy" and .status == "blocked" and .triage.state == "need") and any(.desktop[]; .id == "agy:cccc3333-3333-4333-8333-333333333333" and .status == "done" and .triage.state == "review")' >/dev/null \
            || fail "agents json missing Antigravity blocked/recent-done item: $json_out"
    fi
else
    [[ "$json_out" == *'"desktop":[{'*'"observe_only":true'* ]] || fail "agents json missing desktop array"
fi

if [[ -n "$HAVE_ICONV" ]]; then
    utf8_ok "$json_out" || fail "agents json is not valid UTF-8"
fi

# SwiftBar menu output over real `agents tsv` + synthetic parked desktop guard.
agents_tsv > "$tmp/tsv.out" || fail "agents_tsv failed"
printf 'desk\tcodex:99999999-9999-4999-8999-999999999999\tcodex\tCodex\tidle\t%s\t%s\t%s/work/app-park\tapp-park\tShould stay hidden\tidle\n' "$NOW" "$NOW" "$HOME" >> "$tmp/tsv.out"
shim="$tmp/agents-shim"
cat > "$shim" <<EOF
#!/bin/bash
if [[ "\${1:-}" == tsv ]]; then cat "$tmp/tsv.out"; exit 0; fi
exit 0
EOF
chmod +x "$shim"
menu_out="$(AGENTS_BIN="$shim" bash "$REPO_DIR/configs/swiftbar/agents.10s.sh")"
[[ "$menu_out" == *"To review"* && "$menu_out" == *"Running"* ]] || fail "SwiftBar missing desktop sections: $menu_out"
[[ "$menu_out" == *"app-done · Refactor billing"* ]] || fail "SwiftBar missing project · title formatting: $menu_out"
[[ "$menu_out" == *"Open Codex"* && "$menu_out" == *"param3=--app param4=Codex"* ]] || fail "SwiftBar missing Open Codex jump item"
[[ "$menu_out" == *"Copy path |"* && "$menu_out" == *"param1=copy-path param2=codex:33333333-3333-4333-8333-333333333333"* ]] || fail "SwiftBar missing desktop Copy path action: $menu_out"
[[ "$menu_out" == *"Open in Finder |"* && "$menu_out" == *"param1=reveal param2=codex:33333333-3333-4333-8333-333333333333"* ]] || fail "SwiftBar missing desktop Open in Finder action: $menu_out"
! grep -qE "param[0-9]+=.*work/" <<<"$menu_out" || fail "SwiftBar leaked path into param attribute"
[[ "$menu_out" != *"Parked ("* && "$menu_out" != *"Should stay hidden"* ]] || fail "SwiftBar rendered parked desktop row: $menu_out"
[[ "$menu_out" == *"Watch-only: desktop conversation"* ]] || fail "SwiftBar missing Watch-only line"
! grep -qE 'Kill .*codex:|Kill .*agy:' <<<"$menu_out" || fail "SwiftBar emitted Kill for desktop row"
if command -v sqlite3 >/dev/null 2>&1; then
    [[ "$menu_out" == *"Needs you"* && "$menu_out" == *"Open Antigravity"* && "$menu_out" == *"param3=--app param4=Antigravity"* ]] \
        || fail "SwiftBar missing Antigravity blocked/open item"
fi
[[ "$menu_out" == *"app-utf8"* ]] || fail "SwiftBar missing the long non-ASCII Codex title's row"
[[ -z "$HAVE_ICONV" ]] || utf8_ok "$menu_out" || fail "SwiftBar menu is not valid UTF-8"

pass "triage, agents ls, agents json, and SwiftBar render desktop conversations cleanly"

# --- 6. agents cwd and agents jump --app validation -------------------------
[[ "$(agents_main cwd codex:33333333-3333-4333-8333-333333333333)" == "$HOME/work/app-done" ]] \
    || fail "agents cwd codex:<id> failed"
if command -v sqlite3 >/dev/null 2>&1; then
    [[ "$(agents_main cwd agy:bbbb2222-2222-4222-8222-222222222222)" == "$HOME/work/swarm-proj" ]] \
        || fail "agents cwd agy:<id> failed"
fi
rc=0; agents_main cwd "codex:bad/../id" 2>/dev/null || rc=$?
[[ $rc -ne 0 ]] || fail "agents cwd accepted invalid desktop id"

rc=0; agents_main jump --app BadApp 2>/dev/null || rc=$?
[[ $rc -eq 2 ]] || fail "agents jump --app BadApp did not exit 2: $rc"
rc=0; agents_main jump --app 2>/dev/null || rc=$?
[[ $rc -eq 2 ]] || fail "agents jump --app with missing arg did not exit 2: $rc"

(
    _agents_app_front() { echo "FRONT:$1"; return 0; }
    out="$(agents_main jump --app Antigravity)"
    [[ "$out" == *$'FRONT:Antigravity'* ]] || fail "jump --app Antigravity failed: $out"
    out="$(agents_main jump --notify --app Codex)"
    [[ "$out" == *$'FRONT:Codex'* ]] || fail "jump --app Codex failed: $out"
) || fail "agents jump --app dispatch failed"
pass "agents jump --app validates allowlist and brings desktop app forward"

echo ""
echo "All desktop monitoring tests passed."
