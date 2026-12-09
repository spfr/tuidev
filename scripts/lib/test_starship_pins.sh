#!/bin/bash
# scripts/lib/test_starship_pins.sh - the version-pin marks in
# configs/starship/starship.toml ([custom.pin_*]).
# Run directly: bash scripts/lib/test_starship_pins.sh
# Exit code: 0 on success, non-zero on failure.
#
# The module scripts are run with sh in scratch folders under a scratch HOME,
# without Starship; where starship is installed, one module also runs through
# it. Nothing outside the scratch folder is read or written.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TOML="$REPO_ROOT/configs/starship/starship.toml"

tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

LANGS="python node ruby rust go java"
MODULES="$LANGS up"
PIN='' ALERT=''   # nf-oct-pin, nf-oct-alert

# command MODULE: the script of [custom.pin_MODULE].
command_of() {
    awk -v t="[custom.pin_$1]" '
        $0 == t { inmod = 1; next }
        inmod && !incmd && /^\[/ { exit }
        inmod && $0 == "command = '"'''"'" { incmd = 1; next }
        incmd && $0 == "'"'''"'" { exit }
        incmd { print }' "$TOML"
}
# key MODULE KEY: KEY's value line in [MODULE].
key_of() {
    awk -v t="[$1]" -v k="$2" '
        $0 == t { inmod = 1; next }
        inmod && /^\[/ { exit }
        inmod && index($0, k " = ") == 1 { print substr($0, length(k) + 4); exit }' "$TOML"
}

for m in $MODULES; do
    command_of "$m" > "$tmp/pin_$m.sh"
    [[ -s "$tmp/pin_$m.sh" ]] || fail "no command in [custom.pin_$m]"
    sed '/^# ---- the module.s own part$/q' "$tmp/pin_$m.sh" > "$tmp/shared_$m.sh"
    grep -q "^# ---- the module's own part$" "$tmp/shared_$m.sh" \
        || fail "[custom.pin_$m] has no shared-part marker"
done
for m in $MODULES; do
    cmp -s "$tmp/shared_python.sh" "$tmp/shared_$m.sh" \
        || fail "the shared part of [custom.pin_$m] differs from [custom.pin_python]'s: $(diff "$tmp/shared_python.sh" "$tmp/shared_$m.sh" | head -5)"
done
pass "every pin module carries the same shared part"
# Each runs in tuidev-sh, with an argument: only then does Starship fall back
# to sh where the link is missing. shell_of MODULE: the module's shell line,
# read after its command (the script has lines that start with "[").
shell_of() {
    awk -v t="[custom.pin_$1]" -v q="'''" '
        $0 == t { inmod = 1; next }
        inmod && $0 == q { after = 1; next }
        after && /^\[/ { exit }
        after && index($0, "shell = ") == 1 { print substr($0, 9); exit }' "$TOML"
}
for m in $MODULES; do
    [[ "$(shell_of "$m")" == '["tuidev-sh", "-s"]' ]] \
        || fail "[custom.pin_$m] shell is $(shell_of "$m"), not [\"tuidev-sh\", \"-s\"]"
done
pass "every pin module runs in tuidev-sh -s"

# The format: each mark right after its language's version, pin_up after them.
fmt="$(awk '/^format = """/ { on = 1; next } on && /"""/ { exit } on' "$TOML" | tr -d '\\\n')"
for pair in python:python nodejs:node ruby:ruby rust:rust golang:go java:java; do
    [[ "$fmt" == *"\$${pair%%:*}\${custom.pin_${pair#*:}}"* ]] \
        || fail "format: \${custom.pin_${pair#*:}} is not right after \$${pair%%:*}"
done
# shellcheck disable=SC2016  # Starship's ${...}, matched as text
[[ "$fmt" == *'${custom.pin_java}${custom.pin_up}'* ]] || fail "format: \${custom.pin_up} is not after the last mark"
pass "format: each mark follows its version, pin_up comes last"

# A mark runs only where its version shows: the same detect_files as the
# language's module, where tuidev sets that list.
for pair in nodejs:node ruby:ruby java:java golang:go rust:rust; do
    want="$(key_of "${pair%%:*}" detect_files)"
    got="$(key_of "custom.pin_${pair#*:}" detect_files)"
    [[ -n "$want" && "$want" == "$got" ]] \
        || fail "[custom.pin_${pair#*:}] detect_files ($got) differs from [${pair%%:*}]'s ($want)"
done
# pin_up's project files (proj) are the same lists.
for l in $LANGS; do
    files="$(key_of "custom.pin_$l" detect_files | tr -d '[]",' | tr ' ' '\n' | grep -v '^!' | grep . | sort | tr '\n' ' ')"
    line="$(grep -m1 "^    $l) fs='" "$tmp/pin_up.sh" | sed "s/.*fs='\\([^']*\\)'.*/\\1/" | tr ' ' '\n' | sort | tr '\n' ' ')"
    [[ -n "$files" && "$files" == "$line" ]] || fail "proj's files for $l ($line) differ from detect_files ($files)"
done
pass "detect_files match the version modules and the scripts' project files"

# Fixtures: a scratch HOME with projects, one of them a git repo.
H="$tmp/home"
mk() { mkdir -p "$H/$1"; }
put() { mkdir -p "$(dirname "$H/$1")"; printf '%b' "${2:-}" > "$H/$1"; }
put p/nodepin/package.json '{}'; put p/nodepin/.nvmrc '24\n'
put p/nodeunpin/package.json '{}'
put p/javaunpin/pom.xml
put p/mixed/package.json '{}'; put p/mixed/.nvmrc '22\n'; put p/mixed/build.gradle.kts
put p/mixed/sub/package.json '{}'
put p/rbpin/Gemfile 'ruby "3.4.10"\n'; put p/rbpin/.ruby-version '3.4.10\n'
put p/rbgemfile/Gemfile 'ruby "3.4.10"\n'
put p/rbscript/x.rb
put p/pyproj/pyproject.toml; put p/pyproj/.python-version '3.12\n'
put p/gomod/go.mod 'module x\ngo 1.23\ntoolchain go1.23.4\n'
put p/gobare/go.mod 'module x\ngo 1.23\n'
put p/rustproj/Cargo.toml
put p/bunproj/package.json '{}'; put p/bunproj/bun.lock; put p/bunproj/.nvmrc '22\n'
put p/misenode/package.json '{}'; put p/misenode/mise.toml '[tools]\nnode = "22"\n'
put p/miseruby/package.json '{}'; put p/miseruby/mise.toml '[tools]\nruby = "3"\n'
put p/tvnode/package.json '{}'; put p/tvnode/.tool-versions 'ruby 3.4\nnodejs 22\n'
put p/sdkjava/pom.xml; put p/sdkjava/.sdkmanrc 'java=21.0.2-tem\n'
put p/sdknojava/pom.xml; put p/sdknojava/.sdkmanrc 'maven=3.9.6\n'
put p/emptynvmrc/package.json '{}'; put p/emptynvmrc/.nvmrc
put .nvmrc '24\n'; put .tool-versions 'java 21\n'; put p/homeonly/package.json '{}'
put p/jrepo/pom.xml; put p/jrepo/.java-version '21\n'; mk p/jrepo/.git
put p/jrepo/svc/pom.xml; mk p/jrepo/svc/src/main/java/com/acme
put p/jrepo/web/package.json '{}'; mk p/jrepo/web/src/app
put outer/pom.xml; mk outer/inner/.git; mk outer/inner/src
put p/blanknvmrc/package.json '{}'; put p/blanknvmrc/.nvmrc ' \n\n'
put p/misetable/package.json '{}'; put p/misetable/mise.toml '[tools.node]\nversion = "22"\n'
put p/misedotted/package.json '{}'; put p/misedotted/mise.toml 'tools.node = "22"\n'
put p/misequoted/package.json '{}'; put p/misequoted/mise.toml "[tools]\n'node' = '22'\n"
put p/miseinline/package.json '{}'; put p/miseinline/mise.toml '[tools]\nnode = { version = "22" }\r\n'
put p/miseenv/package.json '{}'; put p/miseenv/mise.toml '[env]\nnode = "22"\n[tasks.node]\nrun = "x"\n[node]\nx = 1\n'
put p/mono/package.json '{}'; put p/mono/.nvmrc '22\n'; mk p/mono/.git
put p/mono/bunpkg/package.json '{}'; put p/mono/bunpkg/bun.lock; mk p/mono/bunpkg/src
put p/misespaced/package.json '{}'; put p/misespaced/mise.toml '[ tools ]\nnode = "22"\n'
put p/miseinltab/package.json '{}'; put p/miseinltab/mise.toml 'tools = { python = "3.12", node = "22" }\n'
put p/miseinlfalse/package.json '{}'; put p/miseinlfalse/mise.toml 'tools = { python = "node", ruby = { version = "3", note = "see node docs" } } # node = "22"\n'
put p/miseinlnest/package.json '{}'; put p/miseinlnest/mise.toml 'tools = { ruby = "3", "node" = { version = "22" } }\n'
put p/misetop/package.json '{}'; put p/misetop/mise.toml 'node = "22"\n'
put p/gowork/go.work 'go 1.23\ntoolchain go1.23.4\nuse ./a\n'
put p/uvmulti/pyproject.toml; put p/uvmulti/uv.lock; put p/uvmulti/.python-versions '3.12\n3.13\n'
put p/uvbare/pyproject.toml; put p/uvbare/uv.lock
put p/pyrepo/pyproject.toml; put p/pyrepo/.python-version '3.12\n'; mk p/pyrepo/.git; mk p/pyrepo/src/pkg

JAVA='' NODE='' PY=''   # the java, nodejs and python symbols
# colors: ANSI green and yellow as G: and Y:, other codes dropped.
colors() { sed -e $'s/\033\\[32m/G:/g' -e $'s/\033\\[33m/Y:/g' -e $'s/\033\\[[0-9;]*m//g'; }
# run MODULE DIR [VAR=VALUE...]: the module's output there, through colors.
# PATH is $RUNPATH when set.
run() {
    local m="$1" dir="$2"; shift 2
    (cd "$H/$dir" && env -i HOME="$H" PWD="$H/$dir" PATH="${RUNPATH:-$PATH}" TMPDIR="$tmp" "$@" sh "$tmp/pin_$m.sh") | colors
}
# expect MODULE DIR WANT [VAR=VALUE...]
expect() {
    local m="$1" dir="$2" want="$3"; shift 3
    local got; got="$(run "$m" "$dir" "$@")"
    [[ "$got" == "$want" ]] || fail "pin_$m in $dir${*:+ ($*)}: got [$got], want [$want]"
}

expect node p/nodepin "G:$PIN"
expect node p/nodeunpin "Y:$ALERT"
expect node p/misenode "G:$PIN"
expect node p/tvnode "G:$PIN"
expect node p/miseruby "Y:$ALERT"
expect node p/emptynvmrc "Y:$ALERT"
expect node p/mixed/sub "G:$PIN"
expect java p/mixed "Y:$ALERT"
expect java p/sdkjava "G:$PIN"
expect java p/sdknojava "Y:$ALERT"
expect ruby p/rbpin "G:$PIN"
expect ruby p/rbgemfile "Y:$ALERT"
expect ruby p/tvnode "G:$PIN"
expect node p/blanknvmrc "Y:$ALERT"
expect node p/misetable "G:$PIN"
expect node p/misedotted "G:$PIN"
expect node p/misequoted "G:$PIN"
expect node p/miseinline "G:$PIN"
expect node p/miseenv "Y:$ALERT"
expect node p/misespaced "G:$PIN"
expect node p/miseinltab "G:$PIN"
expect node p/misetop "Y:$ALERT"
expect node p/miseinlfalse "Y:$ALERT"
expect node p/miseinlnest "G:$PIN"
pass "pinned and unpinned: own version files, .tool-versions, mise.toml ([tools], [ tools ], [tools.node], tools.node, tools = { node = ... }, quoted keys, CRLF), .sdkmanrc; not an empty or blank file, another tool's line, a key of another table or of a mise.toml's top level, or a Gemfile ruby line"

expect node p/homeonly "Y:$ALERT"
# In $HOME itself (Node's version shows for ~/.nvmrc), no mark: no project.
got="$(cd "$H" && env -i HOME="$H" PWD="$H" PATH="$PATH" sh "$tmp/pin_node.sh" | colors)"
[[ -z "$got" ]] || fail "pin_node in \$HOME: got [$got], want none"
expect java p/javaunpin "Y:$ALERT"
pass "the search stops before \$HOME: ~/.nvmrc and ~/.tool-versions are no project pins"

expect python p/pyproj "$PY G:$PIN"
expect python p/pyproj "G:$PIN" VIRTUAL_ENV=/venv
expect python p/uvmulti "$PY G:$PIN"
expect python p/uvbare "$PY Y:$ALERT"
expect python p/uvbare "" TUIDEV_PIN_LANGS=node
expect go p/gomod ""
expect go p/gomod "G:$PIN" TUIDEV_PIN_LANGS=go
expect go p/gobare "Y:$ALERT" TUIDEV_PIN_LANGS=go
expect go p/gowork "G:$PIN" TUIDEV_PIN_LANGS=go
expect rust p/rustproj "Y:$ALERT" TUIDEV_PIN_LANGS="node rust"
expect node p/nodepin "" TUIDEV_PIN_LANGS="java"
pass "languages: python with its icon outside a virtualenv (uv run), .python-version(s); go and rust only when listed; a go.mod or go.work toolchain line pins"

expect node p/nodepin "G:$PIN" TUIDEV_PIN=pin
expect node p/nodeunpin "" TUIDEV_PIN=pin
expect node p/nodepin "" TUIDEV_PIN=alert
expect node p/nodeunpin "Y:$ALERT" TUIDEV_PIN=alert
expect node p/nodepin "" TUIDEV_PIN=off
expect node p/nodeunpin "" TUIDEV_PIN=nonsense
pass "TUIDEV_PIN: both by default, pin, alert, off (anything else is off)"

# pin_up: below a project's folder, the language's icon with its mark.
expect up p/jrepo/svc/src/main/java/com/acme "$JAVA G:$PIN"
expect up p/jrepo/web/src/app "$NODE Y:$ALERT $JAVA G:$PIN"
expect up p/jrepo/web "$JAVA G:$PIN"
expect up p/jrepo ""
expect up p/jrepo/svc ""
expect up outer/inner/src ""
expect up outer/inner ""
expect up p/mono/bunpkg/src ""
expect up p/pyrepo/src/pkg "$PY G:$PIN"
expect up p/pyrepo/src/pkg "$PY G:$PIN" VIRTUAL_ENV=/venv
expect up p/pyrepo "" VIRTUAL_ENV=/venv
expect up p/jrepo/web/src/app "$JAVA G:$PIN" TUIDEV_PIN=pin
expect up p/jrepo/web/src/app "" TUIDEV_PIN=off
pass "pin_up: icon and mark from the nearest project folder up to the git root; none where the version shows, at or above the root or below a Bun package; Python with or without a virtualenv"

# TUIDEV_PIN_VERSIONS=on: the version too, from runtimes run here. Fake ones:
# java prints the JAVA_TOOL_OPTIONS line first, as a JDK does when it is set,
# and node a version manager's warning;
# node is missing from FAKEBIN_NONODE, so its version is left out.
FAKEBIN="$tmp/bin" FAKEBIN_NONODE="$tmp/bin-nonode"
mkdir -p "$FAKEBIN" "$FAKEBIN_NONODE"
printf '#!/bin/sh\necho "mise WARN  a warning before the version"\necho v24.19.0\n' > "$FAKEBIN/node"
printf '#!/bin/sh\necho "Picked up JAVA_TOOL_OPTIONS: -Dx=y" >&2\necho '"'"'openjdk version "25.0.5" 2025-10-21'"'"' >&2\n' > "$FAKEBIN/java"
cp "$FAKEBIN/java" "$FAKEBIN_NONODE/java"
FAKEBIN_SLOW="$tmp/bin-slow"; mkdir -p "$FAKEBIN_SLOW"; cp "$FAKEBIN/node" "$FAKEBIN_SLOW/node"
printf '#!/bin/sh\necho $$ > "%s"\nsleep 3\necho '"'"'openjdk version "25.0.5"'"'"' >&2\n' "$tmp/slow.pid" > "$FAKEBIN_SLOW/java"
FAKEBIN_ESC="$tmp/bin-esc"; mkdir -p "$FAKEBIN_ESC"; cp "$FAKEBIN/java" "$FAKEBIN_ESC/java"
printf '#!/bin/sh\nprintf '"'"'v24.1\\033]0;owned\\007\\n'"'"'\n' > "$FAKEBIN_ESC/node"
chmod +x "$FAKEBIN"/* "$FAKEBIN_NONODE"/* "$FAKEBIN_SLOW"/* "$FAKEBIN_ESC"/*
RUNPATH="$FAKEBIN:/usr/bin:/bin" expect up p/jrepo/svc/src/main/java/com/acme "$JAVA v25.0.5 G:$PIN" TUIDEV_PIN_VERSIONS=on
RUNPATH="$FAKEBIN:/usr/bin:/bin" expect up p/jrepo/web/src/app "$NODE v24.19.0 Y:$ALERT $JAVA v25.0.5 G:$PIN" TUIDEV_PIN_VERSIONS=on
RUNPATH="$FAKEBIN_NONODE:/usr/bin:/bin" expect up p/jrepo/web/src/app "$NODE Y:$ALERT $JAVA v25.0.5 G:$PIN" TUIDEV_PIN_VERSIONS=on
RUNPATH="$FAKEBIN:/usr/bin:/bin" expect up p/jrepo/web/src/app "$NODE Y:$ALERT $JAVA G:$PIN"
RUNPATH="$FAKEBIN:/usr/bin:/bin" expect up p/pyrepo/src/pkg "$PY G:$PIN" TUIDEV_PIN_VERSIONS=on VIRTUAL_ENV=/venv
# A runtime slower than 0.4 s: no version for it, the marks stay, well under
# Starship's 0.5 s limit.
began=$(date +%s)
RUNPATH="$FAKEBIN_SLOW:/usr/bin:/bin" expect up p/jrepo/web/src/app "$NODE v24.19.0 Y:$ALERT $JAVA G:$PIN" TUIDEV_PIN_VERSIONS=on
(( $(date +%s) - began < 2 )) || fail "TUIDEV_PIN_VERSIONS=on waited for a slow runtime"
# The slow runtime itself is stopped, not just a shell around it.
for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$(cat "$tmp/slow.pid")" 2>/dev/null || break; sleep 0.1; done
! kill -0 "$(cat "$tmp/slow.pid")" 2>/dev/null || fail "the slow runtime still runs after the prompt"
RUNPATH="$FAKEBIN_ESC:/usr/bin:/bin" expect up p/jrepo/web/src/app "$NODE Y:$ALERT $JAVA v25.0.5 G:$PIN" TUIDEV_PIN_VERSIONS=on
[[ -z "$(find "$tmp" -maxdepth 1 -name 'tuidev-pin.*' -print -quit)" ]] || fail "TUIDEV_PIN_VERSIONS=on left temp files"
pass "TUIDEV_PIN_VERSIONS=on: the version from the runtime run here (none when it is missing, slower than 0.3 s or not a version); off by default; no temp files left"

# A Bun project: no Node version, so no mark, even with an .nvmrc. That is
# detect_files' negations, so only a Starship run shows it.
if command -v starship >/dev/null 2>&1; then
    # sm DIR MODULE: Starship's output for MODULE in DIR, through colors.
    sm() { (cd "$H/$1" && env -i HOME="$H" PATH="$PATH" STARSHIP_CONFIG="$TOML" STARSHIP_CACHE="$tmp/cache" starship module "$2" 2>/dev/null) | colors; }
    got="$(sm p/bunproj custom.pin_node)"
    [[ -z "$got" ]] || fail "starship: pin_node shows in a Bun project: [$got]"
    got="$(sm p/nodepin custom.pin_node)"
    [[ "$got" == "G:$PIN " ]] || fail "starship: pin_node in a pinned project: [$got]"
    got="$(sm p/rbscript ruby)"
    [[ -z "$got" ]] || fail "starship: the ruby version shows for a lone .rb file: [$got]"
    pass "through starship: the marks render, not in a Bun project; no ruby version for a lone script"
else
    echo "SKIP: starship not installed (the Starship run)"
fi

echo "ALL PASS"
