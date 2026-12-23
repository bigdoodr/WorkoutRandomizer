#!/bin/zsh
# App Store screenshots for Bodyweight WorkoutRandomizer (3.0, plus the 3.1 scenes), without UI tests.
#
# Builds a Debug copy (screenshot mode is Debug-only), then launches each scene with
# -screenshotMode -screenshotScene <scene>. In that mode the app uses seeded demo data and a fixed
# workout, shows no prompts, scrolls itself where a scene needs it, and prints
# WORKOUTRANDOMIZER_READY=1 once the scene is on screen with a real video frame (it downloads the
# demo videos first, so the first run is slower). The script waits for that line, then captures.
#
# Run from the WorkoutRandomizer repo:
#   iPhone 6.3":   zsh appstore/capture.sh          (the size App Store Connect requires; it scales
#                                                   it down for smaller iPhones)
#   iPhone 6.9":   PREFIX=iphone69 zsh appstore/capture.sh   (optional)
#   iPad 13":      PREFIX=ipad13 zsh appstore/capture.sh
#   iPhone Duo:    PREFIX=duo_outer zsh appstore/capture.sh   (folded; DISPLAY_NUM picks the display)
#                  PREFIX=duo_inner zsh appstore/capture.sh   (unfolded)
#   Mac:           PREFIX=mac zsh appstore/capture.sh
#   Apple Watch:   PREFIX=watch49 zsh appstore/capture.sh
#   Some scenes:   SCENES="12:dynamicisland 03:player" zsh appstore/capture.sh
#   Other device:  DEVICE_NAME="iPhone 17 Pro Max" zsh appstore/capture.sh
# A scene is NUM:name, written to <prefix>_en_<NUM>_<name>.png. Scenes: generate, generate_filters,
# preview, player, rest, recap, history, exercises, timer, stretch, saved, dynamicisland,
# exerciseDetail and browse (3.1), and lockscreen (optional, see below). The Watch uses NUM:name=appScene (workout=watchWorkout, ...).
#
# Lock Screen (11:lockscreen) locks the Simulator with Cmd+L through System Events, so your terminal
# needs Accessibility permission (System Settings > Privacy & Security > Accessibility). It isn't in
# the default list: SCENES="11:lockscreen" zsh appstore/capture.sh
#
# Mac captures use screencapture, so the first run asks for Screen Recording permission for your
# terminal app (System Settings > Privacy & Security > Screen & System Audio Recording). Grant it and
# rerun. The app sizes its window to 1440 x 900 points (2880 x 1800 pixels on a Retina display).
set -euo pipefail

REPO=${REPO:-$PWD}
PREFIX=${PREFIX:-iphone63}
BUNDLE="rocks.scruggsfam.productions.WorkoutRandomizer"
WATCH_BUNDLE="$BUNDLE.watchkitapp"
PROJECT="$REPO/Bodyweight WorkoutRandomizer.xcodeproj"
OUT=${OUT:-"$HOME/Library/Mobile Documents/com~apple~CloudDocs/ClaudeCoWork/Personal-App-Development/BWWR/raw-3.1"}
DD=/tmp/workoutrandomizer-capture-dd
DISPLAY_NUM=${DISPLAY_NUM:-}
WAIT=${WAIT:-3}          # seconds after the app says it's ready, before each capture
TIMEOUT=${TIMEOUT:-300}  # seconds to wait for a scene to be ready (the first run downloads videos)

COMMON_SCENES="01:generate 01:generate_filters 02:preview 03:player 04:rest 05:recap 06:history"
case "$PREFIX" in
  iphone63)  DEVICE_NAME=${DEVICE_NAME:-"iPhone 18 Pro"};          EXPECT="1206x2622"
             DEFAULT_SCENES="$COMMON_SCENES 07:exercises 08:timer 09:stretch 10:saved 12:dynamicisland 13:exerciseDetail 14:browse" ;;
  iphone69)  DEVICE_NAME=${DEVICE_NAME:-"iPhone 18 Pro Max"};      EXPECT="1320x2868"
             DEFAULT_SCENES="$COMMON_SCENES 07:exercises 08:timer 09:stretch 10:saved 12:dynamicisland 13:exerciseDetail 14:browse" ;;
  ipad13)    DEVICE_NAME=${DEVICE_NAME:-"iPad Pro 13-inch (M5)"};  EXPECT="2064x2752"
             DEFAULT_SCENES="$COMMON_SCENES 07:exercises 13:exerciseDetail 14:browse" ;;
  duo_outer) DEVICE_NAME=${DEVICE_NAME:-"iPhone Duo"};             EXPECT="1398x2034"; DISPLAY_NUM=${DISPLAY_NUM:-1}
             DEFAULT_SCENES="$COMMON_SCENES" ;;   # folded: the outer display
  duo_inner) DEVICE_NAME=${DEVICE_NAME:-"iPhone Duo"};             EXPECT="";          DISPLAY_NUM=${DISPLAY_NUM:-3}
             DEFAULT_SCENES="$COMMON_SCENES" ;;   # unfolded: the inner display (landscape)
  mac)       DEVICE_NAME="";                                       EXPECT="2880x1800 2560x1600"   # both App Store sizes
             DEFAULT_SCENES="01:generate 02:preview 03:player 04:rest 05:recap 06:history 07:exercises 13:exerciseDetail 14:browse" ;;
  watch49)   DEVICE_NAME=${DEVICE_NAME:-"Apple Watch Ultra 4 (49mm)"}; EXPECT="422x514"
             DEFAULT_SCENES="01:workout=watchWorkout 02:rest=watchRest 03:done=watchDone" ;;
  *)         DEVICE_NAME=${DEVICE_NAME:?Set DEVICE_NAME for a custom PREFIX}; EXPECT=""
             DEFAULT_SCENES="$COMMON_SCENES" ;;
esac
SCENE_ARRAY=(${=${SCENES:-$DEFAULT_SCENES}})

[[ -d "$PROJECT" ]] || { echo "Run this from the WorkoutRandomizer repo (or set REPO=...)."; exit 1; }
mkdir -p "$OUT"

check() {   # file scene
  local file=$1 scene=$2 dims size
  dims=$(sips -g pixelWidth -g pixelHeight "$file" | awk '/pixelWidth/{w=$2}/pixelHeight/{h=$2}END{print w"x"h}')
  size=$(stat -f%z "$file")
  if (( size < 20000 )); then
    echo "⚠️  $scene: $(basename "$file") is only $size bytes. Probably blank."
  elif [[ -n "$EXPECT" && " $EXPECT " != *" $dims "* ]]; then
    echo "⚠️  $scene: $(basename "$file") is $dims, expected $EXPECT."
  else
    echo "✓ $scene → $(basename "$file") ($dims)"
  fi
}

# Splits "NUM:name[=appScene]" into num, name and the scene the app is launched with.
parse() {
  num=${1%%:*}; local rest=${1#*:}
  name=${rest%%=*}; appscene=${rest#*=}
}

# Waits for a line in the log. Prints nothing; returns 1 on timeout.
wait_for_line() {   # log pattern
  local log=$1 pattern=$2 tries=$(( TIMEOUT * 4 ))
  for (( i = 0; i < tries; i++ )); do
    grep -q "$pattern" "$log" 2>/dev/null && return 0
    sleep 0.25
  done
  return 1
}

# ─── Mac ────────────────────────────────────────────────────────────────────────
if [[ "$PREFIX" == mac ]]; then
  echo "▶︎ Building for macOS (Debug)…"
  xcodebuild -project "$PROJECT" -scheme WorkoutRandomizer -configuration Debug \
    -destination "platform=macOS" -derivedDataPath "$DD" build -quiet
  APP="$DD/Build/Products/Debug/WorkoutRandomizer.app"
  [[ -d "$APP" ]] || { echo "Built app not found at $APP."; exit 1; }
  osascript -e "quit app id \"$BUNDLE\"" >/dev/null 2>&1 || true
  # macOS keeps a window out of the Dock's space, and with the Dock showing, a 1512x982 display has
  # about 884 points of height: too few for a 1440x900-point (2880x1800-pixel) window.
  if [[ "$(defaults read com.apple.dock autohide 2>/dev/null)" != 1 && -z "${KEEP_DOCK:-}" ]]; then
    echo "Hide the Dock first: press Option-Command-D, then run this again. Press it again when the"
    echo "captures are done to bring the Dock back. (KEEP_DOCK=1 skips this check.)"
    exit 1
  fi

  set +e
  failed=0
  for entry in "${SCENE_ARRAY[@]}"; do
    parse "$entry"
    file="$OUT/${PREFIX}_en_${num}_${name}.png"
    log="/tmp/workoutrandomizer_capture_${name}.log"; : > "$log"
    pkill -f "$APP/Contents/MacOS/WorkoutRandomizer" 2>/dev/null; sleep 1   # no copy left from a scene before
    "$APP/Contents/MacOS/WorkoutRandomizer" -screenshotMode -screenshotScene "$appscene" \
      -ApplePersistenceIgnoreState YES > "$log" 2>/dev/null &
    pid=$!
    if ! wait_for_line "$log" "^WORKOUTRANDOMIZER_CAPTURE_RECT="; then
      echo "✗ $name: the app didn't report its window within ${TIMEOUT}s. Its last lines:"
      tail -n 8 "$log" | sed 's/^/    /'
      kill $pid 2>/dev/null; failed=1; continue
    fi
    rect=$(sed -n 's/^WORKOUTRANDOMIZER_CAPTURE_RECT=//p' "$log" | tail -n 1)
    osascript -e "tell application id \"$BUNDLE\" to activate" >/dev/null 2>&1
    sleep "$WAIT"
    wid=$(sed -n 's/^WORKOUTRANDOMIZER_WINDOW_ID=//p' "$log" | tail -n 1)   # printed just after the rect
    tmp="/tmp/workoutrandomizer_capture_$$.png"; rm -f "$tmp"
    # Capture the window itself (-l, no shadow with -o): a region capture (-R) can save one pixel per
    # point, 1440x900, even on a Retina display. -R stays as the fallback.
    if [[ -n "$wid" ]]; then capture=(screencapture -o -x -l"$wid" "$tmp"); else capture=(screencapture -x -R "$rect" "$tmp"); fi
    if ! "${capture[@]}"; then
      echo "✗ $name: screencapture failed. Check Screen Recording permission for your terminal."
      kill $pid 2>/dev/null; failed=1; continue
    fi
    kill $pid 2>/dev/null; wait $pid 2>/dev/null
    mv -f "$tmp" "$file" || { echo "✗ $name: couldn't write $(basename "$file")."; failed=1; continue; }
    check "$file" "$name"
  done
  (( failed )) && echo "Some scenes failed. Copy everything above into the chat."
  echo "Done. Files are in $OUT"
  exit 0
fi

# ─── Simulator (iPhone, iPad, Duo, Apple Watch) ────────────────────────────────
find_udid() {   # name state(Booted|any)
  xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json, sys
name, state = sys.argv[1], sys.argv[2]
for runtime, devices in sorted(json.load(sys.stdin)["devices"].items(), reverse=True):
    for d in devices:
        if d["name"] == name and (state == "any" or d["state"] == state):
            print(d["udid"]); raise SystemExit
' "$1" "$2"
}

UDID=$(find_udid "$DEVICE_NAME" Booted)
if [[ -z "$UDID" ]]; then
  UDID=$(find_udid "$DEVICE_NAME" any)
  if [[ -z "$UDID" ]]; then
    echo "No simulator named '$DEVICE_NAME'. Available ones:"
    xcrun simctl list devices available | grep -v "^==" | sed 's/^/  /'
    echo "Rerun with DEVICE_NAME=\"<exact name>\"."
    exit 1
  fi
  echo "▶︎ Booting $DEVICE_NAME…"
  xcrun simctl boot "$UDID" 2>/dev/null || true
  # Simulator.app lives inside Xcode, so open it by path (open -a can miss it).
  open "$(xcode-select -p)/Applications/Simulator.app" 2>/dev/null || open -a Simulator 2>/dev/null || \
    echo "  (Couldn't open the Simulator app; capturing from the headless simulator.)"
  xcrun simctl bootstatus "$UDID" -b >/dev/null
fi
echo "▶︎ $PREFIX on $DEVICE_NAME ($UDID)"

if [[ "$PREFIX" == watch49 ]]; then
  SCHEME="WorkoutRandomizer for Watch"; APP_BUNDLE="$WATCH_BUNDLE"
  APP_DIR="$DD/Build/Products/Debug-watchsimulator"
else
  SCHEME="WorkoutRandomizer"; APP_BUNDLE="$BUNDLE"
  APP_DIR="$DD/Build/Products/Debug-iphonesimulator"
fi

echo "▶︎ Building (Debug, so screenshot mode is included)…"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
  -destination "id=$UDID" -derivedDataPath "$DD" build -quiet
APP=$(ls -d "$APP_DIR"/*.app 2>/dev/null | grep -v "UITests" | head -n 1)
[[ -d "$APP" ]] || { echo "Built app not found in $APP_DIR."; exit 1; }
xcrun simctl install "$UDID" "$APP"

if [[ "$PREFIX" != watch49 ]]; then
  # 9:41 today as a UTC ISO-8601 string, so iPad (which also shows the date) reads 9:41.
  EPOCH=$(date -j -f "%Y-%m-%d %H:%M:%S" "$(date +%Y-%m-%d) 09:41:00" +%s)
  ISO_TIME=$(date -u -r "$EPOCH" +%Y-%m-%dT%H:%M:%SZ)
  SB_ARGS=(--batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 --operatorName " ")
  if ! xcrun simctl status_bar "$UDID" override --time "$ISO_TIME" "${SB_ARGS[@]}" 2>/dev/null; then
    echo "  (ISO time rejected; using plain 9:41)"
    xcrun simctl status_bar "$UDID" override --time "9:41" "${SB_ARGS[@]}" || true
  fi
else
  echo "  (A Watch simulator's status bar can't be overridden; its clock shows the real time.)"
fi

DISPLAY_ARG=(); [[ -n "$DISPLAY_NUM" ]] && DISPLAY_ARG=(--display="$DISPLAY_NUM")

if [[ -z "${NO_PROMPT:-}" ]]; then
  echo
  case "$PREFIX" in
    duo_outer) read "?Fold the Duo so the OUTER display is on (Device Hub), then press Return… " ;;
    duo_inner) read "?Unfold the Duo so the INNER display is on (Device Hub), then press Return… " ;;
    watch49)   : ;;
    *)         read "?Make sure the simulator is in PORTRAIT, then press Return… " ;;
  esac
fi

set +e
failed=0
for entry in "${SCENE_ARRAY[@]}"; do
  parse "$entry"
  file="$OUT/${PREFIX}_en_${num}_${name}.png"
  log="/tmp/workoutrandomizer_capture_$$.log"; : > "$log"
  xcrun simctl terminate "$UDID" "$APP_BUNDLE" >/dev/null 2>&1
  # --console prints the app's output into the log, which is how it says it's ready. It blocks
  # until the app exits, so it runs in the background and is stopped after the capture.
  xcrun simctl launch --console "$UDID" "$APP_BUNDLE" -screenshotMode -screenshotScene "$appscene" > "$log" 2>&1 &
  launcher=$!
  # The Watch app reports ready too, once its screen is set, so a Watch that is still booting
  # (the Apple logo) isn't captured.
  if ! wait_for_line "$log" "^WORKOUTRANDOMIZER_READY=1"; then
    echo "✗ $name: not ready after ${TIMEOUT}s (a demo video may not have downloaded). Check the network and rerun."
    kill $launcher 2>/dev/null; failed=1; continue
  fi
  if [[ "$name" == lockscreen ]]; then
    # Lock the Simulator (Cmd+L). Needs Accessibility permission for the terminal.
    if ! osascript -e 'tell application "Simulator" to activate' \
         -e 'tell application "System Events" to keystroke "l" using command down' >/dev/null 2>&1; then
      echo "✗ $name: couldn't lock the Simulator. Give your terminal Accessibility permission, or lock it yourself (Cmd+L) and rerun with NO_PROMPT=1."
      failed=1; continue
    fi
    sleep 2
  fi
  sleep "$WAIT"
  # Capture to /tmp first, then move into place from this shell (the simulator can't always
  # overwrite files in iCloud Drive folders).
  tmp="/tmp/workoutrandomizer_capture_$$.png"; rm -f "$tmp"
  if ! xcrun simctl io "$UDID" screenshot --type=png "${DISPLAY_ARG[@]}" "$tmp" >/dev/null; then
    echo "✗ $name: screenshot failed (see the error above). On a two-display device, rerun with DISPLAY_NUM=<number>."; kill $launcher 2>/dev/null; failed=1; continue
  fi
  kill $launcher 2>/dev/null
  mv -f "$tmp" "$file" || { echo "✗ $name: couldn't replace $(basename "$file"). Move the old file out and rerun."; failed=1; continue; }
  check "$file" "$name"
done
xcrun simctl terminate "$UDID" "$APP_BUNDLE" >/dev/null 2>&1
(( failed )) && echo "Some scenes failed. Copy everything above into the chat."
echo "Done. Files are in $OUT"
