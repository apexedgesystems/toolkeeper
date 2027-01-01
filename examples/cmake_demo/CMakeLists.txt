# ==============================================================================
# Module: toolkeeper_demo
#
# A program and its test with the check targets of the toolkeeper.toml beside
# this file, the sanitizers TOOLKEEPER_SANITIZER names and the compiler cache
# the manifest names.
# ==============================================================================
cmake_minimum_required(VERSION 3.24)
project(toolkeeper_demo LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

# ------------------------------------------------------------------------------
# Check targets
# ------------------------------------------------------------------------------

# They need no module: ask toolkeeper for them and include them.
find_program(TOOLKEEPER toolkeeper REQUIRED)
execute_process(
  COMMAND ${TOOLKEEPER} cmake --manifest ${CMAKE_SOURCE_DIR}/toolkeeper.toml
  OUTPUT_FILE ${CMAKE_BINARY_DIR}/toolkeeper.cmake COMMAND_ERROR_IS_FATAL ANY)
include(${CMAKE_BINARY_DIR}/toolkeeper.cmake)

# ------------------------------------------------------------------------------
# Sanitizers
# ------------------------------------------------------------------------------

# For the targets below, when TOOLKEEPER_SANITIZER names any.
include(../../cmake/Toolkeeper.cmake)
toolkeeper_sanitizers()

# ------------------------------------------------------------------------------
# Compiler launcher
# ------------------------------------------------------------------------------

# The fragment also says where each tool the build calls is installed, and
# the module's function starts the compiler through the manifest's ccache.
toolkeeper_ccache()

# ------------------------------------------------------------------------------
# Program and test
# ------------------------------------------------------------------------------

add_executable(hello src/hello.cpp)
enable_testing()
add_test(NAME hello COMMAND hello)
