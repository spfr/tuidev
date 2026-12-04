#!/bin/bash
# The menu as tuidev's front door: Settings, Guide, the health line, the
# one-time Welcome row, and SwiftBar started at login.
#   - `agents bar start [--login]`, `guide`, `check`, `fix` (lib/agents/bar.sh)
#   - the doctor's menu rows and `agents tsv`'s health rows, with the hooks'
#     answer cached (lib/agents/doctor.sh)
#   - the plugin's footer over a replayed `agents tsv`
#     (configs/swiftbar/agents.10s.sh): every state of the health line, the
#     switches showing what is in effect, an older agents that sends neither
#     a health row nor the settings, and text that must not become an action
# A throwaway HOME. `open`, `pgrep`, `tuidev`, osascript and the notifiers are
# stubs on PATH, and SwiftBar is looked for only in a folder of the test's:
# nothing here starts, asks or changes anything real.
# Run: bash scripts/lib/test_agents_menu.sh  -> exit 0 on pass.

# Tests change variables inside ( … ) on purpose; the stubs are called by the
# sourced functions.
# shellcheck disable=SC2030,SC2031,SC2034,SC2329
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
PLUGIN="$REPO_DIR/configs/swiftbar/agents.10s.sh"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT
for v in $(compgen -v AGENTS_) XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME CLAUDE_CONFIG_DIR TUIDEV_STATE_DIR SWIFTBAR SWIFTBAR_PLUGIN_REFRESH_REASON PAGER; do unset "$v"; done
export HOME="$tmp/home" NO_COLOR=1 AGENTS_TESTING=1
export AGENTS_CONF="$tmp/none.conf" AGENTS_RUN_DIR="$tmp/run" AGENTS_DATA_DIR="$tmp/data"
STATE="$HOME/.config/tuidev"
mkdir -p "$HOME/.local/bin" "$HOME/.claude" "$HOME/Library/LaunchAgents" "$STATE" "$tmp/run" "$tmp/data" "$tmp/bin" "$tmp/apps"
# What would have been opened, and by whom. pgrep says whether SwiftBar runs.
printf '#!/bin/sh\necho "open $*" >> "%s/calls"\n' "$tmp" > "$tmp/bin/open"
printf '#!/bin/sh\necho "xdg-open $*" >> "%s/calls"\n' "$tmp" > "$tmp/bin/xdg-open"
# SB_OTHER=1: only another user's SwiftBar runs (a shared Mac), which a
# pgrep without -U and this uid finds.
cat > "$tmp/bin/pgrep" <<'EOF2'
#!/bin/sh
mine="" prev=""
for a; do [ "$prev" = -U ] && [ "$a" = "$(id -u)" ] && mine=1; prev="$a"; done
[ "${SB_RUNNING:-0}" = 1 ] && exit 0
[ "${SB_OTHER:-0}" = 1 ] && [ -z "$mine" ] && exit 0
exit 1
EOF2
for n in osascript terminal-notifier notify-send; do printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/$n"; done
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"

# shellcheck source=../../bin/agents disable=SC1091
. "$REPO_DIR/bin/agents"

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }
calls() { cat "$tmp/calls" 2>/dev/null || true; }
reset_calls() { rm -f "$tmp/calls"; }
OSTYPE=darwin25   # the menu is macOS's; this runs on Linux CI too
PLIST="$HOME/Library/LaunchAgents/dev.tuidev.swiftbar.plist"

# --- 1. agents bar start ---------------------------------------------------------------------
export AGENTS_APP_DIRS="$tmp/apps"
reset_calls
if agents_bar_start 2>/dev/null; then fail "bar start succeeded with no SwiftBar installed"; fi
agents_bar_start --login || fail "bar start --login failed with no SwiftBar (a login must stay quiet)"
[[ -z "$(calls)" ]] || fail "bar start opened something with no SwiftBar: $(calls)"
mkdir -p "$tmp/apps/SwiftBar.app"
agents_bar_start --login
[[ "$(calls)" == "open -g -a SwiftBar" ]] || fail "bar start --login did not open SwiftBar in the background: $(calls)"
reset_calls
SB_RUNNING=1 agents_bar_start --login; SB_RUNNING=1 agents_bar_start
[[ -z "$(calls)" ]] || fail "bar start opened a SwiftBar that runs already: $(calls)"
SB_OTHER=1 agents_bar_start --login
[[ "$(calls)" == "open -g -a SwiftBar" ]] || fail "another user's SwiftBar kept bar start from opening yours: $(calls)"
reset_calls
( AGENTS_BAR_LOGIN=0; agents_bar_start --login )
[[ -z "$(calls)" ]] || fail "bar start --login ran under AGENTS_BAR_LOGIN=0: $(calls)"
( AGENTS_BAR_LOGIN=0; agents_bar_start )
[[ "$(calls)" == "open -g -a SwiftBar" ]] || fail "a bar start you typed did nothing under AGENTS_BAR_LOGIN=0: $(calls)"
reset_calls
( OSTYPE=linux-gnu; agents_bar_start --login; agents_bar_start 2>/dev/null )
[[ -z "$(calls)" ]] || fail "bar start opened something off macOS: $(calls)"
rc=0; agents_bar_start --nope 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "bar start --nope: exit $rc"
pass "bar start opens SwiftBar only when it is installed and not running (yours: another user's does not count); --login is silent without it and does nothing under AGENTS_BAR_LOGIN=0; nothing off macOS"

# --- 2. agents bar guide, check, fix -----------------------------------------------------------------
# The guide's section is where the code says it is.
[[ "$(grep -c "^### $_AGENTS_BAR_GUIDE_FIND\$" "$REPO_DIR/docs/agent-workflows.md")" == 1 ]] \
    || fail "docs/agent-workflows.md has no single heading matching '$_AGENTS_BAR_GUIDE_FIND' (bar.sh: _AGENTS_BAR_GUIDE_FIND)"
[[ "$(grep -c "$_AGENTS_BAR_GUIDE_FIND" "$REPO_DIR/docs/agent-workflows.md")" == 1 ]] \
    || fail "'$_AGENTS_BAR_GUIDE_FIND' is in docs/agent-workflows.md more than once: less would stop at the first"
slug="$(sed -n 's/^### \(Menu bar .*\)$/\1/p' "$REPO_DIR/docs/agent-workflows.md" | tr '[:upper:]' '[:lower:]' | tr -d '(),' | tr ' ' '-')"
[[ "#$slug" == "$_AGENTS_BAR_GUIDE_ANCHOR" ]] || fail "the guide's anchor is $_AGENTS_BAR_GUIDE_ANCHOR, the heading's is #$slug"
[[ -f "$REPO_DIR/docs/CHEATSHEET.md" ]] || fail "docs/CHEATSHEET.md is gone: bar guide cheatsheet opens it"
# No terminal (a click): the page on GitHub.
reset_calls; : > "$AGENTS_RUN_DIR/bar.welcome"
agents_bar_guide menu >/dev/null
[[ "$(calls)" == "open https://github.com/spfr/tuidev/blob/main/docs/agent-workflows.md#menu-bar-swiftbar-macos" ]] || fail "bar guide: $(calls)"
[[ -e "$AGENTS_RUN_DIR/bar.welcome" ]] || fail "bar guide without --welcome dropped the Welcome row"
reset_calls
agents_bar_guide cheatsheet --welcome >/dev/null
[[ "$(calls)" == "open https://github.com/spfr/tuidev/blob/main/docs/CHEATSHEET.md" ]] || fail "bar guide cheatsheet: $(calls)"
[[ ! -e "$AGENTS_RUN_DIR/bar.welcome" ]] || fail "bar guide --welcome left the Welcome row"
reset_calls
( OSTYPE=linux-gnu; agents_bar_guide >/dev/null )
[[ "$(calls)" == "xdg-open https://github.com/"*"agent-workflows.md#menu-bar-swiftbar-macos" ]] || fail "bar guide on Linux: $(calls)"
rc=0; agents_bar_guide nope 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "bar guide nope: exit $rc"
# In a terminal, with tuidev beside agents: its own copy, at the menu's section.
AGENTS_PATH="$tmp/inst/agents"; mkdir -p "$tmp/inst"
# shellcheck disable=SC2016  # the stub's own variables
printf '#!/bin/sh\necho "tuidev $* [PAGER=${PAGER:-}]" >> "%s/calls"\nexit "${TUIDEV_RC:-0}"\n' "$tmp" > "$tmp/inst/tuidev"
chmod +x "$tmp/inst/tuidev"
reset_calls
( _agents_bar_tty() { return 0; }; agents_bar_guide menu )
[[ "$(calls)" == "tuidev docs agent-workflows [PAGER=less '+/Menu bar .SwiftBar, macOS.']" ]] || fail "bar guide in a terminal: $(calls)"
reset_calls
( _agents_bar_tty() { return 0; }; PAGER="less -R" agents_bar_guide menu; PAGER=bat agents_bar_guide menu; agents_bar_guide cheatsheet )
[[ "$(calls)" == "tuidev docs agent-workflows [PAGER=less -R '+/Menu bar .SwiftBar, macOS.']"$'\n'"tuidev docs agent-workflows [PAGER=bat]"$'\n'"tuidev docs CHEATSHEET [PAGER=]" ]] \
    || fail "bar guide with a pager of yours, and the cheatsheet: $(calls)"
reset_calls
( _agents_bar_tty() { return 0; }; TUIDEV_RC=1 agents_bar_guide menu >/dev/null )
[[ "$(calls | tail -1)" == "open https://github.com/"* ]] || fail "bar guide did not fall back to the page when tuidev docs failed: $(calls)"
reset_calls
agents_bar_guide menu >/dev/null
[[ "$(calls)" == "open https://"* ]] || fail "bar guide with tuidev but no terminal did not open the page: $(calls)"
# check and fix.
reset_calls
agents_bar_check; agents_bar_fix >/dev/null
[[ "$(calls)" == "tuidev check [PAGER=]"$'\n'"tuidev update --configs [PAGER=]" ]] || fail "bar check and fix: $(calls)"
rm -f "$tmp/inst/tuidev"; reset_calls
( agents_doctor() { echo "doctor ran"; }; [[ "$(agents_bar_check)" == "doctor ran" ]] ) || fail "bar check without tuidev did not run agents doctor"
if agents_bar_fix >/dev/null 2>&1; then fail "bar fix succeeded without tuidev"; fi
rc=0; agents_bar nope 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "agents bar nope: exit $rc"
AGENTS_PATH="$HOME/.local/bin/agents"
pass "bar guide: tuidev's own copy at the menu's section in a terminal, else the page on GitHub; --welcome drops the Welcome row; bar check and fix run tuidev's"

# --- 3. The doctor's menu rows ------------------------------------------------------------------------
row() { printf '%s\n' "$_AGENTS_DOCTOR_ROWS" | awk -F '\t' -v n="$1" '$2 == n'; }
menu_rows() { _AGENTS_DOCTOR_ROWS=""; _agents_doctor_menu; }
rm -rf "$tmp/apps/SwiftBar.app"
menu_rows
[[ -z "$_AGENTS_DOCTOR_ROWS" ]] || fail "menu rows with no pack record and no SwiftBar: $_AGENTS_DOCTOR_ROWS"
mkdir -p "$tmp/apps/SwiftBar.app" "$tmp/plugins"
P="$tmp/plugins/agents.1m.sh"
printf '3.30.0\t%s\n' "$P" > "$STATE/bar.plugin"; echo 3.30.0 > "$STATE/version"
menu_rows
[[ "$(row "menu plugin")" == fail$'\t'"menu plugin"$'\t'"not at "*$'\t'"tuidev update --configs" ]] || fail "a plugin that is gone: $(row "menu plugin")"
[[ "$(row "menu at login")" == warn$'\t'"menu at login"$'\t'*$'\t'"tuidev update --configs" ]] || fail "SwiftBar with no login job: $(row "menu at login")"
: > "$P"; : > "$PLIST"
menu_rows
[[ "$(row "menu plugin")" == ok$'\t'"menu plugin"$'\t'"tuidev 3.30.0's, at "* ]] || fail "the plugin in place: $(row "menu plugin")"
[[ "$(row "menu at login")" == ok$'\t'* ]] || fail "the login job in place: $(row "menu at login")"
echo 3.31.0 > "$STATE/version"; menu_rows
[[ "$(row "menu plugin")" == warn$'\t'"menu plugin"$'\t'"installed from tuidev 3.30.0, older"*$'\t'"tuidev update --configs" ]] || fail "an older plugin: $(row "menu plugin")"
# An install in progress: the plugin is the new one, the version not yet written.
echo 3.29.0 > "$STATE/version"; menu_rows
[[ "$(row "menu plugin")" == ok$'\t'* ]] || fail "a plugin newer than the recorded version is a fault: $(row "menu plugin")"
echo 3.30.0 > "$STATE/version"
: > "$tmp/plugins/other.sh"
AGENTS_BAR_SELF="$tmp/plugins/other.sh" menu_rows
[[ "$(row "menu plugin")" == warn$'\t'"menu plugin"$'\t'"SwiftBar runs another copy"* ]] || fail "another copy under SwiftBar: $(row "menu plugin")"
AGENTS_BAR_SELF="$P" menu_rows
[[ "$(row "menu plugin")" == ok$'\t'* ]] || fail "the recorded copy under SwiftBar: $(row "menu plugin")"
rm -f "$PLIST"; AGENTS_BAR_LOGIN=0 menu_rows
[[ "$(row "menu at login")" == skip$'\t'"menu at login"$'\t'"tuidev does not start SwiftBar at login (AGENTS_BAR_LOGIN=0)"* ]] || fail "login turned off is a choice: $(row "menu at login")"
( OSTYPE=linux-gnu; menu_rows; [[ -z "$_AGENTS_DOCTOR_ROWS" ]] ) || fail "menu rows off macOS"
: > "$PLIST"
pass "doctor: the menu plugin (gone, older, another copy, in place) and SwiftBar at login (job, no job, turned off); nothing off macOS"

# --- 4. agents tsv's health rows, and the hooks' cached answer ---------------------------------------------
now="$(date +%s)"; echo "$now" > "$AGENTS_DATA_DIR/sample.stamp"
HOOK_ASKS=0 HOOK_ROW=ok
_agents_doctor_hooks() {
    echo x >> "$tmp/hook-asks"
    case "$HOOK_ROW" in
        ok)   _agents_doctor_row ok hooks "3 command(s) call this agents" ;;
        warn) _agents_doctor_row warn hooks "no hook calls agents" "tuidev update --configs" ;;
        skip) _agents_doctor_row skip hooks "jq is not installed" ;;
        odd)  _agents_doctor_row warn hooks "settings.json is not valid JSON" "jq . settings.json" ;;
    esac
}
asks() { if [[ -f "$tmp/hook-asks" ]]; then grep -c . "$tmp/hook-asks"; else echo 0; fi; }
health() { _AGENTS_DOCTOR_ROWS="kept"; _agents_health_rows; [[ "$_AGENTS_DOCTOR_ROWS" == kept ]] || fail "the health rows changed the doctor's"; }
out="$(health)"
[[ "$out" == $'health\tversion\t3.30.0\ton' ]] || fail "all good: $out"
out="$(health; health)"
[[ "$(asks)" == 1 ]] || fail "the hooks were asked $(asks) times in three refreshes, not once"
IFS=$'\t' read -r c_at c_st < "$AGENTS_RUN_DIR/health.hooks"
[[ "$c_at" =~ ^[0-9]+$ && "$c_st" == ok ]] || fail "the cached answer: $(cat "$AGENTS_RUN_DIR/health.hooks")"
# settings.json changed: asked again, at once.
sleep 1; echo '{}' > "$HOME/.claude/settings.json"
out="$(HOOK_ROW=warn health)"
[[ "$(asks)" == 2 ]] || fail "a settings.json newer than the answer did not ask again"
[[ "$out" == $'health\tversion\t3.30.0\ton\nhealth\tproblem\thooks\tClaude Code\'s hooks do not call agents' ]] || fail "hooks not calling agents: $out"
sleep 1; touch "$AGENTS_RUN_DIR/health.hooks"
out="$(HOOK_ROW=ok health)"
[[ "$(asks)" == 2 && "$out" == *$'problem\thooks'* ]] || fail "a fresh answer was not reused"
# An hour old: asked again. A skip, or a warning tuidev has no command for, is not the menu's to show.
printf '%s\tbad\n' "$((now - 3601))" > "$AGENTS_RUN_DIR/health.hooks"
out="$(HOOK_ROW=skip health)"
[[ "$(asks)" == 3 && "$out" != *problem* ]] || fail "an hour-old answer was not asked again, or a skip is a problem: $out"
printf 'junk\n' > "$AGENTS_RUN_DIR/health.hooks"
out="$(HOOK_ROW=odd health)"
[[ "$(asks)" == 4 && "$out" != *problem* ]] || fail "a damaged cache was trusted, or a warning the menu's click does not repair is a problem: $out"
# Everything at once, in the menu's order; then each alone.
rm -f "$PLIST" "$P" "$AGENTS_RUN_DIR/health.hooks"; echo "$((now - 700))" > "$AGENTS_DATA_DIR/sample.stamp"
out="$(HOOK_ROW=warn health | cut -f2-3 | tr '\n\t' '  ')"
[[ "$out" == "version 3.30.0 problem sampler problem hooks problem plugin problem login " ]] || fail "every problem, in order: $out"
out="$(HOOK_ROW=warn health)"
[[ "${out%%$'\n'*}" == $'health\tversion\t3.30.0\tmissing' ]] || fail "SwiftBar with no login job: ${out%%$'\n'*}"
out="$(AGENTS_SAMPLER=0 AGENTS_BAR_LOGIN=0 health)"
[[ "$out" != *sampler* && "$out" != *$'problem\tlogin'* && "$out" == $'health\tversion\t3.30.0\toff'* ]] || fail "a sampler and a login you turned off are not problems: $out"
rm -f "$STATE/version" "$STATE/bar.plugin" "$AGENTS_RUN_DIR/health.hooks"; echo "$now" > "$AGENTS_DATA_DIR/sample.stamp"
rm -rf "$tmp/apps/SwiftBar.app"
[[ "$(HOOK_ROW=ok health)" == $'health\tversion\t-\t-' ]] || fail "no install record, no SwiftBar: $(HOOK_ROW=ok health)"
[[ "$(OSTYPE=linux-gnu; HOOK_ROW=ok health)" == $'health\tversion\t-\t-' ]] || fail "off macOS"
pass "health rows: the version and the login state, then sampler, hooks, plugin and login when they are not working; the hooks asked once an hour, or when settings.json changes"

# --- 5. The plugin's footer ------------------------------------------------------------------------------------
mkdir -p "$tmp/menu"
# shellcheck disable=SC2016  # $1 belongs to the stub
printf '#!/bin/bash\n[[ "$1" == tsv ]] && cat "%s"\n' "$tmp/tsv" > "$tmp/menu/agents"
chmod +x "$tmp/menu/agents"
SYS=$'sys\t23\t7.8\t14\t66\tnormal\t85\tdischarging'
MEMG_ON=$'memg\ton\t812\t8388608\t25165824\t0\t-\t-\t-\t0'
CONFS=$'conf\tAGENTS_AUTO_REAP\t0\nconf\tAGENTS_MEM_GUARD\tkill\nconf\tAGENTS_DESKTOP\t1\nconf\tAGENTS_BAR_LOGIN\t1'
# menu LINES… — the menu over those tsv lines.
menu() { printf '%s\n' "$@" > "$tmp/tsv"; AGENTS_BIN="$tmp/menu/agents" bash "$PLUGIN" 2>&1; }
top() { printf '%s\n' "$m" | grep -v '^-' | sed 's/ | .*//'; }
has() { [[ "$m" == *"$1"* ]] || fail "$2: no '$1' in: $(printf '%s\n' "$m" | tail -40)"; }
hasnt() { [[ "$m" != *"$1"* ]] || fail "$2: '$1' in: $(printf '%s\n' "$m" | grep -F -- "$1")"; }
A="bash=\"$tmp/menu/agents\""

# An older agents: no health row, no settings. Settings and Guide all the same.
m="$(menu "$SYS")"
has "Settings… | $A terminal=false param1=config param2=--edit" "an older agents"
has "--Edit all settings… | $A terminal=false param1=config param2=--edit" "an older agents"
has "Guide | sfimage=book $A terminal=false param1=bar param2=guide param3=menu" "an older agents"
has "--Cheatsheet | $A terminal=false param1=bar param2=guide param3=cheatsheet" "an older agents"
has "--Check this install | $A param1=open-term terminal=false param2=--hold param3=bar param4=check" "an older agents"
hasnt "param2=set" "an older agents is offered no switch it cannot show the state of"
hasnt "all good" "an older agents sends no health row: nothing is claimed"
hasnt "Welcome" "no bar.welcome"
[[ "$(top | tail -4 | tr '\n' '/')" == "Open agents watch/Settings…/Guide/Refresh/" ]] || fail "the footer's order: $(top | tail -5 | tr '\n' '/')"
[[ "$(printf '%s\n' "$m" | grep -c '^---$')" -le 5 ]] || fail "the footer added a separator"
pass "the plugin: Settings… and Guide are always at the top level, with an agents that sends neither health nor settings; no switches and no health claim then"

# All good.
m="$(menu "$SYS" "$MEMG_ON" $'health\tversion\t9.9.9\ton' "$CONFS")"
has "tuidev 9.9.9 · all good · starts at login | size=12 sfimage=checkmark.seal" "all good"
has "param2=--hold param3=bar param4=check symbolize=false" "all good opens the check"
has "--Stop runaway processes | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_MEM_GUARD param4=kill param5=--notify checked=true" "the guard's mode"
has "--Warn only | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_MEM_GUARD param4=warn param5=--notify"$'\n' "the guard's other modes are not checked"
has "--Off | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_MEM_GUARD param4=off param5=--notify"$'\n' "the guard's other modes are not checked"
has "--Watch desktop apps (Codex, Antigravity) | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_DESKTOP param4=0 param5=--notify checked=true" "desktop on"
has "--Clean up leftovers automatically | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_AUTO_REAP param4=1 param5=--notify"$'\n' "auto-reap off"
has "--Start at login | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_BAR_LOGIN param4=0 param5=--notify checked=true" "login on"
[[ "$(printf '%s\n' "$m" | grep -c 'param2=set')" == 6 ]] || fail "not the six switches: $(printf '%s\n' "$m" | grep 'param2=set')"
[[ "$(top | tail -5 | tr '\n' '/')" == "tuidev 9.9.9 · all good · starts at login/Open agents watch/Settings…/Guide/Refresh/" ]] || fail "the footer with the health line: $(top | tail -6 | tr '\n' '/')"
# The other way round: each switch shows what is in effect, and a click flips it.
m="$(menu "$SYS" $'memg\toff\t-\t8388608\t25165824\t0\t-\t-\t-\t0' $'health\tversion\t9.9.9\toff' $'conf\tAGENTS_AUTO_REAP\t1\nconf\tAGENTS_MEM_GUARD\toff\nconf\tAGENTS_DESKTOP\t0\nconf\tAGENTS_BAR_LOGIN\t0')"
has "tuidev 9.9.9 · all good · not started at login by tuidev |" "login off is said, and is not a problem"
has "param3=AGENTS_MEM_GUARD param4=off param5=--notify checked=true" "guard off"
has "param3=AGENTS_MEM_GUARD param4=kill param5=--notify"$'\n' "guard off"
has "param3=AGENTS_DESKTOP param4=1 param5=--notify"$'\n' "desktop off"
has "param3=AGENTS_AUTO_REAP param4=0 param5=--notify checked=true" "auto-reap on"
has "param3=AGENTS_BAR_LOGIN param4=1 param5=--notify"$'\n' "login off"
m="$(menu "$SYS" "$MEMG_ON" $'health\tversion\t-\t-' "$CONFS")"
has "tuidev · all good | size=12" "no recorded version, no SwiftBar state"
pass "the plugin: all good with the version and the login state; each switch shows what is in effect and flips it with a fixed agents config set"

# Each problem, with its repair.
m="$(menu "$SYS" $'memg\tstopped\t-\t8388608\t25165824\t0\t-\t-\t-\t0' $'health\tversion\t9.9.9\ton' "$CONFS")"
has "tuidev 9.9.9 · the memory guard is not running | size=12 sfimage=exclamationmark.triangle" "guard stopped"
has "$A terminal=false refresh=true param1=mem param2=restart symbolize=false" "guard stopped: the line restarts it"
has "--Restart the memory guard | $A terminal=false refresh=true param1=mem param2=restart" "guard stopped"
hasnt "all good" "guard stopped"
m="$(menu "$SYS" $'memg\tstalled\t812\t8388608\t25165824\t0\t-\t-\t-\t0' $'health\tversion\t9.9.9\ton' $'health\tproblem\tlogin\tSwiftBar does not start at login' "$CONFS")"
has "tuidev 9.9.9 · the memory guard has stalled (+1 more) |" "the guard first, and how many more"
m="$(menu "$SYS" "$MEMG_ON" $'health\tversion\t9.9.9\ton' $'health\tproblem\tsampler\tno sample in the last 10 minutes' "$CONFS")"
has "tuidev 9.9.9 · no sample in the last 10 minutes | size=12" "sampler"
has "param1=open-term terminal=false param2=--hold param3=doctor param4=--fix symbolize=false" "sampler: agents doctor --fix"
for p in "hooks:Claude Code's hooks do not call agents" "plugin:this menu is from the older tuidev 3.29.0" "login:SwiftBar does not start at login"; do
    m="$(menu "$SYS" "$MEMG_ON" $'health\tversion\t9.9.9\tmissing' $'health\tproblem\t'"${p%%:*}"$'\t'"${p#*:}" "$CONFS")"
    has "tuidev 9.9.9 · ${p#*:} | size=12 sfimage=exclamationmark.triangle" "${p%%:*}"
    has "param1=open-term terminal=false param2=--hold param3=bar param4=fix symbolize=false" "${p%%:*}: tuidev update --configs"
    has "--Repair it (tuidev update --configs) |" "${p%%:*}"
    has "--Check this install |" "${p%%:*}"
    hasnt "all good" "${p%%:*}"
done
# Text from a row never becomes an action, a submenu or a second line.
m="$(menu "$SYS" "$MEMG_ON" $'health\tversion\t9.9.9; rm\ton' $'health\tproblem\thooks\t--x | bash=/bin/evil param1=boom' $'health\tproblem\tBAD NAME\tignored' "$CONFS")"
# (What follows the first " | " is what SwiftBar reads as parameters.)
if printf '%s\n' "$m" | sed -n 's/^[^|]* | //p' | grep -q 'evil'; then fail "a problem's text became an action: $(printf '%s\n' "$m" | grep evil)"; fi
[[ "$(printf '%s\n' "$m" | grep -c 'evil')" == 1 ]] || fail "a problem's text made a second line: $(printf '%s\n' "$m" | grep evil)"
hasnt "9.9.9; rm" "a version that is not one was shown"
has "tuidev · x ¦ bash=/bin/evil param1=boom | size=12" "hostile text is shown as text"
if printf '%s\n' "$m" | grep 'bash="' | grep -v "bash=\"$tmp/menu/agents\"" | grep -v "bash=\"$PLUGIN\"" | grep -q .; then
    fail "the menu runs something that is not agents or the plugin: $(printf '%s\n' "$m" | grep 'bash="' | grep -v "$tmp/menu/agents" | grep -v "$PLUGIN")"
fi
pass "the plugin: each problem on the health line with its repair (the guard restarted; agents doctor --fix; tuidev update --configs), the count of the rest, and text that stays text"

# Welcome: once, at the top; with tuidev beside agents the guide opens in a terminal.
: > "$AGENTS_RUN_DIR/bar.welcome"
m="$(menu "$SYS" "$MEMG_ON" $'health\tversion\t9.9.9\ton' "$CONFS")"
has "Welcome: start with the guide | sfimage=hand.wave" "bar.welcome"
has "$A terminal=false param1=bar param2=guide param3=menu param4=--welcome" "the Welcome row dismisses itself"
[[ "$(top | sed -n 2p)" == "Welcome: start with the guide" ]] || fail "Welcome is not the first row under the title: $(top | head -3 | tr '\n' '/')"
printf '#!/bin/sh\n' > "$tmp/menu/tuidev"; chmod +x "$tmp/menu/tuidev"
m="$(menu "$SYS" "$MEMG_ON" $'health\tversion\t9.9.9\ton' "$CONFS")"
has "Welcome: start with the guide | sfimage=hand.wave" "bar.welcome, tuidev installed"
has "$A param1=open-term terminal=false param2=bar param3=guide param4=menu param5=--welcome" "Welcome with tuidev: its own copy, in a terminal"
has "--Open the guide | $A param1=open-term terminal=false param2=bar param3=guide param4=menu sfimage=book" "the guide with tuidev"
has "--Cheatsheet | $A param1=open-term terminal=false param2=bar param3=guide param4=cheatsheet" "the cheatsheet with tuidev"
rm -f "$AGENTS_RUN_DIR/bar.welcome" "$tmp/menu/tuidev"
m="$(menu "$SYS" "$MEMG_ON" $'health\tversion\t9.9.9\ton' "$CONFS")"
hasnt "Welcome" "the mark is gone"
pass "the plugin: the Welcome row while bar.welcome is there, first, opening the guide and dismissing itself; with tuidev installed the guide opens in a terminal"

# --- 6. Stopping a process from the menu ----------------------------------------------------------------------
# One click stops only what `agents reap` takes without --all: a stale tree
# whose verdict is "safe to stop". Everything else asks in a terminal (the
# click opens `agents kill|term|reap …` there, without -y). Read off the
# rendered menu, against the verdicts (the need rows) of the snapshot it was
# rendered from.
#
# stops_unasked TSV — over a menu on stdin, each row that breaks the rule:
#   - a click that runs agents kill, term or reap itself (not through
#     open-term) with --all, with no PID@START, as reap, or on a process
#     whose verdict is not "stop" (check first, leave it, informational, or
#     none at all); with -y, on one that is not a stale tree;
#   - a row that opens kill, term or reap in a terminal with -y, --confirm-gui
#     or --notify: the terminal's own question is the confirmation;
#   - any other click that passes --all, but `agents forward close --all`
#     (which closes ssh forwards of your own; it stops no agent's process).
stops_unasked() {
    awk -v tsv="$1" '
        BEGIN {
            while ((getline line < tsv) > 0) {
                split(line, f, "\t")
                if (f[1] == "need" && !(f[2] in act)) { act[f[2]] = f[5]; flag[f[2]] = f[4] }
            }
        }
        function param(n,    s) {
            s = $0
            if (!match(s, " param" n "=[^ ]*")) return ""
            s = substr(s, RSTART, RLENGTH); sub(/^[^=]*=/, "", s); return s
        }
        / bash="/ {
            p1 = param(1); words = ""; ntok = 0; bad = ""
            for (i = 2; i <= 40; i++) {
                w = param(i); if (w == "") break
                words = words " " w
            }
            words = words " "
            if (p1 == "kill" || p1 == "term" || p1 == "reap") {
                if (p1 == "reap") bad = "reap from a click"
                if (words ~ / --all /) bad = "--all from a click"
                yes = (words ~ / (-y|--yes) /)
                n = split(words, w2, " ")
                for (i = 1; i <= n; i++) if (w2[i] ~ /^[0-9]+@/) {
                    ntok++; pid = w2[i]; sub(/@.*/, "", pid)
                    if (act[pid] != "stop") bad = "pid " pid " is not safe to stop (" (pid in act ? act[pid] : "no verdict") ")"
                    else if (yes && flag[pid] != "stale") bad = "pid " pid " without a question, and it is not a stale tree"
                }
                if (!ntok) bad = "no PID@START"
            } else if (p1 == "open-term" && words ~ /^ (--hold )?(kill|term|reap) /) {
                if (words ~ / (-y|--yes|--confirm-gui|--notify) /) bad = "the terminal is told not to ask"
            } else if (words ~ / --all / && !(p1 == "forward" && param(2) == "close")) {
                bad = "--all from a click"
            }
            if (bad != "") print bad ": " $0
        }'
}
# reap_set TSV — the stale trees `agents reap` takes without --all, as
# " PID@START…", in the order the snapshot lists them.
reap_set() {
    awk -F '\t' '$1 == "need" && !($2 in act) { act[$2] = $5; flag[$2] = $4 }
        $1 == "stale" && flag[$2] == "stale" && act[$2] == "stop" { printf " %s@%s", $2, $9 }' "$1"
}
# row_tokens ROW — " PID@START…" of the row's parameters.
row_tokens() { printf '%s\n' "$1" | tr ' ' '\n' | sed -n 's/^param[0-9]*=\([0-9][0-9]*@.*\)$/ \1/p' | tr -d '\n'; }
VIEW="$A param1=open-term terminal=false param2=--hold"

# The checker itself: it must see each kind of row it is there to catch.
: > "$tmp/none.tsv"
printf 'need\t7\tS7\tstale\tcheck\nneed\t8\tS8\tstale\tstop\nneed\t9\tS9\tstuck\tstop\n' > "$tmp/v.tsv"
for bad in "X | $A terminal=false refresh=true param1=kill param2=-y param3=--notify param4=7@S7" \
           "X | $A terminal=false refresh=true param1=kill param2=--confirm-gui param3=--notify param4=7@S7" \
           "X | $A terminal=false refresh=true param1=term param2=-y param3=--notify param4=6@S6" \
           "X | $A terminal=false refresh=true param1=kill param2=-y param3=--notify param4=8@S8 param5=7@S7" \
           "X | $A terminal=false refresh=true param1=kill param2=-y param3=--notify param4=9@S9" \
           "X | $A terminal=false refresh=true param1=reap param2=--all" \
           "X | $A terminal=false refresh=true param1=reap" \
           "X | $A terminal=false refresh=true param1=kill param2=-y" \
           "X | $A terminal=false refresh=true param1=mem param2=unmute param3=--all" \
           "X | $VIEW param3=kill param4=-y param5=7@S7" \
           "X | $VIEW param3=reap param4=--all param5=-y" \
           "X | $A param1=open-term terminal=false param2=kill param3=--confirm-gui param4=7@S7"; do
    [[ -n "$(printf '%s\n' "$bad" | stops_unasked "$tmp/v.tsv")" ]] || fail "the checker passes: $bad"
done
for good in "X | $A terminal=false refresh=true param1=kill param2=-y param3=--notify param4=--if-safe param5=8@S8" \
            "X | $A terminal=false refresh=true param1=kill param2=-y param3=--notify param4=8@S8" \
            "X | $A terminal=false refresh=true param1=kill param2=--confirm-gui param3=--notify param4=9@S9" \
            "X | $VIEW param3=kill param4=7@S7" "X | $VIEW param3=term param4=6@S6" "X | $VIEW param3=reap param4=--all" \
            "X | $A terminal=false refresh=true param1=forward param2=close param3=--all" \
            "X | $A terminal=false param1=jump param2=--notify param3=7@S7"; do
    [[ -z "$(printf '%s\n' "$good" | stops_unasked "$tmp/v.tsv")" ]] || fail "the checker refuses: $(printf '%s\n' "$good" | stops_unasked "$tmp/v.tsv")"
done

# A recorded `agents tsv` (the golden suite's): sessions with flagged commands
# of every verdict, duplicates, seven stale trees (two of them servers to
# "check first"), two hogs.
sed -e "s|@TMP@|$tmp|g" -e "s|@HOME@|$HOME|g" -e '/^\[rc=/d' "$REPO_DIR/scripts/lib/testdata/agents/tsv.golden" > "$tmp/big.tsv"
big() { cat "$tmp/big.tsv" > "$tmp/tsv"; USER=me AGENTS_BIN="$tmp/menu/agents" bash "$PLUGIN" 2>&1; }
m="$(big)"
bad="$(printf '%s\n' "$m" | stops_unasked "$tmp/big.tsv")"
[[ -z "$bad" ]] || fail "a click stops, unasked, what is not safe to stop: $bad"
safe="$(reap_set "$tmp/big.tsv")"
[[ "$safe" == " 60829@Wed_Oct_14_08:23:56_2026 60831@Wed_Oct_14_08:23:56_2026 27681@Wed_Oct_14_09:13:19_2026 6000@Wed_Oct_14_08:10:00_2026 200@Wed_Oct_14_08:10:00_2026" ]] \
    || fail "the recorded snapshot's safe set changed: $safe"
reap="$(printf '%s\n' "$m" | grep '^--Reap safe to stop')"
[[ "$reap" == "--Reap safe to stop (5) | $A terminal=false refresh=true param1=kill param2=-y param3=--notify param4=--if-safe param5="*" sfimage=trash" && "$(row_tokens "$reap")" == "$safe" ]] \
    || fail "the one-click reap is not exactly the safe set ($safe): $reap"
has $'\n'"--Reap all stale (7)… | $VIEW param3=reap param4=--all sfimage=trash"$'\n' "every stale tree: agents reap --all, in a terminal"
[[ "$(printf '%s\n' "$m" | grep -c '^--Reap ')" == 2 ]] || fail "not the two reap rows: $(printf '%s\n' "$m" | grep '^--Reap ')"
# The two servers to check first: Kill tree… in a terminal, wherever they are
# listed, and never a click that signals them.
for t in 4100@Wed_Oct_14_06:00:00_2026 6100@Wed_Oct_14_06:00:00_2026; do
    has "--Kill tree… | $VIEW param3=kill param4=$t sfimage=xmark.octagon"$'\n' "a check-first stale tree"
    bad="$(printf '%s\n' "$m" | grep -F "=$t" | grep -e ' param1=kill ' -e ' param1=term ' || true)"
    [[ -z "$bad" ]] || fail "a click signals $t, which is to check first: $bad"
    [[ "$(printf '%s\n' "$m" | grep -F "=$t" | grep -c 'Kill tree… | ')" == "$(printf '%s\n' "$m" | grep -F "=$t" | grep -c 'Kill tree')" ]] || fail "Kill tree for $t without the terminal"
done
has "--Kill tree | $A terminal=false refresh=true param1=kill param2=-y param3=--notify param4=--if-safe param5=6000@Wed_Oct_14_08:10:00_2026 sfimage=xmark.octagon"$'\n' "a safe-to-stop stale tree is one click"
# A hog and a session are never "safe to stop"; a command follows its verdict.
has "----Terminate (SIGTERM)… | $VIEW param3=term param4=9100@Wed_Oct_14_09:13:30_2026 sfimage=xmark.octagon"$'\n' "a hog"
hasnt "Terminate (SIGTERM) |" "a hog's Terminate without the terminal"
has "--Kill session… | $VIEW param3=kill param4=90419@Wed_Oct_14_07:31:08_2026 sfimage=xmark.octagon"$'\n' "a session"
has "--Kill daemon… | $VIEW param3=kill param4=61904@Tue_Oct_13_14:53:18_2026 sfimage=xmark.octagon"$'\n' "a daemon"
has "--Stop command… | $A terminal=false refresh=true param1=kill param2=--confirm-gui param3=--notify param4=5010@Wed_Oct_14_03:50:00_2026 sfimage=xmark.octagon"$'\n' "a safe-to-stop command keeps its dialog"
has "--Stop command… | $VIEW param3=kill param4=5060@Wed_Oct_14_04:00:00_2026 sfimage=xmark.octagon"$'\n' "a check-first command"
has "--Stop command… | $VIEW param3=kill param4=5070@Wed_Oct_14_08:35:00_2026 sfimage=xmark.octagon"$'\n' "an informational command"
bad="$(printf '%s\n' "$m" | grep 'Stop duplicates' | grep -v -F "| $VIEW param3=kill param4=" || true)"
[[ "$(printf '%s\n' "$m" | grep -c 'Stop duplicates')" -ge 1 && -z "$bad" ]] \
    || fail "Stop duplicates does not ask in a terminal: $(printf '%s\n' "$m" | grep 'Stop duplicates')"
[[ "$(printf '%s\n' "$m" | grep -c 'confirm-gui')" == "$(printf '%s\n' "$m" | grep -c 'Stop command… | .* param2=--confirm-gui ')" ]] || fail "a dialog on something that is not a command"
pass "stopping from the menu: one click reaps exactly the stale trees that are safe to stop; a check-first tree, a hog, a session, duplicates and any --all ask in a terminal, without -y"

# Every verdict but "stop", and none at all: nothing is one click.
stale_row() { printf 'stale\t%s\torphan\t3005\t0.0\t0.0\t215168\t1\tS%s\t-\tme\t-\t/w\tnpm exec x%s\tw' "$1" "$1" "$1"; }
need_row() { printf 'need\t%s\tS%s\tstale\t%s\tmedium\tx\t0\t-\t%s\t%s — because\t-\t-\t3005\t0\t-\t-\t-\t-\t-' "$1" "$1" "$2" "$3" "$3"; }
menu_v() { printf '%s\n' "$@" > "$tmp/tsv"; cp "$tmp/tsv" "$tmp/v.tsv"; USER=me AGENTS_BIN="$tmp/menu/agents" bash "$PLUGIN" 2>&1; }
m="$(menu_v "$(need_row 31 check 'check first')" "$(need_row 32 leave 'leave it')" "$(need_row 33 info informational)" \
            "$(stale_row 31)" "$(stale_row 32)" "$(stale_row 33)" "$(stale_row 34)" "$SYS")"
[[ -z "$(printf '%s\n' "$m" | stops_unasked "$tmp/v.tsv")" ]] || fail "check first, leave it, informational, no verdict: $(printf '%s\n' "$m" | stops_unasked "$tmp/v.tsv")"
hasnt "Reap safe to stop" "nothing is safe to stop"
hasnt "param2=-y" "nothing is safe to stop"
has $'\n'"--Reap all stale (4)… | $VIEW param3=reap param4=--all sfimage=trash"$'\n' "nothing safe: only the terminal's reap"
for p in 31 32 33 34; do has "--Kill tree… | $VIEW param3=kill param4=$p@S$p sfimage=xmark.octagon"$'\n' "pid $p"; done
# All safe: the one click takes them all, and there is nothing left to ask about.
m="$(menu_v "$(need_row 41 stop 'safe to stop')" "$(need_row 42 stop 'safe to stop')" "$(stale_row 41)" "$(stale_row 42)" "$SYS")"
[[ -z "$(printf '%s\n' "$m" | stops_unasked "$tmp/v.tsv")" ]] || fail "all safe: $(printf '%s\n' "$m" | stops_unasked "$tmp/v.tsv")"
has $'\n'"--Reap safe to stop (2) | $A terminal=false refresh=true param1=kill param2=-y param3=--notify param4=--if-safe param5=41@S41 param6=42@S42 sfimage=trash"$'\n' "all safe"
hasnt "Reap all stale" "all safe: no second row"
# A verdict for another process of the same pid cannot lend its "stop": the
# first need row of a pid is its verdict, and a stale tree whose verdict is
# about a stuck loop is not in the set.
m="$(menu_v "$(need_row 51 check 'check first')" "$(need_row 51 stop 'safe to stop')" $'need\t52\tS52\tstuck\tstop\thigh\tx\t0\t-\tsafe to stop\tsafe to stop — x\t-\t-\t1\t0\t-\t-\t-\t-\t-' "$(stale_row 51)" "$(stale_row 52)" "$SYS")"
[[ -z "$(printf '%s\n' "$m" | stops_unasked "$tmp/v.tsv")" ]] || fail "a later or foreign verdict made a tree one click: $(printf '%s\n' "$m" | stops_unasked "$tmp/v.tsv")"
pass "stopping from the menu: check first, leave it, informational and no verdict are never one click; all safe is one row; a later verdict for the same pid changes nothing"

# The one-click reap at the click (kill -y --if-safe): the verdicts are taken
# again, and only a listed tree still safe to stop is stopped. One now to
# check first, or gone, is skipped and counted; one safe now that the menu
# did not list is never touched.
# reap_click TOKEN... — the click over the verdicts in $verdicts: what was
# stopped (killed) and said (notified).
reap_click() {
    rm -f "$tmp/killed" "$tmp/notified"
    (
        agents_collect() { echo "recs"; }
        agents_assess() { cat >/dev/null; printf '%s\n' "$verdicts"; }
        agents_kill_tokens() { echo "$* |${_AGENTS_KILL_TELL:-}" > "$tmp/killed"; }
        _agents_notify() { echo "$1" >> "$tmp/notified"; }
        agents_main kill -y --notify --if-safe "$@" >/dev/null 2>&1
    )
}
verdicts="$(need_row 41 stop 'safe to stop')"$'\n'"$(need_row 42 check 'check first')"$'\n'"$(need_row 44 stop 'safe to stop')"
reap_click 41@S41 42@S42 43@S43
[[ "$(cat "$tmp/killed" 2>/dev/null)" == "true 41@S41 |; 2 skipped: no longer safe to stop (agents reap --all asks about them)" ]] \
    || fail "the click did not stop only the listed tree still safe to stop: $(cat "$tmp/killed" 2>/dev/null)"
reap_click 42@S42
[[ ! -e "$tmp/killed" ]] || fail "a tree now to check first was stopped: $(cat "$tmp/killed")"
[[ "$(cat "$tmp/notified" 2>/dev/null)" == "Nothing reaped: 1 skipped: no longer safe to stop (agents reap --all asks about them)" ]] \
    || fail "skipping every listed tree is not said: $(cat "$tmp/notified" 2>/dev/null)"
reap_click 41@S41
[[ "$(cat "$tmp/killed" 2>/dev/null)" == "true 41@S41 |" ]] || fail "a click whose trees are all still safe: $(cat "$tmp/killed" 2>/dev/null)"
rc=0; ( agents_main reap --if-safe 41@S41 >/dev/null 2>&1 ) || rc=$?
[[ $rc == 2 ]] || fail "--if-safe is taken by reap: exit $rc"
pass "the one-click reap takes the verdicts again at the click: a listed tree now to check first or gone is skipped and counted; one not listed is never stopped"

# --- 7. No row only redraws the menu ---------------------------------------------------------------------------
# A row with refresh=true and no action of its own looks like a button and
# does nothing. Each row either does something (bash=, href=), opens its
# submenu, or is plain text. The one exception is the footer's Refresh.
dead_rows() { grep -E ' \| (.* )?refresh=true( |$)' | grep -v -e ' bash="' -e ' href=' | grep -v -E '^Refresh \| refresh=true( sfimage=arrow\.clockwise)?$' || true; }
[[ -n "$(printf 'X | size=12 refresh=true\n' | dead_rows)" && -n "$(printf -- '--X | refresh=true symbolize=false\n' | dead_rows)" ]] || fail "the checker passes a row that only refreshes"
[[ -z "$(printf 'Refresh | refresh=true sfimage=arrow.clockwise\nX | %s terminal=false refresh=true param1=mem param2=restart\nY | size=11\n' "$A" | dead_rows)" ]] || fail "the checker refuses Refresh or a row with an action"
m="$(big)"
[[ -z "$(printf '%s\n' "$m" | dead_rows)" ]] || fail "rows that only redraw the menu: $(printf '%s\n' "$m" | dead_rows)"
[[ "$(printf '%s\n' "$m" | grep -c 'refresh=true')" -gt 10 ]] || fail "the recorded menu has no action that refreshes: the check checks nothing"
# What the folded rows open, each through open-term.
[[ "$m" == *$'\n'"Stale (7) · "*" | sfimage=xmark.bin $VIEW param3=stale symbolize=false"$'\n'* ]] || fail "Stale does not open agents stale: $(printf '%s\n' "$m" | grep '^Stale')"
[[ "$m" == *$'\n'"Hogs (2) · Messages, yes | sfimage=flame $VIEW param3=hogs symbolize=false"$'\n'* ]] || fail "Hogs does not open agents hogs: $(printf '%s\n' "$m" | grep '^Hogs')"
has "--yes · 95% now · 75% avg | $VIEW param3=why param4=9100@Wed_Oct_14_09:13:30_2026 symbolize=false sfimage=flame"$'\n' "a hog opens agents why"
[[ "$m" == *$'\n'"--npm exec chrome-devtools-mcp@latest · "*" | $VIEW param3=why param4=60829@Wed_Oct_14_08:23:56_2026 symbolize=false sfimage=puzzlepiece.extension"$'\n'* ]] || fail "a stale tree does not open agents why: $(printf '%s\n' "$m" | grep 'chrome-devtools-mcp@latest · ')"
# The other states that used to have such rows: Herdr's maintenance, the phone
# warning, a release, the map and its forwards, lid mode, the fans, No signal
# and Parked, a session with a flagged command and duplicates.
now="$(date +%s)"
sess() { printf 'agent\t%s\tclaude\t600\t1.0\t1.0\t1000\t0\tS%s\t-\tme\t%s\t/w/p%s\tclaude\tp%s' "$1" "$1" "$2" "$1" "$1"; }
states=(
    "$(sess 61 idle)"$'\n'"$(sess 63 -)"$'\n'$'hhealth\tserver\tstale\t0.9.4\t0.9.5\nhhealth\toutdated\tclaude letta\nrelease\t3.0.0\t3.1.0\nhc\theadless\tno\t0'
    "$(sess 61 working)"$'\n'$'map\tat\t'"$now"$'\nmap\tmach\tlocal\tcpu 5% · 1 session\nmap\tmach\tdevbox\tcpu 40% · 2 sessions\nmap\tport\tlocal\t5173\tnode\tshop\t-\t-\nmap\tfwd\t47000\tdevbox\t3000\tactive'
    "$(sess 61 working)"$'\n'$'awake\toff\t-\t0\nlid\toff\t-\t0\t28800\ncool\tstale\tauto\t55\tmacos\t1350,1458\t60\t95\t0\t-'
    "$(sess 61 working)"$'\n'$'awake\tlid\t8800\t'"$((now + 9000))"$'\nlid\ton\t4242\t'"$((now + 9000))"$'\t28800\ncool\ton\tmax\t72\tmacos\t1521,1642\t60\t95\t0\t-'
    "$(sess 61 working)"$'\n'$'awake\toff\t-\t0\nlid\tstale\t-\t0\t28800'
    "$(sess 61 working)"$'\n'$'act\t71\ttool\t18600\t0.0\t0\t100\t1\tS71\t-\t61\t-\t/w\tuntil x; do sleep 5; done\tmain\twait,stuck\t1\nact\t72\ttool\t60\t9.0\t0\t100\t1\tS72\t-\t61\t-\t/w\tgo test ./x\tmain\tdup\t2\nact\t73\ttool\t90\t9.0\t0\t100\t1\tS73\t-\t61\t-\t/w\tgo test ./x\tmain\tdup\t2\njob\t61\tmcp\t0\t0.0\t0\t9000\t1\tS61\town\t90\tclaude\t/w/p61\tchrome-devtools\tp61\t-\njob\t61\ttests\t0\t99.0\t0\t9000\t1\tS61\town\t91\tclaude\t/w/p61\tgo test\tp61\t-'
)
# What each must show, so that the check has those rows to look at.
shows=("tuidev 3.1.0 is out" "Forwards open here (1)" "Fan control stopped" "Awake: lid closed" "lid sleep disabled" "Stop duplicates")
i=0
for s in "${states[@]}"; do
    m="$(menu "$s" "$SYS" "$MEMG_ON" $'health\tversion\t9.9.9\ton' "$CONFS")"
    has "${shows[i]}" "state $i"; i=$((i + 1))
    [[ -z "$(printf '%s\n' "$m" | dead_rows)" ]] || fail "rows that only redraw the menu: $(printf '%s\n' "$m" | dead_rows)"
    printf '%s\n' "$s" > "$tmp/v.tsv"
    [[ -z "$(printf '%s\n' "$m" | stops_unasked "$tmp/v.tsv")" ]] || fail "a click stops a process unasked: $(printf '%s\n' "$m" | stops_unasked "$tmp/v.tsv")"
done
# Text that tells you what to type is text: no click at all.
m="$(menu "${states[0]}" "$SYS")"
for t in "------herdr server stop | sfimage=terminal symbolize=false" "------then: herdr | sfimage=terminal symbolize=false" \
         "----herdr integration install claude | sfimage=terminal symbolize=false" "--agents hc up --restart | sfimage=terminal symbolize=false"; do
    has $'\n'"$t"$'\n' "a command to type is plain text"
done
bad="$(printf '%s\n' "$m" | grep '^Maintenance' | grep -e 'bash=' -e 'refresh=' || true)"
[[ "$m" == *$'\n'"Maintenance (3) | size=12 sfimage=wrench.and.screwdriver "* && -z "$bad" ]] || fail "Maintenance is not a plain parent: $(printf '%s\n' "$m" | grep '^Maintenance')"
[[ "$m" == *$'\n'"Phone: herdr-core runs outside your desktop login | "*" $VIEW param3=hc symbolize=false"$'\n'* ]] || fail "the phone warning does not open agents hc: $(printf '%s\n' "$m" | grep '^Phone')"
[[ "$m" == *$'\n'"No signal (1) | "*" $A param1=open-term terminal=false param2=watch symbolize=false"$'\n'* && "$m" == *$'\n'"Parked (1)"*" | "*" $A param1=open-term terminal=false param2=watch symbolize=false"$'\n'* ]] \
    || fail "No signal and Parked do not open agents watch: $(printf '%s\n' "$m" | grep -e '^No signal' -e '^Parked')"
pass "no row only redraws the menu: each one with refresh=true runs something, the folded rows open their view in a terminal, commands to type are plain text; Refresh is the one exception"

# --- 8. Muting a program's memory warnings ----------------------------------------------------------------------
# Where the menu shows a memory warning for a program (a red memory hog in an
# agent tree; the guard's last warning), Mute warnings for NAME runs `agents
# mem mute`. Settings… lists the mutes, each with Unmute. All from `agents
# tsv` (the mutes and mute rows): no other process is started.
MUTE="$A terminal=false refresh=true param1=mem param2=mute param3=--notify"
UNMUTE="$A terminal=false refresh=true param1=mem param2=unmute param3=--notify"
hexof() { printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n'; }
params_of() { printf '%s\n' "$m" | grep -F -- "$1" | sed -n 's/^[^|]* | //p'; }   # what SwiftBar reads as parameters
hog() { printf 'hog\t%s\t%s\t600\t5.0\t5.0\t9437184\t0\tS%s\t-\t%s\t%s\t-\t%s\t-' "$1" "$2" "$1" "$(id -un)" "$3" "$4"; }
memg_ev() { printf 'memg\ton\t812\t8388608\t25165824\t%s\t%s\t%s\tstore\t9437184' "$1" "$2" "$3"; }

# A memory hog in an agent tree: by its PID@START (agents finds the name).
m="$(menu "$(sess 61 working)" "$(hog 77 node 61 'node big.test.js')" "$SYS" "$MEMG_ON" $'mutes\t0' "$CONFS")"
[[ "$m" == *$'\n'"--node · 9.0G memory | $VIEW param3=why param4=77@S77 symbolize=false sfimage=memorychip sfconfig="*$'\n'* ]] || fail "the memory hog's row: $(printf '%s\n' "$m" | grep -A4 '^--node · ')"
has $'\n'"----Mute warnings for node | $MUTE param4=77@S77 sfimage=bell.slash symbolize=false"$'\n' "a memory hog in an agent tree"
has $'\n'"----Terminate (SIGTERM)… | $VIEW param3=term param4=77@S77 sfimage=xmark.octagon"$'\n' "and its Terminate asks"
hasnt "Muted memory warnings" "no mutes: nothing under Settings"
hasnt "Unmute" "no mutes: nothing under Settings"
# An older agents (no mutes row) is offered no click it would not understand.
m="$(menu "$(sess 61 working)" "$(hog 77 node 61 'node big.test.js')" "$SYS" "$MEMG_ON" "$CONFS")"
hasnt "Mute warnings" "an agents that sends no mutes row"
# Not a warning: a CPU hog, memory held outside every agent tree (the guard
# does not warn about it), a system service's row still gets it only when red.
m="$(menu "$(sess 61 working)" "$(hog 78 Slack cpu /Applications/Slack.app/Contents/MacOS/Slack)" "$(hog 79 'IntelliJ IDEA' mem /Applications/IDEA.app/Contents/MacOS/idea)" "$SYS" "$MEMG_ON" $'mutes\t0' "$CONFS")"
hasnt "Mute warnings" "a CPU hog and an app outside every agent tree"
# The name is a title, never a parameter: one a process made up stays text.
evil='ev|il" param9=boom bash=/bin/sh'
m="$(menu "$(sess 61 working)" "$(hog 77 "$evil" 61 'x')" "$SYS" "$MEMG_ON" $'mutes\t0' "$CONFS")"
[[ "$(params_of 'Mute warnings for')" == "$MUTE param4=77@S77 sfimage=bell.slash symbolize=false" ]] || fail "a hostile hog name reached the parameters: $(params_of 'Mute warnings for')"
has "----Mute warnings for ev¦il\" param9=boom bash=/bin/sh | " "the hostile name is shown as text"
[[ "$(printf '%s\n' "$m" | grep -c 'Mute warnings for')" == 1 ]] || fail "a hostile name made a second row"

# The guard's last warning: by name. A plain one as itself, quoted; any other
# as hex digits, which agents turns back into exactly that name.
m="$(menu "$SYS" "$(memg_ev "$((now - 120))" warn idea)" $'mutes\t0' "$CONFS")"
has $'\n'"----Warned: idea in store · 9.0G · 2m ago | symbolize=false size=11"$'\n'"----Mute warnings for idea | $MUTE param4=\"idea\" sfimage=bell.slash symbolize=false"$'\n' "the last warning, a plain name"
NODE="node (invoiceTotalSum.test.js)"
m="$(menu "$SYS" "$(memg_ev "$((now - 120))" warn "$NODE")" $'mutes\t0' "$CONFS")"
has $'\n'"----Mute warnings for $NODE | $MUTE param4=--hex param5=$(hexof "$NODE") sfimage=bell.slash symbolize=false"$'\n' "the last warning, a name with a script"
# shellcheck disable=SC2016  # the names are meant to stay unexpanded
for name in "$evil" 'a b' '$(id)' '`id`' "it's" 'x;y' 'back\slash' '-rf' '--all' '640' '~' 'a*' 'tab?' 'x=1' "$(printf 'n%.0s' $(seq 70))"; do
    m="$(menu "$SYS" "$(memg_ev "$((now - 120))" warn "$name")" $'mutes\t0\nmute\t'"$name"$'\t1048576\t3145728\t5' "$CONFS")"
    p="$(params_of 'Mute warnings for')"
    [[ "$p" == "$MUTE param4=--hex param5=$(hexof "$name") sfimage=bell.slash symbolize=false" ]] || fail "mute of '$name': $p"
    _agents_mem_unhex "$(hexof "$name")" && [[ "$REPLY" == "$name" ]] || fail "agents does not read '$name' back from its hex digits: $REPLY"
    p="$(params_of '----Unmute | ')"
    [[ "$p" == "$UNMUTE param4=--hex param5=$(hexof "$name") sfimage=bell" ]] || fail "unmute of '$name': $p"
    # Nothing but fixed words, PID@START tokens and hex digits after the title.
    bad="$(printf '%s\n' "$m" | sed -n 's/^[^|]* | //p' | sed -e "s|bash=\"$tmp/menu/agents\"||g" -e "s|bash=\"$PLUGIN\"||g" -e 's/ param[0-9]*="[A-Za-z0-9][A-Za-z0-9._+-]*"//g' | grep -v -E '^( *[a-z0-9]+=[A-Za-z0-9.#,_:@+-]+)* *$' || true)"
    [[ -z "$bad" ]] \
        || fail "'$name' reached a parameter: $(printf '%s\n' "$m" | grep -F -- "$name" | head -3)"
done
# A plain name goes as itself; one that is not all printable ASCII, or too
# long, gets no click (the terminal takes any name).
for name in idea Java node-22 python3.12 g++ a_b; do
    m="$(menu "$SYS" "$(memg_ev "$((now - 120))" warn "$name")" $'mutes\t0' "$CONFS")"
    [[ "$(params_of 'Mute warnings for')" == "$MUTE param4=\"$name\" sfimage=bell.slash symbolize=false" ]] || fail "mute of the plain name '$name': $(params_of 'Mute warnings for')"
done
# (Whatever the locale: SwiftBar starts the plugin with none, a terminal with
# yours, and a letter that is not ASCII must be plain in neither.)
for name in 'café' 'éa' 'naïve.js' "$(printf 'n%.0s' $(seq 121))"; do
    for loc in C en_US.UTF-8; do
        m="$(LC_ALL="$loc" menu "$SYS" "$(memg_ev "$((now - 120))" warn "$name")" $'mutes\t1\nmute\t'"$name"$'\t1048576\t3145728\t5' "$CONFS")"
        hasnt "Mute warnings" "a name no click can carry ('${name:0:8}', $loc)"
        hasnt "param2=unmute" "a name no click can carry ('${name:0:8}', $loc)"
        has $'\n'"----Unmute it in a terminal (agents mem mutes) | $VIEW param3=mem param4=mutes sfimage=terminal"$'\n' "a name no click can carry: the list, in a terminal ($loc)"
        hasnt "printf" "a name that is not ASCII made the plugin complain ($loc)"
        hasnt "invalid" "a name that is not ASCII made the plugin complain ($loc)"
    done
done
# Only a size warning is muted: not a stop, growth, critical pressure, or a
# refusal; nor a warning already muted since (one muted before it, which the
# program outgrew, is offered again).
for ev in stop refused grow pressure escalate; do
    m="$(menu "$SYS" "$(memg_ev "$((now - 120))" "$ev" idea)" $'mutes\t0' "$CONFS")"
    hasnt "Mute warnings" "the last incident was $ev"
done
m="$(menu "$SYS" "$(memg_ev "$((now - 120))" warn idea)" $'mutes\t1\nmute\tidea\t9437184\t14155776\t'"$((now - 60))" "$CONFS")"
hasnt "Mute warnings" "muted since the warning"
m="$(menu "$SYS" "$(memg_ev "$((now - 120))" warn idea)" $'mutes\t2\nmute\tidea\t9437184\t14155776\t'"$((now - 900))"$'\nmute\tidea (x)\t9437184\t14155776\t'"$((now - 60))" "$CONFS")"
has "----Mute warnings for idea | $MUTE param4=\"idea\" sfimage=bell.slash symbolize=false" "muted before the warning (it grew past it), or another program muted since"
m="$(menu "$SYS" "$(memg_ev "$((now - 120))" warn idea)" "$CONFS")"
hasnt "Mute warnings" "the last warning, an agents that sends no mutes row"

# Settings…: the mutes, each with the size it is quiet up to and Unmute;
# nothing while there are none, and no switch is displaced.
m="$(menu "$SYS" "$MEMG_ON" $'mutes\t2\nmute\tidea\t9437184\t14155776\t100\nmute\t'"$NODE"$'\t3145728\t5242880\t200' $'health\tversion\t9.9.9\ton' "$CONFS")"
has $'\n'"--Start at login | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_BAR_LOGIN param4=0 param5=--notify checked=true"$'\n'"-----"$'\n'"--Muted memory warnings | size=11"$'\n'"--idea · quiet up to 13.5G | symbolize=false"$'\n'"----Unmute | $UNMUTE param4=\"idea\" sfimage=bell"$'\n'"--$NODE · quiet up to 5.0G | symbolize=false"$'\n'"----Unmute | $UNMUTE param4=--hex param5=$(hexof "$NODE") sfimage=bell"$'\n'"-----"$'\n'"--Edit all settings… | " "the mutes under Settings"
[[ "$(printf '%s\n' "$m" | grep -c 'param2=set')" == 6 && "$(printf '%s\n' "$m" | grep -c 'param2=unmute')" == 2 ]] || fail "the six switches and the two Unmute rows: $(printf '%s\n' "$m" | grep -e 'param2=set' -e 'param2=unmute')"
hasnt "param3=--all" "Unmute is one program's"
[[ -z "$(printf '%s\n' "$m" | dead_rows)" && -z "$(printf '%s\n' "$m" | stops_unasked "$tmp/none.tsv")" ]] || fail "the mutes list broke a rule of the menu"
[[ "$(top | tail -5 | tr '\n' '/')" == "tuidev 9.9.9 · all good · starts at login/Open agents watch/Settings…/Guide/Refresh/" ]] || fail "the mutes changed the footer: $(top | tail -6 | tr '\n' '/')"
# An older agents with settings but no mutes rows, and a mute row that is not one.
m="$(menu "$SYS" "$MEMG_ON" $'mutes\t1\nmute\t\t9437184\t14155776\t100\nmute\tidea\tNaN\t14155776\t100\nmute\tjava\t1\tx\t100' $'health\tversion\t9.9.9\ton' "$CONFS")"
hasnt "Muted memory warnings" "rows that are not mutes"
m="$(menu "$SYS" $'mutes\t1\nmute\tidea\t9437184\t14155776\t100')"
has $'\n'"--Muted memory warnings | size=11"$'\n'"--idea · quiet up to 13.5G | symbolize=false"$'\n'"----Unmute | $UNMUTE param4=\"idea\" sfimage=bell"$'\n'"-----"$'\n'"--Edit all settings… | " "the mutes without the switches"
pass "muting from the menu: a memory hog in an agent tree by its PID@START, the guard's last size warning by name (plain as itself, any other as hex digits, none when no click can carry it); Settings lists the mutes with Unmute; nothing without mutes or with an older agents"

# No agents at all: the plugin still answers, at once.
m="$(AGENTS_BIN="$tmp/menu/none" HOME="$tmp/empty-home" bash "$PLUGIN" 2>&1)" || fail "the plugin failed without agents: $m"
[[ -n "$m" && "$m" == *"Refresh"* ]] || fail "the plugin printed no menu without agents: $m"
pass "the plugin renders without agents"

echo "All agents menu tests passed."
