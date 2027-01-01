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

# The copy is the build's: removed, the next build packs it again without
# linking, and a build of another type leaves none.
rm "$B/packed/hello"
out=$(cmake --build "$B")
upx -t "$B/packed/hello" >/dev/null || no "a build did not pack the copy that was removed: $out"
case $out in *Linking*) no "the build linked to pack again: $out" ;; esac
cmake -S /work -B "$B" -DCMAKE_BUILD_TYPE=Debug >/dev/null
cmake --build "$B" >/dev/null
[ ! -e "$B/packed/hello" ] || no "a debug build kept the release build's packed copy"
cmake -S /work -B "$B" -DCMAKE_BUILD_TYPE=Release >/dev/null
cmake --build "$B" >/dev/null
upx -t "$B/packed/hello" >/dev/null || no "the release build after a debug one has no packed copy"
ok "upx: a removed copy is packed again without a link, and a debug build leaves none"

# Coverage: the test, run again since the builds above made it again, took
# one of the function's two branches.
ctest --test-dir "$B" >/dev/null
cmake --build "$B" --target coverage
grep -q '^SF:/work/src/greet.c$' "$B/coverage/lcov.info" || no "the LCOV figures do not name the library's source"
grep -q '"branches":{"count":2,"covered":1,' "$B/coverage/summary.json" || no "the summary does not hold the branch the test took: $(cat "$B/coverage/summary.json")"
[ -s "$B/coverage/html/index.html" ] || no "the annotated sources were not written"
[ "$(find "$B" -name '*.profraw' | sed 's|/[^/]*$||' | sort -u)" = "$B/profiles" ] || no "a profile is outside the build's directory for them: $(find "$B" -name '*.profraw')"
ok "coverage: the report holds the one branch of two the test took, as pages, LCOV and JSON"

# A report reads no profile of an earlier build: the test built again and
# not run, there is nothing to report.
touch /tmp/later && sleep 1 && cmake --build "$B" --target clean >/dev/null && cmake --build "$B" >/dev/null
if out=$(cmake --build "$B" --target coverage 2>&1); then
	no "a report was written from the profiles of an earlier build"
fi
printf '%s\n' "$out" | grep -q "an earlier build's: run the programs first" || no "the report did not say whose the profiles are: $out"
ok "coverage: the programs built again and not run, a report of the earlier profiles is refused"

# Doxygen: the header's comment is in the generated pages.
cmake --build "$B" --target docs
grep -rq 'The greeting for a number of readers' "$B/docs/html" || no "the documentation does not hold the header's comment"
ok "doxygen: the pages hold the header's comment"

# The same by make, which calls the executable for each tool.
M=/tmp/make
mk() { make -C /work -s B="$M" "$@"; }
mk all coverage docs tidy
upx -t "$M/packed/hello" >/dev/null || no "make: the packed copy does not pass UPX's own test"
[ "$("$M/packed/hello")" = "hello, world" ] || no "make: the packed copy does not run"
grep -q '"branches":{"count":2,"covered":1,' "$M/coverage/summary.json" || no "make: the summary does not hold the branch the test took: $(cat "$M/coverage/summary.json")"
grep -rq 'The greeting for a number of readers' "$M/docs/html" || no "make: the documentation does not hold the header's comment"
mk -q all || no "make: a second build has work left"
if out=$(make -C /work -s B="$M" tidy CHECKED=src/finding.c 2>&1); then
	no "make: clang-tidy passed the source with a finding"
fi
printf '%s\n' "$out" | grep -q 'bugprone-suspicious-semicolon' || no "make: clang-tidy did not report the finding: $out"
ok "make: the same build, packed copy, coverage, pages and clang-tidy through the executable alone"
