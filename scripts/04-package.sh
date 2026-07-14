#!/bin/bash
# Package out/Release into a portable install directory (with launcher,
# desktop entry and icons).
# Usage: ./04-package.sh /path/to/workdir /path/to/this-repo /path/to/install-dir
set -euo pipefail

WORK=${1:?usage: $0 <workdir> <repo> <installdir>}
REPO=$(readlink -f "${2:?}")
DEST=${3:?usage: $0 <workdir> <repo> <installdir>}
TC=$WORK/toolchain
SRC=$WORK/chromium-148.0.7778.263
OUT=$SRC/out/Release

mkdir -p "$DEST"
"$TC/llvm/bin/llvm-strip" -o "$DEST/chrome" "$OUT/chrome"
for f in chrome_crashpad_handler chrome-sandbox icudtl.dat resources.pak \
         chrome_100_percent.pak chrome_200_percent.pak v8_context_snapshot.bin \
         libEGL.so libGLESv2.so libvk_swiftshader.so libvulkan.so.1 \
         vk_swiftshader_icd.json libqt5_shim.so libqt6_shim.so; do
  [ -e "$OUT/$f" ] && cp "$OUT/$f" "$DEST/"
done
cp -r "$OUT/locales" "$DEST/"
cp "$REPO/chromium-rk" "$DEST/" && chmod +x "$DEST/chromium-rk" "$DEST/chrome"
cp "$REPO/chromium-rk.desktop" "$DEST/"
mkdir -p "$DEST/icons"
for sz in 48 64 128 256; do
  cp "$SRC/chrome/app/theme/chromium/product_logo_$sz.png" "$DEST/icons/" 2>/dev/null || true
done

# Optional: the full sandbox needs a setuid helper (otherwise use the
# --no-sandbox line in the launcher)
echo "Optional: sudo chown root:root $DEST/chrome-sandbox && sudo chmod 4755 $DEST/chrome-sandbox"
echo "Packaged to $DEST -- run: $DEST/chromium-rk"
