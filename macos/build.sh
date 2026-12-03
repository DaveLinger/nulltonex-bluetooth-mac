#!/bin/zsh
# Build build/Y813PrintService.app with swiftc (Command Line Tools are enough).
#   --arch native   build only for this Mac (faster; default is a universal arm64 + x86_64 binary)
#   --zip           also write build/Y813PrintService.zip (release asset)
#   --notarize      sign with Developer ID, notarize with Apple, staple, then zip (implies --zip)
#
# Signing: ad-hoc by default. Set Y813_SIGN_IDENTITY (e.g. "Developer ID Application: Name (TEAMID)")
# to sign with the hardened runtime and a secure timestamp, as notarization requires.
# Notarization credentials, either:
#   Y813_NOTARY_PROFILE=name                      a profile saved with `xcrun notarytool store-credentials`
#   Y813_NOTARY_KEY=path/AuthKey_XXXX.p8 Y813_NOTARY_KEY_ID=XXXX Y813_NOTARY_ISSUER=uuid   (App Store Connect API key)
set -euo pipefail
cd "${0:A:h}"

ARCHS=(arm64 x86_64)
ZIP=0 NOTARIZE=0
for a in "$@"; do
  case "$a" in
    --arch) ;;
    native) ARCHS=($(uname -m)) ;;
    --zip) ZIP=1 ;;
    --notarize) NOTARIZE=1 ZIP=1 ;;
    *) echo "unknown option $a" >&2; exit 2 ;;
  esac
done

IDENTITY=${Y813_SIGN_IDENTITY:--}
if (( NOTARIZE )); then
  [[ $IDENTITY != - ]] || { echo "--notarize needs Y813_SIGN_IDENTITY (a Developer ID Application identity)" >&2; exit 2; }
  if [[ -n ${Y813_NOTARY_PROFILE:-} ]]; then
    NOTARY_AUTH=(--keychain-profile "$Y813_NOTARY_PROFILE")
  elif [[ -n ${Y813_NOTARY_KEY:-} && -n ${Y813_NOTARY_KEY_ID:-} && -n ${Y813_NOTARY_ISSUER:-} ]]; then
    NOTARY_AUTH=(--key "$Y813_NOTARY_KEY" --key-id "$Y813_NOTARY_KEY_ID" --issuer "$Y813_NOTARY_ISSUER")
  else
    echo "--notarize needs Y813_NOTARY_PROFILE, or Y813_NOTARY_KEY + Y813_NOTARY_KEY_ID + Y813_NOTARY_ISSUER" >&2; exit 2
  fi
fi

VERSION=${Y813_VERSION:-$(cat ../VERSION)}
MIN_MACOS=14.0
APP=build/Y813PrintService.app
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj
cp Resources/AppIcon.icns "$APP/Contents/Resources/"   # drawn by Resources/make_icon.swift

SLICES=()
for arch in $ARCHS; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos$MIN_MACOS" \
    -import-objc-header Sources/bridge.h -lz \
    -o "build/obj/Y813PrintService-$arch" Sources/*.swift
  SLICES+=("build/obj/Y813PrintService-$arch")
done
lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/Y813PrintService"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.y813.printservice</string>
  <key>CFBundleName</key><string>Y813PrintService</string>
  <key>CFBundleDisplayName</key><string>Y813 Print Service</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Y813PrintService</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSUIElement</key><true/>
  <key>NSBluetoothAlwaysUsageDescription</key>
  <string>Y813 Print Service sends your print jobs to the Y813 label printer over Bluetooth.</string>
</dict>
</plist>
EOF

if [[ $IDENTITY == - ]]; then
  codesign --force --sign - --identifier local.y813.printservice "$APP"
else
  codesign --force --sign "$IDENTITY" --options runtime --timestamp --identifier local.y813.printservice "$APP"
fi
codesign --verify --strict --verbose=1 "$APP"
rm -rf build/obj
echo "built $APP $VERSION ($(lipo -archs "$APP/Contents/MacOS/Y813PrintService")), signed by: $IDENTITY"

if (( NOTARIZE )); then
  ditto -c -k --keepParent "$APP" build/notarize.zip
  echo "submitting to Apple's notary service (usually a few minutes)"
  xcrun notarytool submit build/notarize.zip "${NOTARY_AUTH[@]}" --wait --timeout 30m --output-format json \
    | tee build/notarize.json
  rm build/notarize.zip
  if ! grep -q '"status" *: *"Accepted"' build/notarize.json; then
    ID=$(sed -n 's/.*"id" *: *"\([^"]*\)".*/\1/p' build/notarize.json | head -1)
    [[ -n $ID ]] && xcrun notarytool log "$ID" "${NOTARY_AUTH[@]}" || true
    echo "notarization failed" >&2; exit 1
  fi
  xcrun stapler staple "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
fi

if (( ZIP )); then
  ditto -c -k --keepParent "$APP" build/Y813PrintService.zip
  echo "wrote build/Y813PrintService.zip"
fi
