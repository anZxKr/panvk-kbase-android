#!/bin/sh
# build-android-armv7.sh — Reproducible 32-bit Android (armeabi-v7a) PanVK ICD build.
#
# Uses its own Mesa tree (work/mesa-arm32), deps prefix (work/android-deps-armeabi-v7a),
# build dirs (build/*-arm32 / build/*-armeabi-v7a), and dist dir
# (dist/android-<profile>-armeabi-v7a) so arm64/glibc/anland builds stay untouched.
#
# Source stack (from this repo):
#   1. Mesa 5a07217f               (sources.lock)
#   2. Base patch stack -> p0175   (scripts/prepare-rc5-tree.sh)
#   3. patches/arm32/*.patch       (32-bit Android/Bionic/kbase/WSI fixes)
#
# Usage:
#   ./scripts/build-android-armv7.sh [--profile g52-v7-jm] [--api 29] [--ndk $ANDROID_NDK_ROOT]
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
PROFILE="g52-v7-jm"
API="${ANDROID_API:-29}"
NDK="${ANDROID_NDK_ROOT:-${ANDROID_HOME:-/opt/android-sdk}/ndk}"
JOBS="${PANVK_JOBS:-$(nproc)}"
MESA="${MESA:-$ROOT/work/mesa-arm32}"
WORK_DIR="${WORK_DIR:-$ROOT/work}"
REPREPARE=1

while [ $# -gt 0 ]; do
  case "$1" in
    --profile) PROFILE="$2"; shift 2 ;;
    --api) API="$2"; shift 2 ;;
    --ndk) NDK="$2"; shift 2 ;;
    --jobs) JOBS="$2"; shift 2 ;;
    --mesa) MESA="$2"; shift 2 ;;
    --skip-prepare) REPREPARE=0; shift ;;
    -h|--help)
      sed -n '2,14p' "$0"
      exit 0
      ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

PIN="$(python3 -c "import json; print(json.load(open('$ROOT/sources.lock'))['mesaCommit'])")"
DDIR="${DDIR:-$ROOT/dist/android-$PROFILE-armeabi-v7a}"

cd "$ROOT"

if [ "$REPREPARE" = 1 ]; then
  echo "[1/4] fetch pinned Mesa $PIN -> $MESA"
  if [ ! -d "$MESA/.git" ]; then
    REPO="$(python3 -c "import json; print(json.load(open('$ROOT/sources.lock'))['mesaRepo'])")"
    mkdir -p "$(dirname "$MESA")"
    git clone "$REPO" "$MESA"
  fi
  git -C "$MESA" fetch origin "$PIN" --depth 1
  git -C "$MESA" checkout -q --detach "$PIN"
  git -C "$MESA" reset --hard -q "$PIN"
  git -C "$MESA" clean -fdq

  echo "[2/4] apply base universal stack (prepare-rc5-tree.sh)"
  "$ROOT/scripts/prepare-rc5-tree.sh" --mesa "$MESA"

  echo "[3/4] apply patches/arm32/*"
  for p in "$ROOT"/patches/arm32/*.patch; do
    [ -e "$p" ] || continue
    echo "  APPLY $(basename "$p")"
    if ! VOUT="$(git -C "$MESA" apply --check -v "$p" 2>&1)"; then
      echo "$VOUT" >&2
      echo "ARM32-PATCH-FAIL: $(basename "$p") does not apply cleanly" >&2
      exit 1
    fi
    if echo "$VOUT" | grep -qiE 'offset|fuzz'; then
      echo "$VOUT" | grep -iE 'offset|fuzz|Checking' >&2
      echo "ARM32-PATCH-DRIFT: $(basename "$p") applies only with offset/fuzz" >&2
      exit 1
    fi
    git -C "$MESA" apply "$p"
    git -C "$MESA" add -A
    git -C "$MESA" commit -q --no-verify -m "arm32: $(basename "$p")"
  done
else
  echo "[1-3/4] skipping Mesa prepare (--skip-prepare), using $MESA"
fi

echo "[4/4] cross-build Android armeabi-v7a ICD + static validation"
MESA="$MESA" PANVK_JOBS="$JOBS" DDIR="$DDIR" \
  "$ROOT/scripts/build-android.sh" \
  --profile "$PROFILE" --abi armeabi-v7a --api "$API" --ndk "$NDK"

SO="$DDIR/libvulkan_panfrost.so"
"$ROOT/scripts/validate-binary.sh" --abi android-arm32 "$SO"

cat > "$DDIR/panfrost_icd.armv7a.json" <<'JSON'
{
  "file_format_version": "1.0.0",
  "ICD": {
    "library_path": "./libvulkan_panfrost.so",
    "api_version": "1.4.0"
  }
}
JSON
(cd "$DDIR" && sha256sum libvulkan_panfrost.so panfrost_icd.armv7a.json > SHA256SUMS)
cat "$DDIR/SHA256SUMS"
echo "OK out=$DDIR"
