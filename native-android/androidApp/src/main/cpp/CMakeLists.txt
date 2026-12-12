cmake_minimum_required(VERSION 3.22.1)
project(oma_sales_native)

# The upstream llama.cpp Android wrapper enables ARM64 optimisations by default.
# Keep the x86_64 emulator build on its native CPU backend for CI instrumentation.
if(ANDROID_ABI STREQUAL "x86_64")
    set(GGML_CPU_AARCH64 OFF CACHE BOOL "Disable ARM64 backend on x86_64" FORCE)
    set(GGML_DOTPROD OFF CACHE BOOL "Disable ARM dot product on x86_64" FORCE)
    set(GGML_CPU_X86 ON CACHE BOOL "Enable x86 backend for emulator" FORCE)
endif()

add_subdirectory(
    "${CMAKE_CURRENT_LIST_DIR}/../../../../third_party/llama-flutter/android"
    llama_flutter_android
)
