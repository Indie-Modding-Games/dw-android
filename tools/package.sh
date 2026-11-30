# shellcheck shell=bash

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

readonly EXTRACTOR_VERSION_HEADER="packages/engine/assets/include/dwe/assets/extractor_version.hpp"
readonly GAME_FONTS_DIR="content/packs/game/ui/fonts"
readonly LAUNCHER_FONTS=(noto_sans_regular.ttf noto_sans_bold.ttf noto_sans_license.txt)
readonly LAUNCHER_CARGO_TARGET="$ANDROID_ROOT/build/launcher-android"
readonly APK_INPUTS=(
  "$ANDROID_LAUNCHER_DIR/src-tauri/src"
  "$ANDROID_LAUNCHER_DIR/src-tauri/Cargo.toml"
  "$ANDROID_LAUNCHER_DIR/src-tauri/tauri.conf.json"
  "$ANDROID_LAUNCHER_DIR/src-tauri/tauri.android.conf.json"
  "$ANDROID_GRADLE_APP/src"
  "$ANDROID_LAUNCHER_DIR/ui"
  "$ANDROID_ROOT/android"
  "$ANDROID_ROOT/content/packs"
)

require_package_tools() {
  add_cargo_to_path
  has cargo || fail "cargo is missing: install rustup (try: $ANDROID_ENTRY doctor)"
  rustup target list --installed 2>/dev/null | grep -qx "$ANDROID_RUST_TARGET" \
    || fail "the Rust target is missing: rustup target add $ANDROID_RUST_TARGET"
  has javac || fail "no JDK 17+ on the PATH (javac)"
}

stage_launcher_fonts() {
  local font from target="$ANDROID_LAUNCHER_DIR/ui/fonts"
  mkdir -p "$target"
  for font in "${LAUNCHER_FONTS[@]}"; do
    from="$ANDROID_ROOT/$GAME_FONTS_DIR/$font"
    cmp -s "$from" "$target/$font" || cp "$from" "$target/"
  done
}

stage_launcher_dwx() {
  local ndk="$1" from target version
  from="$(phone_dwx "$ANDROID_BUILD")"
  target="$ANDROID_MAIN_DIR/jniLibs/$ANDROID_ABI/libdwx.so"
  [[ -f "$from" ]] || fail "the phone's dwx is missing ($from): build it first" \
    "('$ANDROID_ENTRY build' compiles the game and dwx_cli)"
  if [[ ! -f "$target" || "$from" -nt "$target" ]]; then
    strip_into "$ndk" "$from" "$target"
  fi
  version="$(sed -n 's/.*ExtractorVersion = \([0-9]*\);.*/\1/p' \
    "$ANDROID_ROOT/$EXTRACTOR_VERSION_HEADER")"
  [[ -n "$version" ]] || fail "no extractor version in $EXTRACTOR_VERSION_HEADER"
  mkdir -p "$ANDROID_MAIN_DIR/assets"
  echo "$version" >"$ANDROID_MAIN_DIR/assets/EXTRACTOR_VERSION"
  echo "libdwx.so $(du -h "$target" | cut -f1), extractor version $version"
}

cert_digest() {
  local sdk="$1" apk="$2" build_tools signer
  build_tools="$sdk/build-tools/$(newest "$sdk/build-tools")"
  signer="$build_tools/apksigner.bat"
  [[ -f "$signer" ]] || signer="$build_tools/apksigner"
  "$signer" verify --print-certs "$(winpath "$apk")" 2>/dev/null \
    | awk -F': ' '/certificate SHA-256 digest/ { print $2; exit }' | tr -d '\r'
}

warn_foreign_dwx() {
  local folder
  folder="$(cd "$(dirname "$1")" && pwd)"
  [[ "$folder" == "$ANDROID_ROOT"/* ]] || echo "warning: this dwx is not from this worktree;" \
    "it must be of the same commit (--dwx to choose)" >&2
}

build_apk() {
  local tauri="$1" sdk="$2" ndk="$3" jdk
  jdk="$(dirname "$(dirname "$(command -v javac)")")"
  (
    [[ ! -e "$tauri" ]] || PATH="$(dirname "$tauri"):$PATH"
    cd "$ANDROID_LAUNCHER_DIR"
    JAVA_HOME="$(winpath "$jdk")"
    ANDROID_HOME="$(winpath "$sdk")"
    ANDROID_SDK_ROOT="$ANDROID_HOME"
    NDK_HOME="$(winpath "$ndk")"
    CARGO_TARGET_DIR="$(winpath "$LAUNCHER_CARGO_TARGET")"
    export JAVA_HOME ANDROID_HOME ANDROID_SDK_ROOT NDK_HOME CARGO_TARGET_DIR
    run_tauri "$tauri" android build --apk --target aarch64 --debug --ci
  ) || fail "the build failed (the APK was NOT touched)"
}

check_apk_fresh() {
  local apk="$1" built_before="$2" written library stale
  written="$(date -r "$apk" +%s)"
  ((written > built_before)) || echo "note: the APK was not rewritten (nothing to rebuild?)"
  library="$(game_library "$ANDROID_BUILD")"
  [[ ! "$library" -nt "$apk" ]] \
    || fail "the APK is older than the engine's library: packaging did not pick it up"
  stale="$(find "${APK_INPUTS[@]}" -type f -newer "$apk" -not -path '*/generated/*' 2>/dev/null \
    | head -n1 || true)"
  [[ -z "$stale" ]] || fail "the APK is older than $stale"
}

package_apk() {
  local sdk ndk tauri dwx library apk built_before=0
  sdk="$(require_sdk)"
  ndk="$(require_ndk "$sdk")"
  require_package_tools
  tauri="$(find_tauri)"
  [[ -n "$tauri" ]] || fail "no Tauri CLI (try: $ANDROID_ENTRY doctor)"
  dwx="$(find_dwx)"
  [[ -n "$dwx" ]] || fail "no host dwx: pass --dwx <path> (a dwx_cli of a host preset)"
  library="$(game_library "$ANDROID_BUILD")"
  [[ -f "$library" ]] || fail "$library is missing: run '$ANDROID_ENTRY build' first"
  say "package (arm64, debug; NDK $(basename "$ndk"); dwx: $dwx)"
  warn_foreign_dwx "$dwx"
  stage_launcher_fonts
  stage_launcher_dwx "$ndk"
  DWE_ANDROID_NDK="$ndk" DWE_DWX="$dwx" bash "$ANDROID_ROOT/scripts/stage_android_game.sh" \
    "$ANDROID_BUILD" || fail "staging the engine failed (the APK was NOT touched)"
  apk="$(launcher_apk)"
  [[ -z "$apk" ]] || built_before="$(date -r "$apk" +%s)"
  build_apk "$tauri" "$sdk" "$ndk"
  apk="$(launcher_apk)"
  [[ -n "$apk" ]] || fail "no APK was produced in $ANDROID_APK_DIR"
  check_apk_fresh "$apk" "$built_before"
  echo "signing key: $(cert_digest "$sdk" "$apk")"
  echo "apk: $apk ($(du -h "$apk" | cut -f1), $(file_time "$apk"))"
}
