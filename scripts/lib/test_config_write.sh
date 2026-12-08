#!/bin/bash
# scripts/lib/test_config_write.sh - unit tests for config_write.sh.
# Run directly: bash scripts/lib/test_config_write.sh
# Exit code: 0 on success, non-zero on failure.

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# An explicit template: a bare `mktemp -d` ignores TMPDIR on recent macOS.
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test-cfgw.XXXXXX")"
export TUIDEV_BACKUP_DIR="$tmp/backups"
# The --merge-json base lives under the state dir: keep it out of $HOME.
export TUIDEV_STATE_DIR="$tmp/state"

# shellcheck source=./config_write.sh disable=SC1091
. "$SCRIPT_DIR/config_write.sh"

trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "PASS: $1"; }

# 1. Append block to existing non-empty file
echo "line1" > "$tmp/rc"
echo "line2" >> "$tmp/rc"
write_managed_block "$tmp/rc" "b1" "content-1" >/dev/null
grep -qF "line1" "$tmp/rc" || fail "original content lost"
grep -qF "tuidev managed (b1)" "$tmp/rc" || fail "marker missing"
grep -qF "content-1" "$tmp/rc" || fail "block content missing"
pass "append to existing file"

# 2. Replace existing block in-place
write_managed_block "$tmp/rc" "b1" "content-2" >/dev/null
grep -qF "content-2" "$tmp/rc" || fail "block not updated"
grep -qF "content-1" "$tmp/rc" && fail "old content still present"
pass "replace in place"

# 3. Multiple blocks coexist
write_managed_block "$tmp/rc" "b2" "content-b2" >/dev/null
grep -qF "tuidev managed (b1)" "$tmp/rc" || fail "b1 marker lost"
grep -qF "tuidev managed (b2)" "$tmp/rc" || fail "b2 marker missing"
pass "multiple blocks coexist"

# 4. User edits outside block survive block replace
echo "USER_LINE" >> "$tmp/rc"
write_managed_block "$tmp/rc" "b1" "content-3" >/dev/null
grep -qF "USER_LINE" "$tmp/rc" || fail "user line lost"
grep -qF "content-3" "$tmp/rc" || fail "block update failed"
pass "user edits preserved"

# 5. Remove block preserves siblings and user edits
remove_managed_block "$tmp/rc" "b1" >/dev/null
grep -qF "tuidev managed (b1)" "$tmp/rc" && fail "b1 still present"
grep -qF "tuidev managed (b2)" "$tmp/rc" || fail "b2 removed by mistake"
grep -qF "USER_LINE" "$tmp/rc" || fail "user line removed"
pass "remove is surgical"

# 6. install_config --adopt-existing is a no-op on existing files
echo "src-content" > "$tmp/src"
echo "dst-content" > "$tmp/dst"
install_config "$tmp/dst" "$tmp/src" --adopt-existing >/dev/null
[[ "$(cat "$tmp/dst")" == "dst-content" ]] || fail "adopt-existing overwrote"
pass "adopt-existing preserves"

# 7. install_config --managed-block injects source as block
install_config "$tmp/dst" "$tmp/src" --managed-block cfg7 >/dev/null
grep -qF "tuidev managed (cfg7)" "$tmp/dst" || fail "cfg7 marker missing"
grep -qF "src-content" "$tmp/dst" || fail "src content missing"
pass "install_config managed-block"

# 8. install_config --overwrite backs up existing
install_config "$tmp/dst" "$tmp/src" --overwrite >/dev/null
[[ "$(cat "$tmp/dst")" == "src-content" ]] || fail "overwrite did not write"
# Backup dir uses $HOME; we don't assert its content here to avoid polluting
# the real home dir during tests. The backup write is covered by the
# behavior contract of install_config and verified by read-back above.
pass "install_config overwrite"

# 8b. --overwrite on an identical file neither copies nor backs up
cp "$tmp/src" "$tmp/same"
before="$(find "$TUIDEV_BACKUP_DIR" -type f 2>/dev/null | wc -l | tr -d ' ')"
install_config "$tmp/same" "$tmp/src" --overwrite >/dev/null
after="$(find "$TUIDEV_BACKUP_DIR" -type f 2>/dev/null | wc -l | tr -d ' ')"
[[ "$before" == "$after" ]] || fail "identical --overwrite made a backup"
pass "install_config overwrite skips identical files"

# 9. Dry-run mutates nothing
echo "unchanged" > "$tmp/dry"
DRY_RUN=true write_managed_block "$tmp/dry" "dryid" "should not appear" >/dev/null
grep -qF "should not appear" "$tmp/dry" && fail "dry-run wrote content"
pass "dry-run is inert"

# 9.5 tuidev_backup rotates to TUIDEV_BACKUP_KEEP
(
    export TUIDEV_BACKUP_DIR="$tmp/backups"
    export TUIDEV_BACKUP_KEEP=3
    mkdir -p "$TUIDEV_BACKUP_DIR"
    for d in 01 02 03 04 05; do
        touch "$TUIDEV_BACKUP_DIR/foo.2026010${d}-000000"
        sleep 0.01
    done
    echo src > "$tmp/backup-src"
    tuidev_backup "$tmp/backup-src" foo >/dev/null
    count=$(find "$TUIDEV_BACKUP_DIR" -mindepth 1 -maxdepth 1 -name 'foo.*' | wc -l | tr -d ' ')
    [[ "$count" == "3" ]] || fail "rotation: expected 3, got $count"
)
pass "tuidev_backup rotates to N"

# 10. read_managed_block round-trips content and reports absence correctly
echo "user line" > "$tmp/rb"
write_managed_block "$tmp/rb" "readid" "line-a"$'\n'"line-b" >/dev/null
got="$(read_managed_block "$tmp/rb" "readid")"
[[ "$got" == "line-a"$'\n'"line-b" ]] || fail "read_managed_block content mismatch: got <$got>"
read_managed_block "$tmp/rb" "nope" >/dev/null && fail "read_managed_block should fail on missing block"
pass "read_managed_block round-trip and absence"

# 11. --upgrade-shipped: absent -> placed; an unmodified shipped copy ->
#     upgraded with a backup; a user-edited copy -> kept; hashes are keyed by
#     name, so another file's shipped hash does not count.
mkdir -p "$tmp/up"
printf 'v1\n' > "$tmp/up/old"
printf 'v2\n' > "$tmp/up/cfg.json"
{ echo "# comment"; echo "cfg $(file_sha256 "$tmp/up/old")"; } > "$tmp/up/shipped.sha256"
install_config "$tmp/up/new/cfg.json" "$tmp/up/cfg.json" --upgrade-shipped "$tmp/up/shipped.sha256" >/dev/null
cmp -s "$tmp/up/new/cfg.json" "$tmp/up/cfg.json" || fail "upgrade-shipped did not place an absent file"
cp "$tmp/up/old" "$tmp/up/dst.json"
install_config "$tmp/up/dst.json" "$tmp/up/cfg.json" --upgrade-shipped "$tmp/up/shipped.sha256" >/dev/null
cmp -s "$tmp/up/dst.json" "$tmp/up/cfg.json" || fail "upgrade-shipped kept an unmodified shipped copy"
ls "$tmp/backups"/dst.json.* >/dev/null 2>&1 || fail "upgrade-shipped replaced without a backup"
printf 'v1\nmy edit\n' > "$tmp/up/edited.json"
out="$(install_config "$tmp/up/edited.json" "$tmp/up/cfg.json" --upgrade-shipped "$tmp/up/shipped.sha256")"
grep -qF "my edit" "$tmp/up/edited.json" || fail "upgrade-shipped clobbered a user edit"
grep -qF "diff $tmp/up/edited.json $tmp/up/cfg.json" <<< "$out" || fail "upgrade-shipped printed no diff hint"
cp "$tmp/up/old" "$tmp/up/other.json"
printf 'v2\n' > "$tmp/up/other-src.json"
install_config "$tmp/up/other.json" "$tmp/up/other-src.json" --upgrade-shipped "$tmp/up/shipped.sha256" >/dev/null
[[ "$(cat "$tmp/up/other.json")" == v1 ]] || fail "upgrade-shipped matched another file's hash"
pass "install_config --upgrade-shipped: place, upgrade unmodified, keep edited"

# 12. --shipped-name keys a tree by relative path: two files share a basename
#     (init.lua), and only the one whose key matches the hash is upgraded.
mkdir -p "$tmp/tree/src/lua" "$tmp/tree/dst/lua"
printf 'new root\n' > "$tmp/tree/src/init.lua"
printf 'new nested\n' > "$tmp/tree/src/lua/init.lua"
printf 'old\n' > "$tmp/tree/dst/init.lua"
printf 'old\n' > "$tmp/tree/dst/lua/init.lua"
printf 'lua/init.lua %s\n' "$(file_sha256 "$tmp/tree/dst/lua/init.lua")" > "$tmp/tree/shipped.sha256"
install_config "$tmp/tree/dst/init.lua" "$tmp/tree/src/init.lua" \
    --upgrade-shipped "$tmp/tree/shipped.sha256" --shipped-name init.lua >/dev/null
install_config "$tmp/tree/dst/lua/init.lua" "$tmp/tree/src/lua/init.lua" \
    --upgrade-shipped "$tmp/tree/shipped.sha256" --shipped-name lua/init.lua >/dev/null
[[ "$(cat "$tmp/tree/dst/init.lua")" == old ]] || fail "--shipped-name matched another path's hash"
[[ "$(cat "$tmp/tree/dst/lua/init.lua")" == "new nested" ]] || fail "--shipped-name did not upgrade its own key"
pass "install_config --shipped-name keys by relative path"

# 13. --merge-json: three-way merge of a user-edited JSON file.
if command -v jq >/dev/null 2>&1; then
    mj="$tmp/mj"
    mkdir -p "$mj"
    base_file="$TUIDEV_STATE_DIR/shipped/settings.json"
    hashes="$mj/shipped.sha256"
    # jq -e EXPR FILE: assert on a JSON file.
    jqt() { jq -e "$1" "$2" >/dev/null || fail "$3"; }
    nbackups() { find "$tmp/backups" -name "$1.*" 2>/dev/null | wc -l | tr -d ' '; }
    merge() { install_config "$1" "$2" --upgrade-shipped "$hashes" --shipped-name settings --merge-json; }

    # v1 is an old release, v2 the current one.
    cat > "$mj/v1.json" <<'JSON'
{
  "model": "old",
  "keep": 1,
  "legacy": true,
  "permissions": { "allow": ["Read", "Grep", "Old"], "deny": ["Read(~/.ssh/**)"] },
  "hooks": { "Notification": [{ "matcher": "", "hooks": [{ "type": "command", "command": "notify.sh" }] }] }
}
JSON
    cat > "$mj/v2.json" <<'JSON'
{
  "model": "new",
  "keep": 1,
  "permissions": { "allow": ["Read", "Grep", "New"], "deny": ["Read(~/.ssh/**)"] },
  "hooks": {
    "Notification": [{ "matcher": "", "hooks": [{ "type": "command", "command": "notify.sh" }] }],
    "Stop": [{ "hooks": [{ "type": "command", "command": "stop.sh" }] }]
  },
  "sandbox": { "enabled": true }
}
JSON
    printf 'settings %s\n' "$(file_sha256 "$mj/v1.json")" > "$hashes"

    # 13a. Absent: installed, and the base recorded.
    merge "$mj/a.json" "$mj/v2.json" >/dev/null
    cmp -s "$mj/a.json" "$mj/v2.json" || fail "merge-json did not place an absent file"
    cmp -s "$base_file" "$mj/v2.json" || fail "merge-json stored no base on install"
    rm -f "$base_file"
    pass "merge-json: absent -> installed, base stored"

    # 13b. An unmodified shipped copy: replaced (with a backup), base recorded.
    cp "$mj/v1.json" "$mj/b.json"
    merge "$mj/b.json" "$mj/v2.json" >/dev/null
    cmp -s "$mj/b.json" "$mj/v2.json" || fail "merge-json kept an unmodified shipped copy"
    [[ "$(nbackups b.json)" == 1 ]] || fail "merge-json replaced a shipped copy without a backup"
    cmp -s "$base_file" "$mj/v2.json" || fail "merge-json stored no base on replace"
    rm -f "$base_file"
    pass "merge-json: shipped copy -> replaced, base stored"

    # 13c. Edited, no base (installs that predate --merge-json): additions
    #      only. New keys and list entries arrive; every user value stays,
    #      including ones upstream changed or dropped since.
    jq '.model = "mine" | .mykey = "x" | .permissions.allow += ["Mine"]' "$mj/v1.json" > "$mj/c.json"
    out="$(merge "$mj/c.json" "$mj/v2.json")"
    jqt '.sandbox.enabled == true' "$mj/c.json" "no-base merge did not add a new key"
    jqt '.hooks.Stop | length == 1' "$mj/c.json" "no-base merge did not add a new hook"
    jqt '.permissions.allow == ["Read", "Grep", "Old", "Mine", "New"]' "$mj/c.json" \
        "no-base merge: wrong allow list"
    jqt '.model == "mine" and .mykey == "x" and .legacy == true' "$mj/c.json" \
        "no-base merge changed or removed a user value"
    grep -qF "additions only" <<< "$out" || fail "no-base merge did not say additions only"
    cmp -s "$base_file" "$mj/v2.json" || fail "merge-json stored no base after a merge"
    [[ "$(nbackups c.json)" == 1 ]] || fail "merge-json wrote without a backup"
    pass "merge-json: edited, no base -> additions only, backup, base stored"

    # 13d. Edited, with a base: a three-way merge.
    cp "$mj/v1.json" "$base_file"
    jq '.keep = 2 | .permissions.allow = ["Mine", "Read", "Grep", "Old", "Mine2"]
        | .hooks.Notification += [{ "matcher": "x", "hooks": [] }]' "$mj/v1.json" > "$mj/d.json"
    out="$(merge "$mj/d.json" "$mj/v2.json")"
    jqt '.permissions.allow == ["Mine", "Read", "Grep", "Mine2", "New"]' "$mj/d.json" \
        "three-way merge: wrong allow list (upstream removal, user entries in place, new entry)"
    jqt '.model == "new"' "$mj/d.json" "three-way merge: an untouched value did not follow upstream"
    jqt 'has("legacy") | not' "$mj/d.json" "three-way merge: a key removed upstream survived"
    jqt '.keep == 2' "$mj/d.json" "three-way merge: a user-changed value was not kept"
    jqt '.hooks.Notification | length == 2' "$mj/d.json" "three-way merge: hooks duplicated or lost"
    jqt '.hooks.Stop | length == 1' "$mj/d.json" "three-way merge: new hook missing"
    jqt '.sandbox.enabled == true' "$mj/d.json" "three-way merge: new key missing"
    # keep: the user changed it (1 -> 2) and so did upstream (1 -> 3).
    jq '.keep = 3' "$mj/v2.json" > "$mj/v3.json"
    cp "$mj/v2.json" "$base_file"
    out="$(merge "$mj/d.json" "$mj/v3.json")"
    jqt '.keep == 2' "$mj/d.json" "conflict: the user value was not kept"
    grep -qF "different one: keep" <<< "$out" || fail "conflict not reported"
    tuidev_json_merge3_conflicts "$mj/v2.json" "$mj/d.json" "$mj/v3.json" | grep -qx keep \
        || fail "tuidev_json_merge3_conflicts did not list keep"
    cmp -s "$base_file" "$mj/v3.json" || fail "base did not advance past a conflict"
    pass "merge-json: edited, with base -> three-way merge, conflict reported"

    # 13e. A key the user deleted stays deleted, even if upstream changed it
    #      (reported); one upstream left alone stays deleted silently.
    jq 'del(.model, .keep)' "$mj/v1.json" > "$mj/e.json"
    cp "$mj/v1.json" "$base_file"
    out="$(merge "$mj/e.json" "$mj/v2.json")"
    jqt 'has("model") or has("keep") | not' "$mj/e.json" "a key the user deleted came back"
    # Exactly one conflict: model. keep (upstream unchanged) is no conflict.
    grep -qF "different one: model (compare" <<< "$out" || fail "deleted-vs-changed conflict not reported"
    pass "merge-json: user deletions stick"

    # 13f. Merged == ours: no write, no backup; the base still advances.
    #      d.json already holds v3's changes, except `keep`, which the user
    #      changed: a conflict, so the merge is d.json itself.
    cp "$mj/d.json" "$mj/f.json"
    touch -t 202001010000 "$mj/f.json"
    cp "$mj/v2.json" "$base_file"
    before="$(nbackups f.json)"
    out="$(merge "$mj/f.json" "$mj/v3.json")"
    cmp -s "$mj/f.json" "$mj/d.json" || fail "merged == ours still rewrote the file"
    [[ -z "$(find "$mj/f.json" -newer "$mj/v3.json")" ]] || fail "merged == ours touched the file"
    [[ "$(nbackups f.json)" == "$before" ]] || fail "merged == ours made a backup"
    grep -qF "up to date" <<< "$out" || fail "merged == ours did not say up to date"
    cmp -s "$base_file" "$mj/v3.json" || fail "merged == ours did not advance the base"
    pass "merge-json: nothing to merge -> no write, no backup, base advances"

    # 13g. DRY_RUN: neither DEST nor the base changes.
    jq '.model = "mine"' "$mj/v1.json" > "$mj/g.json"
    cp "$mj/g.json" "$mj/g.orig"
    cp "$mj/v1.json" "$base_file"
    out="$(DRY_RUN=true merge "$mj/g.json" "$mj/v2.json")"
    cmp -s "$mj/g.json" "$mj/g.orig" || fail "dry-run merge wrote DEST"
    cmp -s "$base_file" "$mj/v1.json" || fail "dry-run merge moved the base"
    [[ "$(nbackups g.json)" == 0 ]] || fail "dry-run merge made a backup"
    grep -qF "DRY RUN" <<< "$out" || fail "dry-run merge printed no preview"
    rm -f "$base_file"
    out="$(DRY_RUN=true merge "$mj/g-new.json" "$mj/v2.json")"
    [[ ! -e "$mj/g-new.json" && ! -e "$base_file" ]] || fail "dry-run install wrote DEST or the base"
    pass "merge-json: dry-run writes nothing"

    # 13h. Invalid JSON in DEST: untouched, with a warning; no base recorded.
    printf '{ "model": "mine", // a comment\n}\n' > "$mj/h.json"
    cp "$mj/h.json" "$mj/h.orig"
    out="$(merge "$mj/h.json" "$mj/v2.json")"
    cmp -s "$mj/h.json" "$mj/h.orig" || fail "invalid DEST was rewritten"
    grep -qF "not valid JSON" <<< "$out" || fail "invalid DEST: no warning"
    [[ ! -e "$base_file" ]] || fail "invalid DEST: base recorded anyway"
    pass "merge-json: invalid JSON is kept, with a warning"

    # 13j. A symlinked DEST (dotfiles): the backup is a regular file holding
    #      the pre-merge content, the link stays a link, the target keeps its
    #      mode and receives the merge.
    mkdir -p "$mj/dotfiles"
    jq '.model = "mine"' "$mj/v1.json" > "$mj/dotfiles/settings.json"
    chmod 600 "$mj/dotfiles/settings.json"
    cp "$mj/dotfiles/settings.json" "$mj/j.orig"
    ln -s "$mj/dotfiles/settings.json" "$mj/j.json"
    cp "$mj/v1.json" "$base_file"
    merge "$mj/j.json" "$mj/v2.json" >/dev/null
    [[ -L "$mj/j.json" ]] || fail "symlinked DEST: the link was replaced"
    jqt '.sandbox.enabled == true and .model == "mine"' "$mj/dotfiles/settings.json" \
        "symlinked DEST: the link target did not receive the merge"
    [[ "$(file_mode "$mj/dotfiles/settings.json")" == 600 ]] || fail "symlinked DEST: mode not kept"
    bk="$(find "$tmp/backups" -name 'j.json.*' | head -n 1)"
    [[ -n "$bk" && -f "$bk" && ! -L "$bk" ]] || fail "symlinked DEST: the backup is not a regular file"
    cmp -s "$bk" "$mj/j.orig" || fail "symlinked DEST: the backup does not hold the pre-merge content"
    [[ "$(file_mode "$bk")" == 600 ]] || fail "symlinked DEST: the backup lost the mode"
    pass "merge-json: symlinked DEST -> real backup, link kept, target merged"

    # 13k. A failed backup: nothing is written and the base stays put.
    jq '.model = "mine"' "$mj/v1.json" > "$mj/k.json"
    cp "$mj/k.json" "$mj/k.orig"
    cp "$mj/v1.json" "$base_file"
    : > "$mj/blocker"    # a file where the backup dir would have to go
    out="$(TUIDEV_BACKUP_DIR="$mj/blocker/backups" merge "$mj/k.json" "$mj/v2.json" 2>/dev/null)"
    cmp -s "$mj/k.json" "$mj/k.orig" || fail "failed backup: DEST was written anyway"
    cmp -s "$base_file" "$mj/v1.json" || fail "failed backup: the base moved"
    grep -qF "could not back up" <<< "$out" || fail "failed backup: no warning"
    pass "merge-json: a failed backup writes nothing"

    # 13l. A merge into a user-owned file does not record it in the manifest,
    #      so uninstall.sh leaves it alone.
    (
        export TUIDEV_MANIFEST_FILE="$tmp/state/manifest"
        tuidev_manifest_enable
        jq '.model = "mine"' "$mj/v1.json" > "$mj/l.json"
        cp "$mj/v1.json" "$base_file"
        merge "$mj/l.json" "$mj/v2.json" >/dev/null
        jqt '.sandbox.enabled == true' "$mj/l.json" "manifest case: no merge happened"
        if tuidev_manifest_has file "$mj/l.json"; then
            fail "a merge recorded a user-owned file in the manifest"
        fi
    )
    pass "merge-json: a merged user file is not recorded in the manifest"

    # 13i. --merge-json without --upgrade-shipped is refused.
    install_config "$mj/i.json" "$mj/v2.json" --overwrite --merge-json >/dev/null \
        && fail "--merge-json without --upgrade-shipped was accepted"
    [[ ! -e "$mj/i.json" ]] || fail "refused --merge-json still wrote"
    pass "merge-json: needs --upgrade-shipped"
else
    echo "SKIP: --merge-json tests (jq not installed)"
fi

# nfiles DIR — how many entries DIR holds (hidden ones included).
nfiles() { find "$1" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l | tr -d ' '; }
B="$(tuidev_block_begin um)"
E="$(tuidev_block_end um)"

# 14. Markers that do not pair up: write and remove leave the file
#     byte-identical, warn on stderr naming the file, take no backup, leave
#     no temp file and fail; install_config warns and goes on.
um="$tmp/um"
mkdir -p "$um"
# refused NAME CONTENT [BLOCK_ID] — the whole check for one malformed file.
refused() {
    local f="$um/$1" id="${3:-um}" rc out op backups
    printf '%b' "$2" > "$f"
    cp "$f" "$um/.orig"
    backups="$(nfiles "$tmp/backups")"
    for op in write remove; do
        rc=0
        if [[ "$op" == write ]]; then
            out="$(write_managed_block "$f" "$id" "new content" 2>&1 >/dev/null)" || rc=$?
        else
            out="$(remove_managed_block "$f" "$id" 2>&1 >/dev/null)" || rc=$?
        fi
        [[ "$rc" != 0 ]] || fail "$1: $op of an unpaired block returned 0"
        cmp -s "$f" "$um/.orig" || fail "$1: $op changed the file: $(cat "$f")"
        grep -qF "$f" <<< "$out" || fail "$1: $op warned without naming the file: <$out>"
        grep -qF "left as it is" <<< "$out" || fail "$1: $op gave no warning: <$out>"
    done
    rc=0
    out="$(install_config "$f" "$tmp/src" --managed-block "$id" 2>&1)" || rc=$?
    [[ "$rc" == 0 ]] || fail "$1: install_config --managed-block did not go on (rc $rc)"
    cmp -s "$f" "$um/.orig" || fail "$1: install_config changed the file"
    grep -qF "left as it is" <<< "$out" || fail "$1: install_config gave no warning"
    [[ "$(nfiles "$tmp/backups")" == "$backups" ]] || fail "$1: a refused write made a backup"
    [[ -z "$(find "$um" -name '*.tuidev.*')" ]] || fail "$1: a temp file was left behind: $(ls -A "$um")"
}
refused begin-only  "user 1\n$B\nold\nuser after\n"
refused end-only    "user 1\n$E\nuser after\n"
refused dup-begin   "$B\na\n$B\nb\n$E\nuser after\n"
refused dup-end     "$B\na\n$E\nmine\n$E\nuser after\n"
refused wrong-order "$E\nuser middle\n$B\nuser after\n"
refused crlf        "$B\r\nold\r\n$E\r\nuser after\r\n"
refused trailing-sp "$B  \nold\n$E\nuser after\n"
refused agents.md   "notes\n$(tuidev_block_begin um x.md)\nold\nmy rules\n"
# The uninstall case: a begin marker and blank lines only. The old remover
# blanked the file and then deleted it.
refused blanks      "$B\n\n\n"
pass "unpaired markers: write, remove and install_config leave the file byte-identical, with a warning"

# 15. A symlinked target (dotfiles): the link stays a link, the real file gets
#     the content and keeps its mode, both on a write and on a removal.
for m in 644 600; do
    sl="$tmp/sl$m"
    mkdir -p "$sl/dotfiles" "$sl/home"
    printf 'mine\n' > "$sl/dotfiles/rc"
    chmod "$m" "$sl/dotfiles/rc"
    ln -s ../dotfiles/rc "$sl/home/rc"    # relative, as dotfiles managers make them
    write_managed_block "$sl/home/rc" um "block $m" >/dev/null
    [[ -L "$sl/home/rc" ]] || fail "symlink $m: the write replaced the link"
    grep -qxF "block $m" "$sl/dotfiles/rc" || fail "symlink $m: the target did not get the block"
    grep -qxF mine "$sl/dotfiles/rc" || fail "symlink $m: the target lost the user's line"
    [[ "$(file_mode "$sl/dotfiles/rc")" == "$m" ]] || fail "symlink $m: write changed the mode to $(file_mode "$sl/dotfiles/rc")"
    write_managed_block "$sl/home/rc" um "block $m v2" >/dev/null
    grep -qxF "block $m v2" "$sl/dotfiles/rc" || fail "symlink $m: a re-write did not reach the target"
    [[ -L "$sl/home/rc" && "$(file_mode "$sl/dotfiles/rc")" == "$m" ]] || fail "symlink $m: the re-write broke the link or mode"
    remove_managed_block "$sl/home/rc" um >/dev/null
    [[ -L "$sl/home/rc" ]] || fail "symlink $m: the removal replaced the link"
    [[ "$(cat "$sl/dotfiles/rc")" == mine ]] || fail "symlink $m: removal left: $(cat "$sl/dotfiles/rc")"
    [[ "$(file_mode "$sl/dotfiles/rc")" == "$m" ]] || fail "symlink $m: removal changed the mode"
    [[ "$(nfiles "$sl/dotfiles")" == 1 && "$(nfiles "$sl/home")" == 1 ]] \
        || fail "symlink $m: temp files left behind: $(ls -A "$sl/dotfiles" "$sl/home")"
done
# A link to a file that only held the block: the removal empties the target
# but deletes neither the link nor the user's dotfiles copy.
printf '' > "$sl/dotfiles/only"
ln -s ../dotfiles/only "$sl/home/only"
write_managed_block "$sl/home/only" um "x" >/dev/null
remove_managed_block "$sl/home/only" um >/dev/null
[[ -L "$sl/home/only" && -f "$sl/dotfiles/only" ]] || fail "symlink: removing the only block deleted the link or its target"
# A dangling link is refused, not replaced.
ln -s ../dotfiles/missing "$sl/home/dangling"
write_managed_block "$sl/home/dangling" um "x" >/dev/null 2>&1 && fail "symlink: a dangling link was written"
[[ -L "$sl/home/dangling" && ! -e "$sl/dotfiles/missing" ]] || fail "symlink: a dangling link was replaced or followed"
pass "symlinked target: link kept, real file written, mode kept (0644, 0600)"

# 16. The temp file lives next to the target: writes work with TMPDIR
#     missing or read-only, and nothing is left behind. A new file gets the
#     umask's mode, not mktemp's 0600; a changed file is backed up.
tt="$tmp/tt"
mkdir -p "$tt/dir" "$tt/ro"
chmod 555 "$tt/ro"
for t in "$tt/nonexistent" "$tt/ro"; do
    (
        export TMPDIR="$t"
        umask 022
        rm -f "$tt/dir/rc"
        write_managed_block "$tt/dir/rc" um "one" >/dev/null || fail "write with TMPDIR=$t failed"
        [[ "$(file_mode "$tt/dir/rc")" == 644 ]] || fail "new file mode $(file_mode "$tt/dir/rc"), not 644"
        echo "mine" >> "$tt/dir/rc"
        write_managed_block "$tt/dir/rc" um "two" >/dev/null || fail "re-write with TMPDIR=$t failed"
        [[ "$(cat "$tt/dir/rc")" == "$B"$'\n'two$'\n'"$E"$'\n'mine ]] || fail "re-write with TMPDIR=$t: got $(cat "$tt/dir/rc")"
        remove_managed_block "$tt/dir/rc" um >/dev/null || fail "remove with TMPDIR=$t failed"
        [[ "$(cat "$tt/dir/rc")" == mine ]] || fail "remove with TMPDIR=$t: left $(cat "$tt/dir/rc")"
        [[ "$(ls -A "$tt/dir")" == rc ]] || fail "temp files left next to the target: $(ls -A "$tt/dir")"
        [[ -z "$(ls -A "$tt/ro")" ]] || fail "a temp file went to TMPDIR"
    )
done
chmod 755 "$tt/ro"
ls "$tmp/backups"/*tt_dir_rc.* >/dev/null 2>&1 || fail "a changed managed-block file was not backed up"
pass "temp file beside the target: TMPDIR unused, nothing left behind, new files 0644"

# 17. Idempotent: the same write twice leaves the file byte-identical with no
#     new backup; a dry run writes, removes and backs up nothing.
id="$tmp/idem"
printf 'user\n' > "$id"
write_managed_block "$id" um "a"$'\n'"b" >/dev/null
cp "$id" "$id.1"
before="$(nfiles "$tmp/backups")"
write_managed_block "$id" um "a"$'\n'"b" >/dev/null
cmp -s "$id" "$id.1" || fail "a second identical write changed the file"
[[ "$(nfiles "$tmp/backups")" == "$before" ]] || fail "an identical write made a backup"
[[ "$(grep -c 'tuidev managed (um)' "$id")" == 2 ]] || fail "the block was duplicated"
DRY_RUN=true write_managed_block "$id" um "changed" >/dev/null
DRY_RUN=true remove_managed_block "$id" um >/dev/null
DRY_RUN=true write_managed_block "$tmp/idem-new" um "x" >/dev/null
cmp -s "$id" "$id.1" || fail "a dry run changed the file"
[[ ! -e "$tmp/idem-new" ]] || fail "a dry run created a file"
[[ "$(nfiles "$tmp/backups")" == "$before" ]] || fail "a dry run made a backup"
pass "idempotent re-write; dry run writes nothing"

# 18. --overwrite through a symlink keeps the link and the target's mode; a
#     new file takes the source's mode (an executable stays executable).
ow="$tmp/ow"
mkdir -p "$ow/dotfiles"
printf 'old\n' > "$ow/dotfiles/tool"
chmod 600 "$ow/dotfiles/tool"
ln -s dotfiles/tool "$ow/tool"
printf '#!/bin/sh\necho new\n' > "$ow/src"
chmod 755 "$ow/src"
install_config "$ow/tool" "$ow/src" --overwrite >/dev/null
[[ -L "$ow/tool" ]] || fail "--overwrite replaced a symlink"
cmp -s "$ow/dotfiles/tool" "$ow/src" || fail "--overwrite did not reach the link target"
[[ "$(file_mode "$ow/dotfiles/tool")" == 600 ]] || fail "--overwrite changed the target's mode"
( umask 022; install_config "$ow/new/tool" "$ow/src" --overwrite >/dev/null )
[[ "$(file_mode "$ow/new/tool")" == 755 ]] || fail "--overwrite: new file mode $(file_mode "$ow/new/tool"), not 755"
[[ "$(nfiles "$ow/dotfiles")" == 1 ]] || fail "--overwrite left a temp file: $(ls -A "$ow/dotfiles")"
pass "--overwrite: link and mode kept, new files take the source's mode"

# 19. uninstall.sh with a failing backup removes nothing: the config file it
#     would delete stays, with a warning. The backup dir sits under a regular
#     file, so tuidev_backup cannot create it.
(
    for v in XDG_CONFIG_HOME XDG_STATE_HOME TUIDEV_MANIFEST_FILE TUIDEV_MANIFEST_ENABLED; do unset "$v"; done
    export HOME="$tmp/un home" TUIDEV_NO_COLOR=1 NO_COLOR=1 DRY_RUN=false
    export TUIDEV_STATE_DIR="$HOME/.config/tuidev"
    mkdir -p "$HOME/.config/app" "$TUIDEV_STATE_DIR" "$tmp/un-stub"
    : > "$tmp/un-blocker"
    # Nothing outside this HOME: no sudo, brew, launchctl or defaults.
    for c in sudo brew launchctl defaults; do printf '#!/bin/sh\nexit 1\n' > "$tmp/un-stub/$c"; done
    chmod +x "$tmp/un-stub"/*
    export PATH="$tmp/un-stub:$PATH"
    printf 'mine\n' > "$HOME/.config/app/cfg"
    printf 'keep\n%s\nold\n' "$B" > "$HOME/.zshrc"
    cp "$HOME/.zshrc" "$tmp/un-zshrc"
    { echo "file $HOME/.config/app/cfg"; echo "block um $HOME/.zshrc"; } > "$TUIDEV_STATE_DIR/manifest"
    out="$(TUIDEV_BACKUP_DIR="$tmp/un-blocker/backups" bash "$SCRIPT_DIR/../../uninstall.sh" --all </dev/null 2>&1)" || fail "uninstall.sh failed: $(tail -5 <<< "$out")"
    [[ "$(cat "$HOME/.config/app/cfg" 2>/dev/null)" == mine ]] || fail "uninstall removed a file it could not back up"
    grep -qF "could not back up $HOME/.config/app/cfg" <<< "$out" || fail "uninstall: no warning for the failed backup"
    cmp -s "$HOME/.zshrc" "$tmp/un-zshrc" || fail "uninstall changed a file whose block has no end marker"
    grep -qF "left as it is" <<< "$out" || fail "uninstall: no warning for the unpaired block"
)
pass "uninstall: a failed backup removes nothing; an unpaired block is kept, and uninstall goes on"

# 20. A read-only file is never rewritten: the block is neither added (no
#     block yet), nor refreshed (the block is there, as on `tuidev update
#     --configs`), nor removed (an old block, as the sandbox pack drops from
#     ~/.zshrc on every install and uninstall drops all), in a real run or a
#     dry one, directly or through a link, and install_config goes on. One
#     warning, the file byte for byte with its mode, no backup, no temp file.
#     Read-only is the owner's write bit, so this holds for root too, for
#     whom `-w` is always true: on macOS an ACL that grants this user write
#     on a 444 file stands in for root here.
ro="$tmp/ro"; mkdir -p "$ro/home" "$ro/dotfiles"
printf 'mine\n' > "$ro/plain"
printf 'mine\n%s\nold\n%s\nafter\n' "$B" "$E" > "$ro/block"
printf '%s\nold\n%s\n' "$B" "$E" > "$ro/only"
printf 'mine\n%s\nold\n%s\n' "$B" "$E" > "$ro/dotfiles/rc"; ln -s ../dotfiles/rc "$ro/home/rc"
echo "new" > "$ro/src"
for f in "$ro/plain" "$ro/block" "$ro/only" "$ro/dotfiles/rc"; do cp "$f" "$f.orig"; chmod 444 "$f"; done
ro_acl=""
printf 'mine\n%s\nold\n%s\n' "$B" "$E" > "$ro/acl"; cp "$ro/acl" "$ro/acl.orig"; chmod 444 "$ro/acl"
if chmod +a "$(id -un) allow write" "$ro/acl" 2>/dev/null && [[ -w "$ro/acl" ]]; then ro_acl="$ro/acl"; fi
before="$(nfiles "$tmp/backups")"
# ro_once FN FILE DRY — FN (write or remove) refuses FILE with one warning.
ro_once() {
    local rc=0
    TUIDEV_WARNINGS=0
    if [[ "$1" == write ]]; then
        DRY_RUN=$3 write_managed_block "$2" um "new" > "$ro/out" 2> "$ro/err" || rc=$?
    else
        DRY_RUN=$3 remove_managed_block "$2" um > "$ro/out" 2> "$ro/err" || rc=$?
    fi
    [[ "$rc" == 1 ]] || fail "read-only $2 ($1, dry run: $3): returned $rc, not 1"
    [[ "$TUIDEV_WARNINGS" == 1 && "$(grep -c 'is read-only, so it was left as it is' "$ro/err")" == 1 && ! -s "$ro/out" ]] \
        || fail "read-only $2 ($1, dry run: $3): not one warning: $(cat "$ro/out" "$ro/err")"
}
for dry in false true; do
    for f in "$ro/plain" "$ro/block" "$ro/only" "$ro/home/rc" $ro_acl; do ro_once write "$f" "$dry"; done
    for f in "$ro/block" "$ro/only" "$ro/home/rc" $ro_acl; do ro_once remove "$f" "$dry"; done
done
grep -qF "Remove it by hand (the lines from '$B' to '$E')" "$ro/err" || fail "read-only remove: the warning does not say how to remove the block by hand: $(cat "$ro/err")"
install_config "$ro/block" "$ro/src" --managed-block um >/dev/null 2>&1 || fail "install_config stopped at a read-only file"
for f in "$ro/plain" "$ro/block" "$ro/only" "$ro/dotfiles/rc" $ro_acl; do
    [[ -f "$f" ]] || fail "read-only $f was removed"
    cmp -s "$f" "$f.orig" || fail "read-only $f was rewritten: $(cat "$f")"
    [[ "$(file_mode "$f")" == 444 ]] || fail "read-only $f: mode is now $(file_mode "$f")"
done
[[ -L "$ro/home/rc" ]] || fail "read-only: the link was replaced"
[[ "$(nfiles "$tmp/backups")" == "$before" ]] || fail "read-only: a backup was made of a file that was not changed"
[[ -z "$(find "$ro" -name '.*tuidev*')" ]] || fail "read-only: a temp file was left: $(find "$ro" -name '.*tuidev*')"
{ tuidev_file_read_only "$ro/home/rc" && ! tuidev_file_read_only "$ro/src" && ! tuidev_file_read_only "$ro/missing"; } \
    || fail "tuidev_file_read_only: a link to a 444 file, a 644 file, a missing file"
# Writable again: the write and the removal go through.
chmod 644 "$ro/block" "$ro/only"
write_managed_block "$ro/block" um "new" >/dev/null || fail "a file made writable again was not written"
[[ "$(cat "$ro/block")" == mine$'\n'"$B"$'\n'new$'\n'"$E"$'\n'after ]] || fail "after chmod 644: $(cat "$ro/block")"
remove_managed_block "$ro/only" um >/dev/null || fail "a block in a file made writable again was not removed"
[[ ! -e "$ro/only" ]] || fail "after chmod 644: the file that held only the block is still there"
[[ -n "$ro_acl" ]] || echo "SKIP: read-only for root (no ACLs here to stand in for root, and not root)"
pass "a read-only file (owner's write bit off: root too): the block is neither added, refreshed nor removed (dry run and link included), one warning, byte for byte"

# 21. uninstall.sh: a read-only ~/.zshrc keeps its block, says to remove it
#     by hand, and the uninstall goes on.
#     The environment goes through env, not this shell, so test 19's
#     subshell keeps its own.
ru="$tmp/ro home"
mkdir -p "$ru/.config/app" "$ru/.config/tuidev" "$tmp/ro-stub"
for c in sudo brew launchctl defaults; do printf '#!/bin/sh\nexit 1\n' > "$tmp/ro-stub/$c"; done
chmod +x "$tmp/ro-stub"/*
printf 'mine\n' > "$ru/.config/app/cfg"
printf 'keep\n%s\nold\n%s\n' "$B" "$E" > "$ru/.zshrc"; chmod 444 "$ru/.zshrc"
cp "$ru/.zshrc" "$tmp/ro-zshrc"
{ echo "file $ru/.config/app/cfg"; echo "block um $ru/.zshrc"; } > "$ru/.config/tuidev/manifest"
out="$(env -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u TUIDEV_MANIFEST_FILE -u TUIDEV_MANIFEST_ENABLED \
    HOME="$ru" TUIDEV_STATE_DIR="$ru/.config/tuidev" TUIDEV_NO_COLOR=1 NO_COLOR=1 DRY_RUN=false \
    PATH="$tmp/ro-stub:/usr/bin:/bin:/usr/sbin:/sbin" TUIDEV_BACKUP_DIR="$tmp/ro-backups" \
    bash "$SCRIPT_DIR/../../uninstall.sh" --all </dev/null 2>&1)" || fail "uninstall.sh failed: $(tail -5 <<< "$out")"
{ cmp -s "$ru/.zshrc" "$tmp/ro-zshrc" && [[ "$(file_mode "$ru/.zshrc")" == 444 ]]; } || fail "uninstall rewrote a read-only ~/.zshrc"
[[ "$out" == *"$ru/.zshrc is read-only, so it was left as it is"*"Remove it by hand"* ]] \
    || fail "uninstall: no 'remove it by hand' for a read-only ~/.zshrc: $out"
[[ ! -e "$ru/.config/app/cfg" ]] || fail "uninstall stopped at the read-only ~/.zshrc"
pass "uninstall: a read-only ~/.zshrc keeps its block with a 'remove it by hand', and the uninstall goes on"

# 22. A copy of the block's lines outside it, from an install that predates
#     managed blocks: only that copy goes. The user's lines before, between
#     and after it stay; a link stays a link (its target written, mode kept);
#     a read-only file, a dry run, and a copy that is not whole lines leave
#     the file byte for byte.
oc="$tmp/oc"; mkdir -p "$oc/dotfiles"
printf 'alias a=1\nalias b=2\n\n' > "$oc/src"
oc_file() {  # oc_file PATH — user lines, a legacy copy, user lines, the block, user lines, a second copy, user lines
    printf '%s\n' 'mine-1' 'alias a=1' 'alias b=2' 'mine-2' "$B" 'alias a=1' 'alias b=2' "$E" 'mine-3' 'alias a=1' 'alias b=2' 'mine-4' > "$1"
}
oc_file "$oc/rc"
[[ "$(tuidev_outside_copy_lines "$oc/rc" um "$oc/src" pre)" == 2-3 && "$(tuidev_outside_copy_lines "$oc/rc" um "$oc/src" post)" == 10-11 ]] \
    || fail "outside copy: the spans: pre=$(tuidev_outside_copy_lines "$oc/rc" um "$oc/src" pre) post=$(tuidev_outside_copy_lines "$oc/rc" um "$oc/src" post)"
cp "$oc/rc" "$oc/rc.orig"
out="$(DRY_RUN=true remove_outside_copy "$oc/rc" um "$oc/src" pre 2>&1)" || fail "outside copy: a dry run failed: $out"
cmp -s "$oc/rc" "$oc/rc.orig" && [[ "$out" == *"[DRY RUN] would remove the copy"*"(lines 2-3)"* ]] || fail "outside copy: a dry run wrote, or said nothing: $out"
before="$(nfiles "$tmp/backups")"
remove_outside_copy "$oc/rc" um "$oc/src" pre >/dev/null || fail "outside copy: pre failed"
[[ "$(cat "$oc/rc")" == "$(printf '%s\n' 'mine-1' 'mine-2' "$B" 'alias a=1' 'alias b=2' "$E" 'mine-3' 'alias a=1' 'alias b=2' 'mine-4')" ]] \
    || fail "outside copy (pre): not only the copy went: $(cat "$oc/rc")"
remove_outside_copy "$oc/rc" um "$oc/src" post >/dev/null || fail "outside copy: post failed"
[[ "$(cat "$oc/rc")" == "$(printf '%s\n' 'mine-1' 'mine-2' "$B" 'alias a=1' 'alias b=2' "$E" 'mine-3' 'mine-4')" ]] \
    || fail "outside copy (post): not only the copy went: $(cat "$oc/rc")"
[[ "$(nfiles "$tmp/backups")" -gt "$before" ]] || fail "outside copy: no backup"
# Through a link: the link stays, its target gets the change and keeps its mode.
oc_file "$oc/dotfiles/rc"; chmod 640 "$oc/dotfiles/rc"; ln -s dotfiles/rc "$oc/link"
remove_outside_copy "$oc/link" um "$oc/src" pre >/dev/null || fail "outside copy: through a link failed"
[[ -L "$oc/link" && "$(readlink "$oc/link")" == dotfiles/rc && "$(file_mode "$oc/dotfiles/rc")" == 640 ]] || fail "outside copy: the link was replaced, or the mode changed ($(file_mode "$oc/dotfiles/rc"))"
[[ "$(head -2 "$oc/dotfiles/rc")" == mine-1$'\n'mine-2 ]] || fail "outside copy: the link's target did not change: $(cat "$oc/dotfiles/rc")"
# Read-only: left as it is, with a warning, in a real run and a dry one.
oc_file "$oc/ro"; chmod 444 "$oc/ro"; cp "$oc/ro" "$oc/ro.orig"
for dry in false true; do
    rc=0; out="$(DRY_RUN=$dry remove_outside_copy "$oc/ro" um "$oc/src" pre 2>&1)" || rc=$?
    [[ "$rc" == 1 && "$out" == *"is read-only, so it was left as it is"*"lines 2-3"* ]] || fail "outside copy: read-only (dry run: $dry): $rc $out"
done
cmp -s "$oc/ro" "$oc/ro.orig" && [[ "$(file_mode "$oc/ro")" == 444 ]] || fail "outside copy: a read-only file was rewritten"
# Not whole lines (the source's text inside a line of the user's): nothing.
printf '%s\n' 'x alias a=1' 'alias b=2' "$B" 'alias a=1' 'alias b=2' "$E" > "$oc/part"; cp "$oc/part" "$oc/part.orig"
rc=0; remove_outside_copy "$oc/part" um "$oc/src" pre >/dev/null 2>&1 || rc=$?
{ [[ "$rc" == 1 ]] && cmp -s "$oc/part" "$oc/part.orig"; } || fail "outside copy: a copy that is not whole lines was cut"
pass "a copy of the block's lines outside it: only the copy goes (pre and post), user lines kept, a link kept, read-only and dry run untouched"

# tuidev_install_notify: installed executable (status 0); when install_config
# fails and notify.sh is absent, the failure reaches the caller (update.sh
# warns on it), in a real run and a dry one.
nt="$tmp/notify"; mkdir -p "$nt/repo/scripts" "$nt/home"
printf '#!/bin/sh\necho notify\n' > "$nt/repo/scripts/notify.sh"
( HOME="$nt/home"; tuidev_install_notify "$nt/repo" >/dev/null 2>&1 ) || fail "notify: a working install returned non-zero"
[[ -x "$nt/home/.local/bin/notify.sh" ]] || fail "notify: not installed executable"
rm -f "$nt/home/.local/bin/notify.sh"
for dry in false true; do
    rc=0
    # shellcheck disable=SC2329  # the stub is what tuidev_install_notify calls
    ( HOME="$nt/home"; DRY_RUN=$dry; install_config() { return 1; }; tuidev_install_notify "$nt/repo" >/dev/null 2>&1 ) || rc=$?
    [[ "$rc" == 1 ]] || fail "notify: a failed install_config returned $rc, not 1 (dry run: $dry)"
done
[[ ! -e "$nt/home/.local/bin/notify.sh" ]] || fail "notify: a failed install left a file"
pass "tuidev_install_notify: installs executable; reports install_config's failure"

echo ""
echo "All config_write tests passed."
