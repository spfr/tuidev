#!/bin/bash
# agents.conf's three lists agree, and `agents config` writes it safely
# (lib/agents/config.sh):
#   - every key agents.conf may set (_AGENTS_CONF_KEYS) is in the template
#     `agents config --edit` writes, with the default that is in effect; is
#     documented in the shipped configs/agents/agents.conf; and is read by
#     some code. Nothing is documented that is not a key.
#   - `agents config set KEY VALUE`: only a known key and a value of its
#     shape; the line that sets it replaced, else added under the key's
#     comment, else appended; every other line and comment kept; a symlink
#     followed, the file's mode kept, no half-written file; an AGENTS_MEM_*
#     change restarts the memory guard.
#   - `agents config --edit` with no file writes the template first.
# A throwaway HOME; `open`, the editor and `agents mem restart` are stubs.
# Run: bash scripts/lib/test_agents_config.sh  -> exit 0 on pass.

# Tests change variables inside ( … ) on purpose; the sourced functions read them.
# shellcheck disable=SC2030,SC2031,SC2034
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
AGENTS="$REPO_DIR/bin/agents"
SHIPPED="$REPO_DIR/configs/agents/agents.conf"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
tmp="$(cd "$tmp" && pwd)"
trap 'rm -rf "$tmp"' EXIT
for v in $(compgen -v AGENTS_) XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME TUIDEV_STATE_DIR; do unset "$v"; done
export HOME="$tmp/home" NO_COLOR=1
mkdir -p "$HOME/.config" "$tmp/bin"
CONF="$HOME/.config/agents.conf"
# `open` (macOS) and the editor (elsewhere): what --edit would have opened.
printf '#!/bin/sh\necho "$*" >> "%s/opened"\n' "$tmp" > "$tmp/bin/open"
cp "$tmp/bin/open" "$tmp/bin/editor"
chmod +x "$tmp/bin/open" "$tmp/bin/editor"
export PATH="$tmp/bin:$PATH" EDITOR="$tmp/bin/editor"
unset VISUAL

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }
ag() { bash "$AGENTS" "$@"; }

KEYS="$(ag config | sed -n 's/^\(AGENTS_[A-Z_]*\)=.*/\1/p')"
[[ "$(wc -l <<<"$KEYS")" -gt 40 ]] || fail "agents config listed too few keys: $KEYS"

# --- 1. The template: every key, once, at its default -----------------------------------
ag config --template > "$tmp/template"
t_keys="$(sed -n 's/^# \(AGENTS_[A-Z_]*\)=.*/\1/p' "$tmp/template")"
sort <<<"$KEYS" > "$tmp/keys"; sort <<<"$t_keys" > "$tmp/t_keys"
cmp -s "$tmp/keys" "$tmp/t_keys" \
    || fail "the template's keys are not agents.conf's: $(diff "$tmp/keys" "$tmp/t_keys" | grep '^[<>]' | tr '\n' ' ')"
[[ -z "$(sort <<<"$t_keys" | uniq -d)" ]] || fail "a key is twice in the template: $(sort <<<"$t_keys" | uniq -d)"
if grep -v '^#' "$tmp/template" | grep -q .; then fail "the template sets something: $(grep -v '^#' "$tmp/template" | grep . | head -3)"; fi
# Each key has one line about it right above its default.
awk '/^# AGENTS_[A-Z_]*=/ { if (prev !~ /^# [^ ]/ || prev ~ /^# AGENTS_[A-Z_]*=/ || prev ~ /^# ---/) { print "no line about " $2; bad = 1 } } { prev = $0 } END { exit bad }' "$tmp/template" \
    || fail "a template key has no description above it"
# Uncommented, it reads back without a complaint and changes nothing: every
# default in it is the one in effect.
sed 's/^# \(AGENTS_[A-Z_]*=\)/\1/' "$tmp/template" > "$tmp/all.conf"
err="$(AGENTS_CONF="$tmp/all.conf" ag config 2>&1 >/dev/null)"
[[ -z "$err" ]] || fail "the template's defaults do not all read back: $err"
# (A path under your home reads the same written with ~, as the template has it.)
AGENTS_CONF="$tmp/none.conf" ag config | grep -v '^#' | sed "s|=$HOME/|=~/|" > "$tmp/eff.none"
AGENTS_CONF="$tmp/all.conf" ag config | grep -v '^#' | sed "s|=$HOME/|=~/|" > "$tmp/eff.all"
[[ -s "$tmp/eff.none" ]] || fail "agents config printed nothing"
cmp -s "$tmp/eff.none" "$tmp/eff.all" || fail "a template default is not the default in effect: $(diff "$tmp/eff.none" "$tmp/eff.all" | grep '^[<>]')"
pass "the template has every key of agents.conf once, described, at the default in effect, and sets nothing"

# --- 2. The shipped agents.conf documents every key, and only keys ---------------------------
sed -n 's/^#[[:space:]]*\(AGENTS_[A-Z_]*\)=.*/\1/p' "$SHIPPED" | sort -u > "$tmp/s_keys"
[[ -s "$tmp/s_keys" ]] || fail "no documented key found in configs/agents/agents.conf"
missing="$(comm -23 "$tmp/keys" "$tmp/s_keys" | tr '\n' ' ')"
extra="$(comm -13 "$tmp/keys" "$tmp/s_keys" | tr '\n' ' ')"
[[ -z "${missing// /}" ]] || fail "configs/agents/agents.conf does not document: $missing"
[[ -z "${extra// /}" ]] || fail "configs/agents/agents.conf documents what is not a setting: $extra"
if grep -v '^[[:space:]]*#' "$SHIPPED" | grep -q .; then fail "the shipped agents.conf sets something"; fi
pass "the shipped agents.conf documents every key and nothing that is not one"

# --- 3. Every key is read by some code ------------------------------------------------------
# A read is $KEY or ${KEY…} (or the key named to a loop that reads ${!key})
# on a line that is not the key's own default, its list or its shape.
unread=""
for k in $KEYS; do
    if grep -hE "\\\$\{?!?$k([^A-Z_]|\$)" "$REPO_DIR"/lib/agents/*.sh "$REPO_DIR"/lib/agents/awk/* "$REPO_DIR/bin/agents" 2>/dev/null \
        | grep -vE "^[[:space:]]*$k=\"\\\$\{$k:-" | grep -q .; then continue; fi
    # Named, outside config.sh, to code that reads it by name (ENVIRON, ${!key}).
    if grep -lE "(^|[^A-Z_])$k([^A-Z_]|\$)" "$REPO_DIR"/lib/agents/*.sh "$REPO_DIR"/lib/agents/awk/* 2>/dev/null \
        | grep -v '/config\.sh$' | grep -q .; then continue; fi
    unread+=" $k"
done
[[ -z "$unread" ]] || fail "settings nothing reads:$unread"
pass "every key is read by some code"

# --- 4. config set: validated, one line changed, everything else kept --------------------------
cat > "$CONF" <<'EOF'
# my notes: keep me
AGENTS_HOG_PCT=70

# AGENTS_DESKTOP=1
  # an indented comment
AGENTS_BAR_TITLE="triage cpu"
EOF
chmod 600 "$CONF"
# shellcheck disable=SC2012  # one known file: its mode column
mode() { ls -l "$1" | cut -c1-10; }
m0="$(mode "$CONF")"
out="$(ag config set AGENTS_HOG_PCT 55)" || fail "set failed: $out"
grep -qx 'AGENTS_HOG_PCT=55' "$CONF" || fail "the line that set the key was not replaced: $(cat "$CONF")"
[[ "$(grep -c 'AGENTS_HOG_PCT' "$CONF")" == 1 ]] || fail "the key is set twice"
grep -qF "AGENTS_HOG_PCT=55 (in ~/.config/agents.conf)" <<<"$out" || fail "set did not say what it wrote: $out"
ag config set AGENTS_DESKTOP 0 >/dev/null
[[ "$(grep -n 'AGENTS_DESKTOP' "$CONF" | tr '\n' ' ')" == "4:# AGENTS_DESKTOP=1 5:AGENTS_DESKTOP=0 " ]] \
    || fail "a new key did not go under its comment: $(grep -n 'AGENTS_DESKTOP' "$CONF")"
ag config set AGENTS_AUTO_REAP 1 >/dev/null
[[ "$(tail -1 "$CONF")" == "AGENTS_AUTO_REAP=1" ]] || fail "a key with no line was not appended: $(tail -2 "$CONF")"
ag config set AGENTS_BAR_TITLE "triage cpu mem" >/dev/null
grep -qx 'AGENTS_BAR_TITLE="triage cpu mem"' "$CONF" || fail "a value with spaces is not quoted: $(grep BAR_TITLE "$CONF")"
for keep in '# my notes: keep me' '# AGENTS_DESKTOP=1' '  # an indented comment'; do
    grep -qxF -- "$keep" "$CONF" || fail "set dropped a line of yours: $keep"
done
[[ "$(wc -l < "$CONF" | tr -d ' ')" == 8 ]] || fail "the file has $(wc -l < "$CONF") lines, not the 6 it had and the 2 added"
[[ "$(mode "$CONF")" == "$m0" ]] || fail "set changed the file's mode: $(mode "$CONF")"
[[ -z "$(find "$HOME/.config" -name 'agents.conf.tmp.*')" ]] || fail "set left its temporary file"
[[ "$(ag config get AGENTS_HOG_PCT) $(ag config get AGENTS_DESKTOP) $(ag config get AGENTS_BAR_TITLE)" == "55 0 triage cpu mem" ]] \
    || fail "what set wrote is not what is in effect"
pass "config set replaces the key's line, else adds under its comment, else appends; quotes what needs it; keeps your lines and the mode"

sum="$(cksum < "$CONF")"
out="$(ag config set AGENTS_DESKTOP 0)"
[[ "$(cksum < "$CONF")" == "$sum" ]] || fail "setting the value it has rewrote the file"
grep -q "already in" <<<"$out" || fail "an unchanged set did not say so: $out"
for bad in "NOT_A_KEY 1" "AGENTS_NOPE 1" "PATH /tmp" "AGENTS_DESKTOP 2" "AGENTS_HOG_PCT many" "AGENTS_MEM_GUARD sometimes"; do
    # shellcheck disable=SC2086  # two words on purpose
    if ag config set $bad >/dev/null 2>&1; then fail "config set accepted: $bad"; fi
done
if ag config set AGENTS_BAR_TITLE $'triage\nAGENTS_AUTO_REAP=1' >/dev/null 2>&1; then fail "config set accepted a value with a newline"; fi
if ag config set AGENTS_DESKTOP >/dev/null 2>&1; then fail "config set accepted no value"; fi
if ag config get NOT_A_KEY >/dev/null 2>&1; then fail "config get accepted an unknown key"; fi
if ag config --nope >/dev/null 2>&1; then fail "config accepted an unknown option"; fi
[[ "$(cksum < "$CONF")" == "$sum" ]] || fail "a refused set changed the file"
pass "config set refuses an unknown key, a value of the wrong shape and a newline, and changes nothing then; the same value twice is one write"

# The value the line stands for decides "already", not how it is written; a
# comment after an unquoted value stays with the line that replaces it.
printf 'AGENTS_HOG_PCT=70   # mine: why 70\nAGENTS_DESKTOP="1"\nAGENTS_BAR_TITLE=triage # short\n' > "$CONF"
sum="$(cksum < "$CONF")"
out="$(ag config set AGENTS_HOG_PCT 70)"; out+=$'\n'"$(ag config set AGENTS_DESKTOP 1)"
[[ "$(cksum < "$CONF")" == "$sum" ]] || fail "the value the file has, written another way, was rewritten: $(cat "$CONF")"
[[ "$(grep -c "already in" <<<"$out")" == 2 ]] || fail "a value with a comment or quotes was not seen as already set: $out"
ag config set AGENTS_HOG_PCT 55 >/dev/null
grep -qxF 'AGENTS_HOG_PCT=55   # mine: why 70' "$CONF" || fail "the comment after the value was dropped: $(cat "$CONF")"
ag config set AGENTS_BAR_TITLE "triage cpu" >/dev/null
[[ "$(sed -n '3,4p' "$CONF")" == '# short'$'\n''AGENTS_BAR_TITLE="triage cpu"' ]] || fail "a quoted value's comment did not go above it: $(cat "$CONF")"
[[ "$(ag config get AGENTS_HOG_PCT) $(ag config get AGENTS_BAR_TITLE)" == "55 triage cpu" ]] || fail "what set wrote with the comments kept does not read back"
printf 'AGENTS_HOG_PCT=70\n' > "$CONF"
pass "config set compares the value the line stands for; a trailing comment is kept"

# A symlink (a file kept in your dotfiles) stays a link; its target changes.
mkdir -p "$tmp/dot"; mv "$CONF" "$tmp/dot/agents.conf"; ln -s "$tmp/dot/agents.conf" "$CONF"
ag config set AGENTS_HOG_PCT 60 >/dev/null
[[ -L "$CONF" ]] || fail "set replaced the symlink with a file"
grep -qx 'AGENTS_HOG_PCT=60' "$tmp/dot/agents.conf" || fail "set did not write through the symlink"
rm -f "$CONF" "$tmp/dot/agents.conf"
# A file that cannot be written: said, and nothing left behind.
if [[ "$(id -u)" != 0 ]]; then
    printf 'AGENTS_HOG_PCT=70\n' > "$CONF"; chmod 400 "$CONF"
    if ag config set AGENTS_HOG_PCT 60 >/dev/null 2>&1; then fail "set wrote a read-only file"; fi
    grep -qx 'AGENTS_HOG_PCT=70' "$CONF" || fail "a refused write changed the file"
    chmod 600 "$CONF"
fi
rm -f "$CONF"
pass "config set writes through a symlink and leaves a read-only file alone"

# --- 4b. Sets at once: each under the lock, none lost ------------------------------------------
# Three clicks in the menu at once (or a script and a click): each set reads,
# writes and renames under one lock, so none overwrites another's line.
lost=""
for round in 1 2 3 4 5 6; do
    printf '# round %s\n' "$round" > "$CONF"
    ag config set AGENTS_HOG_PCT 6$round >/dev/null 2>&1 &
    ag config set AGENTS_DESKTOP 0 >/dev/null 2>&1 &
    ag config set AGENTS_AUTO_REAP 1 >/dev/null 2>&1 &
    wait
    for want in "AGENTS_HOG_PCT=6$round" AGENTS_DESKTOP=0 AGENTS_AUTO_REAP=1; do
        grep -qx "$want" "$CONF" || lost+=" round $round: $want;"
    done
done
[[ -z "$lost" ]] || fail "parallel sets lost a setting:$lost"
[[ -z "$(find "$HOME/.config" -name 'agents.conf.tmp.*')" ]] || fail "parallel sets left a temporary file"
rm -f "$CONF"
pass "three sets at once keep all three settings"

# --- 4c. A click in the menu (--notify): a change that fails is a notification -------------------
# The click has no terminal: a read-only file, or a value the environment
# overrides, is said in one notification; a change that went through says
# nothing more.
# shellcheck disable=SC2016  # the stub's own variables
printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do [ "$1" = -message ] && echo "$2" >> "%s/notified"; shift; done\n' "$tmp" > "$tmp/bin/tn"
chmod +x "$tmp/bin/tn"
notified() { cat "$tmp/notified" 2>/dev/null || true; }
export TUIDEV_TERMINAL_NOTIFIER="$tmp/bin/tn"
printf 'AGENTS_DESKTOP=1\n' > "$CONF"
rm -f "$tmp/notified"
ag config set AGENTS_DESKTOP 0 --notify >/dev/null 2>&1 || fail "a click's set failed"
[[ -z "$(notified)" ]] || fail "a change that went through was notified: $(notified)"
grep -qx 'AGENTS_DESKTOP=0' "$CONF" || fail "a click's set was not written"
if [[ "$(id -u)" != 0 ]]; then
    chmod 400 "$CONF"
    if ag config set AGENTS_DESKTOP 1 --notify >/dev/null 2>&1; then fail "a click's set on a read-only file succeeded"; fi
    [[ "$(notified)" == "AGENTS_DESKTOP not changed: cannot write ~/.config/agents.conf" ]] || fail "a read-only file was not notified: '$(notified)'"
    chmod 600 "$CONF"
fi
rm -f "$tmp/notified"
AGENTS_DESKTOP=0 ag config set AGENTS_DESKTOP 1 --notify >/dev/null 2>&1 || fail "a set the environment overrides failed"
grep -qx 'AGENTS_DESKTOP=1' "$CONF" || fail "the file was not changed under an environment value"
[[ "$(notified)" == "AGENTS_DESKTOP=0 in the environment wins over the file; unset it there for this to apply" ]] || fail "the environment's override was not notified: '$(notified)'"
err="$(AGENTS_DESKTOP=0 ag config set AGENTS_DESKTOP 1 2>&1 >/dev/null)"
[[ "$err" == *"in the environment wins over the file"* ]] || fail "a set the environment overrides says nothing at a terminal: $err"
rm -f "$tmp/notified"
if ag config set AGENTS_DESKTOP 1 --nope >/dev/null 2>&1; then fail "config set took a third word that is not --notify"; fi
unset TUIDEV_TERMINAL_NOTIFIER
rm -f "$CONF"
pass "config set --notify (a Settings click): a read-only file or an environment override is one notification; a change that went through is none"

# --- 5. No file yet: set and --edit write the template first -------------------------------------
ag config set AGENTS_AUTO_REAP 1 >/dev/null
[[ "$(grep -c '^# AGENTS_[A-Z_]*=' "$CONF")" == "$(wc -l <<<"$KEYS" | tr -d ' ')" ]] || fail "set with no file did not start from the template"
[[ "$(grep -v '^#' "$CONF" | grep .)" == "AGENTS_AUTO_REAP=1" ]] || fail "the new file sets more than the one key: $(grep -v '^#' "$CONF" | grep .)"
[[ "$(grep -n 'AGENTS_AUTO_REAP=' "$CONF" | cut -d: -f1 | tr '\n' ' ')" =~ ^([0-9]+)\ ([0-9]+)\ $ && $((BASH_REMATCH[1] + 1)) == "${BASH_REMATCH[2]}" ]] \
    || fail "the key is not right under its default in the new file"
rm -f "$CONF" "$tmp/opened"
ag config --edit
[[ -f "$CONF" ]] || fail "--edit with no file did not create one"
cmp -s "$CONF" "$tmp/template" || fail "--edit's new file is not the template"
grep -qF "$CONF" "$tmp/opened" || fail "--edit did not open the file: $(cat "$tmp/opened" 2>/dev/null)"
printf 'AGENTS_HOG_PCT=70\n' > "$CONF"; ag config --edit
[[ "$(cat "$CONF")" == "AGENTS_HOG_PCT=70" ]] || fail "--edit rewrote a file that was there"
rm -f "$CONF"
pass "with no agents.conf, config set and config --edit start it from the template; a file that is there is opened as it is"

# --- 5b. Which editor --edit opens: $VISUAL, then $EDITOR, then the fallback -------------------------
# Each stub writes its own name and arguments; `open` writes "open ...".
for n in open visual editor vi; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/edited"\n' "$n" "$tmp" > "$tmp/bin/$n"; chmod +x "$tmp/bin/$n"
done
(
    # shellcheck source=../../bin/agents disable=SC1091
    . "$AGENTS"
    # edited OS TTY [VAR=VALUE...] — what _agents_conf_edit ran, on OS, at a terminal or not.
    edited() {
        local os="$1" tty="$2"; shift 2
        rm -f "$tmp/edited"
        # shellcheck disable=SC2329  # _agents_conf_edit calls them
        ( uname() { echo "$os"; }; _agents_conf_tty() { [[ "$tty" == tty ]]; }
          unset VISUAL EDITOR; for kv in "$@"; do export "${kv?}"; done
          _agents_conf_edit "$tmp/f.conf" )
        cat "$tmp/edited" 2>/dev/null
    }
    [[ "$(edited Darwin tty VISUAL=visual EDITOR=editor)" == "visual $tmp/f.conf" ]] || fail "--edit at a terminal did not run \$VISUAL: $(cat "$tmp/edited")"
    [[ "$(edited Darwin tty EDITOR=editor)" == "editor $tmp/f.conf" ]] || fail "--edit at a terminal did not run \$EDITOR: $(cat "$tmp/edited")"
    [[ "$(edited Darwin tty "VISUAL=visual -w")" == "visual -w $tmp/f.conf" ]] || fail "an editor's own options were not kept: $(cat "$tmp/edited")"
    [[ "$(edited Darwin tty)" == "open -t $tmp/f.conf" ]] || fail "macOS with no editor set did not fall back to open -t: $(cat "$tmp/edited")"
    [[ "$(edited Darwin notty VISUAL=visual EDITOR=editor)" == "open -t $tmp/f.conf" ]] || fail "the menu's click (no terminal) ran a terminal editor: $(cat "$tmp/edited")"
    [[ "$(edited Linux tty VISUAL=visual EDITOR=editor)" == "visual $tmp/f.conf" ]] || fail "Linux did not run \$VISUAL: $(cat "$tmp/edited")"
    [[ "$(edited Linux notty EDITOR=editor)" == "editor $tmp/f.conf" ]] || fail "Linux did not run \$EDITOR: $(cat "$tmp/edited")"
    [[ "$(edited Linux tty)" == "vi $tmp/f.conf" ]] || fail "Linux with no editor set did not fall back to vi: $(cat "$tmp/edited")"
) || exit 1
if ag config --edit extra >/dev/null 2>&1; then fail "config --edit took a stray argument"; fi
pass "config --edit opens \$VISUAL, else \$EDITOR, else open -t (macOS) or vi; with no terminal on macOS it is open -t"

# --- 6. An AGENTS_MEM_* change restarts the guard, when its job is installed --------------------------
(
    # shellcheck source=../../bin/agents disable=SC1091
    . "$AGENTS"
    printf '#!/bin/sh\necho "$*" >> "%s/restarted"\n' "$tmp" > "$tmp/bin/agents-stub"; chmod +x "$tmp/bin/agents-stub"
    AGENTS_PATH="$tmp/bin/agents-stub"
    _agents_conf_set AGENTS_MEM_GUARD warn >/dev/null
    [[ ! -e "$tmp/restarted" ]] || fail "the guard was restarted with no job installed"
    unit="$(_agents_mem_unit)"; mkdir -p "${unit%/*}"; : > "$unit"
    _agents_conf_set AGENTS_MEM_GUARD off >/dev/null
    [[ "$(cat "$tmp/restarted" 2>/dev/null)" == "mem restart" ]] || fail "an AGENTS_MEM_GUARD change did not restart the guard: $(cat "$tmp/restarted" 2>/dev/null)"
    _agents_conf_set AGENTS_DESKTOP 0 >/dev/null
    [[ "$(grep -c . "$tmp/restarted")" == 1 ]] || fail "another key restarted the guard"
    grep -qx 'AGENTS_MEM_GUARD=off' "$CONF" || fail "the guard's mode was not written"
    # The guard's warnings follow the notification settings, read at its start.
    _agents_conf_set AGENTS_NOTIFY_QUIET 22:00-07:00 >/dev/null
    _agents_conf_set AGENTS_NOTIFY_OFF "idle memory" >/dev/null
    [[ "$(grep -c . "$tmp/restarted")" == 3 ]] || fail "an AGENTS_NOTIFY_* change did not restart the guard"
    grep -qx 'AGENTS_NOTIFY_QUIET=22:00-07:00' "$CONF" && grep -qx 'AGENTS_NOTIFY_OFF="idle memory"' "$CONF" || fail "the notification settings were not written: $(grep NOTIFY "$CONF")"
    for bad in 24:00-07:00 22:00 22:60-07:00 9:00-17:00 "22:00 - 07:00" 22:00-07:00x; do
        if _agents_conf_set AGENTS_NOTIFY_QUIET "$bad" >/dev/null 2>&1; then fail "AGENTS_NOTIFY_QUIET took '$bad'"; fi
    done
    for bad in critical action bogus "idle,memory"; do
        if _agents_conf_set AGENTS_NOTIFY_OFF "$bad" >/dev/null 2>&1; then fail "AGENTS_NOTIFY_OFF took '$bad'"; fi
    done
    _agents_conf_set AGENTS_NOTIFY_QUIET "" >/dev/null && _agents_conf_set AGENTS_NOTIFY_OFF "" >/dev/null || fail "the notification settings cannot be emptied"
) || exit 1
pass "an AGENTS_MEM_* or AGENTS_NOTIFY_* change restarts the memory guard when its job is installed, and no other key does; quiet hours and kinds are checked"

echo "All agents config tests passed."
