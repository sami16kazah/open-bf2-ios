#!/usr/bin/env bash
# Applies patches/0001-ios-metal-port.patch, cross-compiles OpenBF2 (bf2_client, bf2_aidll,
# dice_py) for iOS arm64 (iOS 18.0, Metal 3), and packages all 4 dynamic libraries as clean
# iOS .framework bundles in ios/Frameworks/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE="$ROOT/engine"
DEPS_OUT="${IOS_DEPS_OUT:-$ROOT/out/ios-deps}"
BUILD_DIR="${IOS_ENGINE_BUILD:-$ROOT/out/ios-engine-build}"
FRAMEWORKS_DIR="$ROOT/ios/Frameworks"
IOS_MIN="${IOS_DEPLOYMENT_TARGET:-18.0}"
NCPU="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

if [ ! -f "$DEPS_OUT/vkd3d/.libs/libvkd3d-shader.a" ] || [ ! -f "$DEPS_OUT/mojo/libmojoshader.a" ] || [ ! -f "$DEPS_OUT/libopenal.dylib" ]; then
    echo "Missing iOS dependencies in $DEPS_OUT. Run tools/build_ios_deps.sh first." >&2
    exit 1
fi

echo "==> Applying patches/0001-ios-metal-port.patch (idempotent)"
if git -C "$ENGINE" apply --reverse --check "$ROOT/patches/0001-ios-metal-port.patch" >/dev/null 2>&1; then
    echo "    Patch already applied."
else
    git -C "$ENGINE" apply "$ROOT/patches/0001-ios-metal-port.patch"
fi

echo "==> Configuring OpenBF2 for iOS arm64 (iOS $IOS_MIN, Metal 3, UIKitHost)"
cmake -S "$ENGINE" -B "$BUILD_DIR" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$ROOT/tools/ios.toolchain.cmake" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_TESTING=OFF \
    -DBF2_IOS_PORT=ON \
    -DBF2_FRONTIER_DEFAULT_CONTINUE=ON \
    -DBF2_GAME_DIR="$ROOT/out/no-game-content" \
    -DBF2_FX_NATIVE_DEPS="$DEPS_OUT" \
    -DBF2_IOS_COMPAT_DIR="$ROOT/ios/compat" \
    -DBF2_IOS_SOURCES="$ROOT/ios/native/IosBridge.mm" \
    -DBF2_IOS_HOST_SOURCES="$ROOT/ios/native/UIKitHost.mm" \
    -DBF2_IOS_VOICE_SOURCE="$ROOT/ios/native/gvIOSAudio.c"

echo "==> Building dice_py, bf2_aidll, and bf2_client"
cmake --build "$BUILD_DIR" --target dice_py bf2_aidll bf2_client -j"$NCPU"

wrap_framework() {
    local src_dylib="$1"
    local name="$2"
    local bundle_id="$3"
    local fw="$FRAMEWORKS_DIR/${name}.framework"
    rm -rf "$fw"
    mkdir -p "$fw"
    cp "$src_dylib" "$fw/$name"
    chmod 755 "$fw/$name"
    install_name_tool -id "@rpath/${name}.framework/${name}" "$fw/$name"

    cat > "$fw/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${name}</string>
    <key>CFBundleIdentifier</key>
    <string>${bundle_id}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${name}</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>iPhoneOS</string>
    </array>
    <key>MinimumOSVersion</key>
    <string>${IOS_MIN}</string>
</dict>
</plist>
EOF
}

echo "==> Packaging iOS frameworks into $FRAMEWORKS_DIR"
mkdir -p "$FRAMEWORKS_DIR"

CLIENT_DYLIB="$(find "$BUILD_DIR" -name 'libbf2_client*.dylib' -o -name 'bf2_client*.dylib' | head -n 1)"
DICEPY_DYLIB="$(find "$BUILD_DIR" -name 'libdice_py*.dylib' | head -n 1)"
AIDLL_DYLIB="$(find "$BUILD_DIR" -name 'libaidll*.dylib' -o -name 'aidll*.dylib' | head -n 1)"

test -f "$CLIENT_DYLIB" || { echo "bf2_client dylib not found in $BUILD_DIR" >&2; exit 1; }
test -f "$DICEPY_DYLIB" || { echo "dice_py dylib not found in $BUILD_DIR" >&2; exit 1; }
test -f "$AIDLL_DYLIB"  || { echo "aidll dylib not found in $BUILD_DIR" >&2; exit 1; }

wrap_framework "$DICEPY_DYLIB"             "DicePy"        "io.github.sami16kazah.openbf2.DicePy"
wrap_framework "$AIDLL_DYLIB"              "BF2AI"         "io.github.sami16kazah.openbf2.BF2AI"
wrap_framework "$DEPS_OUT/libopenal.dylib" "OpenALSoft"    "io.github.sami16kazah.openbf2.OpenALSoft"
wrap_framework "$CLIENT_DYLIB"             "OpenBF2Engine" "io.github.sami16kazah.openbf2.Engine"

# Rewrite any LC_LOAD_DYLIB reference to libdice_py into @rpath/DicePy.framework/DicePy.
for fw_bin in \
    "$FRAMEWORKS_DIR/OpenBF2Engine.framework/OpenBF2Engine" \
    "$FRAMEWORKS_DIR/BF2AI.framework/BF2AI"; do
    while IFS= read -r dep; do
        case "$dep" in
            *dice_py*)
                install_name_tool -change "$dep" "@rpath/DicePy.framework/DicePy" "$fw_bin"
                ;;
        esac
    done < <(otool -L "$fw_bin" | awk 'NR>1 {print $1}')
done

echo "==> Verifying Mach-O architecture, iOS platform tags, and link paths"
for fw in OpenBF2Engine DicePy BF2AI OpenALSoft; do
    bin="$FRAMEWORKS_DIR/${fw}.framework/${fw}"
    echo "--- $fw ---"
    lipo -info "$bin"
    vtool -show-build "$bin" | grep -E "platform|minos" || true
    otool -L "$bin"
    if otool -L "$bin" | grep -qE "/opt/homebrew|/usr/local"; then
        echo "ERROR: $fw links against a host Homebrew/local library!" >&2
        exit 1
    fi
done

echo "==> Frameworks built and verified successfully."
