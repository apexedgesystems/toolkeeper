# ==============================================================================
# Module: cmake_demo
#
# A library, a program and its test, which call every tool of the
# toolkeeper.toml beside this file that a build has a use for.
# ==============================================================================
cmake_minimum_required(VERSION 3.24)
project(cmake_demo LANGUAGES CXX)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON) # check-clang-tidy reads it

find_package(Toolkeeper REQUIRED)
toolkeeper_init()

# For the targets below.
toolkeeper_ccache()
toolkeeper_clang_tidy()
toolkeeper_sanitizers() # with -DTOOLKEEPER_SANITIZER=address,undefined

add_library(greet src/greet.cpp)
target_include_directories(greet PUBLIC include)
add_executable(hello src/hello.cpp)
target_link_libraries(hello PRIVATE greet)
add_executable(greet_test test/greet_test.cpp)
target_link_libraries(greet_test PRIVATE greet)
enable_testing()
add_test(NAME greet COMMAND greet_test)

toolkeeper_doxygen(docs INPUT include)
toolkeeper_upx(hello CONFIGURATIONS Release ALLOW_UNPACKED)

option(COVERAGE "Build for the coverage report, with Clang" OFF)
if(COVERAGE)
  toolkeeper_coverage(greet greet_test)
  toolkeeper_coverage_report(coverage OBJECTS greet_test)
endif()
