#!/bin/bash
# scripts/install/packs/secret.sh - optional pack: secret.
#
# Installs bin/secret to ~/.local/bin/secret so API tokens live in the OS
# secret store (Keychain on macOS, Secret Service / libsecret on Linux)
# instead of plaintext dotfiles.
#
# core also installs secret idempotently; this optional pack lets non-core
# bundles (such as --bundle guard) install it standalone.
#
# Entrypoint: secret_install
# Invoked via: tuidev install --pack secret

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/ui.sh"
# shellcheck source=../../lib/config_write.sh disable=SC1091
. "$SCRIPT_DIR/../../lib/config_write.sh"

secret_install() {
    local src dest="$HOME/.local/bin/secret"
    src="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)/bin/secret"
    print_header "Pack: secret"
    if [[ ! -f "$src" ]]; then
        print_warning "bin/secret is missing from the repo; secret not installed"
        return 0
    fi
    install_config "$dest" "$src" --overwrite
    [[ "${DRY_RUN:-false}" == true ]] || chmod 0755 "$dest"
    print_success "secret pack complete"
}

secret_check() {
    command -v secret >/dev/null 2>&1
}

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    secret_install "$@"
fi
