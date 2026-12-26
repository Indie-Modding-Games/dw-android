#!/usr/bin/env bash
# Starts and stops one emulator without a window.
#
# Usage: tools/emulator/avd.sh start <api> <4k|16k> <gpu mode> <out folder> [<port>]
#        tools/emulator/avd.sh stop <out folder>
# start installs what is missing with sdkmanager (it downloads: the image is about 1.5 GB), creates
# the virtual device under <out folder>, waits until Android has started and prints its serial.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib.sh
source "$here/../lib.sh"
# shellcheck source=profiles.sh
source "$here/profiles.sh"
# shellcheck source=adb.sh
source "$here/adb.sh"

readonly BOOT_SECONDS=420
readonly BOOT_CALL_SECONDS=10
readonly EMULATOR_MEMORY_MB=4096
readonly EMULATOR_CORES=4
# Android takes from `wm size` at most three times the longest side of the device's own screen, and
# the emulator's default is 320x640: every screen of profiles.sh was cut at 1920.
readonly EMULATOR_WIDTH=720
readonly EMULATOR_HEIGHT=1280

action="${1:?usage: avd.sh start|stop ...}"

stop_emulator() {
  local out="$1" pid
  [[ -f "$out/emulator.pid" ]] || return 0
  pid="$(<"$out/emulator.pid")"
  kill "$pid" 2>/dev/null || true
  for _ in $(seq 20); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  kill -9 "$pid" 2>/dev/null || true
  rm -f "$out/emulator.pid"
  rm -rf "$out/avd"
}

start_emulator() {
  local api="$1" pages="$2" gpu="$3" out="$4" port="$5" sdk image tools serial
  sdk="$(require_sdk)"
  tools="$sdk/cmdline-tools/latest/bin"
  image="$(system_image "$api" "$pages")"
  [[ -w /dev/kvm ]] || fail "/dev/kvm is missing or closed to this user: the emulator would take" \
    "half an hour to start without it"
  if [[ ! -d "$sdk/${image//;//}" || ! -x "$sdk/emulator/emulator" ]]; then
    say "install $image" >&2
    yes 2>/dev/null | "$tools/sdkmanager" --licenses >/dev/null || true
    "$tools/sdkmanager" --install emulator platform-tools "$image" >&2
  fi
  mkdir -p "$out/avd"
  export ANDROID_AVD_HOME="$out/avd"
  echo no | "$tools/avdmanager" create avd --force --name dwe --package "$image" >&2
  {
    echo "hw.ramSize=$EMULATOR_MEMORY_MB"
    echo "hw.cpu.ncore=$EMULATOR_CORES"
    echo "hw.keyboard=yes"
    echo "hw.lcd.width=$EMULATOR_WIDTH"
    echo "hw.lcd.height=$EMULATOR_HEIGHT"
    echo "skin.path=${EMULATOR_WIDTH}x$EMULATOR_HEIGHT"
    echo "disk.dataPartition.size=6G"
  } >>"$out/avd/dwe.avd/config.ini"
  serial="emulator-$port"
  nohup "$sdk/emulator/emulator" -avd dwe -port "$port" -no-window -no-audio -no-boot-anim \
    -no-snapshot -no-metrics -gpu "$gpu" >"$out/emulator.log" 2>&1 &
  echo "$!" >"$out/emulator.pid"
  say "waiting for $serial" >&2
  local end=$((SECONDS + BOOT_SECONDS))
  until [[ "$(adb_for "$BOOT_CALL_SECONDS" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; do
    kill -0 "$(<"$out/emulator.pid")" 2>/dev/null \
      || { tail -n 30 "$out/emulator.log" >&2; fail "the emulator ended"; }
    ((SECONDS < end)) || { tail -n 30 "$out/emulator.log" >&2; fail "Android did not start in $BOOT_SECONDS s"; }
    sleep 2
  done
  echo "$serial"
}

case "$action" in
  start)
    out="${5:?usage: avd.sh start <api> <4k|16k> <gpu mode> <out folder> [<port>]}"
    mkdir -p "$out"
    start_emulator "$2" "$3" "$4" "$(cd "$out" && pwd)" "${6:-5554}"
    ;;
  stop)
    stop_emulator "${2:?usage: avd.sh stop <out folder>}"
    ;;
  *) fail "unknown action $action" ;;
esac
