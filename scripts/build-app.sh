#!/bin/bash
# build-app.sh — build "PentaxAI.app" for Apple silicon, or as a universal
# app for Apple silicon and Intel Macs.
#
# Usage:  scripts/build-app.sh
#         ARCHS="arm64 x86_64" scripts/build-app.sh     (universal)
#
# Needs Xcode or the Xcode Command Line Tools (Swift 5.9 or newer), and the
# PentaxUtility repository checked out next to this one (../PentaxUtility),
# since the camera engine comes from there.
# Output: build/PentaxAI.app
#
# Environment (all optional):
#   SIGN_IDENTITY   "Developer ID Application: Your Name (TEAMID)" to sign for
#                   distribution. Without it the app gets an ad-hoc signature,
#                   which is all Apple silicon needs to run it on this Mac.
#   ARCHS           default "arm64". "arm64 x86_64" makes a universal app.
#                   That needs full Xcode, not only the Command Line Tools;
#                   if the Command Line Tools are selected and Xcode is in
#                   /Applications, this script uses Xcode for this build only
#                   (it doesn't change xcode-select).
#
# scripts/make-dmg.sh runs this and packages the app as a DMG.

set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="PentaxAI"
EXECUTABLE="PentaxAI"
ARCHS="${ARCHS:-arm64}"
OUT="build"
APP="$OUT/$APP_NAME.app"
ENGINE="../PentaxUtility"

if ! command -v swift >/dev/null 2>&1; then
    echo "error: swift not found. Install Xcode, or the Command Line Tools with: xcode-select --install" >&2
    exit 1
fi
if [[ ! -f "$ENGINE/Package.swift" ]]; then
    echo "error: PentaxUtility isn't checked out next to this folder (expected $ENGINE)." >&2
    exit 1
fi

arch_flags=()
for arch in $ARCHS; do arch_flags+=(--arch "$arch"); done

# A build for more than one architecture goes through Xcode's build system,
# which the Command Line Tools don't have. Use Xcode for this build when the
# Command Line Tools are the selected developer folder.
if (( ${#arch_flags[@]} > 2 )) && [[ -z "${DEVELOPER_DIR:-}" ]]; then
    selected="$(xcode-select -p 2>/dev/null || true)"
    if [[ "$selected" == *CommandLineTools* ]]; then
        if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
            export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
            echo "==> Using Xcode for this universal build ($DEVELOPER_DIR)"
        else
            echo "error: a universal build ($ARCHS) needs full Xcode, and only the Command Line Tools are selected." >&2
            echo "       Install Xcode from the Mac App Store, or set DEVELOPER_DIR to its Developer folder." >&2
            exit 1
        fi
    fi
fi

# Keep this Mac's folder paths out of the app, as PentaxUtility's script does:
# Swift writes "Module/File.swift" in crash messages, and LibRaw's __FILE__ is
# made relative. Both repositories' folders are mapped.
ROOT="$(pwd -P)"
ENGINE_ROOT="$(cd "$ENGINE" && pwd -P)"
path_flags=(
    -Xswiftc -enable-upcoming-feature -Xswiftc ConciseMagicFile
    -Xcxx "-fmacro-prefix-map=$ROOT=."
    -Xcxx "-fmacro-prefix-map=$ENGINE_ROOT=PentaxUtility"
)

echo "==> Building $EXECUTABLE ($ARCHS, release)"
swift build -c release --product "$EXECUTABLE" "${arch_flags[@]}" "${path_flags[@]}"
BIN_DIR="$(swift build -c release "${arch_flags[@]}" "${path_flags[@]}" --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
strip -S -x "$APP/Contents/MacOS/$EXECUTABLE"
# Stop if the program is missing an architecture that was asked for, so a
# "universal" DMG can't quietly hold an Apple silicon only app.
for arch in $ARCHS; do
    if ! lipo "$APP/Contents/MacOS/$EXECUTABLE" -verify_arch "$arch" 2>/dev/null; then
        echo "error: the built program has no $arch code (it has: $(lipo -archs "$APP/Contents/MacOS/$EXECUTABLE"))" >&2
        exit 1
    fi
done
left="$( (LC_ALL=C grep -a -o '/Users/[^/]*/' "$APP/Contents/MacOS/$EXECUTABLE" || true) | wc -l | tr -d ' ')"
if [[ "$left" != "0" ]]; then
    echo "warning: $left folder paths under /Users are still in the app; check before sharing it" >&2
else
    echo "==> No /Users folder paths in the app"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"

# A build number that's new with every commit, so About and the log say
# exactly which build this is: the number of commits as the build number,
# and the commit itself, with "+" when there were changes not yet committed.
if git rev-parse --git-dir >/dev/null 2>&1; then
    build_number="$(git rev-list --count HEAD)"
    # A shallow clone can't count its commits: keep Info.plist's number.
    if [[ "$(git rev-parse --is-shallow-repository)" == "true" ]]; then
        build_number="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")"
    fi
    build_commit="$(git rev-parse --short=7 HEAD)"
    if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then build_commit+="+"; fi
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build_number" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :PentaxAIBuildCommit string $build_commit" "$APP/Contents/Info.plist"
    echo "==> Version $(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist") (build $build_number, $build_commit)"
fi

# The app icon for the Dock and Finder. Made from Resources/Icon/AppIcon.svg
# by scripts/make-icon.py; Info.plist names it (CFBundleIconFile).
echo "==> Adding the app icon"
[[ -f Resources/AppIcon.icns ]] || { echo "error: Resources/AppIcon.icns is missing; run python3 scripts/make-icon.py" >&2; exit 1; }
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# The coach's guides, one plain text file for each kind of photography.
# Your own edited copies live in ~/Library/Application Support/PentaxAI/Guides
# and are used instead.
echo "==> Adding the coach's guides"
mkdir -p "$APP/Contents/Resources/Guides"
cp Resources/Guides/*.md "$APP/Contents/Resources/Guides/"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Licence texts: PentaxAI (GPLv3) and LibRaw (LGPL 2.1 or CDDL 1.0), which
# comes in with the shared engine. Added before signing.
echo "==> Adding licence texts"
LIC="$APP/Contents/Resources/Licenses"
LIBRAW="$ENGINE/ThirdParty/LibRaw"
for f in LICENSE "$LIBRAW/LICENSE.LGPL" "$LIBRAW/LICENSE.CDDL" "$LIBRAW/COPYRIGHT"; do
    [[ -f "$f" ]] || { echo "error: licence file $f is missing" >&2; exit 1; }
done
mkdir -p "$LIC/LibRaw"
cp LICENSE "$LIC/PentaxAI-LICENSE.txt"
cp "$LIBRAW/LICENSE.LGPL" "$LIC/LibRaw/LICENSE.LGPL.txt"
cp "$LIBRAW/LICENSE.CDDL" "$LIC/LibRaw/LICENSE.CDDL.txt"
cp "$LIBRAW/COPYRIGHT" "$LIC/LibRaw/COPYRIGHT.txt"

echo "==> Signing"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
    codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

echo "==> Done: $APP ($(lipo -archs "$APP/Contents/MacOS/$EXECUTABLE"))"
