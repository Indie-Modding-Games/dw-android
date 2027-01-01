# shellcheck shell=bash disable=SC2034

[[ -z "${ANDROID_ROOT:-}" ]] || return 0

ANDROID_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly ANDROID_ROOT
# The engine this builds: the submodule, or another checkout named by DWE_ENGINE_DIR.
ENGINE_ROOT="$(cd "${DWE_ENGINE_DIR:-$ANDROID_ROOT/engine}" && pwd)"
readonly ENGINE_ROOT
readonly ANDROID_ENTRY="android.sh"
readonly ANDROID_PACKAGE="org.indiemoddinggames.dwe"
readonly ANDROID_ACTIVITY="$ANDROID_PACKAGE.MainActivity"
# A developer's build: from Windows the NDK build with Windows host tools, elsewhere the CI's.
if command -v cygpath >/dev/null 2>&1; then
  readonly ANDROID_PRESET="${DWE_ANDROID_PRESET:-android-arm64-release}"
else
  readonly ANDROID_PRESET="${DWE_ANDROID_PRESET:-android-arm64-game}"
fi
readonly ANDROID_ABI="arm64-v8a"
readonly ANDROID_RUST_TARGET="aarch64-linux-android"
readonly ANDROID_BUILD="$ANDROID_ROOT/build/$ANDROID_PRESET"
# The launcher lives in the dw-launcher repository, by default checked out beside this one.
readonly ANDROID_LAUNCHER_DIR="${DWE_LAUNCHER_DIR:-$ANDROID_ROOT/../dw-launcher}/apps/launcher"
readonly ANDROID_GRADLE_APP="$ANDROID_LAUNCHER_DIR/src-tauri/gen/android/app"
# Where tools/stage_game.sh stages the game: the Gradle project, or DWE_ANDROID_STAGE.
readonly ANDROID_MAIN_DIR="${DWE_ANDROID_STAGE:-$ANDROID_GRADLE_APP/src/main}"
readonly ANDROID_APK_DIR="$ANDROID_GRADLE_APP/build/outputs/apk/universal/debug"
readonly ANDROID_TAURI_NPM_BIN="$HOME/.dwe-tools/tauri-cli/node_modules/.bin"
readonly ADB_TLS_SERVICE="_adb-tls-connect"
readonly ANDROID_BUILD_LOCK="$ANDROID_ROOT/build/android.lock"

fail() {
  echo "error: $*" >&2
  exit 1
}

say() { echo "== $*"; }

has() { command -v "$1" >/dev/null 2>&1; }

is_windows() { has cygpath; }

winpath() {
  if is_windows; then cygpath -w "$1"; else echo "$1"; fi
}

unixpath() {
  if is_windows; then cygpath -u "$1" 2>/dev/null || echo "$1"; else echo "$1"; fi
}

file_time() { date -r "$1" '+%F %T'; }

newest() {
  local entries=("$1"/*)
  [[ -e "${entries[0]}" ]] || return 0
  printf '%s\n' "${entries[@]##*/}" | sort -V | tail -n1
}

game_library() { echo "$1/apps/game/libdwe-game.so"; }

phone_dwx() { echo "$1/apps/dwx/dwx"; }

readonly EXTRACTOR_VERSION_HEADER="packages/engine/assets/src/AssetsExtractorVersion.hpp"

extractor_version() {
  sed -n 's/.*ExtractorVersion = \([0-9]*\);.*/\1/p' "$ENGINE_ROOT/$EXTRACTOR_VERSION_HEADER"
}

# The second interface's files: its screens (packs/), UI_ADDONS, which tells the launcher that the game can open
# them, and its licences. They are the same in the archive of every system.
second_ui() { "$ENGINE_ROOT/packages/tooling/package/ui_modern.sh" aarch64-linux-android; }

# Copies the team's and both interfaces' pack folders (those with a pack.yaml) into <folder> and cooks
# them into .pak archives with a dwx that runs on this machine.
cook_team_packs_into() {
  local folder="$1" dwx="$2" pack second
  second="$(second_ui)"
  rm -rf "$folder"
  mkdir -p "$folder"
  for pack in "$ENGINE_ROOT"/packages/content/packs/*/ \
    "$ENGINE_ROOT"/packages/ui_classic/packs/*/ "$second"/packs/*/; do
    [[ ! -f "$pack/pack.yaml" ]] || cp -r "${pack%/}" "$folder/"
  done
  "$ENGINE_ROOT/packages/tooling/package/cook_team_packs.sh" "$folder" "$dwx"
}

# Copies the game's Java (its activities and SDL's Java side) into <folder>/game and <folder>/sdl:
# the Gradle project compiles them next to the launcher's code, and they must match the libraries.
stage_java_into() {
  local folder="$1"
  rm -rf "$folder"
  mkdir -p "$folder"
  cp -r "$ANDROID_ROOT/java/game" "$ANDROID_ROOT/java/sdl" "$folder/"
}

find_sdk() {
  local candidate windows_sdk=""
  [[ -z "${LOCALAPPDATA:-}" ]] || windows_sdk="$(unixpath "$LOCALAPPDATA")/Android/Sdk"
  for candidate in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}" "$windows_sdk" \
    "$HOME/Android/Sdk" "$HOME/Library/Android/sdk"; do
    if [[ -n "$candidate" && -d "$candidate/build-tools" ]]; then
      echo "$candidate"
      return
    fi
  done
}

find_ndk() {
  local sdk="$1" candidate
  for candidate in "${DWE_ANDROID_NDK:-}" "${ANDROID_NDK_HOME:-}"; do
    [[ -n "$candidate" ]] || continue
    candidate="$(unixpath "$candidate")"
    if [[ -d "$candidate/toolchains" ]]; then
      echo "$candidate"
      return
    fi
    echo "warning: the NDK named by the environment is not valid ($candidate has no" \
      "toolchains); using the SDK's newest" >&2
  done
  local version
  version="$(newest "$sdk/ndk")"
  [[ -z "$version" ]] || echo "$sdk/ndk/$version"
}

require_sdk() {
  local sdk
  sdk="$(find_sdk)"
  [[ -n "$sdk" ]] || fail "no Android SDK: set ANDROID_HOME (try: $ANDROID_ENTRY doctor)"
  echo "$sdk"
}

require_ndk() {
  local ndk
  ndk="$(find_ndk "$1")"
  [[ -n "$ndk" ]] || fail "no Android NDK (try: $ANDROID_ENTRY doctor)"
  echo "$ndk"
}

strip_into() {
  local ndk="$1" source="$2" target="$3" tool
  for tool in "$ndk"/toolchains/llvm/prebuilt/*/bin/llvm-strip*; do
    [[ -f "$tool" ]] || continue
    mkdir -p "$(dirname "$target")"
    "$tool" --strip-unneeded -o "$target" "$source" || fail "strip failed for $source"
    return
  done
  fail "no llvm-strip in the NDK ($ndk)"
}

# The minimum Android of the app (dw-launcher's build.gradle.kts and the toolchain's API).
readonly ANDROID_MIN_API=33

# Compiles probe/dwe_probe.c, the program that runs the game's library outside its activity.
compile_probe_into() {
  local ndk="$1" abi="$2" target="$3" triple tool
  case "$abi" in
    arm64-v8a) triple=aarch64 ;;
    x86_64) triple=x86_64 ;;
    *) fail "no probe for the ABI $abi" ;;
  esac
  for tool in "$ndk"/toolchains/llvm/prebuilt/*/bin/clang "$ndk"/toolchains/llvm/prebuilt/*/bin/clang.exe; do
    [[ -f "$tool" ]] || continue
    mkdir -p "$(dirname "$target")"
    "$tool" "--target=$triple-linux-android$ANDROID_MIN_API" -std=c11 -D_GNU_SOURCE -Wall -Wextra -Werror \
      -O2 -fPIE -pie -s -Wl,-z,max-page-size=16384 -o "$target" "$ANDROID_ROOT/probe/dwe_probe.c" -ldl \
      || fail "the probe did not compile for $abi"
    return
  done
  fail "no clang in the NDK ($ndk)"
}

find_dwx() {
  local candidate
  if [[ -n "${DWE_DWX:-}" ]]; then
    echo "$DWE_DWX"
    return
  fi
  for candidate in "$ANDROID_ROOT"/build/*/apps/dwx/dwx.exe "$ANDROID_ROOT"/build/*/apps/dwx/dwx \
    "$ENGINE_ROOT"/build/*/apps/dwx/dwx.exe "$ENGINE_ROOT"/build/*/apps/dwx/dwx; do
    if [[ -f "$candidate" && -x "$candidate" && "$candidate" != */android-* ]]; then
      echo "$candidate"
      return
    fi
  done
}

add_cargo_to_path() {
  local cargo_bin="$HOME/.cargo/bin"
  if [[ -d "$cargo_bin" && ":$PATH:" != *":$cargo_bin:"* ]]; then
    export PATH="$cargo_bin:$PATH"
  fi
}

find_tauri() {
  local candidate
  add_cargo_to_path
  if [[ -n "${DWE_TAURI_CLI:-}" && -e "$DWE_TAURI_CLI" ]]; then
    echo "$DWE_TAURI_CLI"
  elif has cargo-tauri; then
    echo "cargo tauri"
  elif has tauri; then
    echo "tauri"
  else
    for candidate in "$ANDROID_TAURI_NPM_BIN/tauri.cmd" "$ANDROID_TAURI_NPM_BIN/tauri"; do
      if [[ -e "$candidate" ]]; then
        echo "$candidate"
        return
      fi
    done
  fi
}

run_tauri() {
  local -a cli
  read -ra cli <<<"$1"
  shift
  "${cli[@]}" "$@"
}

launcher_apk() {
  local apk found=""
  for apk in "$ANDROID_APK_DIR"/*.apk; do
    [[ -f "$apk" ]] || continue
    [[ -n "$found" && ! "$apk" -nt "$found" ]] || found="$apk"
  done
  [[ -z "$found" ]] || echo "$found"
}

ready_devices() { adb devices | awk 'NR > 1 && $2 == "device" { print $1 }'; }

real_devices() { ready_devices | grep -v "$ADB_TLS_SERVICE" || true; }

take_build_lock() {
  mkdir -p "$(dirname "$ANDROID_BUILD_LOCK")"
  mkdir "$ANDROID_BUILD_LOCK" 2>/dev/null \
    || fail "another Android build seems to be running (remove $ANDROID_BUILD_LOCK if it is not)"
  trap 'rmdir "$ANDROID_BUILD_LOCK" 2>/dev/null || true' EXIT
}
