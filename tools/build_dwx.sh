#!/usr/bin/env bash
# Builds dwx for the Android launcher (docs/architecture/android.md) in the development image, with
# the NDK of the machine (ANDROID_NDK_HOME) mounted read-only at the same path, and writes it as the
# APK names it: <out>/libdwx.so.
#
# Usage: scripts/android/build_dwx.sh <android-arm64-dwx|android-x64-dwx> <out folder>
# Environment: ANDROID_NDK_HOME (required), DWE_CACHE_DIR and DWE_CCACHE_DIR (host folders for the
# vcpkg binary cache and the compiler cache), DWE_IMAGE (default dwe-dev).
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
preset="${1:?usage: build_dwx.sh <preset> <out folder>}"
out="${2:?usage: build_dwx.sh <preset> <out folder>}"
ndk="${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME to the NDK}"
cache="${DWE_CACHE_DIR:-$root/build/android-cache/vcpkg}"
ccache="${DWE_CCACHE_DIR:-$root/build/android-cache/ccache}"
mkdir -p "$cache" "$ccache" "$out"

docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp/home \
  -e ANDROID_NDK_HOME="$ndk" -v "$ndk:$ndk:ro" \
  -e VCPKG_DOWNLOADS=/cache/vcpkg/downloads \
  -e X_VCPKG_ASSET_SOURCES="x-script,$root/scripts/ci/fetch_source.sh {url} {sha512} {dst}" \
  -e CCACHE_DIR=/cache/ccache -e CCACHE_MAXSIZE="${DWE_CCACHE_SIZE:-1G}" \
  -e CCACHE_BASEDIR="$root" -e CCACHE_NOHASHDIR=true \
  -v "$root:$root" -w "$root" -v "$cache:/cache/vcpkg" -v "$ccache:/cache/ccache" \
  "${DWE_IMAGE:-dwe-dev}" \
  bash -c "cmake --preset '$preset' && cmake --build --preset '$preset' --target dwx_cli"

cp "$root/build/$preset/apps/dwx/dwx" "$out/libdwx.so"
"$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" --strip-unneeded "$out/libdwx.so"
file "$out/libdwx.so" || true
ls -l "$out"
