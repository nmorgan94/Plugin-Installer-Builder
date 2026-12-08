#!/bin/bash
# Build installers from packaging/input/, or from a plugin repo built in CI.
# Settings are in the README; ./build.sh --help lists the stages, which also run on their own.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/common.sh"

NOTARIZE=false
MAC_FORMAT=""  # pkg or dmg
BUILD_EXE=false
PLUGIN_REPO=""
PUBLISH=false
ADD_TO_RELEASE=false
NOTES_FILE=""

usage() {
    echo "Usage: $0 [--plugin <repo>] (--pkg | --dmg) [--exe] [--notarize] [--publish [--add] [--notes <file>]]"
    echo "       $0 [--plugin <repo>] --exe [--publish [--add] [--notes <file>]]"
    echo ""
    echo "Options:"
    echo "  --pkg              Build a .pkg installer"
    echo "  --dmg              Build a .dmg disk image"
    echo "  --exe              Build a Windows .exe installer; can go with --pkg or --dmg"
    echo "  --notarize         Sign and notarize the Mac output (distribution)"
    echo "  --plugin <repo>    Package the build the plugin repo's own CI made of its main,"
    echo "                     instead of packaging/input/"
    echo "  --publish          Upload the installers to Moonbase as a release customers can't see yet;"
    echo "                     publish it in Moonbase"
    echo "  --add              With --publish, add the installers to a release already uploaded, as when"
    echo "                     each platform is built on its own"
    echo "  --notes <file>     The release notes, with --publish"
    echo ""
    echo "The product name, version and bundle ID are read from the plugin bundles."
    echo "Output: packaging/output/<Product-Name>-<version>-<macOS|Windows>.<ext>; Mac output ends -unsigned without --notarize, -not-notarized until stapled."
    echo ""
    echo "A notarized .pkg needs a Developer ID Installer certificate."
    echo "A notarized .dmg needs only a Developer ID Application certificate,"
    echo "so use --dmg if the Installer certificate is unavailable."
    echo ""
    echo "Individual stages, runnable on their own after 'source .env':"
    echo "  scripts/stage-payload.sh"
    echo "  scripts/sign-plugins.sh"
    echo "  pkg/build-pkg.sh"
    echo "  dmg/build-dmg.sh"
    echo "  exe/build-exe.sh"
    echo "  scripts/notarize.sh <artifact>"
    echo "  scripts/publish-moonbase.sh [--add] [--notes <file>] <product-id> <version> <installer>..."
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --notarize)
            NOTARIZE=true
            shift
            ;;
        --pkg|--dmg)
            [ -z "$MAC_FORMAT" ] || [ "$MAC_FORMAT" = "${1#--}" ] ||
                die "--pkg and --dmg are mutually exclusive -- pick one."
            MAC_FORMAT="${1#--}"
            shift
            ;;
        --exe)
            BUILD_EXE=true
            shift
            ;;
        --plugin)
            [ -n "${2:-}" ] || die "--plugin needs a repo name, e.g. --plugin Acme-Reverb"
            PLUGIN_REPO="$2"
            shift 2
            ;;
        --publish)
            PUBLISH=true
            shift
            ;;
        --add)
            ADD_TO_RELEASE=true
            shift
            ;;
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

if [ -z "$MAC_FORMAT" ] && [ "$BUILD_EXE" = false ]; then
    echo "Error: no output format selected -- pass --pkg, --dmg or --exe." >&2
    echo "" >&2
    usage >&2
    exit 1
fi

if [ -z "$MAC_FORMAT" ] && [ "$NOTARIZE" = true ]; then
    echo "Error: --notarize is for Mac installers; Windows signing isn't supported yet." >&2
    exit 1
fi

for var in PRODUCT_NAME BUNDLE_ID VERSION; do
    [ -z "${!var:-}" ] || log "Note: ignoring $var from the environment; it's read from the bundles. Remove it from .env."
done

if [ "$NOTARIZE" = true ]; then
    REQUIRED=(SIGNING_IDENTITY_APP)

    if [ "$MAC_FORMAT" = pkg ]; then
        REQUIRED+=(SIGNING_IDENTITY_INSTALLER)
    fi

    if [ -z "${KEYCHAIN_PROFILE:-}" ]; then
        REQUIRED+=(APPLE_ID APPLE_TEAM_ID APPLE_APP_PASSWORD)
    fi

    require_env "${REQUIRED[@]}"
fi

if [ "$PUBLISH" = true ]; then
    [ -z "$MAC_FORMAT" ] || [ "$NOTARIZE" = true ] ||
        die "--publish needs --notarize: a Mac installer is released only once notarized."
    require_env MOONBASE_ENDPOINT MOONBASE_API_KEY MOONBASE_PRODUCTS
    require_moonbase_cli
fi

[ "$ADD_TO_RELEASE" = false ] || [ "$PUBLISH" = true ] || die "--add is for --publish."

if [ -n "$NOTES_FILE" ]; then
    [ "$PUBLISH" = true ] || die "--notes is the release notes for --publish."
    [ -f "$NOTES_FILE" ] || die "Release notes not found: $NOTES_FILE"
fi

# Sets RELEASE_PRODUCT and RELEASE_VERSION from the bundles just read
find_release() {
    RELEASE_PRODUCT="$(moonbase_product "$BUNDLE_ID")" || exit 1
    require_moonbase_version "$VERSION"
    RELEASE_VERSION="$VERSION"
}

# After the settings checks, so a missing one doesn't wait for a CI build first
if [ -n "$PLUGIN_REPO" ]; then
    # Set first, so a failed or cancelled download is cleaned up too
    trap 'rm -rf "${PLUGIN_DOWNLOAD_DIR:-}"' EXIT
    PLATFORMS=()
    [ -z "$MAC_FORMAT" ] || PLATFORMS+=(macOS)
    [ "$BUILD_EXE" = false ] || PLATFORMS+=(Windows)
    fetch_plugin "$PLUGIN_REPO" "${PLATFORMS[@]}"
fi

# Once, so every stage uses the same installer app
find_installer_tool

export MAC_PLUGINS_DIR WINDOWS_PLUGINS_DIR OUTPUT_DIR

RESULTS=()
INSTALLERS=()

if [ -n "$MAC_FORMAT" ]; then
    "$SCRIPT_DIR/scripts/stage-payload.sh" >/dev/null

    if [ "$PUBLISH" = true ] || [ "$BUILD_EXE" = true ]; then
        read_payload_metadata
    fi

    # Before signing, so a plugin with no Moonbase product stops here
    [ "$PUBLISH" = false ] || find_release

    # Both installers are one release, so stop before signing if the builds differ
    if [ "$BUILD_EXE" = true ]; then
        MAC_BUILD="$PRODUCT_NAME $VERSION"
        MAC_BUNDLE_ID="$BUNDLE_ID"
        read_windows_metadata
        [ "$MAC_BUILD" = "$PRODUCT_NAME $VERSION" ] ||
            die "the Mac build is $MAC_BUILD but the Windows build is $PRODUCT_NAME $VERSION"
        [ "$MAC_BUNDLE_ID" = "$BUNDLE_ID" ] ||
            die "the Mac build's bundle ID is $MAC_BUNDLE_ID, but a Windows build is given $BUNDLE_ID (com.<vendor>.<name>, lower case). Set the plugin's BUNDLE_ID to it"
    fi

    if [ "$NOTARIZE" = true ]; then
        "$SCRIPT_DIR/scripts/sign-plugins.sh"
    fi

    IDENTITY="${SIGNING_IDENTITY_APP:-}"
    [ "$MAC_FORMAT" = dmg ] || IDENTITY="${SIGNING_IDENTITY_INSTALLER:-}"

    if [ "$NOTARIZE" = true ]; then
        SIGN_ARGS=(--sign "$IDENTITY")
    else
        SIGN_ARGS=(--no-sign)
    fi

    FINAL_ARTIFACT="$("$SCRIPT_DIR/$MAC_FORMAT/build-$MAC_FORMAT.sh" "${SIGN_ARGS[@]}")"
    STATUS="Signed & Notarized: No (unsigned build)"

    if [ "$NOTARIZE" = true ]; then
        FINAL_ARTIFACT="$("$SCRIPT_DIR/scripts/notarize.sh" "$FINAL_ARTIFACT")"
        STATUS="Signed & Notarized: Yes"
    fi

    RESULTS+=("📦 Package: $FINAL_ARTIFACT" "🔐 $STATUS")
    INSTALLERS+=("$FINAL_ARTIFACT")
    rm -rf "$PAYLOAD_DIR"
fi

if [ "$BUILD_EXE" = true ]; then
    if [ "$PUBLISH" = true ] && [ -z "$MAC_FORMAT" ]; then
        read_windows_metadata
        find_release
    fi

    EXE_ARTIFACT="$("$SCRIPT_DIR/exe/build-exe.sh")"
    RESULTS+=("📦 Package: $EXE_ARTIFACT" "🔐 Signed: No (Windows signing isn't supported yet)")
    INSTALLERS+=("$EXE_ARTIFACT")
fi

if [ "$PUBLISH" = true ]; then
    UPLOAD=(scripts/publish-moonbase.sh)
    [ "$ADD_TO_RELEASE" = false ] || UPLOAD+=(--add)
    [ -z "$NOTES_FILE" ] || UPLOAD+=(--notes "$NOTES_FILE")
    UPLOAD+=("$RELEASE_PRODUCT" "$RELEASE_VERSION" "${INSTALLERS[@]}")

    if ! "$SCRIPT_DIR/${UPLOAD[0]}" "${UPLOAD[@]:1}"; then
        log ""
        log "The installers are built, but not uploaded. To upload them without building again:"
        log " $(printf ' %q' "${UPLOAD[@]}")"
        exit 1
    fi
    RESULTS+=("🚀 Moonbase: $RELEASE_PRODUCT $RELEASE_VERSION uploaded. Publish it in Moonbase")
fi

echo ""
echo "✅ Build complete!"
printf '%s\n' "${RESULTS[@]}"
