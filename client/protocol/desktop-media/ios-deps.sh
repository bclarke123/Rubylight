#!/usr/bin/env bash
# Build SDL3, Opus, dav1d and FFmpeg as static libraries for iPadOS (arm64 devices). The last
# stdout line is their prefix, with pkg-config files, as macos-deps.sh gives the Mac's dylibs.
set -euo pipefail
cache=${1:?usage: ios-deps.sh <absolute build cache>}
export IPHONEOS_DEPLOYMENT_TARGET=${IPHONEOS_DEPLOYMENT_TARGET:-17.0}
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
# The Mac's FFmpeg and SDL patches apply here too: VideoToolbox into Metal-compatible buffers,
# and SDL's Metal renderer exposing its command queue. iOS also reports the screen's EDR ceiling
# as its HDR headroom, not the near-1.0 headroom granted at launch, and a mouse's buttons follow
# UIKit's button mask while the pointer moves, so two buttons can be held at once.
ffmpeg_patches=("$here"/ffmpeg-patches/macos/*.patch)
sdl_patches=("$here"/../vendor/sdl3-src/patches/metal-command-queue.patch "$here"/../vendor/sdl3-src/patches/ios-edr-headroom.patch
  "$here"/../vendor/sdl3-src/patches/ios-pointer-buttons.patch)
stamp=$(cat "$0" "${ffmpeg_patches[@]}" "${sdl_patches[@]}" | shasum -a 256 | cut -c1-12)
work="$cache/ios-arm64-$IPHONEOS_DEPLOYMENT_TARGET-$stamp"
prefix="$work/prefix"
if [[ -f "$prefix/.complete" ]]; then
  echo "$prefix"
  exit 0
fi
jobs=${JOBS:-$(getconf _NPROCESSORS_ONLN)}
for tool in cmake meson ninja pkg-config; do
  command -v "$tool" >/dev/null || { echo "$tool is required to build the iPadOS app" >&2; exit 1; }
done
mkdir -p "$cache/downloads" "$work" "$prefix"
fetch() {
  local name=$1 url=$2 sha=$3 file
  file="$cache/downloads/${url##*/}"
  if ! echo "$sha  $file" | shasum -a 256 --check --status 2>/dev/null; then
    curl -fLsS --retry 4 --retry-all-errors --retry-delay 3 "$url" -o "$file.part.$$"
    echo "$sha  $file.part.$$" | shasum -a 256 --check --status
    mv "$file.part.$$" "$file"
  fi
  # A folder already extracted (and patched) by an interrupted run is kept as it is.
  [[ -d "$work/$name" ]] && return 1
  mkdir -p "$work/$name"
  tar -xf "$file" -C "$work/$name" --strip-components=1
}
if fetch SDL https://github.com/libsdl-org/SDL/releases/download/release-3.4.20/SDL3-3.4.20.tar.gz f3bb06f55bed9557227a700af2ea62e49497ebdf58037732a731a5fb3ef8581f; then
  for change in "${sdl_patches[@]}"; do patch -d "$work/SDL" -p1 -f <"$change" >&2; done
fi
if fetch ffmpeg https://ffmpeg.org/releases/ffmpeg-9.0.2.tar.xz 8c3850283eb25fa026482078a04051e0be17347b09ef81a0849bec15a96e002e; then
  for change in "${ffmpeg_patches[@]}"; do patch -d "$work/ffmpeg" -p1 -f <"$change" >&2; done
fi
fetch opus https://ftp.osuosl.org/pub/xiph/releases/opus/opus-1.6.1.tar.gz 6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1 || true
fetch dav1d https://code.videolan.org/videolan/dav1d/-/archive/1.5.4/dav1d-1.5.4.tar.bz2 2abfb0c89212e6e4733a54e0ae509ec00a5b845a6360946f918806e14aedb011 || true

cmake_library() {
  local name=$1
  shift
  cmake -S "$work/$name" -B "$work/build-$name" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$IPHONEOS_DEPLOYMENT_TARGET" \
    -DCMAKE_INSTALL_PREFIX="$prefix" -DCMAKE_INSTALL_LIBDIR=lib "$@"
  cmake --build "$work/build-$name" --parallel "$jobs"
  cmake --install "$work/build-$name"
}
cmake_library SDL -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF
cmake_library opus -DBUILD_SHARED_LIBS=OFF -DOPUS_BUILD_PROGRAMS=OFF -DOPUS_BUILD_TESTING=OFF

cflags="-arch arm64 -isysroot $sdk -miphoneos-version-min=$IPHONEOS_DEPLOYMENT_TARGET"
cat > "$work/ios.ini" <<EOF
[binaries]
c = ['clang', '-arch', 'arm64', '-isysroot', '$sdk', '-miphoneos-version-min=$IPHONEOS_DEPLOYMENT_TARGET']
ar = 'ar'
strip = 'strip'
[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
[properties]
needs_exe_wrapper = true
EOF
[[ -d "$work/dav1d-build" ]] || meson setup "$work/dav1d-build" "$work/dav1d" --prefix "$prefix" --libdir lib --buildtype release \
  --default-library static -Denable_tools=false -Denable_tests=false --cross-file "$work/ios.ini"
meson install -C "$work/dav1d-build"

export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
unset PKG_CONFIG_PATH
mkdir -p "$work/ffmpeg-build"
(
  cd "$work/ffmpeg-build"
  export prefix
  "$work/ffmpeg/configure" --enable-static --disable-shared --disable-everything \
    --disable-autodetect --disable-programs --disable-doc --disable-avdevice --disable-avfilter \
    --disable-avformat --disable-swscale --disable-swresample --disable-network --enable-pic \
    --enable-avcodec --enable-avutil --enable-videotoolbox --enable-libdav1d \
    --enable-decoder=h264,hevc,av1,libdav1d --enable-parser=h264,hevc,av1 \
    --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox,av1_videotoolbox \
    --enable-cross-compile --target-os=darwin --arch=aarch64 --cc=clang --sysroot="$sdk" \
    --extra-cflags="$cflags" --extra-ldflags="$cflags"
  make -j"$jobs"
  make install
)
touch "$prefix/.complete"
echo "$prefix"
