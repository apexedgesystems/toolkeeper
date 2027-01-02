# ==============================================================================
# Module: ToolkeeperSanitizers
#
#   toolkeeper_sanitizers()   build with the compiler's sanitizers
#
# Toolkeeper.cmake includes this file: a project loads that one, with
# find_package(Toolkeeper) or by its path, and has every function.
# ==============================================================================
include_guard(GLOBAL)

# toolkeeper_sanitizers([<name>...])
#
# Compiles and links every target made after the call, in its directory and
# below, with the sanitizers named: the arguments, or without any the cache
# entry TOOLKEEPER_SANITIZER, between commas or semicolons; with none named
# it does nothing. The flags are those `toolkeeper flags sanitizers` gives
# for the names. The configure step links an empty program with them in each
# of C and C++ the project has enabled, and stops in the compiler's words
# when that fails: a sanitizer the compiler does not know, two it does not
# combine, or a runtime that is not installed, which a build would meet at
# its first program, after the libraries. A sanitizer's runtime must be in
# the whole program, so there is no form for single targets.
function(toolkeeper_sanitizers)
  set(_names "${ARGN}")
  if("${_names}" STREQUAL "")
    set(TOOLKEEPER_SANITIZER "" CACHE STRING
        "The sanitizers toolkeeper_sanitizers() builds with: address,undefined")
    set(_names "${TOOLKEEPER_SANITIZER}")
  endif()
  if("${_names}" STREQUAL "")
    return()
  endif()
  _toolkeeper_flags(_compile sanitizers ${_names})
  _toolkeeper_flags(_link sanitizers ${_names} --link)
  list(JOIN _compile " " _line)

  get_property(_languages GLOBAL PROPERTY ENABLED_LANGUAGES)
  foreach(_lang C CXX)
    if(_lang IN_LIST _languages)
      string(TOLOWER "${_lang}" _suffix)
      set(_source "${CMAKE_BINARY_DIR}/CMakeFiles/toolkeeper_sanitizers.${_suffix}")
      file(WRITE "${_source}" "int main(void) { return 0; }\n")
      try_compile(_linked "${CMAKE_BINARY_DIR}/CMakeFiles/toolkeeper_sanitizers" "${_source}"
                  COMPILE_DEFINITIONS ${_compile} LINK_OPTIONS ${_link} OUTPUT_VARIABLE _log)
      set(_ok "${_linked}")
      # try_compile() keeps its answer in the cache, and a runtime may be
      # installed before the next configure step.
      unset(_linked CACHE)
      if(NOT _ok)
        message(FATAL_ERROR "toolkeeper: the ${_lang} compiler builds no program with ${_line}\n${_log}")
      endif()
    endif()
  endforeach()

  add_compile_options(${_compile})
  add_link_options(${_link})
  message(STATUS "toolkeeper: sanitizers ${_line}")
endfunction()
