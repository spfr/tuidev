# shellcheck shell=bash
# lib/agents/doctor.sh — `agents doctor`: is what the monitoring pack runs
# actually running, here and now?
#
# Owns: the doctor's probes (ps readable, the sampler's last sample, the
#   memory guard's state, Claude Code's hooks calling this agents, the data
#   and run dirs writable, and on macOS the menu plugin being this install's
#   and SwiftBar starting at login), its repairs (--fix: the sampler's job
#   and the guard restarted through the commands that already do it), its
#   two outputs: lines for you, and rows for `tuidev check` (--tsv); and the
#   menu's health rows (_agents_health_rows: the same probes, the ones that
#   cost nothing, for `agents tsv`).
# Uses: config.sh, util.sh, palette.sh, history.sh (_agents_sample_when,
#   _agents_sample_at, _agents_sampler_line, _AGENTS_SAMPLE_STALE: when a
#   sample is too old is decided there, once), memory.sh
#   (_agents_mem_guard_state, _agents_mem_ps_ok, _agents_mem_unit, agents_mem
#   restart), bar.sh (_agents_bar_app), release.sh (_agents_release_newer).
# Public: agents_doctor, _agents_health_rows.
#
# A row is STATUS<TAB>NAME<TAB>DETAIL<TAB>FIX: STATUS ok, warn, fail or skip
# (the probe can't tell here: a sandbox, a tool that is missing; never a
# failure), FIX the command that repairs it ("" for none). With --fix, a
# repair is a row too: did, would (-n) or failed, NAME, the command. The
# doctor reads files and asks ps, launchd or systemd; only --fix changes
# anything, and only what `agents mem restart` and the sampler's own job do.

_AGENTS_DOCTOR_SAMPLE_LABEL="dev.tuidev.sample"
# Seconds --fix waits for a restarted guard to look again (its heartbeat).
_AGENTS_DOCTOR_WAIT="${_AGENTS_DOCTOR_WAIT:-5}"

_agents_doctor_row() { _AGENTS_DOCTOR_ROWS+="$1"$'\t'"$2"$'\t'"$3"$'\t'"${4:-}"$'\n'; }

# _agents_doctor_sandboxed — inside an agent's sandbox: Codex says so, or ps
# can't read the process table (Claude Code's Seatbelt). Asked once a run.
_agents_doctor_sandboxed() {
    if [[ -z "${_AGENTS_DOCTOR_SBX:-}" ]]; then
        _AGENTS_DOCTOR_SBX=no
        if [[ -n "${CODEX_SANDBOX:-}" ]] || ! _agents_mem_ps_ok; then _AGENTS_DOCTOR_SBX=yes; fi
    fi
    [[ "$_AGENTS_DOCTOR_SBX" == yes ]]
}

_agents_doctor_ps() {
    if _agents_mem_ps_ok; then
        _agents_doctor_row ok ps "the process table can be read"
    else
        _agents_doctor_row skip ps "the process table can't be read from inside a sandbox"
    fi
}

# _agents_doctor_no_systemd — true off macOS when no systemd user manager
# answers here (a container, or a sandbox), REPLY saying why: what the pack
# would run the sampler and the guard with is not there, so their rows say
# skipped. The same test as `tuidev check`'s systemd_ready (health_check.sh
# runs without these modules, and agents without the repo: a mirror, not a
# shared helper). Asked once a probe.
_agents_doctor_no_systemd() {
    REPLY=""
    [[ "$OSTYPE" != darwin* ]] || return 1
    if [[ -z "${_AGENTS_DOCTOR_SD+x}" ]]; then
        _AGENTS_DOCTOR_SD=""
        if ! command -v systemctl >/dev/null 2>&1; then _AGENTS_DOCTOR_SD="systemctl is not here"
        elif ! systemctl --user show-environment >/dev/null 2>&1; then _AGENTS_DOCTOR_SD="no systemd user manager answers here (a container, or a sandbox)"
        fi
    fi
    REPLY="$_AGENTS_DOCTOR_SD"
    [[ -n "$REPLY" ]]
}

# _agents_doctor_has_pack NAME — the install recorded --pack NAME (the
# profile's extra_packs; agents runs without the repo's libs).
_agents_doctor_has_pack() {
    local f="${TUIDEV_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev}/profile" line
    [[ -r "$f" ]] || return 1
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            extra_packs=*|extra_packs:*) line="${line#extra_packs[=:]}"
                                         [[ " $line " != *" $1 "* ]] || return 0 ;;
        esac
    done < "$f"
    return 1
}

# _agents_doctor_sampler_fix — the command that starts the sampler's job
# again: the LaunchAgent (macOS) or the systemd timer (Linux) the monitoring
# pack installed; "" when neither is installed (the pack brings one).
_agents_doctor_sampler_fix() {
    REPLY=""
    if [[ "$OSTYPE" == darwin* ]]; then
        [[ ! -f "$HOME/Library/LaunchAgents/$_AGENTS_DOCTOR_SAMPLE_LABEL.plist" ]] \
            || REPLY="launchctl kickstart -k gui/$UID/$_AGENTS_DOCTOR_SAMPLE_LABEL"
    else
        [[ ! -f "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/tuidev-sample.timer" ]] \
            || REPLY="systemctl --user enable --now tuidev-sample.timer"
    fi
}

# _agents_doctor_sampler NOW — how old the newest sample is, by history.sh's
# own rule (_agents_sampler_line: older than _AGENTS_SAMPLE_STALE, or none).
_agents_doctor_sampler() {
    local now="$1" t age
    if [[ "$AGENTS_HISTORY" != 1 ]]; then
        _agents_doctor_row skip sampler "history is off (AGENTS_HISTORY=0)"
        return 0
    fi
    _agents_sampler_line "$now"
    if [[ -z "$REPLY" ]]; then
        _agents_sample_when; t="$REPLY"
        age=$(( now - t )); (( age >= 0 )) || age=0
        _agents_sample_at "$t" "$now"
        _agents_doctor_row ok sampler "last sample at $REPLY (${age}s ago)"
        return 0
    fi
    local line="$REPLY"
    if [[ "$AGENTS_SAMPLER" == 0 ]]; then
        _agents_doctor_row warn sampler "$line"
        return 0
    fi
    if _agents_doctor_no_systemd; then
        _agents_doctor_row skip sampler "nothing here can run one on a schedule: $REPLY (agents watch samples while it runs)"
        return 0
    fi
    if _agents_no_desktop_login; then
        _agents_doctor_row skip sampler "$_AGENTS_NO_GUI_WHY"
        return 0
    fi
    _agents_doctor_sampler_fix
    _agents_doctor_row fail sampler "$line" "${REPLY:-tuidev install --pack monitoring}"
}

_agents_doctor_guard() {
    local st pid age
    read -r st pid age <<<"$(_agents_mem_guard_state)"
    # No systemd: nothing the pack installs can run the guard here; one run
    # by hand in a tmux pane is still seen (on, stalled).
    if [[ "$st" == stopped || "$st" == none ]] && _agents_doctor_no_systemd; then
        _agents_doctor_row skip "memory guard" "nothing here can run one: $REPLY (agents mem guard in a tmux pane)"
        return 0
    fi
    if [[ "$st" == stalled ]] && _agents_doctor_no_systemd; then
        _agents_doctor_row fail "memory guard" "stalled: pid $pid has not looked for ${age}s" "stop it, then run agents mem guard again where it ran"
        return 0
    fi
    case "$st" in
        on)       _agents_doctor_row ok "memory guard" "on (pid $pid)" ;;
        stalled)  _agents_doctor_row fail "memory guard" "stalled: pid $pid has not looked for ${age}s" "agents mem restart" ;;
        stopped)  if _agents_no_desktop_login; then _agents_doctor_row skip "memory guard" "$_AGENTS_NO_GUI_WHY"
                  else _agents_doctor_row fail "memory guard" "installed, but no guard runs" "agents mem restart"; fi ;;
        off)      _agents_doctor_row skip "memory guard" "off (AGENTS_MEM_GUARD=off)" ;;
        unknown)  _agents_doctor_row skip "memory guard" "the process table can't be read from inside a sandbox" ;;
        *)        _agents_doctor_row warn "memory guard" "nothing runs one here ($(_agents_mem_unit) is not installed)" "tuidev install --pack monitoring" ;;
    esac
}

# _agents_doctor_hooks — Claude Code's hooks and status line that call
# ~/.local/bin/agents, and whether that is this agents. Read with jq, never
# written.
_agents_doctor_hooks() {
    local f="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" n bin="$HOME/.local/bin/agents"
    local t="~"; local shown="${f/#"$HOME"/$t}"
    if ! command -v jq >/dev/null 2>&1; then _agents_doctor_row skip hooks "jq is not installed"; return 0; fi
    if [[ ! -e "$f" ]]; then _agents_doctor_row skip hooks "no $shown"; return 0; fi
    if [[ ! -r "$f" ]]; then _agents_doctor_row skip hooks "$shown can't be read here"; return 0; fi
    n="$(jq -r '[((.hooks // {}) | .. | objects | .command? | strings), (.statusLine.command? | strings)]
                | map(select(test("local/bin/agents"))) | length' "$f" 2>/dev/null)"
    if [[ ! "$n" =~ ^[0-9]+$ ]]; then
        _agents_doctor_row warn hooks "$shown is not valid JSON" "jq . $shown"
    elif [[ "$n" == 0 ]] && ! _agents_doctor_has_pack ai-clis; then
        # The hooks are the ai-clis pack's: nothing to judge without it.
        _agents_doctor_row skip hooks "Claude Code's hooks come with --pack ai-clis (tuidev install --pack ai-clis adds them)"
    elif [[ "$n" == 0 ]]; then
        _agents_doctor_row warn hooks "no hook or status line in $shown calls agents" "tuidev update --configs"
    elif [[ ! -x "$bin" ]]; then
        _agents_doctor_row fail hooks "$n command(s) in $shown call ~/.local/bin/agents, which is not there" "tuidev install --pack monitoring"
    elif [[ "$bin" -ef "$AGENTS_PATH" ]]; then
        _agents_doctor_row ok hooks "$n command(s) in $shown (hooks, status line) call this agents"
    else
        _agents_doctor_row warn hooks "$n command(s) in $shown call ~/.local/bin/agents, not this one ($AGENTS_PATH)"
    fi
}

# _agents_doctor_dirs — the data and run dirs can be written (or made). A
# sandbox says no to every write outside the project, so there it is skipped.
_agents_doctor_dirs() {
    local d e bad="" t="~"
    for d in "$AGENTS_DATA_DIR" "$AGENTS_RUN_DIR"; do
        e="$d"
        while [[ -n "$e" && ! -e "$e" ]]; do e="${e%/*}"; done
        if [[ -z "$e" || ! -d "$e" || ! -w "$e" || ! -x "$e" ]]; then bad+="${bad:+, }${d/#"$HOME"/$t}"; fi
    done
    if [[ -z "$bad" ]]; then
        _agents_doctor_row ok dirs "the data and run dirs can be written"
    elif _agents_doctor_sandboxed; then
        _agents_doctor_row skip dirs "can't be told from inside a sandbox"
    else
        _agents_doctor_row fail dirs "not writable: $bad" "ls -ld $bad   (they must be yours)"
    fi
}

# --- The menu bar (macOS): the plugin and SwiftBar at login -------------------
# Two things the monitoring pack sets up for the menu, each told from files
# alone (the menu asks on every refresh, through _agents_health_rows):
#   $TUIDEV_STATE_DIR/bar.plugin   "VERSION<TAB>PATH": the tuidev version the
#       pack installed the plugin from, and where it put it
#   ~/Library/LaunchAgents/dev.tuidev.swiftbar.plist   the job that starts
#       SwiftBar at login (`agents bar start --login`)
_AGENTS_DOCTOR_LOGIN_LABEL="dev.tuidev.swiftbar"

# _agents_plugin_state — REPLY: what the pack's record says about the menu
# plugin: none (no record: not macOS, no pack, or a pack from before it
# kept one), missing (the file it names is gone), old (installed from an older
# tuidev than the one installed now: REPLY_VER), other (SwiftBar runs
# a copy at another path: AGENTS_BAR_SELF, which the plugin sets under
# SwiftBar) or ok. REPLY_PATH is the recorded path.
_agents_plugin_state() {
    local dir="${TUIDEV_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev}" v="" p="" have=""
    REPLY=none REPLY_VER="" REPLY_PATH=""
    { IFS=$'\t' read -r v p < "$dir/bar.plugin"; } 2>/dev/null || true
    [[ -n "$p" ]] || return 0
    REPLY_VER="$v" REPLY_PATH="$p"
    if [[ ! -f "$p" ]]; then REPLY=missing; return 0; fi
    { IFS=$' \t\n' read -r have < "$dir/version"; } 2>/dev/null || true
    # Older only: an install in progress has placed the new plugin and writes
    # the version last, and that is not a fault.
    if _agents_release_newer "$have" "$v"; then REPLY=old; return 0; fi
    if [[ -n "${AGENTS_BAR_SELF:-}" && ! "$AGENTS_BAR_SELF" -ef "$p" ]]; then REPLY=other; return 0; fi
    REPLY=ok
}

# _agents_login_state — REPLY: does SwiftBar start at login: on (the pack's
# LaunchAgent is installed), off (AGENTS_BAR_LOGIN=0: your choice), missing
# (SwiftBar is installed and nothing of tuidev's starts it), or "-" (not
# macOS, or no SwiftBar here). SwiftBar's own "Launch at login" switch lives
# in macOS's background-items database, which cannot be read without admin
# rights: it is not looked at.
_agents_login_state() {
    REPLY=-
    [[ "${OSTYPE:-}" == darwin* ]] || return 0
    if [[ "$AGENTS_BAR_LOGIN" == 0 ]]; then REPLY=off
    elif [[ -f "$HOME/Library/LaunchAgents/$_AGENTS_DOCTOR_LOGIN_LABEL.plist" ]]; then REPLY=on
    elif _agents_bar_app; then REPLY=missing; fi
}

_agents_doctor_menu() {
    local t="~" p
    [[ "${OSTYPE:-}" == darwin* ]] || return 0
    _agents_plugin_state; p="${REPLY_PATH/#"$HOME"/$t}"
    case "$REPLY" in
        ok)      _agents_doctor_row ok "menu plugin" "tuidev ${REPLY_VER:-?}'s, at $p" ;;
        missing) _agents_doctor_row fail "menu plugin" "not at $p, where the pack put it" "tuidev update --configs" ;;
        old)     _agents_doctor_row warn "menu plugin" "installed from tuidev $REPLY_VER, older than the tuidev installed now" "tuidev update --configs" ;;
        other)   _agents_doctor_row warn "menu plugin" "SwiftBar runs another copy (${AGENTS_BAR_SELF/#"$HOME"/$t}), not the one at $p" "tuidev update --configs" ;;
    esac
    _agents_login_state
    case "$REPLY" in
        on)      _agents_doctor_row ok "menu at login" "SwiftBar starts at login ($_AGENTS_DOCTOR_LOGIN_LABEL)" ;;
        off)     _agents_doctor_row skip "menu at login" "tuidev does not start SwiftBar at login (AGENTS_BAR_LOGIN=0)" ;;
        missing) _agents_doctor_row warn "menu at login" "nothing of tuidev's starts SwiftBar at login" "tuidev update --configs" ;;
    esac
}

# _agents_health_hooks — REPLY: one line when Claude Code's hooks do not
# call agents and `tuidev update --configs` repairs it (the hooks row: warn
# or fail, with that fix), else empty. The row costs a jq, so its answer is kept
# in $AGENTS_RUN_DIR/health.hooks ("EPOCH<TAB>ok|bad") for an hour, and
# asked again sooner only when settings.json is newer than the answer.
_agents_health_hooks() {
    local f="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/settings.json" c="$AGENTS_RUN_DIR/health.hooks"
    local at="" st="" now rows fix
    _agents_now now
    if [[ -r "$c" && ( ! -e "$f" || "$c" -nt "$f" ) ]]; then
        { IFS=$'\t' read -r at st < "$c"; } 2>/dev/null || true
    fi
    if [[ ! "$at" =~ ^[0-9]+$ || $at -gt $now || $((now - at)) -ge 3600 || ( "$st" != ok && "$st" != bad ) ]]; then
        rows="${_AGENTS_DOCTOR_ROWS-}"; _AGENTS_DOCTOR_ROWS=""
        _agents_doctor_hooks
        IFS=$'\t' read -r st _ _ fix <<<"$_AGENTS_DOCTOR_ROWS"
        _AGENTS_DOCTOR_ROWS="$rows"
        # Only what the menu's click repairs: a settings.json that is not
        # JSON, or hooks that call another copy, are the doctor's to explain.
        if [[ ( "$st" == warn || "$st" == fail ) && "$fix" == "tuidev update --configs" ]]; then st=bad; else st=ok; fi
        { printf '%s\t%s\n' "$now" "$st" > "$c"; } 2>/dev/null || true
    fi
    REPLY=""
    [[ "$st" != bad ]] || REPLY="Claude Code's hooks do not call agents"
}

# _agents_health_rows — `agents tsv`: the menu's health line.
#   health version X.Y.Z LOGIN   the installed tuidev ("-" when none is
#       recorded) and _agents_login_state's word
#   health problem NAME TEXT     one for each thing that is not working, the
#       first the one the menu shows: sampler (no sample lately), hooks,
#       plugin, login. NAME picks the menu's repair; TEXT is for people.
# The memory guard is not here: the menu has its state in the memg row.
# Builtins and file tests only, but for the hooks' answer once an hour.
_agents_health_rows() {
    local have="" now login
    { IFS=$' \t\n' read -r have < "${TUIDEV_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/tuidev}/version"; } 2>/dev/null || true
    [[ "$have" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || have=-
    _agents_login_state; login="$REPLY"
    printf 'health\tversion\t%s\t%s\n' "$have" "$login"
    if [[ "$AGENTS_SAMPLER" != 0 ]]; then
        _agents_now now
        _agents_sampler_line "$now"
        [[ -z "$REPLY" ]] || printf 'health\tproblem\tsampler\t%s\n' "no sample in the last 10 minutes"
    fi
    _agents_health_hooks
    [[ -z "$REPLY" ]] || printf 'health\tproblem\thooks\t%s\n' "$REPLY"
    _agents_plugin_state
    case "$REPLY" in
        missing) printf 'health\tproblem\tplugin\t%s\n' "the menu plugin tuidev installed is gone" ;;
        old)     printf 'health\tproblem\tplugin\t%s\n' "this menu is from the older tuidev $REPLY_VER" ;;
        other)   printf 'health\tproblem\tplugin\t%s\n' "SwiftBar runs another copy of this menu" ;;
    esac
    [[ "$login" != missing ]] || printf 'health\tproblem\tlogin\t%s\n' "SwiftBar does not start at login"
}

_agents_doctor_probe() {
    local now
    _AGENTS_DOCTOR_ROWS=""
    unset _AGENTS_DOCTOR_SD
    _agents_now now
    _agents_doctor_ps
    _agents_doctor_sampler "$now"
    _agents_doctor_guard
    _agents_doctor_hooks
    _agents_doctor_dirs
    _agents_doctor_menu
}

# _agents_doctor_restart_sampler — the sampler's job started again, then one
# sample taken now (the job's first run races the re-probe).
_agents_doctor_restart_sampler() {
    if [[ "$OSTYPE" == darwin* ]]; then
        launchctl bootstrap "gui/$UID" "$HOME/Library/LaunchAgents/$_AGENTS_DOCTOR_SAMPLE_LABEL.plist" 2>/dev/null || true
        launchctl kickstart -k "gui/$UID/$_AGENTS_DOCTOR_SAMPLE_LABEL" || return 1
    else
        systemctl --user enable --now tuidev-sample.timer || return 1
    fi
    "${BASH:-bash}" "$AGENTS_PATH" sample >/dev/null 2>&1 || true
}

# _agents_doctor_restart_guard — agents mem restart, then up to
# _AGENTS_DOCTOR_WAIT seconds for the new guard to take its lock.
_agents_doctor_restart_guard() {
    local i=0 st
    agents_mem restart >/dev/null || return 1
    while (( i < _AGENTS_DOCTOR_WAIT * 4 )); do
        read -r st _ <<<"$(_agents_mem_guard_state)"
        [[ "$st" != on ]] || return 0
        sleep 0.25
        i=$((i + 1))
    done
    return 0
}

# _agents_doctor_repair — each failing row the doctor can repair: run (or,
# with -n, name) its command, as a did/would/failed row.
_agents_doctor_repair() {
    local status name detail fix fn acts=""
    while IFS=$'\t' read -r status name detail fix; do
        [[ "$status" == fail && -n "$fix" ]] || continue
        case "$name" in
            sampler)        [[ "$fix" == launchctl* || "$fix" == systemctl* ]] || continue
                            fn=_agents_doctor_restart_sampler ;;
            "memory guard") [[ "$fix" == "agents mem restart" ]] || continue
                            fn=_agents_doctor_restart_guard ;;
            *)              continue ;;
        esac
        if [[ "$AGENTS_DRY_RUN" == true ]]; then
            acts+="would"$'\t'"$name"$'\t'"$fix"$'\t'$'\n'
        elif "$fn"; then
            acts+="did"$'\t'"$name"$'\t'"$fix"$'\t'$'\n'
        else
            acts+="failed"$'\t'"$name"$'\t'"$fix"$'\t'$'\n'
        fi
    done <<<"$_AGENTS_DOCTOR_ROWS"
    REPLY="$acts"
}

# _agents_doctor_print ROWS — the rows for a person: a mark, the name, the
# detail, and the fix under it.
_agents_doctor_print() {
    local status name detail fix mark
    while IFS=$'\t' read -r status name detail fix; do
        [[ -n "$status" ]] || continue
        case "$status" in
            ok)     mark="${C_DONE}✓${C_0}" ;;
            warn)   mark="${C_WARN}⚠${C_0}" ;;
            fail)   mark="${C_NEED}✗${C_0}" ;;
            skip)   mark="${C_DIM}-${C_0}"; detail="skipped: $detail" ;;
            did)    mark="${C_ACC}>${C_0}"; detail="ran: $detail" ;;
            would)  mark="${C_ACC}>${C_0}"; detail="would run: $detail" ;;
            failed) mark="${C_NEED}>${C_0}"; detail="failed: $detail" ;;
            *)      continue ;;
        esac
        printf '%s %-13s %s\n' "$mark" "$name" "$detail"
        [[ -z "$fix" || "$status" == ok || "$status" == skip ]] || printf '  %s%-13s fix: %s%s\n' "$C_DIM" "" "$fix" "$C_0"
    done <<<"$1"
}

# agents_doctor [--fix] [-n] [--tsv] — exit 0 when nothing failed, 1 when a
# probe still fails (after --fix: once repaired and probed again), 2 usage.
agents_doctor() {
    local a fix=false tsv=false acts=""
    for a in "$@"; do
        case "$a" in
            --fix)        fix=true ;;
            -n|--dry-run) AGENTS_DRY_RUN=true ;;
            --tsv)        tsv=true ;;
            *) echo "usage: agents doctor [--fix [-n]] [--tsv]" >&2; return 2 ;;
        esac
    done
    _agents_doctor_probe
    if [[ "$fix" == true ]]; then
        _agents_doctor_repair; acts="$REPLY"
        # Probed again only when something ran.
        [[ "$acts" != *did$'\t'* && "$acts" != *failed$'\t'* ]] || _agents_doctor_probe
    fi
    if [[ "$tsv" == true ]]; then
        printf '%s%s' "$acts" "$_AGENTS_DOCTOR_ROWS"
    else
        [[ -z "$acts" ]] || _agents_doctor_print "$acts"
        _agents_doctor_print "$_AGENTS_DOCTOR_ROWS"
    fi
    [[ "$_AGENTS_DOCTOR_ROWS" != fail$'\t'* && "$_AGENTS_DOCTOR_ROWS" != *$'\n'fail$'\t'* ]]
}
