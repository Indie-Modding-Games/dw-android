# shellcheck shell=bash

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

readonly DOCTOR_LABEL_WIDTH=12
declare -rA DOCTOR_MISSING=([required]="MISSING" [launcher]="MISSING (launcher only)" [optional]="")
readonly DOCTOR_CHECKS=(
  "SDK|probe_sdk|required|set ANDROID_HOME"
  "NDK|probe_ndk|required|install one in the SDK or set DWE_ANDROID_NDK"
  "JDK|probe_jdk|required|javac (JDK 17+)"
  "cmake|probe_cmake|required|"
  "ninja|probe_ninja|optional|not on PATH (cmake may bring its own)"
  "VCPKG_ROOT|probe_vcpkg|optional|not set (the preset may need it)"
  "dwx (host)|probe_host_dwx|required|pass --dwx, or tools/configure.sh linux-dwx and build its dwx_cli"
  "adb|probe_adb|required|install the SDK's platform-tools"
  "cargo|probe_cargo|launcher|install rustup (https://rustup.rs)"
  "rust target|probe_rust_target|launcher|rustup target add $ANDROID_RUST_TARGET"
  "tauri CLI|probe_tauri|launcher|cargo install tauri-cli --version '^2' --locked, or DWE_TAURI_CLI"
  "library|probe_library|optional|not built yet"
  "apk|probe_apk|optional|not built yet"
)

probe_sdk() {
  local sdk
  sdk="$(find_sdk)"
  [[ -z "$sdk" ]] || echo "$sdk (build-tools $(newest "$sdk/build-tools"))"
}

probe_ndk() {
  local sdk
  sdk="$(find_sdk)"
  [[ -z "$sdk" ]] || find_ndk "$sdk"
}

probe_jdk() { ! has javac || javac -version 2>&1; }

probe_cmake() { ! has cmake || cmake --version | head -n1; }

probe_ninja() { ! has ninja || ninja --version; }

probe_vcpkg() { echo "${VCPKG_ROOT:-}"; }

probe_host_dwx() { find_dwx; }

probe_adb() {
  ! has adb || echo "$(adb version | head -n1) | devices: $(real_devices | tr '\n' ' ')"
}

probe_cargo() { ! has cargo || cargo --version; }

probe_rust_target() {
  ! has rustup || rustup target list --installed 2>/dev/null | grep -x "$ANDROID_RUST_TARGET"
}

probe_tauri() {
  local cli
  cli="$(find_tauri)"
  [[ -z "$cli" ]] || echo "$cli ($(run_tauri "$cli" --version 2>&1 | head -n1))"
}

probe_built() { [[ ! -f "$1" ]] || echo "$1 ($(file_time "$1"))"; }

probe_library() { probe_built "$(game_library "$ANDROID_BUILD")"; }

probe_apk() { probe_built "$(launcher_apk)"; }

missing_text() {
  local prefix="${DOCTOR_MISSING[$1]}" hint="$2"
  if [[ -z "$prefix" ]]; then
    echo "$hint"
  else
    echo "$prefix${hint:+: $hint}"
  fi
}

doctor() {
  local row label probe need hint found status=0
  add_cargo_to_path
  for row in "${DOCTOR_CHECKS[@]}"; do
    IFS='|' read -r label probe need hint <<<"$row"
    found="$("$probe" || true)"
    if [[ -z "$found" ]]; then
      found="$(missing_text "$need" "$hint")"
      [[ "$need" == optional ]] || status=1
    fi
    printf "%-${DOCTOR_LABEL_WIDTH}s%s\n" "$label" "$found"
  done
  return "$status"
}
