#!/usr/bin/env bash
# run_case.sh against a fake adb: what it says of a device that works, refuses the game, cuts the
# answer of `adb root`, dies or hangs. Needs no Android tool.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
REAL_SLEEP="$(command -v sleep)"
export REAL_SLEEP
export PATH="$here/fake:$PATH"
readonly VULKAN_1_1=4198400 VULKAN_1_3=4206592
printf 'INFO | x\nFATAL        | Unhandled Vulkan structure, aborting.\n' >"$work/emulator.log"
: >"$work/dwe.apk"
wrong=0

# try <name> <scene> <api> <declared Vulkan> <launcher's word> <engine's answer> <profile>
try() {
  export STATE="$work/$1" SCENE="$2" API="$3" VULKAN="$4" LAUNCHER="$5" ENGINE="$6"
  mkdir -p "$STATE"
  : >"$STATE/log"
  status=0
  EMULATOR_LOG="$work/emulator.log" timeout 200 "$here/../run_case.sh" fake-1 "$7" "$work/dwe.apk" \
    "$STATE/out" "$work/dwe.apk" >"$STATE/said.txt" 2>&1 || status=$?
}

# expect <exit code> <key> <text its result has to contain>
expect() {
  local said
  said="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get(sys.argv[2], ""))' \
    "$STATE/out/result.json" "$2" 2>&1)" || true
  if [[ "$status" == "$1" && "$said" == *"$3"* ]]; then
    echo "ok: ${STATE##*/}, $2"
  else
    echo "WRONG: ${STATE##*/} ended with $status and $2 is '$said', not $1 and '$3'"
    sed 's/^/  | /' "$STATE/said.txt"
    wrong=1
  fi
}

try works works 34 $VULKAN_1_3 hardware ok small
expect 0 ui-demo "running, and after going home and back"

expect 0 launcher "8 screens"

try stuck stuck 34 $VULKAN_1_3 hardware ok big
expect 1 launcher "FAILED: launcher_tour: timed out waiting for the launcher's page"
if ! grep -q 'at a.Stuck.wait' "$STATE/said.txt" || ! grep -q 'libc.so (syscall+28)' "$STATE/said.txt" \
  || grep -q '"other"' "$STATE/said.txt"; then
  echo "WRONG: stuck does not say where the launcher's main thread is"
  sed 's/^/  | /' "$STATE/said.txt"
  wrong=1
fi

try services-restart services-restart 34 $VULKAN_1_3 hardware ok big
expect 0 launcher "8 screens"
expect 0 launcher-again "Google's services restarted"

try never-announced never-announced 34 $VULKAN_1_3 hardware ok big
expect 1 install "FAILED: Android did not finish announcing it in 120 s: Test barrier failed"

try short-screen short-screen 34 $VULKAN_1_3 hardware ok big
expect 1 screen 'FAILED: asked for 1080x2400, Android answers "Override size: 1080x1920"'

try no-demo no-demo 34 $VULKAN_1_3 hardware ok big
expect 1 ui-demo "FAILED: the game is not running: ui demo: no document"

try android-13 works 33 $VULKAN_1_1 blocked ok foldable
expect 0 test-scene "not required (the launcher refuses this device)"
expect 0 launcher "8 screens"

try android-13-refused-twice works 33 $VULKAN_1_1 blocked unsuitable foldable
expect 0 gpu "unsuitable"

TRY_REFUSED=true try android-13-tried dies 33 $VULKAN_1_1 blocked ok big
expect 0 refused-game "stopped answering; the emulator ended: Unhandled Vulkan structure"

try offers-too-much works 33 $VULKAN_1_1 hardware ok big
expect 1 launcher-verdict "FAILED: it offers the game"

try refuses-too-much works 34 $VULKAN_1_3 blocked ok big
expect 1 launcher-verdict "FAILED: it refuses the game"

try bad-gpu works 34 $VULKAN_1_3 hardware unsuitable big
expect 1 gpu "FAILED: the engine refuses it: unsuitable"

EMULATOR_GPU=swiftshader try swiftshader works 34 $VULKAN_1_3 hardware unsuitable big
expect 0 test-scene "not required (the engine refuses this GPU)"

try dies dies 34 $VULKAN_1_3 hardware ok big
expect 1 device "FAILED: it stopped answering in test-scene; the emulator ended: Unhandled Vulkan structure"

try hangs hangs 34 $VULKAN_1_3 hardware ok big
expect 1 device "FAILED: it stopped answering in test-scene"

try never-root never-root 36 $VULKAN_1_3 hardware ok big
expect 1 root "unable to connect for root: closed"

exit "$wrong"
