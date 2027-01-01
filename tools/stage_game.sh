#!/usr/bin/env bash
set -euo pipefail

# Stages the game into the launcher's Gradle project for one ABI: the engine's library and the
# phone's dwx of an Android build (stripped), the probe (probe/), the extractor version, the team's
# packs, cooked here with a dwx that runs on this machine (DWE_DWX) or already cooked
# (DWE_TEAM_PACKS, a folder of .pak files), and the game's Java (game-java/), which must match the
# library.
#
# Usage: tools/stage_game.sh [<build folder> [<abi>]]
# DWE_ANDROID_STAGE names another folder to stage into (jniLibs/, assets/ and game-java/ there), as
# build.yml does for the game bundle the dw-launcher repository builds its APKs around.

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

readonly TEAM_PACKS_DIR="$ANDROID_MAIN_DIR/assets/packs"

build="${1:-$ANDROID_BUILD}"
abi="${2:-$ANDROID_ABI}"
library="$(game_library "$build")"
[[ -f "$library" ]] || fail "$library is missing: build the game of an Android preset first"
phone="$(phone_dwx "$build")"
[[ -f "$phone" ]] || fail "$phone (the phone's dwx) is missing: build dwx_cli of the same preset"
cooked="${DWE_TEAM_PACKS:-}"
dwx="${DWE_DWX:-}"
[[ -n "$cooked" || -x "$dwx" ]] || fail "DWE_DWX must name a dwx that runs on this machine" \
  "(tools/configure.sh linux-dwx, then build its dwx_cli), or DWE_TEAM_PACKS a folder of cooked packs"
sdk="$(find_sdk)"
ndk="$(require_ndk "$sdk")"

say "libraries ($abi)"
libs="$ANDROID_MAIN_DIR/jniLibs/$abi"
strip_into "$ndk" "$library" "$libs/libdwe-game.so"
strip_into "$ndk" "$phone" "$libs/libdwx.so"
compile_probe_into "$ndk" "$abi" "$libs/libdwe-probe.so"
du -h "$libs/libdwe-game.so" "$libs/libdwx.so" "$libs/libdwe-probe.so"
ndk_readelf=("$ndk"/toolchains/llvm/prebuilt/*/bin/llvm-readelf*)
READELF="${ndk_readelf[0]}" "$ANDROID_ROOT/tools/check_pages.sh" "$libs"/*.so

version="$(extractor_version)"
[[ -n "$version" ]] || fail "no extractor version in $EXTRACTOR_VERSION_HEADER"
mkdir -p "$ANDROID_MAIN_DIR/assets"
echo "$version" >"$ANDROID_MAIN_DIR/assets/EXTRACTOR_VERSION"
echo "extractor version $version"

say "team packs"
if [[ -n "$cooked" ]]; then
  packs=("$cooked"/*.pak)
  [[ -f "$cooked/game.pak" ]] || fail "$cooked has no game.pak"
  rm -rf "$TEAM_PACKS_DIR"
  mkdir -p "$TEAM_PACKS_DIR"
  cp "${packs[@]}" "$TEAM_PACKS_DIR/"
else
  cook_team_packs_into "$TEAM_PACKS_DIR" "$dwx"
fi
[[ -f "$TEAM_PACKS_DIR/ui_modern.pak" ]] || fail "no pack of the second interface in $TEAM_PACKS_DIR"
second="$(second_ui)"
cp "$second/UI_ADDONS" "$ANDROID_MAIN_DIR/assets/UI_ADDONS"
mkdir -p "$ANDROID_MAIN_DIR/assets/licenses/orion"
cp "$second/build/orion/aarch64-linux-android/licenses.txt" "$ANDROID_MAIN_DIR/assets/licenses/orion/library.txt"
cp "$second/build/screens-licenses.txt" "$ANDROID_MAIN_DIR/assets/licenses/orion/screens.txt"
staged=("$TEAM_PACKS_DIR"/*)
echo "packs: ${staged[*]##*/}"

say "game java"
stage_java_into "$ANDROID_MAIN_DIR/game-java"
find "$ANDROID_MAIN_DIR/game-java" -name '*.java' | wc -l | xargs echo "java files:"
