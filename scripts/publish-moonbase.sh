#!/bin/bash
# Upload installers to Moonbase as a release customers can't see yet, or publish one:
#   ./scripts/publish-moonbase.sh [--notes NOTES.md] acme-reverb 1.2.0 packaging/output/Acme-Reverb-1.2.0-Installer.dmg ...
#   ./scripts/publish-moonbase.sh --add acme-reverb 1.2.0 packaging/output/Acme-Reverb-1.2.0-Installer.exe
#   ./scripts/publish-moonbase.sh --live acme-reverb 1.2.0
# --add puts the installers into a release already uploaded, as when each platform is built on its own.
# Customers get them at once if that release is already published.
# Env, required: MOONBASE_ENDPOINT, MOONBASE_API_KEY
# Runs on a Mac, or in Git Bash on Windows
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/common.sh"

LIVE=false
OPTIONS=()
while :; do
    case "${1:-}" in
        --live) LIVE=true; shift ;;
        --add)  OPTIONS+=(--add); shift ;;
        --notes)
            [ -f "${2:-}" ] || die "Release notes not found: ${2:-}"
            OPTIONS+=(--notes-file "$2")
            shift 2
            ;;
        *) break ;;
    esac
done

PRODUCT="${1:-}"
VERSION="${2:-}"
[ -n "$PRODUCT" ] && [ -n "$VERSION" ] ||
    die "Usage: $0 [--add] [--notes <file>] <product-id> <version> <installer>... | --live <product-id> <version>"
shift 2

require_moonbase_version "$VERSION"

if [ "$LIVE" = true ]; then
    [ ${#OPTIONS[@]} -eq 0 ] || die "--live goes by itself: it publishes a release already uploaded"
    [ $# -eq 0 ] || die "--live publishes a release already uploaded; it takes no files"
else
    [ $# -gt 0 ] || die "no installers to upload"

    for installer in "$@"; do
        [ -f "$installer" ] || die "Installer not found: $installer"
        case "$installer" in
            *-unsigned.*|*-not-notarized.*) die "$(basename "$installer") isn't notarized, so it isn't released" ;;
        esac
    done
fi

require_env MOONBASE_ENDPOINT MOONBASE_API_KEY
require_moonbase_cli

if [ "$LIVE" = true ]; then
    log "Publishing $PRODUCT $VERSION: customers are offered it from now..."
    moonbase_cli publish "$PRODUCT" "$VERSION" >&2
    exit 0
fi

RELEASE=(release "$PRODUCT" "$VERSION" "$@")
[ ${#OPTIONS[@]} -eq 0 ] || RELEASE+=("${OPTIONS[@]}")

log "Uploading $PRODUCT $VERSION to Moonbase..."
moonbase_cli "${RELEASE[@]}" >&2
log "Uploaded. Customers see it once published: $0 --live $PRODUCT $VERSION"
