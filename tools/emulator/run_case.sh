#!/usr/bin/env bash
# Tries an APK on one started emulator with one screen, and leaves what it saw in a folder: shots,
# the log and result.json.
#
# Usage: tools/emulator/run_case.sh <serial> <profile> <apk> <out folder> [<probe>]
#        tools/emulator/run_case.sh --refused <serial> <apk> <out folder>
# The second form checks that an Android older than the app's minimum refuses the APK. <probe> is the
# x86_64 probe (compile_probe_into) for an APK that does not carry one.
# Nothing of the original game is used: the engine starts with its own test scene and interface demo.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib.sh
source "$here/../lib.sh"
# shellcheck source=profiles.sh
source "$here/profiles.sh"

readonly GAME_ACTIVITY="$ANDROID_PACKAGE/$ANDROID_PACKAGE.DweActivity"
readonly GAME_ARGS_EXTRA="org.indiemoddinggames.dwe.extra.ARGS"
readonly GAME_PROCESS="$ANDROID_PACKAGE:game"
readonly PROBE_FOLDER=/data/local/tmp/dwe-probe
readonly SCENE_SECONDS=15
readonly RESUME_SECONDS=6
readonly PROBE_SECONDS=60

refused=false
if [[ "${1:-}" == --refused ]]; then
  refused=true
  shift
fi
serial="${1:?see the usage in this file}"
if $refused; then
  profile=""
  apk="${2:?no APK}"
  out="${3:?no out folder}"
  probe=""
else
  profile="${2:?no profile}"
  apk="${3:?no APK}"
  out="${4:?no out folder}"
  probe="${5:-}"
fi
mkdir -p "$out"

declare -A result=()
failures=0

adbs() { adb -s "$serial" "$@"; }
note() { result["$1"]="$2"; echo "$1: $2"; }
wrong() {
  note "$1" "FAILED: $2"
  failures=$((failures + 1))
}
shot() { adbs exec-out screencap -p >"$out/$1.png" || true; }
alive() { [[ -n "$(adbs shell pidof "$1" | tr -d '\r')" ]]; }

# shellcheck disable=SC2317,SC2329
write_result() {
  local key
  for key in "${!result[@]}"; do printf '%s\t%s\n' "$key" "${result[$key]}"; done \
    | python3 -c 'import json, sys
rows = (line.rstrip("\n").split("\t", 1) for line in sys.stdin)
json.dump(dict(sorted(rows)), open(sys.argv[1], "w"), indent=2)' "$out/result.json"
}

# shellcheck disable=SC2317,SC2329
finish() {
  adbs logcat -d >"$out/logcat.txt" 2>/dev/null || true
  write_result
}
trap finish EXIT

check_refused() {
  local answer
  answer="$(adbs install -r "$apk" 2>&1 || true)"
  if [[ "$answer" == *INSTALL_FAILED_OLDER_SDK* ]]; then
    note install "refused, as expected (INSTALL_FAILED_OLDER_SDK)"
  else
    wrong install "expected INSTALL_FAILED_OLDER_SDK, got: $(tail -n1 <<<"$answer")"
  fi
}

set_screen() {
  local width height density
  read -r width height density <<<"$1"
  adbs shell wm size "${width}x$height"
  adbs shell wm density "$density"
}

prepare() {
  local scale
  adbs root >/dev/null
  adbs wait-for-device
  for scale in window_animation_scale transition_animation_scale animator_duration_scale; do
    adbs shell settings put global "$scale" 0
  done
  # Android's "full screen" bubble would cover the first shot of the game.
  adbs shell settings put secure immersive_mode_confirmations confirmed
  adbs shell svc power stayon true
  adbs shell wm dismiss-keyguard
  adbs logcat -c || true
}

install_app() {
  local answer
  answer="$(adbs install -r -g "$apk" 2>&1)" || { wrong install "$(tail -n1 <<<"$answer")"; return 1; }
  note install ok
}

tour_launcher() {
  local prefix="$1" answer
  adbs shell am start -W -n "$ANDROID_PACKAGE/$ANDROID_ACTIVITY" >/dev/null
  if answer="$(node "$here/launcher_tour.mjs" "$serial" "$ANDROID_PACKAGE" "$out" "$prefix" 2>&1)"; then
    note "$prefix" "$answer"
  else
    shot "$prefix-failed"
    wrong "$prefix" "$(tail -n1 <<<"$answer")"
  fi
  alive "$ANDROID_PACKAGE" || wrong "$prefix-alive" "the launcher is not running"
}

# The engine's own answer about this device's GPU, as the launcher asks for it.
check_gpu() {
  local libraries answer carried=true
  libraries="$(adbs shell pm path "$ANDROID_PACKAGE" | tr -d '\r' | sed -n 's/^package:\(.*\)\/base.apk$/\1/p')/lib/x86_64"
  adbs shell "rm -rf $PROBE_FOLDER; mkdir -p $PROBE_FOLDER; cp $libraries/*.so $PROBE_FOLDER/"
  if ! adbs shell "test -f $PROBE_FOLDER/libdwe-probe.so"; then
    carried=false
    if [[ -z "$probe" ]]; then
      note gpu "not asked: the APK has no probe and none was given"
      return
    fi
    adbs push "$probe" "$PROBE_FOLDER/libdwe-probe.so" >/dev/null
  fi
  adbs shell "chmod 755 $PROBE_FOLDER/*; timeout $PROBE_SECONDS $PROBE_FOLDER/libdwe-probe.so --check-system" \
    >"$out/check-system.txt" 2>&1 || true
  answer="$(sed -n 's/^result=//p' "$out/check-system.txt" | tr -d '\r' | head -n1)"
  if [[ -n "$answer" ]]; then
    note gpu "$answer"
  else
    wrong gpu "the engine gave no answer: $(tail -n1 "$out/check-system.txt")"
    return
  fi
  # A launcher that carries the probe asks the engine too, so the two have to agree.
  if $carried && [[ "$answer" != ok && "${result[launcher]}" != *"graphics blocked"* ]]; then
    wrong launcher-gpu "the engine says $answer and the launcher does not"
  fi
}

start_game() {
  local name="$1" args="$2"
  adbs shell am force-stop "$ANDROID_PACKAGE"
  # The activity is private to the app: only root may start it from here.
  adbs shell am start -W -n "$GAME_ACTIVITY" --esa "$GAME_ARGS_EXTRA" "$args" >"$out/$name-start.txt" 2>&1 || true
  sleep "$SCENE_SECONDS"
  shot "$name"
  if [[ "${result[gpu]:-}" != ok ]]; then
    note "$name" "not required (the GPU check was not ok)"
    return
  fi
  alive "$GAME_PROCESS" || { wrong "$name" "the game is not running"; return; }
  # Home destroys the game's surface; coming back has to make another.
  adbs shell input keyevent KEYCODE_HOME
  sleep 2
  adbs shell am start -n "$GAME_ACTIVITY" >/dev/null 2>&1 || true
  sleep "$RESUME_SECONDS"
  shot "$name-resumed"
  if alive "$GAME_PROCESS"; then
    note "$name" "running, and after going home and back"
  else
    wrong "$name" "it ended after going home and back"
  fi
}

fold_and_unfold() {
  local open="$1" shut="$2" density="$3"
  set_screen "$shut $density"
  sleep 3
  shot launcher-shut
  set_screen "$open $density"
  sleep 3
  shot launcher-open-again
  alive "$ANDROID_PACKAGE" || wrong fold "the launcher ended when the screen changed"
}

if $refused; then
  check_refused
  exit "$((failures > 0))"
fi

screen="$(profile_screen "$profile")" \
  || fail "unknown profile $profile (one of: $EMULATOR_PROFILES)"
read -r width height density shut_width shut_height <<<"$screen"
note profile "$profile"
prepare
set_screen "$width $height $density"
install_app || exit 1
tour_launcher launcher
if [[ -n "${shut_width:-}" ]]; then
  fold_and_unfold "$width $height" "$shut_width $shut_height" "$density"
fi
if [[ "$profile" == small ]]; then
  adbs shell settings put system font_scale 1.5
  tour_launcher launcher-large-text
  adbs shell settings put system font_scale 1.0
fi
check_gpu
start_game test-scene --test-scene
start_game ui-demo --ui-demo
if adbs logcat -d | grep -aE "FATAL EXCEPTION|Fatal signal" -A 3 | grep -aqE "$ANDROID_PACKAGE"; then
  wrong crash "a crash of the app is in logcat.txt"
fi
exit "$((failures > 0))"
