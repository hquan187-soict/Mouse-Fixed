#!/bin/bash
# Builds the release app for Apple silicon and Intel, and puts it in build/Mouse-Fixed-<version>.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Signed ad hoc: a development certificate would put the email address of its owner in every copy.
# Stripped by the deployment step, so the paths on this Mac don't end up in the app either.
# Without the base entitlements, which would let any other program debug the app and use its permission.
xcodebuild -quiet -project MouseFixed.xcodeproj -scheme MouseFixed -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$work/build" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  DEPLOYMENT_POSTPROCESSING=YES build

app="$work/build/Build/Products/Release/Mouse Fixed.app"
codesign --verify --deep --strict "$app"
[ "$(lipo -archs "$app/Contents/MacOS/Mouse Fixed")" = "x86_64 arm64" ]
if grep -rqF "$HOME" "$app"; then
  echo "The app contains paths from this Mac." >&2
  exit 1
fi

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
dmg="build/Mouse-Fixed-$version.dmg"
mkdir "$work/dmg"
ditto "$app" "$work/dmg/Mouse Fixed.app"
ln -s /Applications "$work/dmg/Applications"
mkdir -p build
hdiutil create -quiet -ov -volname "Mouse Fixed" -srcfolder "$work/dmg" -format UDZO "$dmg"
hdiutil verify -quiet "$dmg"

echo "$dmg"
shasum -a 256 "$dmg"
