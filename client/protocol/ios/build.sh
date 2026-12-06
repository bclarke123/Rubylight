#!/usr/bin/env bash
# Build Nightjar for iPadOS and install it on a connected iPad.
#   NIGHTJAR_IOS_TEAM=<team id> NIGHTJAR_IOS_BUNDLE_ID=<your bundle id> ios/build.sh [--install]
# Run from client/protocol. The team and bundle ID are your own Apple developer account's; they are
# written to ios/Local.xcconfig (git ignores it). PROFILE picks the Cargo profile (default
# android-dev: optimized without release's thin-LTO link time). NIGHTJAR_IOS_DEVICE (a UDID from
# `xcrun devicectl list devices`) picks one iPad when several are connected; without it the first
# paired iPad is used. Xcode readies only that device, so another locked one does not stop the build.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
here=$PWD/ios
profile=${PROFILE:-android-dev}
local_config=$here/Local.xcconfig
if [[ -n "${NIGHTJAR_IOS_TEAM:-}" && -n "${NIGHTJAR_IOS_BUNDLE_ID:-}" ]]; then
  printf 'DEVELOPMENT_TEAM = %s\nPRODUCT_BUNDLE_IDENTIFIER = %s\n' "$NIGHTJAR_IOS_TEAM" "$NIGHTJAR_IOS_BUNDLE_ID" > "$local_config"
fi
[[ -f "$local_config" ]] || { echo "Set NIGHTJAR_IOS_TEAM and NIGHTJAR_IOS_BUNDLE_ID once to write $local_config" >&2; exit 64; }

export RUSTUP_TOOLCHAIN=${RUSTUP_TOOLCHAIN:-stable} IPHONEOS_DEPLOYMENT_TARGET=17.0
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
prefix=$(desktop-media/ios-deps.sh "$PWD/target/ios-native" | tail -1)
export NIGHTJAR_FFMPEG_DIR=$prefix PKG_CONFIG_PATH=$prefix/lib/pkgconfig PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig PKG_CONFIG_ALLOW_CROSS=1
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_apple_ios="-isysroot $sdk"
cargo build --locked --target aarch64-apple-ios --profile "$profile" -p nightjar-desktop
export NIGHTJAR_RUST_BINARY=$PWD/target/aarch64-apple-ios/$( [[ $profile == dev ]] && echo debug || echo "$profile" )/nightjar

device=${NIGHTJAR_IOS_DEVICE:-$(xcrun devicectl list devices 2>/dev/null | awk '/available \(paired\)/ && /iPad/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i; exit}')}
destination=${device:+id=$device}

(cd "$here" && xcodegen generate --quiet)
xcodebuild -project "$here/Nightjar.xcodeproj" -scheme Nightjar -configuration Debug \
  -destination "${destination:-generic/platform=iOS}" -derivedDataPath "$here/build" -allowProvisioningUpdates -quiet build
app=$here/build/Build/Products/Debug-iphoneos/Nightjar.app
echo "$app"
if [[ "${1:-}" == --install ]]; then
  [[ -n "$device" ]] || { echo "No paired iPad is connected" >&2; exit 1; }
  xcrun devicectl device install app --device "$device" "$app"
fi
