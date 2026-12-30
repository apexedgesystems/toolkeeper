#!/bin/sh
# Builds the example in its build image and checks what each tool did. run.sh
# starts it there, with the example at /work, which it writes nothing into.
set -eu
B=/tmp/build
export CCACHE_DIR=/tmp/ccache
ok() { printf 'ok    %s\n' "$1"; }
no() {
	printf 'FAIL  %s\n' "$1"
	exit 1
}
hits() { ccache --print-stats | awk '$1 ~ /^(direct|preprocessed)_cache_hit$/ { n += $2 } END { print n + 0 }'; }

cmake -S /work -B "$B" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_C_COMPILER=clang -DDEMO_COVERAGE=ON
cmake --build "$B" --target check-doctor
cmake --build "$B"
ctest --test-dir "$B" --output-on-failure
ok "the manifest's tools are installed, and the example builds and passes its test"

# The compiler cache: the first build filled it, and the same build again
# is served from it.
[ "$(hits)" = 0 ] || no "the first build was served from an empty cache"
cmake --build "$B" --target clean
cmake --build "$B" >/dev/null
[ "$(hits)" -ge 1 ] || no "the build after a clean was not served from the cache"
ok "ccache: a second build of the same sources is served from the cache ($(hits) hits)"

# clang-tidy beside the compile: a source with a finding does not compile.
if out=$(cmake --build "$B" --target finding 2>&1); then
	no "the source with a finding compiled"
fi
printf '%s\n' "$out" | grep -q 'bugprone-suspicious-semicolon' || no "clang-tidy did not report the finding: $out"
ok "clang-tidy: a finding it treats as an error fails the compile"

# UPX: the packed copy is UPX's and runs; the program as linked is left.
upx -t "$B/packed/hello" >/dev/null || no "the packed copy does not pass UPX's own test"
[ "$("$B/packed/hello")" = "hello, world" ] || no "the packed copy does not run"
[ "$(wc -c <"$B/packed/hello")" -lt "$(wc -c <"$B/hello")" ] || no "the packed copy is no smaller"
if upx -t "$B/hello" >/dev/null 2>&1; then
	no "the program as linked is packed too"
fi
ok "upx: the packed copy runs, at $(wc -c <"$B/packed/hello") of $(wc -c <"$B/hello") bytes"

# Coverage: the test took one of the function's two branches.
cmake --build "$B" --target coverage
grep -q '^SF:/work/src/greet.c$' "$B/coverage/lcov.info" || no "the LCOV figures do not name the library's source"
grep -q '"branches":{"count":2,"covered":1,' "$B/coverage/summary.json" || no "the summary does not hold the branch the test took: $(cat "$B/coverage/summary.json")"
[ -s "$B/coverage/html/index.html" ] || no "the annotated sources were not written"
ok "coverage: the report holds the one branch of two the test took, as pages, LCOV and JSON"

# Doxygen: the header's comment is in the generated pages.
cmake --build "$B" --target docs
grep -rq 'The greeting for a number of readers' "$B/docs/html" || no "the documentation does not hold the header's comment"
ok "doxygen: the pages hold the header's comment"
