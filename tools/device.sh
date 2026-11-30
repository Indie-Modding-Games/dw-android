# shellcheck shell=bash

# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

readonly RUN_SETTLE_SECONDS=6
readonly CRASH_LOG_SCAN_LINES=300
readonly CRASH_LOG_SHOW_LINES=25
readonly APP_LOG_LINES=200
readonly UNKNOWN_PID_LOG_LINES=100
readonly CRASH_LOG_PATTERN="$ANDROID_PACKAGE|AndroidRuntime|FATAL|RustStdoutStderr|dwe|SDL"
readonly APP_LOG_PATTERN="$ANDROID_PACKAGE|AndroidRuntime|FATAL"

serial="${ANDROID_SERIAL:-}"

connect_wireless() {
  local service
  service="$(adb mdns services 2>/dev/null \
    | awk -v tls="$ADB_TLS_SERVICE" '$0 ~ tls { print $NF }' | head -n1 || true)"
  [[ -z "$service" ]] || adb connect "$service" >/dev/null 2>&1 || true
}

pick_device() {
  [[ -z "$serial" ]] || return 0
  local devices count
  devices="$(real_devices)"
  if [[ -z "$devices" ]]; then
    connect_wireless
    devices="$(real_devices)"
    [[ -n "$devices" ]] || devices="$(ready_devices | head -n1)"
  fi
  count="$(grep -c . <<<"$devices" || true)"
  ((count >= 1)) || fail "no phone connected. USB, or wireless debugging" \
    "(adb pair <ip:pairing port> <code>, then adb connect <ip:port>); see --serial"
  ((count == 1)) || fail "more than one device ($(tr '\n' ' ' <<<"$devices")): pass --serial <id>"
  serial="$devices"
}

adbs() { adb -s "$serial" "$@"; }

app_pid() { adbs shell pidof "$ANDROID_PACKAGE" | tr -d '\r' || true; }

install_apk() {
  local apk out
  apk="$(launcher_apk)"
  [[ -n "$apk" ]] || fail "no APK: run '$ANDROID_ENTRY package' first"
  pick_device
  say "install on $serial (over the installed app: its files stay)"
  if ! out="$(adbs install -r "$apk" 2>&1)"; then
    echo "$out" >&2
    [[ "$out" != *UPDATE_INCOMPATIBLE* ]] || fail "the app on the phone is signed with another" \
      "key: it needs an uninstall first, which erases the game's data (ask before doing it)"
    fail "adb install failed (see above)"
  fi
  echo "$out" | tail -n 1
  adbs shell dumpsys package "$ANDROID_PACKAGE" | grep -m1 lastUpdateTime || true
}

run_app() {
  local out pid
  pick_device
  say "run on $serial"
  adbs logcat -c || true
  adbs shell am force-stop "$ANDROID_PACKAGE" || true
  out="$(adbs shell am start -n "$ANDROID_PACKAGE/$ANDROID_ACTIVITY" 2>&1)" \
    || fail "the activity did not start: $out"
  [[ "$out" != *Error* ]] || fail "the activity did not start: $out"
  sleep "$RUN_SETTLE_SECONDS"
  pid="$(app_pid)"
  if [[ -n "$pid" ]]; then
    echo "alive: pid $pid"
    return
  fi
  echo "NOT running after $RUN_SETTLE_SECONDS s. Last lines of the log:" >&2
  adbs logcat -d -t "$CRASH_LOG_SCAN_LINES" | grep -aE "$CRASH_LOG_PATTERN" \
    | tail -n "$CRASH_LOG_SHOW_LINES" >&2 || true
  exit 1
}

show_log() {
  local pid
  pick_device
  pid="$(app_pid)"
  if [[ -n "$pid" ]]; then
    adbs logcat -d --pid "$pid" | tail -n "$APP_LOG_LINES"
  else
    adbs logcat -d | grep -aE "$APP_LOG_PATTERN" | tail -n "$UNKNOWN_PID_LOG_LINES" \
      || echo "(no lines of the game in the log)"
  fi
}
