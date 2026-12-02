# shellcheck shell=bash
# lib/agents/desktop.sh — watch-only monitoring of local desktop agent apps.
#
# Desktop apps (Codex Desktop, Antigravity IDE) run conversations inside a
# single app process rather than per-session terminal panes. This module reads
# their local state read-only and emits 11-column `desk` records:
#   desk  KEY  KIND  APP  STATUS  SINCE  UPDATED  CWD  PROJECT  TITLE  LABEL
# Claude Desktop Code sessions spawn normal `claude` trees under Claude.app
# and are already reported as `agent` rows.
#
# Uses: config.sh (AGENTS_DESKTOP, AGENTS_PARKED_MIN, AGENTS_RUN_DIR), util.sh
#   (_agents_now, _agents_strftime, _agents_awk, _agents_replace, _agents_timeout).
# Public: _agents_desktop_rows, _agents_desktop_cwd.
#
# desk-codex.cache (its first line is $_AGENTS_DESKTOP_CACHE_V), one line per
# rollout: PATH MTIME SIZE SKIP ID CWD PROJ TURN TURN_START TURN_END PROMPT.
# SKIP is awk/desktop_codex.awk's: 0 a desktop thread; 1 not one, for good;
# 2 not known yet (no whole session_meta line), kept only while the file's
# mtime and size stay as they were.

_AGENTS_DESKTOP_WINDOW=86400
_AGENTS_DESKTOP_REVIEW_S=1800
_AGENTS_DESKTOP_MAX=32
_AGENTS_DESKTOP_CODEX_QUIET=300
_AGENTS_DESKTOP_AGY_MAX_WAL=67108864
_AGENTS_DESKTOP_AGY_MAX_STEP_WAL=33554432
_AGENTS_DESKTOP_AGY_STEP_BUDGET=8
_AGENTS_DESKTOP_CACHE_V='#v3'
_AGENTS_DESKTOP_SNAP_STALE=300

# _agents_desktop_review_s — effective recency window (seconds) for finished/idle
# desktop conversations before they leave monitoring (never placed in Parked).
_agents_desktop_review_s() {
    local r="$_AGENTS_DESKTOP_REVIEW_S" p=$(( ${AGENTS_PARKED_MIN:-60} * 60 ))
    [[ $p -gt 0 && $p -lt $r ]] && r="$p"
    printf '%s\n' "$r"
}

# _agents_stat_mz PATH... — "mtime<TAB>size<TAB>path" lines, one stat call.
_agents_stat_mz() {
    [[ $# -gt 0 ]] || return 0
    if [[ "${OSTYPE:-}" == darwin* ]]; then
        LC_ALL=C /usr/bin/stat -f '%m%t%z%t%N' -- "$@" 2>/dev/null
    else
        LC_ALL=C stat -c '%Y	%s	%n' -- "$@" 2>/dev/null
    fi
    return 0
}

# _agents_db_stamp DB MAX_WAL — print "size:mtime:wal_size:wal_mtime" for DB
# and its optional -wal; returns 1 if DB is missing/not a regular file or WAL
# exceeds MAX_WAL.
_agents_db_stamp() {
    local db="$1" max_wal="$2" wal="${1}-wal" files=("$1") m s p
    local dm=0 ds=0 wm=0 ws=0
    [[ -f "$db" && ! -L "$db" ]] || return 1
    [[ ! -e "$wal" ]] || { [[ -f "$wal" && ! -L "$wal" ]] && files+=("$wal"); }
    while IFS=$'\t' read -r m s p; do
        [[ "$m" =~ ^[0-9]+$ && "$s" =~ ^[0-9]+$ ]] || continue
        if [[ "$p" == "$db" ]]; then dm="$m"; ds="$s"
        elif [[ "$p" == "$wal" ]]; then wm="$m"; ws="$s"
        fi
    done < <(_agents_stat_mz "${files[@]}")
    [[ $ds -gt 0 ]] || return 1
    [[ $ws -le $max_wal ]] || return 1
    printf '%s:%s:%s:%s\n' "$ds" "$dm" "$ws" "$wm"
}

# _agents_sqlite_snap DB MAX_WAL QUERY — query a lock-free snapshot copy of DB
# (and its -wal) in a private temp dir under the run dir; returns 2 if DB/WAL
# changed mid-copy. The copy holds private conversations, so it never
# outlives the query: it is made and read in a subshell whose EXIT trap
# removes it, also when a signal ends the scan (the subshell's own traps, so
# the caller's stay). A kill -9 leaves one for _agents_sqlsnap_sweep.
_agents_sqlite_snap() {
    local db="$1" max_wal="$2" query="$3" wal="${1}-wal"
    local before after rc=0
    before="$(_agents_db_stamp "$db" "$max_wal")" || return 1
    [[ -d "$AGENTS_RUN_DIR" ]] || mkdir -p "$AGENTS_RUN_DIR" 2>/dev/null || return 1
    (
        # _AGENTS_SNAP is the subshell's global, not a local of this function:
        # bash 3.2 runs an EXIT trap in $( ) after the function's locals are gone.
        _AGENTS_SNAP=""
        trap '[[ -z "$_AGENTS_SNAP" ]] || rm -rf "$_AGENTS_SNAP"' EXIT
        trap 'exit 1' INT TERM HUP
        _AGENTS_SNAP="$(mktemp -d "${AGENTS_RUN_DIR%/}/sqlsnap.XXXXXX" 2>/dev/null)" || exit 1
        cp "$db" "$_AGENTS_SNAP/db.sqlite" 2>/dev/null || exit 1
        if [[ -f "$wal" && ! -L "$wal" ]]; then
            cp "$wal" "$_AGENTS_SNAP/db.sqlite-wal" 2>/dev/null || exit 1
        fi
        after="$(_agents_db_stamp "$db" "$max_wal")" || exit 2
        [[ "$after" == "$before" ]] || exit 2
        _agents_timeout 2 sqlite3 -init /dev/null -batch -noheader -list -separator $'\t' \
            "$_AGENTS_SNAP/db.sqlite" "PRAGMA query_only=ON; $query" 2>/dev/null || rc=$?
        exit "$rc"
    )
}

# _agents_sqlsnap_sweep NOW — remove the snapshot dirs a killed scan left in the
# run dir: those older than _AGENTS_DESKTOP_SNAP_STALE (a live one lasts a
# few seconds). One glob, and a stat only when it matched.
_agents_sqlsnap_sweep() {
    local now="$1" m _s p
    [[ -n "${AGENTS_RUN_DIR:-}" ]] || return 0
    local dirs=("${AGENTS_RUN_DIR%/}"/sqlsnap.*)
    [[ -e "${dirs[0]}" || -L "${dirs[0]}" ]] || return 0     # no match: the pattern itself
    while IFS=$'\t' read -r m _s p; do
        [[ "$m" =~ ^[0-9]+$ && $((now - m)) -ge $_AGENTS_DESKTOP_SNAP_STALE ]] || continue
        [[ "$p" == "${AGENTS_RUN_DIR%/}"/sqlsnap.* && -d "$p" && ! -L "$p" ]] || continue
        rm -rf -- "$p" 2>/dev/null || true
    done < <(_agents_stat_mz "${dirs[@]}")
    return 0
}

# _agents_codex_thread_id PATH — extract thread UUID from rollout filename.
_agents_codex_thread_id() {
    local b="${1##*/}"
    b="${b%.jsonl}"
    if [[ "$b" =~ ([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})$ ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
        return 0
    fi
    b="${b#rollout-}"
    b="${b//[!A-Za-z0-9_-]/_}"
    printf '%s\n' "${b:0:64}"
}

# _agents_codex_parse_file PATH SIZE — run awk/desktop_codex.awk on one rollout.
_agents_codex_parse_file() {
    local path="$1" size="$2" tid trunc=0
    tid="$(_agents_codex_thread_id "$path")"
    if [[ $size -le 524288 ]]; then
        HOME="$HOME" _agents_awk "lib_proc desktop_codex" -v tid="$tid" -v trunc=0 < "$path"
    else
        trunc=1
        { head -c 524288 "$path"; printf '\n__TUIDEV_TAIL__\n'; tail -c 262144 "$path"; } \
            | HOME="$HOME" _agents_awk "lib_proc desktop_codex" -v tid="$tid" -v trunc="$trunc"
    fi
}

# _agents_desktop_codex NOW LIVE_CODEX_CWDS — emit `desk` rows for Codex Desktop.
_agents_desktop_codex() {
    local now="$1" live_cwds="$2" root="${CODEX_HOME:-$HOME/.codex}/sessions"
    [[ -d "$root" ]] || return 0
    local cache="$AGENTS_RUN_DIR/desk-codex.cache" sweep="$AGENTS_RUN_DIR/desk-codex.sweep"
    local d_today d_yest d f path mtime size skip id cwd proj turn tstart tend prompt
    local candidates=() seen=$'\n' sage=999999 review_s first_line="" cache_ok=0
    review_s="$(_agents_desktop_review_s)"
    if [[ -r "$cache" ]]; then
        IFS= read -r first_line < "$cache" 2>/dev/null || true
        [[ "$first_line" == "$_AGENTS_DESKTOP_CACHE_V" ]] && cache_ok=1
    fi
    _agents_strftime d_today '%Y/%m/%d' "$now"
    _agents_strftime d_yest '%Y/%m/%d' "$((now - 86400))"
    for d in "$root/$d_today" "$root/$d_yest"; do
        [[ -d "$d" ]] || continue
        for f in "$d"/rollout-*.jsonl; do
            [[ -f "$f" && ! -L "$f" ]] || continue
            [[ "$seen" == *$'\n'"$f"$'\n'* ]] && continue
            seen+="$f"$'\n'
            candidates+=("$f")
        done
    done
    if [[ $cache_ok -eq 1 && -r "$sweep" ]]; then
        _agents_stamp_age sage "$sweep" "$now"
    fi
    if [[ $sage -ge 60 ]]; then
        if [[ -d "$AGENTS_RUN_DIR" ]]; then
            _agents_replace "$sweep" "$now" 2>/dev/null || true
        fi
        while IFS= read -r f; do
            [[ -f "$f" && ! -L "$f" ]] || continue
            [[ "$seen" == *$'\n'"$f"$'\n'* ]] && continue
            seen+="$f"$'\n'
            candidates+=("$f")
        done < <(
            if [[ -n "${AGENTS_TESTING:-}" ]]; then
                find "$root" -type f -name 'rollout-*.jsonl' 2>/dev/null
            else
                find "$root" -type f -name 'rollout-*.jsonl' -mtime -2 2>/dev/null
            fi
        )
    fi
    # Read prior cache (line-by-line, bash 3.2 safe). Only a cache of this version is reused.
    local c_lines="" c_lines_n=$'\n'
    if [[ $cache_ok -eq 1 && -r "$cache" ]]; then
        while IFS=$'\t' read -r path mtime size skip id cwd proj turn tstart tend prompt; do
            [[ -n "$path" && "$path" != "$_AGENTS_DESKTOP_CACHE_V" ]] || continue
            c_lines+="$path"$'\t'"$mtime"$'\t'"$size"$'\t'"$skip"$'\t'"$id"$'\t'"$cwd"$'\t'"$proj"$'\t'"$turn"$'\t'"$tstart"$'\t'"$tend"$'\t'"$prompt"$'\n'
            if [[ -f "$path" && ! -L "$path" && "$seen" != *$'\n'"$path"$'\n'* ]]; then
                seen+="$path"$'\n'
                candidates+=("$path")
            fi
        done < "$cache"
    fi
    c_lines_n=$'\n'"$c_lines"
    [[ ${#candidates[@]} -gt 0 ]] || return 0

    local cutoff=$((now - _AGENTS_DESKTOP_WINDOW))
    local recent=""
    while IFS=$'\t' read -r mtime size path; do
        [[ "$mtime" =~ ^[0-9]+$ && "$size" =~ ^[0-9]+$ ]] || continue
        [[ $mtime -ge $cutoff ]] || continue
        recent+="$mtime"$'\t'"$size"$'\t'"$path"$'\n'
    done < <(_agents_stat_mz "${candidates[@]}" | sort -t $'\t' -k1,1nr)
    [[ -n "$recent" ]] || {
        [[ ! -f "$cache" ]] || _agents_replace "$cache" "$_AGENTS_DESKTOP_CACHE_V" 2>/dev/null || true
        return 0
    }

    local new_cache="$_AGENTS_DESKTOP_CACHE_V"$'\n' emit_rows="" n_emitted=0
    local cmtime csize cskip cid ccwd cproj cturn ctstart ctend cprompt parsed
    local st since upd lbl
    while IFS=$'\t' read -r mtime size path; do
        [[ -n "$path" ]] || continue
        cmtime=""; csize=""; cskip=""; cid=""; ccwd=""; cproj=""; cturn=""; ctstart=""; ctend=""; cprompt=""
        # Lookup in c_lines_n using exact line-start match.
        local hit=""
        if [[ "$c_lines_n" == *$'\n'"$path"$'\t'* ]]; then
            hit="${c_lines_n#*$'\n'"$path"$'\t'}"
            hit="${hit%%$'\n'*}"
            IFS=$'\t' read -r cmtime csize cskip cid ccwd cproj cturn ctstart ctend cprompt <<<"$hit"
        fi
        # Not a desktop thread: for good when its session_meta line said so
        # (1); while that line is missing or half written (2), only until the
        # file changes, or a rollout first seen mid-write would stay hidden.
        if [[ -n "$cid" && ( "$cskip" == 1 || ( "$cskip" == 2 && "$cmtime" == "$mtime" && "$csize" == "$size" ) ) ]]; then
            new_cache+="$path"$'\t'"$mtime"$'\t'"$size"$'\t'"$cskip"$'\t'"$cid"$'\t-\t-\tunknown\t0\t0\t-\n'
            continue
        fi
        if [[ "$cmtime" == "$mtime" && "$csize" == "$size" && -n "$cid" && -n "$cproj" ]]; then
            skip="$cskip"; id="$cid"; cwd="$ccwd"; proj="$cproj"; turn="$cturn"; tstart="$ctstart"; tend="$ctend"; prompt="$cprompt"
        else
            parsed="$(_agents_codex_parse_file "$path" "$size")"
            IFS=$'\t' read -r skip id cwd proj turn tstart tend prompt <<<"$parsed"
            [[ -n "$id" ]] || continue
        fi
        new_cache+="$path"$'\t'"$mtime"$'\t'"$size"$'\t'"$skip"$'\t'"$id"$'\t'"$cwd"$'\t'"$proj"$'\t'"$turn"$'\t'"$tstart"$'\t'"$tend"$'\t'"$prompt"$'\n'
        [[ "$skip" == 0 ]] || continue
        [[ $n_emitted -lt $_AGENTS_DESKTOP_MAX ]] || continue
        if [[ -n "$cwd" && "$cwd" != - && -n "$live_cwds" && $'\n'"$live_cwds"$'\n' == *$'\n'"$cwd"$'\n'* ]]; then
            continue
        fi
        upd="$mtime"
        case "$turn" in
            open)
                if [[ $((now - mtime)) -lt $_AGENTS_DESKTOP_CODEX_QUIET ]]; then
                    st=working; since="${tstart:-0}"; [[ $since -gt 0 ]] || since="$mtime"; lbl=working
                elif [[ $((now - mtime)) -lt $review_s ]]; then
                    st=unknown; since="$mtime"; lbl=quiet
                else
                    continue
                fi ;;
            done)
                since="${tend:-0}"; [[ $since -gt 0 ]] || since="$mtime"
                [[ $tend -gt 0 && $tend -lt $mtime ]] && upd="$tend"
                [[ $((now - since)) -lt $review_s ]] || continue
                st="done"; lbl="done" ;;
            aborted)
                continue ;;
            *)
                [[ $((now - mtime)) -lt $_AGENTS_DESKTOP_CODEX_QUIET ]] || continue
                st=unknown; since="$mtime"; lbl="no signal" ;;
        esac
        [[ -n "$proj" ]] || proj="-"
        [[ -n "$prompt" && "$prompt" != - ]] || prompt="Codex Desktop conversation"
        emit_rows+="desk"$'\t'"codex:$id"$'\t'"codex"$'\t'"Codex"$'\t'"$st"$'\t'"$since"$'\t'"$upd"$'\t'"$cwd"$'\t'"$proj"$'\t'"$prompt"$'\t'"$lbl"$'\n'
        n_emitted=$((n_emitted + 1))
    done <<<"$recent"

    if [[ -d "$AGENTS_RUN_DIR" ]]; then
        _agents_replace "$cache" "${new_cache%$'\n'}" 2>/dev/null || true
    fi
    printf '%s' "$emit_rows"
}

# _agents_desktop_antigravity NOW — emit `desk` rows for Antigravity Desktop.
_agents_desktop_antigravity() {
    local now="$1" dir="${AGENTS_ANTIGRAVITY_DIR:-$HOME/.gemini/antigravity}"
    local db="$dir/conversation_summaries.db"
    [[ -f "$db" && ! -L "$db" ]] || return 0
    command -v sqlite3 >/dev/null 2>&1 || return 0

    local stamp_file="$AGENTS_RUN_DIR/desk-agy.stamp"
    local sum_file="$AGENTS_RUN_DIR/desk-agy.summaries"
    local steps_file="$AGENTS_RUN_DIR/desk-agy.steps"
    local cur_stamp="" prev_stamp="" summaries="" raw rc=0

    cur_stamp="$(_agents_db_stamp "$db" "$_AGENTS_DESKTOP_AGY_MAX_WAL")" || return 0
    [[ -r "$stamp_file" ]] && read -r prev_stamp < "$stamp_file" 2>/dev/null || true

    if [[ "$cur_stamp" == "$prev_stamp" && -r "$sum_file" ]]; then
        summaries="$(<"$sum_file")"
    else
        local sql="SELECT conversation_id,
            replace(replace(replace(COALESCE(NULLIF(trim(title), ''), preview, ''), char(9), ' '), char(10), ' '), char(13), ' '),
            replace(replace(replace(COALESCE(workspace_uris, ''), char(9), ' '), char(10), ' '), char(13), ' '),
            COALESCE(status, ''),
            CAST(COALESCE(not_fully_idle, 0) AS INTEGER),
            CAST(COALESCE(last_modified_time, '') AS TEXT),
            CAST(COALESCE(last_user_input_time, '') AS TEXT),
            max(CAST(COALESCE(last_user_input_step_index, 0) AS INTEGER), 0)
            FROM conversation_summaries
            WHERE parent_conversation_id = '' AND nesting_depth = 0 AND CAST(killed AS INTEGER) = 0
              AND app_data_dir IN ('', 'antigravity')
            ORDER BY last_modified_time DESC LIMIT 64;"
        raw="$(_agents_sqlite_snap "$db" "$_AGENTS_DESKTOP_AGY_MAX_WAL" "$sql")" || rc=$?
        if [[ $rc -eq 0 ]]; then
            summaries="$raw"
            if [[ -d "$AGENTS_RUN_DIR" ]]; then
                _agents_replace "$sum_file" "$summaries" 2>/dev/null || true
                _agents_replace "$stamp_file" "$cur_stamp" 2>/dev/null || true
            fi
        elif [[ $rc -eq 2 && -r "$sum_file" ]]; then
            summaries="$(<"$sum_file")"
        else
            return 0
        fi
    fi
    [[ -n "$summaries" ]] || return 0

    local sum_feed="" line
    while IFS= read -r line; do
        [[ -n "$line" ]] && sum_feed+="sum"$'\t'"$line"$'\n'
    done <<<"$summaries"

    local cands
    cands="$(printf '%s' "$sum_feed" | HOME="$HOME" _agents_awk "lib_proc desktop_agy" -v now="$now" -v win="$_AGENTS_DESKTOP_WINDOW" -v lim="$_AGENTS_DESKTOP_MAX" -v mode=candidates)"
    [[ -n "$cands" ]] || return 0

    local old_steps="" old_steps_n=$'\n' new_steps="" step_feed=""
    if [[ -r "$steps_file" ]]; then
        old_steps="$(<"$steps_file")"
        old_steps_n=$'\n'"$old_steps"
    fi

    local id asked_step conv_db conv_stamp old_line o_stamp o_step o_wait fresh=0 wres wrc
    while IFS=$'\t' read -r id asked_step; do
        [[ "$id" =~ ^[0-9a-fA-F-]{8,64}$ && "$asked_step" =~ ^[0-9]+$ ]] || continue
        conv_db="$dir/conversations/$id.db"
        conv_stamp="$(_agents_db_stamp "$conv_db" "$_AGENTS_DESKTOP_AGY_MAX_STEP_WAL")" || continue
        o_stamp=""; o_step=""; o_wait=0
        if [[ "$old_steps_n" == *$'\n'"$id"$'\t'* ]]; then
            old_line="${old_steps_n#*$'\n'"$id"$'\t'}"
            old_line="${old_line%%$'\n'*}"
            IFS=$'\t' read -r o_stamp o_step o_wait <<<"$old_line"
        fi
        if [[ "$o_stamp" == "$conv_stamp" && "$o_step" == "$asked_step" ]]; then
            new_steps+="$id"$'\t'"$conv_stamp"$'\t'"$asked_step"$'\t'"${o_wait:-0}"$'\n'
            step_feed+="step"$'\t'"$id"$'\t'"${o_wait:-0}"$'\n'
            continue
        fi
        if [[ $fresh -ge $_AGENTS_DESKTOP_AGY_STEP_BUDGET ]]; then
            new_steps+="$id"$'\t'"$o_stamp"$'\t'"$o_step"$'\t'"${o_wait:-0}"$'\n'
            step_feed+="step"$'\t'"$id"$'\t'"${o_wait:-0}"$'\n'
            continue
        fi
        fresh=$((fresh + 1))
        wrc=0
        wres="$(_agents_sqlite_snap "$conv_db" "$_AGENTS_DESKTOP_AGY_MAX_STEP_WAL" "SELECT count(*) FROM steps WHERE status = 9 AND idx >= $asked_step;")" || wrc=$?
        if [[ $wrc -eq 0 && "$wres" =~ ^[0-9]+$ ]]; then
            [[ $wres -gt 0 ]] && o_wait=1 || o_wait=0
            new_steps+="$id"$'\t'"$conv_stamp"$'\t'"$asked_step"$'\t'"$o_wait"$'\n'
            step_feed+="step"$'\t'"$id"$'\t'"$o_wait"$'\n'
        elif [[ $wrc -eq 2 && -n "$o_stamp" ]]; then
            new_steps+="$id"$'\t'"$o_stamp"$'\t'"$o_step"$'\t'"${o_wait:-0}"$'\n'
            step_feed+="step"$'\t'"$id"$'\t'"${o_wait:-0}"$'\n'
        else
            new_steps+="$id"$'\t'"$conv_stamp"$'\t'"$asked_step"$'\t0\n'
            step_feed+="step"$'\t'"$id"$'\t0\n'
        fi
    done <<<"$cands"

    if [[ -d "$AGENTS_RUN_DIR" ]]; then
        _agents_replace "$steps_file" "${new_steps%$'\n'}" 2>/dev/null || true
    fi

    local review_s
    review_s="$(_agents_desktop_review_s)"
    printf '%s%s' "$step_feed" "$sum_feed" \
        | HOME="$HOME" _agents_awk "lib_proc desktop_agy" -v now="$now" -v win="$_AGENTS_DESKTOP_WINDOW" -v rev="$review_s" -v lim="$_AGENTS_DESKTOP_MAX"
}

# _agents_desktop_cwd KEY — resolve the validated project directory for a
# desktop conversation key (codex:<id> or agy:<id>) at click time.
_agents_desktop_cwd() {
    local key="${1:-}" kind id cwd="" now="" line _p _m _sz _sk cid cw _rest
    if [[ ! "$key" =~ ^(codex|agy):([A-Za-z0-9_-]{1,64})$ ]]; then
        echo "agents: bad desktop id '$key'" >&2
        return 2
    fi
    kind="${BASH_REMATCH[1]}" id="${BASH_REMATCH[2]}"
    if [[ "$kind" == codex ]]; then
        local cache="$AGENTS_RUN_DIR/desk-codex.cache" try=0
        while [[ $try -lt 2 ]]; do
            if [[ -r "$cache" ]]; then
                while IFS=$'\t' read -r _p _m _sz _sk cid cw _rest; do
                    [[ "$_p" != "$_AGENTS_DESKTOP_CACHE_V" && "$cid" == "$id" ]] || continue
                    cwd="$cw"
                    break
                done < "$cache"
            fi
            [[ -n "$cwd" ]] && break
            [[ $try -eq 0 ]] || break
            _agents_now now
            _agents_desktop_codex "$now" "" >/dev/null || true
            try=$((try + 1))
        done
    else
        local sum_file="$AGENTS_RUN_DIR/desk-agy.summaries" try=0 match=""
        while [[ $try -lt 2 ]]; do
            if [[ -r "$sum_file" ]]; then
                while IFS= read -r line; do
                    if [[ "$line" == "$id"$'\t'* ]]; then match="$line"; break; fi
                done < "$sum_file"
            fi
            [[ -n "$match" ]] && break
            [[ $try -eq 0 ]] || break
            _agents_now now
            _agents_desktop_antigravity "$now" >/dev/null || true
            try=$((try + 1))
        done
        if [[ -n "$match" ]]; then
            cwd="$(printf 'sum\t%s\n' "$match" | HOME="$HOME" _agents_awk "lib_proc desktop_agy" -v mode=cwd -v target="$id")"
        fi
    fi
    [[ -n "$cwd" && "$cwd" != - && -d "$cwd" ]] || { echo "agents: no working directory for $key" >&2; return 1; }
    printf '%s\n' "$cwd"
}

# _agents_desktop_rows LIVE_CODEX_CWDS — emit `desk` rows for enabled desktop apps.
_agents_desktop_rows() {
    [[ "${AGENTS_DESKTOP:-1}" == 1 ]] || return 0
    local now
    _agents_now now
    _agents_sqlsnap_sweep "$now"
    _agents_desktop_codex "$now" "${1:-}"
    _agents_desktop_antigravity "$now"
}
