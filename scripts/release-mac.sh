#!/bin/bash
set -euo pipefail

fail() {
  echo "$*" >&2
  exit 1
}

: "${RELEASE_TAG:?Set RELEASE_TAG}" "${GITHUB_RUN_NUMBER:?Set GITHUB_RUN_NUMBER}"
: "${SPARKLE_FEED_URL:?Set SPARKLE_FEED_URL}" "${SPARKLE_PUBLIC_ED_KEY:?Set SPARKLE_PUBLIC_ED_KEY}"
[[ "$RELEASE_TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Expected vMAJOR.MINOR.PATCH"
[[ "$GITHUB_RUN_NUMBER" =~ ^[1-9][0-9]*$ ]] || fail "Expected a positive build number"
[[ "$SPARKLE_FEED_URL" =~ ^https://[^/[:space:]]+(/[^[:space:]]*)?$ ]] || fail "Expected an HTTPS feed"
[[ "$SPARKLE_PUBLIC_ED_KEY" =~ ^[A-Za-z0-9+/]{43}=$ ]] || fail "Expected a base64 Ed25519 public key"

if [[ $# == 2 && $1 == --check-app ]]; then
  # Exercise the signing order on a private copy, without Apple credentials.
  source_app=$2
  work=$(mktemp -d "${TMPDIR:?}/vibehardware-sign.XXXXXX")
  identity=(-s - --timestamp=none)
  entitlements=Apps/Mac/VibeHardware.entitlements
elif [[ $# == 0 ]]; then
  : "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM}" "${DEVELOPER_ID:?Set DEVELOPER_ID}" "${NOTARY_PROFILE:?Set NOTARY_PROFILE}"
  mkdir -p dist
  work=$(mktemp -d "$PWD/dist/release.XXXXXX")
  xcodebuild archive -quiet -skipPackagePluginValidation -onlyUsePackageVersionsFromResolvedFile \
    -project VibeHardware.xcodeproj -scheme VibeHardware -configuration Release \
    -destination 'generic/platform=macOS' ARCHS=arm64 -archivePath "$work/Mac.xcarchive" \
    -derivedDataPath "$PWD/dist/DerivedData" \
    CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_IDENTITY="$DEVELOPER_ID" \
    MARKETING_VERSION="${RELEASE_TAG#v}" CURRENT_PROJECT_VERSION="$GITHUB_RUN_NUMBER" \
    SPARKLE_FEED_URL="$SPARKLE_FEED_URL" SPARKLE_PUBLIC_ED_KEY="$SPARKLE_PUBLIC_ED_KEY"
  source_app="$work/Mac.xcarchive/Products/Applications/VibeHardware.app"
  identity=(-s "$DEVELOPER_ID" --timestamp)
  entitlements="$work/archived.plist"
  codesign -d --entitlements "$entitlements" --xml "$source_app"
else
  fail "Usage: $0 [--check-app /path/to/VibeHardware.app]"
fi

app="$work/stage/VibeHardware.app"
mkdir "$work/stage"
ditto "$source_app" "$app"
check_info() {
  [[ $(plutil -extract "$1" raw "$app/Contents/Info.plist") == "$2" ]] || fail "Unexpected $1 in $app"
}
check_info CFBundleIdentifier com.rxlab.VibeHardware
check_info CFBundleShortVersionString "${RELEASE_TAG#v}"
check_info CFBundleVersion "$GITHUB_RUN_NUMBER"
check_info SUFeedURL "$SPARKLE_FEED_URL"
check_info SUPublicEDKey "$SPARKLE_PUBLIC_ED_KEY"
check_info SURequireSignedFeed true
check_info SUVerifyUpdateBeforeExtraction true
[[ $(lipo -archs "$app/Contents/MacOS/VibeHardware") == arm64 ]] || fail "Expected an arm64 Mac executable"

resources="$app/Contents/Resources"
cmp Resources/Welcome.tsx "$resources/Welcome.tsx"
portable="$resources/MotionSwift_MotionPortable.bundle/Contents/Resources/JavaScript"
runtime="$resources/MotionSwift_MotionRuntime.bundle/Contents/Resources/JavaScript"
for file in "$portable"/{portable.js,vendor.js,vendor.json,map-stack.js} "$runtime"/{engine.js,globals.js}; do
  [[ -s "$file" ]] || fail "Missing MotionSwift resource $file"
done

sign() {
  codesign --force --options runtime "${identity[@]}" "$@"
}
frameworks="$app/Contents/Frameworks"
sparkle="$frameworks/Sparkle.framework"
for helper in "$sparkle"/Versions/Current/{XPCServices/*.xpc,Updater.app,Autoupdate}; do
  sign "$helper"
done
sign "$sparkle"
sign "$frameworks/WebRTC.framework"

# Apple's notary service also inspects the Mach-O files inside MotionSwift's npm packages.
tools="$resources/MotionSwift_MotionCompiler.bundle/Contents/Resources/Resources/Toolchains"
for archive in "$tools"/{esbuild,typescript-typescript}-darwin-{arm64,x64}-*.tgz; do
  [[ -s "$archive" ]] || fail "Missing MotionSwift toolchain $archive"
  unpacked=$(mktemp -d "$work/toolchain.XXXXXX")
  tar -xzf "$archive" -C "$unpacked"
  case "${archive##*/}" in
    esbuild-*) binary="$unpacked/package/bin/esbuild" ;;
    typescript-*) binary="$unpacked/package/lib/tsc" ;;
  esac
  sign "$binary"
  codesign --verify --strict "$binary"
  COPYFILE_DISABLE=1 tar -czf "$unpacked/signed.tgz" -C "$unpacked" package
  mv "$unpacked/signed.tgz" "$archive"
done

sign --entitlements "$entitlements" "$app"
codesign --verify --deep --strict "$app"
codesign -d --entitlements "$work/resealed.plist" --xml "$app"
[[ $(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.device.audio-input' "$work/resealed.plist") == true ]] \
  || fail "Missing audio input entitlement"
if [[ $# == 2 ]]; then
  echo "Verified metadata, resources and ad-hoc signing in $app"
  exit 0
fi
diff -u "$entitlements" "$work/resealed.plist"
codesign -dv --verbose=4 "$app" 2>&1 | grep '^Authority=Developer ID Application:'

notarize() {
  local result="$1.notary.json" id status=0
  local auth=(--keychain-profile "$NOTARY_PROFILE")
  if [[ -n ${SIGNING_KEYCHAIN:-} ]]; then
    auth+=(--keychain "$SIGNING_KEYCHAIN")
  fi
  xcrun notarytool submit "$1" "${auth[@]}" --wait --output-format json > "$result" || status=$?
  cat "$result"
  if [[ $status != 0 || $(plutil -extract status raw "$result") != Accepted ]]; then
    if id=$(plutil -extract id raw "$result"); then
      xcrun notarytool log "$id" "${auth[@]}"
    fi
    fail "Notarization failed for $1"
  fi
  xcrun stapler staple "$2"
  xcrun stapler validate "$2"
}
ditto -c -k --keepParent "$app" "$work/application.zip"
notarize "$work/application.zip" "$app"
spctl -a -t execute -v "$app"

ln -s /Applications "$work/stage/Applications"
dmg="$work/VibeHardware.dmg"
hdiutil create -srcfolder "$work/stage" -volname VibeHardware -format UDZO "$dmg"
codesign -s "$DEVELOPER_ID" --timestamp "$dmg"
notarize "$dmg" "$dmg"
hdiutil verify "$dmg"
spctl -a -t open --context context:primary-signature -v "$dmg"
mv "$dmg" dist/VibeHardware.dmg
