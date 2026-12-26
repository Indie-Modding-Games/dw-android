#!/usr/bin/env bash
# Compiles the probe (probe/dwe_probe.c) for the emulator, for an APK that does not carry it yet.
#
# Usage: tools/emulator/build_probe.sh <out folder>
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib.sh
source "$here/../lib.sh"

out="${1:?usage: build_probe.sh <out folder>}"
mkdir -p "$out"
sdk="$(require_sdk)"
ndk="$(require_ndk "$sdk")"
compile_probe_into "$ndk" x86_64 "$out/libdwe-probe.so"
