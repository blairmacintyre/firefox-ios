#!/bin/bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

# Helpers for the WebXR Browser GitHub Actions workflow.
#   ci.sh select-xcode   switch to the newest installed Xcode 27 (or $XCODE_VERSION, e.g. 27.1)
#   ci.sh simulator      print the id of an available iPhone simulator on the newest iOS runtime
#   ci.sh xrkit          run the XRKit package tests
#   ci.sh app            build the app for testing and run its WebXR tests
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DERIVED="${DERIVED_DATA:-$HOME/DerivedData}"
APP_TESTS=(
  XRSessionManagerTests XRSessionViewControllerTests XRUserScriptsTests XRPermissionsTests
  XRSettingsTests XRZipArchiveTests XRLocalSiteStoreTests XRLocalServerTests
  ShareManagerTests PrivacyPolicySettingTests PasswordManagerViewModelTests
)

select_xcode() {
  local pattern="/Applications/Xcode_${XCODE_VERSION:-27}*.app"
  local xcode
  xcode="$(ls -d $pattern 2>/dev/null | sort -V | tail -1 || true)"
  if [[ -z "$xcode" ]]; then
    echo "No Xcode matching $pattern. Installed:" >&2
    ls -d /Applications/Xcode*.app >&2 || true
    exit 1
  fi
  sudo xcode-select -s "$xcode/Contents/Developer"
  xcodebuild -version
  xcodebuild -downloadComponent MetalToolchain
}

boot() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b
}

simulator() {
  xcrun simctl list devices available --json | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    tail = runtime.rsplit(".", 1)[-1]
    return [int(p) for p in tail.split("-")[1:] if p.isdigit()] if tail.startswith("iOS-") else []
runtimes = sorted((r for r in devices if version(r)), key=version, reverse=True)
preferred = ("iPhone 17 Pro", "iPhone 17", "iPhone 16 Pro", "iPhone 16")
for runtime in runtimes:
    phones = [d for d in devices[runtime] if d["name"].startswith("iPhone")]
    for name in preferred:
        match = [d for d in phones if d["name"] == name]
        if match:
            print(match[0]["udid"])
            sys.exit(0)
for runtime in runtimes:
    phones = [d for d in devices[runtime] if d["name"].startswith("iPhone")]
    if phones:
        print(phones[0]["udid"])
        sys.exit(0)
sys.exit("No available iPhone simulator")
'
}

xrkit() {
  local sim
  sim="$(simulator)"
  boot "$sim"
  cd "$ROOT/XRKit"
  xcodebuild test -scheme XRKit -destination "id=$sim" -derivedDataPath "$DERIVED-xrkit" \
    CODE_SIGNING_ALLOWED=NO
}

app() {
  local sim
  sim="$(simulator)"
  boot "$sim"
  local only=()
  for test in "${APP_TESTS[@]}"; do only+=("-only-testing:ClientTests/$test"); done
  cd "$ROOT"
  xcodebuild build-for-testing -project firefox-ios/Client.xcodeproj -scheme Fennec \
    -destination "id=$sim" -derivedDataPath "$DERIVED" \
    -skipMacroValidation -skipPackagePluginValidation \
    COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO
  xcodebuild test-without-building -project firefox-ios/Client.xcodeproj -scheme Fennec \
    -destination "id=$sim" -derivedDataPath "$DERIVED" "${only[@]}"
}

case "${1:-}" in
  select-xcode) select_xcode ;;
  simulator) simulator ;;
  xrkit) xrkit ;;
  app) app ;;
  *) echo "usage: $0 select-xcode|simulator|xrkit|app" >&2; exit 2 ;;
esac
