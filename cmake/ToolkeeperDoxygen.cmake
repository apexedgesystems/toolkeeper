# ==============================================================================
# Module: ToolkeeperDoxygen
#
#   toolkeeper_doxygen()   a target that generates documentation
#
# Toolkeeper.cmake includes this file: a project loads that one, with
# find_package(Toolkeeper) or by its path, and has every function.
# ==============================================================================
include_guard(GLOBAL)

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
