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
  runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print(next(r["identifier"] for r in reversed(json.load(sys.stdin)["runtimes"]) if r["isAvailable"] and "iOS-" in r["identifier"]))')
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
  xcrun simctl launch "$id" "$bundle" --smoke
  folder=$(xcrun simctl get_app_container "$id" "$bundle" data)
  check="$folder/Library/Application Support/boot.ok"
  for i in {1..70}; do [[ -s "$check" ]] && break; sleep 1; done
  test "$(cat "$check")" = 930
  echo "iPhone 14 simulator launched the bundled game and reported 930 NPCs on $runtime"
fi
