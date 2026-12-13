# Android 32-bit ARM (`armeabi-v7a`) PanVK Build

This directory contains the 32-bit (`ELF32`, `ARM`) compatibility patch series for running Android Bionic PanVK (`mali_kbase`) on `arm32_binder64` devices (e.g., Termux on Samsung Galaxy A13 `SM-A135F`, Mali-G52 MC1, Bifrost `v7`, JM uAPI `11.35`).

It is completely isolated from 64-bit (`arm64-v8a`, `glibc`, and `anland/`) builds:
- Separate cross file: `meson/android-armeabi-v7a.ini`
- Separate patch directory: `patches/arm32/` (not applied by `prepare-rc5-tree.sh` or `anland/`)
- Separate work/build/dist directories: `work/mesa-arm32`, `work/android-deps-armeabi-v7a`, `build/android-bionic-armeabi-v7a`, `dist/android-<profile>-armeabi-v7a`

## Reproducible build

Prerequisites:
- Host tools: `git`, `meson`, `ninja`, `python3`, `clang`/`gcc` (for native `mesa_clc`, `vtn_bindgen2`, `panfrost_compile`), `file`, `readelf`
- Android NDK (tested with `android-ndk-r27c`)

Run one command from the repository root:

```sh
./scripts/build-android-armv7.sh \
  --profile g52-v7-jm \
  --api 29 \
  --ndk /path/to/android-ndk-r27c
```

Fast incremental rebuild on an already-prepared `work/mesa-arm32`:

```sh
./scripts/build-android-armv7.sh --skip-prepare --ndk /path/to/android-ndk-r27c
```

Outputs in `dist/android-g52-v7-jm-armeabi-v7a/`:
- `libvulkan_panfrost.so` (`ELF 32-bit LSB shared object, ARM, EABI5`)
- `panfrost_icd.armv7a.json`
- `SHA256SUMS`

## Termux usage (32-bit Termux + Termux:X11)

Copy `libvulkan_panfrost.so` and `panfrost_icd.armv7a.json` into the same directory (for example `$PREFIX/opt/panvk/`), then launch Vulkan/X11 apps without setting `LD_LIBRARY_PATH` (setting `LD_LIBRARY_PATH=$PREFIX/lib` breaks Android's `/system/lib/libnativewindow.so` linkage):

```sh
export DISPLAY=:0
export VK_DRIVER_FILES="$PREFIX/opt/panvk/panfrost_icd.armv7a.json"
# Optional: zero-copy raw dma-buf DRI3 mode (faster than default MIT-SHM)
export PANVK_KBASE_DRI3=raw
```
