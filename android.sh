#!/usr/bin/env bash
set -euo pipefail
unset MSYS_NO_PATHCONV

android_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/android" && pwd)"
# shellcheck source=android/doctor.sh
source "$android_dir/doctor.sh"
# shellcheck source=android/build.sh
source "$android_dir/build.sh"
# shellcheck source=android/package.sh
source "$android_dir/package.sh"
# shellcheck source=android/device.sh
source "$android_dir/device.sh"

usage() {
  cat <<'USAGE'
Usage: packages/tooling/android.sh [command] [options]

Commands:
  doctor   check the tools (SDK, NDK, JDK, cmake, dwx, adb, cargo, Tauri CLI); builds nothing
  build    compile libdwe-game.so and the phone's dwx
  package  stage the engine's pieces and build the APK, checked against its inputs
  install  install the APK over the app on the phone (its files stay)
  run      start the app on the phone and say whether it is alive
  log      the app's own lines of the phone's log
  all      build + package + install + run (the default)

Options:
  --serial <id>  the device (also ANDROID_SERIAL); needed only when more than one is connected
  --no-run       with all/install: do not start the app
  --dwx <path>   a dwx that runs on this machine (also DWE_DWX)
  -h, --help     this help

Details: apps/docs/architecture/android.md
USAGE
}

need_value() {
  (($2 >= 2)) || {
    echo "$1 needs a value (see --help)" >&2
    exit 2
  }
}

command_name=all
run_after=1
for arg in "$@"; do
  if [[ "$arg" == -h || "$arg" == --help ]]; then
    usage
    exit 0
  fi
done
while (($#)); do
  case "$1" in
    doctor | build | package | install | run | log | all)
      command_name="$1"
      shift
      ;;
    --serial)
      need_value "$1" $#
      serial="$2"
      shift 2
      ;;
    --no-run)
      run_after=0
      shift
      ;;
    --dwx)
      need_value "$1" $#
      export DWE_DWX="$2"
      shift 2
      ;;
    *)
      echo "unknown option or command: $1 (see --help)" >&2
      exit 2
      ;;
  esac
done

run_if_asked() {
  if ((run_after)); then
    run_app
  fi
}

case "$command_name" in
  doctor) doctor ;;
  build)
    take_build_lock
    build_game
    ;;
  package)
    take_build_lock
    package_apk
    ;;
  install)
    install_apk
    run_if_asked
    ;;
  run) run_app ;;
  log) show_log ;;
  all)
    take_build_lock
    build_game
    package_apk
    install_apk
    run_if_asked
    ;;
  *) ;;
esac
