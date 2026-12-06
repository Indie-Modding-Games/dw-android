# Sets DWE_ANDROID_NDK (and ENV{ANDROID_NDK_HOME}) or stops; see apps/docs/architecture/android.md.

set(dwe_android_ndk_toolchain "build/cmake/android.toolchain.cmake")

if(DEFINED ENV{DWE_ANDROID_NDK})
    set(DWE_ANDROID_NDK "$ENV{DWE_ANDROID_NDK}")
elseif(DEFINED ENV{ANDROID_NDK_HOME})
    set(DWE_ANDROID_NDK "$ENV{ANDROID_NDK_HOME}")
else()
    foreach(sdk IN ITEMS "$ENV{ANDROID_HOME}" "$ENV{ANDROID_SDK_ROOT}" "$ENV{LOCALAPPDATA}/Android/Sdk")
        if(sdk AND IS_DIRECTORY "${sdk}/ndk")
            file(GLOB ndks LIST_DIRECTORIES true "${sdk}/ndk/*")
            list(SORT ndks COMPARE NATURAL ORDER DESCENDING)
            if(ndks)
                list(GET ndks 0 DWE_ANDROID_NDK)
                break()
            endif()
        endif()
    endforeach()
endif()

if(NOT DWE_ANDROID_NDK OR NOT EXISTS "${DWE_ANDROID_NDK}/${dwe_android_ndk_toolchain}")
    message(FATAL_ERROR "No Android NDK found: install NDK r29 (Android Studio's SDK Manager) and set DWE_ANDROID_NDK "
                        "or ANDROID_NDK_HOME to its folder")
endif()
set(ENV{ANDROID_NDK_HOME} "${DWE_ANDROID_NDK}")
set(DWE_ANDROID_NDK_TOOLCHAIN "${DWE_ANDROID_NDK}/${dwe_android_ndk_toolchain}")
