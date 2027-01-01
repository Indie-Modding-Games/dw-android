# The game on Android

This repository builds [dwe](https://github.com/Indie-Modding-Games/dw-engine) for Android: the game's library, the
phone's `dwx` and the team's packs, from the engine pinned as the `engine/` submodule, with the game's Java (its
activity and SDL's Java side). It publishes them as one [game bundle](#the-game-bundle) that the launcher's APK
carries. The launcher ([dw-launcher](https://github.com/Indie-Modding-Games/dw-launcher), Tauri 2) builds that APK: it
does on a phone what it does on PC, reading the player's own disc image with `dwx` and keeping the extracted content
ready for the game. Nothing of the original game is in the app. The decision is in
[ADR 0027](https://indie-modding-games.github.io/dw-engine/adr/0027-android-as-a-target). The game is in the same APK, as a second activity in its own process;
[android-bridge.md](https://github.com/Indie-Modding-Games/dw-launcher/blob/main/docs/android-bridge.md) in dw-launcher
describes the one-app build, the content writes and the hand-off.

The engine's own Android code stays in dw-engine: the JNI side of the activity (`engine/apps/game/src/platform/android`),
the app folders and process start of `engine/packages/engine/platform` and the Vulkan surface of
`engine/packages/engine/rhi`.

## What the APK holds

| Part | On Android | From |
|---|---|---|
| Launcher | `MainActivity`, Tauri's activity with the launcher's web UI | [dw-launcher](https://github.com/Indie-Modding-Games/dw-launcher) (the same crate as on PC, built as `libdwe_launcher.so`) |
| Disc reader | `libdwx.so`: the `dwx` program under a library's name, one per ABI | `engine/packages/extractor/dwx`, cross-compiled with the NDK |
| Game | `DweActivity` (SDL, process `:game`) with `libdwe-game.so` and the team's packs | `engine/apps/game` and `java/`, staged by `tools/stage_game.sh` |

Android only lets an app run programs from its own library folder, so `dwx` is packaged as `lib/<abi>/libdwx.so` and
the APK keeps its libraries extracted (`useLegacyPackaging`). Android then installs it in the app's
`nativeLibraryDir`, from where the launcher runs it with `std::process::Command`, exactly as on PC: `dwx identify`,
`dwx extract --progress` and `dwx cook-pak --progress`, with the same progress lines.

The extraction is what makes `useLegacyPackaging` necessary. Without it, the libraries stay compressed inside the APK and
Android's linker loads them from there, which is enough for the launcher's own `libdwe_launcher.so` but not for `dwx`: a
program needs a real file on disk to start, and an app may only start one from `nativeLibraryDir`. The setting covers
every library of the APK, so the launcher's is extracted too; installed, the two take about 40 MB (25 MB the launcher,
15 MB `dwx`), against about 20 MB for the compressed APK. Running `dwx` as a library through JNI instead would let both
stay compressed, but it would need a second entry point to `dwx` and lose the separate process that keeps a crash in
`dwx` from closing the launcher.

## The player's disc

The *Install from disc* screen is the PC one. Only how the file arrives changes:

1. **Pick.** The button opens Android's file picker (the Storage Access Framework). Several files may be picked at
   once, so a CUE sheet comes with its BIN files; a single BIN, ISO or a ZIP or 7z archive works as on PC.
2. **Copy.** Android gives the app streams (`content://` addresses), not paths, and a CUE sheet names its BIN files by
   path, so the launcher copies the picked files, by name, into `files/tmp/disc/` first, after checking the free space
   (`GamePlugin.pickedOpen` hands Rust a file descriptor for each address). A CUE sheet whose BIN files were not all
   picked is refused with the missing names. The copy shows as a step of the same progress bar.
3. **Extract.** From there it is the PC flow on the copy: identify, extract, cook `base.pak`, the same errors (another
   region, not the game, a damaged image) and the same results.
4. **Write.** The cooked result is written into `files/content` by `DirectStorage` (hashes, journal, rollback:
   [android-launcher-bridge.md](https://github.com/Indie-Modding-Games/dw-launcher/blob/main/docs/android-bridge.md#writing-the-content-directstorage)).
5. **Clean up.** Once the read ends, well or not, the copy is deleted: it is as large as the disc. The install record still names
   it, so when a new `dwx` must read the disc again the launcher shows the PC notice that the disc moved, and the player
   picks it again.

## Where the files live

Everything is in the app's internal storage (`Context.getFilesDir()`, private to the app and removed with it).
`MainActivity` gives the folders to the Rust side through the environment before the launcher starts
(`DWE_ANDROID_FILES`, `DWE_ANDROID_LIBS` and `DWE_ANDROID_GAME`), so finding them needs no JNI. The launcher's data
folder **is** `files/` itself (not a `dwe/` folder inside it), so the launcher and the game read the same layout and an
install that already held the game's data keeps it (decision of 2026-11-30, see the bridge page).

| Path (under `files/`) | What |
|---|---|
| `config/indie-modding-games/dwe-launcher/settings.json` | The launcher's settings (and the add-on and beta-key state) |
| `content/base.pak` | The player's extracted content, cooked (ADR 0017) |
| `content/install.yaml` | The install record: the extractor version and the disc it was read from |
| `packs/` | The team's packs, copied from the APK by `DweActivity` |
| `logs/launcher.log` | The launcher's log; `dwx`'s output goes there too |
| `saves/`, `settings.yaml` | The game's own |
| `tmp/disc/`, `stage/`, `retired/` | The launcher's work while a disc is read and written |
| `game.running` | The game's lock: its pid while it runs |

## Hand-off to the game

The game is an activity of this same app, so it reads `files/content` directly. The contract:

- **Discovery.** The game's activity (`DweActivity`) declares an intent filter with the action
  `org.indiemoddinggames.dwe.action.PLAY` and the category `DEFAULT`. `MainActivity` looks for it in its own package
  (`setPackage`) at start and tells the launcher through `DWE_ANDROID_GAME` (`1` when it is found **and**
  `libdwe-game.so` is in the library folder: an APK built without the game, such as a by-hand CI run whose game
  build failed, has the launcher and `dwx` only).
- **Play.** With the game found, *Play* (`GamePlugin.launchGame`) starts that activity with the string array extra
  `org.indiemoddinggames.dwe.extra.ARGS`: the command line the PC launcher gives `dwe-game`, namely
  `--content <files>/content`, the graphics flags the player chose (or the automatic preset's) and the extra arguments.
  `DweActivity.getArguments()` hands that array to the game's `main`. The game writes its own saves and settings, as on PC.
- **Without the game.** *Play* is replaced by a disabled *Not available on this device yet* and a notice says the
  disc is read and kept ready. Installing from the disc still works, so the content waits for the game.
- **At the game's start** (`engine/apps/game/src/launcher_hand_off.cpp`): content that is missing, or of another extractor
  version, sends the player back to the launcher; otherwise the player's own images (Settings > Images) join the mods
  and the screen is asked for the refresh rate chosen in the launcher.
- **Exit.** The game reports problems in its own log; quitting goes back to the launcher (`RestartActivity`).

A game shipped as another package could use the same action without `setPackage`, but it could not read the
launcher's private storage: it would need a `FileProvider` grant for `content`. One APK avoids that.

### The launcher's choices in `settings.yaml`

The launcher writes some of the player's choices into the game's `settings.yaml`, and the game reads them at start
(`engine/apps/game/src/launcher_choices/`). A key that is missing keeps the default.

| Key | Values | Default | What the game does |
|---|---|---|---|
| `fps_limit` | `0` (none), `30`, `60`; anything else is none | none | Waits out the rest of each frame |
| `low_power` | `true`, `false` | off | Caps the frames at 30 |
| `refresh_rate` | `0` (the system chooses), `60`, `120`; anything else is `0` | `0` | Asks Android for that rate |
| `touch_scale` | percent, kept within 70–130 | 100 | Size of the on-screen buttons |
| `touch_opacity` | percent, kept within 30–100 | 100 | Opacity of the on-screen buttons |
| `launcher_auto_start`, `launcher_download_on_notice` | `true`, `false` | not written | Only kept, so the game's own save of the file does not lose them |

No launcher page writes `refresh_rate`, `touch_scale` or `touch_opacity`: the game's own options page does (Button
size and Button opacity under Interface, Refresh rate under Graphics, each listed only where it applies), applying the
change at once and saving it to the file.

## The game's activity (`java/game`)

`DweActivity` is SDL's activity told which library holds the game (`dwe-game`; SDL is linked into it statically, as on
the other platforms) and that its entry point is the game's own `main` (SDL looks for `SDL_main` by default). It is a
thin façade: each job lives in a class of its own in the same package.

| Class | Job |
|---|---|
| `DweActivity` | Lifecycle, SDL hooks and the methods the game calls over JNI |
| `PackInstaller` | Copies the APK's `assets/packs` into `files/packs/` |
| `GameLock` | Writes and removes `files/game.running` |
| `OrientationPolicy` | Picks the orientation SDL is allowed to ask for |
| `SensorSubscription` | Base of the two sensor listeners: registers on resume, unregisters on pause |
| `HingeSensor` | The fold angle of a foldable |
| `ShakeDetector` | Counts shakes of the phone |
| `BatteryStatus` | The battery level for the game's corner icon |
| `WindowSettings` | Full screen and the preferred refresh rate |
| `Streams` | The one copy loop (synced to disk) and small text files |
| `DweConstants` | Values shared with the launcher and the game: the log tag, `game.running`, `packs` |
| `RestartActivity` | Goes back to the launcher after the game ends |

The game calls these by name and JNI signature (`engine/apps/game/src/platform/android/ActivityMethods.hpp`), so renaming one breaks
the game silently. Every call goes through `callActivity` (`platform/android/AndroidActivity.cpp`), which keeps the activity's
class as a global reference and each method's id after the first lookup (both stay valid on any thread; the `JNIEnv`
is asked of SDL for each call, being per thread), clears any Java exception and releases its local references. A
failed call answers what the sensors read without a hinge or a battery (`platform/android/SensorFallbacks.hpp`); off Android
every call says there is no activity:

| Method | Signature | Answer |
|---|---|---|
| `tick` | `()V` | A short haptic tick when a touch button is pressed |
| `foldAngle` | `()F` | Degrees, 180 flat and 0 shut; -1 without a hinge sensor |
| `shakeCount` | `()I` | Shakes since the app started |
| `batteryState` | `()I` | Charge in percent, plus 1000 while charging; -1 when unknown |
| `setPreferredRefreshRate` | `(Ljava/lang/String;)Ljava/lang/String;` | `""` when asked, else the problem |
| `restartToLauncher` | `()Ljava/lang/String;` | `""` when started, else the problem |

- **Packs.** The game reads files, so before SDL starts the packs are copied to `files/packs/`, where
  `content::teamPacksCandidates` looks. The copy is skipped while `files/packs/.installed` holds the APK's
  `lastUpdateTime`, which every install or update changes. Packs an older APK carried and this one does not are
  removed. Each pack is written to `<name>.partial`, synced and renamed, so a stopped copy or a power cut never leaves
  half a pack under a valid stamp. If the copy fails the game starts anyway and its first-run screen says what is
  missing; the cause is in logcat.
- **Lock.** `files/game.running` holds the game process's pid while it runs. It is taken before the packs are
  rewritten, so the launcher (another process of the app) never replaces content or packs under a running game;
  `android_content.rs` checks that the pid is still the app's `:game` process, so a lock left by a killed process does
  not count.
- **Process end.** When the activity finishes, its process is killed: a cached process would start the next game with
  the engine's statics of this one.
- **Volume.** The volume keys move the media volume, not the ringer's.
- **Orientation.** The game plays sideways only (either way, never upright), on phones, tablets and an unfolded
  foldable. One posture turns: a foldable's nearly square inner screen (sides within 1.25 of each other) while it is
  half open (hinge from 30° to 147.5°), because the DS format needs it. The rule reads the whole display, not the
  window. SDL asks for its own orientations on every surface change, so the rule replaces whatever it asks for; a
  configuration change or entering and leaving that posture applies it again. Android 17 ignores a fixed orientation on
  screens of 600 dp and up except for games: the launcher's manifest says it is one.
- **Hinge.** The fold angle lets the game tell the DS posture (half open, game above, panel below). It is an
  on-change sensor: after a pause the previous angle stays until the hinge moves.
- **Shake.** Shaking charges the battle finisher (the L1/R1 mashing). A low-pass filter removes gravity from the
  accelerometer; a jolt past 7 m/s² counts, at most once every 120 ms.
- **Battery.** Read from the sticky `ACTION_BATTERY_CHANGED` broadcast, so no receiver is registered.
- **Full screen.** The system bars are hidden whenever the window gains focus (a swipe from the edge shows them for a
  moment); the game draws under a camera cutout (the theme's `layoutInDisplayCutoutMode`).
- **Refresh rate.** 60 or 120 Hz, or 0 to let the system choose again. It is a preference: a screen without that rate
  keeps its own.
- **Back to the launcher.** `RestartActivity` runs in its own process (`:restart`) with a transparent theme. The game
  saves, starts it with its pid and ends; it polls `/proc/<pid>` every 100 ms and stops the game after 4 s if its audio
  or network threads hold it, then brings the app's launch activity to the front with `REORDER_TO_FRONT` (not
  `CLEAR_TASK`: the launcher's process and page stay as the player left them) and kills its own process.

## What is desktop-only

| PC feature | On Android |
|---|---|
| Downloading, updating and rolling back the game | Hidden: there are no game packages for Android to download; the game is in the APK |
| The launcher updating itself | Hidden: the APK is updated as a whole, outside the launcher |
| The GPU check, the graphics steps, the launch mode and the driver pages | Replaced: the phone's declared Vulkan version and its GPU name give the check, and an automatic graphics preset (`graphics_preset/`) the flags; no driver pages, no steps |
| Extra arguments and environment variables for the game | The arguments reach the game; environment variables do not (the game starts through an intent) |
| Moving the data folder, opening the logs folder | Disabled: the storage is private and fixed |
| The beta key kept in the system keyring by older launchers | Not read: Android has no such keyring; a key built into the launcher works |
| News, the release check, settings, languages | As on PC |
| Add-ons | Listed, turned on and off and run as on PC; installing one from a file needs the same copy as the disc and comes later |
| The player's custom images | Later: they need a picker for folders |

The launcher's backend decides these per platform (`cfg(target_os = "android")`) and the status it sends the page
says it runs on Android (`platform` is `android-aarch64` or `android-x86_64`), which the page uses to hide what does
not apply. Every new string is in the nine languages.

## Building

The project's containers have no Android SDK: the SDK and the NDK come from GitHub's runners or the developer's
machine. `.github/workflows/build.yml` builds the bundle against the pinned engine. `ci.yml` runs it for every pull
request and every push to `main`, and every Monday (or by hand with an engine branch or commit) against the engine's
newer code, so a change there that breaks Android shows up before the submodule moves. `release.yml` publishes it.

Each build job runs `tools/build_ci.sh <preset>` in the engine's development image
(`engine/packages/tooling/ci/image.sh dev`: pulled when this repository may read the engine's package, else built from
`engine/.devcontainer`), which configures the engine with `tools/configure.sh <preset>` into `build/<preset>` and builds
it. Each job keeps its own vcpkg binary cache and compiler cache (`vcpkg-android-<abi>-`, `ccache-android-<abi>-`; the
older copies are deleted, so one per job is kept; pull requests save none):

1. **libs** (three jobs in parallel):
   - `arm64-v8a` and `x86_64` (presets `android-arm64-game`, `android-x64-game`): the NDK and the vcpkg overlay
     triplets `arm64-android-libcxx` and `x64-android-libcxx` (`triplets/`, before the engine's own) build
     `libdwe-game.so` and the phone's `dwx` (targets `game` and `dwx_cli`, `DWE_PACKAGE` on, the engine's manifest with
     SDL3 and the rest of the game's libraries). The host tools (slangc for the shaders) come from the engine's triplet
     `x64-linux-libcxx-release`.
   - `host` (preset `linux-dwx`): a `dwx` for the runner, `DWE_DWX_ONLY` with the manifest `vcpkg-dwx/vcpkg.json`,
     cooks the team's packs and the classic UI's into `.pak` archives
     (`engine/packages/tooling/package/cook_team_packs.sh`); they hold nothing read from a disc, so the same bytes serve
     both ABIs.
2. **bundle**: `tools/stage_game.sh <build> <abi>` stages each ABI's stripped `libdwe-game.so` and `libdwx.so` into
   `jniLibs/<abi>`, the packs and `EXTRACTOR_VERSION` into `assets/` and the game's Java into `game-java/`, packed as
   `dwe-android-game-<version>.tar.xz`.

### The game bundle

| Path | What |
|---|---|
| `jniLibs/<abi>/libdwe-game.so` | The game, stripped (`arm64-v8a`, `x86_64`) |
| `jniLibs/<abi>/libdwx.so` | The phone's `dwx`, stripped |
| `jniLibs/<abi>/libdwe-probe.so` | The probe that runs the engine's own GPU check |
| `assets/EXTRACTOR_VERSION` | The extractor version of that engine |
| `assets/packs/*.pak` | The team's packs and the classic UI, cooked |
| `game-java/game/`, `game-java/sdl/` | The game's activities and SDL's Java, which must match the libraries |

dw-launcher's release extracts it into its Gradle project's `src/main` and compiles `game-java` with its own code.

### Releases

`release.yml` runs by hand and needs the engine submodule on a dw-engine release tag: this repository's release gets
the same tag, the bundle and `SHA256SUMS`. The order:

1. a dw-engine release;
2. here, the submodule moved to its tag (`git -C engine checkout <tag>`, `git -C engine submodule update --init`,
   commit `engine`), merged;
3. *Actions → Release → Run workflow* here;
4. dw-launcher's release, which takes the newest bundle from here; with `trial` it is a prerelease, tried with *Emulators*
   before it becomes a normal one;
5. the launcher's version raised in dw-engine (`packages/tooling/package/launcher-version`).

The APK's signing key stays in dw-engine, whose release signs the APKs dw-launcher builds
([Android in dw-engine](https://indie-modding-games.github.io/dw-engine/architecture/android)).

### Checks

| Script | What it checks |
|---|---|
| `tools/check_java.sh` | `java/` compiles against the SDK's `android.jar` (JDK 17) |
| `tools/check_pins.sh` | `vcpkg-dwx/vcpkg.json` has the engine's vcpkg baseline |

### Emulated phones and tablets

`.github/workflows/emulators.yml` tries the newest released x86_64 APK (or the one of a release you name) by hand,
every day when there is an APK it has not tried, and when its own scripts change on `main`. It tests a published APK, so
a change of the game shows here once a release carries it. `repository: dw-launcher` takes the APK of a launcher that
dw-engine has not shipped yet, and the small phones also check that a larger system text keeps the launcher's page.

| Case | What it checks |
|---|---|
| Android 14, 15 and 16, each with a small phone, a big one, a tablet and a foldable | Install, every screen of the launcher (a shot, and what overflows or is under 44 px), the engine's own GPU check, and the engine started with its test scene and interface demo, also after going home and back |
| Android 13, on the same four screens | The same up to the GPU check, and that the launcher refuses the game: Google's image declares Vulkan 1.1 there and the game takes 1.2 at least. **The game is not tried on Android 13** |
| Android 14 with SwiftShader | A GPU without 64-bit integers in shaders: a launcher that carries the probe has to refuse it as the engine does |
| Android 16 with 16 KB memory pages | The libraries load there |
| Android 12 | The install is refused |

`expected_game` (`tools/emulator/profiles.sh`) says how the game has to end in each case, so a launcher or an engine that
refuses a device it should take is a failure, not a skip. On Android 13 the emulator itself aborts a second after the
game starts (`Unhandled Vulkan structure type` in `emulator.log`); the same APK runs on the same emulator with the newer
images, so the image's older Vulkan driver is the likely cause. One case starts the game there anyway, after its results, to keep the log (`refused-game`).

The interface demo needs a `base` pack because the APK's packs depend on it. The player's comes from the disc, so an empty
one takes its place (`tools/emulator/demo_content`): the demo draws the HUD of the modern skin over a test map.

Every `adb` call has a limit (`tools/emulator/adb.sh`) and `logcat.txt` is written while the device runs, so one that dies
fails in a few minutes with its log and the emulator's last fatal line in `result.json`. `tools/emulator/tests/run_case_test.sh`
checks all this against a fake `adb`.

The screens are set on one virtual device with `wm size` and `wm density` (`tools/emulator/profiles.sh`). Android accepts up
to three times the device's own screen, 720x1280 here (`tools/emulator/avd.sh`), and a case whose screen comes out smaller
than asked fails. On phones the tour also goes through what the launcher keeps behind "More". The GPU is
Mesa's lavapipe, which runs on the processor. So a green run says nothing about the drivers of real phones (Adreno,
Mali, PowerVR) nor about speed. No content of the original game is used: what comes after choosing the disc is not
tried. The `contact-sheet` artifact joins the shots of every case.

`tools/emulator/local.sh <APK>` plays the same screens on a Linux PC, one emulator at a time, and ends with the same
sheets. It needs `/dev/kvm` (virtualization on in the BIOS) and downloads nothing unless you pass `--install`: without it,
it lists what is missing (the emulator and one system image of about 1.5 GB per Android version).

`probe/dwe_probe.c` is a small program that loads `libdwe-game.so` and calls its `main`, so the engine can answer
`--check-system` without its activity. The bundle carries it as `libdwe-probe.so`.

### The developer build (`android.sh`)

`android.sh` is the entry point (commands `doctor`, `build`, `package`, `install`, `run`, `log`, `all`, the
default; `--help` lists the options). Its parts live in `tools/`, one file per job:

| File | Job |
|---|---|
| `lib.sh` | Constants (package, activity, preset, ABI, paths) and tool discovery: SDK, NDK, `llvm-strip`, host `dwx`, Tauri CLI, the newest APK, the build lock |
| `doctor.sh` | The tool check: a table of label, probe, need and hint rows read by one loop |
| `configure.sh` | The engine's CMake configuration for each build, in `build/<preset>` |
| `build.sh` | `cmake --build` of `game` and `dwx_cli`, configured first when needed |
| `package.sh` | Stages fonts, the phone's `dwx` and the game, runs `tauri android build` and checks the APK |
| `device.sh` | Picks the phone, installs, runs and reads its log |
| `build_ci.sh` | CI's builds in the development image: the game and `dwx` of an ABI, or the host `dwx` that cooks the packs |

`tools/stage_game.sh` sources `lib.sh` too. What the scripts guard against:

- cmake wants the NDK in the system's form (`C:\...` on Windows), the packager in the shell's (`/c/...`); Git Bash's
  path rewriting (`MSYS_NO_PATHCONV`) is turned off so real Windows paths reach the SDK tools.
- A build that fails quietly would leave the old APK: every step fails loudly, and the APK must be newer than the
  engine's library, its Java, the staged packs and the launcher's sources.
- Two builds at once break each other: `build/android.lock` lets one run.
- It installs only this app's package, over itself (`adb install -r`): never a clear or an uninstall. The older
  packages of this work (`com.indiemoddinggames.dwe`, `org.indie_modding_games.dwe_launcher`) are not touched.
- Without a listed device it looks up wireless debugging over mDNS, whose port changes.
- The Tauri CLI is `cargo tauri`, `tauri` on the `PATH`, `DWE_TAURI_CLI=<path>` or `~/.dwe-tools/tauri-cli`
  (`npm install @tauri-apps/cli@2`); Gradle's Rust task runs `tauri` by name, so a CLI found by path is put on the
  `PATH`. Cargo needs the `aarch64-linux-android` target.
- Environment: `ANDROID_HOME` / `ANDROID_SDK_ROOT` (or Android Studio's folder), `DWE_ANDROID_NDK` /
  `ANDROID_NDK_HOME` (else the SDK's newest NDK), `VCPKG_ROOT`, `ANDROID_SERIAL`, `DWE_DWX`, `DWE_ENGINE_DIR` (another
  engine checkout than the submodule), `DWE_LAUNCHER_DIR` (dw-launcher, beside this repository by default).
- The launcher runs its own `dwx`: the phone's build, stripped, goes into `jniLibs` as `libdwx.so` (an app may only
  run programs from its library folder) and its extractor version into `assets/EXTRACTOR_VERSION`. The launcher's
  fonts are copied from the game pack. None of it is versioned (`gen/android/app/.gitignore`).

## The NDK and C++26

`dwx` is C++26 built with Clang and libc++ 22 on PC ([ADR 0002](https://indie-modding-games.github.io/dw-engine/adr/0002-cpp26)). The NDK ships its own Clang
and libc++ from one LLVM revision; **NDK r30** (`30.0.16248370`, LLVM `clang-r574158c`, the LLVM 22 development
branch) is the one used, with `c++_static` (libc++ linked into `libdwx.so`, as libc++ is linked statically on Linux and
macOS), Android 13 (API 33) as the minimum of the app (the game's) and 16 KB aligned pages
(`tools/check_pages.sh` stops the staging if a library is not). When it lags behind what the code uses,
in this order: a small shim in `core`, as the engine has for floating-point `std::from_chars` on older Apple libc++
(`engine/packages/engine/core`); a newer NDK; or our own Clang and libc++ built for Android against the NDK's sysroot, as
`engine/packages/tooling/package/macos_cross_libs.sh` does for Intel Macs.

The CMake side lives in `cmake/toolchains/android-ndk-libcxx.cmake`, shared by `tools/configure.sh` and the
`arm64-android-libcxx` and `x64-android-libcxx` triplets:

- `cmake/find_android_ndk.cmake` finds the NDK: `DWE_ANDROID_NDK`, then `ANDROID_NDK_HOME`, then the newest
  NDK of the SDK (`ANDROID_HOME`, `ANDROID_SDK_ROOT` or Android Studio's folder on Windows). It stops with a clear
  message before CMake's or vcpkg's compiler detection fails with an unrelated one, and exports `ANDROID_NDK_HOME`,
  which vcpkg's own Android toolchain reads.
- For a vcpkg port the toolchain does what vcpkg's `scripts/toolchains/android.cmake` does, because vcpkg does not pass
  `VCPKG_ROOT` to the process that builds a port. The ABI comes from the triplet and the API level from its
  `VCPKG_CMAKE_SYSTEM_VERSION`. The ports' assembly (aom's NEON code) is built with the NDK's Clang, since the NDK has
  no plain `as`; the NDK's own `lib` folder is ignored by `find_library`; and the triplet's flags reach the
  try-compile projects.
- The engine's own build has no triplet: the toolchain sets API 33 (the engine calls Vulkan 1.3 functions directly,
  which the NDK's `libvulkan.so` exports from that level on) and `arm64-v8a` unless the build names another ABI
  (`android-x64-game` names `x86_64`).
- The triplets add `-ffile-prefix-map` to keep the build machine's folder out of the programs, except when that
  folder has a space: the flag reaches the compiler unquoted and would split.

## Versions and devices

| Item | Choice | Why |
|---|---|---|
| ABI | `arm64-v8a`; `x86_64` for the emulator | Phones are 64-bit ARM; CI's emulator is x86_64 |
| Minimum Android | API 33 (Android 13) | The game needs Vulkan 1.3, which Android 13 phones carry. The launcher alone would work from API 29 (the rule that only the library folder may hold programs is settled there, and `posix_spawn` is in bionic from API 28): the API 29 of ADR 0027 is that of the launcher alone |
| Target | API 37 | The newest, as the Tauri template sets it; the stores ask for at least 35 |
