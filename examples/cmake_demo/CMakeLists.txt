cmake_minimum_required(VERSION 3.24)
project(toolkeeper_demo LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

# Sanitizers for the targets below, when TOOLKEEPER_SANITIZER names any.
include(../../cmake/Toolkeeper.cmake)
toolkeeper_sanitizers()

# The check targets need no module: ask toolkeeper for them and include them.
find_program(TOOLKEEPER toolkeeper REQUIRED)
execute_process(
  COMMAND ${TOOLKEEPER} cmake --manifest ${CMAKE_SOURCE_DIR}/toolkeeper.toml
  OUTPUT_FILE ${CMAKE_BINARY_DIR}/toolkeeper.cmake COMMAND_ERROR_IS_FATAL ANY)
include(${CMAKE_BINARY_DIR}/toolkeeper.cmake)

# The fragment also names where each tool the build calls is installed.
if(TOOLKEEPER_CCACHE_EXECUTABLE)
  set(CMAKE_CXX_COMPILER_LAUNCHER "${TOOLKEEPER_CCACHE_EXECUTABLE}")
endif()

add_executable(hello src/hello.cpp)
enable_testing()
add_test(NAME hello COMMAND hello)
