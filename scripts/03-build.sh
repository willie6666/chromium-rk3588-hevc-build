#!/bin/bash
# GN configuration + ninja build.
# Usage: ./03-build.sh /path/to/workdir /path/to/this-repo
set -euo pipefail

WORK=${1:?usage: $0 <workdir> <repo>}
REPO=$(readlink -f "${2:?usage: $0 <workdir> <repo>}")
TC=$WORK/toolchain
SRC=$WORK/chromium-148.0.7778.263
export PATH="$TC/llvm/bin:$TC/gn:$PATH"

cd "$SRC"
mkdir -p out/Release
# Rewrite the absolute paths in args.gn (clang_base_path /
# rust_sysroot_absolute / rust_bindgen_root) to the actual locations.
# Note: rustc_version must not contain spaces.
sed -e "s|/home/pi/storage/chromium/toolchain|$TC|g" \
    -e "s|/home/pi/.rustup|$HOME/.rustup|g" \
    "$REPO/args.gn" > out/Release/args.gn
gn gen out/Release

# Do not use %P in NINJA_STATUS (ninja 1.11 does not support it)
export NINJA_STATUS="[%f/%t] "
ninja -C out/Release chrome chrome_sandbox
./out/Release/chrome --version
