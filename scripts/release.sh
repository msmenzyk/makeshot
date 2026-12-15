#!/usr/bin/env bash
# Builds a universal MakeShot.app, signs it with Developer ID, notarizes and staples it,
# then uploads MakeShot.dmg and MakeShot.zip to a GitHub Release tagged with the version from Info.plist.
# Needs: a "Developer ID Application" certificate and `xcrun notarytool store-credentials makeshot`.
set -euo pipefail

PROFILE="${NOTARY_PROFILE:-makeshot}"
IDENTITY="${RELEASE_IDENTITY:-Developer ID Application}"
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
TAG="v$VERSION"
OUT=build/release
APP="$OUT/MakeShot.app"
ZIP="$OUT/MakeShot.zip"
DMG="$OUT/MakeShot.dmg"

if gh release view "$TAG" >/dev/null 2>&1 && [[ "${1:-}" != "--no-upload" ]]; then
  echo "Release $TAG already exists. Bump CFBundleShortVersionString in Resources/Info.plist first." >&2
  exit 1
fi

swift build -c release --arch arm64 --arch x86_64
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Ask SwiftPM where it put the binary: the folder differs between Xcode versions.
BIN=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)
cp "$BIN/MakeShot" "$APP/Contents/MacOS/MakeShot"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"
codesign --force --options runtime --timestamp --entitlements Resources/MakeShot.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
rm "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl --assess --type execute --verbose=2 "$APP"

# The DMG holds the app and an Applications shortcut, so users drag it into /Applications.
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname MakeShot -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"

if [[ "${1:-}" == "--no-upload" ]]; then
  echo "Built $DMG and $ZIP (not uploaded)"
  exit 0
fi
gh release create "$TAG" "$DMG" "$ZIP" --title "MakeShot $VERSION" --generate-notes
echo "Published $TAG: https://github.com/msmenzyk/makeshot/releases/tag/$TAG"

# Point the Homebrew cask in msmenzyk/homebrew-tap at the new DMG.
CASK=Casks/makeshot.rb
SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
FILE_SHA=$(gh api "repos/msmenzyk/homebrew-tap/contents/$CASK" --jq .sha)
gh api "repos/msmenzyk/homebrew-tap/contents/$CASK" --jq .content | base64 --decode \
  | sed -e "s/^  version \".*\"/  version \"$VERSION\"/" -e "s/^  sha256 \".*\"/  sha256 \"$SHA\"/" \
  | base64 | tr -d '\n' > "$OUT/cask.b64"
gh api -X PUT "repos/msmenzyk/homebrew-tap/contents/$CASK" -f message="chore: makeshot $VERSION" \
  -f sha="$FILE_SHA" -F content=@"$OUT/cask.b64" --silent
echo "Updated the Homebrew cask to $VERSION"
