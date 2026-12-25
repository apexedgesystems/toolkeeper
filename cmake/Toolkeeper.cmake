# ==============================================================================
# Module: Toolkeeper
#
# toolkeeper_init(): give a CMake project the targets its toolkeeper.toml names.
# ==============================================================================
include_guard(GLOBAL)

# ------------------------------------------------------------------------------
# Options
# ------------------------------------------------------------------------------

set(_TOOLKEEPER_SOURCE_DIR "${CMAKE_CURRENT_LIST_DIR}/.." CACHE INTERNAL "toolkeeper's source directory")
set(TOOLKEEPER_EXECUTABLE "" CACHE FILEPATH "A toolkeeper executable to use instead of building this source")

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
# toolkeeper.toml beside the top-level CMakeLists.txt; PREFIX to "check-".
# Changing the manifest re-runs the configure step.
function(toolkeeper_init)
  cmake_parse_arguments(PARSE_ARGV 0 _arg "" "MANIFEST;PREFIX" "")
  if("${_arg_MANIFEST}" STREQUAL "")
    set(_arg_MANIFEST "${CMAKE_SOURCE_DIR}/toolkeeper.toml")
  endif()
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
