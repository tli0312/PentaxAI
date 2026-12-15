#!/bin/bash
# update-engine.sh — bring in PentaxUtility's latest camera engine.
#
# Usage:  scripts/update-engine.sh [ref]
#
# PentaxAI builds against the PentaxUtility checkout next to it
# (../PentaxUtility). This fetches that repository, shows what changed since
# the version you have, asks before switching, then runs both test suites.
# With no ref it uses the newest version tag; pass a branch or tag to choose.
# It won't touch a PentaxUtility folder with changes you haven't committed.

set -euo pipefail
cd "$(dirname "$0")/.."
ENGINE="../PentaxUtility"

[[ -d "$ENGINE/.git" ]] || { echo "error: no PentaxUtility repository at $ENGINE" >&2; exit 1; }
if [[ -n "$(git -C "$ENGINE" status --porcelain)" ]]; then
    echo "error: PentaxUtility has uncommitted changes. Commit or stash them first." >&2
    exit 1
fi

echo "==> Fetching PentaxUtility"
git -C "$ENGINE" fetch --tags --quiet origin

TARGET="${1:-$(git -C "$ENGINE" tag --list 'v*' --sort=-v:refname | head -n 1)}"
[[ -n "$TARGET" ]] || { echo "error: no version tags found; pass a branch or tag" >&2; exit 1; }
if ! git -C "$ENGINE" rev-parse --verify --quiet "$TARGET^{commit}" >/dev/null; then
    if git -C "$ENGINE" rev-parse --verify --quiet "origin/$TARGET^{commit}" >/dev/null; then
        TARGET="origin/$TARGET"
    else
        echo "error: $TARGET isn't a tag or branch in PentaxUtility" >&2
        exit 1
    fi
fi

CURRENT="$(git -C "$ENGINE" rev-parse --short HEAD)"
NEW="$(git -C "$ENGINE" rev-parse --short "$TARGET^{commit}")"
if [[ "$CURRENT" == "$NEW" ]]; then
    echo "==> Already at $TARGET ($NEW)"
else
    echo "==> Changes from $CURRENT to $TARGET ($NEW):"
    git -C "$ENGINE" log --oneline "$CURRENT..$NEW" || true
    echo
    echo "Engine files changed:"
    git -C "$ENGINE" diff --stat "$CURRENT" "$NEW" -- Sources/PTPKit Sources/CameraKit Sources/ImageKit Sources/ToolKit Package.swift || true
    read -r -p "Switch PentaxUtility to $TARGET? [y/N] " answer
    [[ "$answer" == "y" || "$answer" == "Y" ]] || { echo "Nothing changed."; exit 0; }
    git -C "$ENGINE" checkout --quiet "$TARGET"
fi

echo "==> PentaxUtility tests"
(cd "$ENGINE" && swift run RunTests)
echo "==> PentaxAI tests"
swift run PentaxAITests
echo "==> Engine updated. Build PentaxAI in Xcode or with scripts/build-app.sh."
