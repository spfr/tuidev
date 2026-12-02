# lib/agents/awk/desktop_agy.awk — convert Antigravity conversation_summaries rows
# and step wait flags into either candidate IDs (-v mode=candidates) or desk
# records. Needs lib_proc (projname, printable, clip).
#
# Input lines:
#   step TAB ID TAB WAITING (0|1)
#   sum  TAB ID TAB TITLE TAB URIS TAB STATUS TAB NOT_IDLE TAB MODIFIED TAB ASKED TAB ASKED_STEP
# Variables: now, win (window seconds, 86400), rev (review window, 1800), lim (max rows, 32), mode, target.

function hexval(h,   a, b) {
    a = index(HEX, tolower(substr(h, 1, 1))) - 1
    b = index(HEX, tolower(substr(h, 2, 1))) - 1
    return (a >= 0 && b >= 0) ? a * 16 + b : -1
}
function urldecode(s,   o, i, v) {
    o = ""
    while ((i = index(s, "%")) > 0) {
        o = o substr(s, 1, i - 1)
        v = hexval(substr(s, i + 1, 2))
        if (v >= 32 && v < 127) { o = o sprintf("%c", v); s = substr(s, i + 3) }
        else { o = o "%"; s = substr(s, i + 1) }
    }
    return o s
}
function first_folder(uris,   p, raw, u, i, j, k, c) {
    if (uris == "") return "-"
    p = 1
    while (match(substr(uris, p), /"file:\/\//)) {
        raw = ""
        i = p + RSTART + RLENGTH - 8
        for (j = i; j <= length(uris); j++) {
            c = substr(uris, j, 1)
            if (c == "\\") {
                k = substr(uris, j + 1, 1)
                if (k != "") { raw = raw k; j++; continue }
            }
            if (c == "\"") break
            raw = raw c
        }
        p = j + 1
        u = raw
        if (index(u, "file://localhost/") == 1) u = substr(u, 17)
        else if (index(u, "file:///") == 1) u = substr(u, 8)
        else continue
        u = urldecode(u)
        gsub(/[[:cntrl:]]/, "", u)
        if (length(u) > 1) sub(/\/+$/, "", u)
        if (substr(u, 1, 1) == "/") return u
    }
    return "-"
}
function parse_ts(t,   y, m, d, s, off, tz) {
    gsub(/^ +| +$/, "", t)
    if (t !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9][T ][0-9][0-9]:[0-9][0-9]:[0-9][0-9]/) return 0
    y = substr(t, 1, 4) + 0
    if (y <= 1) return 0
    m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
    s = substr(t, 12, 2) * 3600 + substr(t, 15, 2) * 60 + substr(t, 18, 2)
    if (m <= 2) { y--; m += 12 }
    d = 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (m - 3) + 2) / 5) + d - 719469
    off = 0
    tz = substr(t, 20)
    sub(/^\.[0-9]+/, "", tz)
    if (match(tz, /^[+-][0-9][0-9]:?[0-9][0-9]$/)) {
        m = substr(tz, 2, 2) * 3600 + substr(tz, length(tz) - 1, 2) * 60
        off = (substr(tz, 1, 1) == "+") ? m : -m
    }
    return d * 86400 + s - off
}
function clean_title(s) {
    s = printable(s)
    gsub(/[ \t\r\n]+/, " ", s); sub(/^ +/, "", s); sub(/ +$/, "", s)
    if (s == "") return "Antigravity conversation"
    return clip(s, 120)
}
BEGIN {
    FS = "\t"; OFS = "\t"
    HEX = "0123456789abcdef"
    now += 0; win += 0; rev += 0; lim += 0
    if (rev <= 0) rev = 1800
    if (lim <= 0) lim = 32
    cutoff = now - win
}
$1 == "step" && NF >= 3 {
    wait[$2] = ($3 + 0 > 0) ? 1 : 0
    next
}
$1 == "sum" && NF >= 9 {
    id = $2
    # No {8,64}: older mawk reads a regex interval as text.
    if (length(id) < 8 || length(id) > 64 || id !~ /^[0-9a-fA-F-]+$/) next
    if (mode == "cwd") {
        if (id == target) { print first_folder($4); exit }
        next
    }
    mod = parse_ts($7)
    if (mod <= 0 || mod < cutoff) next
    nr++
    rid[nr] = id; rti[nr] = $3; ruri[nr] = $4; rstat[nr] = $5
    rnfi[nr] = ($6 + 0 != 0); rmod[nr] = mod; rask[nr] = parse_ts($8)
    rstep[nr] = ($9 ~ /^[0-9]+$/) ? $9 + 0 : 0
    ord[nr] = nr
}
END {
    if (mode == "cwd") exit
    for (i = 1; i <= nr; i++) {
        b = i
        for (j = i + 1; j <= nr; j++) if (rmod[ord[j]] > rmod[ord[b]]) b = j
        t = ord[i]; ord[i] = ord[b]; ord[b] = t
    }
    n = 0
    for (i = 1; i <= nr && n < lim; i++) {
        k = ord[i]; n++
        if (mode == "candidates") {
            print rid[k], rstep[k]
            continue
        }
        id = rid[k]
        if (wait[id]) {
            st = "blocked"; since = rmod[k]; lbl = "approval"
        } else if (rstat[k] == "CASCADE_RUN_STATUS_RUNNING" || rstat[k] == "CASCADE_RUN_STATUS_BUSY" || rstat[k] == "CASCADE_RUN_STATUS_CANCELING" || rnfi[k]) {
            st = "working"; since = (rask[k] > 0 ? rask[k] : rmod[k]); lbl = "working"
        } else if (rstat[k] == "CASCADE_RUN_STATUS_IDLE") {
            if (now - rmod[k] >= rev) continue
            st = "done"; since = rmod[k]; lbl = "done"
        } else {
            if (now - rmod[k] >= rev) continue
            st = "unknown"; since = rmod[k]; lbl = "no signal"
        }
        cwd = first_folder(ruri[k])
        proj = projname(cwd)
        ti = clean_title(rti[k])
        print "desk", "agy:" id, "agy", "Antigravity", st, since, rmod[k], cwd, proj, ti, lbl
    }
}
