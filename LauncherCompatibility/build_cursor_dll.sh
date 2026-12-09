#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    printf '%s\n' 'Usage: sh LauncherCompatibility/build_cursor_dll.sh /path/to/wine-10.0.tar.gz' >&2
    exit 2
fi

# Requires Bison 3+, Flex, Xcode command-line tools, and LLVM-MinGW on PATH.
archive="$1"
source_dir=$(cd "$(dirname "$0")" && pwd)
output="$source_dir/../LauncherCompatibilityAssets/GameCursor"
expected=b3edf134a5698d55bd210f11c3ae833c943abcece75810f6aa8cbd7a9f293ff7
actual=$(/usr/bin/shasum -a 256 < "$archive")
if [ "${actual%% *}" != "$expected" ]; then
    printf '%s\n' 'Use the Wine 10.0 source archive linked in GameCursor/NOTICE.txt.' >&2
    exit 1
fi

stage=$(mktemp -d "${TMPDIR:-/tmp}/mnm-cursor-build.XXXXXX")
trap 'rm -rf "$stage"' EXIT
tar -xzf "$archive" -C "$stage"
wine_source="$stage/wine-wine-10.0"
(cd "$wine_source" && git apply "$source_dir/wine-cursor-color-resize.patch")
mkdir "$stage/build"
(
    cd "$stage/build"
    CC=/usr/bin/clang "$wine_source/configure" --enable-archs=x86_64 --without-x \
        --without-freetype --without-gstreamer --without-gnutls --without-unwind \
        --without-vulkan --without-gettext --disable-tests
    make -j "$(sysctl -n hw.logicalcpu)" dlls/user32/x86_64-windows/user32.dll
    llvm-strip --strip-debug dlls/user32/x86_64-windows/user32.dll
    mkdir -p "$output/x86_64-windows"
    cp dlls/user32/x86_64-windows/user32.dll "$output/x86_64-windows/user32.dll"
)
cp "$wine_source/COPYING.LIB" "$output/COPYING.LIB"
