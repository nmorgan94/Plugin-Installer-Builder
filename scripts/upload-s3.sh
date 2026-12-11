#!/bin/bash
# Copy installers, and a plugin's web demo, to S3:
#   ./scripts/upload-s3.sh packaging/output/Acme-Reverb-1.2.0-macOS.dmg packaging/output/Acme-Reverb-1.2.0-Windows.exe
#   ./scripts/upload-s3.sh --demo Acme-Reverb
# An installer goes to S3_INSTALLERS/<macOS|Windows>/ under its own name.
# --demo takes the folder the repo's own CI (wasm.yml) made of its main, to S3_DEMOS/<that folder's name>/.
# --commit <sha> takes the demo of that commit instead, as the one the installers were built from.
# --dry-run shows what would be copied and copies nothing.
# Env: S3_INSTALLERS for installers, S3_DEMOS for --demo. The aws CLI is signed in on its own
# Env, optional: S3_CLOUDFRONT, the distribution in front of the bucket, which then drops its copies of what was replaced
# Runs on a Mac, or in Git Bash on Windows
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/common.sh"

DRY_RUN=""
DEMO_REPO=""
DEMO_COMMIT=""
while :; do
    case "${1:-}" in
        --dry-run) DRY_RUN=--dryrun; shift ;;
        --commit)
            [[ "${2:-}" =~ ^[0-9a-f]{40}$ ]] || die "--commit needs a commit's full 40-character ID"
            DEMO_COMMIT="$2"
            shift 2
            ;;
        --demo)
            [ -n "${2:-}" ] || die "--demo needs a repo name, e.g. --demo Acme-Reverb"
            DEMO_REPO="$2"
            shift 2
            ;;
        --*) die "Unknown option: $1" ;;
        *) break ;;
    esac
done

[ $# -gt 0 ] || [ -n "$DEMO_REPO" ] || die "Usage: $0 [--dry-run] [--demo <repo> [--commit <sha>]] [<installer>...]"
[ -z "$DEMO_COMMIT" ] || [ -n "$DEMO_REPO" ] || die "--commit is for --demo."

require_aws
[ $# -eq 0 ] || require_env S3_INSTALLERS
[ -z "$DEMO_REPO" ] || require_env S3_DEMOS

for installer in "$@"; do
    case "$installer" in
        *.dmg|*.pkg|*.exe) ;;
        *) die "$(basename "$installer") isn't a .dmg, .pkg or .exe" ;;
    esac
done
require_installers "$@"

s3() { aws s3 "$@" $DRY_RUN >&2; }

# The paths a distribution serves what was copied at: s3://<bucket>/<key> is /<key>
REPLACED=()

for installer in "$@"; do
    platform=macOS
    [ "${installer##*.}" != exe ] || platform=Windows
    destination="${S3_INSTALLERS%/}/$platform/$(basename "$installer")"
    s3 cp "$installer" "$destination" || die "couldn't copy $(basename "$installer") to S3"
    REPLACED+=("/${destination#s3://*/}")
done

if [ -n "$DEMO_REPO" ]; then
    [ -n "$DEMO_COMMIT" ] || DEMO_COMMIT="$(main_commit "$DEMO_REPO")" || exit 1
    run="$(passed_run "$DEMO_REPO" "$DEMO_CI_WORKFLOW" "$DEMO_COMMIT")" || exit 1
    owner="$(gh_repo repo view --json owner --jq .owner.login)" || die "couldn't read this repo's owner from GitHub"

    DOWNLOAD_DIR="$(mktemp -d)"
    trap 'rm -rf "$DOWNLOAD_DIR"' EXIT
    log "Downloading the demo from $DEMO_REPO's CI run $run..."
    gh run download "$run" --repo "$owner/$DEMO_REPO" --dir "$DOWNLOAD_DIR" >&2 ||
        die "couldn't download the demo. If it has expired, run it again from $DEMO_REPO: gh workflow run $DEMO_CI_WORKFLOW"

    # One upload, a folder named as the demo is
    demos=("$DOWNLOAD_DIR"/*/)
    [ ${#demos[@]} -eq 1 ] && [ -d "${demos[0]}" ] ||
        die "$DEMO_REPO's CI run $run should upload one folder, the demo"

    destination="${S3_DEMOS%/}/$(basename "${demos[0]}")"
    s3 sync "${demos[0]}" "$destination/" || die "couldn't copy the demo to S3"
    REPLACED+=("/${destination#s3://*/}/*")
fi

[ -n "$DRY_RUN" ] || log "Copied to S3."

if [ -n "${S3_CLOUDFRONT:-}" ]; then
    # Git Bash would turn the paths into Windows ones
    CLEAR=(env MSYS_NO_PATHCONV=1 aws cloudfront create-invalidation --distribution-id "$S3_CLOUDFRONT" --paths "${REPLACED[@]}")

    if [ -n "$DRY_RUN" ]; then
        log "Would have CloudFront $S3_CLOUDFRONT drop its copies of: ${REPLACED[*]}"
    elif "${CLEAR[@]}" >/dev/null; then
        log "CloudFront $S3_CLOUDFRONT is dropping its copies, which takes a minute or two."
    else
        log "CloudFront still has its old copies. To have it drop them:"
        log " $(printf ' %q' "${CLEAR[@]}")"
    fi
fi
