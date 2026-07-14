#!/bin/bash
# Check whether HEVC goes through the V4L2/MPP hardware decoder (run inside
# a desktop session, or from SSH with WAYLAND_DISPLAY set).
# Usage: ./05-verify-hevc.sh /path/to/install-dir
set -euo pipefail

DEST=${1:?usage: $0 <installdir>}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

command -v ffmpeg >/dev/null && [ ! -f "$T/hevc-test.mp4" ] && \
  ffmpeg -v error -f lavfi -i testsrc2=duration=15:size=1920x1080:rate=30 \
    -c:v libx265 -preset ultrafast -pix_fmt yuv420p -tag:v hvc1 "$T/hevc-test.mp4"

export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
export WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-0}

timeout 25 "$DEST/chrome" \
  --ozone-platform=wayland --use-gl=angle --use-angle=gles-egl \
  --enable-features=AcceleratedVideoDecoder,AcceleratedVideoDecodeLinuxGL,AcceleratedVideoDecodeLinuxZeroCopyGL \
  --no-sandbox --user-data-dir="$T/profile" --no-first-run \
  --autoplay-policy=no-user-gesture-required \
  --enable-logging=stderr --vmodule='*/media/gpu/*=3,*v4l2*=3' \
  "file://$T/hevc-test.mp4" > "$T/log" 2>&1 || true

echo "== Result =="
if grep -q 'Using a stateful API for profile: hevc' "$T/log"; then
  echo "OK: HEVC is decoded in hardware via V4L2/MPP"
  grep -E 'stateful API|MIN_BUFFERS_FOR_CAPTURE|SetupOutputFormat' "$T/log"
else
  echo "FAIL: hardware decode did not engage; key log lines:"
  grep -iE 'Unsupported codec|DEMUXER_ERROR|v4l2' "$T/log" | head -20
  exit 1
fi
