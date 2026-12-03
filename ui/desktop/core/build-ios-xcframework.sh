#!/usr/bin/env bash
# Build the inbox2-core xcframework (the iOS app links this) + the Swift bindings.
#
# Prerequisite — a rustup toolchain with the iOS targets (the host's Homebrew rust
# only has the macOS target, so this can't run against it):
#   rustup target add aarch64-apple-ios aarch64-apple-ios-sim
#
# Then: ./build-ios-xcframework.sh   (run from core/)
set -euo pipefail
cd "$(dirname "$0")" # core/

# Prefer the rustup toolchain (which carries the iOS targets) over a system/Homebrew
# rust that only has the host target.
[ -x "$HOME/.cargo/bin/rustup" ] && export PATH="$HOME/.cargo/bin:$PATH"

FEAT="--features mobile-ffi"
WS_TARGET="../target" # workspace target dir (ui/desktop/target)
HDR="$WS_TARGET/uniffi-headers"

echo "▸ building static libs for device + simulator"
cargo build --release $FEAT --target aarch64-apple-ios
cargo build --release $FEAT --target aarch64-apple-ios-sim

# Apple Vision Pro: visionOS is a tier-3 Rust target (no prebuilt std), so it builds
# std from source on nightly. INBOX2_NO_VISIONOS=1 skips it (an iOS-only build).
VISION=()
if [ -z "${INBOX2_NO_VISIONOS:-}" ]; then
  echo "▸ building static libs for Apple Vision Pro (nightly, build-std)"
  rustup toolchain install nightly --profile minimal --component rust-src >/dev/null
  for t in aarch64-apple-visionos aarch64-apple-visionos-sim; do
    cargo +nightly build -Zbuild-std=std,panic_abort --release $FEAT --target "$t"
  done
  VISION=(-library "$WS_TARGET/aarch64-apple-visionos/release/libinbox2_core.a" -headers "$HDR"
          -library "$WS_TARGET/aarch64-apple-visionos-sim/release/libinbox2_core.a" -headers "$HDR")
fi

echo "▸ generating Swift bindings"
cargo build $FEAT # host lib for the bindgen --library input
mkdir -p "$WS_TARGET/uniffi-swift"
cargo run $FEAT --bin uniffi-bindgen -- generate \
  --library "$WS_TARGET/debug/libinbox2_core.dylib" \
  --language swift --out-dir "$WS_TARGET/uniffi-swift"

echo "▸ assembling the xcframework"
rm -rf "$HDR" && mkdir -p "$HDR"
cp "$WS_TARGET/uniffi-swift/inbox2_coreFFI.h" "$HDR/"
# xcframework expects the modulemap named module.modulemap
cp "$WS_TARGET/uniffi-swift/inbox2_coreFFI.modulemap" "$HDR/module.modulemap"

OUT="$WS_TARGET/InboxCore.xcframework"
rm -rf "$OUT"
xcodebuild -create-xcframework \
  -library "$WS_TARGET/aarch64-apple-ios/release/libinbox2_core.a" -headers "$HDR" \
  -library "$WS_TARGET/aarch64-apple-ios-sim/release/libinbox2_core.a" -headers "$HDR" \
  "${VISION[@]}" \
  -output "$OUT"

echo "✓ $OUT"
echo "✓ Swift: $WS_TARGET/uniffi-swift/inbox2_core.swift  (add it + the xcframework to the Xcode app)"
echo
echo "In the Xcode app target, link: Security, CoreFoundation, SystemConfiguration,"
echo "and libc++ (the static lib's native-tls / system deps). Verified: the binding"
echo "compiles + links against the simulator slice with exactly those frameworks."
