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
