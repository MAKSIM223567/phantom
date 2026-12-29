#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 ios/prepare.py
xcodebuild -version
mkdir -p build
staging=$(mktemp -d "$PWD/build/Stage.XXXXXX")
export PRODUCT_NAME=PHANTOM
build_app() {
  local sdk="$1" output="$2"
  xcodebuild -quiet -project iPhone/PHANTOM.xcodeproj -target PHANTOM -configuration Release \
    -sdk "$sdk" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    CONFIGURATION_BUILD_DIR="$output" OBJROOT="$staging/objects-$sdk" SYMROOT="$staging/products-$sdk" build
}
if [[ "${1:-}" != simulator ]]; then
{ echo 'import Foundation'; cat ios/Updater.swift ios/verify.swift; } > "$staging/check.swift"
xcrun --sdk macosx swift "$staging/check.swift"
mkdir "$staging/Payload"
build_app iphoneos "$staging/products"
cp -R "$staging/products/PHANTOM.app" "$staging/Payload/"
app="$staging/Payload/PHANTOM.app"
plutil -lint "$app/Info.plist" "$app/PrivacyInfo.xcprivacy"
test -f "$app/Assets.car"
cmp "$app/Game/index.html" iPhone/Game/index.html
xcrun lipo "$app/PHANTOM" -verify_arch arm64
xcrun vtool -show-build "$app/PHANTOM"
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$app/Info.plist")" = iPhoneOS
(cd "$staging" && ditto -c -k --norsrc --noextattr --keepParent Payload PHANTOM.ipa)
mv "$staging/PHANTOM.ipa" build/PHANTOM.ipa
unzip -tq build/PHANTOM.ipa
shasum -a 256 build/PHANTOM.ipa
fi
if [[ "${1:-}" == simulator || "${SMOKE:-0}" == 1 ]]; then
  runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys
all_ios=[r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and "iOS-" in r["identifier"]]
print(next((x for x in reversed(all_ios) if "iOS-18-" in x), all_ios[-1]))')
  id=$(xcrun simctl create "PHANTOM test" 'com.apple.CoreSimulator.SimDeviceType.iPhone-14' "$runtime")
  trap 'xcrun simctl delete "$id" >/dev/null || true' EXIT
  echo "Booting $runtime on $id"
  xcrun simctl boot "$id"
  build_app iphonesimulator "$staging/sim"
  codesign --force --sign - "$staging/sim/PHANTOM.app"
  echo "Waiting for SpringBoard"
  xcrun simctl bootstatus "$id" -b
  echo "Installing simulator build"
  xcrun simctl install "$id" "$staging/sim/PHANTOM.app"
  bundle=io.github.maksim223567.phantom
  folder=$(xcrun simctl get_app_container "$id" "$bundle" data)
  data="$folder/Library/Application Support"
  mkdir -p "$data"
  python3 - "$data" <<'PY'
import json,sys,pathlib
p=pathlib.Path(sys.argv[1])
v={"coins":8642,"levels":{},"mode":"campaign","best":7,"siegeV1":1,"raidCampaign":1,"run":{"wave":8,"retry":True,"v":1}}
k="world-requiem-2d-v1"
profile={k:json.dumps(v),"requiem-ascension-settings":json.dumps({"sv":.65,"padSize":115})}
for j in range(1,6):profile[k+'-slot-'+str(j)]=json.dumps({"at":1760000000000,"save":v})
(p/"profile.json").write_text(json.dumps({"format":"PHANTOM/1","data":profile}))
PY
  launch_test() {
    local expected="$1"
    shift
    rm -f "$data/boot.ok"
    xcrun simctl launch "$id" "$bundle" --smoke "$@"
    for i in {1..75}; do [[ -s "$data/boot.ok" ]] && break; sleep 1; done
    test "$(cat "$data/boot.ok")" = "$expected-954"
    python3 - "$data" <<'PY'
import json,sys,pathlib
p=pathlib.Path(sys.argv[1])
profile=json.loads((p/'profile.json').read_text())['data']
k="world-requiem-2d-v1"
assert len(profile)==7 and json.loads(profile[k])['coins']==8642 and json.loads(profile[k])['run']['wave']==8
assert all(json.loads(profile[k+'-slot-'+str(i)])['save']['coins']==8642 for i in range(1,6))
PY
    echo "PASS iPhone 14 $runtime boot $expected / 954 NPCs / profile / 5 slots / 51 arenas / 5 atlas tabs"
  }
  launch_test bundle
  for i in {1..115}; do [[ -s "$data/staged.ok" ]] && break; sleep 1; done
  if [[ ! -s "$data/staged.ok" ]]; then cat "$data/status.txt" || true; echo 'FAIL feed';exit 1;fi
  cache=$(find "$data/GameUpdates" -name index.html -print -quit)
  cmp "$cache" iPhone/Game/index.html
  echo "PASS live feed payload matches the game bundled in this IPA"
  xcrun simctl terminate "$id" "$bundle"
  launch_test cache --offline
  test -s "$data/before-update.json"
  xcrun simctl terminate "$id" "$bundle"
  launch_test cache --offline
  xcrun simctl terminate "$id" "$bundle"
  printf damaged > "$cache"
  launch_test bundle --offline
  echo "PASS automatic fallback after corrupting only simulator cache"
fi
