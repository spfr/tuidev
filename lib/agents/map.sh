# shellcheck shell=bash
# lib/agents/map.sh — `agents map`: what runs where, on every machine, and
# one key to go there or stop it.
#
# One list for this machine and your others, grouped by what you would do
# with a thing, not by where it is: previews and dev servers first (what was
# started to be looked at), then what was left behind, then the sessions
# (one line each), then the machines. In fzf:
#   enter   go: your session's pane (here), a peek at it (elsewhere; on a
#           machine that is a host Rex knows, its pane in Rex here), a
#           server or forward in your browser
#   ctrl-k  (or ctrl-x, or delete) stop what is under the cursor: a process tree (agents kill: its
#           refusals and its y/N question, on the machine that runs it), a
#           server's process, or a forward
#   ctrl-s  sweep that machine: agents reap (the stale trees safe to stop), asked first
#   ctrl-p  peek at its pane · ctrl-e what each session runs · ctrl-r reload
# The other machines answer `agents map --rows` over ssh; one without it is
# listed as needing tuidev. What they send is text: an id is used only when
# it has the shape of one, and no control character reaches the terminal.
#
# Owns: `agents map`, its rows, list, actions and preview, and the menu
#   bar's copy of the board (map.tsv).
# Uses: config.sh, util.sh, glyph.sh (_agents_glyph_map), desktop.sh
#   (_agents_stat_mz), transcript.sh (_agents_session_of), awk/lib_maprows.awk
#   (the checks for a row from another machine), snapshot.sh (agents_collect,
#   agents_snapshot), classify.sh (_agents_non_preview_pids), pick.sh
#   (_agents_pick_list, _agents_fzf), remote.sh (machines, ssh, ports),
#   forward.sh, link.sh (agents_link_click), system.sh (agents_system),
#   where.sh (_agents_rex_remote_pane, _agents_rex_remote_show,
#   _agents_rex_remote_peek: a pane of Rex on another machine),
#   kill.sh/reap.sh/where.sh through agents_main.
# Public: agents_map.

# A process id as a list carries it: PID or PID@START.
_AGENTS_MAP_ID_RE='^[0-9]{1,10}(@[A-Za-z0-9_:+.-]{1,48})?$'
# shellcheck disable=SC2016  # the remote shell expands $HOME
_AGENTS_MAP_REMOTE='a="$HOME/.local/bin/agents"; [ -x "$a" ] && "$a" map --rows 2>/dev/null || printf "sys\tneeds tuidev there (tuidev install --pack monitoring)\n"'

# A file a row may name: absolute, of plain characters (remote.sh's fetch
# takes the same), as an ERE both bash and awk read.
_AGENTS_MAP_PATH_RE='^/[A-Za-z0-9._ @+,=/~-]+$'
_AGENTS_MAP_FILES_TAIL=2097152   # bytes of a transcript read for the files it wrote
_AGENTS_MAP_FILES_CACHE_V='#v1'
_AGENTS_MAP_FILES_CACHE_MAX=64

# _agents_map_tx_extract TX [SIZE] — deduplicated Write/Edit/NotebookEdit
# paths from the last _AGENTS_MAP_FILES_TAIL bytes of TX, newest first.
# Pre-filters lines with grep under LC_ALL=C so jq only parses lines that can
# carry one of those tool calls; skips tail/sed when the whole file fits.
_agents_map_tx_extract() {
    local tx="$1" size="${2:-}" raw=""
    [[ "$size" != 0 ]] || return 0
    if [[ "$size" =~ ^[0-9]+$ && $size -le $_AGENTS_MAP_FILES_TAIL ]]; then
        raw="$(LC_ALL=C grep -aE '"(Write|Edit|NotebookEdit)"' -- "$tx" 2>/dev/null || true)" 2>/dev/null
    else
        raw="$(tail -c "$_AGENTS_MAP_FILES_TAIL" -- "$tx" 2>/dev/null | sed 1d \
            | LC_ALL=C grep -aE '"(Write|Edit|NotebookEdit)"' || true)" 2>/dev/null
    fi
    [[ -n "$raw" ]] || return 0
    printf '%s\n' "$raw" \
        | { jq -r 'select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and (.name == "Write" or .name == "Edit" or .name == "NotebookEdit")) | .input.file_path // .input.notebook_path // empty' 2>/dev/null || true; } \
        | LC_ALL=C awk '{ l[NR] = $0 } END { for (i = NR; i >= 1; i--) if (!seen[l[i]]++) print l[i] }'
}

# _agents_map_files_cache_write FILE MTIME SIZE TX CAND — atomically write a
# transcript's candidate paths under a stamp header; false on write failure.
_agents_map_files_cache_write() {
    local cfile="$1" mtime="$2" size="$3" tx="$4" cand="$5" tmp
    tmp="${cfile%/*}/.tmp.$$.$RANDOM"
    if ( umask 077; printf '%s\t%s\t%s\t%s\n%s' "$_AGENTS_MAP_FILES_CACHE_V" "$mtime" "$size" "$tx" "$cand" > "$tmp" ) 2>/dev/null \
        && mv -f "$tmp" "$cfile" 2>/dev/null; then
        return 0
    fi
    rm -f "$tmp" 2>/dev/null || true
    return 1
}

# _agents_map_files_prune DIR — drop stale cache files (>1 day) and orphan
# temps, and cap DIR at _AGENTS_MAP_FILES_CACHE_MAX entries (oldest first).
_agents_map_files_prune() {
    local dir="$1" max="${_AGENTS_MAP_FILES_CACHE_MAX:-64}" f files=() drop p
    [[ -d "$dir" && ! -L "$dir" && -w "$dir" ]] || return 0
    find "$dir" -maxdepth 1 -type f \( -name '*.cache' -mtime +1 -o -name '.tmp.*' -mmin +10 \) -exec rm -f -- {} + 2>/dev/null || true
    for f in "$dir"/*.cache; do
        [[ -f "$f" && ! -L "$f" ]] || continue
        files+=("$f")
    done
    [[ ${#files[@]} -gt $max ]] || return 0
    drop=$(( ${#files[@]} - max ))
    while IFS=$'\t' read -r _ _ p; do
        [[ -n "$p" && $drop -gt 0 ]] || break
        rm -f -- "$p" 2>/dev/null || true
        drop=$((drop - 1))
    done < <(_agents_stat_mz "${files[@]}" | LC_ALL=C sort -n)
}

# _agents_map_files < RECORDS — "file<TAB>PATH<TAB>SESSION" for what the
# sessions here wrote lately and a viewer shows: from the last 2 MiB of each
# Claude Code transcript (a few long command outputs fill less, so a file
# written before them is still found), the files its Write, Edit and
# NotebookEdit calls named, newest first, that still exist, changed in the last
# day; five a session. Per-transcript candidates are cached under
# $AGENTS_RUN_DIR/map-files/ by path + mtime + size; existence and recency
# are re-checked on every call. Nothing without jq.
_agents_map_files() {
    local pid kind age name tx key val f n seen
    local cache_dir="" mtime size _p crc clen cfile hit ver cm cs cpath cand wrote=0
    command -v jq >/dev/null 2>&1 || return 0
    if [[ -n "${AGENTS_RUN_DIR:-}" ]]; then
        cache_dir="$AGENTS_RUN_DIR/map-files"
        if [[ ! -e "$cache_dir" && ! -L "$cache_dir" ]]; then
            ( umask 077; mkdir -p "$cache_dir" ) 2>/dev/null || true
        fi
        if [[ ! -d "$cache_dir" || -L "$cache_dir" || ! -w "$cache_dir" ]] \
            || ! chmod 700 "$cache_dir" 2>/dev/null; then
            cache_dir=""
        fi
    fi
    while IFS=$'\t' read -r pid kind age name; do
        [[ "$kind" == claude && "$pid" =~ ^[0-9]+$ ]] || continue
        tx=""
        while IFS=$'\t' read -r key val; do [[ "$key" != transcript ]] || tx="$val"; done < <(_agents_session_of "$pid" "$kind" "$age")
        [[ -n "$tx" && -r "$tx" && -f "$tx" ]] || continue
        mtime="" size="" cfile="" hit=0 n=0 seen=$'\n'
        if [[ ! -L "$tx" ]]; then
            IFS=$'\t' read -r mtime size _p < <(_agents_stat_mz "$tx") || true
            [[ "$mtime" =~ ^[0-9]+$ && "$size" =~ ^[0-9]+$ ]] || { mtime=""; size=""; }
        fi
        if [[ -n "$cache_dir" && -n "$mtime" && -n "$size" ]]; then
            crc="" clen=""
            read -r crc clen _ < <(printf '%s' "$tx" | cksum) || true
            if [[ "$crc" =~ ^[0-9]+$ && "$clen" =~ ^[0-9]+$ ]]; then
                cfile="$cache_dir/${crc}_${clen}.cache"
                if [[ -f "$cfile" && -r "$cfile" && ! -L "$cfile" ]]; then
                    {
                        {
                            if IFS=$'\t' read -r ver cm cs cpath \
                                && [[ "$ver" == "$_AGENTS_MAP_FILES_CACHE_V" && "$cm" == "$mtime" && "$cs" == "$size" && "$cpath" == "$tx" ]]; then
                                hit=1
                                while IFS= read -r f; do
                                    [[ "$f" =~ $_AGENTS_MAP_PATH_RE ]] || continue
                                    case "$seen" in *$'\n'"$f"$'\n'*) continue ;; esac
                                    seen+="$f"$'\n'
                                    [[ -f "$f" && -n "$(find "$f" -maxdepth 0 -mtime -1 2>/dev/null)" ]] || continue
                                    printf 'file\t%s\t%s\n' "$f" "${name:--}"
                                    n=$((n + 1)); [[ $n -lt 5 ]] || break
                                done
                            fi
                        } < "$cfile"
                    } 2>/dev/null || true
                fi
            fi
        fi
        if [[ $hit -eq 0 ]]; then
            cand=""
            while IFS= read -r f; do
                if [[ ! "$f" =~ $_AGENTS_MAP_PATH_RE ]] || ! _agents_open_ext "$f"; then continue; fi
                cand+="$f"$'\n'
            done < <(_agents_map_tx_extract "$tx" "$size")
            if [[ -n "$cfile" ]]; then
                _agents_map_files_cache_write "$cfile" "$mtime" "$size" "$tx" "$cand" && wrote=1 || true
            fi
            while IFS= read -r f; do
                [[ -n "$f" ]] || continue
                [[ -f "$f" && -n "$(find "$f" -maxdepth 0 -mtime -1 2>/dev/null)" ]] || continue
                printf 'file\t%s\t%s\n' "$f" "${name:--}"
                n=$((n + 1)); [[ $n -lt 5 ]] || break
            done <<<"$cand"
        fi
    done < <(awk -F '\t' '$1 == "agent" { print $2 "\t" $3 "\t" $4 "\t" ($15 == "" ? "-" : $15) }')
    [[ $wrote -eq 0 || -z "$cache_dir" ]] || _agents_map_files_prune "$cache_dir"
}

# _agents_map_rows — this machine, as rows another machine can read:
#   sys<TAB>SUMMARY
#   proc<TAB>PID@START<TAB>LINE          (agents pick's rows, in its order)
#   port<TAB>PORT<TAB>PID<TAB>COMMAND<TAB>CWD   (the previews and dev
#       servers: _agents_map_ports)
#   file<TAB>PATH<TAB>SESSION            (_agents_map_files)
_agents_map_rows() {
    local r list _load cores memfree _level _batt _state na=0 ns=0 cpu line pid tok
    r="$(AGENTS_HERDR_MODE=async agents_collect)" || return 1
    # AGENTS_MAP_ROOT=DIR (the environment only; the screencast's fleet sets
    # it, docs/assets/tapes/remote-demo.sh): only what runs under DIR, so a
    # recording of a throwaway home never lists the sessions of the person
    # recording it.
    local root="${AGENTS_MAP_ROOT:-}"
    [[ "$root" == /* ]] || root=""
    if [[ -n "$root" ]]; then
        r="$(printf '%s\n' "$r" | awk -F '\t' -v root="${root%/}" '
            function under(p) { return p == root || index(p, root "/") == 1 }
            { l[NR] = $0; if ($1 == "agent" && under($13)) keep[$2] = 1 }
            END { for (i = 1; i <= NR; i++) { split(l[i], f, "\t")
                    if (f[1] == "agent") { if (keep[f[2]]) print l[i] }
                    else if (f[1] == "act") { if (keep[f[11]]) print l[i] }
                    else if (f[1] == "stale" || f[1] == "hog") { if (under(f[13])) print l[i] }
                    else print l[i] } }')"
    fi
    IFS=$'\t' read -r _load cores memfree _level _batt _state <<<"$(agents_system)"
    cpu="$(_agents_cpu_pct "$cores" "$r" 2>/dev/null)"
    na="$(printf '%s\n' "$r" | awk -F '\t' '$1 == "agent" && $3 != "daemon" { n++ } END { print n + 0 }')"
    ns="$(printf '%s\n' "$r" | awk -F '\t' '$1 == "stale" { n++ } END { print n + 0 }')"
    printf 'sys\tcpu %s%% · memory %s%% free · %s session%s · %s left behind\n' \
        "${cpu:--}" "${memfree:--}" "$na" "$([[ "$na" == 1 ]] || echo s)" "$ns"
    list="$(printf '%s\n' "$r" | _agents_awk "lib_fmt pick" -v home="$HOME")"
    while IFS=$'\t' read -r pid tok line; do
        [[ "$pid" =~ ^[0-9]+$ ]] || continue
        printf 'proc\t%s\t%s\n' "$tok" "$line"
    done <<<"$list"
    printf '%s\n' "$r" | _agents_map_files
    printf '%s\n' "$r" | _agents_map_ports "${root%/}"
}

# _agents_map_ports [ROOT] < RECORDS — this machine's previews and dev
# servers, as "port" rows (_agents_map_rows). The one place that says what
# is one: the list, the menu bar's board and another machine's map all read
# these rows. A TCP listener of yours (_agents_ports_local) is one when it is
#   - not a session's own port (top-level or nested agent CLIs and their
#     MCP servers),
#   - not an app or a system service (AGENTS_SYSTEM_PATTERN, by its binary's
#     path),
#   - started in a project directory (not / and not your home directory,
#     where daemons live; under ROOT when one is given),
#   - not an internal tool listener: a nested agent CLI/daemon, a test binary
#     or runner, a lint/format daemon, a language server, a build daemon, an
#     MCP server, a headless browser, or what one of those started
#     (_agents_non_preview_pids). Nobody opens those in a browser, so they
#     stay lines of `agents ports`.
# A port's number and a process's age decide nothing: an agent's dev server
# may be seconds old and on a port the system picked.
# The process table is read (agents_snapshot) only when a listener got as
# far as the last check.
_agents_map_ports() {
    local root="${1:-}" r ports pids paths cand skip mcp_pids
    r="$(cat)"
    ports="$(_agents_ports_local)"
    [[ -n "$ports" ]] || return 0
    pids="$(printf '%s\n' "$ports" | cut -f2 | LC_ALL=C sort -un | tr '\n' ',')"
    paths="$(LC_ALL=C ps -o pid=,comm= -p "${pids%,}" 2>/dev/null)"
    cand="$({ printf '%s\n' "$r" | awk -F '\t' '$1 == "agent" || ($1 == "act" && ($3 == "session" || $3 == "mcp")) { print "A\t" $2 }'
      printf '%s\n' "$paths" | sed 's/^ *\([0-9][0-9]*\) */B\t\1\t/'
      printf '%s\n' "$ports" | sed 's/^/P\t/'
    } | _AGENTS_SYS="$AGENTS_SYSTEM_PATTERN" _AGENTS_ROOT="$root" LC_ALL=C awk -F '\t' '
        $1 == "A" { agent[$2] = 1; next }
        $1 == "B" { if ($3 ~ ENVIRON["_AGENTS_SYS"]) sys[$2] = 1; next }
        $1 == "P" && ENVIRON["_AGENTS_ROOT"] != "" && $5 != ENVIRON["_AGENTS_ROOT"] && index($5, ENVIRON["_AGENTS_ROOT"] "/") != 1 { next }
        $1 == "P" && !agent[$3] && !sys[$3] && $5 != "/" && $5 != "-" && $5 != ENVIRON["HOME"] { print "port\t" $2 "\t" $3 "\t" $4 "\t" $5 }')"
    [[ -n "$cand" ]] || return 0
    mcp_pids="$(printf '%s\n' "$r" | awk -F '\t' '$1 == "act" && $3 == "mcp" { printf "%s ", $2 }')"
    skip="$(agents_snapshot | _agents_non_preview_pids "$(printf '%s\n' "$cand" | cut -f3 | tr '\n' ' ')" "$mcp_pids" | tr '\n' ' ')"
    printf '%s\n' "$cand" | LC_ALL=C awk -F '\t' -v t=" $skip" '!index(t, " " $3 " ")'
}

# _agents_map_all [--cached] [MACHINE|local] — every machine's rows, each
# prefixed with its label: this one first, the others in the machine list's
# order, asked at the same time and given 12 s; then a "rex<TAB>HOST" row
# for each machine that is a host Rex knows (the machine list's word, HOST
# the label Rex has for it: a row of that kind another machine sent is
# dropped); then "fwd" rows for the forwards open here, checked meanwhile
# (_agents_forward_states; --cached, the menu bar's board: no probe, the
# link watcher's last finding).
_agents_map_all() {
    local cached="" only dir label target f l lab _t rp e _k now state tab=$'\t'
    if [[ "${1:-}" == --cached ]]; then cached=--cached; shift; fi
    only="${1:-}"
    dir="$(mktemp -d "${TMPDIR:-/tmp}/agents-map.XXXXXX")" || return 1
    if [[ -z "$only" || "$only" == local ]]; then
        _agents_map_rows > "$dir/0.local" 2>/dev/null &
    fi
    if [[ "$only" != local ]]; then
        if [[ -n "$only" ]]; then
            _agents_machine "$only" || { rm -rf "$dir"; return 1; }
            printf '%s\t%s\t0%s\n' "$_AGENTS_M_LABEL" "$_AGENTS_M_TARGET" "${_AGENTS_M_REX:+$tab$_AGENTS_M_REX}"
        else
            _agents_machines
        fi > "$dir/machines"
        local i=0
        while IFS=$'\t' read -r label target _; do
            [[ -n "$label" ]] || continue
            i=$((i + 1))
            # (At most 2 MiB of rows from one machine.)
            ( _agents_timeout 12 _agents_ssh_mux "$target" "$_AGENTS_MAP_REMOTE" 2>/dev/null | head -c 2097152 > "$dir/$i.$label"
              [[ -s "$dir/$i.$label" ]] || printf 'sys\tno answer (ssh %s)\n' "$target" > "$dir/$i.$label" ) &
        done < "$dir/machines"
    fi
    _agents_forward_states $cached > "$dir/fwd" 2>/dev/null &
    wait
    for f in "$dir"/[0-9]*.*; do
        [[ -f "$f" ]] || continue
        label="${f##*/}"; label="${label#*.}"
        awk -F '\t' -v l="$label" '$1 != "rex" { print l "\t" $0 }' "$f"
    done
    [[ ! -r "$dir/machines" ]] || awk -F '\t' '$4 != "" { print $1 "\trex\t" $4 }' "$dir/machines"
    _agents_now now
    while IFS=$'\t' read -r l lab _t rp e _k state; do
        [[ -n "$l" ]] || continue
        printf 'local\tfwd\t%s\t%s\t%s\t%s\t%s\n' "$l" "$lab" "$rp" "$state" "$(( (now - e) / 60 ))"
    done < "$dir/fwd"
    rm -rf "$dir"
}

# _agents_map_list [--all] [MACHINE] — the list fzf shows, one line a thing:
#   MACHINE<TAB>KIND<TAB>ID<TAB>TEXT     KIND: head, proc, port, file, fwd
# in groups, by what you would do with it rather than by machine:
#   PREVIEWS AND DEV SERVERS   what was started to be looked at: each port,
#       its command and project, whether a session still owns it, and where
#       it opens (a forward already here is on its row)
#   FILES SESSIONS JUST WROTE  reports, pages and images, to open here
#   LEFT BEHIND                stale processes and hogs: nobody is using them
#   SESSIONS                   one line a session, with a count of what it
#       runs (--all lists those under it)
#   FORWARDS                   only those that lead to no server listed above
#   MACHINES                   each machine's CPU, memory and counts, and the
#       name Rex has for one that is a host of its
# Rows from another machine keep only an id of the right shape and printable
# text. Bold and dim come from the terminal's own colors, none with NO_COLOR.
_agents_map_list() {
    local all=0 b="" d="" n=""
    if [[ "${1:-}" == --all ]]; then all=1; shift; fi
    if [[ -z "${NO_COLOR:-}" ]]; then b=$'\033[1m' d=$'\033[2m' n=$'\033[0m'; fi
    # What a row may be, and clean() and tilde(), come from awk/lib_maprows.awk
    # (the menu bar's board asks the same); cells are padded by lib_fmt's lc(),
    # because a mark is several bytes and one column.
    # shellcheck disable=SC2016  # awk, not the shell, reads the program
    _agents_map_all "${1:-}" | _agents_awk_eval "lib_fmt lib_maprows" '
        function trim(s) { sub(/^ +/, "", s); sub(/ +$/, "", s); return s }
        # S shortened in the middle to N columns: its start and its end stay.
        function mid(s, n,   h) {
            if (length(s) <= n) return s
            h = int((n - 1) / 3)
            return substr(s, 1, h) gl("more") substr(s, length(s) - (n - h - 1) + 1)
        }
        # The mark of a kind of session: its own, the "agent" one for a kind
        # the table does not name, the shell one for none. Looked up in a table
        # that is ours; the kind (a remote row said it) is only ever a key.
        function kmark(kind) {
            if (!gon) return ""
            if (kind == "" || kind == "-") kind = "shell"
            if (kind in gmap) return gmap[kind]
            return ("agent" in gmap) ? gmap["agent"] : ""
        }
        # What a stale process or hog runs: a long path as its name first, then
        # where it is, shortened; its arguments after.
        function what_of(w,   first, rest, base, dir, k) {
            first = w; rest = ""
            if ((k = index(w, " ")) > 0) { first = substr(w, 1, k - 1); rest = substr(w, k) }
            if (first !~ /^\// || length(first) <= 48) return w
            base = first; sub(/.*\//, "", base)
            dir = substr(first, 1, length(first) - length(base))
            if (base == "") return w
            return base "  " mid(tilde(dir), 40) rest
        }
        function group(title, hint) { printf "-\thead\t-\t%s%s%s  %s%s%s\n", B, title, N, D, hint, N }
        # A pick row: TYPE PID CPU% MEM AGE, two spaces, NAME (22 wide), WHAT.
        function parse(line,    t, rest) {
            P_child = (line ~ /^  /)
            split(trim(line), t, / +/)
            P_type = t[1]; P_pid = t[2]; P_cpu = t[3]; P_mem = t[4]; P_age = t[5]
            rest = line; sub(/^ *[^ ]+ +[^ ]+ +[^ ]+ +[^ ]+ +[^ ]+  /, "", rest)
            P_name = trim(substr(rest, 1, 22)); P_what = trim(substr(rest, 24))
        }
        BEGIN {
            n = split(glyphs, gw, " ")
            for (i = 1; i <= n; i++) if ((k = index(gw[i], "=")) > 1) { gmap[substr(gw[i], 1, k - 1)] = substr(gw[i], k + 1); gon = 1 }
            gwid = 1
            for (k in gmap) if (dw(gmap[k]) > gwid) gwid = dw(gmap[k])
        }
        $2 == "sys"  { mr_sys(); if (!($1 in mseen)) { mseen[$1] = 1; mo[++nm] = $1 } msys[$1] = R_text; next }
        $2 == "rex"  { if (mr_rex()) mrex[$1] = R_rexhost; next }
        $2 == "proc" {
            if (!mr_proc()) next
            line = R_line; parse(line)
            pid = R_pid
            pcpu[$1, pid] = P_cpu; pmem[$1, pid] = P_mem; page[$1, pid] = P_age
            if (P_child) {
                if (cur != "") { kids[cur]++; ktype[cur, P_type]++; kid[cur, kids[cur]] = $1 "\tproc\t" R_id "\t" sprintf("     %-12s %s%-8s %-16s %-9s %6s %6s %7s  %s", "", (gon ? lc("", gwid + 1) : ""), P_type, substr(P_name, 1, 16), "", P_cpu, P_mem, P_age, P_what) }
                owner[$1, pid] = curname
                next
            }
            if (P_type == "stale" || P_type == "hog") {
                cur = ""; curname = ""
                lb[++nl] = $1 "\tproc\t" R_id "\t" sprintf("   %-12s %-8s %-16s %6s %6s %7s  %s", $1, (P_type == "hog" ? "heavy" : "stale"), substr(P_name, 1, 16), P_cpu, P_mem, P_age, what_of(P_what))
                isstale[$1, pid] = (P_type == "stale")
                next
            }
            status = "-"; what = P_what
            if (what ~ / · /) { status = what; sub(/ · .*/, "", status) }
            gm = kmark(P_type)
            cur = $1 SUBSEP R_id; curname = (gm == "" ? "" : gm " ") P_type " " P_name
            se[++ns] = cur; sm[ns] = $1; sid[ns] = R_id
            stext[ns] = sprintf("%-12s %s%-8s %-16s %-9s %6s %6s %7s", $1, (gon ? lc(gm, gwid) " " : ""), P_type, substr(P_name, 1, 16), substr(status, 1, 9), P_cpu, P_mem, P_age)
            next
        }
        $2 == "port" {
            if (!mr_port()) next
            np++; pm[np] = $1; pp[np] = R_port; ppid[np] = R_ppid
            pc[np] = R_cmd; pw[np] = tilde(R_cwd)
            next
        }
        $2 == "file" {
            if (!mr_file()) next
            nfi++; fim[nfi] = $1; fip[nfi] = R_path; fis[nfi] = R_session
            next
        }
        $2 == "fwd" {
            if (!mr_fwd()) next
            nf++; fl[nf] = R_flocal; fm[nf] = R_flabel; fr[nf] = R_fremote; fs[nf] = R_fstate; fa[nf] = R_fage; fwd[R_flabel, R_fremote] = nf
        }
        END {
            group("PREVIEWS AND DEV SERVERS", "enter opens it in your browser · ctrl-k stops it")
            if (!np) printf "-\thead\t-\t   %snone running%s\n", D, N
            else printf "-\thead\t-\t   %s%-12s %-7s %-10s %-16s %6s %6s %7s  %s%s\n", D, "MACHINE", "PORT", "COMMAND", "PROJECT", "CPU%", "MEM", "AGE", "OPENS AT", N
            for (i = 1; i <= np; i++) {
                m = pm[i]; k = m SUBSEP ppid[i]
                proj = pw[i]; sub(/.*\//, "", proj)
                if (m == "local") opens = "http://localhost:" pp[i]
                else if ((m, pp[i]) in fwd) { f = fwd[m, pp[i]]; used[f] = 1; opens = "http://localhost:" fl[f] (fs[f] == "active" ? "  (forwarded)" : (fs[f] == "unanswered" ? "  (forwarded, nothing answers)" : "  (forward is dead)")) }
                else opens = "enter: forward it here"
                note = (k in isstale && isstale[k]) ? "  · left behind" : ((k in owner && owner[k] != "") ? "  · by " owner[k] : "")
                printf "%s\tport\t%s:%s\t   %-12s %-7s %-10s %-16s %6s %6s %7s  %s%s\n", m, pp[i], ppid[i], m, ":" pp[i], substr(pc[i], 1, 10), substr(proj, 1, 16), pcpu[k], pmem[k], page[k], opens, note
            }
            if (nfi) {
                print "-\thead\t-\t"
                group("FILES SESSIONS JUST WROTE", "enter opens it on this machine (fetched first when it is elsewhere)")
                for (i = 1; i <= nfi; i++) {
                    base = fip[i]; sub(/.*\//, "", base)
                    printf "%s\tfile\t%s\t   %-12s %-28s %-16s %s\n", fim[i], fip[i], fim[i], substr(base, 1, 28), substr(fis[i], 1, 16), mid(tilde(fip[i]), 50)
                }
            }
            print "-\thead\t-\t"
            group("LEFT BEHIND", "nobody is using these · ctrl-k stops one · ctrl-s sweeps its machine")
            if (!nl) printf "-\thead\t-\t   %snothing%s\n", D, N
            for (i = 1; i <= nl; i++) print lb[i]
            print "-\thead\t-\t"
            group("SESSIONS", "enter goes to it · ctrl-p peeks · ctrl-e lists what each runs")
            if (!ns) printf "-\thead\t-\t   %snone%s\n", D, N
            else printf "-\thead\t-\t   %s%-12s %s %-16s %-9s %6s %6s %7s  %s%s\n", D, "MACHINE", lc("AGENT", 8 + (gon ? gwid + 1 : 0)), "PROJECT", "STATUS", "CPU%", "MEM", "AGE", "RUNS", N
            for (i = 1; i <= ns; i++) {
                c = se[i]; runs = ""
                if (ktype[c, "mcp"]) runs = runs ktype[c, "mcp"] " mcp"
                if (ktype[c, "tool"]) runs = runs (runs == "" ? "" : " · ") ktype[c, "tool"] " command" (ktype[c, "tool"] > 1 ? "s" : "")
                o = kids[c] - ktype[c, "mcp"] - ktype[c, "tool"]
                if (o > 0) runs = runs (runs == "" ? "" : " · ") o " other"
                printf "%s\tproc\t%s\t   %s  %s\n", sm[i], sid[i], stext[i], (runs == "" ? "-" : runs)
                if (all) for (j = 1; j <= kids[c]; j++) print kid[c, j]
            }
            for (i = 1; i <= nf; i++) if (!used[i]) orphan++
            if (orphan) {
                print "-\thead\t-\t"
                group("FORWARDS", "open here, to a port not listed above · ctrl-k closes one")
                for (i = 1; i <= nf; i++) if (!used[i])
                    printf "local\tfwd\t%s\t   %-12s %-7s %-34s %6sm  %s\n", fl[i], fm[i], ":" fr[i], "http://localhost:" fl[i], fa[i], (fs[i] == "unanswered" ? "nothing answers" : fs[i])
            }
            print "-\thead\t-\t"
            group("MACHINES", "ctrl-s sweeps what sessions left behind on one")
            for (i = 1; i <= nm; i++) printf "%s\thead\t-\t   %-12s %s%s\n", mo[i], mo[i], msys[mo[i]], ((mo[i] in mrex) ? " \302\267 Rex host " mrex[mo[i]] : "")
        }' -F '\t' -v home="$HOME" -v all="$all" -v B="$b" -v D="$d" -v N="$n" -v glyphs="$(_agents_glyph_map)"
}

# _agents_map_target MACHINE — set _AGENTS_M_TARGET (and _AGENTS_M_LABEL,
# _AGENTS_M_REX) for a list row's machine; false for "local" (this machine)
# and for a label that is no machine now. The machine list is read once a
# machine: asked again for the one it last answered for, it only checks that
# the answer is still in place.
_agents_map_target() {
    [[ "$1" != local && "$1" != - ]] || return 1
    [[ "${_AGENTS_MAP_T:-}" != "$1"$'\t'"${_AGENTS_M_LABEL:-}"$'\t'"${_AGENTS_M_TARGET:-}" ]] || return 0
    _AGENTS_MAP_T=""
    _agents_machine "$1" 2>/dev/null || return 1
    _AGENTS_MAP_T="$1"$'\t'"$_AGENTS_M_LABEL"$'\t'"$_AGENTS_M_TARGET"
}

# _agents_map_remote [-t] MACHINE ARGS... — `agents ARGS` on MACHINE; -t gives
# it a terminal (its y/N question). ARGS are ids and words checked by the
# caller: nothing a row said reaches the remote shell unchecked.
_agents_map_remote() {
    local tty=()
    if [[ "$1" == -t ]]; then tty=(-t); shift; fi
    _agents_map_target "$1" || return 1
    shift
    # A command with a terminal gets a connection of its own: a session with
    # a terminal asked of the shared one can be refused (ssh then ends 255
    # with nothing said), and a question must not depend on it.
    # shellcheck disable=SC2016,SC2029  # $HOME is the remote's; the words are checked ids
    if [[ ${#tty[@]} -gt 0 ]]; then
        _agents_ssh -t "$_AGENTS_M_TARGET" '"$HOME/.local/bin/agents"' "$@"
        local rc=$?
        [[ $rc -ne 255 ]] || echo "agents: could not reach $_AGENTS_M_LABEL (ssh $_AGENTS_M_TARGET)" >&2
        return "$rc"
    fi
    # shellcheck disable=SC2016,SC2029
    _agents_ssh_mux "$_AGENTS_M_TARGET" '"$HOME/.local/bin/agents"' "$@"
}

# _agents_map_plain — another machine's output as plain text: no escape and
# no other control character but the newline and the tab, so nothing it
# prints can restyle, retitle or link this terminal.
_agents_map_plain() { LC_ALL=C tr -d '\000-\010\013-\037\177'; }

# _agents_map_rex_go MACHINE ID — go to a session on a machine that is a host
# Rex knows: its pane, in Rex here (where.sh: _agents_rex_remote_show).
# False, with nothing done, for any other machine and when Rex has no pane
# that holds it (a session there in tmux, in Herdr or on a plain ssh login).
_agents_map_rex_go() {
    _agents_map_target "$1" && [[ -n "$_AGENTS_M_REX" ]] || return 1
    _agents_rex_remote_show "$_AGENTS_M_REX" "$_AGENTS_M_TARGET" "${2%%@*}"
}

# _agents_map_peek MACHINE ID LINES — the end of a session's pane on another
# machine, as plain text: what `agents peek` says there (its tmux or Herdr
# pane); when that has none and the machine is a host Rex knows, its pane of
# Rex, read from here (_agents_rex_remote_peek); else that machine's reason.
_agents_map_peek() {
    local out rp
    _agents_map_target "$1" || return 1
    if out="$(_agents_map_remote "$1" peek "$2" "$3" 2>&1)"; then
        printf '%s\n' "$out" | _agents_map_plain
        return 0
    fi
    if [[ -n "$_AGENTS_M_REX" ]] && rp="$(_agents_rex_remote_peek "$_AGENTS_M_REX" "$_AGENTS_M_TARGET" "${2%%@*}" "$3")"; then
        printf '%s\n' "$rp" | _agents_map_plain
        return 0
    fi
    printf '%s\n' "$out" | _agents_map_plain
    return 1
}

# _agents_map_rex_json MACHINE ID — the Rex join key of a session on another
# machine, one JSON object on one line:
#   {"machine", "rex_host", "rex_session", "rex_block"}
# rex_host the label Rex has for that machine (null: no host of Rex's),
# rex_session and rex_block its pane there, from Rex's own listing (null:
# Rex has no pane that holds it, or did not answer). `rex -S REX_HOST focus
# -s REX_SESSION REX_BLOCK` is what enter runs. Read-only: nothing is
# focused or shown. False unless all three are known.
_agents_map_rex_json() {
    local pane=""
    [[ "$2" =~ $_AGENTS_MAP_ID_RE ]] || { echo "agents: not a process id: $2" >&2; return 2; }
    command -v jq >/dev/null 2>&1 || { echo "agents: map --rex needs jq" >&2; return 1; }
    _agents_map_target "$1" || { echo "agents: '$1' is not another machine of yours (agents json has this machine's rex_session and rex_block)" >&2; return 1; }
    [[ -z "$_AGENTS_M_REX" ]] || pane="$(_agents_rex_remote_pane "$_AGENTS_M_REX" "$_AGENTS_M_TARGET" "${2%%@*}")"
    jq -cn --arg m "$_AGENTS_M_LABEL" --arg h "$_AGENTS_M_REX" --arg s "${pane%%$'\t'*}" --arg b "${pane#*$'\t'}" \
        '{machine: $m, rex_host: $h, rex_session: $s, rex_block: $b} | map_values(if . == "" then null else . end)'
    [[ -n "$pane" ]]
}

# _agents_map_act ACTION MACHINE KIND ID — one key's action on one row.
# shellcheck disable=SC2086  # $PAGER is a command line
_agents_map_act() {
    local act="$1" m="$2" kind="$3" id="$4" pid port
    case "$kind" in
        proc) [[ "$id" =~ $_AGENTS_MAP_ID_RE ]] || { echo "agents: not a process id: $id" >&2; return 2; } ;;
        port) [[ "$id" =~ ^([0-9]{1,5}):([0-9]{1,10}|-)$ ]] || { echo "agents: not a port: $id" >&2; return 2; }
              port="${BASH_REMATCH[1]}" pid="${BASH_REMATCH[2]}" ;;
        fwd)  [[ "$id" =~ ^[0-9]{1,5}$ ]] || { echo "agents: not a forward: $id" >&2; return 2; } ;;
        file) if [[ ! "$id" =~ $_AGENTS_MAP_PATH_RE ]] || ! _agents_open_ext "$id"; then
                  echo "agents: not a file a viewer shows: $id" >&2; return 2
              fi ;;
        head) ;;
        *)    echo "agents: unknown row kind: $kind" >&2; return 2 ;;
    esac
    case "$act:$kind" in
        go:proc)
            if [[ "$m" == local ]]; then agents_main jump "$id"
            elif _agents_map_rex_go "$m" "$id"; then :
            else _agents_map_peek "$m" "$id" 60 | ${PAGER:-less -R}; fi ;;
        peek:proc)
            if [[ "$m" == local ]]; then agents_main peek "$id" 200 | ${PAGER:-less -R}
            else _agents_map_peek "$m" "$id" 200 | ${PAGER:-less -R}; fi ;;
        # What you stopped on another machine takes its forwards here with
        # it: a server's own (its machine's label and its port), at once,
        # yours too; then, after it and after a process or a sweep (which may
        # have held other ports), that machine's forwards that requests made
        # and that nothing answers now. A stop or sweep that was cancelled or
        # failed leaves every forward alone.
        stop:proc)
            if [[ "$m" == local ]]; then agents_main kill "$id"
            else _agents_map_remote -t "$m" kill "$id" || return; _agents_forward_prune "$m"; fi ;;
        go:port|peek:port)   _agents_ports_go "$m" "$port" ;;
        stop:port)
            [[ "$pid" != - ]] || { echo "agents: that machine did not say which process holds :$port" >&2; return 1; }
            if [[ "$m" == local ]]; then agents_main kill "$pid"
            else _agents_map_remote -t "$m" kill "$pid" || return; _agents_forward_close_server "$m" "$port"; _agents_forward_prune "$m"; fi ;;
        go:file|peek:file)
            if [[ "$m" == local ]]; then _agents_open_local "$id"
            else _agents_map_target "$m" && _agents_remote_fetch_open "$id" >/dev/null; fi ;;
        go:fwd|peek:fwd)     _agents_open_local "http://localhost:$id" ;;
        stop:fwd)            _agents_forward_close "$id" ;;
        sweep:*)
            if [[ "$m" == local ]]; then agents_main reap
            elif [[ "$m" != - ]]; then _agents_map_remote -t "$m" reap || return; _agents_forward_prune "$m"; fi ;;
        *) return 0 ;;
    esac
}

# _agents_map_preview MACHINE KIND ID — the right-hand pane.
_agents_map_preview() {
    local m="$1" kind="$2" id="$3"
    case "$kind" in
        proc)
            [[ "$id" =~ $_AGENTS_MAP_ID_RE ]] || return 0
            if [[ "$m" == local ]]; then agents_main show "${id%%@*}"
            else _agents_map_remote "$m" show "${id%%@*}" 2>&1 | _agents_map_plain; fi ;;
        port)
            [[ "$id" =~ ^([0-9]{1,5}):([0-9]{1,10}|-)$ ]] || return 0
            echo "A server listening on $m, port ${BASH_REMATCH[1]}."
            echo
            if [[ "$m" == local ]]; then echo "enter   open http://localhost:${BASH_REMATCH[1]}"
            else echo "enter   forward it here and open it in your browser"; fi
            echo "ctrl-k  stop the process that holds it (asked first)" ;;
        file)
            [[ "$id" =~ $_AGENTS_MAP_PATH_RE ]] || return 0
            echo "$id"
            echo
            if [[ "$m" == local ]]; then
                case "$id" in *.md|*.markdown|*.txt|*.log|*.json|*.csv|*.tsv|*.yaml|*.yml|*.toml|*.html|*.htm)
                    head -c 4000 "$id" 2>/dev/null | LC_ALL=C tr -d '\000-\010\013-\037' ;; esac
            else
                echo "enter   fetch it from $m and open it here"
            fi ;;
        fwd)
            echo "A forward: http://localhost:$id on this machine leads to another machine's port."
            echo
            echo "enter   open it in your browser"
            echo "ctrl-k  close it" ;;
        head)
            [[ "$m" != - ]] || return 0
            echo "$m"
            echo
            echo "ctrl-s  sweep: stop what sessions left behind there that is safe to stop (agents reap; asked first)" ;;
    esac
}

# _agents_map_bar — the board as the menu bar reads it (`agents map --cache`
# writes it, `agents tsv` passes it on), from every machine's rows:
#   mach<TAB>LABEL<TAB>SUMMARY<TAB>REXHOST|-   (REXHOST: the label Rex has
#       for a machine that is one of its hosts)
#   port<TAB>LABEL<TAB>PORT<TAB>COMMAND<TAB>PROJECT<TAB>LOCALPORT|-<TAB>stale|-
#   left<TAB>LABEL<TAB>COUNT          (stale processes there)
#   fwd<TAB>LOCALPORT<TAB>LABEL<TAB>PORT<TAB>active|unanswered|dead
# The same checks _agents_map_list makes of a row (awk/lib_maprows.awk), and
# no text longer than a menu line. No forward is probed for it: unanswered
# is the link watcher's last finding (_agents_forward_states --cached).
_agents_map_bar() {
    # shellcheck disable=SC2016
    _agents_map_all --cached | _agents_awk_eval "lib_maprows" '
        $2 == "sys"  { mr_sys(); if (!($1 in seen)) { seen[$1] = 1; mo[++nm] = $1 } msys[$1] = R_text; next }
        $2 == "rex"  { if (mr_rex()) mrex[$1] = R_rexhost; next }
        $2 == "proc" {
            if (!mr_proc() || R_line ~ /^  /) next
            line = R_line; sub(/^ +/, "", line)
            if (line ~ /^stale /) { stale[$1, R_pid] = 1; left[$1]++ }
            next
        }
        $2 == "port" {
            if (!mr_port()) next
            np++; pm[np] = $1; pp[np] = R_port; ppid[np] = R_ppid; pc[np] = R_cmd
            proj = R_cwd; sub(/\/+$/, "", proj); sub(/.*\//, "", proj); pw[np] = proj
            next
        }
        $2 == "fwd" {
            if (!mr_fwd()) next
            nf++; fl[nf] = R_flocal; fm[nf] = R_flabel; fr[nf] = R_fremote; fs[nf] = R_fstate
            if (R_fstate == "active") fwd[R_flabel, R_fremote] = R_flocal
        }
        END {
            for (i = 1; i <= nm; i++) printf "mach\t%s\t%s\t%s\n", mo[i], msys[mo[i]], ((mo[i] in mrex) ? mrex[mo[i]] : "-")
            for (i = 1; i <= np; i++)
                printf "port\t%s\t%s\t%s\t%s\t%s\t%s\n", pm[i], pp[i], (pc[i] == "" ? "-" : substr(pc[i], 1, 24)), (pw[i] == "" ? "-" : substr(pw[i], 1, 32)), \
                    (((pm[i], pp[i]) in fwd) ? fwd[pm[i], pp[i]] : "-"), (((pm[i], ppid[i]) in stale) ? "stale" : "-")
            for (i = 1; i <= nm; i++) if (left[mo[i]]) printf "left\t%s\t%d\n", mo[i], left[mo[i]]
            for (i = 1; i <= nf; i++) printf "fwd\t%s\t%s\t%s\t%s\n", fl[i], fm[i], fr[i], fs[i]
        }' -F '\t'
}

# _agents_map_cache [MAXAGE] — write that board to map.tsv in the run
# directory, under an "at<TAB>EPOCH" line, unless the one there is younger
# than MAXAGE seconds (20) or another run is writing it. The menu bar starts
# this when its menu opens, and never on its timer: asking every machine is
# work for when someone looks.
_agents_map_cache() {
    local f="$AGENTS_RUN_DIR/map.tsv" lock="$AGENTS_RUN_DIR/map.lock" max="${1:-20}" now at=0 tmp
    [[ "$max" =~ ^[0-9]+$ ]] || max=20
    _agents_now now
    if [[ -r "$f" ]]; then { IFS=$'\t' read -r _ at _ < "$f"; } 2>/dev/null || true; fi
    [[ "$at" =~ ^[0-9]+$ ]] || at=0
    [[ $((now - at)) -ge $max ]] || return 0
    mkdir -p "$AGENTS_RUN_DIR" 2>/dev/null || return 1
    _agents_lock "$lock" || return 0
    tmp="$f.$$"
    if { printf 'at\t%s\n' "$now"; _agents_map_bar | head -n 200; } > "$tmp" 2>/dev/null; then
        mv -f "$tmp" "$f"
    else
        rm -f "$tmp"
    fi
    _agents_unlock "$lock"
}

# _agents_map_tsv — `agents tsv`'s map rows: the cached board, each line
# under "map", and nothing without one. Reading it costs no process.
_agents_map_tsv() {
    local f="$AGENTS_RUN_DIR/map.tsv" line n=0
    [[ -r "$f" ]] || return 0
    while IFS= read -r line && [[ $n -lt 201 ]]; do
        n=$((n + 1))
        [[ -z "$line" ]] || printf 'map\t%s\n' "$line"
    done < "$f"
}

# agents_map [MACHINE|local] — the browser. Also:
#   --rows                      this machine's rows (what the others ask for)
#   --list [MACHINE]            the list, as fzf gets it
#   --cache [MAXAGE]            refresh the menu bar's copy (_agents_map_cache)
#   --rex MACHINE PID[@START]   the Rex join key of a session on another
#                               machine, as JSON (_agents_map_rex_json)
#   --act ACTION MACHINE KIND ID, --preview MACHINE KIND ID   fzf's bindings
agents_map() {
    local a list list_all name=""
    case "${1:-}" in
        --rows)    _agents_map_rows; return ;;
        --list)    shift; _agents_map_list "$@"; return ;;
        --cache)   _agents_map_cache "${2:-}"; return ;;
        --rex)     [[ $# -eq 3 ]] || { echo "usage: agents map --rex MACHINE PID[@START]" >&2; return 2; }
                   _agents_map_rex_json "$2" "$3"; return ;;
        --act)     [[ $# -eq 5 ]] || { echo "usage: agents map --act go|peek|stop|sweep MACHINE KIND ID" >&2; return 2; }
                   _agents_map_act "$2" "$3" "$4" "$5"; return ;;
        --preview) [[ $# -eq 4 ]] || return 2
                   _agents_map_preview "$2" "$3" "$4"; return ;;
        -*)        echo "usage: agents map [MACHINE|local]" >&2; return 2 ;;
        *)         name="${1:-}" ;;
    esac
    if [[ ! -t 1 ]] || ! command -v "$(_agents_fzf)" >/dev/null 2>&1; then
        [[ ! -t 1 ]] || echo "agents: map's browser needs fzf (brew install fzf); here is the list" >&2
        NO_COLOR=1 _agents_map_list "$name" | cut -f4-
        return
    fi
    a="$(printf '%q' "$AGENTS_PATH")"
    list="$a map --list${name:+ $(printf '%q' "$name")}"
    list_all="$a map --list --all${name:+ $(printf '%q' "$name")}"
    _agents_map_list "$name" | SHELL="${BASH:-/bin/bash}" "$(_agents_fzf)" \
        --delimiter "$(printf '\t')" --with-nth '4..' --ansi --layout reverse --no-sort --height 100% \
        --prompt 'map> ' \
        --header 'enter open/go · ctrl-k stop · ctrl-s sweep machine · ctrl-p peek · ctrl-e details · ctrl-r reload · esc quit' \
        --preview "$a map --preview {1} {2} {3}" --preview-window 'down,30%,wrap,border-top' \
        --bind "enter:execute($a map --act go {1} {2} {3})+reload-sync($list)" \
        --bind "ctrl-p:execute($a map --act peek {1} {2} {3})" \
        --bind "ctrl-k,ctrl-x,del:execute($a map --act stop {1} {2} {3}; printf '\\n[press any key] '; read -r -s -n 1)+reload-sync($list)" \
        --bind "ctrl-s:execute($a map --act sweep {1} {2} {3}; printf '\\n[press any key] '; read -r -s -n 1)+reload-sync($list)" \
        --bind "ctrl-e:reload-sync($list_all)" \
        --bind "ctrl-r:reload-sync($list)+refresh-preview" >/dev/null
    return 0
}
