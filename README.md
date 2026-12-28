# dw-android

The Android build of [dwe](https://github.com/Indie-Modding-Games/dw-engine). It cross-compiles the engine's game and
its disc reader (`dwx`) for phones (`arm64-v8a`) and the emulator (`x86_64`) with the Android NDK, cooks the team's
packs and publishes everything as one game bundle, `dwe-android-game-<version>.tar.xz`. The
[launcher](https://github.com/Indie-Modding-Games/dw-launcher) builds its APK around that bundle. Nothing of the
original game is in it: the launcher reads the player's own disc on the phone.

## Layout

| Folder | What it is |
|---|---|
| `java/game` | The game's activity and its helpers (fullscreen, sensors, packs, the way back to the launcher) |
| `java/sdl` | SDL's Java side, unchanged, matching the SDL version the engine builds |
| `tools` | Configure, build, stage, package and install scripts; `android.sh` at the root is the entry point |
| `cmake`, `triplets` | The NDK toolchain and the vcpkg triplets for Android |
| `vcpkg-dwx` | The library list of the `dwx`-only builds |
| `engine` | [dw-engine](https://github.com/Indie-Modding-Games/dw-engine), pinned as a submodule: the code that is built |
| `docs` | How it all works ([English](docs/en/android.md), [Spanish](docs/es/android.md)) |

## Build

The CI builds the bundle on GitHub's runners (Actions > CI, artifact `android-game`). Locally you need the Android SDK
and NDK r30, a JDK 17, CMake, Ninja and vcpkg (or the engine's development image, as `tools/build_ci.sh` uses it):

```sh
git clone git@github.com:Indie-Modding-Games/dw-android.git
cd dw-android
git submodule update --init                # the engine
git -C engine submodule update --init      # its classic UI and disc reader
./android.sh doctor        # what is missing
./android.sh build         # the game and the phone's dwx for arm64
tools/check_java.sh        # the game's Java against the SDK
```

`./android.sh all` also builds the launcher's APK from a dw-launcher checkout beside this one, installs it and starts
it on a connected phone.

To follow the engine, move the submodule to a dw-engine commit or release tag (`git -C engine checkout <ref>`,
`git -C engine submodule update --init`), commit `engine` and let the CI build it. A release (Actions > Release) needs
the submodule on a dw-engine release tag and publishes the bundle under the same tag.

## License

MIT, see [LICENSE](LICENSE). SDL's Java is under the zlib license ([java/sdl/LICENSE.txt](java/sdl/LICENSE.txt)).
