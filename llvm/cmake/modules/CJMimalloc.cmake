# Optional mimalloc integration for Cangjie LLVM tools (opt, llc, lld) on Unix
# (Linux x64/aarch64 and macOS arm64/x64).
#
# Controlled by -DCJ_MIMALLOC_SOURCE_DIR=<path-to-vendored-mimalloc>.
# When empty (the default), this module is a complete no-op with zero changes
# to targets, flags, or libraries.
#
# Hard isolation invariant:
#   - mimalloc is NEVER linked into libLLVM-15.so / libLLVM.dylib or
#     LLVMSupport; it is compiled as an OBJECT library (cj_mimalloc_obj) and
#     linked solely into opt, llc, and lld.
#   - Windows / MinGW is out of scope: the option is ignored there with a
#     status message, and no target, library, or export set is touched.

set(_CJ_MIMALLOC_ACTIVE FALSE)

if(CJ_MIMALLOC_SOURCE_DIR)
  if(WIN32 OR MINGW)
    message(STATUS "CJ_MIMALLOC_SOURCE_DIR is Unix-only; skipping on Windows/MinGW")
  elseif(LLVM_USE_SANITIZER)
    message(STATUS "CJMimalloc: disabled because LLVM_USE_SANITIZER=${LLVM_USE_SANITIZER}")
  else()
    string(REGEX REPLACE "(/|\\\\)$" "" _cj_mimalloc_dir "${CJ_MIMALLOC_SOURCE_DIR}")
    if(NOT EXISTS "${_cj_mimalloc_dir}/src/static.c" OR NOT EXISTS "${_cj_mimalloc_dir}/include/mimalloc.h")
      message(FATAL_ERROR
        "CJ_MIMALLOC_SOURCE_DIR='${CJ_MIMALLOC_SOURCE_DIR}' must contain src/static.c and include/mimalloc.h")
    endif()

    set(_cj_mimalloc_wrapper "${LLVM_MAIN_SRC_DIR}/cmake/modules/cj_mimalloc_tool.c")

    if(UNIX)
      # Linux (x64/aarch64) & macOS (arm64/x64): single OBJECT library linked
      # exclusively into opt, llc, and lld (never into libLLVM).
      add_library(cj_mimalloc_obj OBJECT EXCLUDE_FROM_ALL "${_cj_mimalloc_wrapper}")
      set_target_properties(cj_mimalloc_obj PROPERTIES
        C_VISIBILITY_PRESET default
        POSITION_INDEPENDENT_CODE ON)
      target_include_directories(cj_mimalloc_obj PRIVATE
        "${_cj_mimalloc_dir}/include"
        "${_cj_mimalloc_dir}/src")
      if(APPLE)
        target_compile_definitions(cj_mimalloc_obj PRIVATE
          MI_MALLOC_OVERRIDE=1
          MI_OSX_ZONE=1
          MI_OSX_INTERPOSE=0)
      else()
        target_compile_definitions(cj_mimalloc_obj PRIVATE
          MI_MALLOC_OVERRIDE=1)
      endif()
      target_compile_options(cj_mimalloc_obj PRIVATE
        -std=gnu11
        -O2
        -fPIC
        -fvisibility=default
        -w)
      set(_CJ_MIMALLOC_ACTIVE TRUE)
      message(STATUS "CJMimalloc: enabled (Unix tool-only cj_mimalloc_obj) from ${_cj_mimalloc_dir}")
    else()
      message(STATUS "CJMimalloc: unsupported host/target platform for CJ_MIMALLOC_SOURCE_DIR; skipping")
    endif()
  endif()
endif()

# Called exclusively by opt, llc, and lld CMakeLists.txt.
function(cj_link_mimalloc_to_tool target)
  if(NOT TARGET "${target}")
    return()
  endif()
  if(TARGET cj_mimalloc_obj)
    target_link_libraries("${target}" PRIVATE $<TARGET_OBJECTS:cj_mimalloc_obj>)
    if(NOT APPLE)
      # Guarantee .dynsym exports malloc/free/mi_malloc/operator new even if
      # LLVM_ENABLE_PLUGINS=OFF, and ensure pthread symbols resolve directly
      # when LLVM_LINK_LLVM_DYLIB=ON on older glibc.
      set_target_properties("${target}" PROPERTIES ENABLE_EXPORTS ON)
      if(LLVM_PTHREAD_LIB)
        target_link_libraries("${target}" PRIVATE ${LLVM_PTHREAD_LIB})
      endif()
    endif()
  endif()
endfunction()
