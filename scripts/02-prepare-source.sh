#!/bin/bash
# Download the official Chromium 148.0.7778.263 tarball, apply all patches,
# and replace the bundled x64 host tools with arm64 versions.
# Usage: ./02-prepare-source.sh /path/to/workdir /path/to/this-repo
set -euo pipefail

WORK=${1:?usage: $0 <workdir> <repo>}
REPO=$(readlink -f "${2:?usage: $0 <workdir> <repo>}")
TC=$WORK/toolchain
VER=148.0.7778.263
SHA256=1d07c56d9f6b2ee035c014216a4156e7a0d4cc143b94c558abbb594b247cf89a
cd "$WORK"

### 1. Source
curl -fL -C - --retry 20 --retry-all-errors --speed-limit 10240 --speed-time 30 \
  -O "https://commondatastorage.googleapis.com/chromium-browser-official/chromium-$VER.tar.xz"
echo "$SHA256  chromium-$VER.tar.xz" | sha256sum -c
tar -xJf "chromium-$VER.tar.xz"
cd "chromium-$VER"

### 2. Apply patches -- order matters:
###    jeffycn 0001-0016 in sequence (0010 modifies code added by 0009,
###    so 0009 must not be skipped)
for p in "$REPO"/patches/jeffycn/*.patch; do
  echo "== $p"; patch -p1 -N < "$p"
done
###    Local fixes from this repo (0017 stateful HEVC, 0018 Main10/10bit,
###    0019 Widevine on arm64, clang 22 compatibility)
for p in "$REPO"/patches/local/0017-*.patch "$REPO"/patches/local/0018-*.patch \
         "$REPO"/patches/local/0019-*.patch \
         "$REPO"/patches/local/clang22-compat.patch; do
  echo "== $p"; patch -p1 -N --fuzz=3 < "$p"
done

### 2b. Widevine CDM: args.gn sets bundle_widevine_cdm=true, which makes ninja
###     copy the CDM from third_party/widevine/cdm/linux/arm64/ into
###     out/Release/WidevineCdm/. Install the CDM first with widevine-installer
###     (https://github.com/AsahiLinux/widevine-installer).
if [ -e /var/lib/widevine/libwidevinecdm.so ]; then
  mkdir -p third_party/widevine/cdm/linux/arm64
  cp /var/lib/widevine/libwidevinecdm.so /var/lib/widevine/manifest.json \
     third_party/widevine/cdm/linux/arm64/
else
  echo "WARNING: /var/lib/widevine/libwidevinecdm.so not found."
  echo "         Run widevine-installer first, or remove bundle_widevine_cdm=true"
  echo "         from args.gn -- otherwise the build will fail."
fi

### 3. Debian sysroot (target libraries; no root needed)
build/linux/sysroot_scripts/install-sysroot.py --arch=arm64

### 4. Replace the bundled x64 host tools with arm64 versions
# node
mv third_party/node/linux/node-linux-x64/bin/node third_party/node/linux/node-linux-x64/bin/node.x64.bak
ln -s "$TC/node24/bin/node" third_party/node/linux/node-linux-x64/bin/node
# gperf (use the system one: sudo apt install gperf, or your distro's equivalent)
mv third_party/gperf/cipd/bin/gperf third_party/gperf/cipd/bin/gperf.x64.bak
ln -s "$(command -v gperf)" third_party/gperf/cipd/bin/gperf
# rollup native module
curl -fLO https://registry.npmjs.org/@rollup/rollup-linux-arm64-gnu/-/rollup-linux-arm64-gnu-4.22.4.tgz
mkdir -p third_party/devtools-frontend/src/node_modules/@rollup/rollup-linux-arm64-gnu
tar -xzf rollup-linux-arm64-gnu-4.22.4.tgz --strip-components=1 \
  -C third_party/devtools-frontend/src/node_modules/@rollup/rollup-linux-arm64-gnu
# esbuild
curl -fLO https://registry.npmjs.org/@esbuild/linux-arm64/-/linux-arm64-0.25.1.tgz
tar -xzf linux-arm64-0.25.1.tgz package/bin/esbuild
mv third_party/devtools-frontend/src/third_party/esbuild/esbuild \
   third_party/devtools-frontend/src/third_party/esbuild/esbuild.x64.bak
cp package/bin/esbuild third_party/devtools-frontend/src/third_party/esbuild/esbuild

echo "Source ready at $WORK/chromium-$VER"
