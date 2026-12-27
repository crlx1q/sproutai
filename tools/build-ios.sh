#!/usr/bin/env bash
# For Apple Silicon / Intel macOS with Xcode and Rust installed. No code signing.
set -euo pipefail
cd "$(dirname "$0")/../rust-core"
for triple in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
  cargo rustc --lib --locked --release --target "$triple" --crate-type staticlib
done
out=../app/ios/Rust
mkdir -p "$out"
cp target/aarch64-apple-ios/release/libsprout_core.a "$out/device.a"
xcrun lipo -create target/aarch64-apple-ios-sim/release/libsprout_core.a target/x86_64-apple-ios/release/libsprout_core.a -output "$out/simulator.a"
