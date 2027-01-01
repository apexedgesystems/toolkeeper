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
