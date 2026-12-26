# shellcheck shell=bash
# adb for one device, with a limit on every call: a dead emulator keeps its transport open and plain
# adb waits for it forever. The caller sets `serial`.

readonly ADB_SECONDS=30
readonly ADB_KILL_SECONDS=5
readonly ROOT_SECONDS=60
readonly ROOT_CALL_SECONDS=10

# adb_for <seconds> <adb arguments>: 124 when the time is over.
adb_for() {
  local seconds="$1"
  shift
  timeout --kill-after="$ADB_KILL_SECONDS" "$seconds" adb -s "${serial:?}" "$@"
}

adbs() { adb_for "$ADB_SECONDS" "$@"; }

device_answers() { [[ "$(adb_for "$ROOT_CALL_SECONDS" shell echo here 2>/dev/null | tr -d '\r')" == here ]]; }

# `adb root` restarts the device's adbd, which often cuts its own answer ("unable to connect for
# root: closed") although it obeyed: what counts is the user the next shell runs as.
become_root() {
  local end=$((SECONDS + ROOT_SECONDS)) answer="nothing"
  while true; do
    [[ "$(adb_for "$ROOT_CALL_SECONDS" shell id -u 2>/dev/null | tr -d '\r')" != 0 ]] || return 0
    ((SECONDS < end)) || break
    answer="$(adb_for "$ROOT_CALL_SECONDS" root 2>&1)" || true
    sleep 1
  done
  echo "no root in $ROOT_SECONDS s; the last answer of adb root: $answer" >&2
  return 1
}
