# ==============================================================================
# Module: build_demo
#
# A library, a program and a test whose build calls the tools of the
# toolkeeper.toml beside this file, each through a function of the
# Toolkeeper package: the compiler cache, clang-tidy beside each compile,
# UPX, coverage and Doxygen.
# ==============================================================================
cmake_minimum_required(VERSION 3.24)
project(build_demo LANGUAGES C)

# clang-tidy is a check as well, which reads the compile database.
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

# ------------------------------------------------------------------------------
# Tools
# ------------------------------------------------------------------------------

# The build image holds the package: it copies it with the tools.
find_package(Toolkeeper REQUIRED)
toolkeeper_init()

# For the targets below.
toolkeeper_ccache()
toolkeeper_clang_tidy()

# ------------------------------------------------------------------------------
# Library, program and test
# ------------------------------------------------------------------------------

add_library(greet STATIC src/greet.c)
target_include_directories(greet PUBLIC include)

# Linked whole, which gives UPX a file of a size it packs.
add_executable(hello src/hello.c)
target_link_libraries(hello PRIVATE greet)
target_link_options(hello PRIVATE -static)

add_executable(greet_test test/greet_test.c)
target_link_libraries(greet_test PRIVATE greet)
enable_testing()
add_test(NAME greet COMMAND greet_test)

# A source clang-tidy reports, compiled only when asked for by name.
add_library(finding STATIC EXCLUDE_FROM_ALL src/finding.c)

# ------------------------------------------------------------------------------
# Packing
# ------------------------------------------------------------------------------

# A release build leaves a packed copy beside the program as linked.
toolkeeper_upx(hello OUTPUT packed/hello CONFIGURATIONS Release MinSizeRel)

# ------------------------------------------------------------------------------
# Coverage
# ------------------------------------------------------------------------------

option(DEMO_COVERAGE "Instrument the library and its test, and define the coverage target" OFF)
if(DEMO_COVERAGE)
  toolkeeper_coverage(greet greet_test MCDC)
  set_tests_properties(greet PROPERTIES ENVIRONMENT "LLVM_PROFILE_FILE=${CMAKE_BINARY_DIR}/greet.profraw")
  toolkeeper_coverage_report(coverage OBJECTS greet_test MCDC)
endif()

# ------------------------------------------------------------------------------
# Documentation
# ------------------------------------------------------------------------------

toolkeeper_doxygen(docs INPUT include)
