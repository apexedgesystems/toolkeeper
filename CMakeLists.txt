# ==============================================================================
# Module: toolkeeper
#
# toolkeeper as a CMake dependency. A project that brings this directory in,
# with FetchContent or add_subdirectory, has toolkeeper_init() and the
# functions a build calls the manifest's tools through. Nothing is built
# until toolkeeper_init() is called; the README's CMake section shows the
# lines.
# ==============================================================================
cmake_minimum_required(VERSION 3.24)
project(toolkeeper LANGUAGES NONE)

include("${CMAKE_CURRENT_LIST_DIR}/cmake/Toolkeeper.cmake")
