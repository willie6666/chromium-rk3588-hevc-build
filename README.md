# Chromium 148 for RK3588/RK3588S with HEVC Hardware Decoding

Chromium 148.0.7778.263 built **natively on-device** for the NanoPi M6
(RK3588S, 32 GB RAM, FriendlyElec Ubuntu 24.04, kernel 6.1.141), with the
16 V4L2/MPP patches from
[JeffyCN/meta-rockchip](https://github.com/JeffyCN/meta-rockchip) plus three
additional local patches that fix the **stateful HEVC decoding gap** in that
patch set, enable **10-bit video decoding** (HEVC Main10, VP9 Profile 2),
and enable **Widevine DRM on arm64**. HEVC playback (8-bit and 10-bit)
through the Rockchip MPP hardware decoder, Widevine (EME) and WebGPU
(GLES compat) are all verified working.

The stock FriendlyElec Chromium 143 renders fine on the GPU but cannot play
HEVC at all: it was built without `proprietary_codecs`, and both upstream
Chromium and the JeffyCN patch set are missing the stateful HEVC table
entries described below.

## Summary of results

- Output: `chromium-148.0.7778.263/out/Release`, packaged into a portable
  directory (~400 MB incl. the Widevine CDM) launched via the `chromium-rk`
  wrapper in this repo.
- HEVC verification log (GPU process):
  ```
  InitializeBackend(): Using a stateful API for profile: hevc main and fourcc: HEVC
  ChangeResolution(): V4L2_CID_MIN_BUFFERS_FOR_CAPTURE = 18
  SetupOutputFormat(): Output (CAPTURE queue) candidate: NV12
  ```
- Decode chain: Chromium `V4L2VideoDecoder` (stateful backend) → dlopen
  `/usr/lib64/libv4l2.so` (Rockchip libv4l 1.26.1-5rockchip-r6) →
  `libv4l-rkmpp` plugin 1.8.0 → MPP → `/dev/mpp_service`.
- Widevine DRM: `requestMediaKeySystemAccess('com.widevine.alpha')` resolves;
  `chrome://components` shows WidevineCdm 4.10.2662.3 (see the Widevine
  section — upstream compiles the whole CDM path out on linux/arm64).
- WebGPU: compute + render working through Dawn's OpenGLES backend in
  compatibility mode (see the WebGPU section — `about:gpu` alone is
  misleading here).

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
patch -p1 < ../patches/local/0018-Enable-HEVC-Main10-and-10bit-profiles.patch
patch -p1 < ../patches/local/0019-Allow-Widevine-CDM-on-Linux-arm64.patch
patch -p1 < ../patches/local/clang22-compat.patch
# (All local patches are real diffs, verified to apply cleanly on top
#  of the tarball + JeffyCN baseline.)

# 2b. Widevine CDM to be bundled (from widevine-installer; see the Widevine
#     section). Skip by removing bundle_widevine_cdm=true from args.gn.
mkdir -p third_party/widevine/cdm/linux/arm64
cp /var/lib/widevine/libwidevinecdm.so /var/lib/widevine/manifest.json \
   third_party/widevine/cdm/linux/arm64/

# 3. Sysroot and host tool replacement (see the table above)
build/linux/sysroot_scripts/install-sysroot.py --arch=arm64

# 4. GN configuration (use args.gn from this repo; rustc_version must not
#    contain spaces)
mkdir -p out/Release && cp ../args.gn out/Release/
gn gen out/Release

# 5. Build (~4200+ targets locally; do not use %P in NINJA_STATUS, ninja
#    1.11 does not support it)
ninja -C out/Release chrome chrome_sandbox
```

Key `args.gn` settings: `proprietary_codecs=true` +
`ffmpeg_branding="Chrome"` (this enables `ENABLE_PLATFORM_HEVC` /
`ENABLE_HEVC_PARSER_AND_HW_DECODER`), `use_v4l2_codec=true` +
`use_v4lplugin=true`, `use_vaapi=false`, and for DRM
`enable_widevine=true` + `bundle_widevine_cdm=true` (only effective with
patch 0019, see the Widevine section).

## Packaging and running

Take from `out/Release`: `chrome` (run through `llvm-strip`),
`chrome_crashpad_handler`, `icudtl.dat`, `resources.pak`,
`chrome_100/200_percent.pak`, `v8_context_snapshot.bin`, `libEGL.so`,
`libGLESv2.so`, `libvk_swiftshader.so`, `libvulkan.so.1`,
`vk_swiftshader_icd.json`, `libqt5_shim.so`, `libqt6_shim.so`, `locales/`,
the whole `WidevineCdm/` directory (bundled CDM), and
`chrome_sandbox` — note the underscore: ninja names the SUID helper
`chrome_sandbox`, but at runtime chrome looks for **`chrome-sandbox`** next
to the binary, so rename it while copying (`04-package.sh` does). Then put
the `chromium-rk` launcher from this repo in the same directory.

The SUID helper is only a fallback: on kernels that allow unprivileged user
namespaces (the FriendlyElec 6.1 kernel does) chrome uses the namespace
sandbox and never touches `chrome-sandbox`, so the package works without it.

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

## 10-bit video decoding (HEVC Main10 / VP9 Profile 2)

This build supports **10-bit hardware-accelerated decoding** for both
HEVC Main10 and VP9 Profile 2, using a
[patched libv4l-rkmpp](https://github.com/willie6666/libv4l-rkmpp) that converts
10-bit NV15 frames to 8-bit NV12 via the RGA hardware blitter
(`imcvtcolor`). The conversion costs no CPU time (~4 ms per 4K frame on
RK3588, fast enough for 4K60). 8-bit streams are unaffected and keep the
original zero-copy path.

`patches/local/0018-Enable-HEVC-Main10-and-10bit-profiles.patch` adds the
following profiles to Chromium's V4L2 capability tables:

| Codec | Profile | Bit depth |
|-------|---------|----------|
| HEVC | Main | 8-bit |
| HEVC | Main10 | 10-bit |
| HEVC | Main Still Picture | 8-bit |
| VP9 | Profile 0 | 8-bit |
| VP9 | Profile 2 | 10-bit |

### Requirements

- A patched `libv4l-rkmpp` with NV15→NV12 RGA conversion (see the linked
  fork above). The upstream plugin does not support 10-bit and will crash.
- `librga` (RGA3 support, e.g. RK3588/RK3588S).

### Note on HDR

Since the output is 8-bit NV12, HDR content is displayed without tone
mapping (the extra 2 bits are dropped by RGA). The video decodes and plays
correctly, but colors may appear washed out compared to a true HDR display
pipeline.

## Widevine DRM on arm64 (Netflix, Spotify, …)

`enable_widevine=true` alone does **nothing** on linux/arm64, and neither
does dropping a `WidevineCdm` directory (or symlink to
`/var/lib/widevine/WidevineCdm`) next to the binary. The reason is in
`third_party/widevine/cdm/widevine.gni`: `library_widevine_cdm_available`
only lists **x64** for `target_os == "linux"`, so on arm64 both
`BUNDLE_WIDEVINE_CDM` and `ENABLE_WIDEVINE_CDM_COMPONENT` end up `0` and the
entire CDM discovery/registration code
(`chrome/common/media/cdm_registration.cc`) is compiled out — there is no
code left that could ever look for that directory.

The fix, `patches/local/0019-Allow-Widevine-CDM-on-Linux-arm64.patch`, adds
`arm`/`arm64` to the linux line (the same approach Arch Linux ARM and Fedora
Asahi ship, which is why widevine-installer "just works" there), combined
with two `args.gn` lines:

```
enable_widevine = true
bundle_widevine_cdm = true
```

The CDM binary itself is Google's ChromeOS arm64 build (4.10.2662.3,
CDM interface 10 — Chromium 148 supports interfaces 10/11), fetched by
[widevine-installer](https://github.com/AsahiLinux/widevine-installer) into
`/var/lib/widevine`. `02-prepare-source.sh` copies it to
`third_party/widevine/cdm/linux/arm64/{libwidevinecdm.so,manifest.json}`,
and ninja then bundles it as:

```
out/Release/WidevineCdm/
├── LICENSE
├── manifest.json
└── _platform_specific/linux_arm64/libwidevinecdm.so
```

At runtime the bundled CDM is simply the `WidevineCdm/` directory next to
the `chrome` binary, so the packaged browser carries its own CDM — no
symlinks, no per-user setup. When widevine-installer ships a newer CDM,
either re-copy + rebuild, or just overwrite
`<install>/WidevineCdm/_platform_specific/linux_arm64/libwidevinecdm.so`
(and `manifest.json`) in place.

Verify: `chrome://components` must list `WidevineCdm - 4.10.2662.3`, or run
a headless probe (EME needs a secure context — `file://` qualifies,
plain `http://` does not):

```bash
cat > /tmp/eme.html <<'EOF'
<script>
navigator.requestMediaKeySystemAccess('com.widevine.alpha', [{
  initDataTypes: ['cenc'],
  videoCapabilities: [{contentType: 'video/mp4; codecs="avc1.42E01E"'}]
}]).then(a => document.title = 'WIDEVINE_OK',
         e => document.title = 'WIDEVINE_FAIL:' + e.name);
</script>
EOF
./chrome --headless=new --disable-gpu --user-data-dir=/tmp/emeprofile \
  --virtual-time-budget=8000 --dump-dom file:///tmp/eme.html | grep -o 'WIDEVINE_[A-Z_]*'
```

## WebGPU (Dawn OpenGLES compat)

`about:gpu` reports WebGPU as "Hardware accelerated", but
`navigator.gpu.requestAdapter()` returns `null`: on Linux Chromium forces
the WebGPU backend to Null whenever Skia runs on GL
(`gpu/command_buffer/service/webgpu_decoder_impl.cc`), and the Mali g24p0
blob ships no Vulkan entry points, so the Vulkan path can never work either.
The only functional route is Dawn's OpenGLES backend through ANGLE in
compatibility mode, which the launcher enables:

```
--use-webgpu-adapter=opengles --force-webgpu-compat
```

Verified working for both compute and render pipelines.

## Installing as the system browser + desktop shortcut

The repo ships `chromium-rk.desktop` (icon name `chromium-rk`; the icons
come from the source tree at
`chrome/app/theme/chromium/product_logo_{48,64,128,256}.png` and the
packaging script places them in `icons/`). To install:

```bash
sudo cp -r <package-dir> /opt/chromium-rk
# Optional (only needed on kernels without unprivileged user namespaces):
sudo chown root:root /opt/chromium-rk/chrome-sandbox
sudo chmod 4755 /opt/chromium-rk/chrome-sandbox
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
| GPU process crashes after a 10-bit clip (upstream rkmpp) | patched libv4l-rkmpp with RGA 10-bit conversion + patch 0018 in this repo |
| Widevine dead despite `enable_widevine=true` and a `WidevineCdm` dir/symlink | CDM code compiled out on linux/arm64; patch 0019 + `bundle_widevine_cdm=true` (see Widevine section) |
| `chrome-sandbox` missing from the package | ninja output is `chrome_sandbox` (underscore) — the old package script silently skipped it; harmless on userns kernels |
| WebGPU `requestAdapter()` null despite green `about:gpu` | backend forced to Null when Skia is on GL; launcher flags `--use-webgpu-adapter=opengles --force-webgpu-compat` |
| gn warns `enable_nacl` has no effect | NaCl support is gone in 148; the arg was dropped from args.gn |

## Repository layout

```
args.gn                      # GN build arguments
chromium-rk                  # launcher (Wayland/ANGLE/V4L2 flags)
chromium-rk.desktop          # desktop entry (for the /opt/chromium-rk install)
scripts/01-setup-toolchain.sh  # toolchain (LLVM 22/rust/gn/node/bindgen)
scripts/02-prepare-source.sh   # tarball download + verify, patches, Widevine CDM, host tool swaps
scripts/03-build.sh            # gn gen + ninja
scripts/04-package.sh          # package into a portable directory
scripts/05-verify-hevc.sh      # automated HEVC hardware-decode check
patches/jeffycn/             # the 16 original JeffyCN/meta-rockchip patches (148.0.7778)
patches/local/
  0017-Support-stateful-HEVC-decoding.patch              # stateful HEVC fix (3 files)
  0018-Enable-HEVC-Main10-and-10bit-profiles.patch       # 10-bit profiles (HEVC Main10, VP9 Profile 2)
  0019-Allow-Widevine-CDM-on-Linux-arm64.patch           # unlock the CDM loading path on arm64
  clang22-compat.patch                        # clang 22 compatibility changes
```

## License

The patches and scripts in this repository are provided under the same
terms as the code they modify (Chromium's BSD-style license). The
`patches/jeffycn/` directory contains unmodified patches from
[JeffyCN/meta-rockchip](https://github.com/JeffyCN/meta-rockchip).
