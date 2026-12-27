# ==============================================================================
# Module: Toolkeeper
#
# toolkeeper_init(): give a CMake project the targets its toolkeeper.toml names.
# toolkeeper_upx(): pack an executable the project builds with UPX.
# toolkeeper_sanitizers(): build the targets that follow with the sanitizers
# TOOLKEEPER_SANITIZER names.
# ==============================================================================
include_guard(GLOBAL)

# A keyword given an empty value is parsed as given: the functions refuse it
# themselves, on every CMake version alike.
if(POLICY CMP0174)
  cmake_policy(SET CMP0174 NEW)
endif()

# ------------------------------------------------------------------------------
# Options
# ------------------------------------------------------------------------------

set(_TOOLKEEPER_SOURCE_DIR "${CMAKE_CURRENT_LIST_DIR}/.." CACHE INTERNAL "toolkeeper's source directory")
set(TOOLKEEPER_EXECUTABLE "" CACHE FILEPATH "A toolkeeper executable to use instead of building this source")
# TOOLKEEPER_UPX and TOOLKEEPER_SANITIZER are declared by the functions that
# read them, so a project that calls neither has neither in its cache.

# ------------------------------------------------------------------------------
# Executable
# ------------------------------------------------------------------------------

# The executable the targets call: TOOLKEEPER_EXECUTABLE when given, otherwise
# one built from this source into the project's build directory. cargo is run
# from the build directory, so a toolchain file in this source does not choose
# the compiler: the one on PATH is used, and must be Rust 1.89 or newer.
function(_toolkeeper_executable _out)
  if(NOT "${TOOLKEEPER_EXECUTABLE}" STREQUAL "")
    if(NOT EXISTS "${TOOLKEEPER_EXECUTABLE}")
      message(FATAL_ERROR "toolkeeper: TOOLKEEPER_EXECUTABLE names no file: ${TOOLKEEPER_EXECUTABLE}")
    endif()
    set(${_out} "${TOOLKEEPER_EXECUTABLE}" PARENT_SCOPE)
    return()
  endif()

  find_program(_TOOLKEEPER_CARGO cargo)
  if(NOT _TOOLKEEPER_CARGO)
    message(FATAL_ERROR "toolkeeper: cargo is needed to build it; install Rust or set TOOLKEEPER_EXECUTABLE")
  endif()
  set(_dir "${CMAKE_BINARY_DIR}/toolkeeper")
  execute_process(
    COMMAND "${_TOOLKEEPER_CARGO}" build --release --locked
            --manifest-path "${_TOOLKEEPER_SOURCE_DIR}/Cargo.toml" --target-dir "${_dir}"
    WORKING_DIRECTORY "${CMAKE_BINARY_DIR}"
    RESULT_VARIABLE _result
    OUTPUT_VARIABLE _log
    ERROR_VARIABLE _log)
  if(NOT _result EQUAL 0)
    message(FATAL_ERROR "toolkeeper: the build failed\n${_log}")
  endif()
  set(${_out} "${_dir}/release/toolkeeper" PARENT_SCOPE)
endfunction()

# ------------------------------------------------------------------------------
# Targets
# ------------------------------------------------------------------------------

# toolkeeper_init([MANIFEST <file>] [PREFIX <text>])
#
# Defines <prefix><tool> for each tool, <prefix><tier> for each tier, and
# <prefix>all, <prefix>fix and <prefix>doctor, and sets the cache variable
# TOOLKEEPER_<NAME>_EXECUTABLE for each provided tool. MANIFEST defaults to
# toolkeeper.toml beside the top-level CMakeLists.txt, and a relative one is
# taken from the current source directory; PREFIX defaults to "check-".
# Changing the manifest re-runs the configure step.
#
# In a project that is built inside another, as a dependency is, the call
# does nothing: the targets' names are the build's, not a project's, and the
# tools a build runs are those of the project it was started for.
function(toolkeeper_init)
  if(DEFINED PROJECT_IS_TOP_LEVEL AND NOT PROJECT_IS_TOP_LEVEL)
    message(STATUS "toolkeeper: no targets for ${PROJECT_NAME}, which is not the top-level project")
    return()
  endif()
  cmake_parse_arguments(PARSE_ARGV 0 _arg "" "MANIFEST;PREFIX" "")
  foreach(_key MANIFEST PREFIX)
    if("${_key}" IN_LIST ARGV AND "${_arg_${_key}}" STREQUAL "")
      message(FATAL_ERROR "toolkeeper: toolkeeper_init() takes one file after MANIFEST and one text after PREFIX: ${_key} has none")
    endif()
  endforeach()
  if(DEFINED _arg_UNPARSED_ARGUMENTS)
    message(FATAL_ERROR "toolkeeper: toolkeeper_init() takes one file after MANIFEST and one text after PREFIX: ${_arg_UNPARSED_ARGUMENTS}")
  endif()
  if("${_arg_MANIFEST}" STREQUAL "")
    set(_arg_MANIFEST "${CMAKE_SOURCE_DIR}/toolkeeper.toml")
  endif()
  cmake_path(ABSOLUTE_PATH _arg_MANIFEST BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
  if("${_arg_PREFIX}" STREQUAL "")
    set(_arg_PREFIX "check-")
  endif()
  if(NOT EXISTS "${_arg_MANIFEST}")
    message(FATAL_ERROR "toolkeeper: no manifest at ${_arg_MANIFEST}")
  endif()

  _toolkeeper_executable(_exe)
  set(_fragment "${CMAKE_BINARY_DIR}/toolkeeper.cmake")
  execute_process(
    COMMAND "${_exe}" cmake --manifest "${_arg_MANIFEST}" --prefix "${_arg_PREFIX}"
    OUTPUT_FILE "${_fragment}"
    COMMAND_ERROR_IS_FATAL ANY)
  include("${_fragment}")
  message(STATUS "toolkeeper: targets ${_arg_PREFIX}* from ${_arg_MANIFEST}")
endfunction()

# ------------------------------------------------------------------------------
# UPX
# ------------------------------------------------------------------------------

# toolkeeper_upx(<target> [OUTPUT <file>] [ARGS <upx arguments>...])
#
# With TOOLKEEPER_UPX on, packs the executable <target> each time it is
# linked, in place or into OUTPUT; with it off, the default, the call is
# only checked. UPX is the file the cache entry TOOLKEEPER_UPX_EXECUTABLE
# names and no other: the targets fragment sets it for a manifest that names
# upx, so no second lookup can choose a UPX the manifest's version check
# refused, and an ordinary variable that would hide the entry is refused.
function(toolkeeper_upx _target)
  option(TOOLKEEPER_UPX "Pack the executables given to toolkeeper_upx() with UPX" OFF)
  cmake_parse_arguments(PARSE_ARGV 1 _arg "" "OUTPUT" "ARGS")
  if("OUTPUT" IN_LIST ARGN AND "${_arg_OUTPUT}" STREQUAL "")
    message(FATAL_ERROR "toolkeeper: toolkeeper_upx(${_target}) takes one file after OUTPUT and UPX's arguments after ARGS: OUTPUT has none")
  endif()
  if(DEFINED _arg_UNPARSED_ARGUMENTS)
    message(FATAL_ERROR "toolkeeper: toolkeeper_upx(${_target}) takes one file after OUTPUT and UPX's arguments after ARGS: ${_arg_UNPARSED_ARGUMENTS}")
  endif()
  get_target_property(_type "${_target}" TYPE)
  get_target_property(_imported "${_target}" IMPORTED)
  if(_imported OR NOT _type STREQUAL "EXECUTABLE")
    message(FATAL_ERROR "toolkeeper: ${_target} is not an executable this project builds, so UPX does not pack it")
  endif()
  if(NOT "${TOOLKEEPER_UPX_EXECUTABLE}" STREQUAL "$CACHE{TOOLKEEPER_UPX_EXECUTABLE}")
    message(FATAL_ERROR "toolkeeper: TOOLKEEPER_UPX_EXECUTABLE is set as an ordinary variable, ${TOOLKEEPER_UPX_EXECUTABLE}, which hides the cache entry toolkeeper_upx() packs with: remove that set(), or pass -DTOOLKEEPER_UPX_EXECUTABLE=<path>")
  endif()
  if(NOT TOOLKEEPER_UPX)
    return()
  endif()

  if("${TOOLKEEPER_UPX_EXECUTABLE}" STREQUAL "")
    message(FATAL_ERROR "toolkeeper: TOOLKEEPER_UPX is on and TOOLKEEPER_UPX_EXECUTABLE is empty: the top-level project has not called toolkeeper_init(), its toolkeeper.toml has no [tool.upx], or the doctor target says why its upx is not usable; without [tool.upx], pass -DTOOLKEEPER_UPX_EXECUTABLE=<path>")
  endif()
  # UPX writes into a directory that exists and not over a file, so the
  # directory of OUTPUT is made and an earlier OUTPUT removed first.
  set(_to "")
  set(_ready "")
  if(DEFINED _arg_OUTPUT)
    cmake_path(ABSOLUTE_PATH _arg_OUTPUT BASE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")
    cmake_path(GET _arg_OUTPUT PARENT_PATH _dir)
    set(_to -o "${_arg_OUTPUT}")
    set(_ready BYPRODUCTS "${_arg_OUTPUT}" COMMAND "${CMAKE_COMMAND}" -E make_directory "${_dir}"
               COMMAND "${CMAKE_COMMAND}" -E rm -f "${_arg_OUTPUT}")
  endif()
  add_custom_command(
    TARGET "${_target}" POST_BUILD ${_ready}
    COMMAND "${TOOLKEEPER_UPX_EXECUTABLE}" ${_arg_ARGS} ${_to} "$<TARGET_FILE:${_target}>"
    VERBATIM)
endfunction()

# ------------------------------------------------------------------------------
# Sanitizers
# ------------------------------------------------------------------------------

# toolkeeper_sanitizers()
#
# Compiles and links every target made after the call, in its directory and
# below, with the sanitizers TOOLKEEPER_SANITIZER lists, between commas or
# semicolons; empty, it does nothing. The names are the compiler's own and go
# to it as written: it knows which it has and which combine, and a build it
# refuses fails in its words. A sanitizer's runtime must be in the whole
# program, so there is no form for single targets. A finding fails the
# process: undefined behaviour is the one kind that would print and go on,
# and -fno-sanitize-recover ends that.
function(toolkeeper_sanitizers)
  set(TOOLKEEPER_SANITIZER "" CACHE STRING
      "The sanitizers toolkeeper_sanitizers() builds with, under the compiler's names: address,undefined")
  if("${TOOLKEEPER_SANITIZER}" STREQUAL "")
    return()
  endif()
  string(REPLACE ";" "," _names "${TOOLKEEPER_SANITIZER}")
  set(_flags -fsanitize=${_names} -fno-sanitize-recover=all -fno-omit-frame-pointer)
  add_compile_options(${_flags})
  add_link_options(${_flags})
  message(STATUS "toolkeeper: sanitizers ${_names}")
endfunction()
