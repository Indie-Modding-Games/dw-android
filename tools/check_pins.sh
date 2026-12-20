#!/usr/bin/env bash
# Checks that what this repository copies from the engine still matches the pinned engine: the
# vcpkg baseline of vcpkg-dwx/vcpkg.json is the engine's (the dwx-only build must take the same
# library versions as the game).
#
# Usage: tools/check_pins.sh
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
engine="${DWE_ENGINE_DIR:-$root/engine}"
baseline() {
  python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["builtin-baseline"])' "$1"
}
ours="$(baseline "$root/vcpkg-dwx/vcpkg.json")"
theirs="$(baseline "$engine/vcpkg.json")"
[[ "$ours" == "$theirs" ]] || {
  echo "check_pins: vcpkg-dwx/vcpkg.json has the baseline $ours, the engine $theirs: copy the engine's" >&2
  exit 1
}
echo "check_pins: vcpkg baseline $ours, the same as the engine's"
