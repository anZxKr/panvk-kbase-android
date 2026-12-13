#!/bin/sh
# build-android.sh — Android/Bionic PanVK (hot-loadable ICD + Android/X11 WSI + AHB + Kbase)
# Usage: ./scripts/build-android.sh --profile g615-v11-csf [--abi arm64-v8a|armeabi-v7a] [--api 29] [--ndk $ANDROID_NDK_ROOT]
# Default API 29: bionic's <threads.h> then inlines call_once & co. (libc
# exports them only from API 30), so the ICD loads on Android 10.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROFILE=""; ABI="${ANDROID_ABI:-arm64-v8a}"; API="${ANDROID_API:-29}"; NDK="${ANDROID_NDK_ROOT:-${ANDROID_HOME:-/opt/android-sdk}/ndk}"
while [ $# -gt 0 ]; do case "$1" in
  --profile) PROFILE="$2"; shift 2;; --abi) ABI="$2"; shift 2;; --api) API="$2"; shift 2;; --ndk) NDK="$2"; shift 2;; *) echo "unknown $1" >&2; exit 2;; esac; done
[ -n "$PROFILE" ] || { echo "--profile required" >&2; exit 2; }
case "$ABI" in
  arm64-v8a)
    CROSS_INI="$ROOT/meson/android-aarch64.ini"
    TRIPLE_PAT="aarch64-linux-android[0-9]*-clang"
    CC_TRIPLE="aarch64-linux-android$API-clang"
    BDIR_DEFAULT="$ROOT/build/android-bionic"
    DDIR_DEFAULT="$ROOT/dist/android-$PROFILE"
    DEPS_PREFIX="$ROOT/work/android-deps"
    ;;
  armeabi-v7a)
    CROSS_INI="$ROOT/meson/android-armeabi-v7a.ini"
    TRIPLE_PAT="armv7a-linux-androideabi[0-9]*-clang"
    CC_TRIPLE="armv7a-linux-androideabi$API-clang"
    BDIR_DEFAULT="$ROOT/build/android-bionic-armeabi-v7a"
    DDIR_DEFAULT="$ROOT/dist/android-$PROFILE-armeabi-v7a"
    DEPS_PREFIX="$ROOT/work/android-deps-armeabi-v7a"
    ;;
  *) echo "unsupported --abi $ABI (use arm64-v8a or armeabi-v7a)" >&2; exit 2;;
esac
NDK_BIN="$(ls -d "$NDK"/*/toolchains/llvm/prebuilt/linux-$(uname -m)/bin 2>/dev/null | sort -V | tail -n1)"
if [ -z "$NDK_BIN" ]; then NDK_BIN="$(ls -d "$NDK"/toolchains/llvm/prebuilt/linux-$(uname -m)/bin 2>/dev/null | head -n1)"; fi
# Community aarch64 NDKs (e.g. HomuHomu833 r30) name the host dir linux-arm64 instead of linux-aarch64.
if [ -z "$NDK_BIN" ] && [ "$(uname -m)" = aarch64 ]; then NDK_BIN="$(ls -d "$NDK"/toolchains/llvm/prebuilt/linux-arm64/bin 2>/dev/null | head -n1)"; fi
[ -n "$NDK_BIN" ] || { echo "NDK toolchain not found under $NDK" >&2; exit 1; }
MESA="${MESA:-$ROOT/work/mesa}"; BDIR="${BDIR:-$BDIR_DEFAULT}"; DDIR="${DDIR:-$DDIR_DEFAULT}"
if [ -z "${HOST_TOOLS:-}" ]; then
  n="$(basename "$MESA")"
  HT="$ROOT/build/host-tools${n#mesa}"
  if [ -f "$HT/build.ninja" ] || [ ! -x "$HT/bin/mesa_clc" ]; then
    "$ROOT/scripts/bootstrap-host-tools.sh" --mesa "$MESA" --out "$HT" >&2
  fi
  HOST_TOOLS="$HT/bin"
fi
export PATH="$HOST_TOOLS:$NDK_BIN:$PATH"
mkdir -p "$BDIR"
sed "s/$TRIPLE_PAT/$CC_TRIPLE/g" "$CROSS_INI" > "$BDIR.cross.ini"
# Pin target pkg-config to our NDK-built deps prefix so host /usr/lib .pc
# files (zlib, libudev, ...) can never leak host paths into the link.
DEPS_PCDIR="$DEPS_PREFIX/lib/pkgconfig"
[ -f "$DEPS_PCDIR/libdrm.pc" ] || "$ROOT/scripts/build-android-deps.sh" --abi "$ABI" --api "$API" --ndk "$NDK" --out "$DEPS_PREFIX" >&2
# X11 WSI: headers + pkg-config only, libxcb & co. are dlopened at runtime (csf-v11/083).
X11_PCDIR="$ROOT/work/android-deps-x11/lib/pkgconfig"
[ -f "$X11_PCDIR/xcb.pc" ] || "$ROOT/scripts/prepare-x11-headers.sh" "$ROOT/work/android-deps-x11" >&2
if [ -d "$DEPS_PCDIR" ]; then
  python3 - "$BDIR.cross.ini" "$DEPS_PCDIR" "$X11_PCDIR" <<'EOF'
import sys
p, d, x = sys.argv[1], sys.argv[2], sys.argv[3]
t = open(p).read()
line = f"pkg_config_libdir = ['{d}', '{x}']\n"
assert '[properties]' in t
t = t.replace('[properties]', '[properties]\n' + line, 1)
open(p, 'w').write(t)
EOF
fi
export PKG_CONFIG_PATH="$DEPS_PCDIR:${PKG_CONFIG_PATH:-}"
mkdir -p "$DDIR"
# Legacy opt-in: PANVK_KBASE_RELEASE=<name> sets the release string reported in driverInfo on trees up to
# rc5g-114 (patch csf-v11/099: "PanVK-kbase <name> (Mesa ...)"). Trees with jm-v7-wip 0120 report
# driverInfo like upstream Mesa ("Mesa <VERSION> (git-<sha>)") and ignore the define.
if [ -n "${PANVK_KBASE_RELEASE:-}" ]; then
  python3 - "$BDIR.cross.ini" "$PANVK_KBASE_RELEASE" <<'EOF'
import re, sys
p, rel = sys.argv[1], sys.argv[2]
t = open(p).read()
arg = f"-DPANVK_KBASE_RELEASE=\"{rel}\""
if '[built-in options]' in t:
    t = re.sub(r"^(c_args\s*=\s*\[)([^\]]*)\]", lambda m: f"{m.group(1)}{m.group(2)}{', ' if m.group(2).strip() else ''}{repr(arg)}]", t, flags=re.M)
    t = re.sub(r"^(cpp_args\s*=\s*\[)([^\]]*)\]", lambda m: f"{m.group(1)}{m.group(2)}{', ' if m.group(2).strip() else ''}{repr(arg)}]", t, flags=re.M)
else:
    t += f"\n[built-in options]\nc_args = [{repr(arg)}]\ncpp_args = [{repr(arg)}]\n"
open(p, 'w').write(t)
EOF
fi
# Host codegen tools (mesa_clc, vtn_bindgen2, panfrost_compile) must come from a native build:
# default is derived from MESA (see bootstrap-host-tools.sh) and HOST_TOOLS overrides it.
# A reconfigure does not re-read the cross file, so a changed release string would be
# silently ignored: record it in the BDIR and wipe the BDIR when it differs.
REL_NOW="${PANVK_KBASE_RELEASE:-}"
if [ -f "$BDIR/build.ninja" ]; then
  REL_OLD="$(cat "$BDIR/.panvk_release" 2>/dev/null || true)"
  if [ "$REL_OLD" != "$REL_NOW" ]; then
    echo "release string changed ('$REL_OLD' -> '$REL_NOW'): wiping $BDIR" >&2
    rm -rf "$BDIR"; mkdir -p "$BDIR"
  fi
fi
printf '%s' "$REL_NOW" > "$BDIR/.panvk_release"
LOG="$BDIR.log"; RECONF=""; [ -f "$BDIR/build.ninja" ] && RECONF="--reconfigure"
meson setup $RECONF "$BDIR" "$MESA" --cross-file "$BDIR.cross.ini" \
  -Dbuildtype=release -Dplatforms=android,x11 -Dandroid-stub=true -Dandroid-strict=false \
  -Dgallium-drivers= -Dvulkan-drivers=panfrost -Dpanfrost-kmds=kbase \
  -Dmesa-clc=system -Dprecomp-compiler=system -Dxlib-lease=disabled \
  -Degl=disabled -Dgles1=disabled -Dgles2=disabled -Dopengl=false \
  -Dglx=disabled -Dgbm=disabled -Dlibunwind=disabled -Dzstd=disabled \
  -Dcpp_link_args=-static-libstdc++ >"$LOG" 2>&1 || { tail -n 20 "$LOG"; echo "BUILD-FAIL: meson setup (log $LOG)" >&2; exit 1; }
ninja -j"${PANVK_JOBS:-$(nproc)}" -C "$BDIR" >>"$LOG" 2>&1 || { tail -n 20 "$LOG"; echo "BUILD-FAIL: ninja (log $LOG)" >&2; exit 1; }
SO="$(find "$BDIR" -name libvulkan_panfrost.so | head -n1)"
[ -n "$SO" ] || { echo "BUILD-FAIL: libvulkan_panfrost.so not produced" >&2; exit 1; }
cp "$SO" "$DDIR/"
"$NDK_BIN/llvm-strip" "$DDIR/libvulkan_panfrost.so" || { echo "BUILD-FAIL: llvm-strip" >&2; exit 1; }
echo "OK profile=$PROFILE so=$DDIR/libvulkan_panfrost.so"
