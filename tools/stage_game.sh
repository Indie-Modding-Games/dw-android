#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=android/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/android/lib.sh"

readonly TEAM_PACKS_DIR="$ANDROID_MAIN_DIR/assets/packs"

build="${1:-$ANDROID_BUILD}"
library="$(game_library "$build")"
[[ -f "$library" ]] || fail "$library is missing: build the $ANDROID_PRESET preset first"
dwx="${DWE_DWX:-}"
[[ -x "$dwx" ]] || fail "DWE_DWX must name a dwx that runs on this machine" \
  "(build the dwx_cli target of a host preset)"
sdk="$(find_sdk)"
ndk="$(require_ndk "$sdk")"

say "library"
target="$ANDROID_MAIN_DIR/jniLibs/$ANDROID_ABI/libdwe-game.so"
strip_into "$ndk" "$library" "$target"
echo "libdwe-game.so $(du -h "$target" | cut -f1)"

say "team packs"
rm -rf "$TEAM_PACKS_DIR"
mkdir -p "$TEAM_PACKS_DIR"
for pack in "$ANDROID_ROOT"/content/packs/*/; do
  [[ ! -f "$pack/pack.yaml" ]] || cp -r "${pack%/}" "$TEAM_PACKS_DIR/"
done
"$ANDROID_ROOT/scripts/package/cook_team_packs.sh" "$TEAM_PACKS_DIR" "$dwx"
cooked=("$TEAM_PACKS_DIR"/*)
echo "packs: ${cooked[*]##*/}"
