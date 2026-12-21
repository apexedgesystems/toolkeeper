# ==============================================================================
# Module: toolkeeper
#
# toolkeeper as a CMake dependency. A project brings this directory in with
# FetchContent (or add_subdirectory) and calls toolkeeper_init(). Nothing is
# built until that call.
#
#   include(FetchContent)
#   FetchContent_Declare(toolkeeper
#     GIT_REPOSITORY https://github.com/apexedgesystems/toolkeeper
#     GIT_TAG v0.1.0)
#   FetchContent_MakeAvailable(toolkeeper)
#   toolkeeper_init()
#
# To use a local checkout instead of the repository, configure with
# -DFETCHCONTENT_SOURCE_DIR_TOOLKEEPER=<dir>.
# ==============================================================================
cmake_minimum_required(VERSION 3.24)
project(toolkeeper LANGUAGES NONE)

include("${CMAKE_CURRENT_LIST_DIR}/cmake/Toolkeeper.cmake")
