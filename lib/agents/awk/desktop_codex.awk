# lib/agents/awk/desktop_codex.awk — parse one Codex rollout file (head, optional
# __TUIDEV_TAIL__ sentinel, tail) into one cache line:
#   SKIP TAB ID TAB CWD TAB PROJ TAB TURN TAB TURN_START TAB TURN_END TAB PROMPT
# SKIP: 0 a Codex Desktop thread; 1 not one, for good (its session_meta line
# said so); 2 not known yet: no session_meta line, or one still being written
# (no originator yet, or cut short), so the file is read again once it grows.
# Variables: tid (thread id), trunc (1 when head and tail skipped a middle gap).
# Needs lib_proc (projname, printable, clip).

function at(s, k, from,   t, p) {
    if (from < 1) from = 1
    t = substr(s, from)
    if (!match(t, "\"" k "\" *: *")) return 0
    return from + RSTART - 1
}
# str: the raw value of string key k (at most n bytes of it). CLOSED says
# whether its closing quote was there: not when the key is missing, the value
# longer than n, or the line cut short.
function str(s, k, from, n,   t, p, c) {
    CLOSED = 0
    if (from < 1) from = 1
    t = substr(s, from)
    if (!match(t, "\"" k "\" *: *\"")) return ""
    p = from + RSTART + RLENGTH - 1
    return rawstr(substr(s, p, n))
}
function numfield(s, k, from,   t, v) {
    if (from < 1) from = 1
    t = substr(s, from)
    if (!match(t, "\"" k "\" *: *[0-9]+")) return 0
    t = substr(t, RSTART, RLENGTH)
    sub(/^[^:]*: */, "", t)
    v = t + 0
    if (v > 100000000000) v = int(v / 1000)
    return v
}
function rawstr(t,   i, j, k, n) {
    n = 0
    while ((i = index(substr(t, n + 1), "\"")) > 0) {
        j = n + i; k = 0
        while (j - k - 1 > 0 && substr(t, j - k - 1, 1) == "\\") k++
        if (k % 2 == 0) { CLOSED = 1; return substr(t, 1, j - 1) }
        n = j
    }
    sub(/[\300-\377][\200-\277]*$/, "", t)      # cut short: maybe inside a multi-byte character
    return t
}
function unesc(r,   o, i, c, h, x) {
    o = ""
    while ((i = index(r, "\\")) > 0) {
        o = o substr(r, 1, i - 1); c = substr(r, i + 1, 1)
        if (c == "u") {
            h = tolower(substr(r, i + 4, 2)); x = "?"
            if (substr(r, i + 2, 2) == "00" && h ~ /^[2-7][0-9a-f]$/)
                x = substr(ASCII, (index(HEX, substr(h, 1, 1)) - 1) * 16 + index(HEX, substr(h, 2, 1)) - 32, 1)
            o = o (x == "" ? "?" : x); r = substr(r, i + 6); continue
        }
        o = o ((c == "n" || c == "r" || c == "t") ? " " : c)
        r = substr(r, i + 2)
    }
    return o r
}
function iso(t,   y, m, d, s) {
    if (t !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) return 0
    y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
    s = substr(t, 12, 2) * 3600 + substr(t, 15, 2) * 60 + substr(t, 18, 2)
    if (m <= 2) { y--; m += 12 }
    d = 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + d - 719469
    if (match(t, /[+-][0-9][0-9]:[0-9][0-9]$/)) {
        m = substr(t, RSTART + 1, 2) * 3600 + substr(t, RSTART + 4, 2) * 60
        s -= (substr(t, RSTART, 1) == "+") ? m : -m
    }
    return d * 86400 + s
}
function clean_cwd(c) {
    if (c == "") return ""
    gsub(/[[:cntrl:]]/, "", c)
    if (length(c) > 1) sub(/\/+$/, "", c)
    return substr(c, 1, 1) == "/" ? c : ""
}
function clean_prompt(p,   i) {
    if ((i = index(p, "## My request for Codex:")) > 0) p = substr(p, i + 24)
    p = printable(p)
    gsub(/[ \t\r\n]+/, " ", p); sub(/^ +/, "", p); sub(/ +$/, "", p)
    return clip(p, 120)
}
# is_internal_src(s, from): session_meta.source is internal (1) if it is a JSON
# object other than {"custom":"..."} alone (e.g. {"subagent":...}); 2 when the
# object is not closed, so there is no telling yet.
function is_internal_src(s, from,   t, p, depth, ins, esc, i, c, obj) {
    t = substr(s, from)
    if (!match(t, /"source" *: *\{/)) return 0
    p = from + RSTART + RLENGTH - 2
    depth = 0; ins = 0; esc = 0
    for (i = p; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (esc) { esc = 0; continue }
        if (ins) {
            if (c == "\\") esc = 1
            else if (c == "\"") ins = 0
            continue
        }
        if (c == "\"") ins = 1
        else if (c == "{") depth++
        else if (c == "}" && --depth == 0) { obj = substr(s, p, i - p + 1); break }
    }
    if (obj == "") return 2
    return obj !~ /^\{ *"custom" *: *"([^"\\]|\\.)*" *\}$/
}
# proc_line(ln, last): last is 1 for the file's last line, which Codex may
# still be writing; a line with another after it is whole.
function proc_line(ln, last,   pay, orig, oc, src, c, at_ts, ev, p, ts, ipos, cpos) {
    if (index(substr(ln, 1, 160), "\"type\":\"response_item\"") > 0) return
    if (skip || pend) return
    pay = at(ln, "payload", 1)
    at_ts = iso(str(ln, "timestamp", 1, 64))
    if (!meta && match(ln, /"type" *: *"session_meta"/)) {
        meta = 1
        if (!pay) pay = 1
        orig = tolower(unesc(str(ln, "originator", pay, 128))); oc = CLOSED
        gsub(/^[ \t]+|[ \t]+$/, "", orig); gsub(/[ -]/, "_", orig)
        # Not a desktop thread, for good, only on what a line says in full: an
        # originator that is another's, an internal source. A last line without
        # them yet (no originator, an open source object, no closing brace) may
        # be half written: pending, and read again when the file has grown.
        if (oc && orig != "codex_desktop") { skip = 1; return }
        src = oc ? is_internal_src(ln, pay) : 2
        if (src == 1) { skip = 1; return }
        if (src == 2 || (last && ln !~ /\}[ \t\r]*$/)) { if (last) pend = 1; else skip = 1; return }
        c = clean_cwd(unesc(str(ln, "cwd", pay, 4096)))
        if (c != "") cwd = c
        return
    }
    if (!pay) return
    if (match(ln, /"type" *: *"turn_context"/)) {
        c = clean_cwd(unesc(str(ln, "cwd", pay, 4096)))
        if (c != "") cwd = c
        if (!saw_start && turn != "open") { turn = "open"; turn_start = at_ts; turn_end = 0 }
        return
    }
    if (match(ln, /"type" *: *"event_msg"/)) {
        ev = str(ln, "type", pay, 64)
        if (ev == "task_started" || ev == "turn_started") {
            saw_start = 1; turn = "open"
            ts = numfield(ln, "started_at", pay)
            turn_start = (ts > 0 ? ts : at_ts); turn_end = 0
        } else if (ev == "task_complete" || ev == "turn_complete") {
            turn = "done"
            ts = numfield(ln, "completed_at", pay)
            turn_end = (ts > 0 ? ts : at_ts)
        } else if (ev == "turn_aborted") {
            turn = "aborted"
            ts = numfield(ln, "completed_at", pay)
            turn_end = (ts > 0 ? ts : at_ts)
        } else if (ev == "user_message" && !prompt_done) {
            p = clean_prompt(unesc(str(ln, "message", pay, 2048)))
            if (p != "") { prompt = p; prompt_done = 1 }
        } else if (ev == "item_completed" && !prompt_done) {
            ipos = at(ln, "item", pay)
            if (ipos > 0 && str(ln, "type", ipos, 64) == "UserMessage") {
                cpos = at(ln, "content", ipos)
                p = clean_prompt(unesc(str(ln, "text", cpos ? cpos : ipos, 2048)))
                if (p != "") { prompt = p; prompt_done = 1 }
            }
        }
    }
}
BEGIN {
    ASCII = " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~"
    HEX = "0123456789abcdef"
    meta = 0; skip = 0; pend = 0; turn = ""; turn_start = 0; turn_end = 0; saw_start = 0
    prompt_done = 0; prompt = ""; cwd = ""; prev = ""; skip_next = 0
    if (tid == "") tid = "unknown"
}
$0 == "__TUIDEV_TAIL__" {
    if (trunc + 0) {
        prev = ""; skip_next = 1
        turn = ""; turn_start = 0; turn_end = 0; saw_start = 0
    } else if (prev != "") {
        proc_line(prev, 0); prev = ""
    }
    next
}
skip_next { skip_next = 0; next }
{
    if (prev != "") proc_line(prev, 0)
    prev = $0
}
END {
    if (prev != "") proc_line(prev, 1)
    if (!meta) pend = 1                      # no session_meta yet: it may still come
    if (cwd == "") cwd = "-"
    proj = (cwd == "-") ? "-" : projname(cwd)
    if (turn == "") turn = "unknown"
    if (prompt == "") prompt = "-"
    printf "%d\t%s\t%s\t%s\t%s\t%d\t%d\t%s\n", (skip ? 1 : pend ? 2 : 0), tid, cwd, proj, turn, turn_start, turn_end, prompt
}
