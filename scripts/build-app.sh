#!/bin/bash
# build-app.sh — build "PentaxAI.app" natively for Apple silicon.
#
# Usage:  scripts/build-app.sh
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
#   ARCHS           default "arm64".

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
left="$( (LC_ALL=C grep -a -o '/Users/[^/]*/' "$APP/Contents/MacOS/$EXECUTABLE" || true) | wc -l | tr -d ' ')"
if [[ "$left" != "0" ]]; then
    echo "warning: $left folder paths under /Users are still in the app; check before sharing it" >&2
else
    echo "==> No /Users folder paths in the app"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"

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
