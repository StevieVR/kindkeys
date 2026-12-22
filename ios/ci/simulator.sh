#!/bin/bash
# ReThink on an iPhone simulator: the steps behind .github/workflows/ios-simulator.yml and codemagic.yaml.
# Run from the top of the repository on a Mac with Xcode. Choose the parts with these settings:
#
#   FLOW=true          walk through ReThink: linking, typing, the warning, the parent being told (default)
#   PICTURES=light     photograph ReThink's keyboard on every kind of text box: none (default), light,
#                      or "light and dark"
#   REFERENCE=all      photograph Apple's own keyboard again (light and dark); typing: only film it being typed
#                      on (swiped words, held keys); none (default)
#   HEIGHTS=true       check the keyboard's height, its pop-ups and its suggestion bar
#   FEEL=rethink       only how the keyboard moves and answers, filmed: swiping in every kind of box, the suggestion
#                      bar's words, a held delete (KeyboardFeelTests); apple: the same on Apple's keyboard; heights: only
#                      ReThink's height after other keyboards, and its warning; none (default)
#   FEEL_PARTS=testX   with Feel, only these of its tests
#   SHOWCASE=true      photograph the parent's screens with a made-up family, for the website (showcase-*.png)
#   SHOWCASE_LOOK=dark with Showcase, the walk-through's child iPhone in this look (light or dark), at 9:41
#   IPA=true           also build the app file for the phone (out-ipa/KindKeys.ipa)
#   ZIP=true           put everything in rethink-run.zip as well (for services that keep single files)
#   TRY=true           afterwards, leave the simulator on screen with ReThink installed and the parent's
#                      page open in Safari, for trying it by hand over remote screen control (VNC), for
#                      up to TRY_MINUTES (40) or until the build is cancelled
#
# Results go to out/: screenshots, a video, logs, the alerts the server got, and summary.md saying how
# each part went. Exits non-zero if a part failed, after keeping everything.
set -u
ROOT=$(pwd)
export OUT="$ROOT/out"
FLOW=${FLOW:-true}
PICTURES=${PICTURES:-none}
REFERENCE=${REFERENCE:-none}
[ "$REFERENCE" = false ] && REFERENCE=none
HEIGHTS=${HEIGHTS:-false}
FEEL=${FEEL:-none}
SHOWCASE=${SHOWCASE:-false}
SHOWCASE_LOOK=${SHOWCASE_LOOK:-dark}
IPA=${IPA:-false}
ZIP=${ZIP:-false}
TRY=${TRY:-false}
TRY_MINUTES=${TRY_MINUTES:-40}
RESULTS="${TMPDIR:-/tmp}/rethink-results"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
rm -rf "$OUT" "$RESULTS"
mkdir -p "$OUT/screenshots/hold" "$RESULTS"
SUMMARY="$OUT/summary.md"
: > "$SUMMARY"
STARTED=$(date +%s)
touch "$RESULTS/started"
failed=0

note() { echo "$*" | tee -a "$SUMMARY"; }
minutes() { echo "$(( ($(date +%s) - STARTED + 30) / 60 ))"; }

# Runs a command for at most N minutes, so a stuck test can't use up the month's Mac time.
with_limit() {
  local limit=$1; shift
  "$@" &
  local pid=$!
  ( sleep $((limit * 60)); echo "!! stopped after $limit minutes: $*"
    pkill -TERM -P $pid 2>/dev/null; kill -TERM $pid 2>/dev/null
    sleep 10; pkill -KILL -P $pid 2>/dev/null; kill -KILL $pid 2>/dev/null ) &
  local dog=$!
  wait $pid
  local status=$?
  kill $dog 2>/dev/null
  wait $dog 2>/dev/null
  return $status
}

finish() {
  if [ -n "${PARENT_TOKEN:-}" ]; then
    curl -s -H "Authorization: Bearer $PARENT_TOKEN" http://127.0.0.1:8787/v1/alerts | python3 -m json.tool > "$OUT/alerts.json"
    curl -s -H "Authorization: Bearer $PARENT_TOKEN" http://127.0.0.1:8787/v1/family | python3 -m json.tool > "$OUT/family.json"
    { echo; echo "### Alerts on the parent's server"; echo '```json'; cat "$OUT/alerts.json"; echo '```'; } >> "$SUMMARY"
  fi
  mkdir -p "$OUT/crashes"
  find ~/Library/Logs/DiagnosticReports -iname "*KindKeys*" -newer "$RESULTS/started" -exec cp {} "$OUT/crashes/" \; 2>/dev/null
  grep "ReThink keyboard" "$OUT/keyboard.log" 2>/dev/null | cut -c1-300 | tail -40 > "$OUT/keyboard-heights.txt"
  [ -n "${UDID:-}" ] && xcrun simctl ui "$UDID" appearance light > /dev/null 2>&1
  note "took about $(minutes) min"
  if [ "$ZIP" = true ]; then
    (cd "$ROOT" && rm -f rethink-run.zip && zip -qry rethink-run.zip out && ls -la rethink-run.zip)
  fi
  exit $failed
}

# A ReThink server (server/src/node.ts: Node 22.18 or later) with a test family: a parent, a child,
# and a code for linking the child's phone.
if ! node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a==22&&b>=18)?0:1)' 2>/dev/null; then
  note "!! Node 22.18 or later is needed for the ReThink server (found $(node --version 2>/dev/null || echo none))"
fi
# --test-mail: emails are kept for the tests (the parent test types the code a new account gets), never sent.
nohup node server/src/node.ts --host 127.0.0.1 --port 8787 --db "$RESULTS/test.db" --log --test-mail > "$OUT/server.log" 2>&1 &
for i in $(seq 1 30); do curl -sf http://127.0.0.1:8787/healthz > /dev/null && break; sleep 1; done
api() { curl -sf -X "$1" -H "Content-Type: application/json" ${PARENT_TOKEN:+-H "Authorization: Bearer $PARENT_TOKEN"}   ${3:+-d "$3"} "http://127.0.0.1:8787$2"; }
field() { python3 -c "import json,sys; d=json.load(sys.stdin); print(eval('d$1'))"; }
PARENT='"name":"Test Parent","email":"parent@example.com","password":"test password 1","acceptTerms":true'
api POST /v1/auth/signup/code "{$PARENT}" > /dev/null
SIGNUP_CODE=$(curl -sf "http://127.0.0.1:8787/test/mail?to=parent@example.com" | field '["subject"][:6]')
export PARENT_TOKEN=$(api POST /v1/auth/signup "{$PARENT,\"code\":\"$SIGNUP_CODE\"}" | field '["token"]')
CHILD_ID=$(api POST /v1/children '{"name":"Alex","birthYear":2014}' | field '["child"]["id"]')
# A link code lasts 10 minutes, so it's made just before the test that types it (new_link).
new_link() {
  link=$(api POST "/v1/children/$CHILD_ID/links")
  LINK_ID=$(echo "$link" | field '["id"]')
  LINK_CODE=$(echo "$link" | field '["code"]')
}
[ -n "${GITHUB_ACTIONS:-}" ] && echo "::add-mask::$PARENT_TOKEN"

# The newest Xcode (GitHub's images keep several side by side; other services set one up already).
newest=$(ls -d /Applications/Xcode_[0-9]*.app 2>/dev/null | grep -v -i beta | sort -V | tail -1)
[ -n "$newest" ] && sudo xcode-select -s "$newest"
note "$(xcodebuild -version | tr '\n' ' ')"

# With no test chosen (only the app file for the phone), there's no simulator to start or build for.
SIMULATOR=true
if [ "$FLOW" != true ] && [ "$REFERENCE" = none ] && [ "$PICTURES" = none ] && [ "$HEIGHTS" != true ] && [ "$SHOWCASE" != true ] \
    && [ "$FEEL" = none ] && [ "$TRY" != true ]; then
  SIMULATOR=false
fi

if [ "$SIMULATOR" = true ]; then
# The newest iPhone simulator ("iPhone 17" before "iPhone 17 Pro" on the same iOS).
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, os, re, sys
devices = json.load(sys.stdin)["devices"]
found = []
for runtime, items in devices.items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    for d in items:
        if d["name"].startswith("iPhone"):
            plain = bool(re.fullmatch(r"iPhone \d+", d["name"]))
            found.append(((int(m[1]), int(m[2]), plain), d["udid"], d["name"], runtime))
found.sort()
want = os.environ.get("IOS_MAJOR", "newest")
if want.isdigit():
    chosen = [f for f in found if f[0][0] == int(want)]
    if chosen:
        found = chosen
    else:
        print("!! no iOS", want, "simulator; there are:", sorted({f[3] for f in found}), file=sys.stderr)
best = found[-1]
print(best[1])
print("Using", best[2], best[3], file=sys.stderr)
' 2>> "$SUMMARY")
export UDID
[ -n "$UDID" ] || { note "!! no iPhone simulator on this Mac"; failed=1; finish; }
# Show the on-screen keyboard instead of using the Mac's keyboard.
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
# Start the simulator now and let it finish starting up while the app builds (saves a minute or two).
( xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b ) > "$OUT/boot.log" 2>&1 &
boot=$!
fi

# The keyboard pictures and height tests need the keyboard turned on, which the walk-through does (and Feel by itself).
if [ "$FLOW" != true ] && [ "$FEEL" = none ] && { [ "$PICTURES" != none ] || [ "$HEIGHTS" = true ]; }; then
  note "the walk-through runs too: it turns the ReThink keyboard on for the other tests"
  FLOW=true
fi

# Build the app, keyboard and UI tests for the simulator (no particular one, so the build needn't wait).
cd "$ROOT/ios"
if ! command -v xcodegen > /dev/null && ! brew install xcodegen > /dev/null 2>&1; then
  # Homebrew sometimes fails on GitHub's Macs: use XcodeGen's own release instead.
  note "Homebrew couldn't install XcodeGen; using its release from GitHub"
  curl -fsSL -o "${RUNNER_TEMP:-/tmp}/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/latest/download/xcodegen.zip
  unzip -q -o "${RUNNER_TEMP:-/tmp}/xcodegen.zip" -d "${RUNNER_TEMP:-/tmp}/xcodegen"
  export PATH="${RUNNER_TEMP:-/tmp}/xcodegen/xcodegen/bin:$PATH"
fi
xcodegen generate > /dev/null
# How it moves is tested with the code as quick as the phone's is.
FAST=; [ "$FEEL" != none ] && FAST="SWIFT_OPTIMIZATION_LEVEL=-O"
if [ "$SIMULATOR" != true ]; then
  :
elif ! with_limit 20 xcodebuild build-for-testing -project KindKeys.xcodeproj -scheme KindKeys \
    -destination "generic/platform=iOS Simulator" -derivedDataPath build ARCHS=arm64 $FAST \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= > "$OUT/build.log" 2>&1; then
  note "!! build failed"
  { echo '```'; grep -E "error:|failed" "$OUT/build.log" | sort -u | head -100; echo '```'; } >> "$SUMMARY"
  failed=1
  finish
else
  note "built for the simulator ($(minutes) min)"
fi

# The app file for the phone, while the simulator is still starting.
if [ "$IPA" = true ]; then
  build_ipa() {
    # The Swift classifier must give the same answers as the Python model.
    swiftc -O Shared/ToxicityClassifier.swift Tests/main.swift -o "$RESULTS/parity" &&
    "$RESULTS/parity" Shared/Resources/model.bin Shared/Resources/model.json Tests/parity_vectors.json &&
    swiftc -O KindKeysKeyboard/WordModel.swift Tests/words/main.swift -o "$RESULTS/words" &&
    "$RESULTS/words" KindKeysKeyboard/words.txt &&
    xcodebuild -project KindKeys.xcodeproj -scheme KindKeys -configuration Release \
      -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build-device \
      CURRENT_PROJECT_VERSION="${GITHUB_RUN_NUMBER:-1}" \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build || return 1
    rm -rf Payload && mkdir Payload
    cp -R build-device/Build/Products/Release-iphoneos/KindKeys.app Payload/ || return 1
    # Ad-hoc signature only to record the App Group entitlement; sideloading tools re-sign it.
    codesign -f -s - --entitlements KindKeysKeyboard/KindKeysKeyboard.entitlements Payload/KindKeys.app/PlugIns/KindKeysKeyboard.appex &&
    codesign -f -s - --entitlements KindKeys/KindKeys.entitlements Payload/KindKeys.app || return 1
    # Without the App Group the keyboard can't see the child's link, so the parent is never told.
    for b in Payload/KindKeys.app Payload/KindKeys.app/PlugIns/KindKeysKeyboard.appex; do
      codesign -d --entitlements :- "$b" 2>/dev/null | grep -q "group.com.kindkeys.app" \
        || { echo "$b has no App Group entitlement"; return 1; }
    done
    mkdir -p "$ROOT/out-ipa" && rm -f "$ROOT/out-ipa/KindKeys.ipa"
    zip -qry "$ROOT/out-ipa/KindKeys.ipa" Payload
  }
  if with_limit 15 build_ipa > "$OUT/ipa-build.log" 2>&1; then
    note "app file for the phone: built ($(du -h "$ROOT/out-ipa/KindKeys.ipa" | cut -f1))"
  else
    note "!! app file for the phone: FAILED"
    { echo '```'; grep -E "error:|failed|entitlement|mismatch" "$OUT/ipa-build.log" | sort -u | head -60; echo '```'; } >> "$SUMMARY"
    failed=1
  fi
fi

[ "$SIMULATOR" = true ] || finish

# The simulator should be ready by now; give it up to 10 more minutes.
for i in $(seq 1 600); do kill -0 $boot 2>/dev/null || break; sleep 1; done
if kill -0 $boot 2>/dev/null || ! wait $boot; then
  note "!! the simulator didn't start"
  { echo '```'; tail -20 "$OUT/boot.log"; echo '```'; } >> "$SUMMARY"
  failed=1
  finish
fi
note "simulator ready ($(minutes) min)"
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
xcrun simctl spawn "$UDID" defaults write com.apple.Preferences DidShowContinuousPathIntroduction -bool true
# The keyboard's own log lines (heights, appearing) for the whole run.
nohup xcrun simctl spawn "$UDID" log stream --style compact \
  --predicate 'process == "KindKeysKeyboard" AND eventMessage CONTAINS "ReThink"' > "$OUT/keyboard.log" 2>&1 &

# A test can't take a screenshot in the middle of a press (the accent pickers), so it leaves a note in
# hold/ and this takes the picture from outside while the key is still held.
nohup bash -c '
  while true; do
    for f in "$OUT"/screenshots/hold/*.go; do
      [ -e "$f" ] || continue
      rm -f "$f"
      # Several, one after another: taking one can take seconds, and a single photo often came too late.
      sleep 0.5
      for i in 1 2 3 4 5; do
        xcrun simctl io "$UDID" screenshot "${f%.go}-$i.png" > /dev/null 2>&1 || echo "failed: $f $i"
        echo "$(date +%T) took ${f%.go}-$i.png"
      done
    done
    sleep 0.2
  done' > "$OUT/hold-watcher.log" 2>&1 &

export TEST_RUNNER_RETHINK_SHOTS="$OUT/screenshots"

# Films the simulator's screen into <name>.mp4 until stop_film.
film() {
  xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$OUT/$1.mp4" > /dev/null 2>&1 &
  filming=$!
  sleep 2
}
# Ctrl-C makes simctl finish the video; if it hasn't stopped after 10 seconds, stop it anyway.
stop_film() {
  kill -INT $filming 2>/dev/null
  for i in $(seq 1 20); do kill -0 $filming 2>/dev/null || break; sleep 0.5; done
  kill -0 $filming 2>/dev/null && kill -TERM $filming 2>/dev/null
  wait $filming 2>/dev/null
}

# One UI test (or class of them), at most N minutes: name for the log, minutes, -only-testing value.
run_tests() {
  local name=$1 limit=$2 only=$3
  echo "$name: starting ($(minutes) min, at most $limit more)"
  local status try
  for try in 1 2; do
    with_limit "$limit" xcodebuild test-without-building -project KindKeys.xcodeproj -scheme KindKeys \
      -destination "id=$UDID" -derivedDataPath build -only-testing:"$only" \
      -resultBundlePath "$RESULTS/$name$([ $try = 1 ] || echo "-$try").xcresult" > "$OUT/$name.log" 2>&1
    status=$?
    # The simulator sometimes fails to install the tests ("Failed to create promise") or to start ReThink
    # ("does not have a process ID") on its own: once more.
    if [ $status -eq 0 ] || [ $try = 2 ] \
      || ! grep -qiE "failed to install the application|does not have a process ID" "$OUT/$name.log"; then
      break
    fi
    note "$name: the simulator couldn't install or start the app; trying again"
    sleep 10
  done
  if [ $status -eq 0 ]; then
    note "$name: passed ($(minutes) min)"
  else
    note "!! $name: FAILED ($(minutes) min)"
    { echo '```'; grep -E "error:|XCTAssert|Couldn't find|Test Case.*failed|stopped after" "$OUT/$name.log" | head -15; echo '```'; } >> "$SUMMARY"
    # Where it got to, in this run's log too (the service's log may be all there is to look at).
    echo "---- last steps of $name:"
    grep -E "^ *t = |error:|XCTAssert|Couldn't find|stopped after|KeyTapper|^On screen:" "$OUT/$name.log" | tail -60 | cut -c1-300
    echo "---- what the keyboard noticed (its own log):"
    grep -E "typed with another keyboard|appearing|disappearing| box" "$OUT/keyboard.log" 2>/dev/null | tail -12 | cut -c1-200
    echo "---- last requests the test server got:"
    tail -15 "$OUT/server.log" | cut -c1-200
    echo "----"
    failed=1
  fi
  return $status
}

# Turns the ReThink keyboard on in Settings, without linking the iPhone to a parent first as the walk-through does.
keyboard_on() {
  run_tests turn-on 8 KindKeysUITests/ReThinkFlowTests/testTurnOnKeyboard \
    || run_tests turn-on-again 8 KindKeysUITests/ReThinkFlowTests/testTurnOnKeyboard || return 1
  nohup xcrun simctl spawn "$UDID" log stream --style compact \
    --predicate 'process == "KindKeysKeyboard" AND eventMessage CONTAINS "ReThink"' >> "$OUT/keyboard.log" 2>&1 &
}

if [ "$FEEL" != none ]; then
  # Without ReThink's keyboard the rest would only look at Apple's.
  [ "$FEEL" = apple ] || keyboard_on || { note "!! the ReThink keyboard isn't on"; FEEL_PARTS=" "; }
  export TEST_RUNNER_RETHINK_FEEL=$([ "$FEEL" = apple ] && echo apple || echo rethink)
  if [ "$FEEL" = heights ]; then parts="testWarning testHeights"; else parts="testSwipes testWords"; fi
  for part in ${FEEL_PARTS:-$parts}; do
    film "feel-$FEEL-$part"
    run_tests "feel-$part" 14 "KindKeysUITests/KeyboardFeelTests/$part"
    stop_film
  done
  { echo '```'; cat "$OUT"/screenshots/feel/*.txt 2>/dev/null; echo '```'; } >> "$SUMMARY"
fi

if [ "$SHOWCASE" = true ]; then
  # A made-up family (server/scripts/demo.ts: nothing a front page shouldn't show), the clock at 9:41 and full
  # bars as Apple shows phones, then the parent's screens photographed.
  if node "$ROOT/server/scripts/demo.ts" http://127.0.0.1:8787 --pictures > "$OUT/demo.log" 2>&1; then
    xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
      --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 2>/dev/null || true
    export TEST_RUNNER_RETHINK_SERVER=http://localhost:8787 # localhost: the app allows plain http only to local names
    run_tests showcase 10 KindKeysUITests/ReThinkShowcaseTests || true
    # (9:41 stays for the walk-through too, if it runs: its keyboard warning is the website's other picture.)
  else
    note "!! showcase: the made-up family couldn't be set up"; tail -5 "$OUT/demo.log" >> "$SUMMARY"; failed=1
  fi
fi

if [ "$REFERENCE" != none ]; then
  for look in light dark; do
    xcrun simctl ui "$UDID" appearance $look
    film "apple-$look"
    TEST_RUNNER_RETHINK_REFERENCE_TAG=$look run_tests "apple-$look" 12 \
      "KindKeysUITests/AppleKeyboardReferenceTests$([ "$REFERENCE" = typing ] && echo /testAppleTyping)"
    stop_film
  done
  xcrun simctl ui "$UDID" appearance light
fi

if [ "$FLOW" = true ]; then
  # Linking, typing a hurtful message in ReThink and in Messages, the warning, the parent being told.
  # localhost, not 127.0.0.1: the app only allows plain http to local names (NSAllowsLocalNetworking).
  export TEST_RUNNER_RETHINK_SERVER=http://localhost:8787
  export TEST_RUNNER_RETHINK_PARENT_TOKEN="$PARENT_TOKEN"
  # The parent's screens first (their own account), then the child's iPhone.
  # Filmed too: the parent's screens show iOS's own tab bar and page animations, to copy on Android.
  film rethink-iphone-parent
  # While the parent's screens run: how hard ReThink is working, twice a minute, and when it's busy, what it's
  # doing (a page that keeps the app busy makes every step of the test wait; this shows where).
  mkdir -p "$OUT/samples"
  nohup bash -c '
    n=0
    while true; do
      sleep 30
      pid=$(pgrep -f "KindKeys\.app/KindKeys( |$)" | head -1) # its launch arguments follow it
      [ -n "$pid" ] || continue
      cpu=$(ps -o %cpu= -p "$pid" | tr -d " ")
      echo "$(date +%T) cpu $cpu" >> "$OUT/samples/cpu.txt"
      n=$((n+1))
      if [ "${cpu%.*}" -ge 40 ] 2>/dev/null && [ $n -le 30 ]; then
        sample "$pid" 2 -file "$OUT/samples/busy-$n.txt" > /dev/null 2>&1
      fi
    done' > /dev/null 2>&1 &
  pcpu=$!
  run_tests parent 11 KindKeysUITests/ReThinkParentTests || true
  kill $pcpu 2>/dev/null
  stop_film
  new_link
  export TEST_RUNNER_RETHINK_CODE="$LINK_CODE"
  export TEST_RUNNER_RETHINK_LINK_ID="$LINK_ID"
  film rethink-iphone
  # With Showcase, the child's iPhone in the look asked for: the website pictures the warning in light and dark.
  [ "$SHOWCASE" = true ] && xcrun simctl ui "$UDID" appearance "$([ "$SHOWCASE_LOOK" = light ] && echo light || echo dark)"
  if ! run_tests flow 15 KindKeysUITests/ReThinkFlowTests/testChildPhoneFlow; then
    sed -n '/==== UI tree/,/==== end of UI tree/p' "$OUT/flow.log" | head -400 > "$OUT/flow-ui-tree.txt"
  fi
  stop_film
  # Every screenshot the test attached, in case writing them to the folder didn't work.
  xcrun xcresulttool export attachments --path "$RESULTS/flow.xcresult" --output-path "$OUT/attachments" > /dev/null 2>&1
  # ReThink's icon: on the Home Screen in light and dark, and the flat pictures Xcode made from it for older iOS.
  xcrun simctl terminate "$UDID" com.kindkeys.app > /dev/null 2>&1
  mkdir -p "$OUT/icon"
  for look in light dark; do
    xcrun simctl ui "$UDID" appearance $look
    sleep 2
    xcrun simctl io "$UDID" screenshot "$OUT/icon/home-$look.png" > /dev/null 2>&1
  done
  xcrun simctl ui "$UDID" appearance light
  cp build/Build/Products/Debug-iphonesimulator/KindKeys.app/AppIcon*.png "$OUT/icon/" 2>/dev/null || note "no flat icon pictures in the app"
fi

if [ "$FLOW" = true ]; then
  # Taps between keys, likely letters, swiped words, and the language name only when switched to.
  pkill -9 -x KindKeysKeyboard
  film rethink-touch
  run_tests touch 8 KindKeysUITests/ReThinkKeyboardGalleryTests/testTouch
  stop_film
fi

if [ "$HEIGHTS" = true ]; then
  # A fresh keyboard process, so it starts from scratch.
  pkill -9 -x KindKeysKeyboard
  run_tests height 6 KindKeysUITests/ReThinkKeyboardGalleryTests/testHeight
  run_tests bars 6 KindKeysUITests/ReThinkKeyboardGalleryTests/testSuggestionBoxes
  { echo "### Keyboard heights"; echo '```'; cat "$OUT"/screenshots/heights/heights.txt "$OUT"/screenshots/bars/bars.txt 2>/dev/null; echo '```'; } >> "$SUMMARY"
fi

case "$PICTURES" in
  light) looks="light" ;;
  "light and dark") looks="light dark" ;;
  *) looks="" ;;
esac
for look in $looks; do
  # ReThink's keyboard on the same boxes Apple's was photographed on.
  pkill -9 -x KindKeysKeyboard
  xcrun simctl ui "$UDID" appearance $look
  TEST_RUNNER_RETHINK_REFERENCE_TAG=$look run_tests "pictures-$look" 15 \
    KindKeysUITests/ReThinkKeyboardGalleryTests/testReThinkKeyboardGallery
done
if [ -n "$looks" ]; then
  # Away to Apple's keyboard through iOS's globe and back: words typed there are spotted, and the keyboard's
  # log (keyboard.log) shows what it sees as it goes away each way.
  pkill -9 -x KindKeysKeyboard
  run_tests "switching" 8 KindKeysUITests/ReThinkKeyboardGalleryTests/testSwitchingAway
fi

if [ "$TRY" = true ]; then
  # Trying ReThink by hand over VNC: the simulator on screen with ReThink installed (set up from the start,
  # like a new phone, unless the walk-through ran first) and the parent's page open in Safari.
  app=$(ls -d "$ROOT"/ios/build/Build/Products/*-iphonesimulator/KindKeys.app 2>/dev/null | head -1)
  xcrun simctl install "$UDID" "$app"
  # The window showing the simulator: Simulator.app, which Xcode 27 renamed DeviceHub and moved.
  dev=$(xcode-select -p)
  for viewer in "$dev/Applications/Simulator.app" "$dev/../Applications/DeviceHub.app"; do
    [ -d "$viewer" ] && { open "$viewer" --args -CurrentDeviceUDID "$UDID"; break; }
  done
  open "http://localhost:8787/"
  sleep 5
  xcrun simctl launch "$UDID" com.kindkeys.app > /dev/null
  note "ready to try by hand ($(minutes) min)"
  cat << EOF
==================================================================================================
ReThink is ready to try. Under "Explore build machine via SSH or VNC client" above, copy the SSH line
(curl ... | bash), then on your PC, in the ReThink folder, run (this encrypts the whole session):
  powershell -ExecutionPolicy Bypass -File ios\ci\mac-screen.ps1 -Access "<the SSH line>"
sign in to RealVNC Connect if asked, and log in to the Mac with the VNC password from the same place.
- On the Mac's screen: the iPhone simulator with ReThink open, and the parent website in Safari.
- In ReThink, tap Server Settings and enter localhost:8787. Then either create a parent account, or set
  up a child's iPhone with the code the parent website shows (create an account there first).
- Type by clicking ReThink's keys: typing on your own keyboard goes around ReThink.
- This uses free Mac minutes until you press Cancel build (it stops by itself after $TRY_MINUTES minutes).
==================================================================================================
EOF
  sleep $((TRY_MINUTES * 60))
fi

finish
