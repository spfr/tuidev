# shellcheck shell=bash
# lib/agents/cool.sh — fan control (`agents cool`), the cooling pack's daemon.
#
# Owns: reading the dev.tuidev.fan daemon's status file, switching its mode,
#   the `agents cool` command, and the cool row the menu reads.
# Uses: config.sh, util.sh (_agents_now), notify.sh (_agents_notify).
# Public: agents_cool, agents_cool_state, _agents_cool_row.
#
# The daemon (lib/fan/tuidev-fan.swift, ./install.sh --pack cooling) runs as
# root and owns the fans. agents only reads its status file (rewritten every
# 2 s while the fans are its own or the SoC is warm, every 10 s otherwise) and
# writes its mode file (root:admin 0664), so nothing here asks for a
# password; the daemon clamps whatever the mode and curve files hold.

_AGENTS_FAN_PLIST="/Library/LaunchDaemons/dev.tuidev.fan.plist"
_AGENTS_FAN_DIR="/Library/Application Support/tuidev/fan"
# Only the test harness (AGENTS_TESTING) points these elsewhere, and it never
# sees the machine's own daemon: unset, they name nothing.
if [[ -n "${AGENTS_TESTING:-}" ]]; then
    _AGENTS_FAN_PLIST="${AGENTS_FAN_PLIST:-/nonexistent/dev.tuidev.fan.plist}"
    _AGENTS_FAN_DIR="${AGENTS_FAN_DIR:-/nonexistent/fan}"
fi

# agents_cool_state — one line, tab-separated:
#   STATE MODE SOC CONTROL RPMS LOW HIGH PRESSURE ERROR STARTING
# STATE: on (the daemon wrote its status in the last 30 s), stale (installed,
# but no fresh status: the daemon stopped), absent (not installed; the rest
# "-"). CONTROL: tuidev while it holds the fans (or couldn't hand them back),
# macos otherwise. RPMS: each fan's speed, comma-separated. SOC: the hottest
# CPU/GPU core, smoothed as the curve reads it, °C. ERROR: why the mode isn't
# applied (the SMC refused the fans, no temperature, a hand-back that
# failed), in the daemon's own words; "-" while all is well; old-daemon when
# the status file has no `proto` line of 2 or more (3 is read like 2 here). Such a daemon predates
# this tuidev and never cleared its `error` line after one failure, so the
# line is not read: nothing is said to fail, only that the daemon is old.
# STARTING: for each fan in RPMS's order, its target while the daemon holds
# it and it reads stopped (below half its minimum: one just taken from rest
# reads 0 until it spins up), else "-"; "-" alone when no fan is starting,
# when there is an ERROR, and with a daemon older than proto 3. From proto 3
# the daemon gives the fans up if one stays stopped (spinUpGrace, 30 s), so
# this never outlasts that; an older one never does, so its fans show their
# rpm. Read from the fan rows (ID ACTUAL TARGET MIN MAX manual|auto).
_AGENTS_COOL_OLD="old-daemon"
agents_cool_state() {
    local file="$_AGENTS_FAN_DIR/status" key a b c d f now updated=0 proto=0
    local mode=- low=- high=- soc=- control=- pressure=- rpms="" error=- starts="" starting=false
    if [[ ! -f "$_AGENTS_FAN_PLIST" ]]; then
        printf 'absent\t-\t-\t-\t-\t-\t-\t-\t-\t-\n'; return 0
    fi
    if [[ -r "$file" ]]; then
        # A fan row: fan ID ACTUAL TARGET MIN MAX manual|auto (a b c d _ f).
        while IFS=$'\t' read -r key a b c d _ f _; do
            case "$key" in
                updated)  [[ "$a" =~ ^[0-9]+$ ]] && updated="$a" ;;
                proto)    [[ "$a" =~ ^[0-9]+$ ]] && proto="$a" ;;
                mode)     mode="$a" low="$b" high="$c" ;;
                soc)      soc="${a%.*}" ;;
                pressure) pressure="$a" ;;
                control)  control="$a" ;;
                fan)      rpms+="${rpms:+,}$b"
                          if [[ "$f" == manual && "$b" =~ ^[0-9]+$ && "$c" =~ ^[0-9]+$ && "$d" =~ ^[0-9]+$ && $c -gt 0 && $((b * 2)) -lt $d ]]; then
                              starts+="${starts:+,}$c"; starting=true
                          else
                              starts+="${starts:+,}-"
                          fi ;;
                error)    [[ -n "$a" ]] && error="$a" ;;
            esac
        done < "$file"
    fi
    _agents_now now
    if [[ $updated -eq 0 || $((now - updated)) -gt 30 ]]; then
        printf 'stale\t%s\t-\t-\t-\t%s\t%s\t-\t-\t-\n' "$mode" "$low" "$high"; return 0
    fi
    [[ $proto -ge 2 ]] || error="$_AGENTS_COOL_OLD"
    # Starting only while the daemon holds the fans and nothing failed (a
    # stray manual fan nobody drives, or one whose hand-back the SMC refused,
    # is not spinning up), and only from a daemon that gives up a fan that
    # never turns (proto 3): an older one would show it starting for good.
    [[ "$control" == tuidev && $starting == true && "$error" == - && $proto -ge 3 ]] || starts=-
    printf 'on\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$mode" "${soc:--}" "$control" "${rpms:--}" "$low" "$high" "$pressure" "$error" "$starts"
}

# _agents_cool_row — the tsv's cool row (agents_tsv): "cool" and the state;
# nothing without the cooling pack.
_agents_cool_row() {
    local s; s="$(agents_cool_state)"
    [[ "$s" == absent$'\t'* ]] || printf 'cool\t%s\n' "$s"
}

# agents_cool [status|cool|auto|quiet|max|off] [--notify]
agents_cool() {
    local what="status" a notify=false
    for a in "$@"; do
        case "$a" in
            --notify) notify=true ;;
            status|cool|auto|quiet|max|off) what="$a" ;;
            *) echo "usage: agents cool [status|cool|auto|quiet|max|off] [--notify]" >&2; return 2 ;;
        esac
    done
    if [[ ! -f "$_AGENTS_FAN_PLIST" ]]; then
        echo "agents: fan control isn't installed (Apple Silicon: tuidev install --pack cooling)" >&2
        return 1
    fi
    if [[ "$what" == status ]]; then
        _agents_cool_print; return
    fi
    local file="$_AGENTS_FAN_DIR/mode" text
    if [[ ! -w "$file" ]]; then
        if id -Gn 2>/dev/null | tr ' ' '\n' | grep -qx admin; then
            echo "agents: can't write $file (it should be root:admin 0664; reinstall: tuidev install --pack cooling)" >&2
        else
            echo "agents: only an admin user can switch the fans (the mode file is root:admin 0664)" >&2
        fi
        return 1
    fi
    printf '%s\n' "$what" > "$file" || return 1
    # What was asked for, not what the fans do: the daemon acts on it within
    # a second, and whether macOS lets it have the fans shows only once it
    # has tried (about 5 s a fan), in the status. The banner says the same.
    case "$what" in
        cool)  text="Fans: asked for cool (palms first, from 55 °C)" ;;
        auto)  text="Fans: asked for balanced (they follow the SoC's temperature)" ;;
        quiet) text="Fans: asked for quiet (from 70 °C)" ;;
        max)   text="Fans: asked for full speed until you switch back" ;;
        off)   text="Fans: asked to leave them to macOS" ;;
    esac
    echo "$text (the daemon acts on it at once; agents cool shows whether the fans follow)"
    [[ "$notify" == true ]] && _agents_notify "$text"
    return 0
}

_agents_cool_print() {
    local state mode soc control rpms low high pressure error starts i=0 r s rpm line
    IFS=$'\t' read -r state mode soc control rpms low high pressure error starts <<<"$(agents_cool_state)"
    if [[ "$state" == stale ]]; then
        echo "fans: the dev.tuidev.fan daemon isn't running (sudo launchctl bootstrap system $_AGENTS_FAN_PLIST; its log: /var/log/tuidev-fan.log)"
        return 1
    fi
    line="fans: "
    if [[ "$control" == tuidev ]]; then line+="tuidev holds them"; else line+="macOS runs them"; fi
    line+=" · mode $mode"
    case "$mode" in cool|auto|quiet) line+=" (${low}–${high} °C)" ;; esac
    echo "$line"
    echo "SoC: ${soc} °C (hottest CPU/GPU core) · thermal pressure: $(agents_thermal_name "$pressure")"
    # A fan the daemon has just taken from rest reads 0 until it spins up:
    # "starting", with the speed asked for, never "0 rpm".
    IFS=, read -r -a r <<<"$rpms"
    IFS=, read -r -a s <<<"${starts:--}"
    for rpm in ${r[@]+"${r[@]}"}; do
        if [[ "${s[$i]:-}" =~ ^[0-9]+$ ]]; then echo "fan $i: starting (target ${s[$i]} rpm)"
        else echo "fan $i: $rpm rpm"; fi
        i=$((i + 1))
    done
    # An older daemon can't say whether the mode is applied: say how to
    # rebuild it (root's, so sudo asks once), and don't fail a healthy one.
    if [[ "$error" == "$_AGENTS_COOL_OLD" ]]; then
        echo "the fan daemon is older than this tuidev and can't say whether the mode is applied; rebuild it: tuidev install --pack cooling (asks for your password once)"
        return 0
    fi
    # The mode is set and not applied: say why, and fail. With CONTROL still
    # tuidev, what failed is handing the fans back.
    if [[ -n "$error" && "$error" != - ]]; then
        if [[ "$control" == tuidev ]]; then echo "the daemon can't hand the fans back to macOS: $error"
        else echo "the daemon can't run the fans: $error"; fi
        return 1
    fi
    return 0
}
