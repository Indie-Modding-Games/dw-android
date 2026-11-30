# Android launcher

The launcher (`apps/launcher`, Tauri 2) also builds as an Android app. It does on a phone what it does on PC: it reads
the player's own disc image with `dwx`, with the same screens, choices and progress, and keeps the extracted content
ready for the game. Nothing of the original game is in the app. The decision is in
[ADR 0027](../adr/0027-android-as-a-target.md). Running the game itself on Android is separate work: this page ends
at the [hand-off](#hand-off-to-the-game), the point where the game plugs in.

## What the APK holds

| Part | On Android | From |
|---|---|---|
| Launcher | `MainActivity`, Tauri's activity with the launcher's web UI | `apps/launcher` (the same crate as on PC, built as `libdwe_launcher.so`) |
| Disc reader | `libdwx.so`: the `dwx` program under a library's name, one per ABI | `apps/dwx`, cross-compiled with the NDK |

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
   path, so the launcher copies the picked files into `files/disc/` first, after checking the free space. The copy
   shows as a step of the same progress bar.
3. **Extract.** From there it is the PC flow on the copy: identify, extract, cook `base.pak`, the same errors (another
   region, not the game, a damaged image) and the same results.
4. **Clean up.** Once the read ends, well or not, the copy is deleted: it is as large as the disc. The install record still names
   it, so when a new `dwx` must read the disc again the launcher shows the PC notice that the disc moved, and the player
   picks it again.

## Where the files live

Everything is in the app's internal storage (`Context.getFilesDir()`, private to the app and removed with it).
`MainActivity` gives the folders to the Rust side through the environment before the launcher starts
(`DWE_ANDROID_FILES` and `DWE_ANDROID_LIBS`), so finding them needs no JNI.

| Path (under `files/`) | What |
|---|---|
| `settings.json` | The launcher's settings |
| `dwe/` | The launcher's data folder, fixed on Android (the PC option to move it is hidden) |
| `dwe/content/base.pak` | The player's extracted content, cooked (ADR 0017) |
| `dwe/content/install.yaml` | The install record: the extractor version and the disc it was read from |
| `dwe/logs/launcher.log` | The launcher's log; `dwx`'s output goes there too |
| `dwe/addons/` | The installed add-ons |
| `disc/` | The copy of the disc while it is read |

## Hand-off to the game

The game is not in the APK yet. When it comes, it is an activity of this same app, so it reads `files/dwe/content`
directly. The contract:

- **Discovery.** The game's activity declares an intent filter with the action
  `org.indiemoddinggames.dwe.action.PLAY` and the category `DEFAULT`. `MainActivity` looks for it in its own package
  (`setPackage`) at start and tells the launcher through `DWE_ANDROID_GAME` (`1` when found).
- **Play.** With the game found, *Play* starts that activity with the string array extra
  `org.indiemoddinggames.dwe.extra.ARGS`: the command line the PC launcher gives `dwe-game`, namely
  `--content <files>/dwe/content`, the graphics flags the player chose and `--mods <pack>` when custom images are on.
  The game writes its own saves and settings, as on PC.
- **Without the game.** *Play* is replaced by a disabled *Not available on this device yet* and a notice says the
  disc is read and kept ready. Installing from the disc still works, so the content waits for the game.
- **Exit.** The game reports problems in its own log; the launcher reads `files/dwe/logs/game.log` as on PC when the
  game writes there.

A game shipped as another package could use the same action without `setPackage`, but it could not read the
launcher's private storage: it would need a `FileProvider` grant for `dwe/content`. One APK avoids that.

## What is desktop-only

| PC feature | On Android |
|---|---|
| Downloading, updating and rolling back the game | Hidden: there are no game packages for Android to download; the game will come in the APK |
| The launcher updating itself | Hidden: the APK is updated as a whole, outside the launcher |
| The GPU check, the graphics steps, the launch mode and the driver pages | Hidden: they start the game as another program; the game checks its GPU itself |
| Extra arguments and environment variables for the game | Hidden |
| Moving the data folder, opening the logs folder | Hidden: the storage is private and fixed |
| The beta key kept in the system keyring by older launchers | Not read: Android has no such keyring; a key built into the launcher works |
| News, the release check, settings, languages | As on PC |
| Add-ons | Listed, turned on and off and run as on PC; installing one from a file needs the same copy as the disc and comes later |
| The player's custom images | Later: they need a picker for folders |

The launcher's backend decides these per platform (`cfg(target_os = "android")`) and the status it sends the page
says it runs on Android (`platform` is `android-aarch64` or `android-x86_64`), which the page uses to hide what does
not apply. Every new string is in the nine languages.

## Building

`.github/workflows/android.yml` builds the APK on GitHub's runners; the project's containers have no Android SDK. It
runs on pushes to `main` that touch the launcher, `dwx` or their libraries, and by hand (`workflow_dispatch`):

1. **dwx** (one job per ABI): the NDK and two vcpkg overlay triplets (`arm64-android-libcxx`, `x64-android-libcxx`)
   build only `dwx` and the libraries it needs (`DWE_DWX_ONLY`, with the manifest `tooling/android/vcpkg.json`):
   `core`, `assets`, `scene`, `field` (the map rules the reach check reads), `formats`, libyaml, EnTT, glm, lodepng, cgltf, zstd, Opus, libopusenc, KTX, AV1 and Lua.
2. **apk**: JDK 17, the Android SDK, the Rust Android targets and the Tauri CLI build the launcher
   (`tauri android build --debug`) with `libdwx.so` in `jniLibs`, signed with the debug key and without the Rust debug info. One APK per ABI
   (`arm64-v8a`, `x86_64`) makes the `dwe-android-launcher` artifact.

## The NDK and C++26

`dwx` is C++26 built with Clang and libc++ 22 on PC ([ADR 0002](../adr/0002-cpp26.md)). The NDK ships its own Clang
and libc++ from one LLVM revision; **NDK r30** (`30.0.16248370`, LLVM `clang-r574158c`, the LLVM 22 development
branch) is the one used, with `c++_static` (libc++ linked into `libdwx.so`, as libc++ is linked statically on Linux and
macOS), Android 10 (API 29) as the minimum and 16 KB aligned pages. When it lags behind what the code uses, in this
order: a small shim in `core`, as the engine has for floating-point `std::from_chars` on older Apple libc++
(`core/number_text.hpp`); a newer NDK; or our own Clang and libc++ built for Android against the NDK's sysroot, as
`scripts/package/macos_cross_libs.sh` does for Intel Macs.

## Versions and devices

| Item | Choice | Why |
|---|---|---|
| ABI | `arm64-v8a`; `x86_64` for the emulator | Phones are 64-bit ARM; CI's emulator is x86_64 |
| Minimum Android | API 29 (Android 10) | The rule that only the library folder may hold programs (W^X) is settled from API 29, and `posix_spawn` is in bionic from API 28 |
| Target | API 37 | The newest, as the Tauri template sets it; the stores ask for at least 35 |
