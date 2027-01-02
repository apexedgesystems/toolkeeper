# ==============================================================================
# Module: Toolkeeper
#
# Here toolkeeper_init() gives a CMake project the targets its toolkeeper.toml
# names. What a build does with the manifest's tools is one file for each,
# beside this one, and this file includes them all:
#
#   ToolkeeperUpx.cmake          toolkeeper_upx()
#                                pack a linked file with UPX
#   ToolkeeperCcache.cmake       toolkeeper_ccache()
#                                start the compiler through ccache
#   ToolkeeperClangTidy.cmake    toolkeeper_clang_tidy()
#                                run clang-tidy beside each compile
#                                toolkeeper_clang_tidy_cuda()
#                                run clang-tidy on a target's CUDA sources
#   ToolkeeperSanitizers.cmake   toolkeeper_sanitizers()
#                                build with the compiler's sanitizers
#   ToolkeeperCoverage.cmake     toolkeeper_coverage()
#                                build with Clang's coverage instrumentation
#                                toolkeeper_coverage_report()
#                                a target that writes the coverage report
#   ToolkeeperDoxygen.cmake      toolkeeper_doxygen()
#                                a target that generates documentation
#
# A tool is the one the manifest names, at the version it names: the targets
# fragment says where it is. Where a tool is not usable, a function that needs
# it does nothing and the configure step says so once; with REQUIRED the
# configure step stops instead.
# ==============================================================================
include_guard(GLOBAL)

# The functions behave as written whatever policies the project sets: they
# keep the settings in effect here, where they are defined.
cmake_policy(VERSION 3.24)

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
# TOOLKEEPER_SANITIZER is declared by the function that reads it, so a
# project that does not call it has no such entry in its cache.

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

# toolkeeper_init([MANIFEST <file>] [PREFIX <text>] [NO_TARGETS])
#
# Defines <prefix><tool> for each tool, <prefix><tier> for each tier, and
# <prefix>all, <prefix>fix and <prefix>doctor, and sets the cache variable
# TOOLKEEPER_<NAME>_EXECUTABLE for each tool a build calls. MANIFEST
# defaults to toolkeeper.toml beside the top-level CMakeLists.txt, and a
# relative one is taken from the current source directory; PREFIX defaults
# to "check-". Changing the manifest re-runs the configure step.
#
# With NO_TARGETS it defines none of those targets and still says where the
# tools are: for a project whose own entry, a Makefile say, calls toolkeeper
# for its checks, where a target would be a second name for each.
#
# In a project that is built inside another, as a dependency is, the call
# does nothing: the targets' names are the build's, not a project's, and the
# tools a build runs are those of the project it was started for.
function(toolkeeper_init)
  if(DEFINED PROJECT_IS_TOP_LEVEL AND NOT PROJECT_IS_TOP_LEVEL)
    message(STATUS "toolkeeper: no targets for ${PROJECT_NAME}, which is not the top-level project")
    return()
  endif()
  cmake_parse_arguments(PARSE_ARGV 0 _arg "NO_TARGETS" "MANIFEST;PREFIX" "")
  _toolkeeper_arguments(MANIFEST PREFIX)
  if(_arg_NO_TARGETS AND DEFINED _arg_PREFIX)
    message(FATAL_ERROR "toolkeeper: toolkeeper_init() is given PREFIX, which names targets, and NO_TARGETS, which makes none")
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
  set(_targets --prefix "${_arg_PREFIX}")
  set(_what "targets ${_arg_PREFIX}*")
  if(_arg_NO_TARGETS)
    set(_targets --no-targets)
    set(_what "tools, and no targets,")
  endif()
  execute_process(
    COMMAND "${_exe}" cmake --manifest "${_arg_MANIFEST}" ${_targets}
    OUTPUT_FILE "${_fragment}"
    COMMAND_ERROR_IS_FATAL ANY)
  include("${_fragment}")
  message(STATUS "toolkeeper: ${_what} from ${_arg_MANIFEST}")
endfunction()

# ------------------------------------------------------------------------------
# Tools
# ------------------------------------------------------------------------------

# _toolkeeper_tool(<name> <out> <required> <consequence>)
#
# Sets <out> to the command of the manifest's tool <name>, as the targets
# fragment gave it: its path, then what the manifest adds. Where a build
# cannot call the tool, <out> is empty and the configure step says so, with
# the <consequence>, once for the tool; when <required> is true it stops.
function(_toolkeeper_tool _name _out _required _consequence)
  string(TOUPPER "TOOLKEEPER_${_name}" _key)
  string(REPLACE "-" "_" _key "${_key}")
  get_property(_command GLOBAL PROPERTY ${_key}_COMMAND)
  set(${_out} "${_command}" PARENT_SCOPE)
  if(NOT "${_command}" STREQUAL "")
    return()
  endif()
  get_property(_init GLOBAL PROPERTY TOOLKEEPER_COMMAND)
  get_property(_why GLOBAL PROPERTY ${_key}_UNUSABLE)
  if("${_init}" STREQUAL "")
    set(_why "toolkeeper_init() has not run in the top-level project")
  elseif("${_why}" STREQUAL "")
    set(_why "the manifest has no [tool.${_name}]")
  endif()
  if(_required)
    message(FATAL_ERROR "toolkeeper: ${_name} is REQUIRED and not usable here: ${_why}")
  endif()
  get_property(_said GLOBAL PROPERTY ${_key}_SAID)
  if(NOT _said)
    set_property(GLOBAL PROPERTY ${_key}_SAID TRUE)
    message(STATUS "toolkeeper: ${_consequence}: ${_name} is not usable here: ${_why}")
  endif()
endfunction()

# _toolkeeper_flags(<out> <word>...)
#
# Sets <out> to the list of what `toolkeeper flags <word>...` prints. The
# call needs no manifest, so it may stand ahead of toolkeeper_init().
function(_toolkeeper_flags _out)
  get_property(_toolkeeper GLOBAL PROPERTY TOOLKEEPER_COMMAND)
  if("${_toolkeeper}" STREQUAL "")
    _toolkeeper_executable(_toolkeeper)
  endif()
  execute_process(
    COMMAND "${_toolkeeper}" flags ${ARGN}
    OUTPUT_VARIABLE _flags OUTPUT_STRIP_TRAILING_WHITESPACE
    COMMAND_ERROR_IS_FATAL ANY)
  string(REPLACE "\n" ";" _flags "${_flags}")
  set(${_out} "${_flags}" PARENT_SCOPE)
endfunction()

# _toolkeeper_arguments([<keyword>...])
#
# In a function of this module, after cmake_parse_arguments() with the prefix
# _arg: refuses a <keyword> that was given no value, or an empty one, and any
# word no keyword takes. The message shows the call and the usage that heads
# the function's comment.
macro(_toolkeeper_arguments)
  set(_wrong "")
  if(DEFINED _arg_UNPARSED_ARGUMENTS)
    set(_wrong "no keyword takes ${_arg_UNPARSED_ARGUMENTS}")
  endif()
  foreach(_key IN ITEMS ${ARGN})
    if("${_key}" IN_LIST ARGV AND "${_arg_${_key}}" STREQUAL "")
      set(_wrong "${_key} has no value")
    endif()
  endforeach()
  if(NOT "${_wrong}" STREQUAL "")
    list(JOIN ARGV " " _call)
    file(READ "${CMAKE_CURRENT_FUNCTION_LIST_FILE}" _usage)
    string(REGEX MATCH "\n# ${CMAKE_CURRENT_FUNCTION}\\([^)]*\\)" _usage "${_usage}")
    string(REGEX REPLACE "\n# +" "" _usage "${_usage}")
    message(FATAL_ERROR "toolkeeper: ${CMAKE_CURRENT_FUNCTION}(${_call}): ${_wrong}. Usage: ${_usage}")
  endif()
endmacro()

# _toolkeeper_call(<command> <tool> <consequence>)
#
# In a function of this module that takes [REQUIRED], after
# _toolkeeper_arguments(): sets _command to the call of toolkeeper's
# <command> for the manifest the build read, or returns from the function
# where the build cannot call the manifest's <tool>.
macro(_toolkeeper_call _subcommand _name _consequence)
  _toolkeeper_tool("${_name}" _command "${_arg_REQUIRED}" "${_consequence}")
  if("${_command}" STREQUAL "")
    return()
  endif()
  get_property(_command GLOBAL PROPERTY TOOLKEEPER_COMMAND)
  get_property(_options GLOBAL PROPERTY TOOLKEEPER_OPTIONS)
  list(APPEND _command "${_subcommand}" ${_options})
endmacro()

# _toolkeeper_beside_compile(<tool> <variable> <languages> <consequence>)
#
# In a function of this module that takes [REQUIRED]: sets
# CMAKE_<LANG>_<variable> to the command of the manifest's <tool> in the
# caller's directory, for each of the languages, so the targets made after
# the call there and below compile with it. A value the build has already,
# from the command line or the project, is kept. The variables are ordinary
# ones: a configure step that does not make the call leaves none behind, and
# a call inside a function of the project's sets them for that function
# alone.
macro(_toolkeeper_beside_compile _tool _variable _languages _consequence)
  _toolkeeper_tool("${_tool}" _command "${_arg_REQUIRED}" "${_consequence}")
  if(NOT "${_command}" STREQUAL "")
    set(_given "")
    foreach(_lang IN ITEMS ${_languages})
      if("${CMAKE_${_lang}_${_variable}}" STREQUAL "")
        set(CMAKE_${_lang}_${_variable} "${_command}" PARENT_SCOPE)
        string(APPEND _given " ${_lang}")
      elseif(NOT "${CMAKE_${_lang}_${_variable}}" STREQUAL "${_command}")
        message(STATUS "toolkeeper: CMAKE_${_lang}_${_variable} is ${CMAKE_${_lang}_${_variable}}, which is kept")
      endif()
    endforeach()
    if(NOT "${_given}" STREQUAL "")
      list(GET _command 0 _path)
      message(STATUS "toolkeeper: ${_tool} for${_given}: ${_path}")
    endif()
  endif()
endmacro()

# ------------------------------------------------------------------------------
# The tools' functions
# ------------------------------------------------------------------------------

# Each file is read with the policies set above in effect, and its functions
# keep them.
foreach(_toolkeeper_part Upx Ccache ClangTidy Sanitizers Coverage Doxygen)
  include("${CMAKE_CURRENT_LIST_DIR}/Toolkeeper${_toolkeeper_part}.cmake")
endforeach()
unset(_toolkeeper_part)
