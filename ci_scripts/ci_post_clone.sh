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

# Runs in a subshell, so warn() ends only this step.
(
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
)

# The exercise database and the routine file (fitness/v1 on the site) are read through the
# FitnessData package, which also downloads newer copies at launch. Bundle the site's current
# copies the same way, keeping the repo copies if a download fails or doesn't look right.
# The site takes several minutes to publish a merge, so a build started right after one can be
# served the previous file: never replace the repo's copy with an older revision.
is_older() {
    local new old
    new="$(plutil -extract revision raw -o - -- "$1" 2>/dev/null)" || return 1
    old="$(plutil -extract revision raw -o - -- "$2" 2>/dev/null)" || return 1
    [[ "$new" != "$old" && "$(printf '%s\n' "$new" "$old" | sort -V | head -n 1)" == "$new" ]]
}
refresh_fitness_file() {
    local name="$1" list="$2"
    local url="https://bigdoodr.github.io/fitness/v1/$name"
    local bundled="$REPO_ROOT/WorkoutRandomizer/fitness-$name"
    local download
    download="$(mktemp "${TMPDIR:-/tmp}/fitness-$name.XXXXXX")"
    if ! curl --fail --silent --show-error --location --retry 3 --max-time 60 --output "$download" "$url"; then
        echo "warning: fitness-$name not refreshed: download from $url failed. Keeping the copy in the repo."
    elif ! plutil -convert json -o /dev/null -- "$download" 2>/dev/null; then
        echo "warning: fitness-$name not refreshed: the download is not valid JSON. Keeping the copy in the repo."
    elif ! plutil -extract format json -o /dev/null -- "$download" 2>/dev/null \
        || ! plutil -extract "$list" json -o /dev/null -- "$download" 2>/dev/null; then
        echo "warning: fitness-$name not refreshed: the download has no \"format\" or \"$list\". Keeping the copy in the repo."
    elif is_older "$download" "$bundled"; then
        echo "warning: fitness-$name not refreshed: the site still serves an older revision than the repo has. Keeping the copy in the repo."
    elif cmp -s "$download" "$bundled"; then
        echo "fitness-$name: the repo copy already matches $url."
    else
        cp "$download" "$bundled"
        echo "fitness-$name: replaced the repo copy with $url for this build."
    fi
    rm -f "$download"
}
refresh_fitness_file exercises.json exercises
refresh_fitness_file routines.json routines
