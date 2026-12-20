#!/usr/bin/env bash
# Compiles the game's Java (java/game and SDL's java/sdl) against the Android SDK's android.jar, as
# the launcher's Gradle build does, so a broken activity fails here before an APK is built.
#
# Usage: tools/check_java.sh [<android.jar>]
# Without an argument it takes the newest platform of the SDK (ANDROID_HOME). Needs javac (JDK 17+).
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
jar="${1:-}"
if [[ -z "$jar" ]]; then
  sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?set ANDROID_HOME to the Android SDK}}"
  platform="$(find "$sdk/platforms" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort -V | tail -n1)"
  jar="$sdk/platforms/$platform/android.jar"
fi
[[ -f "$jar" ]] || {
  echo "check_java: no android.jar at $jar" >&2
  exit 1
}
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
mapfile -t sources < <(find "$root/java" -name '*.java' | sort)
javac -source 8 -target 8 -bootclasspath "$jar" -Xlint:-options -encoding UTF-8 -nowarn -d "$out" "${sources[@]}"
echo "check_java: ${#sources[@]} files compile against $jar"
