#!/bin/bash
# Builds the two uploads for an AWS Device Farm XCUITest run on real iPhones:
#   build/devicefarm/holo.ipa              app      (Payload/Runner.app)
#   build/devicefarm/holo_uitests.ipa      runner   (Payload/RunnerUITests-Runner.app)
#
# Unsigned by default (CODE_SIGNING_ALLOWED=NO): Device Farm re-signs both with
# its own wildcard profile. Signed fallback: TEAM=<Apple team id> ./build_ipas.sh
# (automatic development signing; the team needs one registered device).
#
# Release configuration: a Flutter debug build can't start on an iPhone
# without a debugger attached.
#
# The runner gets UIFileSharingEnabled + LSSupportsOpeningDocumentsInPlace here
# only (not in the project), so the clip the test copies into the runner's
# Documents shows in holo's Import picker (On My iPhone › RunnerUITests-Runner).
# Nothing in holo's own app or Info.plist changes.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
out="$repo/build/devicefarm"
dd="$repo/build/ios_df"
config=Release

[ -f "$repo/ios/RunnerUITests/Resources/holo_df_clip.wav" ] || "$here/make_clip.sh"

cd "$repo"
# Flutter resolves Swift packages into build/ios/SourcePackages. LiteRT-LM is
# a very large git clone that can time out, so seed that folder from the
# simulator build's copy when there is one (APFS clone, no extra space).
spm="$repo/build/ios/SourcePackages"
if [ ! -d "$spm/checkouts" ] && [ -d "$repo/build/ios_dd/SourcePackages/checkouts" ]; then
  mkdir -p "$repo/build/ios"
  cp -cR "$repo/build/ios_dd/SourcePackages" "$spm"
fi
# Flutter side first (Release Flutter framework for iphoneos, Dart AOT,
# Generated.xcconfig); no signing.
flutter build ios --release --no-codesign --no-pub
spm_args=(-clonedSourcePackagesDirPath "$spm")

sign=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="")
if [ -n "${TEAM:-}" ]; then
  sign=(-allowProvisioningUpdates DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic)
fi

cd "$repo/ios"
LANG=en_US.UTF-8 xcodebuild build-for-testing \
  -workspace Runner.xcworkspace -scheme HoloUITests -configuration "$config" \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath "$dd" "${spm_args[@]}" "${sign[@]}"

products="$dd/Build/Products/$config-iphoneos"
rm -rf "$out" && mkdir -p "$out"

package() { # <app path> <ipa name>
  local stage
  stage="$(mktemp -d)"
  mkdir "$stage/Payload"
  cp -R "$1" "$stage/Payload/"
  (cd "$stage" && zip -qry "$out/$2" Payload)
  rm -rf "$stage"
}

runner="$products/RunnerUITests-Runner.app"
/usr/libexec/PlistBuddy -c "Add :UIFileSharingEnabled bool true" "$runner/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :LSSupportsOpeningDocumentsInPlace bool true" "$runner/Info.plist" 2>/dev/null || true
if [ -n "${TEAM:-}" ]; then
  # The plist edit broke the runner's seal: sign it again with the same identity.
  identity="$(codesign -dvv "$runner" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
  codesign -f -s "$identity" --preserve-metadata=identifier,entitlements "$runner"
fi

package "$products/Runner.app" holo.ipa
package "$runner" holo_uitests.ipa
ls -l "$out"
for f in "$out"/*.ipa; do unzip -l "$f" | awk 'NR==4 || /Info.plist$/ && $4 ~ /^Payload\/[^\/]+\/Info.plist$/'; done
