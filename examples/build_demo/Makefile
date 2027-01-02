# ==============================================================================
# Module: build_demo
#
# The example built by make, without CMake: each tool of the toolkeeper.toml
# beside this file through the toolkeeper executable, which is what the
# functions of the CMake package call. Run where this file is; B names the
# directory it builds in.
# ==============================================================================
B  ?= build
CC := clang

# The compiler cache ahead of the compiler, and the flags that have Clang
# record coverage into a directory of the build.
CCACHE   := $(shell toolkeeper command ccache | xargs)
COVERAGE := $(shell toolkeeper flags coverage --mcdc --profiles "$(B)/profiles" | xargs)

.PHONY: all test tidy coverage docs
all: $(B)/packed/hello

$(B):
	mkdir -p $@

$(B)/%.o: src/%.c include/greet.h | $(B)
	$(CCACHE) $(CC) -O2 -Iinclude -c $< -o $@

# Linked whole, which gives UPX a file of a size it packs.
$(B)/hello: $(B)/hello.o $(B)/greet.o
	$(CC) -static $^ -o $@

# A packed copy beside the program as linked.
$(B)/packed/hello: $(B)/hello toolkeeper.toml
	rm -f $@
	toolkeeper upx --input $< --output $@

# The test with the library it covers, instrumented.
$(B)/greet_test: test/greet_test.c src/greet.c include/greet.h | $(B)
	$(CCACHE) $(CC) $(COVERAGE) -Iinclude test/greet_test.c src/greet.c -o $@

# The profiles are of this run alone.
test: $(B)/greet_test
	toolkeeper coverage --clean --profiles $(B)/profiles
	$(B)/greet_test

coverage: test
	toolkeeper coverage --profiles $(B)/profiles --output $(B)/coverage -- $(B)/greet_test

CHECKED ?= src/greet.c src/hello.c
tidy:
	toolkeeper clang-tidy -- $(CHECKED) -- -Iinclude

docs:
	toolkeeper doxygen --output $(B)/docs --input include
