# shellcheck shell=bash

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

readonly BUILD_TARGETS=(game dwx_cli)

build_game() {
  local sdk ndk library dwx
  sdk="$(require_sdk)"
  ndk="$(require_ndk "$sdk")"
  library="$(game_library "$ANDROID_BUILD")"
  dwx="$(phone_dwx "$ANDROID_BUILD")"
  say "build ($ANDROID_PRESET, NDK $(basename "$ndk"))"
  export DWE_ANDROID_NDK ANDROID_NDK_HOME
  DWE_ANDROID_NDK="$(winpath "$ndk")"
  ANDROID_NDK_HOME="$DWE_ANDROID_NDK"
  [[ -f "$ANDROID_BUILD/CMakeCache.txt" ]] || "$ANDROID_ROOT/tools/configure.sh" "$ANDROID_PRESET" \
    || fail "configuring the engine failed"
  cmake --build "$ANDROID_BUILD" --target "${BUILD_TARGETS[@]}" \
    || fail "the build failed (the APK was NOT touched)"
  [[ -f "$library" ]] || fail "$library was not produced"
  [[ -f "$dwx" ]] || fail "$dwx (the phone's dwx) was not produced"
  echo "library: $library ($(file_time "$library"))"
}
