# Fuzzes the code that reads GIFs and stickers, in android/app/src/main/cpp. Needs Clang:
#
#     cmake -S fuzz/native -B build/fuzz_native -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++
#     cmake --build build/fuzz_native --parallel
#     mkdir -p build/fuzz_native/gif
#     build/fuzz_native/fuzz_gif -max_total_time=60 build/fuzz_native/gif fuzz/media

cmake_minimum_required(VERSION 3.22.1)
project(stickers_fuzz C CXX)

set(CPP ${CMAKE_SOURCE_DIR}/../../android/app/src/main/cpp)
set(CMAKE_CXX_STANDARD 17)
find_package(Threads REQUIRED)

# Optimized, as sanitizers are slow, but with asserts and readable stack traces. The checks that are
# turned off have false positives in the standard library, and for the callback of sticker_player.cpp.
add_compile_options(-O2 -g -fno-omit-frame-pointer -fsanitize=fuzzer-no-link,address,undefined
        -fno-sanitize-recover=undefined -fno-sanitize=vptr,function)
add_link_options(-fsanitize=address,undefined)
if(ANDROID)
    # Not supported by the NDK. The fuzzers can also run on an emulator, where there is no Clang for the computer.
    add_compile_options(-fno-sanitize-coverage=stack-depth)
endif()

file(GLOB WEBP_SOURCES ${CPP}/libwebp/src/*/*.c ${CPP}/libwebp/sharpyuv/*.c)
add_library(webp-fuzz STATIC ${WEBP_SOURCES})
target_include_directories(webp-fuzz PUBLIC ${CPP}/libwebp)
target_compile_definitions(webp-fuzz PUBLIC HAVE_MALLOC_H HAVE_PTHREAD WEBP_USE_THREAD)

foreach(name gif webp)
    add_executable(fuzz_${name} fuzz_${name}.cpp ${CPP}/gif.cpp ${CPP}/sticker_encoder.cpp
            ${CPP}/sticker_transcoder.cpp ${CPP}/sticker_player.cpp)
    target_include_directories(fuzz_${name} PRIVATE ${CPP})
    target_link_libraries(fuzz_${name} webp-fuzz Threads::Threads)
    target_link_options(fuzz_${name} PRIVATE -fsanitize=fuzzer)
endforeach()
