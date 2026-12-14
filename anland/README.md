# Mali-G52 / Anland PanVK ICD (branch `mali-g52`)

This branch is NEURAX-FX `main` (which has merged `debug/wayland-shm-readback`)
plus two local patches for Samsung Galaxy A13 / Mali-G52 (Bifrost JM, arch v7).

## What is local to this branch

- `anland/0001-panvk-jm-sync-file-export.patch` — JM sync_file export workaround.
  This kernel (4.19) has no `/dev/sw_sync`, vgem has no `DRIVER_SYNCOBJ`, and
  there is no JM kbase sync_file export. The patch keeps a dup of the first
  imported Android `SYNC_FD` and re-exports it as the completion fence, falling
  back to a signalled eventfd. Cross-process GPU sync is effectively disabled;
  the Anland socketpair carries render-done. The Anland consumer tolerates this
  because niri is built to submit GPU-staging frames with `fd = -1`.
- `anland/0002-panvk-jm-vgem-sync-file.patch` — env-gated vgem `sync_file`
  bridge for JM. Requires `anZxKr/SM-A135F_Kernel@77be591ee`. With
  `PANVK_KBASE_JM_VGEM_FENCE=1`, export returns a pending vgem fd immediately
  and signals it after kbase/JM completion. Default/off keeps the 0001 path.
  The bridge uses one device-owned worker and a bounded job ring instead of a
  thread and allocation per submit, validates the configured node as a vgem
  render node, and reports wait/signal failures.
- `anland/0003-panvk-jm-native-sync-file.patch` — native kbase JM `sync_file`
  export via `BASE_JD_REQ_SOFT_FENCE_TRIGGER` and `BASE_JD_REQ_SOFT_FENCE_WAIT`.
  With `PANVK_KBASE_JM_NATIVE_FENCE=1`, only this path is used. The vgem worker
  is not started even if `PANVK_KBASE_JM_VGEM_FENCE=1`. Default/off keeps the
  previous 0002/0001 selection.
- `anland/0004-panvk-x11-termux-appdomain-fence.patch` — labels X11 WSI
  `xshmfence` and `sw_shm` memfds with `u:object_r:appdomain_tmpfs:s0` when
  `/dev/mali0` exists and the server is not `Xwayland`, avoiding `LD_PRELOAD`
  `fence.so` for Termux:X11.
- `anland/0005-panvk-kbase-advertise-conformant-1.4.patch` — advertises Vulkan
  `1.4` and `conformanceVersion` (`1.4.1.2` on `v7+`, `1.3.0.0` on `v6`) and
  removes experimental / non-conformant warnings so apps do not reject PanVK.
- `anland/linux-aarch64-cross.ini` — AArch64 glibc cross file (system cross
  toolchain; no NEURAX sysroot needed).
- `anland/build-g52-glibc.sh` — reproducible AArch64 glibc build driver
  (includes `0001`–`0005`, Anland staging, and native/vgem `sync_file` fences).

`muic/0003` is deliberately NOT applied: it is CSF/G720-only (KCPU queues,
`CQS_SET_OPERATION`, `FENCE_WAIT`) and does not apply to JM.

NEURAX debug patches applied: `0002`, `0003`, `0004`, `0006`, `0008`, `0009`
(Kopper/WSI paths, sync-file waiter lifetime, vgem render-node alias).
Skipped: `0001`/`0007` (env-gated diagnostics) and `0005` (CSF-only).

## Build

Host packages: `meson`, `ninja`, `aarch64-linux-gnu-{gcc,g++,ar,strip}`,
`wayland-scanner`, `pkg-config`, aarch64 glibc headers/libs.

Host tools (`mesa_clc`, `panfrost_compile`, `vtn_bindgen2`) are needed for
`-Dmesa-clc=system -Dprecomp-compiler=system`. Build them with:

```sh
PANVK_BUILD_ROOT=/home/ubuntu/panvk-driver-builds/jmnative
scripts/bootstrap-host-tools.sh --mesa "$PANVK_BUILD_ROOT/mesa" --out "$PANVK_BUILD_ROOT/host-tools"
```

```sh
chmod +x anland/build-g52-glibc.sh
PANVK_BUILD_ROOT=/home/ubuntu/panvk-driver-builds/jmnative PANVK_JOBS=2 ./anland/build-g52-glibc.sh
```

Outputs:

```text
/home/ubuntu/panvk-driver-builds/jmnative/out/libvulkan_panfrost.so
/home/ubuntu/panvk-driver-builds/jmnative/out/panvk-g52.json
/home/ubuntu/panvk-driver-builds/jmnative/out/SHA256SUMS
```

## Device install (container, Fedora 45 aarch64)

For the current ICD:

```sh
install -Dm755 libvulkan_panfrost.so /opt/panvk-anland/libvulkan_panfrost.so
install -Dm644 panvk-g52.json /opt/panvk-anland/panvk-g52.json
```

For the vgem ICD:

```sh
install -Dm755 libvulkan_panfrost.so /opt/panvk-anland-vgem/libvulkan_panfrost.so
install -Dm644 panvk-g52.json /opt/panvk-anland-vgem/panvk-g52.json
```

niri env for the vgem ICD:

```
ANLAND_PANVK_ICD=/opt/panvk-anland-vgem/libvulkan_panfrost.so
VK_DRIVER_FILES=/opt/panvk-anland-vgem/panvk-g52.json
PANVK_KBASE_DRM_NODE=/dev/dri/renderD128
PANVK_KBASE_ANLAND_STAGING=1
PANVK_KBASE_JM_VGEM_FENCE=1
```

niri env for the native JM fence ICD:

```
ANLAND_PANVK_ICD=/opt/panvk-anland/libvulkan_panfrost.so
VK_DRIVER_FILES=/opt/panvk-anland/panvk-g52.json
PANVK_KBASE_DRM_NODE=/dev/dri/renderD128
PANVK_KBASE_ANLAND_STAGING=1
PANVK_KBASE_JM_NATIVE_FENCE=1
```

The rebuilt `vgem.ko` must be loaded manually after boot for the vgem path only.
