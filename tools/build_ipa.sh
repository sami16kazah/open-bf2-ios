#!/usr/bin/env bash
# Generates ios/OpenBF2.xcodeproj via XcodeGen, builds OpenBF2.app for iPhone (arm64, iOS 18.0),
# and packages an unsigned sideload-ready OpenBF2-iOS.ipa (compatible with AltStore, SideStore,
# Sideloadly, TrollStore, and LiveContainer).
# Pass DEVELOPMENT_TEAM=<TEAM_ID> to produce a signed build instead.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IOS_DIR="$ROOT/ios"
DERIVED="$ROOT/out/xcode-derived"
IPA_OUT="${IPA_OUT:-$ROOT/out/OpenBF2-iOS.ipa}"

for fw in OpenBF2Engine DicePy BF2AI OpenALSoft; do
    if [ ! -f "$IOS_DIR/Frameworks/${fw}.framework/${fw}" ]; then
        echo "Missing $IOS_DIR/Frameworks/${fw}.framework. Run tools/build_ios_engine.sh first." >&2
        exit 1
    fi
done

echo "==> Generating Xcode project via XcodeGen"
(cd "$IOS_DIR" && xcodegen generate)

SIGN_ARGS=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="")
if [ -n "${DEVELOPMENT_TEAM:-}" ]; then
    SIGN_ARGS=(DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic)
fi

echo "==> Building OpenBF2.app (iphoneos, arm64, Release)"
xcodebuild \
    -project "$IOS_DIR/OpenBF2.xcodeproj" \
    -scheme OpenBF2 \
    -sdk iphoneos \
    -configuration Release \
    -destination "generic/platform=iOS" \
    -derivedDataPath "$DERIVED" \
    "${SIGN_ARGS[@]}" \
    build

APP_PATH="$DERIVED/Build/Products/Release-iphoneos/OpenBF2.app"
test -d "$APP_PATH" || { echo "OpenBF2.app not found at $APP_PATH" >&2; exit 1; }

echo "==> Verifying OpenBF2.app binary and embedded frameworks"
lipo -info "$APP_PATH/OpenBF2"
otool -L "$APP_PATH/OpenBF2"
for fw in OpenBF2Engine DicePy BF2AI OpenALSoft; do
    test -f "$APP_PATH/Frameworks/${fw}.framework/${fw}" || { echo "Missing embedded $fw.framework in OpenBF2.app" >&2; exit 1; }
done

echo "==> Packaging $IPA_OUT"
STAGE="$ROOT/out/ipa-stage"
rm -rf "$STAGE" "$IPA_OUT"
mkdir -p "$STAGE/Payload" "$(dirname "$IPA_OUT")"
cp -R "$APP_PATH" "$STAGE/Payload/OpenBF2.app"
(cd "$STAGE" && zip -qr "$IPA_OUT" Payload)
rm -rf "$STAGE"

ls -lh "$IPA_OUT"
echo "==> Done: $IPA_OUT"
