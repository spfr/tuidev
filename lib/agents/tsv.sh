# shellcheck shell=bash
# lib/agents/tsv.sh — `agents tsv`, what the SwiftBar plugin
# (configs/swiftbar/agents.10s.sh) reads every refresh.
#
# Uses: config.sh, util.sh (_agents_bg), snapshot.sh (agents_collect,
#   _agents_herdr_health), hcphone.sh (_agents_hc_phone_rows),
#   assess.sh (_agents_with_needs), system.sh, awake.sh, lid.sh, history.sh
#   (_agents_hist_line), report.sh (_agents_insight_line,
#   _agents_tokens_line), mcp.sh (_agents_mcp_load, agents_mcp_tsv), cool.sh
#   (_agents_cool_row), memory.sh (_agents_mem_tsv_row, _agents_mem_mute_rows,
#   _agents_swap_row),
#   palette.sh (_agents_palette_row), glyph.sh (_agents_glyphs_tsv),
#   triage.sh (_agents_waitsum_line),
#   map.sh (_agents_map_tsv), doctor.sh (_agents_health_rows).
# Public: agents_tsv.

# agents_tsv — the palette row (the menu's tints: palette.sh), the glyph rows
# (glyph KIND GLYPH: the mark of each kind of session, from glyph.sh's table;
# none while AGENTS_GLYPHS=off), agents_assess's need/evid rows (so the menu knows an item's verdict when it meets the item),
# each session's triage row, the records (agent, stale, hog, top,
# total, act, herdr, ident, watched, job), then:
#   mcpcfg cli scope name source project  each configured MCP server, while
#     one runs (agents_mcp_tsv: who configured it, for the menu)
#   sys  cpu_pct load1 cores mem_free_pct mem_pressure battery_pct battery_state
#   awake mode pid until · thermal level name · power mode
#   hist state today_cpu_s top_job top_job_cpu_s  (_agents_hist_line)
#   insight view text  today's top insight, while current (_agents_insight_line)
#   tokens total cache_pct  today's tokens and cache hit %, from tokens.today
#   hc state gui mirrors  herdr-core's phone status: down, headless or up
#     (_agents_hc_phone_rows; nothing without herdr-core)
#   waitsum blocked_s fresh_s parked_s  today's waits by class (triage.sh)
#   limit name window pct resets cli age  each CLI limit window not reset yet
#     (limits.tsv: _agents_limits_lines), each followed by its
#   pace elapsed_pct pace left_s gauge  (limits.awk: time used of the window,
#     under, over or "-", the seconds left at this rate, the bar)
#   swap pct used_kib total_kib bar  (while swap is high: memory.sh)
#   denials count top_reason · compacts count  today's, when there are any
#   lid on|off|stale guard_pid until max_secs  (keep-awake with the lid closed)
#   cool state mode soc control rpms low high pressure error starting  (fan
#     control, only with the cooling pack: cool.sh; error is why the mode
#     isn't applied, in the daemon's words, "-" while it is, and "old-daemon"
#     when the daemon predates its status file's proto line and must be
#     rebuilt; starting is each fan's target while the daemon holds it and it
#     has not spun up yet, else "-" (always "-" with an error, or from a
#     daemon older than status proto 3). A row without a field, an older
#     agents', reads as "-")
#   memg state guard_pid warn_kib stop_kib last_epoch last_event last_what
#     last_project last_fp_kib  (the memory guard: memory.sh)
#   mutes count  how many programs' memory warnings are muted; sent with 0
#     too: it tells the menu this agents takes its mute and unmute clicks.
#     Then, for each mute that holds (memory.sh: _agents_mem_mute_rows),
#   mute name level_kib ceil_kib muted_epoch  the program (or "name
#     (script)"), the size it was muted at, the size past which the guard
#     speaks again, and when it was muted
#   health version X.Y.Z LOGIN · health problem NAME TEXT  the installed
#     tuidev, whether SwiftBar starts at login, and what is not working
#     (doctor.sh: _agents_health_rows)
#   conf KEY VALUE  for each setting the menu shows or follows ("-" = empty)
# Built for the menu bar, every few seconds: Herdr is read from its cache
# (never waited on), the keep-awake state is read once, and the machine's
# state is read while the processes are collected (_agents_tsv_machine), and
# the MCP inventory's cache is read once, for the classify pass and the
# mcpcfg rows. Each refresh also feeds the run ledger (agents_collect with
# _AGENTS_FEED, runs.sh), so commands shorter than the minute between
# samples are recorded too.
agents_tsv() {
    local recs state pid="-" mode="off" until=0 sys thermal power lid cool swap key val cores mach _AGENTS_MCP_HAVE=1
    # One clock for the whole refresh: every _agents_now under it reads this.
    local _AGENTS_CLOCK=""
    _agents_now _AGENTS_CLOCK
    _agents_bg 6 _agents_tsv_machine
    _agents_palette_row          # first: the menu tints every row with it
    _agents_glyphs_tsv           # and marks each kind of session
    _agents_awake_prime
    _agents_mcp_load
    if ! recs="$(AGENTS_HERDR_MODE=async _AGENTS_FEED=1 agents_collect)"; then
        _agents_bg_wait mach 6 || true
        return 1
    fi
    _agents_with_needs "$recs"
    [[ "$recs" != *$'\tmcp\t'* ]] || agents_mcp_tsv
    _agents_bg_wait mach 6 || true
    { IFS= read -r sys; IFS= read -r thermal; IFS= read -r power; IFS= read -r lid; IFS= read -r cool; IFS= read -r swap; } <<<"$mach"
    cores="${sys#*$'\t'}"; cores="${cores%%$'\t'*}"
    printf 'sys\t%s\t%s\n' "$(_agents_cpu_pct "$cores" "$recs")" "$sys"
    _agents_awake_now state && read -r pid mode until _ <<<"$state"
    printf 'awake\t%s\t%s\t%s\n' "$mode" "$pid" "$until"
    printf '%s\n%s\n' "$thermal" "$power"
    _agents_hist_line
    _agents_insight_line
    _agents_tokens_line
    _agents_waitsum_line
    # Usage (limits.sh): each CLI's limit windows, today's denials and
    # compactions, from the state files alone.
    _agents_limits_lines
    printf '%s\n' "$lid"
    [[ -z "$cool" ]] || printf '%s\n' "$cool"
    _agents_mem_tsv_row
    _agents_mem_mute_rows
    [[ -z "$swap" ]] || printf '%s\n' "$swap"
    # Herdr: "hhealth server stale" and "hhealth outdated NAME…" while
    # Herdr's server or integrations need an update (an hourly check, never
    # waited on: _agents_herdr_health). Each session's Herdr pane and task
    # title came with the records ("herdr PID PANE TITLE", agents_enrich), and
    # so did each agent row's join key ("ident PID PANE SESSION REXSESSION REXBLOCK").
    _agents_herdr_health
    # "hc STATE GUI MIRRORS": herdr-core's phone status (hcphone.sh), from a
    # cache a background check rewrites; nothing without herdr-core.
    _agents_hc_phone_rows
    # "release INSTALLED LATEST" while a newer tuidev is out (release.sh).
    _agents_release_row
    # "health version X.Y.Z LOGIN", then a "health problem NAME TEXT" for
    # each thing that is not working (doctor.sh): the menu's health line.
    _agents_health_rows
    # The machines board, as the menu last loaded it (map.sh).
    _agents_map_tsv
    for key in AGENTS_BAR_TITLE AGENTS_BAR_SECTIONS AGENTS_BAR_ICON AGENTS_BAR_TOP AGENTS_BAR_REFRESH AGENTS_LID AGENTS_CONF AGENTS_AUTO_REAP AGENTS_MEM_GUARD AGENTS_DESKTOP AGENTS_BAR_LOGIN AGENTS_SERVICE_PATH; do
        val="${!key}"
        printf 'conf\t%s\t%s\n' "$key" "${val:--}"
    done
}

# _agents_tsv_machine — the machine's part of agents_tsv, which nothing in the
# process table changes: agents_system's line (sys without its CPU%), then
# the thermal, power and lid rows, then the cool and swap rows, an empty line
# for one that has nothing to say.
_agents_tsv_machine() {
    local lvl state lpid luntil lmax
    agents_system
    lvl="$(agents_thermal_level)"
    printf 'thermal\t%s\t%s\n' "${lvl:--}" "$(agents_thermal_name "${lvl:--}")"
    printf 'power\t%s\n' "$(agents_powermode)"
    lmax="$(_agents_lid_max)"
    if state="$(agents_lid_state)"; then
        read -r lpid luntil _ <<<"$state"; printf 'lid\ton\t%s\t%s\t%s\n' "$lpid" "$luntil" "$lmax"
    elif agents_lid_stale; then
        printf 'lid\tstale\t-\t0\t%s\n' "$lmax"
    else
        printf 'lid\toff\t-\t0\t%s\n' "$lmax"
    fi
    printf '%s\n' "$(_agents_cool_row)"
    _agents_swap_row
}
