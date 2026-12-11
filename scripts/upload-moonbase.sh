#!/bin/bash
# Upload installers to Moonbase as a release customers can't see until it is published in Moonbase:
#   ./scripts/upload-moonbase.sh [--notes NOTES.md] acme-reverb 1.2.0 packaging/output/Acme-Reverb-1.2.0-macOS.dmg ...
#   ./scripts/upload-moonbase.sh --add acme-reverb 1.2.0 packaging/output/Acme-Reverb-1.2.0-Windows.exe
# --add puts the installers into a release already uploaded, as when each platform is built on its own.
# Customers get them at once if that release is already published.
# Env, required: MOONBASE_ENDPOINT, MOONBASE_API_KEY
# Runs on a Mac, or in Git Bash on Windows
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/common.sh"

RELEASE=(release)
while :; do
    case "${1:-}" in
        --add) RELEASE+=(--add); shift ;;
        --notes)
            [ -f "${2:-}" ] || die "Release notes not found: ${2:-}"
            RELEASE+=(--notes-file "$2")
            shift 2
            ;;
        --*) die "Unknown option: $1" ;;
        *) break ;;
    esac
done

PRODUCT="${1:-}"
VERSION="${2:-}"
[ -n "$PRODUCT" ] && [ -n "$VERSION" ] && [ $# -gt 2 ] ||
    die "Usage: $0 [--add] [--notes <file>] <product-id> <version> <installer>..."
shift 2

require_moonbase_version "$VERSION"
require_env MOONBASE_ENDPOINT MOONBASE_API_KEY
require_moonbase_cli

require_installers "$@"

log "Uploading $PRODUCT $VERSION to Moonbase..."
if ! moonbase_cli "${RELEASE[@]}" "$PRODUCT" "$VERSION" "$@" >&2; then
    [[ " ${RELEASE[*]} " == *" --add "* ]] ||
        log "If Moonbase says this version already has a release, --add puts these installers into it."
    exit 1
fi
log "Uploaded. Customers see it once it is published in Moonbase."
