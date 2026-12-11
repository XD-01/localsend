#!/usr/bin/env bash
# Build the LocalSend Rust bridge for HarmonyOS and place it in the HAP.
#
# Required:
#   OHOS_NDK_HOME=/path/to/command-line-tools/sdk/default/openharmony/native
# Optional:
#   RUSTUP_TOOLCHAIN=1.92.0 (or a newer toolchain with OHOS targets)
#   OHOS_ABIS=arm64-v8a,x86_64
#   BUILD_MODE=release|debug
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CRATE_DIR="$ROOT_DIR/packages/localsend_isolates/rust"
DEST_ROOT="$ROOT_DIR/app/ohos/entry/libs"
BUILD_MODE="${BUILD_MODE:-release}"
OHOS_ABIS="${OHOS_ABIS:-arm64-v8a}"

if [[ -z "${OHOS_NDK_HOME:-}" ]]; then
  echo "OHOS_NDK_HOME must point to the OpenHarmony native SDK (the directory containing llvm/bin/clang and sysroot)." >&2
  exit 1
fi
if [[ ! -x "$OHOS_NDK_HOME/llvm/bin/clang" ]]; then
  echo "Clang not found at $OHOS_NDK_HOME/llvm/bin/clang" >&2
  exit 1
fi

# The repository pins a version that may not exist in every rustup mirror.
# Callers can select an installed newer toolchain explicitly.
RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-1.92.0}"
export RUSTUP_TOOLCHAIN

for abi in ${OHOS_ABIS//,/ }; do
  case "$abi" in
    arm64-v8a)
      target="aarch64-unknown-linux-ohos"
      clang_target="aarch64-linux-ohos"
      ;;
    x86_64)
      target="x86_64-unknown-linux-ohos"
      clang_target="x86_64-linux-ohos"
      ;;
    armeabi-v7a)
      target="armv7-unknown-linux-ohos"
      clang_target="arm-linux-ohos"
      ;;
    *)
      echo "Unsupported OHOS ABI: $abi (expected arm64-v8a, x86_64 or armeabi-v7a)" >&2
      exit 1
      ;;
  esac

  linker_dir="$ROOT_DIR/.tooling/ohos-linkers"
  mkdir -p "$linker_dir"
  linker="$linker_dir/$target-clang"
  linker_cxx="$linker_dir/$target-clang++"
  cat >"$linker" <<EOF
#!/usr/bin/env bash
exec "$OHOS_NDK_HOME/llvm/bin/clang" --target=$clang_target --sysroot="$OHOS_NDK_HOME/sysroot" -D__MUSL__ "\$@"
EOF
  cat >"$linker_cxx" <<EOF
#!/usr/bin/env bash
exec "$OHOS_NDK_HOME/llvm/bin/clang++" --target=$clang_target --sysroot="$OHOS_NDK_HOME/sysroot" -D__MUSL__ "\$@"
EOF
  chmod +x "$linker" "$linker_cxx"

  rustup target add "$target"
  export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_LINKER="$linker"
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_OHOS_LINKER="$linker"
  export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_OHOS_LINKER="$linker"
  export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_OHOS_AR="$OHOS_NDK_HOME/llvm/bin/llvm-ar"
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_OHOS_AR="$OHOS_NDK_HOME/llvm/bin/llvm-ar"
  export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_OHOS_AR="$OHOS_NDK_HOME/llvm/bin/llvm-ar"
  export CC_aarch64_unknown_linux_ohos="$linker"
  export CXX_aarch64_unknown_linux_ohos="$linker_cxx"
  export CC_x86_64_unknown_linux_ohos="$linker"
  export CXX_x86_64_unknown_linux_ohos="$linker_cxx"
  export CC_armv7_unknown_linux_ohos="$linker"
  export CXX_armv7_unknown_linux_ohos="$linker_cxx"

  # cc-rs uses these instead of the target-specific variables for some crates.
  export OHOS_NDK_HOME
  export TARGET="$target"

  cargo build \
    --manifest-path "$CRATE_DIR/Cargo.toml" \
    --target "$target" \
    $(if [[ "$BUILD_MODE" == "release" ]]; then printf '%s' '--release'; fi)

  profile_dir="$target/$BUILD_MODE"
  mkdir -p "$DEST_ROOT/$abi"
  cp "$ROOT_DIR/target/$profile_dir/librust_lib_localsend_app.so" "$DEST_ROOT/$abi/librust_lib_localsend_app.so"
  echo "Built $abi -> $DEST_ROOT/$abi/librust_lib_localsend_app.so"
done
