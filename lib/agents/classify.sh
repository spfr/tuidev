# shellcheck shell=bash
# lib/agents/classify.sh — what each process is.
#
# Owns: agents_classify (one awk pass over a snapshot: agent trees, stale
#   helpers, dev-server candidates, hogs, what each session runs, jobs) and
#   agents_enrich (cwds, Herdr status, projects, flags), the rule for a
#   session's project name, and which processes are test runs or other
#   non-preview listeners.
# Uses: config.sh (the patterns), util.sh (_agents_awk, _agents_now), mcp.sh
#   (_agents_mcp_needles: which MCP server is which); awk/classify.awk,
#   awk/enrich.awk and the lib_*.awk they need.
# Public: agents_classify, agents_enrich, agents_project, _agents_test_pids,
#   _agents_non_preview_pids.

# agents_classify LISTENERS KEEP_PIDS [PANES] < SNAPSHOT
# LISTENERS: "pid port" lines. KEEP_PIDS: pids never flagged (our own
# keep-awake holder). Prints tab-separated records, 14 columns:
#   type pid kind age_s cpu avg rss_kib kids start ports user herdr cwd args
# type is agent | stale | cand (a dev-server candidate agents_enrich confirms
# by cwd) | hog (CPU, or an RSS past AGENTS_MEM_WARN GB: listed first in an
# agent tree, last outside every one). A hog's herdr column says where it
# runs and why it is listed: the pid of the session (the tree's root) it runs
# under; outside every agent tree, cpu (a CPU hog) or mem (there only for
# the memory it holds: an app, a browser, a system service, which nothing
# flags, tints or counts). Unknown fields are "-". Plus "watch PID PATH read|exists"
# records: the file a polling loop waits on, and whether its condition reads
# it or only tests that it exists (agents_collect checks its age,
# agents_enrich drops them), "where PID tmux|herdr|ssh|app|- PLACE" records
# for each session (awk/lib_where.awk; PANES: tmux's "pane_pid<TAB>
# session:window.pane" lines, where.sh), "job" records (awk/lib_jobs.awk) and,
# last, "hot PID START SINCE TS CPUTIME CONFIRMED" streaks when AGENTS_HOG_CLOCK and
# AGENTS_HOG_HOT (the previous run's) are set: only agents_collect keeps them.
# With AGENTS_LISTEN_PLAN set, one more line at the very end, the listener
# plan agents_collect keeps and removes: "lplan RELISTEN SKIP", RELISTEN the
# pids of AGENTS_LISTEN_SKIP (those LISTENERS left out) whose ports may show
# now (comma-separated), SKIP every pid whose ports no record can show
# (space-separated); "-" for none.
agents_classify() {
    local mcp pats
    _agents_mcp_needles mcp     # which configured MCP server each process is
    pats="$(printf '%s\n' "${AGENTS_ORPHAN_PATTERNS[@]}")"   # one pattern per line
    AGENTS_MCP="$mcp" AGENTS_PANES="${3:-}" AGENTS_LISTEN="$1" AGENTS_KEEP="$2" AGENTS_PATTERNS="$pats" \
    AGENTS_UID="$AGENTS_UID" AGENTS_SELF="$AGENTS_SELF" AGENTS_NAMES="$AGENTS_NAMES" \
    AGENTS_DAEMON="$AGENTS_DAEMON_PATTERN" AGENTS_SYSTEM="$AGENTS_SYSTEM_PATTERN" \
    AGENTS_HOG_PCT="$AGENTS_HOG_PCT" AGENTS_HOG_MIN="$AGENTS_HOG_MIN" \
    AGENTS_HOG_NOW="$AGENTS_HOG_NOW" AGENTS_HOG_SUSTAIN="$AGENTS_HOG_SUSTAIN" \
    AGENTS_HOG_TOP="$AGENTS_HOG_TOP" AGENTS_BAR_TOP="$AGENTS_BAR_TOP" \
    AGENTS_MEM_WARN_KIB=$((AGENTS_MEM_WARN * 1048576)) \
    _agents_awk "lib_proc lib_activity lib_jobs lib_where classify"
}

# _agents_test_pids "PID…" < SNAPSHOT — of those processes, the ones that
# belong to a test run, one a line: a test binary or runner, or what one
# started (awk/lib_proc.awk's test_run and in_test_run, the one rule). What
# such a process listens on is its test's, not a preview (map.sh). A
# snapshot that is empty names none.
_agents_test_pids() {
    # shellcheck disable=SC2016  # awk, not the shell, reads the program
    _AGENTS_PIDS="$1" AGENTS_NAMES="$AGENTS_NAMES" _agents_awk_eval lib_proc '
        $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { pp[$1 + 0] = $2 + 0; av[$1 + 0] = argv($0) }
        END {
            n = split(ENVIRON["_AGENTS_PIDS"], w, " ")
            for (i = 1; i <= n; i++) if (w[i] ~ /^[0-9]+$/ && !(w[i] in said) && in_test_run(w[i])) { said[w[i]] = 1; print w[i] }
        }'
}

# _agents_non_preview_pids "PID…" ["MCP_PID…"] < SNAPSHOT — of those processes,
# the ones that are not previews or dev servers, one a line: nested agent CLIs
# and daemons (self only, so a dev server a nested agent starts still counts),
# test runners/binaries, lint/format daemons, language servers, build daemons,
# MCP servers (including MCP_PID… from agents_collect) and headless browsers,
# plus anything they started (awk/lib_proc.awk's in_non_preview). A snapshot
# that is empty names none.
_agents_non_preview_pids() {
    # shellcheck disable=SC2016  # awk, not the shell, reads the program
    _AGENTS_PIDS="$1" _AGENTS_MCP_PIDS="${2:-}" AGENTS_NAMES="$AGENTS_NAMES" _agents_awk_eval lib_proc '
        BEGIN {
            n = split(ENVIRON["_AGENTS_MCP_PIDS"], m, " ")
            for (i = 1; i <= n; i++) if (m[i] ~ /^[0-9]+$/) mcp_root[m[i] + 0] = 1
        }
        $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { pp[$1 + 0] = $2 + 0; av[$1 + 0] = argv($0) }
        END {
            n = split(ENVIRON["_AGENTS_PIDS"], w, " ")
            for (i = 1; i <= n; i++) if (w[i] ~ /^[0-9]+$/ && !(w[i] in said) && in_non_preview(w[i])) { said[w[i]] = 1; print w[i] }
        }'
}

# Where a dev server's cwd must be for it to count as one an agent left: a
# directory under $HOME (not ~/Library), $TMPDIR, or Claude Code's per-user
# temp dir (/private/tmp/claude-UID, its sandbox scratchpads).
_agents_cwd_roots() {
    local t="${TMPDIR:-}"
    t="${t%/}"
    printf '%s/\n' "$HOME"
    if [[ -n "$t" ]]; then
        printf '%s/\n' "$t"
        [[ "$t" == /var/* || "$t" == /tmp/* ]] && printf '/private%s/\n' "$t"
    fi
    printf '/private/tmp/claude-%s/\n/tmp/claude-%s/\n' "$AGENTS_UID" "$AGENTS_UID"
}

# agents_project CWD — the short name a session goes by: the directory's name,
# or REPO/NAME for a worktree under REPO/.claude/worktrees/NAME; "~" for $HOME;
# never a control character. The one rule, awk/lib_proc.awk's projname, which
# agents_enrich applies to every record.
agents_project() {
    _AGENTS_CWD="$1" HOME="$HOME" _agents_awk_eval lib_proc 'BEGIN { print projname(ENVIRON["_AGENTS_CWD"]) }'
}

# agents_enrich CWDS HERDR [WATCHED [PANES [RPANES]]] < RECORDS — fill in cwd
# ("pid<TAB>cwd" lines, or _agents_cwds --stdout's, whose "pid<TAB>path<TAB>1"
# lines it skips) and Herdr status (_agents_herdr's "kind<TAB>status<TAB>cwd
# [<TAB>pane<TAB>title[<TAB>session]]" lines), and append column 15, the
# project name (agents_project). A session's Herdr agent is the one of its
# kind in its pane (PANES: _agents_pane_env's "pid<TAB>pane" lines), else the
# only one of its kind in its directory that no session claimed by pane;
# each match also adds a "herdr PID PANE TITLE" record ("-" for unknown)
# after the agent rows. Then one "ident PID PANE SESSION REXSESSION REXBLOCK"
# record per agent row, the key other tools join on: its Herdr pane, its CLI
# session id (Claude Code's sessions/PID.json, else Herdr's, else a --resume
# on its command line) and, in a Rex terminal, Rex's session and block ids
# (RPANES: _agents_rex_panes' "pid SESSION BLOCK" lines), "-" for unknown. A dev-server candidate is kept, as stale,
# only when its cwd is under one of _agents_cwd_roots. Agent rows come first,
# ordered by what needs you: blocked, working, idle/done, unknown, the daemon;
# then activity rows, where column 15 is the origin (main, or the worktree a
# subagent runs in), 16 the flags (dup, long, hot, wait, stuck) and 17 how
# many copies of that command run in the same directory (in the session, or
# any session). A tool's cwd is where it cd's to first, if it does. WATCHED:
# "pid<TAB>quiet|fresh" for polling loops whose watched file exists
# (_agents_watched).
agents_enrich() {
    local now cdir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
    _agents_now now
    AGENTS_CLAUDE_DIR="$cdir" AGENTS_ENRICH_NOW="$now" \
    AGENTS_CWDS="$1" AGENTS_HERDR="$2" AGENTS_WATCHED="${3:-}" AGENTS_HPANES="${4:-}" AGENTS_RPANES="${5:-}" AGENTS_CWD_ROOTS="$(_agents_cwd_roots)" HOME="$HOME" \
    AGENTS_TOOL_LONG="$AGENTS_TOOL_LONG" AGENTS_HOG_NOW="$AGENTS_HOG_NOW" AGENTS_WAIT_STUCK="$AGENTS_WAIT_STUCK" \
    _agents_awk "lib_proc lib_activity enrich" -F '\t' -v OFS='\t'
}
