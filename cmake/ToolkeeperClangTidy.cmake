# ==============================================================================
# Module: ToolkeeperClangTidy
#
#   toolkeeper_clang_tidy()        run clang-tidy beside each compile
#   toolkeeper_clang_tidy_cuda()   run clang-tidy on a target's CUDA sources
#
# Toolkeeper.cmake includes this file: a project loads that one, with
# find_package(Toolkeeper) or by its path, and has every function.
# ==============================================================================
include_guard(GLOBAL)

# _toolkeeper_clang_tidy_own()
#
# In a function of this file: returns from it in a project that is built
# inside another, as a dependency is. Its sources are checked by its own
# build, with its own configuration. The configure step says so, once for
# the project.
macro(_toolkeeper_clang_tidy_own)
  if(DEFINED PROJECT_IS_TOP_LEVEL AND NOT PROJECT_IS_TOP_LEVEL)
    get_property(_said GLOBAL PROPERTY TOOLKEEPER_CLANG_TIDY_NOT_${PROJECT_NAME})
    if(NOT _said)
      set_property(GLOBAL PROPERTY TOOLKEEPER_CLANG_TIDY_NOT_${PROJECT_NAME} TRUE)
      message(STATUS "toolkeeper: clang-tidy checks no source of ${PROJECT_NAME}, which is not the top-level project")
    endif()
    return()
  endif()
endmacro()

# toolkeeper_clang_tidy([LANGUAGES <language>...] [REQUIRED])
#
# Runs the manifest's clang-tidy beside each compile, for the targets made
# after the call in its directory and below, with the manifest's `config` and
# `args`. The languages are C, CXX, OBJC and OBJCXX unless others are named.
# What it reports is the compiler's to report: a warning it treats as an
# error fails the compile. In a project built inside another it does nothing.
function(toolkeeper_clang_tidy)
  _toolkeeper_clang_tidy_own()
  _toolkeeper_beside_compile(clang_tidy CLANG_TIDY "C;CXX;OBJC;OBJCXX" "no source is checked beside its compile")
endfunction()

# toolkeeper_clang_tidy_cuda(<target> FILES <file>... [ARGS <argument>...]
#                            [REPORT] [REQUIRED])
#
# Runs `toolkeeper clang-tidy --cuda` on the CUDA sources FILES each time
# <target> is linked: CMake gives clang-tidy no CUDA compile, and the compile
# database holds the CUDA compiler's command, which Clang cannot read. The
# call is given the target's include directories, definitions, language
# standard and first numbered CUDA architecture, and the CUDA toolkit the
# project's CUDA language found. ARGS follow the manifest's `config` and
# `args`. With REPORT what clang-tidy finds is printed and the build goes on.
# In a project built inside another it does nothing.
function(toolkeeper_clang_tidy_cuda _target)
  _toolkeeper_clang_tidy_own()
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

  get_property(_toolkeeper GLOBAL PROPERTY TOOLKEEPER_COMMAND)
  get_property(_options GLOBAL PROPERTY TOOLKEEPER_OPTIONS)
  set(_command "${_toolkeeper}" clang-tidy ${_options} --cuda "${CMAKE_CUDA_COMPILER_TOOLKIT_ROOT}")
  get_target_property(_architectures "${_target}" CUDA_ARCHITECTURES)
  if("${_architectures}" MATCHES "([0-9]+)")
    list(APPEND _command --cuda-arch "${CMAKE_MATCH_1}")
  endif()
  if(_arg_REPORT)
    list(APPEND _command --on-finding report)
  endif()

  set(_std "$<IF:$<BOOL:$<TARGET_PROPERTY:${_target},CUDA_STANDARD>>,$<TARGET_PROPERTY:${_target},CUDA_STANDARD>,$<TARGET_PROPERTY:${_target},CXX_STANDARD>>")
  set(_system "${CMAKE_CUDA_TOOLKIT_INCLUDE_DIRECTORIES}")
  list(TRANSFORM _system PREPEND "-isystem;")
  if(NOT "${CMAKE_SYSROOT}" STREQUAL "")
    list(PREPEND _system "--sysroot=${CMAKE_SYSROOT}")
  endif()
  set(_includes "$<TARGET_PROPERTY:${_target},INCLUDE_DIRECTORIES>")
  set(_definitions "$<TARGET_PROPERTY:${_target},COMPILE_DEFINITIONS>")
  foreach(_file IN LISTS _arg_FILES)
    cmake_path(ABSOLUTE_PATH _file BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}")
    add_custom_command(
      TARGET "${_target}" POST_BUILD
      COMMAND ${_command} -- ${_arg_ARGS} "${_file}" --
              "$<$<BOOL:${_std}>:-std=c++${_std}>" ${_system}
              "$<$<BOOL:${_includes}>:-I$<JOIN:${_includes},;-I>>"
              "$<$<BOOL:${_definitions}>:-D$<JOIN:${_definitions},;-D>>"
      COMMENT "toolkeeper: clang-tidy ${_file}"
      COMMAND_EXPAND_LISTS VERBATIM)
  endforeach()
endfunction()
