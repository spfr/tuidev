# lib/agents/awk/classify.awk — agents_classify's single pass over a
# snapshot: agent, stale, cand, hog, top, total, act, watch, where and job
# records (classify.sh documents the columns). Needs lib_proc, lib_activity,
# lib_jobs and lib_where.

function addports(q, list,   n, a, i) {
    n = split(list, a, ",")
    for (i = 1; i <= n; i++)
        if (index("," tp[q] ",", "," a[i] ",") == 0) tp[q] = (tp[q] == "" ? a[i] : tp[q] "," a[i])
}
function rec(type, p, kind, c, r, k, ports, note) {
    printf "%s\t%d\t%s\t%d\t%.1f\t%.1f\t%d\t%d\t%s\t%s\t%s\t%s\t-\t%s\n", type, p, kind, et[p], c, avg(p), r, k, st[p], (ports == "" ? "-" : ports), usr[p], (note == "" ? "-" : note), av[p]
}
function avg(p) { return et[p] > 0 ? 100 * ct[p] / et[p] : 0 }
function act(p, cls, r, label, cmd) {
    gsub(/\t/, " ", cmd)
    printf "act\t%d\t%s\t%d\t%.1f\t%.1f\t%d\t%d\t%s\t%s\t%d\t%s\t-\t%s\n", p, cls, et[p], tcpu[p], avg(p), trss[p], kids[p], st[p], (tp[p] == "" ? "-" : tp[p]), r, label, cmd
}
function hot_row(p, since, ts, c, ok) { hotrows = hotrows sprintf("hot\t%d\t%s\t%d\t%d\t%d\t%d\n", p, st[p], since, ts, c, ok) }
function hot_known(p) { return (p in hot_st) && hot_st[p] == st[p] }
function hot_keep(p) { hot_row(p, hot_since[p], hot_ts[p], hot_ct[p], hot_ok[p]) }
# The listener plan (AGENTS_LISTEN_PLAN: agents_collect). A process's
# listening ports reach a record only through a tree whose ports are read: an
# agent root, a session's direct child (act), an own orphan (stale) or dev
# server (cand). lsink(q): q may be one of them. A wide test, from what is
# fixed at exec (the command, the owner, an agent parent): no keep, shelter
# or ppid, so a process that fails it keeps failing it as its parents exit.
# Every process with no lsink on its walk up (the walk the ports take) is
# one whose ports no record can show this run; the next run's lsof leaves
# them out.
function lsink(q) {
    if (q in lsk) return lsk[q]
    return lsk[q] = (kind[q] != "" || ((pp[q] in kind) && kind[pp[q]] != "") \
        || (uid[q] == me && (av[q] !~ sysre || (orre != "" && av[q] ~ orre))))
}
# Is p using AGENTS_HOG_NOW CPU for real? One reading of ps is only a moment:
# a daemon flickers past it during any build. A reading that high starts a
# streak (a "hot" row, kept by agents_collect between runs). From then on the
# CPU time p really used is checked every 30 s or more, each stretch on its own,
# so a burst on many cores earns no credit for the idle time after it. A streak
# of AGENTS_HOG_SUSTAIN minutes makes a hog, which then has to fall below half
# of AGENTS_HOG_NOW to clear, so one short stall doesn't hide it.
# AGENTS_HOG_SUSTAIN=0: one reading is enough.
function sustained(p,   el, ok) {
    if (sustain <= 0) return cpu[p] >= hognow
    if (clock <= 0) return 0
    if (hot_known(p)) {
        el = clock - hot_ts[p]
        if (el >= 0 && el < 30) { hot_keep(p); return hot_ok[p] }
        if (el > 0 && 100 * (ct[p] - hot_ct[p]) / el >= (hot_ok[p] ? hognow / 2 : hognow)) {
            ok = (hot_ok[p] || clock - hot_since[p] >= sustain) ? 1 : 0
            hot_row(p, hot_since[p], clock, ct[p], ok)
            return ok
        }
    }
    if (cpu[p] >= hognow) hot_row(p, clock, clock, ct[p], 0)
    return 0
}
BEGIN {
    me = ENVIRON["AGENTS_UID"]; self = ENVIRON["AGENTS_SELF"] + 0
    np = split(ENVIRON["AGENTS_PATTERNS"], pat, "\n")
    n = split(ENVIRON["AGENTS_KEEP"], t, "[ \n]+"); for (i = 1; i <= n; i++) if (t[i] != "") keep[t[i] + 0] = 1
    n = split(ENVIRON["AGENTS_LISTEN"], t, "\n")
    for (i = 1; i <= n; i++) {
        if (split(t[i], f, " ") < 2) continue
        q = f[1] + 0
        if (index("," lp[q] ",", "," f[2] ",") == 0) lp[q] = (lp[q] == "" ? f[2] : lp[q] "," f[2])
    }
    daemon = ENVIRON["AGENTS_DAEMON"]; sysre = ENVIRON["AGENTS_SYSTEM"]
    hogpct = ENVIRON["AGENTS_HOG_PCT"] + 0; hogmin = 60 * ENVIRON["AGENTS_HOG_MIN"]
    memhog = ENVIRON["AGENTS_MEM_WARN_KIB"] + 0
    hognow = ENVIRON["AGENTS_HOG_NOW"] + 0; hogtop = ENVIRON["AGENTS_HOG_TOP"] + 0; ntop = ENVIRON["AGENTS_BAR_TOP"] + 0
    sustain = 60 * ENVIRON["AGENTS_HOG_SUSTAIN"]; clock = ENVIRON["AGENTS_HOG_CLOCK"] + 0
    n = split(ENVIRON["AGENTS_HOG_HOT"], t, "\n")
    for (i = 1; i <= n; i++) {
        if (split(t[i], f, "\t") != 7 || f[1] != "hot") continue
        q = f[2] + 0; hot_st[q] = f[3]; hot_since[q] = f[4] + 0; hot_ts[q] = f[5] + 0; hot_ct[q] = f[6] + 0; hot_ok[q] = f[7] + 0
    }
    # AGENTS_LISTEN_SKIP: the pids whose listeners were not asked for (the
    # last run's plan); orre: every orphan pattern in one regex.
    lplan = (ENVIRON["AGENTS_LISTEN_PLAN"] != "")
    n = split(ENVIRON["AGENTS_LISTEN_SKIP"], t, "[ ,\n]+"); for (i = 1; i <= n; i++) if (t[i] != "") lskip[t[i] + 0] = 1
    if (lplan) for (i = 1; i <= np; i++) if (pat[i] != "") orre = orre (orre == "" ? "" : "|") "(" pat[i] ")"
    n = 0
}
NF >= 14 {
    p = $1 + 0
    if (p in pp) next
    ord[++n] = p
    pp[p] = $2 + 0; uid[p] = $3; usr[p] = $4; cpu[p] = $5 + 0; rss[p] = $6 + 0
    ct[p] = secs($7); et[p] = secs($8); st[p] = lstart()
    s = argv($0); if (index(s, "\t")) gsub(/\t/, " ", s)
    av[p] = s
}
END {
    for (k = 1; k <= n; k++) {
        p = ord[k]
        isd[p] = (av[p] ~ daemon)
        kind[p] = isd[p] ? "daemon" : agent_kind(av[p])
    }
    # This process and its ancestors: never a hog, never stale, never killed.
    ancestors(self)
    # Walk up from every process: its topmost agent ancestor (the root of its
    # agent tree) and whether it runs under this process; then add it to every
    # ancestor subtree sums, leaving out the subtree of this process (ps, us).
    for (k = 1; k <= n; k++) {
        p = ord[k]; top = ""; under = 0; q = p; d = 0; lr = 0
        while (q > 1 && (q in pp) && d++ < 64) {
            if (kind[q] != "") top = q
            if (q == self) under = 1
            if (lplan && !lr && lsink(q)) lr = 1
            q = pp[q]
        }
        root[p] = top; mine[p] = under
        # The plan: a pid left out that may matter now (reused, or exec'd
        # into another command) is asked about again (relisten).
        if (lplan) {
            if (!lr) { if (p > 1) lout = lout (lout == "" ? "" : " ") p }
            else if (p in lskip) relisten = relisten (relisten == "" ? "" : ",") p
        }
        if (under) continue
        # A process that hosts a session (an agent, an interactive shell, a
        # tmux/screen/zellij/herdr/pm2 server) shelters every ancestor.
        host = (kind[p] != "" || interactive_shell(av[p]) || supervisor(av[p]))   # hosts(), kind[] known
        q = p; d = 0
        while (q > 1 && (q in pp) && d++ < 64) {
            tcpu[q] += cpu[p]; trss[q] += rss[p]
            if (q != p) kids[q]++
            if (p in lp) addports(q, lp[p])
            if (host) shelter[q] = 1
            q = pp[q]
        }
    }
    nh = 0
    for (k = 1; k <= n; k++) {
        p = ord[k]
        if (root[p] == p) {
            rec("agent", p, kind[p], tcpu[p], trss[p], kids[p], tp[p])
            printf "where\t%d\t%s\n", p, where_of(p)
        } else if (pp[p] == 1 && uid[p] == me && kind[p] == "" && !(p in keep) && !mine[p] && !anc[p] && !shelter[p]) {
            hit = 0
            for (i = 1; i <= np; i++) if (pat[i] != "" && av[p] ~ pat[i]) { hit = 1; break }
            if (hit) { rec("stale", p, "orphan", tcpu[p], trss[p], kids[p], tp[p]); sroot[p] = 1 }
            # A dev server listens itself or through its children (`npm run dev`
            # starting vite); a tree that hosts a session never gets here.
            else if (tp[p] != "" && av[p] !~ sysre) { rec("cand", p, "server", tcpu[p], trss[p], kids[p], tp[p]); sroot[p] = 1 }
        }
        if (p <= 1 || anc[p] || mine[p]) {
            if (hot_known(p)) hot_keep(p)    # the menu's measure of this process goes on
            continue
        }
        a = avg(p); big = (memhog > 0 && rss[p] >= memhog)
        # A memory hog in an agent tree (a runaway test is the one to see)
        # ranks above every CPU hog, biggest first.
        if (big && root[p] != "") { hp[++nh] = p; score[nh] = 1e9 + rss[p]; scope[p] = root[p] }
        # A lifetime average also has to still be burning (a fifth of it):
        # one that worked hard an hour ago and now idles is no hog.
        else if ((et[p] >= hogmin && a >= hogpct && cpu[p] >= hogpct / 5) || (root[p] == "" && sustained(p))) {
            hp[++nh] = p; score[nh] = (a > cpu[p] ? a : cpu[p]); scope[p] = (root[p] == "" ? "cpu" : root[p])
        }
        # Memory held outside every agent tree (an IDE, a browser, a system
        # service) is nobody's alarm: listed last, biggest first, and marked
        # (mem) so that nothing flags it.
        else if (big) { hp[++nh] = p; score[nh] = rss[p] - 1e12; scope[p] = "mem" }
    }
    for (j = 1; j <= hogtop && j <= nh; j++) {
        best = j
        for (i = j + 1; i <= nh; i++) if (score[i] > score[best]) best = i
        t1 = hp[j]; hp[j] = hp[best]; hp[best] = t1
        t2 = score[j]; score[j] = score[best]; score[best] = t2
        rec("hog", hp[j], pname(av[hp[j]]), cpu[hp[j]], rss[hp[j]], 0, "", scope[hp[j]])
        ishog[hp[j]] = 1
    }
    # The busiest processes right now that are not already listed as hogs,
    # and the machine total (both leave out this process and its children).
    nt = 0; sum = 0
    for (k = 1; k <= n; k++) {
        p = ord[k]
        if (mine[p]) continue
        sum += cpu[p]
        if (p > 1 && !anc[p] && !ishog[p] && cpu[p] > 0) tq[++nt] = p
    }
    for (j = 1; j <= ntop && j <= nt; j++) {
        best = j
        for (i = j + 1; i <= nt; i++) if (cpu[tq[i]] > cpu[tq[best]]) best = i
        t1 = tq[j]; tq[j] = tq[best]; tq[best] = t1
        rec("top", tq[j], pname(av[tq[j]]), cpu[tq[j]], rss[tq[j]], 0, "")
    }
    printf "total\t0\t-\t0\t%.1f\t0\t0\t0\t-\t-\t-\t-\t-\t-\n", sum
    # Activity: every child of a session root is one unit (mcp, tool,
    # keepawake, session, other) with its subtree totals; agents nested deeper
    # (claude -p from a tool shell) are listed as nested sessions too.
    #   act PID CLASS AGE CPU AVG RSS KIDS START PORTS ROOT LABEL - CMD
    # LABEL: the MCP server name, the depth of a nested session, or the directory
    # a tool command cd's into first (where it really runs).
    for (k = 1; k <= n; k++) {
        p = ord[k]; r = root[p]
        if (r == "" || p == r || mine[p] || isd[r]) continue
        if (kind[p] != "" && !isd[p]) {
            act(p, "session", r, (pp[p] == r ? "direct" : "nested"), av[p]); continue
        }
        if (pp[p] != r) continue
        a = av[p]
        if (a ~ /(^|\/)caffeinate( |$)/) act(p, "keepawake", r, "-", a)
        else if (tool_shell(a)) {
            c = tool_cmd(a); act(p, "tool", r, (tool_cd == "" ? "-" : tool_cd), c)
            if (tool_watch != "" && waits(c)) { gsub(/\t/, " ", tool_watch); printf "watch\t%d\t%s\t%s\n", p, tool_watch, (watch_reads ? "read" : "exists") }
        }
        else if (is_mcp(a)) act(p, "mcp", r, mcp_name(a, kind[r]), a)
        else act(p, "other", r, "-", a)
    }
    jobs_emit()
    printf "%s", hotrows
    if (lplan) printf "lplan\t%s\t%s\n", (relisten == "" ? "-" : relisten), (lout == "" ? "-" : lout)
}
