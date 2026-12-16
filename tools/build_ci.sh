#!/usr/bin/env bash
# The CI's builds for the APK (.github/workflows/android.yml), in the development image:
#   android-arm64-game, android-x64-game  the game and the phone's dwx, with the machine's NDK
#       (ANDROID_NDK_HOME) mounted read-only at the same path; <out> gets apps/game/libdwe-game.so
#       and apps/dwx/dwx, laid out as packages/tooling/stage_android_game.sh reads a build folder
#   linux-dwx  a dwx for this machine, which cooks the team's packs into <out>/packs
#
# Usage: packages/tooling/android/build_ci.sh <preset> <out folder> [--configure-only]
#   --configure-only  only cmake's configure, as ci.yml's android-configure job runs it
# Environment: DWE_CACHE_DIR and DWE_CCACHE_DIR (host folders for the vcpkg binary cache and the
# compiler cache), DWE_IMAGE (default dwe-dev).
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
preset="${1:?usage: build_ci.sh <preset> <out folder>}"
out="${2:?usage: build_ci.sh <preset> <out folder>}"
configure_only="${3:-}"
[[ -z "$configure_only" || "$configure_only" == --configure-only ]] || {
  echo "usage: build_ci.sh <preset> <out folder> [--configure-only]" >&2
  exit 2
}
cache="${DWE_CACHE_DIR:-$root/build/android-cache/vcpkg}"
ccache="${DWE_CCACHE_DIR:-$root/build/android-cache/ccache}"
mkdir -p "$cache" "$ccache" "$out"
out="$(cd "$out" && pwd)"

ndk_args=()
case "$preset" in
  android-*-game)
    ndk="${ANDROID_NDK_HOME:?set ANDROID_NDK_HOME to the NDK}"
    ndk_args=(-e ANDROID_NDK_HOME="$ndk" -v "$ndk:$ndk:ro")
    targets="game dwx_cli"
    after="mkdir -p '$out/apps/game' '$out/apps/dwx'
      cp 'build/$preset/apps/game/libdwe-game.so' '$out/apps/game/'
      cp 'build/$preset/apps/dwx/dwx' '$out/apps/dwx/'"
    ;;
  linux-dwx)
    targets="dwx_cli"
    after="source packages/tooling/android/lib.sh
      cook_team_packs_into '$out/packs' 'build/$preset/apps/dwx/dwx'"
    ;;
  *)
    echo "build_ci: no CI build for the preset $preset" >&2
    exit 2
    ;;
esac

build="cmake --build --preset '$preset' --target $targets
    $after"
[[ -z "$configure_only" ]] || build=true

fetch_source="$root/packages/tooling/ci/fetch_source.sh"
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp/home "${ndk_args[@]}" \
  -e VCPKG_DOWNLOADS=/cache/vcpkg/downloads \
  -e X_VCPKG_ASSET_SOURCES="x-script,$fetch_source {url} {sha512} {dst}" \
  -e CCACHE_DIR=/cache/ccache -e CCACHE_MAXSIZE="${DWE_CCACHE_SIZE:-1G}" \
  -e CCACHE_BASEDIR="$root" -e CCACHE_NOHASHDIR=true \
  -v "$root:$root" -w "$root" -v "$out:$out" -v "$cache:/cache/vcpkg" -v "$ccache:/cache/ccache" \
  "${DWE_IMAGE:-dwe-dev}" \
  bash -c "set -e; cmake --preset '$preset'
    $build"
find "$out" -type f -exec ls -l {} +
