#!/bin/bash
# Set up a root-free Chromium build toolchain on an arm64 device.
# Tested on: NanoPi M6 (RK3588S) / Ubuntu 24.04 / 32GB RAM.
# Usage: ./01-setup-toolchain.sh /path/to/workdir
set -euo pipefail

WORK=${1:?usage: $0 <workdir>}
TC=$WORK/toolchain
mkdir -p "$TC"
cd "$WORK"

DL() { curl -fL -C - --retry 20 --retry-all-errors --speed-limit 10240 --speed-time 30 -O "$1"; }

### 1. LLVM/clang 22.1.8 (Chromium 148 upstream pins llvmorg-23-init, but
###    Google's prebuilt clang is x64-only; 22.1.8 needs clang22-compat.patch)
DL https://github.com/llvm/llvm-project/releases/download/llvmorg-22.1.8/LLVM-22.1.8-Linux-ARM64.tar.xz
mkdir -p "$TC/llvm"
tar -xJf LLVM-22.1.8-Linux-ARM64.tar.xz -C "$TC/llvm" --strip-components=1

### 2. Rust nightly (matches the upstream pin: commit 6f54d591 = 2026-02-27
###    -> nightly-2026-02-28)
command -v rustup >/dev/null || curl -fsSL https://sh.rustup.rs | sh -s -- -y --default-toolchain none
source "$HOME/.cargo/env" 2>/dev/null || true
rustup toolchain install nightly-2026-02-28
rustup component add rustfmt --toolchain nightly-2026-02-28

### 3. bindgen 0.72.1 (the bindgen dir needs bin/{bindgen,rustfmt} and
###    lib/libclang.so*)
cargo +nightly-2026-02-28 install bindgen-cli --version 0.72.1 --root "$TC/bindgen-cargo"
mkdir -p "$TC/bindgen/bin" "$TC/bindgen/lib"
ln -sf "$TC/bindgen-cargo/bin/bindgen" "$TC/bindgen/bin/bindgen"
ln -sf "$HOME/.rustup/toolchains/nightly-2026-02-28-aarch64-unknown-linux-gnu/bin/rustfmt" "$TC/bindgen/bin/rustfmt"
for f in "$TC"/llvm/lib/libclang.so*; do ln -sf "$f" "$TC/bindgen/lib/$(basename "$f")"; done

### 4. gn (built from source; on a shallow clone `git describe` in gen.py
###    fails, hence the unshallow)
git clone https://gn.googlesource.com/gn "$TC/gn-src" || true
cd "$TC/gn-src"
git fetch --unshallow 2>/dev/null || true
python3 build/gen.py
ninja -C out
mkdir -p "$TC/gn" && cp out/gn "$TC/gn/"
cd "$WORK"

### 5. node v24.12.0 arm64 (Chromium 148 checks for this exact version)
DL https://nodejs.org/dist/v24.12.0/node-v24.12.0-linux-arm64.tar.xz
mkdir -p "$TC/node24"
tar -xJf node-v24.12.0-linux-arm64.tar.xz -C "$TC/node24" --strip-components=1

echo "Toolchain ready at $TC"
