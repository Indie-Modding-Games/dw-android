#!/usr/bin/env bash
# The phones of .github/workflows/emulators.yml on this Linux PC: one emulator per Android version,
# one at a time, every screen on each, and one contact sheet at the end. It stops the emulators it
# started, also when it is interrupted.
#
# Usage: tools/emulator/local.sh [options] <x86_64 APK>
#   --android "13 16"        Android versions (default: 13 14 15 16)
#   --screens "small big"    screens of profiles.sh (default: all)
#   --gpu <mode>             the emulator's -gpu: lavapipe (default), host, swiftshader_indirect
#   --out <folder>           shots, logs and results (default: build/emulators)
#   --install                download what is missing; without it the script only says what that is
# Needs hardware virtualization (/dev/kvm), about 5 GB of free memory and a JDK for avdmanager.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib.sh
source "$here/../lib.sh"
# shellcheck source=profiles.sh
source "$here/profiles.sh"

readonly FIRST_PORT=5580
readonly IMAGE_SIZE="about 1.5 GB each"

versions="13 14 15 16"
screens="$EMULATOR_PROFILES"
gpu=lavapipe
out="$ANDROID_ROOT/build/emulators"
install=false
apk=""
while (($# > 0)); do
  case "$1" in
    --android) versions="${2:?no versions}"; shift 2 ;;
    --screens) screens="${2:?no screens}"; shift 2 ;;
    --gpu) gpu="${2:?no mode}"; shift 2 ;;
    --out) out="${2:?no folder}"; shift 2 ;;
    --install) install=true; shift ;;
    -*) fail "unknown option $1 (see the usage in this file)" ;;
    *) apk="$1"; shift ;;
  esac
done
[[ -f "$apk" ]] || fail "no APK: tools/emulator/local.sh [options] <x86_64 APK>"
for screen in $screens; do
  profile_screen "$screen" >/dev/null || fail "unknown screen $screen ($EMULATOR_PROFILES)"
done
[[ -w /dev/kvm ]] || fail "/dev/kvm is missing or closed to this user: turn on the processor's" \
  "virtualization (SVM or VT-x) in the BIOS, load kvm_amd or kvm_intel and join the kvm group"

api_of() { if (($1 >= 13)); then echo $(($1 + 20)); else fail "Android $1 is below the app's minimum"; fi; }

for version in $versions; do api_of "$version" >/dev/null; done
sdk="$(require_sdk)"
missing=()
[[ -x "$sdk/emulator/emulator" ]] || missing+=("emulator")
[[ -x "$sdk/platform-tools/adb" ]] || missing+=("platform-tools")
for version in $versions; do
  image="$(system_image "$(api_of "$version")")"
  [[ -d "$sdk/${image//;//}" ]] || missing+=("$image")
done
if ((${#missing[@]} > 0)) && ! $install; then
  printf 'missing in %s (images: %s):\n' "$sdk" "$IMAGE_SIZE" >&2
  printf '  %s\n' "${missing[@]}" >&2
  fail "run again with --install to download them with sdkmanager"
fi
export PATH="$sdk/platform-tools:$PATH"

mkdir -p "$out"
out="$(cd "$out" && pwd)"
running=""
# shellcheck disable=SC2329
stop_running() {
  [[ -z "$running" ]] || "$here/avd.sh" stop "$running"
  running=""
}
trap stop_running EXIT
trap 'exit 130' INT TERM

probe=()
if unzip -l "$apk" | grep -q 'lib/x86_64/libdwe-probe.so'; then
  echo "the APK carries the probe"
else
  "$here/build_probe.sh" "$out/probe"
  probe=("$out/probe/libdwe-probe.so")
fi

port=$FIRST_PORT
failed=()
for version in $versions; do
  say "Android $version"
  running="$out/android-$version"
  serial="$("$here/avd.sh" start "$(api_of "$version")" 4k "$gpu" "$running" "$port" | tail -n 1)"
  for screen in $screens; do
    EMULATOR_GPU="$gpu" EMULATOR_LOG="$running/emulator.log" "$here/run_case.sh" "$serial" "$screen" "$apk" "$out/shots/android-$version-$screen" "${probe[@]}" \
      || failed+=("android-$version-$screen")
  done
  stop_running
  port=$((port + 2))
done

python3 "$here/contact_sheet.py" "$out/shots" "$out/sheets"
echo "shots, logs and results: $out"
((${#failed[@]} == 0)) || fail "these failed: ${failed[*]}"
