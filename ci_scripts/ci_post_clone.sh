#!/bin/zsh
# Xcode Cloud runs this right after it clones the repository.
#
# The exercise catalog lives on the website (bigdoodr.github.io/exercises.json), and the
# app downloads it at launch. The copy bundled in the app is only the offline fallback
# (first launch with no network, App Review) and the source of per-exercise flags that a
# stale download lacks. Refreshing it here means every Xcode Cloud build ships whatever
# the site has, so nobody has to copy the file into this repo by hand.
#
# If the download or the check fails, the copy already in the repo is kept and the build
# goes on: an older catalog is still a working one.

set -u

CATALOG_URL="https://bigdoodr.github.io/exercises.json"
REPO_ROOT="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
BUNDLED="$REPO_ROOT/WorkoutRandomizer/exercises.json"
DOWNLOAD="$(mktemp -t exercises)"
trap 'rm -f "$DOWNLOAD"' EXIT

warn() { echo "warning: exercises.json not refreshed: $1. Keeping the copy in the repo."; exit 0; }

[[ -f "$BUNDLED" ]] || warn "$BUNDLED is missing"

curl --fail --silent --show-error --location --retry 3 --max-time 60 \
    --output "$DOWNLOAD" "$CATALOG_URL" || warn "download from $CATALOG_URL failed"

# The app stops at launch if the bundled catalog doesn't decode, so check the shape first.
plutil -convert json -o /dev/null -- "$DOWNLOAD" 2>/dev/null || warn "the download is not valid JSON"
for key in focusAreas difficulties exercises; do
    plutil -extract "$key" json -o /dev/null -- "$DOWNLOAD" 2>/dev/null || warn "the download has no \"$key\""
done

if cmp -s "$DOWNLOAD" "$BUNDLED"; then
    echo "exercises.json: the repo copy already matches $CATALOG_URL."
else
    cp "$DOWNLOAD" "$BUNDLED"
    echo "exercises.json: replaced the repo copy with $CATALOG_URL for this build."
fi
