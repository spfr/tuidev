#!/bin/bash
# shellcheck disable=SC2015,SC2016  # `A && B || fail`; stub bodies expand in the stub
# Unit tests for scripts/lib/reltree.sh and the Linux release installs of the
# hunk and nvim packs: the tarball is unpacked as a tree, linked into
# ~/.local/bin, recorded for uninstall, replaced whole on a newer release, and
# left alone when the digest is wrong. curl, uname and nvim are stubs: no
# network, and the real HOME is never touched.
# Run: bash scripts/lib/test_reltree.sh  -> exit 0 on pass.
set -eo pipefail
unset XDG_DATA_HOME XDG_CONFIG_HOME HOMEBREW_PREFIX

LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKS_DIR="$LIB_DIR/../install/packs"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/tuidev-test.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }

for t in jq tar; do
    command -v "$t" >/dev/null 2>&1 || { echo "SKIP: $t not installed"; exit 0; }
done

export HOME="$tmp/home" TUIDEV_STATE_DIR="$tmp/home/.config/tuidev" TUIDEV_NO_COLOR=1
export TUIDEV_MANIFEST_FILE="$TUIDEV_STATE_DIR/manifest"
mkdir -p "$HOME/.local/bin" "$TUIDEV_STATE_DIR" "$tmp/bin" "$tmp/fix"
log="$tmp/calls.log"; : > "$log"

# The release record and the asset: curl serves them from the fixtures.
printf '#!/bin/bash\necho "curl $*" >> "%s"\n' "$log" > "$tmp/bin/curl"
cat >> "$tmp/bin/curl" <<EOF
out="" url=""
while [[ \$# -gt 0 ]]; do case "\$1" in -o) out="\$2"; shift 2 ;; https://*) url="\$1"; shift ;; *) shift ;; esac; done
case "\$url" in
    https://api.github.com/*) cat "$tmp/fix/release.json" ;;
    https://github.com/*) cp "$tmp/fix/asset.tar.gz" "\$out" ;;
    *) exit 22 ;;
esac
EOF
chmod +x "$tmp/bin/curl"
ln -s "$(command -v jq)" "$tmp/bin/jq"
export PATH="$tmp/bin:/usr/bin:/bin"

sha() { shasum -a 256 "$1" 2>/dev/null | cut -d' ' -f1 || sha256sum "$1" | cut -d' ' -f1; }
# make_release TAG LAYOUT DIGEST? — LAYOUT: nvim (root dir with bin/nvim) | hunk (nested dir) | flat
make_release() {
    local tag="$1" layout="$2" bad="${3:-}" d="$tmp/fix/src" digest
    rm -rf "$d"; mkdir -p "$d"
    case "$layout" in
        nvim) mkdir -p "$d/nvim-linux-x86_64/bin" "$d/nvim-linux-x86_64/share"
              printf '#!/bin/sh\necho "NVIM %s"\n' "$tag" > "$d/nvim-linux-x86_64/bin/nvim"
              chmod +x "$d/nvim-linux-x86_64/bin/nvim"
              tar -czf "$tmp/fix/asset.tar.gz" -C "$d" nvim-linux-x86_64 ;;
        hunk) mkdir -p "$d/hunkdiff-linux-x64/dist"
              printf '#!/bin/sh\necho "hunk %s"\n' "$tag" > "$d/hunkdiff-linux-x64/dist/hunk"
              tar -czf "$tmp/fix/asset.tar.gz" -C "$d" hunkdiff-linux-x64 ;;
        flat) printf '#!/bin/sh\necho "hunk %s"\n' "$tag" > "$d/hunk"
              tar -czf "$tmp/fix/asset.tar.gz" -C "$d" hunk ;;
    esac
    digest="$(sha "$tmp/fix/asset.tar.gz")"
    [[ -z "$bad" ]] || digest="$(printf 'a%.0s' {1..64})"
    cat > "$tmp/fix/release.json" <<EOF
{"tag_name": "$tag", "assets": [
  {"name": "nvim-linux-x86_64.tar.gz", "digest": "sha256:$digest", "browser_download_url": "https://github.com/neovim/neovim/releases/download/$tag/nvim-linux-x86_64.tar.gz"},
  {"name": "hunkdiff-linux-x64.tar.gz", "digest": "sha256:$digest", "browser_download_url": "https://github.com/modem-dev/hunk/releases/download/$tag/hunkdiff-linux-x64.tar.gz"}
]}
EOF
}

# shellcheck source=./ui.sh disable=SC1091
. "$LIB_DIR/ui.sh"
# shellcheck source=./reltree.sh disable=SC1091
. "$LIB_DIR/reltree.sh"
tuidev_manifest_enable
TREE="$HOME/.local/share/tuidev/nvim"
LINK="$HOME/.local/bin/nvim"

# --- reltree_arch -----------------------------------------------------------
[[ "$(reltree_arch x86_64)" == x64 && "$(reltree_arch aarch64)" == arm64 && "$(reltree_arch arm64)" == arm64 ]] \
    || fail "reltree_arch mapping"
reltree_arch riscv64 >/dev/null && fail "riscv64 has no asset"
pass "reltree_arch maps the machine to the asset's architecture"

# --- dry run ----------------------------------------------------------------
make_release v0.12.0 nvim
: > "$log"
DRY_RUN=true reltree_install neovim/neovim latest nvim-linux-x86_64.tar.gz nvim nvim:bin/nvim >/dev/null || fail "dry run"
[[ -e "$TREE" || -L "$LINK" ]] && fail "dry run wrote something"
[[ -d "$HOME/.local/share" ]] && fail "dry run created the data dir"
grep -q '^curl' "$log" && fail "dry run reached the network"
pass "dry run: no download, nothing written"

# --- install, nested root ---------------------------------------------------
reltree_install neovim/neovim latest nvim-linux-x86_64.tar.gz nvim nvim:bin/nvim >/dev/null || fail "install"
[[ -L "$LINK" && "$(readlink "$LINK")" == "$TREE/bin/nvim" ]] || fail "link: $(readlink "$LINK" 2>/dev/null)"
[[ "$("$LINK")" == "NVIM v0.12.0" ]] || fail "the linked binary does not run"
[[ -d "$TREE/share" ]] || fail "the tree's root directory was not stripped"
grep -qx "tool $LINK" "$TUIDEV_MANIFEST_FILE" && grep -qx "tool $TREE" "$TUIDEV_MANIFEST_FILE" || fail "manifest records"
[[ -z "$(find "$HOME/.local/share/tuidev" -maxdepth 1 -name '.*')" ]] || fail "a stage dir was left behind"
pass "tree unpacked, linked, recorded; stage cleaned"

# --- a newer release replaces the tree whole --------------------------------
mkdir -p "$TREE/stale"
make_release v0.12.1 nvim
reltree_install neovim/neovim latest nvim-linux-x86_64.tar.gz nvim nvim:bin/nvim >/dev/null || fail "reinstall"
[[ "$("$LINK")" == "NVIM v0.12.1" && ! -e "$TREE/stale" ]] || fail "old tree not replaced"
pass "a newer release replaces the tree"

# --- a bad digest leaves the old install working ----------------------------
make_release v0.13.0 nvim bad
out="$(reltree_install neovim/neovim latest nvim-linux-x86_64.tar.gz nvim nvim:bin/nvim 2>&1)" && fail "bad digest accepted"
[[ "$out" == *"checksum mismatch"* ]] || fail "mismatch message: $out"
[[ "$("$LINK")" == "NVIM v0.12.1" ]] || fail "a mismatch touched the install"
[[ -z "$(find "$HOME/.local/share/tuidev" -maxdepth 1 -name '.*')" ]] || fail "a mismatch left a stage dir"
pass "digest mismatch refused, old tree untouched"

# --- a link that is not ours is left alone ----------------------------------
make_release v0.12.2 nvim
rm -rf "$TREE" "$LINK"; printf 'mine\n' > "$LINK"
reltree_install neovim/neovim latest nvim-linux-x86_64.tar.gz nvim nvim:bin/nvim >/dev/null 2>&1 && fail "replaced someone else's nvim"
[[ "$(cat "$LINK")" == mine && ! -e "$TREE" ]] || fail "foreign link or tree touched"
rm -f "$LINK"
pass "a foreign ~/.local/bin entry is never replaced"

# --- layout discovery (hunk) ------------------------------------------------
make_release v0.9.0 hunk
reltree_install modem-dev/hunk latest hunkdiff-linux-x64.tar.gz hunk "hunk:?hunk" >/dev/null || fail "hunk install (nested)"
[[ "$("$HOME/.local/bin/hunk")" == "hunk v0.9.0" ]] || fail "hunk (nested) does not run"
make_release v0.9.1 flat
reltree_install modem-dev/hunk latest hunkdiff-linux-x64.tar.gz hunk "hunk:?hunk" >/dev/null || fail "hunk install (flat)"
[[ "$("$HOME/.local/bin/hunk")" == "hunk v0.9.1" ]] || fail "hunk (flat) does not run"
make_release v0.9.2 nvim
reltree_install modem-dev/hunk latest hunkdiff-linux-x64.tar.gz hunk "hunk:?hunk" >/dev/null 2>&1 && fail "a tarball without hunk was accepted"
[[ "$("$HOME/.local/bin/hunk")" == "hunk v0.9.1" ]] || fail "a bad tarball broke the install"
pass "the hunk binary is found in a nested or flat tarball; a tarball without it is refused"
rm -rf "$HOME/.local/share/tuidev/hunk" "$HOME/.local/bin/hunk"

# --- the packs --------------------------------------------------------------
# uname says Linux on x86_64; no package manager, so the direct path runs.
printf '#!/bin/bash\ncase "$1" in -m) echo x86_64 ;; *) echo Linux ;; esac\n' > "$tmp/bin/uname"; chmod +x "$tmp/bin/uname"
rm -rf "$HOME/.local/share/tuidev" "$LINK"
PATH="$HOME/.local/bin:$PATH"

# shellcheck source=../install/packs/hunk.sh disable=SC1091
. "$PACKS_DIR/hunk.sh"
make_release v0.9.0 hunk
hunk_install >/dev/null 2>&1 || fail "hunk pack"
[[ -x "$HOME/.local/bin/hunk" ]] || fail "hunk pack did not install the release binary on Linux without brew"
: > "$log"
hunk_install >/dev/null 2>&1 || fail "hunk pack re-run"
grep -q '^curl' "$log" && fail "a re-run downloaded hunk again"
pass "hunk pack: release binary on Linux without brew; a re-run does not download"

rm -rf "$HOME/.local/share/tuidev" "$HOME/.local/bin/hunk"
: > "$log"
DRY_RUN=true hunk_install >/dev/null 2>&1 || fail "hunk pack dry run"
[[ -e "$HOME/.local/bin/hunk" || -d "$HOME/.local/share/tuidev" ]] && fail "hunk dry run wrote"
grep -q '^curl' "$log" && fail "hunk dry run reached the network"
pass "hunk pack under --dry-run: nothing fetched or written"

# shellcheck source=../install/packs/nvim.sh disable=SC1091
. "$PACKS_DIR/nvim.sh"
stub_nvim() {  # stub_nvim VERSION: an nvim on PATH reporting VERSION
    mkdir -p "$tmp/sys"
    printf '#!/bin/sh\necho "NVIM v%s"\n' "$1" > "$tmp/sys/nvim"; chmod +x "$tmp/sys/nvim"
}
PATH="$tmp/sys:$PATH"
stub_nvim 0.9.5
_nvim_version_ok && fail "0.9.5 is older than the minimum"
nvim_check && fail "nvim_check accepted an old nvim on Linux"
stub_nvim 0.11.1; _nvim_version_ok && fail "0.11.1 < 0.11.2"
stub_nvim 0.11.2; _nvim_version_ok || fail "0.11.2 meets the minimum"
stub_nvim 0.12.3; _nvim_version_ok || fail "0.12.3 meets the minimum"
stub_nvim 1.0.0; _nvim_version_ok || fail "1.0.0 meets the minimum"
nvim_check || fail "nvim_check rejected a new nvim"
pass "nvim version gate: 0.11.2 is the minimum"

# A new-enough nvim is not touched; an old one is followed by the release tree.
: > "$log"
_nvim_install_config() { :; }; _nvim_install_fragment() { :; }
nvim_install >/dev/null 2>&1 || fail "nvim pack with a current nvim"
grep -q '^curl' "$log" && fail "a current nvim was replaced"
[[ -e "$LINK" ]] && fail "linked over a current nvim"
stub_nvim 0.9.5
make_release v0.12.0 nvim
pkg_install() { return 0; }   # the package manager step leaves the old nvim
PATH="$HOME/.local/bin:$PATH"
nvim_install >/dev/null 2>&1 || fail "nvim pack with an old nvim"
[[ "$(readlink "$LINK")" == "$TREE/bin/nvim" ]] || fail "the release was not linked: $(readlink "$LINK" 2>/dev/null)"
nvim_check || fail "nvim_check rejected the release nvim once it is first on PATH"
pass "nvim pack: current nvim kept; an old one is followed by the release tree"
