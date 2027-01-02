# ==============================================================================
# Module: ToolkeeperCcache
#
#   toolkeeper_ccache()   start the compiler through ccache
#
# Toolkeeper.cmake includes this file: a project loads that one, with
# find_package(Toolkeeper) or by its path, and has every function.
# ==============================================================================
include_guard(GLOBAL)

# toolkeeper_ccache([REQUIRED])
#
# Starts the compilers of C, CXX, OBJC, OBJCXX and CUDA through the
# manifest's ccache, for the targets made after the call in its directory and
# below. A launcher the build names already, as
# -DCMAKE_CXX_COMPILER_LAUNCHER=<program> does, is kept.
function(toolkeeper_ccache)
  cmake_parse_arguments(PARSE_ARGV 0 _arg "REQUIRED" "" "")
  _toolkeeper_arguments()
  _toolkeeper_beside_compile(ccache COMPILER_LAUNCHER "C;CXX;OBJC;OBJCXX;CUDA" "the compiler is not cached")
endfunction()
