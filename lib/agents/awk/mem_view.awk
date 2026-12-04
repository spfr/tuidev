# lib/agents/awk/mem_view.awk — `agents mem`: memory and swap as bars, the
# guard, and the processes holding the most, each on a bar that ends at the
# guard's stop size, with its warning drawn on it: how far from being stopped is
# what you read a footprint for.
# Stdin, biggest first: pid footprint_kib rss_kib what project session mute
# (mute: what a muted program's row says after its name, "-" or nothing for
# the rest).
# Variables: total free level su stot ("-" when unknown), gstate gpid gmode
# stops escal (the guard; gage: seconds since a stalled one looked; escal: how
# many stops were escalations), mutes (how many programs are muted), warn
# stop (KiB), high (the swap % that is high), late (top was cut off; wait its
# seconds); ENVIRON W and the colors. Needs lib_fmt.

function bar_line(tag, p, c, rest) { print B lc(tag, 8) e gauge(p, BAR, -1, c, DIM, "") "  " rest }
function gb(k) { return sprintf("%.1fG", k / 1048576) }
# size(k): "8G", or "4.8G" for a size that is not whole GB (the guard's two sizes).
function size(k,   s) { s = sprintf("%.1f", k / 1048576); sub(/\.0$/, "", s); return s "G" }
function head_memory(   p, c, t) {
    if (free !~ /^[0-9]+$/) {
        print B lc("MEMORY", 8) e (gstate == "unknown" ? "unknown: can't be read from inside a sandbox" : "pressure " (level == "-" ? "unknown" : level))
        return
    }
    p = 100 - free
    c = level == "critical" ? NEED : level == "warn" ? WARN : RUN
    t = p "%" (narrow ? "" : " used")
    if (total ~ /^[0-9]+$/ && total + 0 > 0) t = t " of " gb(total)
    # Short of room, the pressure only when it says something.
    if (level == "critical") t = t " " gl("dot") " " NEED B "pressure critical" e
    else if (level == "warn") t = t " " gl("dot") " " WARN "pressure warn" e
    # Unknown pressure (memory_pressure blocked in a sandbox) is said, not "-".
    else if (!narrow) t = t " " gl("dot") " pressure " (level != "-" ? level : gstate == "unknown" ? "can't be read from inside a sandbox" : "unknown")
    bar_line("MEMORY", p, c, t)
}
function head_swap(   p, hi) {
    if (su !~ /^[0-9]+$/ || stot !~ /^[0-9]+$/ || stot + 0 <= 0) return
    p = 100 * su / stot; hi = p >= high
    bar_line("SWAP", p, hi ? WARN : RUN, (hi ? WARN "! " : "") sprintf("%.1f of %s", su / 1048576, gb(stot)) (hi ? e : ""))
}
function head_guard(   t) {
    if (gstate == "on") t = "running (pid " gpid ")"
    else if (gstate == "stalled") t = WARN "stalled" e " (pid " gpid ", no look for " age(gage + 0) "; agents mem restart)"
    else if (gstate == "unknown") t = "unknown: the process table can't be read from inside a sandbox"
    else if (gstate == "stopped") t = WARN "not running" e " (agents mem restart)"
    else if (gstate == "off") t = "off (AGENTS_MEM_GUARD=off)"
    else t = "not running (run \"agents mem guard\" in a tmux pane)"
    # Its sizes are over the table's bars.
    if (gstate != "off") t = t " " gl("dot") " " gmode
    # Where to read them: an escalation (the tool command that kept starting
    # the runaway was stopped) says why in the log.
    if (stops + 0 > 0) {
        t = t " " gl("dot") " " stops " " (stops == 1 ? "stop" : "stops") " in 7 days"
        if (escal + 0 > 0) t = t ", " escal " escalated to the tool command"
        t = t " (agents mem log)"
    }
    if (mutes + 0 > 0) t = t " " gl("dot") " " mutes " muted (agents mem mutes)"
    print B lc("GUARD", 8) e t
}
# table_head — the column titles, the guard's two sizes above where the bar
# reaches them.
function table_head(   m, s, l, w) {
    m = warn < stop ? int(warn * CELLS / stop + 0.5) : -1
    s = "PID     " rc("FOOTPRINT", 9) "  "
    l = "stop " size(stop)
    if (m >= 0 && m + 1 + 2 + dw(l) <= CELLS + 1) {
        w = "warn " size(warn)
        s = s rc(w, m + 1) rc(l, CELLS - m)
    } else s = s rc(l, CELLS + 1)
    print DIM s "  PROCESS" e
}
BEGIN {
    B = ENVIRON["B"]; DIM = ENVIRON["DIM"]; NEED = ENVIRON["NEED"]; WARN = ENVIRON["WARN"]; RUN = ENVIRON["RUN"]; ACC = ENVIRON["ACC"]; e = ENVIRON["N"]
    W = ENVIRON["W"] + 0; narrow = W < 72; CELLS = narrow ? 12 : 24; BAR = narrow ? 18 : 30
    warn += 0; stop += 0; high += 0
    head_memory(); head_swap(); head_guard()
    print ""
    if (late) print DIM "top did not answer in " wait " s: no footprints this time" e
    table_head()
}
{
    fp = $2 + 0; c = fp >= stop ? NEED : fp >= warn ? WARN : RUN
    what = $4
    if ($7 != "" && $7 != "-") what = what " " gl("dot") " " $7
    if ($5 != "-") what = what " " gl("dot") " " $5
    if ($6 != "-") what = what " " gl("dot") " " $6
    what = what " " gl("dot") " rss " mem($3 + 0)
    print lc($1, 7) " " (c == RUN ? "" : c (fp >= stop ? B : "")) rc(gb(fp), 9) (c == RUN ? "" : e) "  " \
        gauge(stop > 0 ? 100 * fp / stop : 0, CELLS, warn < stop ? 100 * warn / stop : -1, c, DIM, ACC) "  " dcut(what, W - CELLS - 22 < 12 ? 12 : W - CELLS - 22)
}
