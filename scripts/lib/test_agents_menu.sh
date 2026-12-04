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
# shellcheck disable=SC2016  # the stub's own variable
printf '#!/bin/sh\n[ "${SB_RUNNING:-0}" = 1 ]\n' > "$tmp/bin/pgrep"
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
( AGENTS_BAR_LOGIN=0; agents_bar_start --login )
[[ -z "$(calls)" ]] || fail "bar start --login ran under AGENTS_BAR_LOGIN=0: $(calls)"
( AGENTS_BAR_LOGIN=0; agents_bar_start )
[[ "$(calls)" == "open -g -a SwiftBar" ]] || fail "a bar start you typed did nothing under AGENTS_BAR_LOGIN=0: $(calls)"
reset_calls
( OSTYPE=linux-gnu; agents_bar_start --login; agents_bar_start 2>/dev/null )
[[ -z "$(calls)" ]] || fail "bar start opened something off macOS: $(calls)"
rc=0; agents_bar_start --nope 2>/dev/null || rc=$?
[[ $rc == 2 ]] || fail "bar start --nope: exit $rc"
pass "bar start opens SwiftBar only when it is installed and not running; --login is silent without it and does nothing under AGENTS_BAR_LOGIN=0; nothing off macOS"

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
[[ "$(row "menu at login")" == skip$'\t'"menu at login"$'\t'"off (AGENTS_BAR_LOGIN=0)"* ]] || fail "login turned off is a choice: $(row "menu at login")"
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
has "--Stop runaway processes | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_MEM_GUARD param4=kill checked=true" "the guard's mode"
has "--Warn only | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_MEM_GUARD param4=warn"$'\n' "the guard's other modes are not checked"
has "--Off | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_MEM_GUARD param4=off"$'\n' "the guard's other modes are not checked"
has "--Watch desktop apps (Codex, Antigravity) | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_DESKTOP param4=0 checked=true" "desktop on"
has "--Clean up leftovers automatically | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_AUTO_REAP param4=1"$'\n' "auto-reap off"
has "--Start at login | $A terminal=false refresh=true param1=config param2=set param3=AGENTS_BAR_LOGIN param4=0 checked=true" "login on"
[[ "$(printf '%s\n' "$m" | grep -c 'param2=set')" == 6 ]] || fail "not the six switches: $(printf '%s\n' "$m" | grep 'param2=set')"
[[ "$(top | tail -5 | tr '\n' '/')" == "tuidev 9.9.9 · all good · starts at login/Open agents watch/Settings…/Guide/Refresh/" ]] || fail "the footer with the health line: $(top | tail -6 | tr '\n' '/')"
# The other way round: each switch shows what is in effect, and a click flips it.
m="$(menu "$SYS" $'memg\toff\t-\t8388608\t25165824\t0\t-\t-\t-\t0' $'health\tversion\t9.9.9\toff' $'conf\tAGENTS_AUTO_REAP\t1\nconf\tAGENTS_MEM_GUARD\toff\nconf\tAGENTS_DESKTOP\t0\nconf\tAGENTS_BAR_LOGIN\t0')"
has "tuidev 9.9.9 · all good · not started at login |" "login off is said, and is not a problem"
has "param3=AGENTS_MEM_GUARD param4=off checked=true" "guard off"
has "param3=AGENTS_MEM_GUARD param4=kill"$'\n' "guard off"
has "param3=AGENTS_DESKTOP param4=1"$'\n' "desktop off"
has "param3=AGENTS_AUTO_REAP param4=0 checked=true" "auto-reap on"
has "param3=AGENTS_BAR_LOGIN param4=1"$'\n' "login off"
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

# No agents at all: the plugin still answers, at once.
m="$(AGENTS_BIN="$tmp/menu/none" HOME="$tmp/empty-home" bash "$PLUGIN" 2>&1)" || fail "the plugin failed without agents: $m"
[[ -n "$m" && "$m" == *"Refresh"* ]] || fail "the plugin printed no menu without agents: $m"
pass "the plugin renders without agents"

echo "All agents menu tests passed."
