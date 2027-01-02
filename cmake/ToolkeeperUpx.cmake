# ==============================================================================
# Module: ToolkeeperUpx
#
#   toolkeeper_upx()   pack a linked file with UPX
#
# Toolkeeper.cmake includes this file: a project loads that one, with
# find_package(Toolkeeper) or by its path, and has every function.
# ==============================================================================
include_guard(GLOBAL)

# toolkeeper_upx(<target> [OUTPUT <file>] [ARGS <argument>...]
#                [CONFIGURATIONS <configuration>...] [ALLOW_UNPACKED] [REQUIRED])
#
# Packs the executable, or the shared or module library, <target> with the
# manifest's UPX. Without OUTPUT the linked file is packed in place each time
# it is linked. With OUTPUT the packed file is a copy the build keeps beside
# the linked one, by the target <target>-upx: it is made when the target is
# linked again, when what UPX is called with changes and when it is missing.
# OUTPUT is taken from the current binary directory; it names a file the
# build knows before it links, so of the generator expressions it may hold
# $<CONFIG> alone. ARGS follow the manifest's `args` for UPX. With
# CONFIGURATIONS only those builds pack; a build directory of several
# configurations keeps a copy for each, by a path that holds $<CONFIG>, and
# takes CONFIGURATIONS for packing in place alone. With ALLOW_UNPACKED a
# file UPX declines, as one packed already, is no error: it stays as it
# was, and OUTPUT becomes a copy of it.
function(toolkeeper_upx _target)
  cmake_parse_arguments(PARSE_ARGV 1 _arg "ALLOW_UNPACKED;REQUIRED" "OUTPUT" "ARGS;CONFIGURATIONS")
  _toolkeeper_arguments(OUTPUT CONFIGURATIONS)
  if(NOT TARGET "${_target}")
    message(FATAL_ERROR "toolkeeper: toolkeeper_upx(${_target}) names no target")
  endif()
  get_target_property(_type "${_target}" TYPE)
  get_target_property(_imported "${_target}" IMPORTED)
  if(_imported OR NOT _type MATCHES "^(EXECUTABLE|SHARED_LIBRARY|MODULE_LIBRARY)$")
    message(FATAL_ERROR "toolkeeper: ${_target} is not an executable or a shared or module library this project builds, so UPX does not pack it")
  endif()
  get_property(_multi GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
  if(DEFINED _arg_OUTPUT)
    string(REPLACE "$<CONFIG>" "" _plain "${_arg_OUTPUT}")
    if(_plain MATCHES "\\$<")
      message(FATAL_ERROR "toolkeeper: toolkeeper_upx(${_target}) OUTPUT ${_arg_OUTPUT}: the build knows the file before it links, so write its path, with $<CONFIG> and no other generator expression")
    endif()
    if(_multi AND ("${_plain}" STREQUAL "${_arg_OUTPUT}" OR DEFINED _arg_CONFIGURATIONS))
      message(FATAL_ERROR "toolkeeper: toolkeeper_upx(${_target}) OUTPUT ${_arg_OUTPUT}: this build directory has several configurations and keeps a copy for each, so the path holds $<CONFIG> and CONFIGURATIONS is left out")
    endif()
    cmake_path(ABSOLUTE_PATH _arg_OUTPUT BASE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}" NORMALIZE)
  endif()
  # Whether this build packs is known here where it has one configuration.
  # One that does not pack keeps no copy an earlier configuration left at
  # the same path.
  set(_packs 1)
  if(DEFINED _arg_CONFIGURATIONS)
    list(JOIN _arg_CONFIGURATIONS "," _packs)
    set(_packs "$<CONFIG:${_packs}>")
    string(TOUPPER "${_arg_CONFIGURATIONS}" _named)
    string(TOUPPER "${CMAKE_BUILD_TYPE}" _this)
    if(NOT _multi AND NOT _this IN_LIST _named)
      if(DEFINED _arg_OUTPUT)
        string(REPLACE "$<CONFIG>" "${CMAKE_BUILD_TYPE}" _stale "${_arg_OUTPUT}")
        file(REMOVE "${_stale}")
      endif()
      return()
    endif()
  endif()
  _toolkeeper_call(upx upx "no target is packed")
  list(APPEND _command --input "$<TARGET_FILE:${_target}>")
  if(DEFINED _arg_OUTPUT)
    list(APPEND _command --output "${_arg_OUTPUT}")
  endif()
  if(_arg_ALLOW_UNPACKED)
    list(APPEND _command --allow-unpacked)
  endif()
  if(DEFINED _arg_ARGS)
    list(APPEND _command -- ${_arg_ARGS})
  endif()
  # What UPX is called with, in a file that is written when it changes: the
  # pack is made again then, and when UPX itself is another file.
  get_property(_upx GLOBAL PROPERTY TOOLKEEPER_UPX_COMMAND)
  set(_recipe "${CMAKE_CURRENT_BINARY_DIR}/CMakeFiles/${_target}-upx.recipe")
  set(_words "${_upx};${_arg_ARGS};${_arg_ALLOW_UNPACKED}")
  set(_last "")
  if(EXISTS "${_recipe}")
    file(READ "${_recipe}" _last)
  endif()
  if(NOT "${_last}" STREQUAL "${_words}")
    file(WRITE "${_recipe}" "${_words}")
  endif()
  list(GET _upx 0 _upx)
  if(DEFINED _arg_OUTPUT)
    add_custom_command(
      OUTPUT "${_arg_OUTPUT}"
      COMMAND ${_command}
      DEPENDS "${_target}" "${_recipe}" "${_upx}"
      COMMENT "Packing ${_target}"
      VERBATIM)
    add_custom_target("${_target}-upx" ALL DEPENDS "${_arg_OUTPUT}")
    return()
  endif()
  # In place the pack is a step of the link, and the link is made again
  # with the recipe. The whole command is one expression, which is empty in
  # a configuration that does not pack, and the build then has no step. A
  # `>` in a word that holds no expression of its own would end that one.
  set(_step "")
  foreach(_word IN LISTS _command)
    if(NOT _word MATCHES "\\$<")
      string(REPLACE ">" "$<ANGLE-R>" _word "${_word}")
    endif()
    list(APPEND _step "${_word}")
  endforeach()
  set_property(TARGET "${_target}" APPEND PROPERTY LINK_DEPENDS "$<${_packs}:${_recipe}>" "$<${_packs}:${_upx}>")
  add_custom_command(
    TARGET "${_target}" POST_BUILD
    COMMAND "$<${_packs}:${_step}>"
    COMMAND_EXPAND_LISTS VERBATIM)
endfunction()
