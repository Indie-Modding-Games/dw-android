Java side of SDL 3.4.18 for Android (`android-project/app/src/main/java/org/libsdl/app/` of the release the vcpkg
baseline builds), unchanged: SDL's native code (the static library of vcpkg) calls into these classes by name, so they
must match its version. When the baseline moves SDL to another version, copy these files again from that release.
SDL is under the zlib license (LICENSE.txt).
