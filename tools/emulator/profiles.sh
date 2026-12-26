# shellcheck shell=bash disable=SC2034
# The screens the emulator plays: width and height in pixels, density, and for a foldable the shut
# screen it starts on. One virtual device plays them all with `wm size` and `wm density`, which reach
# the app as a real change of configuration does.

readonly EMULATOR_PROFILES="small big tablet foldable"

# <width> <height> <density> [<shut width> <shut height>]
profile_screen() {
  case "$1" in
    small) echo "720 1280 320" ;;                # 360x640 dp
    big) echo "1080 2400 420" ;;                 # 411x914 dp
    tablet) echo "1600 2560 320" ;;              # 800x1280 dp
    foldable) echo "1768 2208 420 1080 2092" ;;  # 673x841 dp open, 411x797 dp shut
    *) return 1 ;;
  esac
}

# The system image of an Android version, in sdkmanager's words. google_apis images allow adb root,
# which starting the game's private activity needs; the ps16k ones have 16 KB memory pages.
system_image() {
  local api="$1" pages="${2:-4k}"
  if [[ "$pages" == 16k ]]; then
    echo "system-images;android-$api;google_apis_ps16k;x86_64"
  else
    echo "system-images;android-$api;google_apis;x86_64"
  fi
}

# How the game has to end in a case, so that a wrong refusal is not taken for a good one:
#   plays             the launcher offers it and it runs
#   launcher-refuses  Android 13's image declares Vulkan 1.1; the game takes 1.2 at least
#   engine-refuses    SwiftShader has no 64-bit integers in shaders
expected_game() {
  local api="$1" gpu="$2"
  case "$gpu:$api" in
    swiftshader*) echo engine-refuses ;;
    *:33) echo launcher-refuses ;;
    *) echo plays ;;
  esac
}
