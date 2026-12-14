# Android launcher

The launcher (`apps/launcher`, Tauri 2) also builds as an Android app. It does on a phone what it does on PC: it reads
the player's own disc image with `dwx`, with the same screens, choices and progress, and keeps the extracted content
ready for the game. Nothing of the original game is in the app. The decision is in
[ADR 0027](../adr/0027-android-as-a-target.md). The game is in the same APK, as a second activity in its own process:
this page ends at the [hand-off](#hand-off-to-the-game), and
[android-launcher-bridge.md](android-launcher-bridge.md) describes the one-app build, the content writes and the game's
side.

## What the APK holds

| Part | On Android | From |
|---|---|---|
| Launcher | `MainActivity`, Tauri's activity with the launcher's web UI | `apps/launcher` (the same crate as on PC, built as `libdwe_launcher.so`) |
| Disc reader | `libdwx.so`: the `dwx` program under a library's name, one per ABI | `apps/dwx`, cross-compiled with the NDK |
| Game | `DweActivity` (SDL, process `:game`) with `libdwe-game.so` and the team's packs | `apps/game`, staged by `packages/tooling/stage_android_game.sh` |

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
   [android-launcher-bridge.md](android-launcher-bridge.md#writing-the-content-directstorage)).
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
- **At the game's start** (`apps/game/src/launcher_hand_off.cpp`): content that is missing, or of another extractor
  version, sends the player back to the launcher; otherwise the player's own images (Settings > Images) join the mods
  and the screen is asked for the refresh rate chosen in the launcher.
- **Exit.** The game reports problems in its own log; quitting goes back to the launcher (`RestartActivity`).

A game shipped as another package could use the same action without `setPackage`, but it could not read the
launcher's private storage: it would need a `FileProvider` grant for `content`. One APK avoids that.

### The launcher's choices in `settings.yaml`

The launcher writes some of the player's choices into the game's `settings.yaml`, and the game reads them at start
(`apps/game/src/launcher_choices/`). A key that is missing keeps the default.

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

## The game's activity (`apps/game/android`)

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

The game calls these by name and JNI signature (`apps/game/src/platform/android/ActivityMethods.hpp`), so renaming one breaks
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
- **Orientation.** A phone, or a foldable's cover screen, plays sideways only (either way, never upright); a tablet or
  an unfolded foldable turns freely. The rule reads the whole display (shortest side under 600 dp is small), not the
  window: a letterboxed window on a foldable's inner screen would otherwise lock itself to landscape. SDL asks for its
  own orientations on every surface change, so the rule replaces whatever it asks for, and a configuration change
  (folding or unfolding) applies it again.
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

`.github/workflows/android.yml` builds the APKs on GitHub's runners; the project's containers have no Android SDK. It
has no trigger of its own on `main`: `release.yml` calls it (`workflow_call`) for every release whose APKs changed, so
a merge builds them once, and *Actions → Android → Run workflow* builds them by hand.

The CI APK is the whole app, as `packages/tooling/android.sh` builds it on a developer's machine: the launcher, the engine's
library, the phone's `dwx` and the cooked team packs. Each build job runs `packages/tooling/android/build_ci.sh <preset>` in the
development image, with its own vcpkg binary cache and compiler cache (`vcpkg-android-<abi>-`, `ccache-android-<abi>-`;
the older copies are deleted, so one per job is kept):

1. **build** (three jobs in parallel):
   - `arm64-v8a` and `x86_64` (presets `android-arm64-game`, `android-x64-game`): the NDK and the vcpkg overlay
     triplets `arm64-android-libcxx` and `x64-android-libcxx` build `libdwe-game.so` and the phone's `dwx` (targets
     `game` and `dwx_cli`, `DWE_PACKAGE` on, the root manifest with SDL3 and the rest of the game's libraries). The
     host tools (slangc for the shaders) come from the triplet `x64-linux-libcxx-release`.
   - `host` (preset `linux-dwx`): a `dwx` for the runner, `DWE_DWX_ONLY` with the manifest `packages/tooling/android/vcpkg.json`,
     cooks the team's packs into `.pak` archives (`packages/tooling/package/cook_team_packs.sh`); they hold nothing read from a
     disc, so the same bytes serve both ABIs.
2. **apk**: `packages/tooling/stage_android_game.sh <build> <abi>` stages each ABI's stripped `libdwe-game.so` and `libdwx.so`
   into `jniLibs/<abi>`, and the packs and `EXTRACTOR_VERSION` into the assets. Then JDK 17, the Android SDK, the Rust
   Android targets and the Tauri CLI build the launcher (`tauri android build --debug`) around them, signed with the
   debug key and without the Rust debug info.
   Like the computers' launchers it carries the beta gateway, the beta key, the links and the public key that checks the
   team's packs (the repository's variables and `DWE_BETA_KEY`), and a step checks they are in `libdwe_launcher.so`. One
   APK per ABI makes the `launcher-android` artifact: `dwe-launcher_<launcher version>_android-arm64.apk` and
   `dwe-launcher_<launcher version>_android-x86_64.apk`.

### In the releases

Every release (`release.yml`, apps/docs/modules/apps/launcher.md) carries both APKs, each with its `.sig` like the
launcher's other files, and promoting it to the stable release keeps them. Plan decides with
`packages/tooling/ci/launcher_reuse.sh --android` whether they are built again: only when something they are built from changed
since the previous release (the launcher, the game's and `dwx`'s packages and everything they depend on, as
`packages/tooling/packages.py inputs 'game...' 'dwx...'` lists them without their tests, the content, the toolchain files, the
development image, the Android scripts, `android.yml` or `release.yml`), or when that release
lacks them or they do not carry this run's values. Otherwise its APKs are published again as they are. Since the APKs
carry the game, most merges rebuild them: the build jobs run beside the release's other jobs, so with warm caches the
APKs make such a release about 20 minutes long, and a cold vcpkg cache (a new port, triplet or image) about an hour,
once. The `android`
job runs on ubuntu beside the other jobs, and only the publish job holds the keystore: it signs the APKs built in that
run again with the release key (`apksigner`), checks that every APK, reused ones too, has the game
(`libdwe-game.so`, `libdwx.so`, `assets/packs/game.pak`, `assets/EXTRACTOR_VERSION`) and that key's certificate alone, and only then signs them for the release like the other files. They stay debug builds (Gradle's
`debug` type, debuggable) with another signature: the `release` type turns on R8, which would need keep rules for the
Java that SDL and the game call through JNI and a test on a phone.

Android installs an update only when it is signed with the same key as the installed app. The debug key is a new one on
every CI run, so a debug-signed APK never updates the previous one; the release key is fixed.

**The release keystore**, created once, on a trusted computer and outside the repository:

```bash
keytool -genkeypair -keystore dwe-release.jks -storetype PKCS12 -alias dwe -keyalg RSA -keysize 4096 \
  -validity 36500 -dname "CN=dwe"
```

It asks for a password; a PKCS12 keystore uses it for the key too, as `release.yml` expects. Then, on GitHub
(*Settings → Secrets and variables → Actions*):

- `DWE_ANDROID_KEYSTORE`: the keystore in base64, one line (`base64 -w0 dwe-release.jks`);
- `DWE_ANDROID_KEYSTORE_PASSWORD`: its password.

While either is missing, `release.yml`'s plan stops with a message that names them and nothing is published.

**Keep a backup of the keystore and its password** (a password manager, an offline copy). Lost, no new APK can update
the installed app: every player has to uninstall it, losing what the app keeps (the content, the saves and the packs),
and install the new one. A leaked one lets anyone ship an update to installed apps: replace it then, which costs the same
uninstall.

### The developer build (`packages/tooling/android.sh`)

`packages/tooling/android.sh` is the entry point (commands `doctor`, `build`, `package`, `install`, `run`, `log`, `all`, the
default; `--help` lists the options). Its parts live in `packages/tooling/android/`, one file per job:

| File | Job |
|---|---|
| `lib.sh` | Constants (package, activity, preset, ABI, paths) and tool discovery: SDK, NDK, `llvm-strip`, host `dwx`, Tauri CLI, the newest APK, the build lock |
| `doctor.sh` | The tool check: a table of label, probe, need and hint rows read by one loop |
| `build.sh` | `cmake --build` of `game` and `dwx_cli` |
| `package.sh` | Stages fonts, the phone's `dwx` and the game, runs `tauri android build` and checks the APK |
| `device.sh` | Picks the phone, installs, runs and reads its log |
| `build_ci.sh` | CI's builds in the development image: the game and `dwx` of an ABI, or the host `dwx` that cooks the packs |

`packages/tooling/stage_android_game.sh` sources `lib.sh` too. What the scripts guard against:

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
  `ANDROID_NDK_HOME` (else the SDK's newest NDK), `VCPKG_ROOT`, `ANDROID_SERIAL`, `DWE_DWX`.
- The launcher runs its own `dwx`: the phone's build, stripped, goes into `jniLibs` as `libdwx.so` (an app may only
  run programs from its library folder) and its extractor version into `assets/EXTRACTOR_VERSION`. The launcher's
  fonts are copied from the game pack. None of it is versioned (`gen/android/app/.gitignore`).

## The NDK and C++26

`dwx` is C++26 built with Clang and libc++ 22 on PC ([ADR 0002](../adr/0002-cpp26.md)). The NDK ships its own Clang
and libc++ from one LLVM revision; **NDK r30** (`30.0.16248370`, LLVM `clang-r574158c`, the LLVM 22 development
branch) is the one used, with `c++_static` (libc++ linked into `libdwx.so`, as libc++ is linked statically on Linux and
macOS), Android 13 (API 33) as the minimum of the app (the game's) and 16 KB aligned pages. When it lags behind what the code uses, in this
order: a small shim in `core`, as the engine has for floating-point `std::from_chars` on older Apple libc++
(`core/number_text.hpp`); a newer NDK; or our own Clang and libc++ built for Android against the NDK's sysroot, as
`packages/tooling/package/macos_cross_libs.sh` does for Intel Macs.

The CMake side lives in `packages/tooling/cmake/toolchains/android-ndk-libcxx.cmake`, shared by the engine's presets and the
`arm64-android-libcxx` and `x64-android-libcxx` triplets:

- `packages/tooling/cmake/find_android_ndk.cmake` finds the NDK: `DWE_ANDROID_NDK`, then `ANDROID_NDK_HOME`, then the newest
  NDK of the SDK (`ANDROID_HOME`, `ANDROID_SDK_ROOT` or Android Studio's folder on Windows). It stops with a clear
  message before CMake's or vcpkg's compiler detection fails with an unrelated one, and exports `ANDROID_NDK_HOME`,
  which vcpkg's own Android toolchain reads.
- For a vcpkg port the toolchain does what vcpkg's `scripts/toolchains/android.cmake` does, because vcpkg does not pass
  `VCPKG_ROOT` to the process that builds a port. The ABI comes from the triplet and the API level from its
  `VCPKG_CMAKE_SYSTEM_VERSION`. The ports' assembly (aom's NEON code) is built with the NDK's Clang, since the NDK has
  no plain `as`; the NDK's own `lib` folder is ignored by `find_library`; and the triplet's flags reach the
  try-compile projects.
- The engine's own build has no triplet: the toolchain sets API 33 (the engine calls Vulkan 1.3 functions directly,
  which the NDK's `libvulkan.so` exports from that level on) and `arm64-v8a` unless the preset names another ABI
  (`android-x64-game` names `x86_64`).
- The triplets add `-ffile-prefix-map` to keep the build machine's folder out of the programs, except when that
  folder has a space: the flag reaches the compiler unquoted and would split.

## Versions and devices

| Item | Choice | Why |
|---|---|---|
| ABI | `arm64-v8a`; `x86_64` for the emulator | Phones are 64-bit ARM; CI's emulator is x86_64 |
| Minimum Android | API 33 (Android 13) | The game needs Vulkan 1.3, which Android 13 phones carry. The launcher alone would work from API 29 (the rule that only the library folder may hold programs is settled there, and `posix_spawn` is in bionic from API 28): the API 29 of ADR 0027 is that of the launcher alone |
| Target | API 37 | The newest, as the Tauri template sets it; the stores ask for at least 35 |
