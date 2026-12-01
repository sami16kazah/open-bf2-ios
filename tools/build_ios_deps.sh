#!/usr/bin/env bash
# Cross-compiles the iOS (arm64, iOS 18.0) native dependencies required by OpenBF2:
#   1. Patched vkd3d-shader 2.1 (HLSL/FX -> DXBC/SM3 static libraries)
#   2. Patched MojoShader (DXBC -> Metal Shading Language static library)
#   3. OpenAL Soft 1.25.2 (CoreAudio/AudioUnit dynamic library -> OpenALSoft.framework)
#
# Run on macOS with Xcode 16+ (iOS 18 SDK) and Homebrew tools installed:
#   brew install flex bison mingw-w64 autoconf automake libtool pkgconf cpanminus \
#                vulkan-headers spirv-headers cmake ninja
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE="$ROOT/engine"
DEPS_OUT="${IOS_DEPS_OUT:-$ROOT/out/ios-deps}"
THIRD_PARTY="$ROOT/out/third_party"
IOS_MIN="${IOS_DEPLOYMENT_TARGET:-18.0}"

IOS_SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
IOS_CC="$(xcrun --sdk iphoneos --find clang)"
IOS_CXX="$(xcrun --sdk iphoneos --find clang++)"
IOS_AR="$(xcrun --sdk iphoneos --find ar)"
IOS_RANLIB="$(xcrun --sdk iphoneos --find ranlib)"
NCPU="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

# Prefer Homebrew flex/bison/widl/headers when present on Apple Silicon or Intel macOS.
BREW_PREFIX="$(brew --prefix 2>/dev/null || echo /opt/homebrew)"
export PATH="$BREW_PREFIX/opt/flex/bin:$BREW_PREFIX/opt/bison/bin:$PATH"
if [ -z "${WIDL:-}" ]; then
    for candidate in \
        "$BREW_PREFIX/opt/mingw-w64/toolchain-x86_64/bin/x86_64-w64-mingw32-widl" \
        "$BREW_PREFIX/bin/x86_64-w64-mingw32-widl"; do
        if [ -x "$candidate" ]; then
            export WIDL="$candidate"
            break
        fi
    done
fi

VULKAN_INC="$(brew --prefix vulkan-headers 2>/dev/null || echo "$BREW_PREFIX")/include"
SPIRV_INC="$(brew --prefix spirv-headers 2>/dev/null || echo "$BREW_PREFIX")/include"

mkdir -p "$THIRD_PARTY" "$DEPS_OUT/logs"

echo "==> [1/4] Fetching pinned third-party sources"
if [ ! -f "$THIRD_PARTY/vkd3d/configure" ]; then
    rm -rf "$THIRD_PARTY/vkd3d"
    git clone --depth 1 --branch vkd3d-2.1 https://gitlab.winehq.org/wine/vkd3d.git "$THIRD_PARTY/vkd3d"
    test "$(git -C "$THIRD_PARTY/vkd3d" rev-parse HEAD)" = fb7f9ff3c1f8d972ee6f1b8c6a92caf6c8ba1e10
    (cd "$THIRD_PARTY/vkd3d" && ./autogen.sh)
fi

if [ ! -f "$THIRD_PARTY/mojoshader/mojoshader.h" ]; then
    rm -rf "$THIRD_PARTY/mojoshader"
    git clone https://github.com/icculus/mojoshader.git "$THIRD_PARTY/mojoshader"
    git -C "$THIRD_PARTY/mojoshader" checkout --detach ad5dff84830c2863c841f4b1f4e3df78c705b383
fi

OPENAL_VER="1.25.2"
OPENAL_TARBALL="openal-soft-${OPENAL_VER}.tar.bz2"
OPENAL_URL="https://openal-soft.org/openal-releases/${OPENAL_TARBALL}"
OPENAL_SHA="1dbaac44e7579d5bc8847ca8db4b2e8b9fd3961041f35ee20def4958301e1089"
if [ ! -f "$THIRD_PARTY/openal-soft/CMakeLists.txt" ]; then
    curl -fsSL "$OPENAL_URL" -o "$THIRD_PARTY/$OPENAL_TARBALL"
    echo "$OPENAL_SHA  $THIRD_PARTY/$OPENAL_TARBALL" | shasum -a 256 -c -
    rm -rf "$THIRD_PARTY/openal-soft" "$THIRD_PARTY/openal-soft-${OPENAL_VER}"
    tar -xjf "$THIRD_PARTY/$OPENAL_TARBALL" -C "$THIRD_PARTY"
    mv "$THIRD_PARTY/openal-soft-${OPENAL_VER}" "$THIRD_PARTY/openal-soft"
fi

echo "==> [2/4] Cross-compiling patched vkd3d-shader 2.1 for iOS arm64"
VKD_SRC="$DEPS_OUT/vkd3d-src"
VKD_BLD="$DEPS_OUT/vkd3d"
mkdir -p "$VKD_SRC" "$VKD_BLD"

VKD_STAMP="$((git -C "$THIRD_PARTY/vkd3d" rev-parse HEAD; cat "$ENGINE"/tools/macos/vkd3d-patches/*.patch) | shasum -a 256 | cut -c1-16)"
if [ "$(cat "$VKD_SRC/.bf2-stamp" 2>/dev/null || true)" != "$VKD_STAMP" ]; then
    rsync -a --delete --exclude .git "$THIRD_PARTY/vkd3d/" "$VKD_SRC/"
    for p in "$ENGINE"/tools/macos/vkd3d-patches/*.patch; do
        [ -f "$p" ] || continue
        (cd "$VKD_SRC" && patch -p1 -F0 --no-backup-if-mismatch -s < "$p")
    done
    echo "$VKD_STAMP" > "$VKD_SRC/.bf2-stamp"
fi
(cd "$ENGINE/tools/macos/vkd3d-patches" && ls *.patch 2>/dev/null) > "$VKD_SRC/.bf2-patches"

VKD_CFLAGS="-O2 -arch arm64 -isysroot $IOS_SDK -miphoneos-version-min=$IOS_MIN -DVKD3D_NO_TRACE_MESSAGES -DVKD3D_NO_DEBUG_MESSAGES"
VKD_LDFLAGS="-arch arm64 -isysroot $IOS_SDK -miphoneos-version-min=$IOS_MIN"
VKD_CPPFLAGS="-I$VULKAN_INC -I$SPIRV_INC"

if [ ! -f "$VKD_BLD/.libs/libvkd3d-shader.a" ] || [ "$(cat "$VKD_BLD/.bf2-cflags" 2>/dev/null || true)" != "$VKD_CFLAGS" ]; then
    rm -f "$VKD_BLD/Makefile"
    BUILD_TRIPLET="$(sh "$VKD_SRC/bin/config.guess")"
    (
        cd "$VKD_BLD"
        CC="$IOS_CC" \
        CXX="$IOS_CXX" \
        OBJC="$IOS_CC" \
        AR="$IOS_AR" \
        RANLIB="$IOS_RANLIB" \
        CFLAGS="$VKD_CFLAGS" \
        CPPFLAGS="$VKD_CPPFLAGS" \
        LDFLAGS="$VKD_LDFLAGS" \
        SONAME_LIBVULKAN=libvulkan.dylib \
        "$VKD_SRC/configure" \
            --build="$BUILD_TRIPLET" \
            --host=aarch64-apple-darwin \
            --disable-tests \
            --disable-demos \
            --disable-shared \
            --without-ncurses \
            --without-opengl \
            --without-xcb \
            --without-spirv-tools
    ) > "$DEPS_OUT/logs/vkd3d-configure.log" 2>&1 || { tail -n 80 "$DEPS_OUT/logs/vkd3d-configure.log" >&2; exit 1; }
    echo "$VKD_CFLAGS" > "$VKD_BLD/.bf2-cflags"
    (cd "$VKD_BLD" && make -f Makefile -f "$ENGINE/tools/macos/nativefx/headers.mk" nativefx-headers) > "$DEPS_OUT/logs/vkd3d-headers.log" 2>&1 \
        || { tail -n 80 "$DEPS_OUT/logs/vkd3d-headers.log" >&2; exit 1; }
    (cd "$VKD_BLD" && make -j"$NCPU" libvkd3d-shader.la) > "$DEPS_OUT/logs/vkd3d-build.log" 2>&1 \
        || { tail -n 80 "$DEPS_OUT/logs/vkd3d-build.log" >&2; exit 1; }
fi
test -f "$VKD_BLD/.libs/libvkd3d-shader.a"
test -f "$VKD_BLD/.libs/libvkd3d-common.a"

echo "==> [3/4] Cross-compiling patched MojoShader (Metal profile) for iOS arm64"
MOJO_SRC="$DEPS_OUT/mojo-src"
MOJO_BLD="$DEPS_OUT/mojo"
mkdir -p "$MOJO_SRC" "$MOJO_BLD"
if [ ! -f "$MOJO_SRC/mojoshader.h" ]; then
    rsync -a --exclude .git "$THIRD_PARTY/mojoshader/" "$MOJO_SRC/"
fi
python3 "$ENGINE/tools/macos/nativefx/patch-mojo.py" "$MOJO_SRC" "$DEPS_OUT/mojo-patches.json"
if [ ! -f "$MOJO_BLD/libmojoshader.a" ]; then
    cmake -S "$MOJO_SRC" -B "$MOJO_BLD" -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$ROOT/tools/ios.toolchain.cmake" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN" \
        -DCMAKE_BUILD_TYPE=Release \
        -DPROFILE_METAL=ON \
        -DPROFILE_BYTECODE=ON \
        -DEFFECT_SUPPORT=ON \
        -DFLIP_VIEWPORT=OFF \
        -DDEPTH_CLIPPING=OFF \
        -DXNA4_VERTEXTEXTURE=OFF \
        -DGIT=GIT-NOTFOUND > "$DEPS_OUT/logs/mojo-configure.log" 2>&1 \
        || { tail -n 80 "$DEPS_OUT/logs/mojo-configure.log" >&2; exit 1; }
    cmake --build "$MOJO_BLD" --target mojoshader -j"$NCPU" > "$DEPS_OUT/logs/mojo-build.log" 2>&1 \
        || { tail -n 80 "$DEPS_OUT/logs/mojo-build.log" >&2; exit 1; }
fi
test -f "$MOJO_BLD/libmojoshader.a"

echo "==> [4/4] Cross-compiling OpenAL Soft ${OPENAL_VER} (CoreAudio) for iOS arm64"
OAL_BLD="$DEPS_OUT/openal-build"
if [ ! -f "$DEPS_OUT/libopenal.dylib" ]; then
    rm -rf "$OAL_BLD"
    # Apple's iOS SDK provides lock-free atomics via compiler builtins and has no libatomic;
    # with CMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY, CMake's libatomic probe can false-positive.
    python3 - "$THIRD_PARTY/openal-soft/CMakeLists.txt" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
txt = p.read_text()
txt = re.sub(r'check_library_exists\s*\(\s*atomic\b[^)]*\)', 'set(HAVE_LIBATOMIC FALSE)', txt, flags=re.I)
txt = re.sub(r'(?m)^([ \t]*)list\s*\(\s*APPEND\s+EXTRA_LIBS\s+atomic\s*\)', r'\1# iOS has no libatomic', txt)
txt = re.sub(r'(?m)^([ \t]*)set\s*\(\s*EXTRA_LIBS\s+atomic\s+\$\{EXTRA_LIBS\}\s*\)', r'\1# iOS has no libatomic', txt)
txt = re.sub(r'\b-latomic\b', '', txt)
p.write_text(txt)
PY
    cmake -S "$THIRD_PARTY/openal-soft" -B "$OAL_BLD" -G Ninja \
        -DCMAKE_TOOLCHAIN_FILE="$ROOT/tools/ios.toolchain.cmake" \
        -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN" \
        -DCMAKE_BUILD_TYPE=Release \
        -DHAVE_LIBATOMIC=0 \
        -DBUILD_SHARED_LIBS=ON \
        -DALSOFT_BACKEND_COREAUDIO=ON \
        -DALSOFT_REQUIRE_COREAUDIO=ON \
        -DALSOFT_UTILS=OFF \
        -DALSOFT_EXAMPLES=OFF \
        -DALSOFT_NO_CONFIG_UTIL=ON \
        -DALSOFT_INSTALL=OFF \
        -DALSOFT_EMBED_HRTF_DATA=ON \
        -DALSOFT_ENABLE_SSE2_CODEGEN=OFF > "$DEPS_OUT/logs/openal-configure.log" 2>&1 \
        || { tail -n 80 "$DEPS_OUT/logs/openal-configure.log" >&2; exit 1; }
    cmake --build "$OAL_BLD" --target OpenAL -j"$NCPU" > "$DEPS_OUT/logs/openal-build.log" 2>&1 \
        || { tail -n 80 "$DEPS_OUT/logs/openal-build.log" >&2; exit 1; }
    OAL_DYLIB="$(find "$OAL_BLD" -maxdepth 2 -name 'libopenal*.dylib' -type f | head -n 1)"
    test -n "$OAL_DYLIB"
    cp "$OAL_DYLIB" "$DEPS_OUT/libopenal.dylib"
fi

echo "==> iOS dependencies ready in $DEPS_OUT"
lipo -info "$VKD_BLD/.libs/libvkd3d-shader.a" "$VKD_BLD/.libs/libvkd3d-common.a" "$MOJO_BLD/libmojoshader.a" "$DEPS_OUT/libopenal.dylib"
