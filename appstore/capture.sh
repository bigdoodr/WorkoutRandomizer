#!/usr/bin/env bash
# App Store captures for 3.0.
#
# Runs the scene tests in WorkoutRandomizerUITests/ScreenshotTests.swift on each simulator below,
# pulls the attachments out of the .xcresult with xcresulttool, and names them
# <device>_<lang>_<NN>_<scene>.png in raw-3.0. The app runs in screenshot mode (DEBUG only,
# `-screenshotMode`): seeded data, a fixed workout, no prompts. Nothing here changes the app.
#
# Usage:
#   ./capture.sh                      all iPhone/iPad devices below
#   ONLY=iphone69,ipad13 ./capture.sh just those tags
#   SKIP_FOLD_PROMPT=1 ./capture.sh   don't stop to ask for the Duo's fold state
#   LANGS="en" ./capture.sh
#
# The Duo's outer and inner displays are chosen in Device Hub (there's no simctl command for it),
# so the script pauses before each Duo pass for you to set that.
set -euo pipefail

# ---------------- CONFIG ----------------
REPO="${REPO:-$HOME/Library/Mobile Documents/com~apple~CloudDocs/Documents/GitHub/WorkoutRandomizer}"
PROJECT_ARGS=(-project "$REPO/Bodyweight WorkoutRandomizer.xcodeproj")
SCHEME="WorkoutRandomizer"
TEST_CLASS="WorkoutRandomizerUITests/ScreenshotTests"
OUT_DIR="${OUT_DIR:-$HOME/Library/Mobile Documents/com~apple~CloudDocs/ClaudeCoWork/Personal-App-Development/BWWR/raw-3.0}"
WORK_DIR="${WORK_DIR:-$HOME/Library/Caches/bwwr-captures}"
LANGS="${LANGS:-en}"

# tag | simulator name | runtime | orientation | scenes | fold state the Duo must be in ("-" = n/a)
DEVICES=(
  "iphone69|iPhone 18 Pro Max|27.2|portrait|01,02,03,04,05,06,07,08,09,10,11,12|-"
  "duo_outer|iPhone Duo|27.2|portrait|01,02,03,04,05,06|closed (outer display)"
  "duo_inner|iPhone Duo|27.2|landscape|01,02,03,04,05,06|open (inner display)"
  "ipad13|iPad Pro 13-inch (M5)|27.2|portrait|01,02,03,05,06,07|-"
)
# ----------------------------------------

mkdir -p "$OUT_DIR" "$WORK_DIR"

udid_for() {  # name, runtime version
  xcrun simctl list devices available -j | python3 -c '
import json, sys
name, version = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)["devices"]
for runtime, devices in data.items():
    if version in runtime.replace("-", "."):
        for d in devices:
            if d["name"] == name:
                print(d["udid"]); sys.exit(0)
sys.exit(1)' "$1" "$2"
}

pixel_size() { sips -g pixelWidth -g pixelHeight "$1" 2>/dev/null | awk "/pixelWidth/{w=\$2} /pixelHeight/{h=\$2} END{print w\"x\"h}"; }

for entry in "${DEVICES[@]}"; do
  IFS='|' read -r TAG NAME RUNTIME ORIENT SCENES FOLD <<<"$entry"
  if [[ -n "${ONLY:-}" && ",$ONLY," != *",$TAG,"* ]]; then continue; fi

  UDID=$(udid_for "$NAME" "$RUNTIME") || { echo "✗ no simulator named '$NAME' on iOS $RUNTIME"; continue; }
  xcrun simctl boot "$UDID" 2>/dev/null || true
  xcrun simctl ui "$UDID" appearance light 2>/dev/null || true
  # A clean status bar: 9:41, full battery and signal.
  xcrun simctl status_bar "$UDID" override --time "9:41" \
    --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 --operatorName " " 2>/dev/null \
    || echo "note: status bar override not available for $NAME"

  if [[ "$FOLD" != "-" && "${SKIP_FOLD_PROMPT:-0}" != "1" ]]; then
    read -r -p "Set '$NAME' to: $FOLD, in Device Hub, then press Return… " _
  fi

  for LANG_CODE in $LANGS; do
    RESULT="$WORK_DIR/${TAG}_${LANG_CODE}.xcresult"
    EXPORT="$WORK_DIR/${TAG}_${LANG_CODE}_export"
    rm -rf "$RESULT" "$EXPORT"; mkdir -p "$EXPORT"
    echo "▶︎ $TAG ($NAME, iOS $RUNTIME) [$LANG_CODE] $ORIENT scenes: $SCENES"

    # Failed scenes shouldn't stop the others; the summary below says what's missing.
    set +e
    TEST_RUNNER_SCREENSHOT_DEVICE="$TAG" \
    TEST_RUNNER_SCREENSHOT_LANG="$LANG_CODE" \
    TEST_RUNNER_SCREENSHOT_ORIENTATIONS="$ORIENT" \
    TEST_RUNNER_SCREENSHOT_SCENES="$SCENES" \
    xcodebuild test "${PROJECT_ARGS[@]}" -scheme "$SCHEME" \
      -destination "platform=iOS Simulator,id=$UDID" \
      -only-testing:"$TEST_CLASS" \
      -skip-testing:"$TEST_CLASS/testWorkoutPass" \
      -resultBundlePath "$RESULT" -quiet
    STATUS=$?
    set -e
    [[ $STATUS -ne 0 ]] && echo "  (some scenes failed on $TAG; see $RESULT)"

    xcrun xcresulttool export attachments --path "$RESULT" --output-path "$EXPORT" >/dev/null

    python3 - "$EXPORT" "$OUT_DIR" "$TAG" "$LANG_CODE" <<'PY'
import json, re, shutil, sys, pathlib
src, dst, tag, lang = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), sys.argv[3], sys.argv[4]
manifest = json.loads((src / "manifest.json").read_text())
for test in manifest:
    for a in test.get("attachments", []):
        name = a.get("suggestedHumanReadableName", a["exportedFileName"])
        name = re.sub(r"_\d+_[0-9A-Fa-f-]{36}(?=\.\w+$)", "", name)   # strip index/UUID suffix
        if not re.match(r"\d\d_", name):                              # only the scene attachments
            continue
        out = dst / f"{tag}_{lang}_{name}"
        if out.suffix != ".png": out = out.with_suffix(".png")
        shutil.copy(src / a["exportedFileName"], out)
        print("  saved", out.name)
PY
  done
done

# ---- Apple Watch ------------------------------------------------------------------------------
# The Watch app has its own screenshot mode (WatchScreenshotMode.swift): fixed state, set directly,
# so nothing depends on a paired iPhone simulator. Its clock can't be overridden, so it shows the
# simulator's real time.
WATCH_TAG="watch49"; WATCH_NAME="Apple Watch Ultra 4 (49mm)"; WATCH_RUNTIME="27.2"
WATCH_BUNDLE="rocks.scruggsfam.productions.WorkoutRandomizer.watchkitapp"
if [[ -z "${ONLY:-}" || ",${ONLY}," == *",${WATCH_TAG},"* ]]; then
  if W_UDID=$(udid_for "$WATCH_NAME" "$WATCH_RUNTIME"); then
    echo "▶︎ $WATCH_TAG ($WATCH_NAME, watchOS $WATCH_RUNTIME)"
    WATCH_DD="$WORK_DIR/watch-build"
    xcodebuild build "${PROJECT_ARGS[@]}" -scheme "WorkoutRandomizer for Watch" \
      -destination "platform=watchOS Simulator,id=$W_UDID" -derivedDataPath "$WATCH_DD" -quiet
    W_APP=$(ls -d "$WATCH_DD"/Build/Products/Debug-watchsimulator/*.app | head -1)
    xcrun simctl boot "$W_UDID" 2>/dev/null || true
    sleep 8
    xcrun simctl install "$W_UDID" "$W_APP"
    for entry in "01 workout watchWorkout" "02 rest watchRest" "03 done watchDone"; do
      read -r NUM NAME SCENE <<<"$entry"
      xcrun simctl launch --terminate-running-process "$W_UDID" "$WATCH_BUNDLE" -screenshotMode -screenshotScene "$SCENE" >/dev/null
      sleep 7
      OUT="$OUT_DIR/${WATCH_TAG}_en_${NUM}_${NAME}.png"
      xcrun simctl io "$W_UDID" screenshot "$OUT" >/dev/null 2>&1 && echo "  saved $(basename "$OUT")"
    done
  else
    echo "✗ no simulator named '$WATCH_NAME' on watchOS $WATCH_RUNTIME"
  fi
fi

echo
echo "Files in $OUT_DIR:"
for f in "$OUT_DIR"/*.png; do [[ -e "$f" ]] && printf "  %-48s %s\n" "$(basename "$f")" "$(pixel_size "$f")"; done
