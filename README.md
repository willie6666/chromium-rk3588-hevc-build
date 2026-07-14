# Chromium 148 for RK3588/RK3588S with HEVC Hardware Decoding

Chromium 148.0.7778.263 built **natively on-device** for the NanoPi M6
(RK3588S, 32 GB RAM, FriendlyElec Ubuntu 24.04, kernel 6.1.141), with the
16 V4L2/MPP patches from
[JeffyCN/meta-rockchip](https://github.com/JeffyCN/meta-rockchip) plus two
additional local patches that fix the **stateful HEVC decoding gap** in that
patch set. HEVC playback through the Rockchip MPP hardware decoder is
verified working.

The stock FriendlyElec Chromium 143 renders fine on the GPU but cannot play
HEVC at all: it was built without `proprietary_codecs`, and both upstream
Chromium and the JeffyCN patch set are missing the stateful HEVC table
entries described below.

## Summary of results

- Output: `chromium-148.0.7778.263/out/Release`, packaged into a portable
  directory (~388 MB) launched via the `chromium-rk` wrapper in this repo.
- HEVC verification log (GPU process):
  ```
  InitializeBackend(): Using a stateful API for profile: hevc main and fourcc: HEVC
  ChangeResolution(): V4L2_CID_MIN_BUFFERS_FOR_CAPTURE = 18
  SetupOutputFormat(): Output (CAPTURE queue) candidate: NV12
  ```
- Decode chain: Chromium `V4L2VideoDecoder` (stateful backend) → dlopen
  `/usr/lib64/libv4l2.so` (Rockchip libv4l 1.26.1-5rockchip-r6) →
  `libv4l-rkmpp` plugin 1.8.0 → MPP → `/dev/mpp_service`.

## The HEVC gap in the JeffyCN patch set (core contribution of this repo)

The 16 JeffyCN patches wire up the stateful decode path for H.264, VP8, VP9
and AV1, but for HEVC they only carry the **stateless**
`V4L2_PIX_FMT_HEVC_SLICE` entry, while `libv4l-rkmpp` is a **stateful**
decoder that reports `V4L2_PIX_FMT_HEVC`. Because HEVC in Chromium on Linux
is hardware-only, failing to enumerate a hardware profile makes the demuxer
reject the whole stream:

```
v4l2_utils.cc: EnumerateSupportedProfilesForV4L2Codec(): Unsupported codec: HEVC
ffmpeg_demuxer.cc: DEMUXER_ERROR_NO_SUPPORTED_STREAMS
```

The fix touches three places, see
`patches/local/0017-Support-stateful-HEVC-decoding.patch`:

| File | Change |
|---|---|
| `media/gpu/v4l2/v4l2_utils.cc` | Add `{V4L2_PIX_FMT_HEVC, V4L2_CID_MPEG_VIDEO_HEVC_PROFILE}` to `kV4L2CodecPixFmtToProfileCID` |
| `media/gpu/v4l2/v4l2_vda_helpers.cc` | Add `case VideoCodec::kHEVC:` to `InputBufferFragmentSplitter::CreateFromProfile`, using the default splitter like AV1 (MPP splits frames internally) |
| `media/gpu/v4l2/legacy/v4l2_video_decoder_backend_stateful.cc` | Add `V4L2_PIX_FMT_HEVC` to `kSupportedInputFourccs` in `IsSupportedProfile` |

All three are required: the first gates profile enumeration (without it HEVC
never appears in `chrome://gpu`), the third gates backend initialization
(`Unsupported profile hevc main`), and the second gates splitter creation.

## Version selection

The JeffyCN patch directory name `chromium_148.0.7778` fixes the major
version; the newest official tarball on that branch is `148.0.7778.263`
(from https://commondatastorage.googleapis.com/chromium-browser-official/).

## Toolchain (no root required)

Google's prebuilt clang is Linux x64 only, so a native arm64 build needs a
self-assembled toolchain:

| Component | Version / source |
|---|---|
| LLVM/clang | 22.1.8 aarch64 official binary → `toolchain/llvm` (upstream pins llvmorg-23-init; see the compatibility patch below) |
| Rust | rustup `nightly-2026-02-28` (matches the upstream-pinned 2026-02-27 commit) |
| bindgen | bindgen-cli 0.72.1; `lib/` symlinks LLVM 22's `libclang.so*`, `bin/` symlinks `rustfmt` |
| gn | built from source (run `git fetch --unshallow` first on a shallow clone) |
| node | v24.12.0 arm64 official tarball |
| sysroot | `build/linux/sysroot_scripts/install-sysroot.py --arch=arm64` (Debian bullseye) |

### Replacing x64 host tools (the tarball ships x64 binaries)

| Location | Replacement |
|---|---|
| `third_party/node/linux/node-linux-x64/bin/node` | symlink to node v24.12.0 arm64 |
| `third_party/gperf/cipd/bin/gperf` | symlink to system `/usr/bin/gperf` |
| `third_party/devtools-frontend/src/node_modules/@rollup/` | add npm `@rollup/rollup-linux-arm64-gnu@4.22.4` |
| `third_party/devtools-frontend/src/third_party/esbuild/esbuild` | binary from npm `@esbuild/linux-arm64@0.25.1` |

### clang 22 compatibility changes

See `patches/local/clang22-compat.patch` (applies with plain `patch -p1`):
removes three clang-23-only flags (`-fno-lifetime-dse` and two
`-fsanitize-ignore-for-ubsan-feature=*` entries) and disables the UBSan
feature probe in `v8/src/base/macros.h` (otherwise mksnapshot fails to link
with an undefined `__sanitizer_set_death_callback`).

### Download sources (exact URLs used)

| Component | URL |
|---|---|
| LLVM 22.1.8 arm64 | https://github.com/llvm/llvm-project/releases/download/llvmorg-22.1.8/LLVM-22.1.8-Linux-ARM64.tar.xz |
| node v24.12.0 arm64 | https://nodejs.org/dist/v24.12.0/node-v24.12.0-linux-arm64.tar.xz |
| gn | https://gn.googlesource.com/gn (built from source) |
| bindgen 0.72.1 | `cargo install bindgen-cli --version 0.72.1` |
| rollup native | https://registry.npmjs.org/@rollup/rollup-linux-arm64-gnu/-/rollup-linux-arm64-gnu-4.22.4.tgz |
| esbuild arm64 | https://registry.npmjs.org/@esbuild/linux-arm64/-/linux-arm64-0.25.1.tgz |
| Chromium tarball | https://commondatastorage.googleapis.com/chromium-browser-official/chromium-148.0.7778.263.tar.xz (SHA256 `1d07c56d9f6b2ee035c014216a4156e7a0d4cc143b94c558abbb594b247cf89a`) |

## Build steps

`scripts/` contains five scripts that follow the exact procedure used for
this build. Run them in order on the target device. Step 01 is quick,
step 03 is the long one (several hours on the 8-core RK3588S):

```bash
./scripts/01-setup-toolchain.sh  ~/chromium-work                  # toolchain (LLVM/rust/gn/node/bindgen)
./scripts/02-prepare-source.sh   ~/chromium-work  .               # tarball + all patches + host tool swaps
./scripts/03-build.sh            ~/chromium-work  .               # gn gen + ninja
./scripts/04-package.sh          ~/chromium-work  .  ~/chromium-rk  # package
./scripts/05-verify-hevc.sh      ~/chromium-rk                    # verify hardware decode
```

Prerequisites: `sudo apt install build-essential ninja-build gperf
pkg-config python3` and similar base build tools (each script lists what it
needs). Everything else runs without root.

Manual equivalent:

```bash
# 1. Fetch the source
curl -fLO https://commondatastorage.googleapis.com/chromium-browser-official/chromium-148.0.7778.263.tar.xz
tar xf chromium-148.0.7778.263.tar.xz && cd chromium-148.0.7778.263

# 2. Apply patches (order matters: 0010 modifies code added by 0009)
for p in ../patches/jeffycn/*.patch; do patch -p1 < "$p"; done
patch -p1 < ../patches/local/0017-Support-stateful-HEVC-decoding.patch
patch -p1 < ../patches/local/0018-Disable-HEVC-Main10.patch
patch -p1 < ../patches/local/clang22-compat.patch
# (All three local patches are real diffs, verified to apply cleanly on top
#  of the tarball + JeffyCN baseline.)

# 3. Sysroot and host tool replacement (see the table above)
build/linux/sysroot_scripts/install-sysroot.py --arch=arm64

# 4. GN configuration (use args.gn from this repo; rustc_version must not
#    contain spaces)
mkdir -p out/Release && cp ../args.gn out/Release/
gn gen out/Release

# 5. Build (~4200+ targets locally; do not use %P in NINJA_STATUS, ninja
#    1.11 does not support it)
ninja -C out/Release chrome
```

Key `args.gn` settings: `proprietary_codecs=true` +
`ffmpeg_branding="Chrome"` (this enables `ENABLE_PLATFORM_HEVC` /
`ENABLE_HEVC_PARSER_AND_HW_DECODER`), `use_v4l2_codec=true` +
`use_v4lplugin=true`, `use_vaapi=false`.

## Packaging and running

Take from `out/Release`: `chrome` (run through `llvm-strip`),
`chrome_crashpad_handler`, `chrome-sandbox`, `icudtl.dat`, `resources.pak`,
`chrome_100/200_percent.pak`, `v8_context_snapshot.bin`, `libEGL.so`,
`libGLESv2.so`, `libvk_swiftshader.so`, `libvulkan.so.1`,
`vk_swiftshader_icd.json`, `libqt5_shim.so`, `libqt6_shim.so`, `locales/`,
and put the `chromium-rk` launcher from this repo in the same directory.

The launcher flags mirror FriendlyElec's `/etc/chromium.org/` defaults:
Wayland ozone, ANGLE gles-egl, the `AcceleratedVideoDecoder` feature set,
and the `mpp_dma_heap` fallback. On an X11 desktop, change
`--ozone-platform=wayland` to `x11`.

## Runtime requirements (preinstalled on the FriendlyElec image)

- `libv4l-0t64` 1.26.1-5rockchip-r6 (Rockchip build with the plugin loader)
  and the `/usr/lib64/libv4l2.so` symlink (the dlopen path used by JeffyCN
  patch 0004)
- `libv4l-rkmpp` 1.8.0
  (`/usr/lib/aarch64-linux-gnu/libv4l/plugins/libv4l-rkmpp.so`)
- The rkmpp fake device nodes `/dev/video-dec0` (a regular file declaring
  `codecs=VP8:VP9:H.264:H.265:AV1` with an 8K limit) and `/dev/video-enc0`
- `/dev/mpp_service` and `/dev/rga`, with the user in the `video` group

## Verification

```bash
# Generate a test clip
ffmpeg -f lavfi -i testsrc2=duration=20:size=1920x1080:rate=30 \
  -c:v libx265 -preset ultrafast -pix_fmt yuv420p -tag:v hvc1 hevc-test.mp4

# Play with logging (works from SSH into a desktop session)
XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-0 \
  ./chrome --ozone-platform=wayland --use-gl=angle --use-angle=gles-egl \
  --enable-features=AcceleratedVideoDecoder,AcceleratedVideoDecodeLinuxGL,AcceleratedVideoDecodeLinuxZeroCopyGL \
  --autoplay-policy=no-user-gesture-required \
  --enable-logging=stderr --vmodule='*/media/gpu/*=3,*v4l2*=3' \
  file:///path/to/hevc-test.mp4 2>&1 | grep -E 'v4l2|HEVC'
```

Success markers: `Using a stateful API for ... fourcc: HEVC` and
`V4L2_CID_MIN_BUFFERS_FOR_CAPTURE`. Failure (software decode or stream
rejection) shows `Unsupported codec: HEVC` or
`DEMUXER_ERROR_NO_SUPPORTED_STREAMS`. In the UI you can also check
`chrome://gpu` (Video Acceleration Information) and
`chrome://media-internals` (the decoder should be `V4l2VideoDecoder`).

Notes: the `VIDIOC_S_PARM failed` log line is harmless (rkmpp does not
implement frame-rate control), and `H265_PARSER_REF: Could not find ref
with POC ...` after seeking is also a harmless warning (normal for a
stateful decoder restarting mid-GOP).

## Main10 (10-bit) limitation

`libv4l-rkmpp` (including upstream master) only outputs **8-bit NV12**. A
Main10 stream trips its assert and kills the GPU process:

```
chrome: ../src/libv4l-rkmpp-dec.c:299: rkmpp_apply_info_change:
        Assertion `dec->video_info.mpp_format == MPP_FMT_YUV420SP' failed.
GPU process exited unexpectedly: exit_code=6
```

Worse, after three consecutive GPU-process crashes Chromium disables
hardware video decoding entirely, so **even 8-bit HEVC stops working**
until the browser is restarted. Therefore
`patches/local/0018-Disable-HEVC-Main10.patch` stops Chromium from claiming
Main10 support: 10-bit content is cleanly reported as unsupported (websites
fall back to VP9/AV1 automatically) while 8-bit hardware decoding is
unaffected. Verified with a 4K60 Main10 file: no more crashes, and
subsequent 8-bit hardware decoding keeps working.

True 10-bit hardware decoding would require NV15 output plus RGA conversion
in the plugin, which upstream has not implemented (future work).

## Installing as the system browser + desktop shortcut

The repo ships `chromium-rk.desktop` (icon name `chromium-rk`; the icons
come from the source tree at
`chrome/app/theme/chromium/product_logo_{48,64,128,256}.png` and the
packaging script places them in `icons/`). To install:

```bash
sudo cp -r <package-dir> /opt/chromium-rk
sudo chown root:root /opt/chromium-rk/chrome-sandbox
sudo chmod 4755 /opt/chromium-rk/chrome-sandbox          # enables the full sandbox
sudo ln -sf /opt/chromium-rk/chromium-rk /usr/local/bin/chromium-rk
sudo cp /opt/chromium-rk/chromium-rk.desktop /usr/share/applications/chromium-rk.desktop
for sz in 48 64 128 256; do
  sudo install -Dm644 /opt/chromium-rk/icons/product_logo_$sz.png \
    /usr/share/icons/hicolor/${sz}x${sz}/apps/chromium-rk.png
done
sudo gtk-update-icon-cache -f /usr/share/icons/hicolor
xdg-settings set default-web-browser chromium-rk.desktop  # set as default (no sudo)
```

The launcher already passes `--class=chromium-rk --wayland-app-id=chromium-rk`,
matching the desktop file name so the GNOME dock groups the icon correctly.

## Pitfalls encountered

| Symptom | Cause / fix |
|---|---|
| mksnapshot link error: undefined `__sanitizer_set_death_callback` | see clang22-compat.patch, part 2 |
| `Unable to find libclang` (bindgen) | symlink `libclang.so*` into `bindgen/lib` |
| rustc "multiple input filenames" | `rustc_version` contains spaces |
| `module.modulemap` not found (under `clang/23/`) | add `clang_version="22"` to args.gn |
| gperf/esbuild `Exec format error` / UnicodeDecodeError | x64 binaries; replace with arm64 (see table) |
| rollup missing `@rollup/rollup-linux-arm64-gnu` | fetch the matching version from npm into node_modules |
| node version check fails | the tarball requires v24.12.0; symlink over the bundled x64 node |
| Patch 0010 dry-run fails | it modifies code added by 0009; apply 0009 first |
| HEVC black screen / unsupported (even with `--no-sandbox`) | patch 0017 in this repo (stateful HEVC gap) |
| GPU process crashes after a 10-bit clip, then all HEVC fails | patch 0018 in this repo (rkmpp is 8-bit only) |

## Repository layout

```
args.gn                      # GN build arguments
chromium-rk                  # launcher (Wayland/ANGLE/V4L2 flags)
chromium-rk.desktop          # desktop entry (for the /opt/chromium-rk install)
scripts/01-setup-toolchain.sh  # toolchain (LLVM 22/rust/gn/node/bindgen)
scripts/02-prepare-source.sh   # tarball download + verify, patches, host tool swaps
scripts/03-build.sh            # gn gen + ninja
scripts/04-package.sh          # package into a portable directory
scripts/05-verify-hevc.sh      # automated HEVC hardware-decode check
patches/jeffycn/             # the 16 original JeffyCN/meta-rockchip patches (148.0.7778)
patches/local/
  0017-Support-stateful-HEVC-decoding.patch   # stateful HEVC fix (3 files)
  0018-Disable-HEVC-Main10.patch              # keep 10-bit clips from killing the GPU process
  clang22-compat.patch                        # clang 22 compatibility changes
```

## License

The patches and scripts in this repository are provided under the same
terms as the code they modify (Chromium's BSD-style license). The
`patches/jeffycn/` directory contains unmodified patches from
[JeffyCN/meta-rockchip](https://github.com/JeffyCN/meta-rockchip).
