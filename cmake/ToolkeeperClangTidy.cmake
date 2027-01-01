# ==============================================================================
# Module: ToolkeeperClangTidy
#
#   toolkeeper_clang_tidy()        run clang-tidy beside each compile
#   toolkeeper_clang_tidy_cuda()   run clang-tidy on a target's CUDA sources
#
# Toolkeeper.cmake includes this file: a project loads that one, with
# find_package(Toolkeeper) or by its path, and has every function.
# ==============================================================================
include_guard(GLOBAL)

# toolkeeper_clang_tidy([LANGUAGES <language>...] [REQUIRED])
#
# Runs the manifest's clang-tidy beside each compile, for the targets made
# after the call in its directory and below, with the manifest's `config` and
# `args`. The languages are C, CXX, OBJC and OBJCXX unless others are named.
# What it reports is the compiler's to report: a warning it treats as an
# error fails the compile.
function(toolkeeper_clang_tidy)
  _toolkeeper_beside_compile(clang_tidy CLANG_TIDY "C;CXX;OBJC;OBJCXX" "no source is checked beside its compile")
endfunction()

# toolkeeper_clang_tidy_cuda(<target> FILES <file>... [ARGS <argument>...]
#                            [REPORT] [REQUIRED])
#
# Runs the manifest's clang-tidy on the CUDA sources FILES each time <target>
# is linked. CMake gives clang-tidy no CUDA compile, and the compile database
# holds the CUDA compiler's command, which Clang cannot read: each file is
# given Clang's own, written from the target's include directories,
# definitions, language standard and first numbered CUDA architecture, and
# from the CUDA toolkit the project's CUDA language found. ARGS follow the
# manifest's `config` and `args`. With REPORT what clang-tidy finds is
# printed and the build goes on.
#
# Clang's CUDA headers include one that toolkits from 12.0 on no longer
# hold. Where the toolkit lacks it an empty one stands in. Of a toolkit
# newer than it knows Clang warns for every file, which is no finding in
# the file: that one warning is switched off.
function(toolkeeper_clang_tidy_cuda _target)
  cmake_parse_arguments(PARSE_ARGV 1 _arg "REPORT;REQUIRED" "" "FILES;ARGS")
  _toolkeeper_arguments(
    "toolkeeper_clang_tidy_cuda(${_target}) takes FILES <file>... [ARGS <argument>...] [REPORT] [REQUIRED]"
    FILES)
  if(NOT TARGET "${_target}")
    message(FATAL_ERROR "toolkeeper: toolkeeper_clang_tidy_cuda(${_target}) names no target")
  endif()
  if(NOT DEFINED _arg_FILES)
    message(FATAL_ERROR "toolkeeper: toolkeeper_clang_tidy_cuda(${_target}) takes the CUDA sources after FILES")
  endif()
  _toolkeeper_tool(clang-tidy _tidy "${_arg_REQUIRED}" "no CUDA source is checked")
  if("${_tidy}" STREQUAL "")
    return()
  endif()
  if("${CMAKE_CUDA_COMPILER_TOOLKIT_ROOT}" STREQUAL "")
    message(FATAL_ERROR "toolkeeper: toolkeeper_clang_tidy_cuda(${_target}) needs the CUDA toolkit, which the project's CUDA language finds: enable that language first")
  endif()

  set(_system "")
  set(_stub "${CMAKE_BINARY_DIR}/toolkeeper/cuda")
  foreach(_dir IN LISTS CMAKE_CUDA_TOOLKIT_INCLUDE_DIRECTORIES)
    list(APPEND _system -isystem "${_dir}")
    if(EXISTS "${_dir}/texture_fetch_functions.h")
      set(_stub "")
    endif()
  endforeach()
  if(NOT "${_stub}" STREQUAL "")
    file(WRITE "${_stub}/texture_fetch_functions.h" "// Stands in for a header the CUDA toolkit no longer holds.\n")
    list(PREPEND _system -isystem "${_stub}")
  endif()
  set(_std "$<IF:$<BOOL:$<TARGET_PROPERTY:${_target},CUDA_STANDARD>>,$<TARGET_PROPERTY:${_target},CUDA_STANDARD>,$<TARGET_PROPERTY:${_target},CXX_STANDARD>>")
  get_target_property(_architectures "${_target}" CUDA_ARCHITECTURES)
  set(_arch "")
  if("${_architectures}" MATCHES "([0-9]+)")
    set(_arch "--cuda-gpu-arch=sm_${CMAKE_MATCH_1}")
  endif()
  set(_sysroot "")
  if(NOT "${CMAKE_SYSROOT}" STREQUAL "")
    set(_sysroot "--sysroot=${CMAKE_SYSROOT}")
  endif()
  set(_includes "$<TARGET_PROPERTY:${_target},INCLUDE_DIRECTORIES>")
  set(_definitions "$<TARGET_PROPERTY:${_target},COMPILE_DEFINITIONS>")
  # A shell that ends well whatever its command did, for REPORT. The command
  # is its arguments, so no word of it is read as the shell's own.
  set(_first "")
  if(_arg_REPORT)
    set(_first sh -c "\"$0\" \"$@\" || :")
  endif()
  foreach(_file IN LISTS _arg_FILES)
    cmake_path(ABSOLUTE_PATH _file BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
    add_custom_command(
      TARGET "${_target}" POST_BUILD
      COMMAND ${_first} ${_tidy} ${_arg_ARGS} "${_file}" -- -x cuda -Wno-unknown-cuda-version
              "$<$<BOOL:${_std}>:-std=c++${_std}>"
              "--cuda-path=${CMAKE_CUDA_COMPILER_TOOLKIT_ROOT}" ${_arch} ${_sysroot} ${_system}
              "$<$<BOOL:${_includes}>:-I$<JOIN:${_includes},;-I>>"
              "$<$<BOOL:${_definitions}>:-D$<JOIN:${_definitions},;-D>>"
      COMMENT "toolkeeper: clang-tidy ${_file}"
      COMMAND_EXPAND_LISTS VERBATIM)
  endforeach()
endfunction()
