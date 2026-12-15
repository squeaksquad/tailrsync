#!/bin/sh
# Publishes a GitHub release that running copies of tailrsync offer as an update.
# Usage: scripts/release.sh 0.3.0 ["release notes"]
set -eu
cd "$(dirname "$0")/.."

NEW="${1:?usage: scripts/release.sh <version> [notes]}"
NOTES="${2:-tailrsync $NEW}"
TAG="v$NEW"

if [ -n "$(git status --porcelain)" ]; then
    echo "Commit or stash your changes first." >&2
    exit 1
fi
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    echo "$TAG already exists." >&2
    exit 1
fi

echo "$NEW" > VERSION
git commit -q -m "Release $TAG" VERSION
swift test
scripts/build-app.sh

rm -f build/tailrsync.zip
ditto -c -k --keepParent build/tailrsync.app build/tailrsync.zip

git tag "$TAG"
git push -q origin HEAD "$TAG"
gh release create "$TAG" build/tailrsync.zip --title "tailrsync $NEW" --notes "$NOTES"
