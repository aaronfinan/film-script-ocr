#!/bin/zsh
# Builds the app from the current commit on main and publishes it as a GitHub release.
# Used by .github/workflows/release.yml on every push to main, and can be run by hand
# (needs the GitHub CLI, signed in). A commit that already has a release is skipped.
#
# Version: <major.minor from Resources/Info.plist>.<number of commits on main>, e.g. 0.1.12.
set -euo pipefail
cd "$(dirname "$0")/.."

[[ -z "$(git status --porcelain)" ]] || { echo "Commit or stash your changes first."; exit 1; }
git fetch --quiet origin main
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "Releases are made from the pushed tip of main."; exit 1; }

BASE=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
BUILD=$(git rev-list --count HEAD)
VERSION="$BASE.$BUILD"
TAG="v$VERSION"
if gh release view "$TAG" >/dev/null 2>&1; then
  echo "$TAG is already released."
  exit 0
fi

swift test
VERSION=$VERSION BUILD=$BUILD scripts/build-app.sh

ZIP="build/Film-Script-OCR-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "build/Film Script OCR.app" "$ZIP"

PREVIOUS=$(git describe --tags --abbrev=0 2>/dev/null || true)
NOTES=build/release-notes.md
{
  echo "## Changes"
  echo
  if [[ -n "$PREVIOUS" ]]; then git log --pretty='- %s' "$PREVIOUS..HEAD"; else git log --pretty='- %s'; fi
  echo
  echo "## Install"
  echo
  echo "1. Download **$(basename "$ZIP")**, unzip it and drag **Film Script OCR** to Applications."
  echo "2. The app isn't notarised by Apple, so the first time, right-click it and choose **Open**."
  echo "   If macOS says it's damaged, run: \`xattr -cr \"/Applications/Film Script OCR.app\"\`"
  echo
  echo "Requires macOS 14 or later on Apple silicon."
} > "$NOTES"

gh release create "$TAG" "$ZIP" --target "$(git rev-parse HEAD)" --title "Film Script OCR $VERSION" --notes-file "$NOTES"
echo "Released $TAG"
