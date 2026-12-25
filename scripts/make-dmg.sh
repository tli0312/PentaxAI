#!/bin/bash
# make-dmg.sh — build PentaxAI and package it as a drag-to-Applications DMG.
#
# Usage:  scripts/make-dmg.sh               Apple silicon DMG (arm64)
#         scripts/make-dmg.sh universal     universal DMG (Apple silicon and Intel)
#         scripts/make-dmg.sh both          both DMGs, one after the other
#
# Output: build/PentaxAI-<version>-beta.dmg             (Apple silicon)
#         build/PentaxAI-<version>-beta-universal.dmg   (universal)
# The version comes from Resources/Info.plist.
#
# The universal build needs full Xcode (from the Mac App Store), not only the
# Command Line Tools; build-app.sh uses /Applications/Xcode.app for it when the
# Command Line Tools are selected. Each DMG is opened after it's made to check
# that the app inside has the architectures it should.
#
# Environment (all optional):
#   LABEL           word after the version in the file name; default "beta".
#                   LABEL= (empty) gives PentaxAI-<version>.dmg.
#   SKIP_BUILD=1    package the existing build/PentaxAI.app without rebuilding
#                   (it must already have the right architectures)
#   SIGN_IDENTITY   Developer ID identity; signs the app (via build-app.sh) and the DMG
#   NOTARY_PROFILE  name of a notarytool keychain profile; when set, the DMG is sent
#                   to Apple for notarization and the ticket is stapled to it.
#                   Create one with:
#                   xcrun notarytool store-credentials NAME --apple-id YOU --team-id TEAMID

set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="PentaxAI"
APP="build/$APP_NAME.app"
LABEL="${LABEL-beta}"
KIND="${1:-arm64}"

case "$KIND" in
    arm64|apple-silicon|"") KINDS="arm64" ;;
    universal)              KINDS="universal" ;;
    both|all)               KINDS="arm64 universal" ;;
    *)
        echo "usage: scripts/make-dmg.sh [arm64|universal|both]" >&2
        exit 1
        ;;
esac
if [[ "${SKIP_BUILD:-0}" == "1" && "$KINDS" == "arm64 universal" ]]; then
    echo "error: SKIP_BUILD=1 can package one DMG at a time; pass arm64 or universal" >&2
    exit 1
fi

STAGE=""
MNT=""
cleanup() {
    if [[ -n "$MNT" && -d "$MNT" ]]; then
        hdiutil detach -quiet "$MNT" 2>/dev/null || true
        rmdir "$MNT" 2>/dev/null || true
    fi
    if [[ -n "$STAGE" && -d "$STAGE" ]]; then rm -rf -- "$STAGE"; fi
}
trap cleanup EXIT

made=()

make_one() {
    local kind="$1" archs suffix
    if [[ "$kind" == "universal" ]]; then
        archs="arm64 x86_64"
        suffix="-universal"
    else
        archs="arm64"
        suffix=""
    fi

    echo
    echo "======== $APP_NAME DMG: $kind ($archs) ========"
    if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
        ARCHS="$archs" bash scripts/build-app.sh
    fi
    [[ -d "$APP" ]] || { echo "error: $APP not found; run scripts/build-app.sh first" >&2; exit 1; }

    # The app must have exactly the architectures this DMG is named for.
    local have want
    have="$(lipo -archs "$APP/Contents/MacOS/$APP_NAME" | tr ' ' '\n' | sort | xargs)"
    want="$(echo "$archs" | tr ' ' '\n' | sort | xargs)"
    if [[ "$have" != "$want" ]]; then
        echo "error: $APP has $have but the $kind DMG needs $want" >&2
        exit 1
    fi

    local version name dmg
    version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
    name="$APP_NAME-$version${LABEL:+-$LABEL}$suffix"
    dmg="build/$name.dmg"

    STAGE="$(mktemp -d "${TMPDIR:-/tmp}/pentaxai-dmg.XXXXXX")"
    echo "==> Staging"
    ditto "$APP" "$STAGE/$APP_NAME.app"
    ln -s /Applications "$STAGE/Applications"
    # Licence texts beside the app on the disk image, as well as inside it.
    [[ -d "$APP/Contents/Resources/Licenses" ]] || { echo "error: the app has no licence texts; run scripts/build-app.sh" >&2; exit 1; }
    ditto "$APP/Contents/Resources/Licenses" "$STAGE/Licenses"

    echo "==> Creating $dmg"
    rm -f "$dmg"
    hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$dmg" >/dev/null
    rm -rf -- "$STAGE"
    STAGE=""

    if [[ -n "${SIGN_IDENTITY:-}" ]]; then
        echo "==> Signing the DMG"
        codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"
    fi

    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        [[ -n "${SIGN_IDENTITY:-}" ]] || { echo "error: notarization needs SIGN_IDENTITY too" >&2; exit 1; }
        echo "==> Notarizing (this waits for Apple)"
        xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$dmg"
    fi

    # Open the finished DMG and check the app inside it, as a downloader gets it.
    echo "==> Checking the app inside $dmg"
    MNT="$(mktemp -d "${TMPDIR:-/tmp}/pentaxai-mnt.XXXXXX")"
    hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$MNT" "$dmg"
    local inside
    inside="$(lipo -archs "$MNT/$APP_NAME.app/Contents/MacOS/$APP_NAME")"
    codesign --verify --strict "$MNT/$APP_NAME.app"
    [[ -f "$MNT/Licenses/PentaxAI-LICENSE.txt" ]] || { echo "error: no Licenses folder on the DMG" >&2; exit 1; }
    [[ -f "$MNT/$APP_NAME.app/Contents/Resources/AppIcon.icns" ]] || { echo "error: the app on the DMG has no icon" >&2; exit 1; }
    hdiutil detach -quiet "$MNT"
    rmdir "$MNT"
    MNT=""
    echo "    architectures: $inside"

    made+=("$dmg|$inside")
}

for kind in $KINDS; do
    make_one "$kind"
done

echo
echo "==> Done"
for entry in "${made[@]}"; do
    dmg="${entry%%|*}"
    archs="${entry#*|}"
    printf '    %s  (%s, %s)\n' "$dmg" "$archs" "$(du -h "$dmg" | cut -f1 | tr -d ' ')"
    printf '    sha256 %s\n' "$(shasum -a 256 "$dmg" | cut -d' ' -f1)"
done
if [[ "$KINDS" == "arm64 universal" ]]; then
    echo "    (build/$APP_NAME.app is now the universal build)"
fi
