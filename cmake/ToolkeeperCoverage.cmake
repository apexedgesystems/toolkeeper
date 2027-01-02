# ==============================================================================
# Module: ToolkeeperCoverage
#
#   toolkeeper_coverage()          build with Clang's coverage instrumentation
#   toolkeeper_coverage_report()   a target that writes the coverage report
#
# Toolkeeper.cmake includes this file: a project loads that one, with
# find_package(Toolkeeper) or by its path, and has every function.
# ==============================================================================
include_guard(GLOBAL)

# toolkeeper_coverage([<target>...] [MCDC] [PROFILES <dir>] [REQUIRED])
#
# Compiles the C and C++ sources of each <target>, and links it, with Clang's
# source-based coverage instrumentation; without a target, of every target
# made after the call in its directory and below. An interface library hands
# the instrumentation to what links it, in this build only. With MCDC the
# instrumentation also records modified condition/decision coverage. A
# program built so writes its profile into PROFILES when it ends, the
# directory `profiles` of the build unless named: one file for each program,
# which runs of it at once and one after another add to. LLVM_PROFILE_FILE
# in a run's environment names another file. The flags are those
# `toolkeeper flags coverage` prints. The instrumentation is Clang's: with
# another compiler nothing is instrumented.
function(toolkeeper_coverage)
  cmake_parse_arguments(PARSE_ARGV 0 _arg "MCDC;REQUIRED" "PROFILES" "")
  if("PROFILES" IN_LIST ARGV AND "${_arg_PROFILES}" STREQUAL "")
    message(FATAL_ERROR "toolkeeper: toolkeeper_coverage(${ARGV}): PROFILES has no value")
  endif()
  if(NOT DEFINED _arg_PROFILES)
    set(_arg_PROFILES "${CMAKE_BINARY_DIR}/profiles")
  endif()
  cmake_path(ABSOLUTE_PATH _arg_PROFILES BASE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}")
  foreach(_lang C CXX)
    if(CMAKE_${_lang}_COMPILER_LOADED AND NOT CMAKE_${_lang}_COMPILER_ID MATCHES "Clang")
      if(_arg_REQUIRED)
        message(FATAL_ERROR "toolkeeper: coverage is REQUIRED and the ${_lang} compiler is ${CMAKE_${_lang}_COMPILER_ID}: the instrumentation is Clang's")
      endif()
      message(STATUS "toolkeeper: nothing is instrumented for coverage: the ${_lang} compiler is ${CMAKE_${_lang}_COMPILER_ID}, and the instrumentation is Clang's")
      return()
    endif()
  endforeach()
  set(_mcdc "")
  if(_arg_MCDC)
    set(_mcdc --mcdc)
  endif()
  _toolkeeper_flags(_compile coverage ${_mcdc} --profiles "${_arg_PROFILES}")
  _toolkeeper_flags(_link coverage --link)
  set(_compile "$<$<COMPILE_LANGUAGE:C,CXX>:${_compile}>")
  set(_link "$<$<LINK_LANGUAGE:C,CXX>:${_link}>")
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
#                            [OUTPUT <dir>] [IGNORE <regex>]
#                            [GROUPS <target or dir>...]
#                            [FLOORS <metric=percent>...] [REQUIRED])
#
# Defines the target <name>, which writes a coverage report with the
# manifest's llvm-cov: every .profraw file under PROFILES, the directory
# `profiles` of the build unless named, as for toolkeeper_coverage(), merged
# and laid over OBJECTS, the instrumented executables and libraries. OUTPUT, <name> under the current binary
# directory unless named, then holds the annotated sources as HTML with the
# figures of each directory, the figures as lcov.info and a summary as
# summary.json. IGNORE leaves out the source files whose path matches it.
# The figures are printed, and with GROUPS those of each directory named, or
# of a target's source directory, as well. The target fails on a figure
# under its floor in FLOORS, such as lines=80, once the report is written.
#
# The target builds nothing: it reports on the programs as they are, which
# are the ones that wrote the profiles, and leaves out one that is not there.
function(toolkeeper_coverage_report _name)
  cmake_parse_arguments(PARSE_ARGV 1 _arg "REQUIRED" "PROFILES;OUTPUT;IGNORE" "OBJECTS;GROUPS;FLOORS")
  _toolkeeper_arguments(PROFILES OUTPUT IGNORE OBJECTS GROUPS FLOORS)
  if(NOT DEFINED _arg_OBJECTS)
    message(FATAL_ERROR "toolkeeper: toolkeeper_coverage_report(${_name}) takes the instrumented targets after OBJECTS")
  endif()
  _toolkeeper_call(coverage llvm-cov "no coverage report target is made")
  if(NOT DEFINED _arg_PROFILES)
    set(_arg_PROFILES "${CMAKE_BINARY_DIR}/profiles")
  endif()
  if(NOT DEFINED _arg_OUTPUT)
    set(_arg_OUTPUT "${_name}")
  endif()
  list(APPEND _command --profiles "${_arg_PROFILES}" --output "${_arg_OUTPUT}")
  if(DEFINED _arg_IGNORE)
    list(APPEND _command --ignore "${_arg_IGNORE}")
  endif()
  foreach(_group IN LISTS _arg_GROUPS)
    if(TARGET "${_group}")
      get_target_property(_group "${_group}" SOURCE_DIR)
    endif()
    cmake_path(ABSOLUTE_PATH _group BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
    list(APPEND _command --group "${_group}")
  endforeach()
  foreach(_floor IN LISTS _arg_FLOORS)
    list(APPEND _command --floor "${_floor}")
  endforeach()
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
  add_custom_target(
    "${_name}" COMMAND ${_command} -- ${_objects}
    COMMENT "toolkeeper: coverage report ${_name}" VERBATIM)
  set_property(TARGET "${_name}" APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${_arg_OUTPUT}")
endfunction()
