#!/bin/bash
# Upload what build.sh last built. The flags say where; settings are in the README.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

TO_MOONBASE=false
TO_S3=false
DEMO=false
DRY_RUN=""
ADD_TO_RELEASE=false
NOTES_FILE=""

usage() {
    echo "Usage: $0 [--moonbase [--add] [--notes <file>]] [--s3] [--demo] [--dry-run]"
    echo ""
    echo "Uploads the installers ./build.sh built last."
    echo ""
    echo "Options:"
    echo "  --moonbase         To Moonbase, as a release customers can't see yet; publish it in Moonbase"
    echo "  --add              With --moonbase, add the installers to a release already uploaded. One with"
    echo "                     the same name replaces the one there"
    echo "  --notes <file>     The release notes, with --moonbase"
    echo "  --s3               To S3, each under its own name"
    echo "  --demo             The plugin's web demo to S3, from its repo's CI; for a build made with --plugin"
    echo "  --dry-run          Show what would be uploaded, and upload nothing"
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --moonbase) TO_MOONBASE=true; shift ;;
        --s3) TO_S3=true; shift ;;
        --demo) DEMO=true; shift ;;
        --dry-run) DRY_RUN=--dry-run; shift ;;
        --add) ADD_TO_RELEASE=true; shift ;;
        --notes)
            [ -n "${2:-}" ] || die "--notes needs a file, e.g. --notes NOTES.md"
            NOTES_FILE="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

if [ "$TO_MOONBASE" = false ] && [ "$TO_S3" = false ] && [ "$DEMO" = false ]; then
    echo "Error: nowhere to upload to -- pass --moonbase, --s3 or --demo." >&2
    echo "" >&2
    usage >&2
    exit 1
fi

[ "$ADD_TO_RELEASE" = false ] || [ "$TO_MOONBASE" = true ] || die "--add is for --moonbase."
[ -z "$NOTES_FILE" ] || [ "$TO_MOONBASE" = true ] || die "--notes is the release notes for --moonbase."
[ -z "$NOTES_FILE" ] || [ -f "$NOTES_FILE" ] || die "Release notes not found: $NOTES_FILE"

[ -f "$LAST_BUILD" ] || die "nothing is built yet: run ./build.sh first"

BUNDLE_ID=""
VERSION=""
PLUGIN_REPO=""
PLUGIN_COMMIT=""
INSTALLERS=()
while IFS='=' read -r key value; do
    case "$key" in
        BUNDLE_ID|VERSION|PLUGIN_REPO|PLUGIN_COMMIT) printf -v "$key" '%s' "$value" ;;
        INSTALLER) INSTALLERS+=("$OUTPUT_DIR/$value") ;;
    esac
done < "$LAST_BUILD"

[ -n "$BUNDLE_ID" ] && [ -n "$VERSION" ] && [ ${#INSTALLERS[@]} -gt 0 ] ||
    die "can't read $LAST_BUILD: run ./build.sh again"

log "The last build is $BUNDLE_ID $VERSION${PLUGIN_REPO:+, of $PLUGIN_REPO at ${PLUGIN_COMMIT:0:12}}:"
printf '  %s\n' "${INSTALLERS[@]}" >&2

# Everything is checked before anything is uploaded
if [ "$TO_MOONBASE" = true ] || [ "$TO_S3" = true ]; then
    require_installers "${INSTALLERS[@]}"
fi

if [ "$TO_MOONBASE" = true ]; then
    require_env MOONBASE_ENDPOINT MOONBASE_API_KEY MOONBASE_PRODUCTS
    require_moonbase_cli
    require_moonbase_version "$VERSION"
    PRODUCT="$(moonbase_product "$BUNDLE_ID")" || exit 1
fi

if [ "$TO_S3" = true ] || [ "$DEMO" = true ]; then
    require_aws
fi

[ "$TO_S3" = false ] || require_env S3_INSTALLERS

if [ "$DEMO" = true ]; then
    [ -n "$PLUGIN_REPO" ] || die "--demo is for a build made with ./build.sh --plugin <repo>, which names the demo's repo"
    [ -n "$PLUGIN_COMMIT" ] || die "$LAST_BUILD names no commit for the demo: run ./build.sh again"
    require_env S3_DEMOS
    passed_run "$PLUGIN_REPO" "$DEMO_CI_WORKFLOW" "$PLUGIN_COMMIT" >/dev/null
fi

# This script's flags for each place, to print what is left when one fails
MOONBASE=(--moonbase)
[ "$ADD_TO_RELEASE" = false ] || MOONBASE+=(--add)
[ -z "$NOTES_FILE" ] || MOONBASE+=(--notes "$NOTES_FILE")
S3=""
[ "$TO_S3" = false ] || S3=--s3
DEMO_FLAG=""
[ "$DEMO" = false ] || DEMO_FLAG=--demo

# Takes the flags still to do. The first failure stops the rest, so no place gets a build another refused
stop() {
    log ""
    log "Not uploaded. To carry on from here: ./upload.sh$(printf ' %q' "$@" $DRY_RUN)"
    exit 1
}

if [ "$TO_MOONBASE" = true ]; then
    if [ -n "$DRY_RUN" ]; then
        log "Would upload them to Moonbase as $PRODUCT $VERSION."
    else
        "$SCRIPT_DIR/scripts/upload-moonbase.sh" "${MOONBASE[@]:1}" "$PRODUCT" "$VERSION" "${INSTALLERS[@]}" ||
            stop "${MOONBASE[@]}" $S3 $DEMO_FLAG
    fi
fi

if [ "$TO_S3" = true ]; then
    "$SCRIPT_DIR/scripts/upload-s3.sh" $DRY_RUN "${INSTALLERS[@]}" || stop --s3 $DEMO_FLAG
fi

if [ "$DEMO" = true ]; then
    "$SCRIPT_DIR/scripts/upload-s3.sh" $DRY_RUN --demo "$PLUGIN_REPO" --commit "$PLUGIN_COMMIT" || stop --demo
fi
