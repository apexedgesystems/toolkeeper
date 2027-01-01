# ==============================================================================
# Module: ToolkeeperDoxygen
#
#   toolkeeper_doxygen()   a target that generates documentation
#
# Toolkeeper.cmake includes this file: a project loads that one, with
# find_package(Toolkeeper) or by its path, and has every function.
# ==============================================================================
include_guard(GLOBAL)

# toolkeeper_doxygen(<name> [INPUT <path>...] [PER <name>...] [OUTPUT <dir>]
#                    [SET <KEY=value>...] [WARNINGS_AS_ERRORS] [REQUIRED])
#
# Defines the target <name>, which runs `toolkeeper doxygen`: documentation
# of the INPUT files and directories, taken from the current source
# directory, written into OUTPUT, <name> under the current binary directory
# unless named. PER, SET and WARNINGS_AS_ERRORS are that command's --per, the
# settings after its `--` and its --warnings-as-errors. The command itself
# finds what has changed since its last run, so the target has no list of
# files; one that reads what the build generates is given
# add_dependencies(<name> <target>).
function(toolkeeper_doxygen _name)
  cmake_parse_arguments(PARSE_ARGV 1 _arg "WARNINGS_AS_ERRORS;REQUIRED" "OUTPUT" "INPUT;PER;SET")
  _toolkeeper_arguments(
    "toolkeeper_doxygen(${_name}) takes [INPUT <path>...] [PER <name>...] [OUTPUT <dir>] [SET <KEY=value>...] [WARNINGS_AS_ERRORS] [REQUIRED]"
    INPUT PER OUTPUT SET)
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
  foreach(_input IN LISTS _arg_INPUT)
    cmake_path(ABSOLUTE_PATH _input BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
    list(APPEND _command --input "${_input}")
  endforeach()
  foreach(_per IN LISTS _arg_PER)
    list(APPEND _command --per "${_per}")
  endforeach()
  if(_arg_WARNINGS_AS_ERRORS)
    list(APPEND _command --warnings-as-errors)
  endif()
  if(DEFINED _arg_SET)
    list(APPEND _command -- ${_arg_SET})
  endif()
  add_custom_target(
    "${_name}" COMMAND ${_command}
    COMMENT "toolkeeper: doxygen ${_name}" VERBATIM)
  set_property(TARGET "${_name}" APPEND PROPERTY ADDITIONAL_CLEAN_FILES "${_arg_OUTPUT}")
endfunction()
