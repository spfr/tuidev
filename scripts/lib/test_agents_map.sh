#!/bin/bash
# Unit tests for lib/agents/map.sh (`_agents_map_files` transcript extraction,
# grep pre-filtering, per-transcript caching, invalidation, pruning,
# unwritable/symlinked-run-dir fallback, and `_agents_map_ports` non-preview
# listener filtering).
# Run: bash scripts/lib/test_agents_map.sh  -> exit 0 on pass.

# Tests override helpers and env vars inside subshells on purpose.
# shellcheck disable=SC2030,SC2031,SC2034,SC2329
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"

command -v jq >/dev/null 2>&1 || { echo "SKIP: jq not installed"; exit 0; }

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test-map.XXXXXX")"
trap 'chmod -R u+w "$tmp" 2>/dev/null || true; rm -rf "$tmp"' EXIT

for v in XDG_CONFIG_HOME XDG_STATE_HOME TUIDEV_STATE_DIR AGENTS_HISTORY AGENTS_LINK; do unset "$v"; done
export HOME="$tmp/home" NO_COLOR=1 TZ=UTC AGENTS_CONF="$tmp/none.conf"
export AGENTS_DATA_DIR="$tmp/data" AGENTS_RUN_DIR="$tmp/run"
export AGENTS_TESTING=1 AGENTS_NO_HERDR=1
mkdir -p "$HOME" "$tmp/work" "$tmp/wrap"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }
T=$'\t'

# Counting wrapper around real jq so we can prove cache hits and empty-grep
# transcripts never invoke jq.
REAL_JQ="$(command -v jq)"
export REAL_JQ JQ_LOG="$tmp/jq.calls"
cat > "$tmp/wrap/jq" <<'EOF'
#!/bin/sh
printf '1\n' >> "$JQ_LOG"
exec "$REAL_JQ" "$@"
EOF
chmod +x "$tmp/wrap/jq"
export PATH="$tmp/wrap:$PATH"

jq_count() {
    if [[ -f "$JQ_LOG" ]]; then wc -l < "$JQ_LOG" | tr -d ' '; else echo 0; fi
}
jq_reset() { rm -f "$JQ_LOG"; }
mode_of() {
    if [[ "${OSTYPE:-}" == darwin* ]]; then /usr/bin/stat -f '%Lp' "$1"; else stat -c '%a' "$1"; fi
}

# Emit a minimal `agent` record for _agents_map_files.
agent_rec() {
    local pid="$1" kind="${2:-claude}" name="${3-app}"
    printf 'agent\t%s\t%s\t3600\t1.0\t-\t1024\t-\tMon_1\t-\t-\tworking\t-\t%s\t%s\t-\n' "$pid" "$kind" "$kind" "$name"
}

write_line() {
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"%s"}}]}}\n' "$1"
}
edit_line() {
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"%s"}}]}}\n' "$1"
}
nb_line() {
    printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"NotebookEdit","input":{"notebook_path":"%s"}}]}}\n' "$1"
}

# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"

# --- 1. Extraction: Write/Edit/NotebookEdit, newest-first, dedup, filters, 5-file cap ---
mkdir -p "$tmp/work/with space"
for name in f1.md f2.txt f3.json f4.html f5.png f6.svg f7.pdf skip.sh skip.ipynb old.md "with space/note.md"; do
    printf 'x\n' > "$tmp/work/$name"
done
touch -t 202001010000 "$tmp/work/old.md"

tx1="$tmp/tx1.jsonl"
{
    echo '{"type":"user","message":{"content":"please Write and Edit /tmp/fake.md"}}'
    echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"'"$tmp/work/f1.md"'"}}]}}'
    write_line "$tmp/work/f1.md"
    write_line "$tmp/work/skip.sh"
    nb_line "$tmp/work/skip.ipynb"
    write_line "relative/path.md"
    write_line "$tmp/work/old.md"
    edit_line "$tmp/work/f2.txt"
    nb_line "$tmp/work/f3.json"
    write_line "$tmp/work/f4.html"
    edit_line "$tmp/work/f5.png"
    write_line "$tmp/work/with space/note.md"
    # Re-edit f1.md so it jumps to the top and is deduplicated.
    edit_line "$tmp/work/f1.md"
    # Mention a non-existent file too.
    write_line "$tmp/work/missing.md"
} > "$tx1"

_agents_session_of() {
    case "$1" in
        101) printf 'session\ts1\ntranscript\t%s\n' "$tx1" ;;
    esac
}

jq_reset
out="$( { agent_rec 101 claude myapp; agent_rec 102 codex other; } | _agents_map_files )"
expected="file${T}$tmp/work/f1.md${T}myapp
file${T}$tmp/work/with space/note.md${T}myapp
file${T}$tmp/work/f5.png${T}myapp
file${T}$tmp/work/f4.html${T}myapp
file${T}$tmp/work/f3.json${T}myapp"
[[ "$out" == "$expected" ]] || fail "extraction mismatch:
got:
$out
want:
$expected"
[[ "$(jq_count)" -eq 1 ]] || fail "cold extraction should invoke jq once, got $(jq_count)"

# Cache directory and file permissions must be private (0700 / 0600).
[[ "$(mode_of "$AGENTS_RUN_DIR/map-files")" == 700 ]] || fail "map-files dir mode: $(mode_of "$AGENTS_RUN_DIR/map-files")"
for cf in "$AGENTS_RUN_DIR/map-files"/*.cache; do
    [[ -f "$cf" ]] || fail "expected cache file not created"
    [[ "$(mode_of "$cf")" == 600 ]] || fail "cache file mode for $cf: $(mode_of "$cf")"
done

# Empty session name falls back to "-".
out_dash="$(agent_rec 101 claude "" | _agents_map_files)"
[[ "$out_dash" == "file${T}$tmp/work/f1.md${T}-"* ]] || fail "empty session fallback: $out_dash"
[[ "$(jq_count)" -eq 1 ]] || fail "second call with empty session should hit cache without jq, got $(jq_count)"
pass "extraction: Write/Edit/NotebookEdit, newest-first dedup, spaces, ext/age/path filters, 5-file cap"

# --- 2. Cache hit skips jq; deleted & aged files filtered + backfilled on warm hit ---
out2="$(agent_rec 101 claude myapp | _agents_map_files)"
[[ "$out2" == "$expected" ]] || fail "warm cache hit changed output: $out2"
[[ "$(jq_count)" -eq 1 ]] || fail "warm cache hit re-invoked jq: $(jq_count)"

# Delete f1.md and age f5.png WITHOUT modifying tx1 -> f2.txt should backfill!
rm -f "$tmp/work/f1.md"
touch -t 202001010000 "$tmp/work/f5.png"
out3="$(agent_rec 101 claude myapp | _agents_map_files)"
expected3="file${T}$tmp/work/with space/note.md${T}myapp
file${T}$tmp/work/f4.html${T}myapp
file${T}$tmp/work/f3.json${T}myapp
file${T}$tmp/work/f2.txt${T}myapp"
[[ "$out3" == "$expected3" ]] || fail "warm hit delete/age backfill mismatch:
got:
$out3
want:
$expected3"
[[ "$(jq_count)" -eq 1 ]] || fail "warm hit after file deletion re-invoked jq: $(jq_count)"
pass "warm cache hit skips jq and still filters deleted/aged files with backfill"

# --- 3. Cache invalidation when transcript grows or mtime changes ---
write_line "$tmp/work/f6.svg" >> "$tx1"
out4="$(agent_rec 101 claude myapp | _agents_map_files)"
expected4="file${T}$tmp/work/f6.svg${T}myapp
file${T}$tmp/work/with space/note.md${T}myapp
file${T}$tmp/work/f4.html${T}myapp
file${T}$tmp/work/f3.json${T}myapp
file${T}$tmp/work/f2.txt${T}myapp"
[[ "$out4" == "$expected4" ]] || fail "post-growth invalidation mismatch:
got:
$out4
want:
$expected4"
[[ "$(jq_count)" -eq 2 ]] || fail "post-growth invalidation should invoke jq once more (2), got $(jq_count)"

# Same size, different mtime -> also invalidates.
touch -t 202601010101 "$tx1"
out5="$(agent_rec 101 claude myapp | _agents_map_files)"
[[ "$out5" == "$expected4" ]] || fail "post-mtime invalidation mismatch: $out5"
[[ "$(jq_count)" -eq 3 ]] || fail "post-mtime invalidation should invoke jq once more (3), got $(jq_count)"

# Immediate follow-up hits the new stamp without invoking jq.
out6="$(agent_rec 101 claude myapp | _agents_map_files)"
[[ "$out6" == "$expected4" ]] || fail "post-invalidation warm hit mismatch: $out6"
[[ "$(jq_count)" -eq 3 ]] || fail "post-invalidation warm hit invoked jq: $(jq_count)"
pass "cache invalidates on transcript growth and mtime change, then re-warms"

# --- 4. Pre-filter skips jq completely when transcript has no Write/Edit/NotebookEdit ---
tx_noise="$tmp/tx_noise.jsonl"
{
    echo '{"type":"user","message":{"content":"run tests"}}'
    echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"make test"}}]}}'
    echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"'"$tmp/work/f2.txt"'"}}]}}'
} > "$tx_noise"
_agents_session_of() { printf 'session\tsn\ntranscript\t%s\n' "$tx_noise"; }
jq_reset
out_noise="$(agent_rec 103 claude quiet | _agents_map_files)"
[[ -z "$out_noise" ]] || fail "noise-only transcript emitted: $out_noise"
[[ "$(jq_count)" -eq 0 ]] || fail "noise-only transcript invoked jq: $(jq_count)"
# Second call hits empty cache cleanly.
out_noise2="$(agent_rec 103 claude quiet | _agents_map_files)"
[[ -z "$out_noise2" && "$(jq_count)" -eq 0 ]] || fail "noise-only cached call failed"
pass "grep pre-filter skips jq on transcripts with no Write/Edit/NotebookEdit calls"

# --- 5. Truncated tail (> _AGENTS_MAP_FILES_TAIL): sed 1d runs before grep ---
(
    _AGENTS_MAP_FILES_TAIL=512
    tx_big="$tmp/tx_big.jsonl"
    printf 'x\n' > "$tmp/work/early.md"
    printf 'x\n' > "$tmp/work/boundary.md"
    printf 'x\n' > "$tmp/work/first_after.md"
    printf 'x\n' > "$tmp/work/latest.md"
    pad="$(printf '%0*d' 400 0)"
    {
        write_line "$tmp/work/early.md"
        printf '{"type":"user","pad":"%s"}\n' "$pad"
        # This line straddles the 512-byte tail boundary and contains "Write";
        # sed 1d drops it before grep, while first_after.md right after it MUST survive!
        printf '{"type":"assistant","pad":"%s","message":{"content":[{"type":"tool_use","name":"Write","input":{"file_path":"%s"}}]}}\n' "$pad" "$tmp/work/boundary.md"
        write_line "$tmp/work/first_after.md"
        write_line "$tmp/work/latest.md"
    } > "$tx_big"
    _agents_session_of() { printf 'session\tsb\ntranscript\t%s\n' "$tx_big"; }
    out_big="$(agent_rec 104 claude big | _agents_map_files)"
    want_big="file${T}$tmp/work/latest.md${T}big
file${T}$tmp/work/first_after.md${T}big"
    [[ "$out_big" == "$want_big" ]] || fail "tail truncation mismatch:
got:
$out_big
want:
$want_big"
)
pass "oversized transcript drops partial first line before grep and preserves first complete match"

# --- 6. Unwritable AGENTS_RUN_DIR falls back cleanly to uncached ---
(
    ro="$tmp/ro_run"
    mkdir -p "$ro"
    chmod 500 "$ro"
    export AGENTS_RUN_DIR="$ro"
    _agents_session_of() { printf 'session\ts1\ntranscript\t%s\n' "$tx1"; }
    jq_reset
    err_file="$tmp/ro.err"
    out_ro="$(agent_rec 101 claude myapp | _agents_map_files 2>"$err_file")"
    [[ "$out_ro" == "$expected4" ]] || fail "unwritable fallback output mismatch: $out_ro"
    [[ ! -s "$err_file" ]] || fail "unwritable fallback printed stderr: $(cat "$err_file")"
    [[ "$(jq_count)" -eq 1 ]] || fail "unwritable fallback should run uncached (jq=1), got $(jq_count)"
    chmod 700 "$ro"
)
(
    sym_run="$tmp/sym_run"
    sym_tgt="$tmp/sym_tgt"
    mkdir -p "$sym_run" "$sym_tgt"
    ln -s "$sym_tgt" "$sym_run/map-files"
    export AGENTS_RUN_DIR="$sym_run"
    _agents_session_of() { printf 'session\ts1\ntranscript\t%s\n' "$tx1"; }
    jq_reset
    err_file="$tmp/sym.err"
    out_sym="$(agent_rec 101 claude myapp | _agents_map_files 2>"$err_file")"
    [[ "$out_sym" == "$expected4" ]] || fail "symlinked cache dir fallback mismatch: $out_sym"
    [[ ! -s "$err_file" ]] || fail "symlinked cache dir fallback printed stderr: $(cat "$err_file")"
    [[ -z "$(ls -A "$sym_tgt")" ]] || fail "symlinked cache dir wrote into target: $(ls -A "$sym_tgt")"
    [[ "$(jq_count)" -eq 1 ]] || fail "symlinked cache dir should run uncached (jq=1), got $(jq_count)"
)
pass "unwritable or symlinked AGENTS_RUN_DIR falls back cleanly to uncached with no errors"

# --- 7. Cache pruning drops stale entries, orphan temps, and bounds entry count ---
(
    prune_run="$tmp/prune_run"
    export AGENTS_RUN_DIR="$prune_run"
    _AGENTS_MAP_FILES_CACHE_MAX=3
    mkdir -p "$prune_run/map-files"
    # Seed a stale cache file (>1 day) and an orphan temp (>10 min).
    printf '#v1\t1\t1\t/stale\n' > "$prune_run/map-files/1_1.cache"
    printf 'orphan\n' > "$prune_run/map-files/.tmp.99999.1"
    touch -t 202001010000 "$prune_run/map-files/1_1.cache" "$prune_run/map-files/.tmp.99999.1"

    # Populate 5 distinct cache files via _agents_map_files (staggered recent mtimes).
    now_s="$(date +%s)"
    for i in 1 2 3 4 5; do
        tfile="$tmp/p_tx_$i.jsonl"
        write_line "$tmp/work/f2.txt" > "$tfile"
        _agents_session_of() { printf 'session\tsp%s\ntranscript\t%s\n' "$i" "$tfile"; }
        agent_rec "20$i" claude "p$i" | _agents_map_files >/dev/null
        # Backdate earlier cache files by a few minutes so LRU eviction order is deterministic.
        if [[ $i -lt 5 ]]; then
            read -r crc clen _ < <(printf '%s' "$tfile" | cksum)
            ts_e=$((now_s - (6 - i) * 60))
            ts_f="$(date -r "$ts_e" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$ts_e" +%Y%m%d%H%M.%S)"
            touch -t "$ts_f" "$prune_run/map-files/${crc}_${clen}.cache"
        fi
    done

    [[ ! -e "$prune_run/map-files/1_1.cache" ]] || fail "stale cache file was not pruned"
    [[ ! -e "$prune_run/map-files/.tmp.99999.1" ]] || fail "orphan temp file was not pruned"
    count=0
    for f in "$prune_run/map-files"/*.cache; do
        [[ ! -f "$f" ]] || count=$((count + 1))
    done
    [[ $count -eq 3 ]] || fail "cache count should be bounded to 3: got $count"
    # The two oldest entries (1, 2) must be evicted and the three newest (3, 4, 5) kept.
    for i in 1 2; do
        read -r crc clen _ < <(printf '%s' "$tmp/p_tx_$i.jsonl" | cksum)
        [[ ! -e "$prune_run/map-files/${crc}_${clen}.cache" ]] || fail "older cache entry $i was not evicted"
    done
    for i in 3 4 5; do
        read -r crc clen _ < <(printf '%s' "$tmp/p_tx_$i.jsonl" | cksum)
        [[ -f "$prune_run/map-files/${crc}_${clen}.cache" ]] || fail "newer cache entry $i was evicted"
    done
)
pass "cache pruning removes stale/orphan files and bounds directory to max entries"

# --- 8. Without jq, returns 0 with no output ---
(
    nojq="$tmp/nojq"
    mkdir -p "$nojq"
    for b in awk sed tail grep find stat cksum rm mv mkdir chmod touch tr wc cat; do
        p="$(command -v "$b" 2>/dev/null || true)"
        [[ -z "$p" ]] || ln -sf "$p" "$nojq/$b"
    done
    PATH="$nojq"
    _agents_session_of() { printf 'session\ts1\ntranscript\t%s\n' "$tx1"; }
    out_nojq="$(agent_rec 101 claude myapp | _agents_map_files)"
    [[ -z "$out_nojq" ]] || fail "without jq emitted output: $out_nojq"
)
pass "without jq, _agents_map_files returns empty cleanly"

# --- 9. _agents_map_ports: exclude nested agents, LSPs, lint/build/test/MCP/headless; keep real dev servers ---
(
    prec() { printf '%s %s 501 me 0.0 1000 0:00.01 00:05 Mon Oct 12 08:00:00 2026 %s\n' "$1" "$2" "$3"; }
    agents_snapshot() {
        # Top-level Claude session + nested agy (listening on two ephemeral ports) + its language server
        prec 900 1 "claude"
        prec 6001 900 "agy --session-id abc"
        prec 6002 6001 "/Users/NAME/.antigravity/bin/language_server_macos_arm --port 64263"
        # Nested agent inside a test binary: agent's own port excluded, its child vite KEPT
        prec 6010 900 "/var/folders/xx/T/go-build381/b901/api.test -test.v"
        prec 6011 6010 "claude -p check"
        prec 6012 6011 "node $HOME/e2e/node_modules/.bin/vite"
        # Standalone agent daemon (codex app-server)
        prec 6015 1 "/usr/local/bin/codex app-server --listen 127.0.0.1:64270"
        # Language servers & lint/format/build daemons (often reparented to pid 1)
        prec 6020 1 "/usr/local/bin/gopls serve"
        prec 6021 1 "node $HOME/app/node_modules/typescript/lib/tsserver.js --useInferredProjectPerProjectRoot"
        prec 6022 1 "$HOME/.cargo/bin/rust-analyzer"
        prec 6023 1 "node $HOME/app/node_modules/pyright/dist/pyright-langserver.js --stdio"
        prec 6024 1 "eslint_d"
        prec 6025 1 "node $HOME/app/node_modules/eslint_d/lib/server.js"
        prec 6026 1 "prettierd"
        prec 6027 1 "/opt/homebrew/bin/biome __run_server"
        prec 6028 1 "$HOME/.local/bin/ruff server"
        prec 6029 1 "ruby $HOME/app/bin/rubocop --server"
        prec 6030 1 "watchman --foreground"
        prec 6031 1 "node $HOME/app/node_modules/.bin/turbo daemon"
        # Test runners and servers they spawn
        prec 6040 900 "node $HOME/web/node_modules/.bin/vitest"
        prec 6041 6040 "node $HOME/web/test-stub-server.js"
        prec 6042 900 "node $HOME/web/node_modules/.bin/jest --watch"
        prec 6043 6042 "node $HOME/web/jest-fixture-server.js"
        prec 6044 900 "python3 -m pytest tests/"
        prec 6045 6044 "python3 $HOME/api/test_fixture_srv.py"
        prec 6046 900 "node $HOME/web/node_modules/.bin/playwright test"
        prec 6047 6046 "node $HOME/web/e2e-temp-server.js"
        prec 6048 900 "bun test"
        prec 6049 6048 "bun $HOME/web/test-helper.ts"
        prec 6050 900 "npm test"
        prec 6051 6050 "node $HOME/web/npm-test-stub.js"
        # MCP servers (act mcp tree + standalone) and headless browser
        prec 6060 900 "node $HOME/tools/custom-bridge.js"
        prec 6061 6060 "node $HOME/tools/custom-bridge-child.js"
        prec 6062 1 "node $HOME/app/node_modules/@playwright/mcp/cli.js --port 8931"
        prec 6063 1 "node $HOME/app/node_modules/chrome-devtools-mcp/build/index.js"
        prec 6064 900 "$HOME/.cache/ms-playwright/chromium/chrome-headless-shell --remote-debugging-port=9222"
        # Real dev servers that MUST be kept (including tricky project/arg names)
        prec 6101 900 "node $HOME/code/mcp/server.js"
        prec 6102 900 "node $HOME/code/lint-dashboard/server.js"
        prec 6103 900 "node $HOME/code/test-app/node_modules/.bin/vite --host app.test"
        prec 6104 900 "node $HOME/code/web/node_modules/.bin/playwright show-report --port 9323"
        prec 6105 900 "go run ./cmd/server"
        prec 6106 6105 "/var/folders/xx/T/go-build382/b001/exe/server"
        prec 6107 900 "python3 -m http.server 8000"
        prec 6108 900 "/bin/zsh -c npm test && node $HOME/code/web/node_modules/.bin/vite"
        prec 6109 6108 "node $HOME/code/web/node_modules/.bin/vite"
    }
    _agents_ports_local() {
        local p port=40000
        for p in 6001 6002 6011 6012 6015 \
                 6020 6021 6022 6023 6024 6025 6026 6027 6028 6029 6030 6031 \
                 6040 6041 6043 6045 6047 6049 6051 \
                 6060 6061 6062 6063 6064 \
                 6101 6102 6103 6104 6106 6107 6109; do
            port=$((port + 1))
            printf '%s\t%s\tcmd%s\t%s/proj\n' "$port" "$p" "$p" "$HOME"
        done
    }
    ps() {
        local p
        for p in 6001 6002 6011 6012 6015 \
                 6020 6021 6022 6023 6024 6025 6026 6027 6028 6029 6030 6031 \
                 6040 6041 6043 6045 6047 6049 6051 \
                 6060 6061 6062 6063 6064 \
                 6101 6102 6103 6104 6106 6107 6109; do
            printf '%6s /usr/local/bin/tool\n' "$p"
        done
    }
    records() {
        printf 'agent\t900\tclaude\t3600\t1.0\t-\t1024\t-\tMon_1\t-\t-\tworking\t-\tclaude\tapp\t-\n'
        printf 'act\t6001\tsession\t1200\t0.2\t-\t358000\t1\tMon_1\t40001\t900\tdirect\t-\tagy --session-id abc\n'
        printf 'act\t6060\tmcp\t1200\t0.1\t-\t50000\t1\tMon_1\t-\t900\tcustom\t-\tnode %s/tools/custom-bridge.js\n' "$HOME"
    }
    got="$(records | _agents_map_ports | awk -F '\t' '{ printf "%s ", $3 }')"
    want="6012 6101 6102 6103 6104 6106 6107 6109 "
    [[ "$got" == "$want" ]] || fail "_agents_map_ports mismatch:
got:  $got
want: $want"

    # Even without agents_snapshot (unreadable ps), act session (agy) & act mcp are excluded directly from records.
    agents_snapshot() { :; }
    got_nosnap="$(records | _agents_map_ports | awk -F '\t' '{ printf "%s ", $3 }')"
    [[ " $got_nosnap " != *" 6001 "* && " $got_nosnap " != *" 6060 "* && " $got_nosnap " == *" 6012 "* ]] \
        || fail "_agents_map_ports without snapshot leaked act session/mcp: $got_nosnap"
)
pass "_agents_map_ports excludes nested agents (agy), LSPs, lint/build/test/MCP/headless and keeps real dev servers"

echo "All agents map tests passed."
