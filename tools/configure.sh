#!/usr/bin/env bash
# Configures the engine (the submodule, or DWE_ENGINE_DIR) for one Android build in build/<preset>:
#   android-arm64-game, android-x64-game  the game and the phone's dwx, the NDK's Clang and static
#       libc++ (triplets arm64-android-libcxx, x64-android-libcxx), on Linux
#   android-arm64-release  the same for arm64 from Windows, with Windows host tools
#   linux-dwx  a dwx for this Linux machine (DWE_DWX_ONLY, the manifest vcpkg-dwx/vcpkg.json), which
#       cooks the team's packs
# The engine's own triplets, toolchains and ports are used for everything but Android.
#
# Usage: tools/configure.sh <preset>
# Needs VCPKG_ROOT, and for the Android presets the NDK (ANDROID_NDK_HOME or DWE_ANDROID_NDK).
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
engine="$(cd "${DWE_ENGINE_DIR:-$root/engine}" && pwd)"
preset="${1:?usage: configure.sh <preset>}"
build="$root/build/$preset"
vcpkg="${VCPKG_ROOT:?set VCPKG_ROOT to vcpkg}"
launcher="${DWE_COMPILER_LAUNCHER:-}"
if command -v cygpath >/dev/null 2>&1; then
  root="$(cygpath -m "$root")"
  engine="$(cygpath -m "$engine")"
  build="$(cygpath -m "$build")"
  vcpkg="$(cygpath -m "$vcpkg")"
fi

args=(
  -G Ninja -S "$engine" -B "$build"
  -DCMAKE_TOOLCHAIN_FILE="$vcpkg/scripts/buildsystems/vcpkg.cmake"
  -DCMAKE_C_COMPILER_LAUNCHER="$launcher" -DCMAKE_CXX_COMPILER_LAUNCHER="$launcher"
  -DVCPKG_OVERLAY_PORTS="$engine/vendors/vcpkg-ports"
  -DVCPKG_INSTALLED_DIR="$build/vcpkg_installed"
  -DVCPKG_INSTALL_OPTIONS="--x-buildtrees-root=$build/vcpkg_buildtrees"
  -DBUILD_TESTING=OFF
)
android=(
  -DVCPKG_CHAINLOAD_TOOLCHAIN_FILE="$root/cmake/toolchains/android-ndk-libcxx.cmake"
  -DVCPKG_OVERLAY_TRIPLETS="$root/triplets;$engine/packages/tooling/triplets"
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON
  -DVCPKG_MANIFEST_NO_DEFAULT_FEATURES=ON
)
game=(
  "${android[@]}" -DCMAKE_BUILD_TYPE=Release -DVCPKG_HOST_TRIPLET=x64-linux-libcxx-release -DDWE_PACKAGE=ON
)

# The second interface, already built for the phone (packages/tooling/package/ui_modern.sh).
case "$preset" in
  android-arm64-game)
    orion="$("$engine/packages/tooling/package/ui_modern.sh" aarch64-linux-android)"
    args+=("${game[@]}" -DANDROID_ABI=arm64-v8a -DVCPKG_TARGET_TRIPLET=arm64-android-libcxx
      -DDWE_UI_BACKEND_DIRS="orion=$orion")
    ;;
  android-x64-game)
    orion="$("$engine/packages/tooling/package/ui_modern.sh" x86_64-linux-android)"
    args+=("${game[@]}" -DANDROID_ABI=x86_64 -DVCPKG_TARGET_TRIPLET=x64-android-libcxx
      -DDWE_UI_BACKEND_DIRS="orion=$orion")
    ;;
  android-arm64-release)
    args+=("${android[@]}" -DCMAKE_BUILD_TYPE=RelWithDebInfo -DVCPKG_TARGET_TRIPLET=arm64-android-libcxx
      -DVCPKG_HOST_TRIPLET=x64-windows)
    ;;
  linux-dwx)
    args+=(
      -DVCPKG_CHAINLOAD_TOOLCHAIN_FILE="$engine/packages/tooling/cmake/toolchains/linux-clang-libcxx.cmake"
      -DVCPKG_OVERLAY_TRIPLETS="$engine/packages/tooling/triplets"
      -DCMAKE_BUILD_TYPE=Release -DDWE_DWX_ONLY=ON -DDWE_PACKAGE=ON
      -DVCPKG_MANIFEST_DIR="$root/vcpkg-dwx"
      -DVCPKG_TARGET_TRIPLET=x64-linux-libcxx-release -DVCPKG_HOST_TRIPLET=x64-linux-libcxx-release
    )
    ;;
  *)
    echo "configure: no preset $preset" >&2
    exit 2
    ;;
esac

cmake "${args[@]}"
