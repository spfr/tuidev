#!/bin/bash

# ============================================================================
# Fix insecure zsh completion directories
# ============================================================================
# What zsh's compaudit reports (and the Homebrew completion dirs the shipped
# ~/.zshrc adds to fpath), repaired as scripts/lib/completions.sh says: group
# and other write removed from yours; root's through sudo, when it can ask
# without hanging (sudo -n, or this terminal), else the command is named.
# Another user's are never changed (a note names them). A repair removes
# zsh's completion dump, so a new terminal loads the dirs it skipped.
#
# Usage:
#   "$(tuidev home)/scripts/fix_completions.sh" [--dry-run]
#   make fix-completions                         (in a clone)
#
# Exit: 0 nothing of yours or root's is left, 1 something is (its command
# printed), 2 a bad argument. tuidev install runs the same step; tuidev
# check --fix repairs what is yours, without sudo.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/ui.sh disable=SC1091
. "$SCRIPT_DIR/lib/ui.sh"
# shellcheck source=lib/completions.sh disable=SC1091
. "$SCRIPT_DIR/lib/completions.sh"

for arg in "$@"; do
    case "$arg" in
        --dry-run|-n) DRY_RUN=true ;;
        -h|--help)    sed -n '3,19p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)            print_error "Unknown argument: $arg"; exit 2 ;;
    esac
done

print_header "Fixing zsh completion directories"

if ! command -v zsh >/dev/null 2>&1; then
    print_info "zsh is not installed: nothing to check"
    exit 0
fi
if [[ -z "$(completions_audit)" ]]; then
    print_success "compaudit clean: nothing to fix"
    exit 0
fi
completions_plan
if ! completions_pending; then
    completions_notes
    print_success "nothing of yours or root's to fix"
    exit 0
fi
if completions_repair; then
    [[ "$DRY_RUN" == true ]] || print_success "zsh completion dirs pass compaudit: open a new terminal to load the completions it skipped"
    completions_notes
    exit 0
fi
completions_notes
exit 1
