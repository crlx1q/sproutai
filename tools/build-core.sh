#!/usr/bin/env bash
# Run from any directory. No private credentials or network configuration required.
set -euo pipefail
cd "$(dirname "$0")/../rust-core"
target="${1:-all}"
case "$target" in host|wasm|android|all) ;; *) echo "Usage: $0 [host|wasm|android|all]" >&2; exit 2;; esac
if [[ $target == all || $target == host ]]; then
  cargo build --locked
fi
if [[ $target == all || $target == wasm ]]; then
  cargo build --locked --release --target wasm32-unknown-unknown
  mkdir -p ../server/native
  cp target/wasm32-unknown-unknown/release/sprout_core.wasm ../server/native/
fi
if [[ $target == all || $target == android ]]; then
  # Rust links with the NDK (not a host libc). Respect a caller-supplied linker.
  if [[ -z "${CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER:-}" ]]; then
    ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-${ANDROID_HOME:-}/ndk/28.2.13676358}}"
    case "$(uname -s)" in Linux) host=linux-x86_64;; Darwin) host=darwin-x86_64;; *) echo 'Use Linux/macOS or set a compatible linker.' >&2; exit 2;; esac
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$ndk/toolchains/llvm/prebuilt/$host/bin/aarch64-linux-android24-clang"
  fi
  export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="${CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS:-} -C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-soname,libsprout_core.so"
  cargo build --locked --release --target aarch64-linux-android
  destination=../app/android/app/src/main/jniLibs/arm64-v8a
  mkdir -p "$destination"
  cp target/aarch64-linux-android/release/libsprout_core.so "$destination/"
fi
