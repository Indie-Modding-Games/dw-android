#!/usr/bin/env bash
# Tries an APK on one started emulator with one screen, and leaves what it saw in a folder: shots,
# the log and result.json.
#
# Usage: tools/emulator/run_case.sh <serial> <profile> <apk> <out folder> [<probe>]
#        tools/emulator/run_case.sh --refused <serial> <apk> <out folder>
# The second form checks that an Android older than the app's minimum refuses the APK. <probe> is the
# x86_64 probe (compile_probe_into) for an APK that does not carry one.
# Environment: EMULATOR_GPU, the emulator's -gpu (lavapipe); EMULATOR_LOG, its log, for the reason when
# it dies; TRY_REFUSED=true also starts the game where the launcher refuses it, at the end and only to
# leave its log.
# Nothing of the original game is used: the engine starts with its own test scene and interface demo.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib.sh
source "$here/../lib.sh"
# shellcheck source=profiles.sh
source "$here/profiles.sh"
# shellcheck source=adb.sh
source "$here/adb.sh"

readonly GAME_ACTIVITY="$ANDROID_PACKAGE/$ANDROID_PACKAGE.DweActivity"
readonly GAME_ARGS_EXTRA="org.indiemoddinggames.dwe.extra.ARGS"
readonly GAME_PROCESS="$ANDROID_PACKAGE:game"
readonly PROBE_FOLDER=/data/local/tmp/dwe-probe
readonly SCENE_SECONDS=15
readonly RESUME_SECONDS=6
readonly PROBE_SECONDS=60
readonly INSTALL_SECONDS=180
readonly ANNOUNCE_SECONDS=120
readonly TOUR_SECONDS=240
readonly STACK_LINES=30
readonly CASE_SECONDS=1200
readonly DEMO_CONTENT=/data/local/tmp/dwe-demo
# What check_declared_vulkan of the launcher takes at least, as Android encodes it: 1.2.
readonly LAUNCHER_VULKAN=$(((1 << 22) | (2 << 12)))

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
step=start
log_pid=""
explained=false

note() { result["$1"]="$2"; echo "$1: $2"; }
wrong() {
  note "$1" "FAILED: $2"
  failures=$((failures + 1))
}
shot() {
  adbs exec-out screencap -p >"$out/$1.png" && [[ -s "$out/$1.png" ]] && return
  rm -f "$out/$1.png"
  echo "no shot of $1" >&2
}
alive() { [[ -n "$(adbs shell pidof "$1" | tr -d '\r')" ]]; }

# shellcheck disable=SC2317,SC2329
write_result() {
  local key
  for key in "${!result[@]}"; do printf '%s\t%s\n' "$key" "${result[$key]}"; done \
    | python3 -c 'import json, sys
rows = (line.rstrip("\n").split("\t", 1) for line in sys.stdin)
json.dump(dict(sorted(rows)), open(sys.argv[1], "w"), indent=2)' "$out/result.json"
}

# Written while the device lives: after a death there is nobody left to ask.
start_log() {
  timeout "$CASE_SECONDS" adb -s "$serial" logcat >"$out/logcat.txt" 2>/dev/null &
  log_pid=$!
}

emulator_reason() {
  [[ -f "${EMULATOR_LOG:-}" ]] || return 0
  grep -a '^FATAL' "$EMULATOR_LOG" | tail -n 1 | sed -E 's/^FATAL *\| */; the emulator ended: /' || true
}

# Ends the case when its result already says why.
stop_here() {
  explained=true
  exit "$((failures > 0))"
}

require_device() {
  device_answers && return
  wrong device "it stopped answering in $step$(emulator_reason)"
  stop_here
}

# shellcheck disable=SC2317,SC2329
finish() {
  local status=$?
  trap - EXIT
  set +e
  if ! $explained; then
    if device_answers; then
      wrong "$step" "a command ended with $status"
    else
      wrong device "it stopped answering in $step$(emulator_reason)"
    fi
  fi
  write_result
  [[ -z "$log_pid" ]] || kill "$log_pid" 2>/dev/null
  exit "$status"
}
trap finish EXIT

check_refused() {
  local answer
  answer="$(adb_for "$INSTALL_SECONDS" install -r "$apk" 2>&1 || true)"
  if [[ "$answer" == *INSTALL_FAILED_OLDER_SDK* ]]; then
    note install "refused, as expected (INSTALL_FAILED_OLDER_SDK)"
  else
    wrong install "expected INSTALL_FAILED_OLDER_SDK, got: $(tail -n1 <<<"$answer")"
  fi
}

set_screen() {
  local width height density real
  read -r width height density <<<"$1"
  adbs shell wm size "${width}x$height"
  adbs shell wm density "$density"
  # "Physical size: 720x1280", and "Override size: 1080x2400" after it when they differ.
  real="$(adbs shell wm size | tr -d '\r' | tail -n 1)"
  [[ "$real" == *" ${width}x$height" ]] && return
  require_device
  wrong screen "asked for ${width}x$height, Android answers \"$real\""
}

prepare() {
  local scale answer
  answer="$(become_root 2>&1)" || { wrong root "$answer"; stop_here; }
  for scale in window_animation_scale transition_animation_scale animator_duration_scale; do
    adbs shell settings put global "$scale" 0
  done
  # Android's "full screen" bubble would cover the first shot of the game.
  adbs shell settings put secure immersive_mode_confirmations confirmed
  adbs shell svc power stayon true
  adbs shell wm dismiss-keyguard
  adbs logcat -c || true
  start_log
}

install_app() {
  local answer
  answer="$(adb_for "$INSTALL_SECONDS" install -r -g "$apk" 2>&1)" || { wrong install "$(tail -n1 <<<"$answer")"; return 1; }
  wait_until_announced || return 1
  note install ok
}

# Android makes an open activity again when the news of its installation arrives, which on a device
# that has just started can be half a minute after `adb install` answers.
wait_until_announced() {
  local answer
  local -a news=(wait-for-broadcast-barrier --flush-broadcast-loopers)
  ((api >= 34)) || news=(wait-for-broadcast-idle)
  answer="$(adb_for "$ANNOUNCE_SECONDS" shell am "${news[@]}" 2>&1)" && return 0
  require_device
  wrong install "Android did not finish announcing it in $ANNOUNCE_SECONDS s: $(tail -n1 <<<"$answer")"
  return 1
}

# A page that never answers is often a stuck main thread: its stacks (Java, native) go to the
# case's folder and the top of each to the log.
main_thread() {
  local pid kind
  pid="$(adbs shell pidof "$ANDROID_PACKAGE" | tr -d '\r' | cut -d' ' -f1 || true)"
  [[ -n "$pid" ]] || return 0
  for kind in j b; do
    adbs shell debuggerd "-$kind" "$pid" >"$out/$1-stack-$kind.txt" 2>&1 || true
    grep -a -m1 -A "$STACK_LINES" -E "^\"main\"|sysTid=$pid( |$)" "$out/$1-stack-$kind.txt" | sed '/^$/,$d' || true
  done
}

# What Android wrote when the launcher's process ended, for the log: nobody has to open the case's folder.
launcher_end() {
  sleep 1
  grep -aE "Process $ANDROID_PACKAGE |Killing .*:$ANDROID_PACKAGE/|lowmemorykiller|Fatal signal|FATAL EXCEPTION|Render process|am_(kill|proc_died|crash)" \
    "$out/logcat.txt" | tail -n 12 || true
}

# Google's services restart themselves on a fresh emulator, and Android ends every app that was using them.
ended_by_services() {
  sleep 1
  grep -aqE "Killing [0-9]+:$ANDROID_PACKAGE/.* depends on provider com\.google\..* in dying proc" "$out/logcat.txt"
}

run_tour() {
  adbs shell am start -W -n "$ANDROID_PACKAGE/$ANDROID_ACTIVITY" >/dev/null
  timeout "$TOUR_SECONDS" node "$here/launcher_tour.mjs" "$serial" "$ANDROID_PACKAGE" "$out" "$@" 2>&1
}

tour_launcher() {
  local prefix="$1" answer toured=true
  step="$prefix"
  answer="$(run_tour "$@")" || toured=false
  if ! $toured && ! alive "$ANDROID_PACKAGE" && ended_by_services; then
    note "$prefix-again" "Google's services restarted and took the launcher with them"
    toured=true
    answer="$(run_tour "$@")" || toured=false
  fi
  if $toured; then
    note "$prefix" "$answer"
  else
    require_device
    shot "$prefix-failed"
    wrong "$prefix" "$(tail -n1 <<<"$answer")"
    main_thread "$prefix"
  fi
  alive "$ANDROID_PACKAGE" || {
    wrong "$prefix-alive" "the launcher is not running"
    launcher_end
  }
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
  adb_for "$((PROBE_SECONDS + ADB_SECONDS))" shell "chmod 755 $PROBE_FOLDER/*; timeout $PROBE_SECONDS $PROBE_FOLDER/libdwe-probe.so --check-system" \
    >"$out/check-system.txt" 2>&1 || true
  answer="$(sed -n 's/^result=//p' "$out/check-system.txt" | tr -d '\r' | head -n1)"
  if [[ -n "$answer" ]]; then
    note gpu "$answer"
  else
    require_device
    wrong gpu "the engine gave no answer: $(tail -n1 "$out/check-system.txt")"
    return
  fi
  if [[ "$expected" == engine-refuses ]]; then
    [[ "$answer" != ok ]] || wrong gpu "ok, and this GPU lacks what the engine needs"
  elif [[ "$expected" == plays && "$answer" != ok ]]; then
    wrong gpu "the engine refuses it: $answer"
  fi
  # A launcher that carries the probe asks the engine too, so the two have to agree.
  if $carried && [[ "$answer" != ok && "${result[launcher]}" != *"graphics blocked"* ]]; then
    wrong launcher-gpu "the engine says $answer and the launcher does not"
  fi
}

# The launcher goes by the Vulkan version the system declares.
check_launcher_verdict() {
  local declared text blocked=false
  declared="$(adbs shell pm list features | tr -d '\r' | sed -n 's/^feature:android.hardware.vulkan.version=//p')"
  declared="${declared:-0}"
  text="Vulkan $((declared >> 22)).$(((declared >> 12) & 1023))"
  note declares "$text"
  [[ "${result[launcher]:-}" != *"graphics blocked"* ]] || blocked=true
  if [[ "$expected" == launcher-refuses ]]; then
    ((declared < LAUNCHER_VULKAN)) || wrong declares "$text: the game can run here, so this case has to try it"
    $blocked || wrong launcher-verdict "it offers the game where the system declares $text"
  elif [[ "$expected" == plays ]] && $blocked; then
    wrong launcher-verdict "it refuses the game where the system declares $text"
  fi
}

# The interface demo mounts the packs of the APK, and they need a base pack: the player's comes from
# the disc, so an empty one takes its place.
stage_demo_content() {
  adbs shell "rm -rf $DEMO_CONTENT; mkdir -p $DEMO_CONTENT/base"
  adbs push "$here/demo_content/base/pack.yaml" "$DEMO_CONTENT/base/pack.yaml" >/dev/null
  adbs shell "chmod 755 $DEMO_CONTENT $DEMO_CONTENT/base; chmod 644 $DEMO_CONTENT/base/pack.yaml"
}

game_error() {
  tail -n "+$1" "$out/logcat.txt" | grep -aE ' [EF] dwe +: ' | tail -n 1 | sed -E 's/^.* [EF] dwe +: /: /' || true
}

open_game() {
  local name="$1" args="$2"
  adbs shell am force-stop "$ANDROID_PACKAGE"
  # The activity is private to the app: only root may start it from here.
  adbs shell am start -W -n "$GAME_ACTIVITY" --esa "$GAME_ARGS_EXTRA" "$args" >"$out/$name-start.txt" 2>&1 || true
  sleep "$SCENE_SECONDS"
  shot "$name"
}

start_game() {
  local name="$1" args="$2" from
  step="$name"
  if [[ "$expected" == launcher-refuses ]]; then
    note "$name" "not required (the launcher refuses this device)"
    return
  fi
  from=$(($(wc -l <"$out/logcat.txt") + 1))
  open_game "$name" "$args"
  require_device
  if [[ "$expected" == engine-refuses ]]; then
    note "$name" "not required (the engine refuses this GPU)"
    return
  fi
  alive "$GAME_PROCESS" || { wrong "$name" "the game is not running$(game_error "$from")"; return; }
  # Home destroys the game's surface; coming back has to make another.
  adbs shell input keyevent KEYCODE_HOME
  sleep 2
  adbs shell am start -n "$GAME_ACTIVITY" >/dev/null 2>&1 || true
  sleep "$RESUME_SECONDS"
  shot "$name-resumed"
  require_device
  if alive "$GAME_PROCESS"; then
    note "$name" "running, and after going home and back"
  else
    wrong "$name" "it ended after going home and back$(game_error "$from")"
  fi
}

# No result depends on this: the launcher keeps players out of here.
try_refused_game() {
  step="refused-game"
  open_game "$step" --test-scene
  if ! device_answers; then
    note "$step" "the device stopped answering$(emulator_reason)"
  elif alive "$GAME_PROCESS"; then
    note "$step" "running"
  else
    note "$step" "the game is not running"
  fi
}

fold_and_unfold() {
  local open="$1" shut="$2" density="$3"
  step="fold"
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
  stop_here
fi

screen="$(profile_screen "$profile")" \
  || fail "unknown profile $profile (one of: $EMULATOR_PROFILES)"
read -r width height density shut_width shut_height <<<"$screen"
note profile "$profile"
step=prepare
prepare
api="$(adbs shell getprop ro.build.version.sdk | tr -d '\r')"
expected="$(expected_game "$api" "${EMULATOR_GPU:-lavapipe}")"
note expected "$expected"
set_screen "$width $height $density"
step=install
install_app || stop_here
tour_launcher launcher
if [[ -n "${shut_width:-}" ]]; then
  fold_and_unfold "$width $height" "$shut_width $shut_height" "$density"
fi
if [[ "$profile" == small ]]; then
  # The launcher keeps its page and its text grows.
  adbs shell settings put system font_scale 1.5
  tour_launcher launcher-large-text launcher
  adbs shell settings put system font_scale 1.0
fi
step=gpu
check_launcher_verdict
check_gpu
start_game test-scene --test-scene
stage_demo_content
start_game ui-demo "--ui-demo,--content,$DEMO_CONTENT"
step=crash
if grep -aE "FATAL EXCEPTION|Fatal signal" -A 3 "$out/logcat.txt" | grep -aqE "$ANDROID_PACKAGE"; then
  wrong crash "a crash of the app is in logcat.txt"
fi
if [[ "$expected" == launcher-refuses && "${TRY_REFUSED:-false}" == true ]]; then
  try_refused_game
fi
stop_here
