# ==============================================================================
# Module: Toolkeeper
#
# toolkeeper_init() gives a CMake project the targets its toolkeeper.toml
# names. The functions after it are what a build does with the manifest's
# tools:
#
#   toolkeeper_upx()               pack a linked file with UPX
#   toolkeeper_ccache()            start the compiler through ccache
#   toolkeeper_clang_tidy()        run clang-tidy beside each compile
#   toolkeeper_clang_tidy_cuda()   run clang-tidy on a target's CUDA sources
#   toolkeeper_sanitizers()        build with the compiler's sanitizers
#   toolkeeper_coverage()          build with Clang's coverage instrumentation
#   toolkeeper_coverage_report()   a target that writes the coverage report
#   toolkeeper_doxygen()           a target that generates documentation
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

# toolkeeper_init([MANIFEST <file>] [PREFIX <text>])
#
# Defines <prefix><tool> for each tool, <prefix><tier> for each tier, and
# <prefix>all, <prefix>fix and <prefix>doctor, and sets the cache variable
# TOOLKEEPER_<NAME>_EXECUTABLE for each tool a build calls. MANIFEST
# defaults to toolkeeper.toml beside the top-level CMakeLists.txt, and a
# relative one is taken from the current source directory; PREFIX defaults
# to "check-". Changing the manifest re-runs the configure step.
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

# _toolkeeper_arguments(<usage> <keyword>...)
#
# After cmake_parse_arguments() with the prefix _arg: refuses a <keyword>
# that was given no value, or an empty one, and any word no keyword takes.
# <usage> is what the function takes, for the message.
macro(_toolkeeper_arguments _usage)
  foreach(_key ${ARGN})
    if("${_key}" IN_LIST ARGV AND "${_arg_${_key}}" STREQUAL "")
      message(FATAL_ERROR "toolkeeper: ${_usage}: ${_key} has no value")
    endif()
  endforeach()
  if(DEFINED _arg_UNPARSED_ARGUMENTS)
    message(FATAL_ERROR "toolkeeper: ${_usage}: ${_arg_UNPARSED_ARGUMENTS}")
  endif()
endmacro()

# _toolkeeper_beside_compile(<name> <variable> <languages> <consequence>)
#
# In a function of this module that was given [LANGUAGES <language>...]
# [REQUIRED]: sets CMAKE_<LANG>_<variable> to the command of the manifest's
# tool <name> in the caller's directory, for each of the languages, so the
# targets made after the call there and below compile with it. A value the
# build has already, from the command line or the project, is kept. The
# variables are ordinary ones: a configure step that does not make the call
# leaves none behind, and a call inside a function of the project's sets
# them for that function alone.
macro(_toolkeeper_beside_compile _name _variable _languages _consequence)
  cmake_parse_arguments(PARSE_ARGV 0 _arg "REQUIRED" "" "LANGUAGES")
  _toolkeeper_arguments("toolkeeper_${_name}() takes [LANGUAGES <language>...] [REQUIRED]" LANGUAGES)
  if(NOT DEFINED _arg_LANGUAGES)
    set(_arg_LANGUAGES ${_languages})
  endif()
  string(REPLACE "_" "-" _tool "${_name}")
  _toolkeeper_tool("${_tool}" _command "${_arg_REQUIRED}" "${_consequence}")
  if(NOT "${_command}" STREQUAL "")
    set(_given "")
    foreach(_lang IN LISTS _arg_LANGUAGES)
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
# UPX
# ------------------------------------------------------------------------------

# toolkeeper_upx(<target> [OUTPUT <file>] [ARGS <argument>...]
#                [CONFIGURATIONS <configuration>...] [ALLOW_UNPACKED] [REQUIRED])
#
# Packs the executable, or the shared or module library, <target> with the
# manifest's UPX each time it is linked: in place, or into OUTPUT, which the
# linked file then stays beside. OUTPUT is taken from the current binary
# directory, or is an absolute path written with generator expressions. ARGS
# follow the manifest's `args` for UPX. With CONFIGURATIONS only those
# builds pack. With ALLOW_UNPACKED a file UPX does not pack is no error: it
# stays as it was, and OUTPUT becomes a copy of it.
function(toolkeeper_upx _target)
  cmake_parse_arguments(PARSE_ARGV 1 _arg "ALLOW_UNPACKED;REQUIRED" "OUTPUT" "ARGS;CONFIGURATIONS")
  _toolkeeper_arguments(
    "toolkeeper_upx(${_target}) takes [OUTPUT <file>] [ARGS <argument>...] [CONFIGURATIONS <configuration>...] [ALLOW_UNPACKED] [REQUIRED]"
    OUTPUT CONFIGURATIONS)
  if(NOT TARGET "${_target}")
    message(FATAL_ERROR "toolkeeper: toolkeeper_upx(${_target}) names no target")
  endif()
  get_target_property(_type "${_target}" TYPE)
  get_target_property(_imported "${_target}" IMPORTED)
  if(_imported OR NOT _type MATCHES "^(EXECUTABLE|SHARED_LIBRARY|MODULE_LIBRARY)$")
    message(FATAL_ERROR "toolkeeper: ${_target} is not an executable or a shared or module library this project builds, so UPX does not pack it")
  endif()
  _toolkeeper_tool(upx _upx "${_arg_REQUIRED}" "no target is packed")
  if("${_upx}" STREQUAL "")
    return()
  endif()

  get_property(_toolkeeper GLOBAL PROPERTY TOOLKEEPER_COMMAND)
  get_property(_options GLOBAL PROPERTY TOOLKEEPER_OPTIONS)
  set(_command "${_toolkeeper}" upx ${_options} --input "$<TARGET_FILE:${_target}>")
  set(_byproducts "")
  if(DEFINED _arg_OUTPUT)
    # A path with a generator expression is known when the build files are
    # written, which is too late for a byproduct to name it.
    if(NOT _arg_OUTPUT MATCHES "\\$<")
      set(_byproducts BYPRODUCTS "${_arg_OUTPUT}")
    endif()
    list(APPEND _command --output "${_arg_OUTPUT}")
    set_property(TARGET "${_target}" APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${_arg_OUTPUT}")
  endif()
  if(_arg_ALLOW_UNPACKED)
    list(APPEND _command --allow-unpacked)
  endif()
  if(DEFINED _arg_ARGS)
    list(APPEND _command -- ${_arg_ARGS})
  endif()
  # The whole command is one expression, which is empty in a configuration
  # that does not pack, and the build then has no step. A `>` in a word
  # that holds no expression of its own would end that one.
  if(DEFINED _arg_CONFIGURATIONS)
    list(JOIN _arg_CONFIGURATIONS "," _configurations)
    set(_words "")
    foreach(_word IN LISTS _command)
      if(NOT _word MATCHES "\\$<")
        string(REPLACE ">" "$<ANGLE-R>" _word "${_word}")
      endif()
      list(APPEND _words "${_word}")
    endforeach()
    set(_command "$<$<CONFIG:${_configurations}>:${_words}>")
  endif()
  add_custom_command(
    TARGET "${_target}" POST_BUILD ${_byproducts}
    COMMAND "${_command}"
    COMMAND_EXPAND_LISTS VERBATIM)
endfunction()

# ------------------------------------------------------------------------------
# Beside the compiler
# ------------------------------------------------------------------------------

# toolkeeper_ccache([LANGUAGES <language>...] [REQUIRED])
#
# Starts the compiler of each language through the manifest's ccache, for the
# targets made after the call in its directory and below. The languages are C,
# CXX, OBJC, OBJCXX and CUDA unless others are named. A launcher the build
# names already, as -DCMAKE_CXX_COMPILER_LAUNCHER=<program> does, is kept.
function(toolkeeper_ccache)
  _toolkeeper_beside_compile(ccache COMPILER_LAUNCHER "C;CXX;OBJC;OBJCXX;CUDA" "the compiler is not cached")
endfunction()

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

# ------------------------------------------------------------------------------
# Sanitizers
# ------------------------------------------------------------------------------

# toolkeeper_sanitizers([<name>...])
#
# Compiles and links every target made after the call, in its directory and
# below, with the sanitizers named: the arguments, or without any the cache
# entry TOOLKEEPER_SANITIZER, between commas or semicolons; with none named
# it does nothing. A name is the compiler's own and goes to it as written,
# or one of asan, tsan, ubsan, msan, lsan and rtsan for the sanitizer so
# called: the compiler knows which it has and which combine, and a build it
# refuses fails in its words. A sanitizer's runtime must be in the whole
# program, so there is no form for single targets. A finding fails the
# process: undefined behaviour is the one kind that would print and go on,
# and -fno-sanitize-recover ends that.
function(toolkeeper_sanitizers)
  set(_names "${ARGN}")
  if("${_names}" STREQUAL "")
    set(TOOLKEEPER_SANITIZER "" CACHE STRING
        "The sanitizers toolkeeper_sanitizers() builds with: address,undefined")
    set(_names "${TOOLKEEPER_SANITIZER}")
  endif()
  string(REPLACE "," ";" _names "${_names}")
  set(_short asan tsan ubsan msan lsan rtsan)
  set(_long address thread undefined memory leak realtime)
  set(_sanitizers "")
  foreach(_name IN LISTS _names)
    list(FIND _short "${_name}" _at)
    if(NOT _at EQUAL -1)
      list(GET _long ${_at} _name)
    endif()
    list(APPEND _sanitizers "${_name}")
  endforeach()
  if("${_sanitizers}" STREQUAL "")
    return()
  endif()
  list(JOIN _sanitizers "," _sanitizers)
  set(_flags -fsanitize=${_sanitizers} -fno-sanitize-recover=all -fno-omit-frame-pointer)
  add_compile_options(${_flags})
  add_link_options(${_flags})
  message(STATUS "toolkeeper: sanitizers ${_sanitizers}")
endfunction()

# ------------------------------------------------------------------------------
# Coverage
# ------------------------------------------------------------------------------

# toolkeeper_coverage([<target>...] [MCDC] [REQUIRED])
#
# Compiles the C and C++ sources of each <target>, and links it, with Clang's
# source-based coverage instrumentation; without a target, of every target
# made after the call in its directory and below. An interface library hands
# the instrumentation to what links it, in this build only. With MCDC the
# instrumentation also records modified condition/decision coverage. A
# program built so writes a .profraw file when it ends, where
# LLVM_PROFILE_FILE says or as default.profraw where it ran. The
# instrumentation is Clang's: with another compiler nothing is instrumented.
function(toolkeeper_coverage)
  cmake_parse_arguments(PARSE_ARGV 0 _arg "MCDC;REQUIRED" "" "")
  foreach(_lang C CXX)
    if(CMAKE_${_lang}_COMPILER_LOADED AND NOT CMAKE_${_lang}_COMPILER_ID MATCHES "Clang")
      if(_arg_REQUIRED)
        message(FATAL_ERROR "toolkeeper: coverage is REQUIRED and the ${_lang} compiler is ${CMAKE_${_lang}_COMPILER_ID}: the instrumentation is Clang's")
      endif()
      message(STATUS "toolkeeper: nothing is instrumented for coverage: the ${_lang} compiler is ${CMAKE_${_lang}_COMPILER_ID}, and the instrumentation is Clang's")
      return()
    endif()
  endforeach()
  set(_flags -fprofile-instr-generate -fcoverage-mapping)
  if(_arg_MCDC)
    list(APPEND _flags -fcoverage-mcdc)
  endif()
  set(_compile "$<$<COMPILE_LANGUAGE:C,CXX>:${_flags}>")
  set(_link "$<$<LINK_LANGUAGE:C,CXX>:-fprofile-instr-generate>")
  if(NOT DEFINED _arg_UNPARSED_ARGUMENTS)
    add_compile_options("${_compile}")
    add_link_options("${_link}")
    return()
  endif()
  foreach(_target IN LISTS _arg_UNPARSED_ARGUMENTS)
    if(NOT TARGET "${_target}")
      message(FATAL_ERROR "toolkeeper: toolkeeper_coverage(${_target}) names no target")
    endif()
    get_target_property(_type "${_target}" TYPE)
    if(_type STREQUAL "INTERFACE_LIBRARY")
      target_compile_options("${_target}" INTERFACE "$<BUILD_INTERFACE:${_compile}>")
      target_link_options("${_target}" INTERFACE "$<BUILD_INTERFACE:${_link}>")
    else()
      target_compile_options("${_target}" PRIVATE "${_compile}")
      target_link_options("${_target}" PRIVATE "${_link}")
    endif()
  endforeach()
endfunction()

# toolkeeper_coverage_report(<name> OBJECTS <target or file>... [PROFILES <dir>]
#                            [OUTPUT <dir>] [IGNORE <regex>] [MCDC] [QUIET] [REQUIRED])
#
# Defines the target <name>, which writes a coverage report with the
# manifest's llvm-cov: every .profraw file under PROFILES, the build
# directory unless named, merged and laid over OBJECTS, the instrumented
# executables and libraries. OUTPUT, <name> under the current binary
# directory unless named, then holds the annotated sources as HTML, the
# figures as lcov.info and a summary as summary.json. IGNORE leaves out the
# source files whose path matches it, and MCDC shows modified
# condition/decision coverage in the annotated sources. With QUIET what
# llvm-cov warns of is shown only when it fails.
#
# The target builds nothing: it reports on the programs as they are, which
# are the ones that wrote the profiles, and leaves out one that is not there.
function(toolkeeper_coverage_report _name)
  cmake_parse_arguments(PARSE_ARGV 1 _arg "MCDC;QUIET;REQUIRED" "PROFILES;OUTPUT;IGNORE" "OBJECTS")
  _toolkeeper_arguments(
    "toolkeeper_coverage_report(${_name}) takes OBJECTS <target or file>... [PROFILES <dir>] [OUTPUT <dir>] [IGNORE <regex>] [MCDC] [QUIET] [REQUIRED]"
    PROFILES OUTPUT IGNORE OBJECTS)
  if(NOT DEFINED _arg_OBJECTS)
    message(FATAL_ERROR "toolkeeper: toolkeeper_coverage_report(${_name}) takes the instrumented targets after OBJECTS")
  endif()
  _toolkeeper_tool(llvm-cov _cov "${_arg_REQUIRED}" "no coverage report target is made")
  if("${_cov}" STREQUAL "")
    return()
  endif()
  if(NOT DEFINED _arg_PROFILES)
    set(_arg_PROFILES "${CMAKE_BINARY_DIR}")
  endif()
  if(NOT DEFINED _arg_OUTPUT)
    set(_arg_OUTPUT "${_name}")
  endif()
  set(_more "")
  if(DEFINED _arg_IGNORE)
    list(APPEND _more --ignore "${_arg_IGNORE}")
  endif()
  if(_arg_MCDC)
    list(APPEND _more --mcdc)
  endif()
  if(_arg_QUIET)
    list(APPEND _more --quiet)
  endif()
  # A target's file by its directory and name: the whole path in one
  # expression would have the report build the target first. An interface
  # or object library has no file: its code is in the targets that use it.
  set(_objects "")
  foreach(_object IN LISTS _arg_OBJECTS)
    if(TARGET "${_object}")
      get_target_property(_type "${_object}" TYPE)
      if(NOT _type MATCHES "^(INTERFACE|OBJECT)_LIBRARY$")
        list(APPEND _objects "$<TARGET_FILE_DIR:${_object}>/$<TARGET_FILE_NAME:${_object}>")
      endif()
    else()
      cmake_path(ABSOLUTE_PATH _object BASE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")
      list(APPEND _objects "${_object}")
    endif()
  endforeach()
  get_property(_toolkeeper GLOBAL PROPERTY TOOLKEEPER_COMMAND)
  get_property(_options GLOBAL PROPERTY TOOLKEEPER_OPTIONS)
  add_custom_target(
    "${_name}"
    COMMAND "${_toolkeeper}" coverage ${_options} --profiles "${_arg_PROFILES}" --output "${_arg_OUTPUT}"
            ${_more} -- ${_objects}
    COMMENT "toolkeeper: coverage report ${_name}"
    VERBATIM)
  set_property(TARGET "${_name}" APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${_arg_OUTPUT}")
endfunction()

# ------------------------------------------------------------------------------
# Doxygen
# ------------------------------------------------------------------------------

# toolkeeper_doxygen(<name> [DOXYFILE <file>] [INPUT <path>...] [OUTPUT <dir>]
#                    [SET <KEY=value>...] [DEPENDS <target or file>...] [REQUIRED])
#
# Defines the target <name>, which generates documentation with the
# manifest's Doxygen into OUTPUT, <name> under the current binary directory
# unless named. The configuration is DOXYFILE, or the manifest's `config`,
# and over it are laid the INPUT files and directories, the output directory
# and each SET, a setting in Doxygen's own syntax, so one Doxyfile serves
# every set of documentation a project has. DOXYFILE and INPUT are taken
# from the current source directory, and Doxygen runs in the Doxyfile's.
#
# With DEPENDS the documentation is generated again when one of them, or the
# Doxyfile, the manifest's as much as DOXYFILE, is newer than the last run,
# and a target among them is built first; another target of this function,
# made before this call or after it, counts by its own last run. Without
# DEPENDS it is generated each time <name> is built.
function(toolkeeper_doxygen _name)
  cmake_parse_arguments(PARSE_ARGV 1 _arg "REQUIRED" "DOXYFILE;OUTPUT" "INPUT;SET;DEPENDS")
  _toolkeeper_arguments(
    "toolkeeper_doxygen(${_name}) takes [DOXYFILE <file>] [INPUT <path>...] [OUTPUT <dir>] [SET <KEY=value>...] [DEPENDS <target or file>...] [REQUIRED]"
    DOXYFILE OUTPUT INPUT SET DEPENDS)
  _toolkeeper_tool(doxygen _doxygen "${_arg_REQUIRED}" "no documentation target is made")
  if("${_doxygen}" STREQUAL "")
    return()
  endif()
  if(NOT DEFINED _arg_OUTPUT)
    set(_arg_OUTPUT "${_name}")
  endif()
  get_property(_toolkeeper GLOBAL PROPERTY TOOLKEEPER_COMMAND)
  get_property(_options GLOBAL PROPERTY TOOLKEEPER_OPTIONS)
  set(_command "${_toolkeeper}" doxygen ${_options} --output "${_arg_OUTPUT}")
  # What a run with DEPENDS counts begins with the Doxyfile it reads.
  if(DEFINED _arg_DOXYFILE)
    cmake_path(ABSOLUTE_PATH _arg_DOXYFILE BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
    list(APPEND _command --config "${_arg_DOXYFILE}")
    set(_newer "${_arg_DOXYFILE}")
  else()
    get_property(_newer GLOBAL PROPERTY TOOLKEEPER_DOXYGEN_CONFIG)
  endif()
  foreach(_input IN LISTS _arg_INPUT)
    cmake_path(ABSOLUTE_PATH _input BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
    list(APPEND _command --input "${_input}")
  endforeach()
  if(DEFINED _arg_SET)
    list(APPEND _command -- ${_arg_SET})
  endif()
  if(NOT DEFINED _arg_DEPENDS)
    add_custom_target(
      "${_name}" COMMAND ${_command}
      COMMENT "toolkeeper: doxygen ${_name}" VERBATIM)
  else()
    # A custom target among them orders the build and no more, so one this
    # function made is also named by the file its last run touched. That is
    # read when the build is generated: the other may be declared after this
    # one. A path is no target's name and is left as it is.
    foreach(_item IN LISTS _arg_DEPENDS)
      list(APPEND _newer "${_item}")
      if("${_item}" MATCHES "^[A-Za-z0-9_.+-]+$")
        list(APPEND _newer "$<$<TARGET_EXISTS:${_item}>:$<TARGET_PROPERTY:${_item},TOOLKEEPER_DOXYGEN_STAMP>>")
      endif()
    endforeach()
    # Kept with the build's own files, so the binary directory gains none.
    set(_stamp "${CMAKE_CURRENT_BINARY_DIR}/CMakeFiles/${_name}.stamp")
    add_custom_command(
      OUTPUT "${_stamp}"
      COMMAND ${_command}
      COMMAND "${CMAKE_COMMAND}" -E touch "${_stamp}"
      DEPENDS ${_newer}
      COMMENT "toolkeeper: doxygen ${_name}" VERBATIM)
    add_custom_target("${_name}" DEPENDS "${_stamp}")
    set_property(TARGET "${_name}" PROPERTY TOOLKEEPER_DOXYGEN_STAMP "${_stamp}")
  endif()
  set_property(TARGET "${_name}" APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${_arg_OUTPUT}")
endfunction()
