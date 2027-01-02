#!/usr/bin/env bash
# Edge cases, each in a new repository, using built-in checks, shell commands
# and stand-ins, so no check tool needs to be installed. They need git, make,
# python3, cmake 3.24 or newer and a C compiler with its sanitizers. Run as
# an ordinary user: the superuser may execute and read what some cases deny.
# Usage: check.sh <toolkeeper-binary> <work-dir> [<text>]
# The sections, each from its heading `# --- ... ---` to the next, run beside
# one another, so one shares no file, variable or function with another. With
# <text>, only the sections whose heading holds it run.
# No -e: a case that is expected to fail must not end the script.
# A row whose label begins "setup:" checks the conditions of a case and not
# toolkeeper: that the system follows or refuses a chain of links, that a
# stand-in did change the file a run was seen to accept. It counts and fails
# as any other row does.
set -u
TK=$(realpath "$1")
SELF=$(realpath "$0")
EXAMPLES=$(realpath "$(dirname "$0")/..")
README=$EXAMPLES/../README.md
W=$(realpath -m "$2")
# Nothing of a repository this runs inside reaches the cases' own: started
# from a git hook, the caller's index would otherwise take their commits.
mapfile -t outer < <(git rev-parse --local-env-vars)
unset "${outer[@]}" GIT_NAMESPACE GIT_DISCOVERY_ACROSS_FILESYSTEM
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@localhost GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@localhost
# The work directory is this script's: new, or marked by an earlier run.
if [ -e "$W" ] && [ ! -e "$W/.toolkeeper-edge" ] && [ -n "$(ls -A "$W")" ]; then
	echo "check.sh: $W is not empty and not an earlier work directory" >&2
	exit 2
fi
mkdir -p "$W" && touch "$W/.toolkeeper-edge" && cd "$W" || exit 2
# A case that has no repository where it meant to have one finds none above
# the work directory, such as the one this script is kept in.
GIT_CEILING_DIRECTORIES=$(dirname "$W")
export GIT_CEILING_DIRECTORIES
pass=0
fail=0
expect() { # <label> <wanted rc> <actual rc> [<grep pattern> <text>]
	local ok=1
	[ "$2" = "$3" ] || ok=0
	if [ $# -ge 5 ] && ! printf '%s' "$5" | grep -q -- "$4"; then ok=0; fi
	if [ $ok = 1 ]; then
		pass=$((pass + 1))
		printf 'ok    %s\n' "$1"
	else
		fail=$((fail + 1))
		printf 'FAIL  %s (rc %s, wanted %s)\n%s\n' "$1" "$3" "$2" "${5:-}"
	fi
}
# The script that installs a generated Dockerfile's distribution packages:
# the whole image's, and the one of the share a build image copies.
whole_script() { sed -n '/^# The tools image: /,$p' "$1" | sed -n "/^COPY <<'EOF' /,/^EOF$/{//!p}"; }
share_script() { sed -n '/ AS build-tools$/,/^FROM scratch AS build$/p' "$1" | sed -n "/^COPY <<'EOF' \/opt\/toolkeeper\/apt.sh$/,/^EOF$/{//!p}"; }
# The exit status of a command, as text.
code() {
	"$@" >/dev/null 2>&1
	echo $?
}
# The number of lines a file holds, none where there is no file.
lines_of() {
	if [ -e "$1" ]; then wc -l <"$1"; else echo 0; fi
}
manifest() {
	cat >"$1" <<'T'
[tiers]
commit = "at commit"
empty  = "nothing names this tier"

[hooks]
pre-commit = "commit"

[tool.trailing-whitespace]
tiers = ["commit"]

[tool.echo]
run   = ["sh", "-c", "echo out; echo err >&2; printf 'args:%s' $#; for a; do printf ' [%s]' \"$a\"; done; echo", "sh"]
tiers = ["commit"]
T
}
fresh() {
	cd "$W" || exit 2
	rm -rf repo
	if ! { mkdir repo && cd repo &&
		git init -q -b main . &&
		manifest toolkeeper.toml &&
		printf 'clean\n' >a.txt &&
		git add -A &&
		git commit -q -m base; }; then
		echo "check.sh: could not set up a case repository" >&2
		exit 2
	fi
}

# A new directory for a case that needs no repository: enters it, and names it P.
place() { # <name>
	P="$W/$1"
	mkdir "$P" && cd "$P" || exit 2
}
bad_manifest() { # <label> <reason pattern> <manifest text>: the manifest is refused
	local out
	printf '%s\n' "$3" >bad.toml
	out=$("$TK" list --manifest bad.toml 2>&1)
	expect "$1" 2 $? "$2" "$out"
}
# A stand-in for a program: an executable that prints <version line> when
# asked its version and, called any other way, runs <command> in a shell.
stand_in() { # <file> <version line> <command>
	cat >"$1" <<S
#!/bin/sh
[ "\$1" = --version ] && echo "$2" && exit
$3
S
	chmod +x "$1"
}
# The exit status of a run, then the lines the stand-ins in bin wrote to the
# file calls. What the run printed is in the file out.
called() { # <toolkeeper argument>...
	rm -f calls
	PATH="$PWD/bin:$PATH" "$TK" "$@" >out 2>&1
	echo "$? $(tr '\n' ';' 2>/dev/null <calls)"
}
# The CMake project here is refused when it is configured.
unconfigured() { # <label> <reason pattern>
	local out
	out=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
	expect "$1" 1 $? "$2" "$(printf '%s' "$out" | tr -s '\n ' ' ')"
}
# What a stand-in runs to write its arguments, one a line, to the file ARGS names.
record_args="printf '%s\n' \"\$@\" >\"\$ARGS\""

# Each section runs as a script of its own: the lines above, the section's at
# their own line numbers, and a last one that leaves the count of its rows.
# Each is started the way a git hook of another repository would start it,
# with that repository's directory, working tree and index in the environment,
# and that repository must hold the same bytes afterwards.
if [ -z "${TOOLKEEPER_EDGE_SECTION:-}" ]; then
	# A run that was stopped may have left a directory it had closed, which
	# cannot be removed until its owner may search and write it again.
	chmod -R u+rwX . && find . -mindepth 1 -maxdepth 1 ! -name .toolkeeper-edge -exec rm -rf {} + || exit 2
	C="$W/caller"
	if ! { git init -q -b main "$C" &&
		printf 'base\n' >"$C/a.txt" &&
		git -C "$C" add a.txt &&
		git -C "$C" commit -q -m base &&
		printf "the caller's staged work\n" | tee "$C/a.txt" "$C/toolkeeper.toml" >"$C/work.txt" &&
		git -C "$C" add a.txt toolkeeper.toml work.txt; }; then
		echo "check.sh: could not set up the calling repository" >&2
		exit 2
	fi
	# The caller's index, byte for byte, and the content it has staged, under
	# names the cases use too. Fails when either cannot be read.
	caller() {
		sha256sum "$C/.git/index" &&
			git -C "$C" ls-files -s &&
			git -C "$C" show :a.txt :toolkeeper.toml :work.txt
	}
	if ! before=$(caller); then
		echo "check.sh: could not read the calling repository" >&2
		exit 2
	fi
	mapfile -t first < <(grep -n '^# --- ' "$SELF" | cut -d: -f1)
	mapfile -t heading < <(sed -n 's/^# --- \(.*[^ -]\) -*$/\1/p' "$SELF")
	first+=($(($(wc -l <"$SELF") + 1)))
	holds() { # <number> <pattern>: whether a line of the section matches
		sed -n "${first[$1]},$((first[$1 + 1] - 1))p" "$SELF" | grep -q -- "$2"
	}
	section() { # <number>: its script
		awk -v top="${first[0]}" -v from="${first[$1]}" -v to="${first[$1 + 1]}" \
			'NR < top || (NR >= from && NR < to) { print; next } { print "" }' "$SELF"
		# shellcheck disable=SC2016
		echo 'echo "$pass $fail" >"$W.rows"'
	}
	# A run that is stopped stops the sections it started.
	trap 'kill $(jobs -pr) 2>/dev/null' EXIT
	trap 'exit 130' INT
	trap 'exit 143' TERM
	start() { # <number> <toolkeeper> <directory>: as many at once as there are processors
		while [ "$(jobs -pr | wc -l)" -ge "$(nproc)" ]; do wait -n; done
		GIT_DIR="$C/.git" GIT_WORK_TREE="$C" GIT_INDEX_FILE="$C/.git/index" TOOLKEEPER_EDGE_SECTION=1 \
			bash -c "$(section "$1")" "$SELF" "$2" "$3" >"$3.log" 2>&1 &
	}
	# Only what CMake configures or builds depends on its generator: a run
	# that names one has the other sections from the run that names none.
	chosen=()
	for n in "${!heading[@]}"; do
		[[ ${heading[n]} == *"${3:-}"* ]] || continue
		[ -z "${CMAKE_GENERATOR:-}" ] || holds "$n" 'cmake \(-S\|--build\) ' || continue
		chosen+=("$n")
	done
	if [ ${#chosen[@]} = 0 ]; then
		echo "check.sh: no section to run" >&2
		exit 2
	fi
	printf '#!/bin/sh\nexit 1\n' >"$W/broken"
	chmod +x "$W/broken"
	for n in "${chosen[@]}"; do start "$n" "$TK" "$W/$n"; done
	for n in "${chosen[@]}"; do
		! holds "$n" '"[$]TK"' || start "$n" "$W/broken" "$W/broken-$n"
	done
	wait
	unfailing=
	for n in "${chosen[@]}"; do
		printf '\n%s\n' "${heading[n]}"
		cat "$W/$n.log"
		if [ -e "$W/$n.rows" ]; then
			read -r ok bad <"$W/$n.rows"
			pass=$((pass + ok))
			fail=$((fail + bad))
		else
			expect "the section runs to its end" 0 1
		fi
		[ ! -e "$W/broken-$n.log" ] || grep -q '^FAIL ' "$W/broken-$n.log" || unfailing="$unfailing${heading[n]};"
	done
	printf '\n'
	expect "with a toolkeeper that fails every call, every section that calls it has a row that fails" 0 0 '^none$' "${unfailing:-none}"
	after=$(caller 2>&1)
	expect "the repository whose environment the sections were started with holds the same index and staged content" 0 $? '^same$' \
		"$([ "$after" = "$before" ] && echo same || echo "$after")"
	printf '\n%s passed, %s failed\n' $pass $fail
	[ $fail = 0 ]
	exit
fi

# --- extra arguments ---------------------------------------------------------
fresh
out=$("$TK" run --tool echo -- --one "two words" 2>&1)
expect "extra arguments reach the one tool, each one whole" 0 $? "args:2 \[--one\] \[two words\]" "$out"
out=$("$TK" run --tier commit -- x 2>&1)
expect "extra arguments with a tier and no --tool are refused" 2 $? "exactly one --tool" "$out"
out=$("$TK" run --tier commit --tool echo -- x 2>&1)
expect "a tier narrowed to one --tool takes them" 0 $? "args:1 \[x\]" "$out"
out=$("$TK" run --tool echo --tool trailing-whitespace -- x 2>&1)
expect "extra arguments with two tools are refused" 2 $? "exactly one --tool" "$out"
out=$("$TK" run --tool trailing-whitespace -- x 2>&1)
expect "extra arguments to a built-in check are refused" 2 $? "no extra arguments" "$out"
out=$("$TK" list -- x 2>&1)
expect "-- outside run is refused" 2 $? "^toolkeeper: -- does not apply to .list., but to .[a-z]" "$out"

# --- empty selections and bad names ------------------------------------------
fresh
out=$("$TK" run --tier empty 2>&1)
expect "a tier with no tools does not pass" 2 $? "no tools are selected" "$out"
out=$("$TK" run --tier nosuch 2>&1)
expect "an unknown tier is an error" 2 $? "not in \[tiers\]" "$out"
out=$("$TK" run --tool nosuch 2>&1)
expect "an unknown tool is an error" 2 $? "not in the manifest" "$out"
bad_manifest "a tier named all is refused" "reserved" $'[tiers]\nall = "x"'
bad_manifest "a tool and a tier with one name are refused" "both a tool and a tier" $'[tiers]\ngate = "x"\n[tool.gate]\nrun = "true"'
bad_manifest "a name with a space is refused" "letters, digits" $'[tiers]\n"a b" = "x"'
bad_manifest "a name longer than the tables can pad is refused" "at most 255 characters" "$(printf '[tool.%070000d]\nrun = "true"' 0)"
bad_manifest "an unsupported hook is refused" "only pre-commit and pre-push" $'[tiers]\ngate = "x"\n[hooks]\ncommit-msg = "gate"'
bad_manifest "a hook naming an unknown tier is refused" "not in \[tiers\]" $'[tiers]\ngate = "x"\n[hooks]\npre-commit = "nosuch"'
bad_manifest "a tool naming an unknown tier is refused" "tool .x. names tier .nosuch." $'[tool.x]\nrun = "true"\ntiers = ["nosuch"]'
bad_manifest "an unknown key is refused" "unknown field .nosuch." 'nosuch = 1'
bad_manifest "an unknown key of a tool is refused" "unknown field .nosuch." $'[tool.x]\nrun = "true"\nnosuch = 1'
bad_manifest "a name the catalogue does not hold needs a run" "not in the catalogue of toolkeeper [0-9.]*; give it a .run." '[tool.x]'
bad_manifest "a run that is neither a string nor a list is refused" "a string or a list of strings" $'[tool.x]\nrun = 5'
bad_manifest "a glob that does not parse is refused, by every command" "tool .x.: error parsing glob" $'[tool.x]\nrun = "true {files}"\nfiles = ["[abc"]'
bad_manifest "with, on a tool that is neither pip nor node" "tool .cppcheck.: .with. adds packages beside a pip or node tool only" $'[tool.cppcheck]\nwith = ["extra"]'
# A version is compared with the number a tool reports and is written into
# the image's install commands, so it is that number and nothing a shell, a
# Dockerfile or a package manager reads as more. Each is a TOML string's text.
for bad in 'v21' '21.' '24.8.0; echo x' "21\$(id)" '3.12.0 /etc /x' '1.89\nUSER root' ''; do
	bad_manifest "the version \`$bad\` is refused" "tool .shfmt.: .version. is numbers between dots" "$(printf '[tool.shfmt]\nversion = "%s"' "$bad")"
done
# A package beside a tool is one quoted word of the image's install command,
# which no quoting keeps on its line or keeps from being an option.
for bad in '' '-r/etc/hosts' '--index-url=http://mirror.example' 'plugin\nUSER root' 'plug\tin'; do
	bad_manifest "the with package \`$bad\` is refused" "tool .flake8.: a .with. package is not empty, does not begin with .-. and holds no control character" "$(printf '[tool.flake8]\nwith = ["%s"]' "$bad")"
done
rm -f bad.toml
out=$("$TK" nosuch 2>&1)
expect "an unknown command is named" 2 $? "unknown command .nosuch." "$out"
mkdir -p "$W/nomanifest"
out=$(cd "$W/nomanifest" && "$TK" nosuch --fix 2>&1)
expect "and where there is no manifest, and ahead of its options" 2 $? "^toolkeeper: unknown command .nosuch.; .toolkeeper --help. lists them$" "$out"
out=$("$TK" taplo --fix 2>&1)
expect "a tool that is no command is answered with the calls for it" 2 $? "^toolkeeper: unknown command .taplo.; for that tool call .toolkeeper run --tool taplo. or .toolkeeper run --tool taplo --fix.$" "$out"
out=$("$TK" --manifest toolkeeper.toml list 2>&1)
expect "an option ahead of the command is refused, and says the command comes first" 2 $? "^toolkeeper: the command comes first, ahead of .--manifest.$" "$out"
for h in --help -h; do
	out=$("$TK" run --tier nosuch "$h" 2>&1)
	expect "$h after a command prints the usage text, whatever else the line holds" 0 $? "^toolkeeper <command> \[options\]$" "$out"
done
out=$("$TK" run --tool echo -- --help -h 2>&1)
expect "after -- both are the tool's own arguments" 0 $? "args:2 \[--help\] \[-h\]" "$out"
out=$("$TK" run --tier 2>&1)
expect "an option without its value says so" 2 $? "^toolkeeper: --tier needs a value$" "$out"

# --- reports -----------------------------------------------------------------
fresh
printf 'bad   \n' >b.txt
out=$("$TK" run --tier commit --report out/r.json --summary out/s.md 2>&1)
rc=$?
expect "a failing run still writes its report, in a new directory" 1 $rc '"exit_code": 1' "$(cat out/r.json 2>/dev/null)"
expect "the report holds a file tool's findings" 0 0 'b.txt: trailing whitespace' "$(python3 -c 'import json; d=json.load(open("out/r.json")); print([t["output"] for t in d["tools"] if t["name"]=="trailing-whitespace"][0])')"
expect "the report holds a command's stdout and stderr, in order" 0 0 '^out err args:0$' "$(python3 -c 'import json; d=json.load(open("out/r.json")); print(" ".join([t["output"] for t in d["tools"] if t["name"]=="echo"][0].split()))')"
expect "a captured command still prints as it runs" 0 0 '^out$' "$out"
"$TK" run --tier commit --summary out/s.md >/dev/null 2>&1
expect "the summary is appended to, not replaced" 0 0 '^2$' "$(grep -c '^### toolkeeper' out/s.md)"
# Tools run in the order of their names: `later` comes after the one that cannot run.
printf '[tiers]\ng = "x"\n[tool.gone]\nrun = "/no/such/program"\ntiers = ["g"]\n[tool.later]\nrun = "true"\ntiers = ["g"]\n' >m2.toml
out=$("$TK" run --manifest m2.toml --tier g --report out/r2.json 2>&1)
rc=$?
expect "a missing program is exit 2, and the report is still written" 2 $rc '"result": "unusable"' "$(cat out/r2.json 2>/dev/null)"
expect "the tool after it still ran" 0 0 '"name": "later", "result": "pass"' "$(cat out/r2.json)"
# 300 KB on 60,000 lines from a tool that fails: more than a report or a summary keeps.
printf '[tool.loud]\nrun = ["sh", "-c", "yes line | head -n 60000; exit 1"]\n' >m11.toml
"$TK" run --manifest m11.toml --tool loud --report out/r4.json --summary out/s4.md >/dev/null 2>&1
expect "output over the report's limit is cut, and the report says so" 0 0 '"output_truncated": true' "$(cat out/r4.json)"
expect "the summary shows the first lines and counts the rest" 0 0 '^59960 more lines in the log.$' "$(cat out/s4.md)"
# 2 MB on 300,000 lines, and one more without its end: more than is kept of a whole-project tool's output.
printf '[tool.long]\nrun = ["sh", "-c", "seq 300000; exit 1"]\n[tool.open]\nrun = ["sh", "-c", "seq 300000; printf last; exit 1"]\n' >m13.toml
"$TK" run --manifest m13.toml --tool long --summary out/s7.md >/dev/null 2>&1
expect "the summary counts the lines past what is kept of the output" 0 0 '^299960 more lines in the log.$' "$(cat out/s7.md)"
"$TK" run --manifest m13.toml --tool open --summary out/s8.md >/dev/null 2>&1
expect "and a last line without its end" 0 0 '^299961 more lines in the log.$' "$(cat out/s8.md)"
# One line of 300 KB from a tool that fails: a summary keeps its start.
printf '[tool.wide]\nrun = ["sh", "-c", "printf %%300000s x; exit 1"]\n' >wide.toml
"$TK" run --manifest wide.toml --tool wide --summary out/s5.md >/dev/null 2>&1
expect "a line longer than a summary takes is cut there" 0 "$(code test "$(wc -c <out/s5.md)" -lt 10000)"
# A reason names the executable as the manifest gives it.
printf '[tool.gone]\nrun = ["no\\nsuch|program"]\n' >m12.toml
"$TK" run --manifest m12.toml --summary out/s6.md >/dev/null 2>&1
expect "a reason with a line break and a bar stays in its cell of the summary's table" 0 0 \
	'^| gone | unusable: .no such\\|program. is not installed, or not executable | 0 | [0-9.]* |$' "$(cat out/s6.md)"
out=$("$TK" list --report x.json 2>&1)
expect "--report outside run is refused" 2 $? "^toolkeeper: --report does not apply to .list., but to .[a-z]" "$out"
# A run that stops before its tools start writes both files all the same:
# neither is left saying what an earlier run found.
fresh
"$TK" run --tier commit --report r.json --summary s.md >/dev/null 2>&1
expect "a run that passes writes exit code 0, with no output lost and no stop" 0 $? '"schema": 1, .*"exit_code": 0, "output_error": null, "stopped": null,' "$(tr -s '\n ' ' ' <r.json)"
printf 'good\n' >p.txt
git add p.txt
printf 'left\n' >.git/toolkeeper-unstaged.patch
out=$("$TK" run --tier commit --staged --report r.json --summary s.md 2>&1)
expect "a second run that stops early says why" 2 $? "^toolkeeper: .*/toolkeeper-unstaged.patch holds unstaged changes that a run set aside" "$out"
expect "and leaves a report that says 2 and why it stopped, with no tools and no output lost" 0 0 \
	'"exit_code": 2, "output_error": null, "stopped": ".*/toolkeeper-unstaged.patch holds unstaged changes that a run set aside.*"tools": \[ \]' "$(tr -s '\n ' ' ' <r.json)"
expect "and a summary whose last heading says so" 0 0 \
	'^### toolkeeper: tier .commit.: stopped: .*/toolkeeper-unstaged.patch holds unstaged changes that a run set aside' "$(grep '^### ' s.md | tail -n 1)"
"$TK" run --tier commit --staged --report r.json --summary /dev/full >/dev/null 2>&1
expect "a run that stops and cannot write its summary reports each in its own field" 2 $? \
	'"exit_code": 2, "output_error": "could not write the summary: /dev/full: .*", "stopped": ".*/toolkeeper-unstaged.patch holds unstaged changes that a run set aside' "$(tr -s '\n ' ' ' <r.json)"
rm .git/toolkeeper-unstaged.patch

# --- staged files, and a manifest below the repository top --------------------
fresh
printf 'bad   \n' >staged.txt
git add staged.txt
printf 'bad   \n' >loose.txt
out=$("$TK" files --staged --tool trailing-whitespace 2>&1)
expect "staged mode lists the staged file only" 0 $? '^trailing-whitespace	staged.txt$' "$out"
expect "staged mode leaves the unstaged file out" 0 0 '^0$' "$(printf '%s' "$out" | grep -c loose.txt)"
fresh
out=$("$TK" run --hook pre-commit 2>&1)
expect "nothing staged: the command runs and the file tool is skipped" 0 $? "echo .* pass .*trailing-whitespace .*skipped: no matching files" "$(printf '%s' "$out" | tr '\n' ' ')"
# The file stays in the working tree, so only the index says it is going.
git rm -q --cached a.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "a staged deletion is not handed to a tool" 0 $? "skipped: no matching files" "$out"
# A link that became a file is neither added nor modified: its type changed.
fresh
ln -s a.txt was-link
git add was-link
git commit -q -m link
rm was-link
printf 'bad   \n' >was-link
git add was-link
out=$("$TK" run --hook pre-commit 2>&1)
expect "a staged file that was a symlink is handed to the tools" 1 $? "^was-link: trailing whitespace$" "$out"
fresh
mkdir -p sub/deep other
manifest sub/toolkeeper.toml
printf 'bad   \n' >sub/deep/in.txt
printf 'bad   \n' >other/out.txt
git add -A
out=$(cd sub && "$TK" files --staged --tool trailing-whitespace 2>&1)
expect "a manifest in a subdirectory sees its own staged files, by its own paths" 0 $? '^trailing-whitespace	deep/in.txt$' "$out"
fresh
printf 'x \n' >"sp ace.txt"
printf 'y \n' >$'new\nline.txt'
git add -A
out=$("$TK" run --tool trailing-whitespace --staged 2>&1)
expect "file names with a space and a newline are read" 1 $? "    2 files" "$out"

# --- a command without {files}, run once when a file of its tool's is in the run ---
fresh
mkdir bin
# Each start of a stand-in adds one line: its name and its arguments.
starts="echo \"\${0##*/} \$*\" >>\"\$STARTS\""
stand_in once.sh "" "$starts"
stand_in bin/cargo "" "$starts"
stand_in bin/taplo "taplo 0.10.0" "$starts"
cat >trig.toml <<'T'
[tool.once]
run     = ["./once.sh", "whole"]
fix     = ["mend"]
files   = ["f*.txt"]
exclude = ["f41.txt"]

[tool.mixed]
run   = ["./once.sh", "{files}"]
fix   = ["mend"]
files = ["f0*.txt"]

[tool.never]
run   = "./once.sh"
files = ["*.nosuch"]

[tool.taplo]
run   = ["./once.sh", "own"]
files = ["f*.txt"]

[tool.cargo-fmt]
files = ["*.rs", "Cargo.toml"]
T
# Runs toolkeeper on trig.toml: sets out and rc to the run's output and exit
# status, and said to its count of starts and their lines.
started() { # <toolkeeper arguments>...
	rm -f "$W/starts"
	out=$(STARTS="$W/starts" PATH="$PWD/bin:$PATH" "$TK" run --manifest trig.toml "$@" 2>&1)
	rc=$?
	said="$(wc -l 2>/dev/null <"$W/starts" || echo 0) $(tr '\n' ';' 2>/dev/null <"$W/starts")"
}
out=$("$TK" list --manifest trig.toml 2>&1)
expect "a tool with files and no {files} in its command is taken" 0 $? "^once " "$out"
for i in $(seq -w 41); do : >"f$i.txt"; done
started --tool once --jobs 4
expect "with 40 files of its own and --jobs 4 it is started once, with its command as written" 0 $rc '^1 once.sh whole;$' "$said"
expect "and its row counts the files that match" 0 $rc "^once  *40 files .* pass$" "$out"
out=$("$TK" files --manifest trig.toml --tool once 2>&1)
expect "files lists them" 0 $? '^40 once	f01.txt$' "$(printf '%s\n' "$out" | wc -l) $(printf '%s\n' "$out" | head -n 1)"
started --tool once --fix
expect "its fix without {files} is started once too" 0 $rc '^1 once.sh mend;$' "$said"
started --tool mixed --fix
expect "so is a fix without {files} where the check takes the files" 0 $rc '^1 once.sh mend;$' "$said"
started --tool taplo
expect "a run of the manifest's own under a catalogue name is started once, as written" 0 $rc '^1 once.sh own;$' "$said"
started --tool never
expect "with no file of its own in the project it is skipped, and not started" 0 $rc "^0 never .*skipped: no matching files$" "$said$(printf '%s' "$out" | grep never)"
started --tool cargo-fmt
expect "a catalogue tool given files is skipped while none is there" 0 $rc "^0 cargo-fmt .*skipped: no matching files$" "$said$(printf '%s' "$out" | grep cargo-fmt)"
: >lib.rs
started --tool cargo-fmt
expect "and runs for the whole project once one is" 0 $rc "^1 cargo fmt --all --check;cargo-fmt  *1 files .* pass$" "$said$(printf '%s' "$out" | grep cargo-fmt)"
started --tool cargo-fmt --fix
expect "to fix as well" 0 $rc '^1 cargo fmt --all;$' "$said"
git add trig.toml f01.txt
git commit -q -m own
git add once.sh
started --tool once --staged
expect "with none of its files staged it is skipped" 0 $rc "^0 once .*skipped: no matching files$" "$said$(printf '%s' "$out" | grep once)"
# A link and a deletion are in no tool's list, so neither makes it run.
ln -s f02.txt flink.txt
git add flink.txt f41.txt
git rm -q --cached f01.txt
started --tool once --staged
expect "a staged link, a staged deletion and a staged file it excludes do not make it run" 0 $rc "^0 once .*skipped: no matching files$" "$said$(printf '%s' "$out" | grep once)"
git add f07.txt
started --tool once --staged
expect "one staged file of its own does, and the command is not given its name" 0 $rc "^1 once.sh whole;once  *1 files .* pass$" "$said$(printf '%s' "$out" | grep once)"

# --- staged content that differs from the working copy -------------------------
# The tools read the working copy, so what is not staged is taken out of it
# while they run, and put back after.
fresh
printf 'good\n' >p.txt
git add p.txt
printf 'bad   \n' >p.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "a staged file whose working copy differs is checked as it is staged, and the run says where the rest is kept" 0 $? \
	"^toolkeeper: unstaged changes are set aside while the checks run, in .*/repo/.git/toolkeeper-unstaged.patch$" "$out"
expect "the working copy is afterwards what it was" 0 "$(code cmp p.txt <(printf 'bad   \n'))"
expect "and no patch is left in the git directory" 1 "$(code test -e .git/toolkeeper-unstaged.patch)"
out=$("$TK" run --tier commit --staged --fix 2>&1)
expect "a fixing run of the staged files reads the working copy, the tool with no fix mode checking" 0 $? "^echo .* pass$" "$out"
expect "and leaves exactly the line without its whitespace" 0 "$(code cmp p.txt <(printf 'bad\n'))"
staged=$(git show :p.txt)
expect "and what was staged as it was: staging the fix is the caller's" 0 $? '^good$' "$staged"
fresh
printf 'bad   \n' >p.txt
git add p.txt
printf 'good\n' >p.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "a finding in what is staged is one, whatever the working copy holds" 1 $? "^p.txt: trailing whitespace$" "$out"
expect "and the working copy is afterwards what it was" 0 "$(code cmp p.txt <(printf 'good\n'))"
fresh
printf 'good\n' >p.txt
git add p.txt
printf 'bad   \n' >loose.txt
printf 'edit\n' >>a.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "unstaged changes to other files do not stop the hook" 0 $? "1 files" "$out"
expect "and are afterwards what they were, an untracked file never having moved" 0 "$(code cmp <(cat a.txt loose.txt) <(printf 'clean\nedit\nbad   \n'))"
fresh
printf 'good\n' >p.txt
git add p.txt
rm p.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "a staged file deleted from the working copy is checked as it is staged" 0 $? "trailing-whitespace  *1 files .* pass$" "$out"
expect "and is afterwards deleted still" 1 "$(code test -e p.txt)"
fresh
printf 'good\n' >':odd.txt'
printf 'good\n' >'two words.txt'
git add -A
printf 'bad   \n' >':odd.txt'
printf 'bad   \n' >'two words.txt'
out=$("$TK" run --hook pre-commit 2>&1)
expect "a name git could read as a pattern, and one of two words, are set aside as names" 0 $? "trailing-whitespace  *2 files .* pass$" "$out"
expect "and put back" 0 "$(code cmp <(cat ':odd.txt' 'two words.txt') <(printf 'bad   \nbad   \n'))"
fresh
for i in $(seq 1 17); do printf 'good\n' >"p$i.txt"; done
git add -A
printf 'bad   \n' >p9.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "with more staged files than git is asked about by name, one that differs is checked as staged" 0 $? "trailing-whitespace  *17 files .* pass$" "$out"
expect "and put back" 0 "$(code cmp p9.txt <(printf 'bad   \n'))"
# A submodule's checkout is another repository's, and is not set aside.
fresh
git init -q -b main inner
git -C inner commit -q --allow-empty -m first
git add inner 2>/dev/null
git -C inner commit -q --allow-empty -m second
out=$("$TK" run --hook pre-commit 2>&1)
expect "a staged submodule whose checkout is at another commit stops the run, and is named" 2 $? \
	"^toolkeeper: 1 staged file(s) have unstaged changes that are not set aside, and the checks read the working copy: inner. Stage or stash those changes, then commit again$" "$out"
expect "setup: and nothing was set aside for it" 1 "$(code grep -q 'set aside while' <<<"$out")"
# What a patch of text lines would not carry.
fresh
printf '\000\001' >bin.dat
printf 'x\n' >mode.txt
git add -A
git commit -q -m more
printf '\002\003' >>bin.dat
chmod +x mode.txt
printf 'new   \n' >intended.txt
git add -N intended.txt
printf 's\n' >s.txt
git add s.txt
state() {
	sha256sum bin.dat intended.txt
	stat -c %a mode.txt
	git status --short
}
before=$(state)
out=$("$TK" run --hook pre-commit 2>&1)
expect "a binary file, a changed mode and a file git only intends to add are set aside" 0 $? "trailing-whitespace  *1 files .* pass$" "$out"
expect "and put back: the bytes, the mode and the index are what they were" 0 0 '^same$' "$([ "$before" = "$(state)" ] && echo same)"
# The project below the repository's top.
fresh
mkdir sub
manifest sub/toolkeeper.toml
printf 'x\n' >sub/s.txt
git add -A
git commit -q -m sub
printf 'y\n' >>sub/s.txt
git add sub/s.txt
printf 'bad   \n' >>sub/s.txt
printf 'above   \n' >>a.txt
out=$(cd sub && "$TK" run --hook pre-commit 2>&1)
expect "with the project below the repository's top, its unstaged changes are set aside, in the git directory at the top" 0 $? \
	"set aside while the checks run, in $PWD/.git/toolkeeper-unstaged.patch\$" "$out"
expect "and put back, a change above the project being as it was" 0 "$(code cmp <(cat sub/s.txt a.txt) <(printf 'x\ny\nbad   \nclean\nabove   \n'))"
# A tool that runs once reads the project, and no file is given to it.
fresh
cat >toolkeeper.toml <<'T'
[tiers]
commit = "at commit"

[hooks]
pre-commit = "commit"

[tool.whole]
run   = ["sh", "-c", "! grep -q unstaged a.txt"]
tiers = ["commit"]
T
git add -A
git commit -q -m whole
printf 'unstaged\n' >>a.txt
printf 'n\n' >n.txt
git add n.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "a tool that runs once does not read an unstaged edit to a file of the project" 0 $? "^whole .* pass$" "$out"
git add a.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "setup: and the same tool refuses the edit once it is staged" 1 $? "^whole .* FINDINGS$" "$out"
# Actual commits of part of a file.
fresh
"$TK" install-hooks >/dev/null
printf 'one\n' >p.txt
git add p.txt
printf 'one\ntwo   \n' >p.txt
printf 'edit   \n' >>a.txt
out=$(git commit -m part 2>&1)
expect "a commit of part of a file goes through on what is staged" 0 $? "trailing-whitespace  *1 files .* pass$" "$out"
expect "records the staged bytes" 0 "$(code cmp <(git show HEAD:p.txt) <(printf 'one\n'))"
expect "and leaves the rest in the working copy, unstaged" 0 "$(code cmp <(
	git status --short
	cat p.txt a.txt
) <(printf ' M a.txt\n M p.txt\none\ntwo   \nclean\nedit   \n'))"
git add p.txt
printf 'one\ntwo\n' >p.txt
head=$(git rev-parse HEAD)
out=$(git commit -m refused 2>&1)
expect "a commit whose staged part has a finding is refused, though the working copy has none" 1 $? "^p.txt: trailing whitespace$" "$out"
expect "and nothing moved: the commit, the index and the working copy" 0 "$(code cmp <(
	git rev-parse HEAD
	git show :p.txt
	cat p.txt
	git status --short
) <(printf '%s\none\ntwo   \none\ntwo\n M a.txt\nMM p.txt\n' "$head"))"
# A tool of a check that writes, over a file with unstaged changes.
fresh
cat >toolkeeper.toml <<'T'
[tiers]
commit = "at commit"

[hooks]
pre-commit = "commit"

[tool.rewrite]
run   = ["sed", "-i", "s/old/new/", "{files}"]
files = ["*.txt"]
tiers = ["commit"]
T
printf 'old\n' >p.txt
git add -A
printf 'old\nunstaged\n' >p.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "a tool that rewrites a file with unstaged changes stops the run, and what it wrote is undone" 2 $? \
	"did not apply over what a tool wrote, so that was undone .*1 staged file(s) were changed by a tool during the run" "$(printf '%s' "$out" | tr '\n' ' ')"
expect "the working copy is what it was" 0 "$(code cmp p.txt <(printf 'old\nunstaged\n'))"
expect "and no patch is left" 1 "$(code test -e .git/toolkeeper-unstaged.patch)"
# A run that does not reach its end.
fresh
cat >toolkeeper.toml <<'T'
[tiers]
commit = "at commit"

[hooks]
pre-commit = "commit"

[tool.slow]
run   = ["sh", "-c", "touch started; exec sleep 3"]
tiers = ["commit"]
T
git add -A
git commit -q -m slow
printf 'good\n' >p.txt
git add p.txt
printf 'mine\n' >p.txt
# Waits until a file is there, or is not: what a run in the background does.
until_file() { # <test option> <file>
	for _ in $(seq 100); do
		test "$1" "$2" && return
		sleep 0.05
	done
}
"$TK" run --hook pre-commit >/dev/null 2>&1 &
run=$!
until_file -e started
expect "setup: while the tools run the working copy holds what is staged" 0 "$(code cmp p.txt <(printf 'good\n'))"
kill -9 $run
wait $run 2>/dev/null
until_file ! .git/toolkeeper-unstaged.patch
expect "a run that is killed leaves the working copy as it found it" 0 "$(code cmp p.txt <(printf 'mine\n'))"
rm started
timeout -s INT 1 "$TK" run --hook pre-commit >/dev/null 2>&1
expect "setup: an interrupt that reaches every process of a run ends it" 124 $?
until_file ! .git/toolkeeper-unstaged.patch
expect "and so does one that is interrupted" 0 "$(code cmp p.txt <(printf 'mine\n'))"
printf 'left\n' >.git/toolkeeper-unstaged.patch
out=$("$TK" run --hook pre-commit 2>&1)
expect "a patch that an earlier run left stops the next, which names it" 2 $? "/.git/toolkeeper-unstaged.patch holds unstaged changes that a run set aside" "$out"
expect "and touches neither it nor the working copy" 0 "$(code cmp <(cat .git/toolkeeper-unstaged.patch p.txt) <(printf 'left\nmine\n'))"
# A tool of the hook's tier that writes a file it is given leaves the index
# as it was: the commit would record what the tool did not leave behind.
fresh
cat >toolkeeper.toml <<'T'
[tiers]
commit = "at commit"
later  = "after it"

[hooks]
pre-commit = "commit"

[tool.rewrite]
run   = ["sed", "-i", "s/old/new/", "{files}"]
files = ["*.txt"]
tiers = ["commit"]

[tool.touch]
run   = ["touch", "-d", "2001-01-01", "{files}"]
files = ["*.txt"]
tiers = ["later"]
T
"$TK" install-hooks >/dev/null
printf 'old\n' >p.txt
git add -A
out=$(git commit -m rewritten 2>&1)
expect "the hook refuses the commit when a tool of its tier rewrites a staged file, and names the file" 1 $? \
	"1 staged file(s) were changed by a tool during the run.*: p.txt. Stage them, then commit again" "$out"
git checkout -q p.txt
out=$("$TK" run --tier commit --staged 2>&1)
expect "and so does a run of the staged files, as a command that stopped" 2 $? "staged file(s) were changed by a tool during the run.*: p.txt" "$out"
git checkout -q p.txt
"$TK" run --tier commit --staged --report "$W/rw.json" >/dev/null 2>&1
expect "whose report says 2 and why, beside the result of the tool that ran" 2 $? \
	'"exit_code": 2, "output_error": null, "stopped": "1 staged file(s) were changed by a tool during the run.*"name": "rewrite", "result": "pass"' "$(tr -s '\n ' ' ' <"$W/rw.json")"
git add p.txt
out=$(git commit -m staged-again 2>&1)
expect "staged as the message says, the commit goes through: the tool writes the files again and changes nothing in them" 0 $? "^rewrite .* 1 files .*pass" "$out"
printf 'more\n' >>p.txt
git add p.txt
out=$("$TK" run --tier later --staged 2>&1)
expect "a tool that changes only a file's modification time does not stop the run" 0 $? "^touch .* 1 files .*pass" "$out"
expect "setup: and the tool did change the time" 0 0 '^2001-01-01$' "$(date -r p.txt +%F)"

# --- commits that stage into a temporary index ---------------------------------
fresh
"$TK" install-hooks >/dev/null
printf 'bad   \n' >>a.txt
out=$(git commit -a -m all 2>&1)
expect "commit -a: the hook reads what -a stages, and refuses it" 1 $? "a.txt: trailing whitespace" "$out"
printf 'clean\n' >a.txt
printf 'bad   \n' >b.txt
git add b.txt
git commit -q -m b --no-verify
printf 'edit\n' >>a.txt
printf 'more   \n' >>b.txt
out=$(git commit -m only-a a.txt 2>&1)
expect "commit <path>: only the named file is checked" 0 $? "1 files" "$out"

# --- a hook that runs in the tools image (what can be checked without docker) ---
fresh
out=$("$TK" install-hooks --image 2>&1)
expect "the image hook needs the generated compose file" 2 $? "run .toolkeeper image. first" "$out"
printf '\n[image]\ndir = "ci"\n' >>toolkeeper.toml
"$TK" image >/dev/null
out=$("$TK" install-hooks --image 2>&1)
expect "then it is written" 0 $? "in the tools image" "$out"
# The hook is run with a stand-in for docker that records what it is given.
# It also waits for the container, which the stand-in does not record.
mkdir "$W/stub"
stand_in "$W/stub/docker" "" "[ \"\$1\" = wait ] || $record_args"
printf 'more\n' >>a.txt
ARGS="$W/args" PATH="$W/stub:$PATH" git commit -q -a -m image >/dev/null 2>&1
expect "commit -a: the hook gives docker the compose file, a name for the container, the index git names as a path in the tree, and the hook's run" 0 $? \
	"ci/docker-compose.toolkeeper.yml run --rm -T --name toolkeeper-hook-[0-9]* -e GIT_INDEX_FILE=.git/index.lock toolkeeper run --manifest toolkeeper.toml --root . --hook pre-commit$" \
	"$(tr '\n' ' ' <"$W/args" | sed 's/ $//')"
# The service runs as the caller: where the caller's ids cannot be read the
# hook stops, and does not start the service as nobody.
rm "$W/args"
stand_in "$W/stub/id" "" "exit 1"
printf 'again\n' >>a.txt
ARGS="$W/args" PATH="$W/stub:$PATH" git commit -q -a -m ids >/dev/null 2>&1
expect "where the caller's ids cannot be read the hook refuses the commit, and docker is not started" 1 $? '^none$' "$([ -e "$W/args" ] && echo started || echo none)"
git reset -q --hard
rm -r "$W/stub"
# A linked worktree's git directory is in the repository it belongs to, so
# the image is given that directory as well, where the worktree names it.
git add -A
git commit -q -m image-files --no-verify
git worktree add -q "$W/wt2" -b wt2 2>/dev/null
mkdir "$W/stub"
stand_in "$W/stub/docker" "" "[ \"\$1\" = wait ] || $record_args"
(cd "$W/wt2" && printf 'x\n' >x.txt && git add x.txt && ARGS="$W/args" PATH="$W/stub:$PATH" git commit -q -m x >/dev/null 2>&1)
expect "in a linked worktree the image hook gives docker the repository's git directory at its own path, and the worktree's index there" 0 $? \
	"ci/docker-compose.toolkeeper.yml run --rm -T --name toolkeeper-hook-[0-9]* -v $PWD/.git:$PWD/.git -e GIT_INDEX_FILE=$PWD/.git/worktrees/wt2/index toolkeeper run --manifest toolkeeper.toml --root . --hook pre-commit\$" \
	"$(tr '\n' ' ' <"$W/args" | sed 's/ $//')"
rm "$W/args"
printf 'y\n' >y.txt && git add y.txt && ARGS="$W/args" PATH="$W/stub:$PATH" git commit -q -m y >/dev/null 2>&1
expect "in the main working tree it gives the tree alone, and the index as a path in it" 0 $? \
	"run --rm -T --name toolkeeper-hook-[0-9]* -e GIT_INDEX_FILE=.git/index toolkeeper run " "$(tr '\n' ' ' <"$W/args")"
# A run whose container ended before it put the unstaged changes back
# leaves their patch, which the script applies once the container is gone.
printf 'kept\n' >>a.txt
git diff >"$W/left.patch"
git checkout -q a.txt
stand_in "$W/stub/docker" "" "[ \"\$1\" = wait ] || { cp '$W/left.patch' .git/toolkeeper-unstaged.patch; exit 130; }"
printf 'z\n' >z.txt && git add z.txt
PATH="$W/stub:$PATH" git commit -q -m z >/dev/null 2>&1
expect "the script puts back the unstaged changes that a run in the image left, and refuses the commit as the run did" 1 $? \
	'^ M a.txt$' "$(git status --short a.txt)"
expect "and removes the patch" 1 "$(code test -e .git/toolkeeper-unstaged.patch)"
rm -r "$W/stub" "$W/args" "$W/left.patch"
git worktree remove --force "$W/wt2" 2>/dev/null
mkdir -p sub2 && cp toolkeeper.toml sub2/ && out=$(cd sub2 && "$TK" install-hooks --image 2>&1)
expect "the image hook is refused for a manifest below the repository top" 2 $? "top of the repository" "$out"

# --- hooks ---------------------------------------------------------------------
fresh
"$TK" install-hooks >/dev/null
git worktree add -q "$W/wt" -b wt 2>/dev/null
out=$(cd "$W/wt" && printf 'bad   \n' >w.txt && git add w.txt && git commit -q -m w 2>&1)
expect "a second worktree's commit is checked against its own files" 1 $? "^w.txt: trailing whitespace$" "$out"
out=$(cd "$W/wt" && printf 'good\n' >w.txt && git add w.txt && printf 'good\nbad   \n' >w.txt && git commit -m part 2>&1)
expect "and a commit of part of a file there goes through on what is staged, the rest kept in that worktree's git directory meanwhile" 0 $? \
	"set aside while the checks run, in .*/repo/.git/worktrees/wt/toolkeeper-unstaged.patch$" "$out"
expect "which records the staged bytes and leaves the rest unstaged" 0 "$(code cmp <(
	git -C "$W/wt" show HEAD:w.txt
	cat "$W/wt/w.txt"
	git -C "$W/wt" status --short
) <(printf 'good\ngood\nbad   \n M w.txt\n'))"
git worktree remove --force "$W/wt" 2>/dev/null
sed -i "s|^tk=.*|tk='/no/such/toolkeeper'|" .git/hooks/pre-commit
printf 'c\n' >c.txt
git add c.txt
out=$(git commit -m c 2>&1)
expect "a hook whose toolkeeper is gone refuses the commit and says why" 1 $? "is missing; run install-hooks again" "$out"
fresh
git config core.hooksPath .githooks
"$TK" install-hooks >/dev/null
expect "core.hooksPath is honoured" 0 "$(code test -x .githooks/pre-commit)"

# --- the image files' directory ------------------------------------------------
fresh
printf '\n[image]\ndir = "ci/img"\n' >>toolkeeper.toml
out=$("$TK" image 2>&1)
expect "[image] dir places the two files" 0 "$(code ls ci/img/toolkeeper.Dockerfile ci/img/docker-compose.toolkeeper.yml)"
expect "and the compose file mounts the project root from there" 0 0 '^      - ../..:/work$' "$(cat ci/img/docker-compose.toolkeeper.yml)"
expect "and names its compose project, so one of the project's own beside it is another" 0 0 '^name: toolkeeper$' "$(cat ci/img/docker-compose.toolkeeper.yml)"
out=$("$TK" image --check 2>&1)
expect "image --check reads the same directory with no option" 0 $?
printf '# edited\n' >>ci/img/toolkeeper.Dockerfile
out=$("$TK" image --check 2>&1)
expect "an edited generated file is stale" 1 $? "toolkeeper.Dockerfile" "$out"
fresh
printf '\n[image]\ndir = "../elsewhere"\n' >>toolkeeper.toml
out=$("$TK" image 2>&1)
expect "an image directory that climbs out of the root is refused" 2 $? "under the project root" "$out"
fresh
printf '\n[image]\ndir = "/tmp"\n' >>toolkeeper.toml
out=$("$TK" image 2>&1)
expect "an image directory outside the root is refused" 2 $? "under the project root" "$out"
# The base, the node tag and the image's name are each written into a line
# of a generated file as they are, so each is the text of a reference and
# nothing that either file reads as more. Each is a TOML string's text.
fresh
printf '\n[image]\nbase = "registry.example:5000/Team_a/base-img:1.2"\nnode = "22.1-bookworm-slim"\nname = "team/proj_tools.v2"\n[tool.prettier]\n' >>toolkeeper.toml
"$TK" image >/dev/null
expect "a base with a registry and a port, a node tag and a name with a path are written as given" 0 $? "^3$" \
	"$(cat toolkeeper.Dockerfile docker-compose.toolkeeper.yml | grep -c -e '^FROM registry.example:5000/Team_a/base-img:1.2 AS build-tools$' -e '^FROM node:22.1-bookworm-slim AS node$' -e "^    image: \${TOOLKEEPER_IMAGE:-team/proj_tools.v2}:[0-9a-f]*\$")"
for bad in 'base = ubuntu AS toolkeeper' 'base = --platform=linux/arm64' "base = ubuntu:\${TOOLKEEPER}" 'base = ubuntu\nUSER root' \
	'node = 22 AS toolkeeper' 'node = 22\nRUN id' 'name = tools}:x\n    privileged: true' 'name = tools #x' 'name = '; do
	fresh
	printf '\n[image]\n%s = "%s"\n[tool.prettier]\n' "${bad%% = *}" "${bad#* = }" >>toolkeeper.toml
	out=$("$TK" image 2>&1)
	expect "[image] $bad, which is more than a reference, is refused, and nothing is written" 2 $? \
		"^toolkeeper: \[image\] ${bad%% = *} takes letters, digits and .* beginning with a letter or digit$" "$out$(ls toolkeeper.Dockerfile 2>/dev/null)"
done

# --- the make fragment ---------------------------------------------------------
fresh
"$TK" make >tk.mk
printf 'include tk.mk\n' >Makefile
out=$(make -s TOOLKEEPER="$TK" check-echo ARGS='--flag "a b"' 2>&1)
expect "make: one tool, with ARGS, each one whole" 0 $? "args:2 \[--flag\] \[a b\]" "$out"
out=$(make -s --warn-undefined-variables TOOLKEEPER="$TK" check-echo 2>&1)
expect "make: without ARGS the tool is given none, and a make that warns of undefined variables has none to name" 0 $? \
	'^0 args:0$' "$(printf '%s' "$out" | grep -c 'undefined variable') $(printf '%s' "$out" | grep '^args:')"
out=$(make -s TOOLKEEPER="$TK" check-empty 2>&1)
expect "make: a tier's target runs that tier, here one with no tool" 2 $? "no tools are selected" "$out"
out=$(make -s TOOLKEEPER="$TK" check-doctor 2>&1)
expect "make: the doctor target runs doctor" 0 $? "^echo .*wanted any" "$out"
# A prefix begins each target's name. One that is empty, holds a character a
# name may not, or begins like an option or like one of make's special targets
# (with a tool named PHONY, `.` would write `.PHONY:` with a recipe) is
# refused, and no fragment written: the text is the count of bytes on
# standard output, then the diagnostic.
for c in make cmake; do
	for bad in "" "my checks-" "-x" "." ".x-"; do
		"$TK" $c --prefix "$bad" >out 2>err
		expect "$c: the prefix '$bad' is refused, and nothing is written" 2 $? "^0 toolkeeper: --prefix takes letters, digits and" "$(wc -c <out) $(cat err)"
	done
done
# Paths go into the fragments as written. A directory whose name holds a
# space, and a dollar sign that make would expand, is carried.
# shellcheck disable=SC2016
odd='d$i r'
mkdir "$odd"
cp toolkeeper.toml "$odd/t.toml"
"$TK" make --manifest "$odd/t.toml" >tk2.mk
printf 'include tk2.mk\n' >M2
out=$(make -s -f M2 TOOLKEEPER="$TK" check-echo 2>&1)
expect "make: a manifest path with a space and a dollar sign survives" 0 $? "args:" "$out"
mkdir "sp ace"
cp toolkeeper.toml "sp ace/"
out=$("$TK" cmake --manifest "sp ace/toolkeeper.toml" 2>&1)
expect "cmake: a manifest path with a space is carried, quoted" 0 $? "^set(_tk_opts --manifest \"$PWD/sp ace/toolkeeper.toml\" --root \"$PWD/sp ace\" " "$out"
# The fragment is included into the project's own scope. A project whose
# policies predate CMake 3.21 keeps a loop variable after its loop.
"$TK" cmake >tk.cmake
mkdir scope
cat >scope/CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.20)
project(scope NONE)
include("$PWD/tk.cmake")
foreach(name _t _tk _tk_opts)
  if(DEFINED \${name})
    message(SEND_ERROR "left: \${name}")
  endif()
endforeach()
T
out=$(cmake -S scope -B scope/build 2>&1)
expect "cmake: the fragment leaves none of its variables in the project that includes it" 0 $? "Build files have been written" "$out"
# What a generator wrote there is not the project's to check below.
rm -r scope
# What a fragment cannot carry is refused, and no fragment written.
uncarried() { # <generator> <what the name holds> <directory name>
	mkdir "$3"
	cp toolkeeper.toml "$3/"
	"$TK" "$1" --manifest "$3/toolkeeper.toml" >out 2>err
	expect "$1: a path that holds $2 is refused, and nothing is written" 2 $? "^0 toolkeeper: .* holds .* fragment cannot carry$" "$(wc -c <out) $(cat err)"
}
uncarried make "a line break" $'m\nl'
uncarried make "a #" 'm#h'
uncarried cmake "a line break" $'c\nl'
uncarried cmake "a quote" 'c"q'
uncarried cmake "a square bracket" 'c[b'
# The make recipe the README shows, as written there.
awk '/^```make$/ { on = 1; next } /^```$/ { on = 0 } on' "$README" >Makefile
mkdir "$W/named"
ln -s "$TK" "$W/named/toolkeeper"
out=$(PATH="$W/named:$PATH" make -s check-commit 2>&1)
rc=$?
rm -r "$W/named"
expect "make: the README's recipe works as written" 0 $rc "trailing-whitespace" "$out"

# --- tools that cannot run, and version queries that fail ------------------------
fresh
cat >m3.toml <<'T'
[tiers]
g = "x"

[tool.nostart-files]
run        = ["./nostart.sh", "{files}"]
files      = ["*.txt"]
on_finding = "report"
tiers      = ["g"]

[tool.nostart-whole]
run        = "./nostart.sh"
on_finding = "report"
tiers      = ["g"]

[tool.denied-whole]
run        = "./denied.sh"
on_finding = "report"
tiers      = ["g"]

[tool.probe-fails]
run     = "./probe.sh"
version = "7.1.1"
tiers   = ["g"]

[tool.probe-other]
run     = "./probe.sh"
version = "7.2"
tiers   = ["g"]

[tool.unsought]
run   = ["/no/such/program", "{files}"]
files = ["*.none"]
tiers = ["g"]
T
# Its owner, who runs this, has no execute bit; the group and the others do.
printf '#!/bin/sh\nexit 0\n' >denied.sh
chmod 0645 denied.sh
printf '#!/no/such/interpreter\nexit 0\n' >nostart.sh
cat >probe.sh <<'S'
#!/bin/sh
[ "$1" = --version ] || exit 0
echo "cannot initialize tool 7.1.1" >&2
exit 2
S
chmod +x nostart.sh probe.sh
# A tool whose findings are only reported is still unusable when it cannot
# be started, given files or not, with its output shown or captured.
for t in nostart-files nostart-whole probe-fails; do
	out=$("$TK" run --manifest m3.toml --tool $t 2>&1)
	expect "$t: unusable, exit 2" 2 $? "UNUSABLE" "$out"
done
rm -f r.json
out=$("$TK" run --manifest m3.toml --tool nostart-whole --report r.json 2>&1)
expect "nostart-whole: the same with its output captured for a report" 2 $? '"name": "nostart-whole", "result": "unusable"' "$(cat r.json)"
# A tool a signal ends did not run to its end: unusable too, and what it had
# printed is still shown.
cat >m5.toml <<'T'
[tool.killed-files]
run        = ["sh", "-c", "echo before; kill -KILL $$", "sh", "{files}"]
files      = ["*.txt"]
on_finding = "report"

[tool.killed-whole]
run        = ["sh", "-c", "echo before; kill -KILL $$"]
on_finding = "report"
T
for t in killed-files killed-whole; do
	out=$("$TK" run --manifest m5.toml --tool $t 2>&1)
	expect "$t: ended by a signal, unusable, exit 2" 2 $? "^before .*UNUSABLE: ended by signal: 9 " "$(printf '%s' "$out" | tr '\n' ' ')"
done
out=$("$TK" doctor --manifest m3.toml --tool denied-whole 2>&1)
expect "doctor: a file whose execute bits are not the caller's is missing" 2 $? "MISSING" "$out"
out=$("$TK" run --manifest m3.toml --tool unsought 2>&1)
expect "a tool with no matching file is skipped before it is looked for" 0 $? "skipped: no matching files" "$out"
out=$("$TK" doctor --manifest m3.toml --tool probe-fails 2>&1)
expect "doctor: a failed version query gives no version" 2 $? "VERSION UNKNOWN" "$out"
sed -i 's/exit 2$/exit 0/' probe.sh
out=$("$TK" doctor --manifest m3.toml --tool probe-fails 2>&1)
expect "doctor: the same query, succeeding, is read" 0 $? "7.1.1 *ok" "$out"
out=$("$TK" doctor --manifest m3.toml --tool probe-other 2>&1)
expect "doctor: another version than the wanted one is named" 2 $? "wanted 7.2 .*found 7.1.1 .*WRONG VERSION" "$out"
out=$("$TK" run --manifest m3.toml --tool probe-other 2>&1)
expect "and a run with it is unusable" 2 $? "UNUSABLE: installed 7.1.1, wanted 7.2" "$out"

# A project command that a host may lack: skipped there, and never a pass.
fresh
cat >>toolkeeper.toml <<'T'

[tool.maybe]
run      = ["no-such-formatter", "--check", "{files}"]
fix      = ["{files}"]
files    = ["*.txt"]
tiers    = ["commit"]
optional = true
T
out=$("$TK" run --tier commit 2>&1)
expect "an optional project command whose program is not installed is skipped, and the run says so" 0 $? "^maybe .* - files .* skipped: not installed$" "$out"
out=$("$TK" run --tier commit --fix 2>&1)
expect "and so is its fix" 0 $? "^maybe .* skipped: not installed$" "$out"
out=$("$TK" run --tool maybe --no-skip 2>&1)
expect "a run that may skip nothing fails on it" 2 $? "^maybe .* SKIPPED: not installed$" "$out"
"$TK" run --tier commit --report "$W/maybe.json" >/dev/null 2>&1
expect "a report holds it as skipped, with the reason" 0 $? '"name": "maybe", "result": "skipped", "reason": "not installed"' "$(tr -s '\n ' ' ' <"$W/maybe.json")"
out=$("$TK" doctor 2>&1)
expect "doctor shows it as absent, and the project as usable" 0 $? "^maybe .* absent " "$out"
mkdir bin
stand_in bin/no-such-formatter "" 'echo "would reformat"; exit 1'
out=$(PATH="$PWD/bin:$PATH" "$TK" run --tier commit 2>&1)
expect "where the program is installed the command runs, and its findings count" 1 $? "^maybe .* 1 files .* FINDINGS$" "$out"
sed -i '/^optional = true$/d' toolkeeper.toml
out=$("$TK" run --tier commit 2>&1)
expect "without the key the same command cannot be run, and the run fails" 2 $? "^maybe .* UNUSABLE: " "$out"
bad_manifest "optional on a catalogue tool" '.optional. is for a project command; toolkeeper installs a catalogue tool' '[tool.shellcheck]
optional = true'

# --- built-in checks that do not complete ----------------------------------------
fresh
cat >m8.toml <<'T'
[tiers]
g = "x"

[tool.check-symlinks]
tiers = ["g"]

[tool.trailing-whitespace]
on_finding = "report"
tiers      = ["g"]
T
printf 'z\n' >$'bad\xff.txt'
git add -- $'bad\xff.txt'
out=$("$TK" run --manifest m8.toml --tool check-symlinks 2>&1)
expect "an index path a check cannot read as text: unusable, exit 2" 2 $? "UNUSABLE: the check did not complete" "$out"
git rm -q --cached -- $'bad\xff.txt'
rm -- $'bad\xff.txt'
printf 'x\n' >locked.txt
chmod 000 locked.txt
out=$("$TK" run --manifest m8.toml --tool trailing-whitespace 2>&1)
expect "a file check that cannot read a file: unusable, exit 2" 2 $? "UNUSABLE: locked.txt: Permission denied" "$out"
chmod 644 locked.txt
# A binary file is told from its first bytes and read no further: one too
# large to hold in memory is passed over, and the text beside it is read.
truncate -s 1T sparse.bin
printf 'bad   \n' >beside.txt
out=$("$TK" run --manifest m8.toml --tool trailing-whitespace 2>&1)
expect "a binary file larger than memory is passed over, and the text beside it read" 0 $? "^beside.txt: trailing whitespace$" "$out"
rm sparse.bin beside.txt

# --- links that cannot be examined -------------------------------------------------
# A directory without search permission hides what is in it: a link below it
# cannot be examined, and neither can a target in it. check-symlinks then has
# no result, which is neither a pass nor a finding.
links() { # a new repository with check-symlinks under each finding policy
	fresh
	printf '[tiers]\ng = "x"\n[tool.check-symlinks]\ntiers = ["g"]\n' >fail.toml
	printf '[tiers]\ng = "x"\n[tool.check-symlinks]\non_finding = "report"\ntiers = ["g"]\n' >report.toml
}
denied() { # <label> <path the reason names> [<reason>]: unusable, shown and in the report
	local out why=${3:-Permission denied}
	rm -f r.json
	out=$("$TK" run --manifest fail.toml --tier g --report r.json 2>&1)
	expect "$1: unusable, the path and the reason shown and in the report" 2 $? \
		"toolkeeper: $2: $why.*\"result\": \"unusable\", \"reason\": \"$2: $why" "$(printf '%s\n' "$out" "$(cat r.json)" | tr '\n' ' ')"
}
links
mkdir shut
ln -s nowhere shut/broken
git add shut/broken
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "a broken link is a finding" 1 $? "^shut/broken: broken symlink$" "$out"
chmod 0600 shut
denied "a broken link below a directory that cannot be searched" shut/broken
chmod 0755 shut
links
mkdir shut open
printf 't\n' >shut/target.txt
ln -s ../shut/target.txt open/valid
git add open/valid
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "a link to a file that is there passes" 0 $?
chmod 0600 shut
denied "a link into a directory that cannot be searched" open/valid
chmod 0755 shut
rm open/valid
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "an indexed link the working tree no longer holds is not a finding" 0 $?
links
ln -s round round
ln -s there back
ln -s back there
git add round there back
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "links that lead to each other are broken links, each one named" 1 $? '^3$' "$(printf '%s' "$out" | grep -c ': broken symlink$')"
links
ln -s there/ slash
ln -s back there
ln -s there back
git add slash there back
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "so is a link to them whose target is written with a closing slash" 1 $? '^slash: broken symlink$' "$out"
# A link both sides of a merge changed is in the index once per side.
links
ln -s gone-a link
git add link
git commit -q -m link
git checkout -q -b other
ln -sfn gone-b link
git commit -q -am other
git checkout -q main
ln -sfn gone-c link
git commit -q -am main
git merge -q other >/dev/null 2>&1
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "a link in conflict is reported once" 1 $? '^1$' "$(printf '%s' "$out" | grep -c '^link: broken symlink$')"
# Linux follows 40 links in one lookup. A chain that passes is kept to 20
# here: with more, and the directory changing under it, Linux now and then
# refuses a path it would follow.
links
prev=a.txt
for i in $(seq 1 41); do
	ln -s "$prev" "c$i"
	prev=c$i
done
git add c20
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "twenty links in a row to a file pass" 0 $? "^check-symlinks .*pass" "$out"
git add c41
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "forty-one are more than the system follows: a broken link" 1 $? "^c41: broken symlink$" "$out"
# The directory an indexed link was in becomes a link to itself: the entry
# cannot be looked at, which is not the same as its being gone.
links
mkdir parent
ln -s nowhere parent/link
git add parent/link
mv parent aside
ln -s parent parent
denied "an indexed link below a directory link that leads to itself" parent/link "Too many levels of symbolic links"
links
ln -s round round
ln -s round/x via
git add via
out=$("$TK" run --manifest fail.toml --tier g 2>&1)
expect "a target below a directory link that leads to itself cannot be examined: exit 2" 2 $? "^toolkeeper: via: Too many levels of symbolic links" "$out"

# Links the system follows, and those it refuses.
# Linux follows 40 links in one lookup, the links in the directory part of a
# path counted with the rest. Each row is first put to the system itself.
# `links` and `denied` are the section above's.
maze() { # <directory links> <other links, via among them> [<last name>]: via leads to real/<last name>
	local i prev=real
	links
	mkdir real
	: >real/file
	for i in $(seq "$1" -1 1); do
		ln -s "$prev" "d$i"
		prev=d$i
	done
	prev=$prev/${3:-file}
	for i in $(seq $(($2 - 1)) -1 1); do
		ln -s "$prev" "f$i"
		prev=f$i
	done
	ln -s "$prev" via
	git add via
}
sound() { # <label>: the system follows via, and the check passes
	local out
	expect "setup: $1: the system follows it" 0 "$(code test -e via)"
	rm -f r.json
	out=$("$TK" run --manifest fail.toml --tier g --report r.json 2>&1)
	expect "$1: the check passes" 0 $? '"name": "check-symlinks", "result": "pass"' "$(cat r.json)"
}
refused() { # <label>: the system does not follow via, and the check is unusable
	expect "setup: $1: the system does not follow it" 1 "$(code test -e via)"
	denied "$1" via "Too many levels of symbolic links"
}
maze 10 10
sound "20 links, 10 of them directories"
# Read one at a time, each of these 41 links is there and leads on; only the
# one lookup of the whole path fails, so the check has no result to give.
maze 40 1
refused "41 links, 40 of them directories"
maze 20 21
refused "41 links, 20 of them directories"
maze 1 40
refused "41 links, one of them a directory"
# The same number of links with nothing at the end: the target is not there,
# whatever the number of links before it.
maze 20 21 nofile
rm -f r.json
out=$("$TK" run --manifest fail.toml --tier g --report r.json 2>&1)
expect "41 links to a file that is not there: a broken link, shown and in the report" 1 $? \
	'via: broken symlink.*"name": "check-symlinks", "result": "findings"' "$(printf '%s\n' "$out" "$(cat r.json)" | tr '\n' ' ')"
rm -f r.json
out=$("$TK" run --manifest report.toml --tier g --report r.json 2>&1)
expect "and reported when findings are only reported" 0 $? '"name": "check-symlinks", "result": "reported"' "$(cat r.json)"

# --- file operands -------------------------------------------------------------
fresh
printf 'x  \n' >./--fix
printf 'y  \n' >b.txt
git add -- --fix b.txt
out=$("$TK" run --tool trailing-whitespace 2>&1)
expect "a file named like an option is checked as a file" 1 $? "^./--fix: trailing whitespace" "$out"
out=$("$TK" builtin trailing-whitespace -x 2>&1)
expect "a built-in check refuses an operand that begins with -" 2 $? "not a file operand" "$out"
fresh
printf 'outside  \n' >"$W/outside.txt"
ln -s "$W/outside.txt" link.txt
git add link.txt
out=$("$TK" files --tool trailing-whitespace 2>&1)
expect "a symlink is not given to a tool" 0 $? '^0$' "$(printf '%s' "$out" | grep -c link.txt)"
printf 'y  \n' >real.txt
"$TK" builtin trailing-whitespace --fix link.txt real.txt
expect "a built-in fix given one directly fixes the file beside it and does not write through the link" 0 "$(code cmp "$W/outside.txt" <(printf 'outside  \n'))" '^y$' "$(cat real.txt)"
fresh
mkdir linked "$W/outdir"
printf 'in  \n' >linked/in.txt
git add linked/in.txt
rm -r linked
printf 'outside  \n' >"$W/outdir/in.txt"
ln -s "$W/outdir" linked
out=$("$TK" files --tool trailing-whitespace 2>&1)
expect "a file below a symlinked directory is not given to a tool" 0 $? '^0$' "$(printf '%s' "$out" | grep -c in.txt)"
printf 'y  \n' >real.txt
"$TK" builtin trailing-whitespace --fix linked/in.txt real.txt
expect "nor does a built-in fix given such a path write through the directory" 0 "$(code cmp "$W/outdir/in.txt" <(printf 'outside  \n'))" '^y$' "$(cat real.txt)"
rm -r "$W/outdir"
fresh
printf 'z  \n' >$'bad\xff.txt'
out=$("$TK" run --tool trailing-whitespace 2>&1)
expect "a path that is not UTF-8 is an error, not left out" 2 $? "not a UTF-8 path" "$out"
fresh
mkdir "$W/elsewhere"
ln -s "$W/elsewhere" img
printf '\n[image]\ndir = "img/x"\n' >>toolkeeper.toml
out=$("$TK" image 2>&1)
expect "an image directory through a symlink is refused" 2 $? "is a symlink" "$out"
expect "and nothing is written there" 0 0 '^0$' "$(find "$W/elsewhere" -mindepth 1 | wc -l)"
rm -r img "$W/elsewhere"

# --- hooks: the root they were installed with, and removal ----------------------
fresh
mkdir config
manifest config/toolkeeper.toml
git add -A && git commit -q -m config
"$TK" install-hooks --manifest config/toolkeeper.toml --root . >/dev/null
printf 'bad   \n' >source.txt
git add source.txt
out=$("$TK" run --manifest config/toolkeeper.toml --root . --hook pre-commit 2>&1)
expect "a run with a nested manifest and --root checks the root" 1 $? "source.txt: trailing whitespace" "$out"
out=$(git commit -m s 2>&1)
expect "and so does the hook installed with them" 1 $? "source.txt: trailing whitespace" "$out"
fresh
"$TK" install-hooks >/dev/null
sed -i '/^\[hooks\]/,/^pre-commit/d' toolkeeper.toml
out=$("$TK" remove-hooks 2>&1)
expect "remove-hooks takes out a hook the manifest no longer names" 1 "$(code test -e .git/hooks/pre-commit)" "^removed .*/pre-commit$" "$out"
out=$("$TK" install-hooks 2>&1)
expect "install-hooks with no [hooks] says so" 2 $? "the manifest has no \[hooks\]" "$out"
fresh
ln -s /no/such/hook .git/hooks/pre-commit
out=$("$TK" install-hooks 2>&1)
expect "a dangling symlink where the hook goes is not replaced" 2 $? "not written by toolkeeper" "$out"
rm .git/hooks/pre-commit
printf '#!/bin/sh\n# mine\n# Installed by toolkeeper. (quoted)\n' >.git/hooks/pre-commit
out=$("$TK" install-hooks 2>&1)
expect "a script that only quotes the mark is not toolkeeper's, and is not overwritten" 2 $? "not written by toolkeeper" "$out"
"$TK" remove-hooks >/dev/null 2>&1
expect "nor removed" 0 "$(code test -f .git/hooks/pre-commit)"
# The hook pre-commit generates is in every checkout of a project that used
# that manager, and is replaced. A hook of someone's own is not, nor is a
# generated one that runs such a hook first.
fresh
generated() { # <file>: the script pre-commit writes, which here refuses every commit
	printf '#!/usr/bin/env bash\n# File generated by pre-commit: https://pre-commit.com\n# ID: 138fd403232d2ddd5efb44317e38bf03\nexit 1\n' >"$1"
	chmod 750 "$1"
}
kept() { # the hooks directory's files: their names, modes and bytes
	(cd .git/hooks && for f in pre-commit pre-commit.legacy pre-push; do [ -e $f ] && stat -c '%n %a' $f && sha256sum <$f; done)
}
generated .git/hooks/pre-commit
printf '#!/bin/sh\n# mine\n' >.git/hooks/pre-commit.legacy
chmod 700 .git/hooks/pre-commit.legacy
before=$(kept)
out=$("$TK" install-hooks 2>&1)
expect "a generated hook that runs a .legacy hook first is not replaced, and both are named" 2 $? \
	"/pre-commit was written by pre-commit and runs .*/pre-commit.legacy first; remove or move both" "$out"
expect "both are what they were, bytes and mode" 0 0 '^same$' "$([ "$before" = "$(kept)" ] && echo same)"
rm .git/hooks/pre-commit.legacy
before=$(kept)
cp toolkeeper.toml "$W/good.toml"
printf 'nonsense = 1\n' >>toolkeeper.toml
out=$("$TK" install-hooks 2>&1)
expect "a manifest that cannot be read: nothing is installed" 2 $? "nonsense" "$out"
expect "and the generated hook is what it was" 0 0 '^same$' "$([ "$before" = "$(kept)" ] && echo same)"
cp "$W/good.toml" toolkeeper.toml
out=$("$TK" install-hooks --image 2>&1)
expect "an image hook whose compose file is missing: nothing is installed" 2 $? "run .toolkeeper image. first" "$out"
expect "and the generated hook is what it was" 0 0 '^same$' "$([ "$before" = "$(kept)" ] && echo same)"
sed -i 's/^pre-commit = "commit"$/pre-commit = "commit"\npre-push = "commit"/' toolkeeper.toml
printf '#!/bin/sh\n# mine\n' >.git/hooks/pre-push
before=$(kept)
out=$("$TK" install-hooks 2>&1)
expect "with a second hook that is someone's own, neither is written" 2 $? "/pre-push exists and was not written by toolkeeper" "$out"
expect "and both are what they were" 0 0 '^same$' "$([ "$before" = "$(kept)" ] && echo same)"
cp "$W/good.toml" toolkeeper.toml
out=$("$TK" install-hooks 2>&1)
expect "the hook pre-commit generated is replaced" 0 $? "^wrote .*/pre-commit (tier .commit.)$" "$out"
expect "by toolkeeper's, which can be run" 0 0 '^# Installed by toolkeeper. .* 755$' "$(sed -n 2p .git/hooks/pre-commit) $(stat -c %a .git/hooks/pre-commit)"
out=$("$TK" install-hooks 2>&1 && git commit --allow-empty -m replaced 2>&1)
expect "a second install succeeds, and a commit runs the tier" 0 $? "trailing-whitespace .* skipped: no matching files" "$out"
expect "the hook of someone's own having stayed" 0 "$(code cmp .git/hooks/pre-push <(printf '#!/bin/sh\n# mine\n'))"
rm "$W/good.toml"
# Each of two installs at once finds the other's script whole or not yet
# there, and never one it would take for someone else's.
fresh
failed_installs=0
for _ in $(seq 60); do
	"$TK" install-hooks >/dev/null 2>&1 &
	"$TK" install-hooks >/dev/null 2>&1 || failed_installs=$((failed_installs + 1))
	wait $! || failed_installs=$((failed_installs + 1))
done
expect "two installs at once both succeed, sixty times over" 0 $failed_installs
out=$(git commit --allow-empty -m hooked 2>&1)
expect "and the hook they leave runs its tier" 0 $? "trailing-whitespace .* skipped: no matching files" "$out"

# --- paths given relative to another directory ----------------------------------
fresh
mkdir build
printf '[]\n' >build/compile_commands.json
printf '#!/bin/sh\nexit 0\n' >local.sh
chmod +x local.sh
cat >m4.toml <<'T'
[tiers]
g = "x"

[tool.db]
run   = ["test", "-f", "{build_dir}/compile_commands.json"]
needs = "compile-db"
tiers = ["g"]

[tool.local]
run   = "./local.sh"
tiers = ["g"]
T
out=$(cd "$W" && "$TK" run --manifest repo/m4.toml --build-dir repo/build --tool db 2>&1)
expect "--build-dir is taken from where toolkeeper starts, in the check and the run" 0 $? "pass" "$out"
out=$(cd "$W" && "$TK" run --manifest repo/m4.toml --tool local 2>&1)
expect "a project command ./x is found from the project root" 0 $? "pass" "$out"
# Every tool starts in the root, so a root that cannot be entered is refused
# before a tool is called unusable for it: a file, and a closed directory.
out=$("$TK" run --manifest m4.toml --tool local --root local.sh 2>&1)
expect "--root that names a file is refused, and no tool is blamed" 2 $? "^toolkeeper: --root $PWD/local.sh: Not a directory" "$out"
mkdir closed
chmod 000 closed
out=$("$TK" run --manifest m4.toml --tool local --root closed 2>&1)
expect "so is a directory without search permission" 2 $? "^toolkeeper: --root $PWD/closed: Permission denied" "$out"
rmdir closed
# One name, two files: version 1.0 where toolkeeper is started, 2.0 in the
# project root, where the tool runs.
printf '[tiers]\ng = "x"\n[tool.pathtool]\nrun = "pathtool"\nversion = "1.0"\ntiers = ["g"]\n' >m9.toml
mkdir bin "$W/from" "$W/from/bin"
stand_in bin/pathtool "pathtool 2.0" "echo ran 2.0"
stand_in pathtool "pathtool 2.0" "echo ran 2.0"
stand_in "$W/from/bin/pathtool" "pathtool 1.0" "echo ran 1.0"
stand_in "$W/from/pathtool" "pathtool 1.0" "echo ran 1.0"
out=$(cd "$W/from" && PATH="bin:$PATH" "$TK" run --manifest "$W/repo/m9.toml" --tool pathtool 2>&1)
expect "a relative PATH entry: the file whose version was asked is the file run" 0 $? "^ran 1.0$" "$out"
out=$(cd "$W/from" && PATH=":$PATH" "$TK" run --manifest "$W/repo/m9.toml" --tool pathtool 2>&1)
expect "and the same for an empty one" 0 $? "^ran 1.0$" "$out"
rm -r "$W/from"
# Side-by-side installs: <name>-<major> is taken before <name>.
stand_in bin/pathtool-1 "pathtool 1.0" "echo ran 1.0"
out=$(PATH="$PWD/bin:$PATH" "$TK" run --manifest m9.toml --tool pathtool 2>&1)
expect "a binary named for the wanted major version is the one run" 0 $? "^ran 1.0$" "$out"
# The Rust toolchain's tools have no such name: the first cargo and rustfmt
# on the path run, and the rustc beside each gives the version, whatever a
# later directory holds under a suffixed name.
mkdir first later
for at in first/cargo first/rustfmt later/cargo-1 later/rustfmt-1; do
	stand_in "$at" "" "echo \"$at \$*\" >>sel"
done
stand_in first/rustc "rustc 1.89.0" :
printf '[tool.cargo-fmt]\nversion = "1.89"\n[tool.rustfmt]\nversion = "1.89"\n' >m10.toml
printf 'fn main() {}\n' >sel.rs
git add sel.rs
for sibling in 1.88.0 1.89.0; do
	stand_in later/rustc "rustc $sibling" :
	rm -f sel
	PATH="$PWD/first:$PWD/later:$PATH" "$TK" run --manifest m10.toml >/dev/null 2>&1
	expect "the first cargo and rustfmt on the path run, not a later cargo-1 or rustfmt-1 beside rustc $sibling" 0 $? \
		'^first/cargo fmt --all --check first/rustfmt --check sel.rs $' "$(sort sel | tr '\n' ' ')"
done
git rm -q --cached sel.rs
rm -r first later sel.rs

# --- a hook and a tier ----------------------------------------------------------------
# Each names the tier to run. The hook's tier passes and the other fails, so
# which one ran shows in the exit status.
fresh
cat >m10.toml <<'T'
[tiers]
fast = "passes"
full = "fails"

[hooks]
pre-push = "fast"

[tool.quick]
run   = "true"
tiers = ["fast"]

[tool.slow]
run   = "false"
tiers = ["full"]
T
out=$("$TK" run --manifest m10.toml --hook pre-push 2>&1)
expect "--hook alone runs the tier the manifest gives the hook" 0 $? "^quick .*pass" "$out"
out=$("$TK" run --manifest m10.toml --hook pre-push --tier full 2>&1)
expect "--hook with --tier is refused, naming both" 2 $? "^toolkeeper: --hook and --tier each name the tier" "$out"
out=$("$TK" run --manifest nosuch.toml --tier full --hook pre-push 2>&1)
expect "in the other order too, and before the manifest is read" 2 $? "^toolkeeper: --hook and --tier each name the tier" "$out"
out=$("$TK" run --manifest m10.toml --hook pre-push --tool quick 2>&1)
expect "--hook narrowed by --tool still runs" 0 $? "^quick .*pass" "$out"
# A tool in no tier: a run that names no tier includes it, a tier does not.
printf '[tiers]\ng = "x"\n[tool.tiered]\nrun = "true"\ntiers = ["g"]\n[tool.untiered]\nrun = "true"\n' >m13.toml
out=$("$TK" run --manifest m13.toml 2>&1)
expect "a run that names no tier includes a tool in no tier" 0 $? "^untiered .*pass" "$out"
out=$("$TK" run --manifest m13.toml --tier g 2>&1)
expect "a named tier leaves it out" 0 $? '^1 0$' "$(printf '%s' "$out" | grep -c '^tiered ') $(printf '%s' "$out" | grep -c '^untiered ')"

# --- options and the commands they belong to --------------------------------------
fresh
mkdir build
printf '[]\n' >build/compile_commands.json
printf '[tiers]\ng = "x"\n[tool.db]\nrun = ["test", "-f", "{build_dir}/compile_commands.json"]\nneeds = "compile-db"\ntiers = ["g"]\n[tool.local]\nrun = "true"\ntiers = ["g"]\n' >m4.toml
out=$("$TK" run --manifest m4.toml --tool local --check 2>&1)
expect "an option for another command is refused" 2 $? "^toolkeeper: --check does not apply to .run., but to .[a-z]" "$out"
out=$("$TK" run --manifest m4.toml --tool local --prefix x- 2>&1)
expect "so is one that takes a value" 2 $? "^toolkeeper: --prefix does not apply to .run., but to .[a-z]" "$out"
out=$("$TK" doctor --manifest m4.toml --jobs 3 2>&1)
expect "and --jobs outside run" 2 $? "^toolkeeper: --jobs does not apply to .doctor., but to .[a-z]" "$out"
out=$("$TK" files --manifest m4.toml --hook pre-commit 2>&1)
expect "and --hook outside run" 2 $? "^toolkeeper: --hook does not apply to .files., but to .[a-z]" "$out"
for o in --fix --verbose --staged "--summary s.md" --image --lock; do
	# shellcheck disable=SC2086
	out=$("$TK" list --manifest m4.toml $o 2>&1)
	expect "list refuses ${o%% *}" 2 $? "^toolkeeper: ${o%% *} does not apply to .list., but to .[a-z]" "$out"
done
out=$("$TK" cmake --manifest m4.toml --prefix x- 2>&1)
# shellcheck disable=SC2016
expect "cmake takes --prefix, and its targets select by tool and by tier" 0 $? \
	'ITEMS db local) .*--tool ${_t} .*ITEMS g) .*--tier ${_t} .*add_custom_target(x-all ' "$(printf '%s' "$out" | tr '\n' ' ')"
out=$("$TK" cmake --manifest m4.toml --no-targets 2>&1)
expect "cmake --no-targets writes no target, and says where toolkeeper is as before" 0 $? '^0 0 1$' \
	"$(printf '%s' "$out" | grep -c add_custom_target) $(printf '%s' "$out" | grep -c foreach) $(printf '%s' "$out" | grep -c '^set_property(GLOBAL PROPERTY TOOLKEEPER_COMMAND ')"
out=$("$TK" cmake --manifest m4.toml --no-targets --prefix x- 2>&1)
expect "and is refused beside --prefix, which names targets" 2 $? "^toolkeeper: --prefix names targets and --no-targets writes none; give one$" "$out"
# The catalogue's own commands need no project: a directory without a manifest.
mkdir bare
out=$(cd bare && "$TK" list --catalogue 2>&1)
expect "list --catalogue prints the commands of each catalogue tool without a manifest" 0 $? \
	'^black:toolkeeper run --tool black;black:toolkeeper run --tool black --fix;ccache:toolkeeper ccache --stats | --zero | --clear;ccache:toolkeeper command ccache;upx:toolkeeper upx --input <file> .*;upx:toolkeeper command upx;compiler:toolkeeper flags sanitizers .*;compiler:toolkeeper flags coverage .*;$' \
	"$(printf '%s\n' "$out" | grep -e '^black	' -e '^ccache	' -e '^upx	' -e '^compiler	' | tr '\t\n' ':;')"
for o in "--manifest m4.toml" "--tool db" "--tier g"; do
	# shellcheck disable=SC2086
	out=$("$TK" list --catalogue $o 2>&1)
	expect "list --catalogue refuses ${o%% *} beside it" 2 $? "^toolkeeper: --catalogue reads no manifest; give it alone$" "$out"
done
# A selection narrows the four commands that act on tools; the generators and
# the hook commands work from the whole manifest and refuse one.
out=$("$TK" list --manifest m4.toml --tool local 2>&1)
expect "list --tool shows the selected tool" 0 $? "^local " "$out"
expect "and not the other" 0 0 '^0$' "$(printf '%s' "$out" | grep -c '^db ')"
for c in cmake make image install-hooks remove-hooks; do
	out=$("$TK" $c --manifest m4.toml --tool local 2>&1)
	expect "$c refuses --tool" 2 $? "^toolkeeper: --tool does not apply to .$c., but to .[a-z]" "$out"
done
out=$("$TK" cmake --manifest m4.toml --tier g 2>&1)
expect "cmake refuses --tier" 2 $? "^toolkeeper: --tier does not apply to .cmake., but to .[a-z]" "$out"
for c in cmake list; do
	out=$("$TK" $c --manifest m4.toml --build-dir build 2>&1)
	expect "$c refuses --build-dir" 2 $? "^toolkeeper: --build-dir does not apply to .$c., but to .[a-z]" "$out"
done
out=$("$TK" doctor --manifest m4.toml --tool db 2>&1)
expect "doctor without --build-dir does not look for the compile database" 0 $? "^db .* ok " "$out"
out=$("$TK" doctor --manifest m4.toml --tool db --build-dir build 2>&1)
expect "doctor --build-dir finds the compile database a tool needs" 0 $? "^db .* ok " "$out"
out=$("$TK" doctor --manifest m4.toml --tool db --build-dir nosuch 2>&1)
expect "and says when it is not there, as a run would" 2 $? "^db .* NO COMPILE DB " "$out"
out=$("$TK" run --manifest m4.toml --tool db --build-dir nosuch 2>&1)
expect "the run with that directory is unusable too" 2 $? "UNUSABLE: needs compile_commands.json" "$out"
printf '[tool.place]\nrun = ["test", "-d", "{build_dir}/"]\n' >place.toml
out=$("$TK" run --manifest place.toml 2>&1)
expect "a command that names {build_dir} is unusable without --build-dir" 2 $? "UNUSABLE: its command names {build_dir}: pass --build-dir" "$out"
out=$("$TK" run --manifest place.toml --build-dir build 2>&1)
expect "and runs with one" 0 $? "pass" "$out"
printf '[tool.mend]\nrun = ["test", "-d", "."]\nfix = ["-d", "{build_dir}/"]\n' >mend.toml
out=$("$TK" run --manifest mend.toml --fix 2>&1)
expect "so is a fix that names it" 2 $? "UNUSABLE: its command names {build_dir}: pass --build-dir" "$out"
out=$("$TK" run --manifest mend.toml 2>&1)
expect "and the check of that tool, which does not, runs" 0 $? "pass" "$out"
out=$("$TK" run --manifest m4.toml --tool local --nosuch 2>&1)
expect "an unknown option is named as unknown" 2 $? "unknown option .--nosuch." "$out"
out=$("$TK" upx app 2>&1)
expect "a word that no option takes is not called one" 2 $? "^toolkeeper: .upx. does not take the word .app.; " "$out"
# A second value would replace the first: of two tiers the failing one would
# not run, and the passing one would be the whole result.
out=$("$TK" run --manifest m10.toml --tier full --tier fast 2>&1)
expect "an option given twice is refused" 2 $? "^toolkeeper: --tier is given twice; only --tool, --path, --input, --per, --floor, --group may be$" "$out"
for o in --manifest --root --build-dir --hook --jobs --report --summary; do
	out=$("$TK" run "$o" 1 --tool local "$o" 1 2>&1)
	expect "$o twice is refused, before its value is used" 2 $? "^toolkeeper: $o is given twice" "$out"
done
out=$("$TK" make --manifest m4.toml --prefix a- --prefix b- 2>&1)
expect "--prefix twice is refused" 2 $? "^toolkeeper: --prefix is given twice" "$out"
out=$("$TK" run --manifest m4.toml --fix --tool local --fix 2>&1)
expect "an option that takes no value too" 2 $? "^toolkeeper: --fix is given twice" "$out"
out=$("$TK" list --manifest m4.toml --tool local --tool db 2>&1)
expect "--tool twice selects both" 0 $? "^db .*local " "$(printf '%s' "$out" | tr '\n' ' ')"

# --- processes at once, and a serial tool ---------------------------------------
fresh
cat >slot.sh <<'S'
#!/bin/sh
if mkdir "$LOCKDIR" 2>/dev/null; then
	sleep 0.2
	rmdir "$LOCKDIR"
else
	echo overlap >>"$OVERLAP"
fi
echo "${1:-check}" >>"$CALLS"
[ "$1" = --version ] && echo "slot 1.0.0"
exit 0
S
chmod +x slot.sh
{
	printf '[tiers]\ng = "x"\n'
	for i in 1 2 3; do
		printf '[tool.s%s]\nrun = ["./slot.sh", "{files}"]\nfix = ["{files}"]\nfiles = ["*.txt"]\nversion = "1.0"\ntiers = ["g"]\n' $i
	done
} >m5.toml
# Each run must pass and make its six calls, a version query and a check per
# tool, or the absence of an overlap would say nothing.
for jobs in 1 4; do
	rm -f "$W/overlap" "$W/calls"
	LOCKDIR="$W/lock" OVERLAP="$W/overlap" CALLS="$W/calls" "$TK" run --manifest m5.toml --tier g --jobs $jobs >/dev/null 2>&1
	expect "--jobs $jobs: the run passes, and each tool was asked its version and run once" 0 $? '^0$' "$(
		code cmp <(LC_ALL=C sort "$W/calls") <(printf '%s\n' --version --version --version a.txt a.txt a.txt)
	)"
	if [ $jobs = 1 ]; then
		expect "--jobs 1: one process at a time, version queries included" 1 "$(code test -e "$W/overlap")"
	else
		expect "--jobs 4: the same tools overlap, so the probe sees it" 0 "$(code test -e "$W/overlap")"
	fi
done
rm -f "$W/overlap" "$W/calls"
LOCKDIR="$W/lock" OVERLAP="$W/overlap" CALLS="$W/calls" "$TK" run --manifest m5.toml --tier g --jobs 4 --fix >/dev/null 2>&1
expect "--fix with --jobs 4: the fixers run one at a time" 0 $? '^3 0$' "$(grep -c a.txt "$W/calls") $(wc -l 2>/dev/null <"$W/overlap" || echo 0)"
rm -f "$W/overlap" "$W/calls"
out=$(timeout 20 "$TK" run --manifest m5.toml --tool s1 --jobs 0 2>&1)
expect "--jobs 0 runs with one process" 0 $? "^s1 .*pass" "$out"
fresh
cat >argc.sh <<'S'
#!/bin/sh
echo "$#" >>"$CALLS"
S
chmod +x argc.sh
printf '[tiers]\ng = "x"\n[tool.mypy]\nbin = "./argc.sh"\ntiers = ["g"]\n[tool.split]\nrun = ["./argc.sh", "{files}"]\nfiles = ["*.py"]\ntiers = ["g"]\n' >m6.toml
mkdir d
for i in $(seq 1400); do : >"d/$i.py"; done
git add -A
CALLS="$W/calls" "$TK" run --manifest m6.toml --tool mypy --jobs 4 >/dev/null 2>&1
expect "a serial tool is given its 1400 files in one invocation, and the run passes" 0 $? '^0$' "$(code cmp "$W/calls" <(echo 1400))"
rm -f "$W/calls"
CALLS="$W/calls" "$TK" run --manifest m6.toml --tool split --jobs 1 >/dev/null 2>&1
expect "any other is given at most 1000 in one" 0 $? '^0$' "$(code cmp <(sort -n "$W/calls") <(printf '400\n1000\n'))"
rm -f "$W/calls"
git rm -q -r --cached d
rm -r d
for i in $(seq 9); do : >"$i.py"; done
git add -A
CALLS="$W/calls" "$TK" run --manifest m6.toml --tool split --jobs 4 >/dev/null 2>&1
expect "nine files and four jobs are batches of four, four and one: a batch per job, of at least four files" 0 $? '^0$' "$(code cmp <(sort "$W/calls") <(printf '1\n4\n4\n'))"
rm -f "$W/calls"
fresh
cat >argc.sh <<'S'
#!/bin/sh
echo "$#" >>"$CALLS"
S
chmod +x argc.sh
printf '[tool.split]\nrun = ["./argc.sh", "{files}"]\nfiles = ["*.py"]\n' >m6.toml
deep=$(python3 -c "print(('d' * 250 + '/') * 12)")
mkdir -p "$deep"
for i in $(seq 800); do : >"$deep$i.py"; done
git add -A
CALLS="$W/calls" "$TK" run --manifest m6.toml --tool split --jobs 1 >/dev/null 2>&1
expect "800 paths of 2.4 MB, past one command line: batches of 128 KiB, 43 files at most" 0 $? '^800 43$' "$(awk '{n += $1; if ($1 > m) m = $1} END {print n, m}' "$W/calls")"
rm -f "$W/calls"
# A tool that leaves a process holding its output open: the run takes what the
# tool wrote and goes on once the tool has ended, half a minute before that
# process does. Each such process is ended afterwards, by its id.
fresh
cat >left.sh <<'S'
#!/bin/sh
sleep 30 &
echo $! >>"$LEFT"
[ "$1" = --version ] && echo "left 1.0.0" && exit
echo said
echo erred >&2
exit 1
S
chmod +x left.sh
printf '[tool.files]\nrun = ["./left.sh", "{files}"]\nfiles = ["*.txt"]\n[tool.whole]\nrun = ["./left.sh"]\n' >m7.toml
printf '[tool.asked]\nrun = ["./left.sh"]\nversion = "1.0"\n' >m8.toml
out=$(LEFT="$W/left" timeout 10 "$TK" run --manifest m7.toml --tool files 2>&1)
expect "a tool with file globs that leaves a process holding its output does not hold the run" 1 $? "^said erred  *files .*FINDINGS" "$(printf '%s' "$out" | tr '\n' ' ')"
LEFT="$W/left" timeout 10 "$TK" run --manifest m7.toml --tool whole --report out/r7.json >/dev/null 2>&1
expect "nor does a whole-project tool whose output a report keeps" 1 $? '^said erred$' "$(python3 -c 'import json; print(" ".join(json.load(open("out/r7.json"))["tools"][0]["output"].split()))' 2>&1)"
out=$(LEFT="$W/left" timeout 10 "$TK" doctor --manifest m8.toml 2>&1)
expect "nor a version query" 0 $? "^asked .*found 1.0.0 .*ok" "$out"
while read -r pid; do kill "$pid" 2>/dev/null; done <"$W/left"
rm -f "$W/left"

# --- what git's index says -------------------------------------------------------
fresh
printf '[tiers]\ng = "x"\n[tool.check-added-large-files]\ntiers = ["g"]\n' >m7.toml
head -c 600000 /dev/zero | tr '\0' 'x' >big.txt
head -c 400000 /dev/zero | tr '\0' 'x' >fits.txt
git add big.txt fits.txt
out=$("$TK" run --manifest m7.toml --tier g --staged 2>&1)
expect "an added file over 500 KB is a finding, one under is not" 1 $? "^big.txt: 586 KB" "$out"
expect "only the large one is named" 0 0 '^0$' "$(printf '%s' "$out" | grep -c fits.txt)"
git commit -q -m big --no-verify
cp big.txt ./-dash.txt
git add -- -dash.txt
out=$("$TK" run --manifest m7.toml --tier g --staged 2>&1)
expect "so is one whose name begins with a dash" 1 $? "^./-dash.txt: 586 KB" "$out"
git commit -q -m dash --no-verify
printf 'more\n' >>big.txt
git add big.txt
out=$("$TK" run --manifest m7.toml --tier g --staged 2>&1)
expect "a large file already committed and modified is not an added one" 0 $?
# A clean filter stores less than the file holds, as Git LFS does with its
# pointer; the stand-in here stores one word for any content.
git config filter.pointer.clean "sh -c 'cat >/dev/null; echo pointer'"
printf '*.held filter=pointer\n' >.gitattributes
cp big.txt large.held
git add .gitattributes large.held
out=$("$TK" run --manifest m7.toml --tier g --staged 2>&1)
expect "an added large file whose filter stores a pointer is judged as stored" 0 $? "^check-added-large-files .* 3 files .*pass" "$out"
# The index is asked by the path from the project root, which is not the
# repository's top here, and by a name git could read as more than a path.
mkdir below
cp m7.toml below/toolkeeper.toml
cp big.txt 'below/:(top) "odd" name'
git add below
out=$(cd below && "$TK" run --tier g --staged 2>&1)
expect "one stored whole is a finding, in a project below the repository's top" 1 $? '^:(top) "odd" name: 586 KB' "$out"
git rm -q -r --cached below
printf 'x\n' >gone.txt
git add gone.txt
rm gone.txt
out=$("$TK" builtin check-added-large-files gone.txt 2>&1)
expect "an added file that cannot be sized stops the check" 2 $? "^toolkeeper: gone.txt: No such file" "$out"
# The options of the pre-commit hooks the checks are named for.
fresh
head -c 600000 /dev/zero | tr '\0' 'x' >big.txt
git add big.txt
git commit -q -m big
cp big.txt untracked.txt
large() { printf '[tool.check-added-large-files]\nargs = [%s]\n' "$1" >large.toml; }
large '"--enforce-all"'
out=$("$TK" run --manifest large.toml 2>&1)
expect "with --enforce-all a large file the index holds is a finding, added or not" 1 $? '^big.txt: 586 KB, over the 500 KB limit for a file$' "$out"
expect "and one git does not track is not" 0 0 '^0$' "$(printf '%s' "$out" | grep -c untracked.txt)"
large '"--enforce-all", "--maxkb=600"'
out=$("$TK" run --manifest large.toml 2>&1)
expect "with --maxkb the limit is the one given" 0 $? '^check-added-large-files .*pass$' "$out"
large '"--maxkb=many"'
out=$("$TK" run --manifest large.toml 2>&1)
expect "a limit that is no number makes the check unusable" 2 $? 'UNUSABLE: --maxkb takes a number, and not .many.$' "$out"
large '"--fix=lf"'
out=$("$TK" run --manifest large.toml 2>&1)
expect "so does an option the check does not have" 2 $? 'UNUSABLE: .check-added-large-files. has no option .--fix=lf.$' "$out"
fresh
printf '[tool.check-merge-conflict]\nargs = ["--assume-in-merge"]\n[tool.mixed-line-ending]\nargs = ["--fix=lf"]\n[tool.end-of-file-fixer]\n' >ends.toml
printf '<<<<<<< HEAD\n' >left.txt
printf 'a\r\nb\r\n' >crlf.txt
printf 'a\n\n\n' >lines.txt
printf 'a' >none.txt
: >empty.txt
git add left.txt
out=$("$TK" run --manifest ends.toml 2>&1)
expect "with --assume-in-merge a marker is a finding with no merge under way" 1 $? '^left.txt:1: merge conflict marker$' "$out"
expect "with --fix=lf a file whose endings are all the other one is a finding" 0 0 '^crlf.txt: a line ending that is not ' "$out"
expect "a file with no line ending at its end, or several, is a finding, and no other is" 0 0 \
	'^lines.txt: does not end with one line ending none.txt: does not end with one line ending $' "$(printf '%s\n' "$out" | grep 'does not end' | tr '\n' ' ')"
"$TK" run --manifest ends.toml --tool mixed-line-ending --tool end-of-file-fixer --fix >/dev/null 2>&1
expect "and --fix gives each file the endings the checks ask for" 0 $? '^a\\nb\\n|a\\n|a\\n|0$' \
	"$(for f in crlf.txt lines.txt none.txt; do python3 -c 'import sys; print(ascii(open(sys.argv[1], newline="").read())[1:-1], end="|")' $f; done)$(wc -c <empty.txt)"
# --- cmake-format's configuration -------------------------------------------------
# cmake-format is told what the functions of the CMake module take, ahead of
# the configuration it would have found itself: the stand-in prints what the
# files it is given hold, then the files it is to read.
fresh
mkdir -p pbin sub/deep other
# shellcheck disable=SC2016 # the stand-in's own shell expands it
stand_in pbin/cmake-format 0.6.13 'for a; do case $a in --config-files=*) cat "${a#*=}"; echo ;; -*) echo "option $a" ;; *) echo "file $a" ;; esac; done'
printf 'root settings' >.cmake-format.yaml
printf 'sub settings' >sub/.cmake-format.json
touch CMakeLists.txt other/a.cmake sub/deep/b.cmake
printf '[tool.cmake-format]\n' >cf.toml
layout() { PATH="$PWD/pbin:$PATH" "$TK" run --manifest cf.toml --verbose "$@" 2>/dev/null | sed 's/^{.*"toolkeeper_upx":{"flags":\["ALLOW_UNPACKED","REQUIRED"\],"kwargs":{"ARGS":"+","CONFIGURATIONS":"+","OUTPUT":1},"pargs":1}.*}$/DECLARED/' | tr '\n' ' '; }
out=$(layout)
expect "cmake-format is given the module's functions, then the project's configuration, then the files" 0 0 \
	'DECLARED root settings option --check file CMakeLists.txt file other/a.cmake ' "$out"
expect "a file below another configuration is read with that one" 0 0 'DECLARED sub settings option --check file sub/deep/b.cmake ' "$out"
out=$(layout --fix)
expect "and a fix is given them too" 0 0 'DECLARED root settings option -i file CMakeLists.txt ' "$out"
printf 'config = "named.yaml"\n' >>cf.toml
printf 'named settings' >named.yaml
out=$(layout)
expect "a configuration the manifest names is the only one beside the module's functions" 0 0 \
	'^DECLARED option -c file named.yaml option --check file CMakeLists.txt file other/a.cmake file sub/deep/b.cmake $' "$out"
# --- submodules, and conflict markers in a merge -----------------------------------
fresh
printf '[tool.forbid-submodules]\n[tool.forbid-new-submodules]\n[tool.check-merge-conflict]\n' >m12.toml
git update-index --add --cacheinfo "160000,$(git rev-parse HEAD),sub"
out=$("$TK" run --manifest m12.toml --tool forbid-submodules 2>&1)
expect "a submodule in the index is a finding" 1 $? "^sub: submodules are not allowed$" "$out"
out=$("$TK" run --manifest m12.toml --tool forbid-new-submodules 2>&1)
expect "and so is one the index adds" 1 $? "^sub: new submodules are not allowed$" "$out"
git update-index --force-remove sub
# A line of equals signs is a heading's underline, and a conflict marker only
# while a merge is under way.
printf 'Title\n=======\n' >a.txt
git commit -q -am heading
out=$("$TK" run --manifest m12.toml --tool check-merge-conflict 2>&1)
expect "outside a merge a line of equals signs is no conflict marker" 0 $? "^check-merge-conflict .*pass" "$out"
git checkout -q -b other
printf 'theirs\n' >a.txt
git commit -q -am theirs
git checkout -q main
printf 'ours\n' >a.txt
git commit -q -am ours
git merge -q other >/dev/null 2>&1
out=$("$TK" run --manifest m12.toml --tool check-merge-conflict 2>&1)
expect "in a merge that left a conflict its markers are findings" 1 $? "^a.txt:1: merge conflict marker$" "$out"
git merge --abort
git cherry-pick other >/dev/null 2>&1
out=$("$TK" run --manifest m12.toml --tool check-merge-conflict 2>&1)
expect "and so are those of a cherry-pick that left one" 1 $? "^a.txt:1: merge conflict marker$" "$out"
git cherry-pick --abort
git revert --no-edit HEAD~1 >/dev/null 2>&1
out=$("$TK" run --manifest m12.toml --tool check-merge-conflict 2>&1)
expect "and of a revert" 1 $? "^a.txt:1: merge conflict marker$" "$out"

# --- the repository and revision the image builds toolkeeper from -----------------
# The generated command is run by a shell, with a stand-in for cargo that
# records the arguments it is given.
mkdir "$W/stub"
stand_in "$W/stub/cargo" "" "$record_args; exit 1"
given() { # <argument>...: whether the Dockerfile's source stage gives cargo exactly these
	rm -f "$W/args"
	sed -n '/^RUN cargo install/,/^FROM/p' toolkeeper.Dockerfile | sed -e 's/^RUN //' -e '/^FROM/d' >"$W/stage.sh"
	ARGS="$W/args" PATH="$W/stub:$PATH" sh "$W/stage.sh"
	code cmp "$W/args" <(printf '%s\n' "$@")
}
fresh
"$TK" image >/dev/null
version=$("$TK" --version)
expect "the image builds toolkeeper from its repository at this version's tag" 0 "$(
	given install --locked --root /usr/local --git https://github.com/apexedgesystems/toolkeeper --tag "v${version#toolkeeper }" toolkeeper
)"
# What a mirror's address may hold; the shell must pass each on as written.
# shellcheck disable=SC2016
git_at='https://mirror.example/a(b)/tool;keeper&x|y<z>*?#~!{}[]$HOME`id`"q"'
rev_at='0123abc(d);e'
printf "\n[image]\ntoolkeeper_git = '%s'\ntoolkeeper_rev = '%s'\n" "$git_at" "$rev_at" >>toolkeeper.toml
"$TK" image >/dev/null
expect "a mirror's address and a revision with punctuation reach cargo as written" 0 "$(
	given install --locked --root /usr/local --git "$git_at" --rev "$rev_at" toolkeeper
)"
for bad in "rev = a b" "rev = a'b" 'rev = a\\b' "git = a'b"; do
	fresh
	printf '\n[image]\ntoolkeeper_%s = "%s"\n' "${bad%% = *}" "${bad#* = }" >>toolkeeper.toml
	out=$("$TK" image 2>&1)
	expect "toolkeeper_$bad, which the command could not hold as one word, is refused" 2 $? "toolkeeper_${bad%% = *} takes no spaces, single quotes or backslashes" "$out"
done
for bad in "rev = -x" "git = --list"; do
	fresh
	printf '\n[image]\ntoolkeeper_%s = "%s"\n' "${bad%% = *}" "${bad#* = }" >>toolkeeper.toml
	out=$("$TK" image 2>&1)
	expect "toolkeeper_$bad, which cargo would read as an option, is refused" 2 $? "toolkeeper_${bad%% = *} takes no .* and does not begin with -$" "$out"
done
rm -r "$W/stub" "$W/stage.sh" "$W/args"
# What the image installs: a pip tool with the packages beside it, and one
# Rust toolchain for the tools that come with it.
fresh
printf '[tool.flake8]\nversion = "7.1.1"\nwith = ["flake8-bugbear", "setuptools<81"]\n[tool.rustfmt]\nversion = "1.89"\n[tool.cargo-fmt]\nversion = "1.89"\n' >toolkeeper.toml
"$TK" image >/dev/null
expect "the image installs a pip tool at its version with the packages beside it, and the Rust toolchain" 0 $? \
	"FROM rust:1.89-slim AS rust .*pip install --no-cache-dir .* flake8-bugbear .* flake8==7.1.1 " "$(tr '\n' ' ' <toolkeeper.Dockerfile)"
expect "and a package that carries a specifier is one quoted word of that command" 0 "$(code grep -e "^ *'setuptools<81'\$" toolkeeper.Dockerfile)"
# The toolchain is moved out of rustup's directory and put ahead of the
# base image's entries on the path, so its tools are found before any the
# base image holds and a toolchain file in the project has nothing to steer.
moved=$(grep -c -e '&& mv .* /opt/rust$' -e '^COPY --from=rust /opt/rust /opt/toolkeeper/rust$' -e '^ENV PATH="/opt/toolkeeper/bin:/opt/toolkeeper/rust/bin:' toolkeeper.Dockerfile)
expect "and the image takes the toolchain alone, with no rustup beside it" 0 $? \
	"^3 0$" "$moved $(grep -c -e 'COPY.*rustup' -e 'COPY.*cargo/bin' -e RUSTUP toolkeeper.Dockerfile)"
sed -i 's/^version = "1.89"$/version = "1.88"/; t done; b; :done; n; b done' toolkeeper.toml
out=$("$TK" image 2>&1)
expect "two Rust tools that name different toolchains are refused" 2 $? "the Rust toolchain tools name different versions" "$out"
# A widened version and an extra in brackets are patterns to a shell. Each
# install command is run by one, with stand-ins that record their arguments,
# in a directory that holds a file each pattern would match.
printf '[tool.black]\nversion = "24"\nwith = ["black[d]"]\n[tool.ccache]\nversion = "4.9"\n' >toolkeeper.toml
"$TK" image >/dev/null
mkdir -p "$W/stub/python/bin" "$W/stub/here"
stand_in "$W/stub/python3" "" true
stand_in "$W/stub/python/bin/pip" "" "$record_args"
stand_in "$W/stub/apt-get" "" "printf '%s\n' \"\$@\" >>\"\$ARGS\""
touch "$W/stub/here/black==24.x" "$W/stub/here/blackd" "$W/stub/here/ccache=4.9z"
sed -n '/^RUN python3 -m venv /,/[^\\]$/p' toolkeeper.Dockerfile | sed -e 's/^RUN //' -e "s|/opt/toolkeeper|$W/stub|g" >"$W/stub/pip.sh"
(cd "$W/stub/here" && ARGS="$W/args" PATH="$W/stub:$PATH" sh "$W/stub/pip.sh")
expect "a widened version and an extra in brackets reach pip as written, beside files the shell would match them to" 0 "$(
	code cmp "$W/args" <(printf '%s\n' install --no-cache-dir 'black==24.*' 'black[d]')
)"
rm "$W/args"
share_script toolkeeper.Dockerfile | sed -e "s|/var/lib/apt/lists|$W/stub/lists|" -e "s|/opt/toolkeeper|$W/stub|" >"$W/stub/apt.sh"
(cd "$W/stub/here" && ARGS="$W/args" PATH="$W/stub:$PATH" sh "$W/stub/apt.sh")
expect "and a package version that ends in a star reaches apt as written" 0 "$(
	code cmp "$W/args" <(printf '%s\n' update install -y --no-install-recommends 'ccache=4.9*')
)"
rm -r "$W/stub" "$W/args"
# A node tool brings the library the copied node binary loads, and
# [image] packages names what the project's own commands call.
fresh
printf '[image]\npackages = ["make", "libxml2-utils"]\n[tool.prettier]\nversion = "3.1.0"\n' >toolkeeper.toml
"$TK" image >/dev/null
expect "the image installs the packages the manifest names, and node's library beside a node tool" 0 $? \
	' packages="ca-certificates git libatomic1 libxml2-utils make" ' "$(tr -s '\n\\ ' ' ' <toolkeeper.Dockerfile)"
printf '[tool.shfmt]\nversion = "3.12.0"\n' >toolkeeper.toml
"$TK" image >/dev/null
expect "an image with no node tool installs no library for node" 1 "$(code grep -e libatomic1 -e ' make ' toolkeeper.Dockerfile)"
for bad in 'make;id' 'Make' '-y' 'a b' ''; do
	fresh
	printf '\n[image]\npackages = ["%s"]\n' "$bad" >>toolkeeper.toml
	out=$("$TK" image 2>&1)
	expect "the package name \`$bad\`, which is not one, is refused" 2 $? "packages: .$bad. is not a distribution package name" "$out"
done
# One directory holds all the image installs that is not a distribution
# package, and the script that installs those, so another image takes the
# tools by copying it: a tool of every kind, and where each lands.
fresh
printf '[tool.%s]\nversion = "%s"\n' clang-format 21 black 24.8.0 prettier 3.1.0 rustfmt 1.89 shfmt 3.12.0 >toolkeeper.toml
printf '[tool.cppcheck]\n' >>toolkeeper.toml
"$TK" image >/dev/null
placed=$(grep -c -e '^RUN python3 -m venv /opt/toolkeeper/python ' -e '^RUN npm install --global --prefix /opt/toolkeeper/node ' toolkeeper.Dockerfile)
expect "the image keeps every tool that is not a distribution package under one directory" 0 $? \
	"^2 0$" "$placed $(grep '^COPY --from' toolkeeper.Dockerfile | grep -c -v ' /opt/toolkeeper[a-z/]*$')"
# The toolchain ahead of the base image's entries, and the Python
# environment and node, which hold a python3, a pip and a node, behind them.
expect "and names its directories in one path line" 0 $? \
	"^ENV PATH=\"/opt/toolkeeper/bin:/opt/toolkeeper/rust/bin:\${PATH}:/opt/toolkeeper/python/bin:/opt/toolkeeper/node/bin\"\$" "$(grep PATH= toolkeeper.Dockerfile)"
whole_script toolkeeper.Dockerfile >"$W/apt.sh"
# shellcheck disable=SC2016
expect "and it keeps the script that installs its distribution packages, a tool's repository included" 0 "$(code sh -n "$W/apt.sh")" \
	'^#!/bin/sh # Written by toolkeeper.* set -eu .* packages="ca-certificates git libatomic1 python3-venv" set -- clang-format cppcheck fi .* clang-format) packages="$packages clang-format-21" repos=.* cppcheck) packages="$packages cppcheck" ;; .* llvm-toolchain-..VERSION_CODENAME.-21 main" .* --no-install-recommends $packages set +f rm ' "$(tr -s '\n\\ ' ' ' <"$W/apt.sh")"
expect "which the image itself is built by running" 0 "$(code grep -e '^RUN sh /opt/toolkeeper/apt.sh ' toolkeeper.Dockerfile)"
# A new version of one tool runs no installer but its own again: the
# image's own stage runs apt's alone. A layer is made anew when one ahead of it
# changes, so the single executables come after the large directories.
expect "and it runs the distribution's installer alone, and copies the large directories ahead of the single executables" 0 0 \
	'^RUN sh COPY --from=rust COPY --from=node COPY --from=python COPY --from=mvdan COPY --from=build COPY --from=build ENV USER $' \
	"$(sed -n '/^# The tools image: /,$p' toolkeeper.Dockerfile | grep -o -e '^RUN [a-z3]*' -e '^COPY --from=[a-z]*' -e '^ENV' -e '^USER' | tr '\n' ' ')"
expect "and its last instruction names an ordinary user, by number" 0 0 '^USER 1000:1000$' "$(grep -v '^#' toolkeeper.Dockerfile | tail -n 1)"
# A repository the image names already is left as it is: apt refuses one
# named twice under two keys. The script runs here on a directory in place
# of /etc/apt, with stand-ins for apt-get and curl.
mkdir -p "$W/apt/sources.list.d" "$W/apt/keyrings" "$W/aptbin"
printf '#!/bin/sh\n' >"$W/aptbin/apt-get"
cat >"$W/aptbin/curl" <<EOF
#!/bin/sh
: >"\$5"
EOF
chmod +x "$W/aptbin/apt-get" "$W/aptbin/curl"
printf 'VERSION_CODENAME=noble\n' >"$W/os-release"
sed -e "s|/etc/apt|$W/apt|g" -e "s|/etc/os-release|$W/os-release|" -e "s|/var/lib/apt/lists|$W/lists|" -e "s|/opt/toolkeeper/bin|$W/links|" "$W/apt.sh" >"$W/apt-here.sh"
PATH="$W/aptbin:$PATH" sh "$W/apt-here.sh"
expect "the script adds a tool's repository to an image that does not name it" 0 $? \
	'^deb .signed-by=.*/keyrings/toolkeeper-[0-9a-f]\{16\}.asc. https://apt.llvm.org/noble/ llvm-toolchain-noble-21 main$' "$(cat "$W/apt/sources.list.d"/toolkeeper-*.list)"
rm "$W/apt/sources.list.d"/toolkeeper-*.list
printf 'deb [signed-by=/usr/share/keyrings/llvm.gpg] http://apt.llvm.org/noble/ llvm-toolchain-noble-21 main\n' >"$W/apt/sources.list.d/llvm.list"
PATH="$W/aptbin:$PATH" sh "$W/apt-here.sh"
expect "and leaves one the image names already, under another key and scheme, as it is" 0 $? \
	'^llvm.list$' "$(cd "$W/apt/sources.list.d" && echo *)"
# A package with its release in its name installs clang-format-21 and no
# clang-format, which an editor and a shell ask for.
expect "the script links a tool's own name to the executable its package numbers, and makes no link for a tool whose package does not" 0 0 \
	'^clang-format /usr/bin/clang-format-21$' "$(find "$W/links" -type l -printf '%f %l\n' 2>&1)"
rm -r "$W/apt" "$W/aptbin" "$W/links" "$W/os-release" "$W/apt-here.sh"
rm "$W/apt.sh"
# The scanners of the whole project: two copied from their images, one a
# pip package. A stand-in prints what each is given, and as semgrep answers
# only the version query that looks for no newer version.
fresh
mkdir scan
cat >scan/trivy <<'S'
#!/bin/sh
[ "$*" = "--version --disable-version-check" ] && echo 1.190.0 && exit
echo "${0##*/} $*"
S
chmod +x scan/trivy
cp scan/trivy scan/osv-scanner
cp scan/trivy scan/semgrep
printf '[tool.trivy]\nversion = "0.77.0"\n[tool.osv-scanner]\nversion = "2.8.1"\n[tool.semgrep]\nversion = "1.190.0"\n' >toolkeeper.toml
"$TK" image >/dev/null 2>&1
expect "the image copies trivy and osv-scanner from their images and installs semgrep with pip" 0 $? \
	"semgrep==1.190.0 .*COPY --from=ghcr.io/google/osv-scanner:v2.8.1 --chown=0:0 --chmod=755 /osv-scanner .*COPY --from=ghcr.io/aquasecurity/trivy:0.77.0 --chown=0:0 --chmod=755 /usr/local/bin/trivy " \
	"$(tr -s '\n ' ' ' <toolkeeper.Dockerfile)"
out=$(PATH="$PWD/scan:$PATH" "$TK" doctor --tool semgrep 2>&1)
expect "semgrep is asked its version without its look for a newer one" 0 $? "found 1.190.0 .* ok " "$out"
printf '[tool.trivy]\nconfig = "t.yaml"\nargs = ["-x"]\n[tool.osv-scanner]\nconfig = "o.toml"\nargs = ["-x"]\n[tool.semgrep]\nconfig = "rules"\nargs = ["-x"]\n' >toolkeeper.toml
out=$(PATH="$PWD/scan:$PATH" "$TK" run 2>&1 | tr '\n' ' ')
expect "a scanner runs once: its config leads, a finding fails it, and its args end the command" 0 0 \
	"^osv-scanner --config o.toml --recursive $PWD -x semgrep --config rules --error --disable-version-check -x trivy --config t.yaml fs --exit-code 1 --skip-version-check --disable-telemetry $PWD -x " "$out"
cp scan/trivy scan/gitleaks
printf '[tool.gitleaks]\nconfig = "g.toml"\n' >toolkeeper.toml
out=$(PATH="$PWD/scan:$PATH" "$TK" run 2>&1 | head -n 1)
expect "gitleaks is given the root as ., so its paths and its config's path rules are taken from the root" 0 0 \
	'^gitleaks --config g.toml dir --no-banner --redact \.$' "$out"
fresh
mkdir web
out=$(cd web && "$TK" run --tier commit 2>&1)
expect "started below the manifest, toolkeeper says how to name it" 2 $? "^toolkeeper: toolkeeper.toml: No such file .* name it with --manifest$" "$out"
# --- copy: a tool that reads a directory whole is given the project's files ---
fresh
mkdir -p bin build sub tmp
# shellcheck disable=SC2016 # the stand-in's own shell expands it
stand_in bin/gitleaks 8.30.1 'echo "$*" in $(find . -type f | LC_ALL=C sort | tr "\n" " "); grep -rl SECRET . && exit 1; exit 0'
printf 'build/\nbin/\ntmp/\n' >.gitignore
echo SECRET >build/out.txt
echo new >'sub/a file.txt'
printf '[tool.gitleaks]\nconfig = "g.toml"\n' >toolkeeper.toml
out=$(TMPDIR=$PWD/tmp PATH="$PWD/bin:$PATH" "$TK" run 2>&1)
expect "setup: without copy a scanner of directories reads what git ignores" 1 $? '^./build/out.txt$' "$out"
echo 'copy = true' >>toolkeeper.toml
out=$(TMPDIR=$PWD/tmp PATH="$PWD/bin:$PATH" "$TK" run 2>&1)
expect "with copy it reads the project's files alone, an untracked one too, and the config where it is" 0 $? \
	"^--config $PWD/g.toml dir --no-banner --redact \. in ./.gitignore ./a.txt ./sub/a file.txt ./toolkeeper.toml$" "$out"
expect "the table counts the files copied" 0 0 '^gitleaks *4 files .* pass$' "$out"
echo SECRET >>a.txt
git add a.txt
out=$(TMPDIR=$PWD/tmp PATH="$PWD/bin:$PATH" "$TK" run --staged 2>&1)
expect "with --staged it reads the staged files alone, and a finding names the project's path" 1 $? '^./a.txt$' "$out"
expect "and only those" 0 0 ' in ./a.txt$' "$out"
echo 'exclude = ["a.txt"]' >>toolkeeper.toml
out=$(TMPDIR=$PWD/tmp PATH="$PWD/bin:$PATH" "$TK" run 2>&1)
expect "a file the tool excludes is not copied" 0 $? ' in ./.gitignore ./sub/a file.txt ./toolkeeper.toml$' "$out"
expect "no copy is left behind, after findings either" 0 0 '^0$' "$(find tmp -mindepth 1 | wc -l)"
# shellcheck disable=SC2016 # the manifest's shell expands it
printf '[tool.x]\nrun = ["sh", "-c", "cat $1/a.txt", "-", "{root}"]\ncopy = true\n' >toolkeeper.toml
out=$(TMPDIR=$PWD/tmp "$TK" run --tool x 2>&1)
expect "{root} is the copy" 0 $? '^SECRET$' "$out"
bad_manifest "copy on a tool that is given its files is refused" "copy. is for a tool that runs once" $'[tool.black]\ncopy = true'
bad_manifest "copy on a tool that fixes is refused" "without a fix mode" $'[tool.cargo-fmt]\ncopy = true'
# A copied tool lands under the name of its executable, which the manifest
# may give: a file name, and nothing that leaves the tools directory or
# that a Dockerfile reads as more. Each is a TOML string's text.
printf '[tool.shfmt]\nversion = "3.12.0"\nbin = "shfmt-3"\n' >toolkeeper.toml
"$TK" image >/dev/null 2>&1
expect "a copied tool is installed under the executable name the manifest gives" 0 $? '^COPY --from=mvdan/shfmt:v3.12.0 --chown=0:0 --chmod=755 /bin/shfmt /opt/toolkeeper/bin/shfmt-3$' "$(cat toolkeeper.Dockerfile)"
# Without a tag hadolint takes the reference for a stage the file lacks.
printf '[tool.shfmt]\n' >toolkeeper.toml
"$TK" image >/dev/null 2>&1
expect "a copied tool without a version is copied from the tag latest, which a reference without one means" 0 $? '^COPY --from=mvdan/shfmt:latest --chown=0:0 --chmod=755 /bin/shfmt /opt/toolkeeper/bin/shfmt$' "$(cat toolkeeper.Dockerfile)"
rm toolkeeper.Dockerfile docker-compose.toolkeeper.yml
for bad in '../../usr/bin/env' 'shfmt etc' 'shfmt\nUSER root' "\$PATH" '..' ''; do
	printf '[tool.shfmt]\nversion = "3.12.0"\nbin = "%s"\n' "$bad" >toolkeeper.toml
	out=$("$TK" image 2>&1)
	expect "the executable name \`$bad\` of a copied tool is refused, and nothing is written" 2 $? \
		"^toolkeeper: tool .shfmt.: the image copies it under its executable's name, which must be a file name of letters, digits and . _ + -$" "$out$(ls toolkeeper.Dockerfile 2>/dev/null)"
done
# A tool whose executable is a file of the project's own, as a package
# manager installs one at the version its lock file holds, is run from there.
# The image installs none of it, in any of the ways it installs a tool, and
# holds the node that runs a node package's.
fresh
mkdir -p web/node_modules/.bin own
printf 'node_modules/\n' >.gitignore
for tool in prettier eslint tsc; do
	stand_in web/node_modules/.bin/$tool "$tool 9.8.7" "echo $tool \"\$@\" >>\"$W/web.log\""
done
cat >toolkeeper.toml <<'T'
[tool.prettier]
bin   = "web/node_modules/.bin/prettier"
files = ["web/*.ts"]
[tool.eslint]
bin  = "web/node_modules/.bin/eslint"
args = ["--max-warnings=3"]
[tool.tsc]
bin  = "web/node_modules/.bin/tsc"
args = ["-p", "web"]
T
for i in $(seq 1 30); do echo x >"web/$i.ts"; done
rm -f "$W/web.log"
out=$("$TK" run --jobs 4 2>&1)
expect "a tool whose bin is a path in the project is run from there" 0 $? '^3$' "$(cut -d' ' -f1 "$W/web.log" | sort -u | wc -l)"
expect "eslint is given every file in one run, its args ahead of them" 0 0 '^1 eslint --no-warn-ignored --max-warnings=3 web/1.ts web/10.ts ' \
	"$(grep -c '^eslint ' "$W/web.log") $(grep '^eslint ' "$W/web.log")"
expect "tsc is run once for the project its args name, and writes nothing" 0 0 '^tsc --noEmit -p web$' "$(grep '^tsc ' "$W/web.log")"
out=$("$TK" run --tool eslint --fix 2>&1)
expect "and a fix is one run of eslint too" 0 $? '^eslint --no-warn-ignored --fix --max-warnings=3 web/1.ts web/10.ts ' "$(grep ' --fix ' "$W/web.log")"
mkdir -p .github/workflows
touch .github/workflows/ci.yml .github/workflows/release.yaml .github/other.yml
stand_in own/actionlint 1.7.12 "echo \"\$0 \$*\""
printf '[tool.actionlint]\nbin = "own/actionlint"\nconfig = "al.yaml"\n' >al.toml
out=$("$TK" run --manifest al.toml --verbose 2>&1)
expect "actionlint is given the workflows and no other YAML" 0 $? '/own/actionlint -config-file al.yaml .github/workflows/ci.yml .github/workflows/release.yaml$' "$out"
"$TK" image >/dev/null 2>&1
expect "the image installs no node package for them" 1 "$(code grep 'npm install' toolkeeper.Dockerfile)"
expect "and holds the node that runs them, with its library" 0 $? 'packages="ca-certificates git libatomic1".* AS node RUN mkdir -p /opt/toolkeeper/node/bin && cp /usr/local/bin/node .*COPY --from=node \|AS node RUN mkdir -p /opt/toolkeeper/node/bin && cp /usr/local/bin/node .*packages="ca-certificates git libatomic1".*COPY --from=node ' \
	"$(tr -s '\n\\ ' ' ' <toolkeeper.Dockerfile)"
printf '[tool.markdownlint]\nversion = "0.42.0"\n' >>toolkeeper.toml
"$TK" image >/dev/null 2>&1
expect "beside one the image installs, that one alone is a package of the install command" 0 $? \
	'RUN npm install --global --prefix /opt/toolkeeper/node markdownlint-cli@0.42.0 && cp ' "$(tr -s '\n\\ ' ' ' <toolkeeper.Dockerfile)"
rm -r web/node_modules
out=$("$TK" run --tool eslint 2>&1)
expect "before the project's packages are installed the tool is unusable, and its path is named" 2 $? \
	'UNUSABLE: .web/node_modules/.bin/eslint. is not installed, or not executable$' "$out"
printf '[tool.black]\nbin = ".venv/bin/black"\n[tool.clang-format]\nversion = "21"\nbin = "./own/clang-format"\n[tool.shfmt]\nbin = "own/shfmt"\n[tool.rustfmt]\nbin = "own/rustfmt"\n[tool.upx]\nbin = "own/upx"\n' >toolkeeper.toml
"$TK" image >/dev/null 2>&1
expect "nor does it install one that is a pip, apt or Rust tool, or comes from an image or an archive" 0 "$?$(code grep -e black -e clang-format -e shfmt -e 'AS rust' -e upx toolkeeper.Dockerfile | sed 's/^1$//')"
printf '[image]\nfull_only = ["eslint"]\n[tool.eslint]\nbin = "web/node_modules/.bin/eslint"\n' >toolkeeper.toml
"$TK" image >/dev/null 2>&1
expect "a tool of the project's own that the default image leaves out has its node in the full image alone" 0 $? \
	'^FROM node:[^ ]* AS node-full RUN mkdir -p /opt/toolkeeper/node/bin && cp /usr/local/bin/node /opt/toolkeeper/node/bin/ COPY --from=node-full /opt/toolkeeper/node /opt/toolkeeper/node$' \
	"$(grep -A3 -e '^FROM node' -e '^COPY --from=node' toolkeeper.Dockerfile | grep -v -e '^--$' -e '^#' -e '^FROM tools' -e '^USER' | tr -s '\n\\ ' ' ' | sed 's/ $//')"
printf '[tool.markdownlint]\nversion = "0.42.0"\n' >>toolkeeper.toml
"$TK" image >/dev/null 2>&1
expect "and where the default image holds node for a package of its own, the full image adds none" 0 $? '^1 0$' \
	"$(grep -c '^FROM node' toolkeeper.Dockerfile) $(grep -c 'node-full' toolkeeper.Dockerfile)"
printf '[tool.clang-format]\nversion = "21"\nbin = "/usr/lib/llvm-21/bin/clang-format"\n' >toolkeeper.toml
"$TK" image >/dev/null 2>&1
expect "a bin that is an absolute path is the installed package's, and the image installs it" 0 $? 'packages clang-format-21"' "$(cat toolkeeper.Dockerfile)"
bad_manifest "packages beside an executable of the project's own are refused" "tool .eslint.: .with. names packages the image installs" $'[tool.eslint]\nbin = "node_modules/.bin/eslint"\nwith = ["typescript-eslint"]'
fresh
# The examples' manifests, as this toolkeeper reads them.
cp "$EXAMPLES/image_demo/toolkeeper.toml" .
"$TK" image >/dev/null 2>&1
expect "the image example's manifest gives an image on its base, with its tools" 0 $? "FROM ubuntu:24.04 .* black==24.8.0 .* clang-format-18\" " "$(tr -s '\n ' ' ' <toolkeeper.Dockerfile)"
cp -r "$EXAMPLES/image_demo" demo
"$TK" image --manifest demo/toolkeeper.toml >/dev/null 2>&1
expect "and each tool of its pr tier has a file of the example to read, the image's Dockerfile among them" 0 \
	"$(code cmp <("$TK" list --manifest demo/toolkeeper.toml --tier pr | cut -d' ' -f1) <("$TK" files --manifest demo/toolkeeper.toml --tier pr | cut -f1 | uniq))"
out=$("$TK" list --manifest "$EXAMPLES/cmake_demo/toolkeeper.toml" 2>&1)
expect "the CMake example's manifest lists its tools" 0 $? "^unit-tests .* custom " "$out"
expect "and the tool its build calls" 0 0 "^ccache .* provided$" "$out"

# --- tools the build calls and no tier runs -----------------------------------------
# A catalogue tool without a check is provided: installed, located and
# versioned like the others, and skipped by every run. Stand-ins answer for the tools on
# a path that holds nothing else: upx at the wanted version, doxygen at
# another, and no ccache.
fresh
cat >toolkeeper.toml <<'T'
[tiers]
g = "x"

[tool.quick]
run   = "true"
tiers = ["g"]

[tool.upx]
version = "4.2"

[tool.ccache]

[tool.doxygen]
version = "1.9"
T
mkdir pbin 'p;bin'
stand_in pbin/upx "pathtool 4.2.2" "echo ran 4.2.2"
stand_in pbin/doxygen "pathtool 1.10.0" "echo ran 1.10.0"
cp pbin/upx 'p;bin/'
out=$("$TK" list 2>&1)
expect "list shows a provided tool as provided, with no finding policy and no tier, and ends its row there" 0 $? "^upx  *4.2  *-  *provided$" "$out"
out=$(PATH="$PWD/pbin" "$TK" doctor --tool upx --tool ccache --tool doxygen 2>&1)
expect "doctor reports each provided tool: missing, at another version, and found" 2 $? \
	"^ccache .* MISSING .*doxygen .*found 1.10.0 .*WRONG VERSION .*upx .*wanted 4.2 .*found 4.2.2 .* ok  *$PWD/pbin/upx$" "$(printf '%s' "$out" | tr '\n' ' ' | sed 's/ $//')"
rm -f r.json
out=$(PATH="$PWD/pbin:$PATH" "$TK" run --report r.json 2>&1)
expect "a run that names no tier runs the check and skips each provided tool, installed or not, without running it" 0 $? \
	'^1 3 0 3$' "$(printf '%s' "$out" | grep -c '^quick .*pass') $(printf '%s' "$out" | grep -c ' skipped: provided, not run$') $(printf '%s' "$out" | grep -c '^ran ') $(grep -c '"result": "skipped", "reason": "provided, not run"' r.json)"
out=$(PATH="$PWD/pbin:$PATH" "$TK" run --tier g 2>&1)
expect "a run of a tier does not name them" 0 $? '^1 0$' "$(printf '%s' "$out" | grep -c '^quick .*pass') $(printf '%s' "$out" | grep -c -e '^ran ' -e '^upx ' -e '^ccache ' -e '^doxygen ')"
out=$(PATH="$PWD/pbin:$PATH" "$TK" run --tool upx --fix 2>&1)
expect "one selected by name alone is refused: a run of provided tools only would pass having checked nothing" 2 $? '^toolkeeper: no tool selected has a check; .toolkeeper list --catalogue. prints what a build calls$' "$out"
out=$(PATH="$PWD/pbin" "$TK" cmake 2>&1)
expect "cmake: no target for a provided tool; its path in a cache variable when it is found at the wanted version, and no variable when not" 0 $? \
	"ITEMS quick) .*unset(TOOLKEEPER_CCACHE_EXECUTABLE CACHE) if(DEFINED TOOLKEEPER_CCACHE_EXECUTABLE) .* endif() set_property(GLOBAL PROPERTY TOOLKEEPER_CCACHE_UNUSABLE \".ccache. is not installed, or not executable\") unset(TOOLKEEPER_DOXYGEN_EXECUTABLE CACHE) if(DEFINED TOOLKEEPER_DOXYGEN_EXECUTABLE) .* endif() set_property(GLOBAL PROPERTY TOOLKEEPER_DOXYGEN_UNUSABLE \"installed 1.10.0, wanted 1.9\") unset(TOOLKEEPER_UPX_EXECUTABLE CACHE) if(DEFINED TOOLKEEPER_UPX_EXECUTABLE AND NOT .* STREQUAL \"$PWD/pbin/upx\") .* endif() set(TOOLKEEPER_UPX_EXECUTABLE \"$PWD/pbin/upx\" CACHE FILEPATH .* FORCE) set_property(GLOBAL PROPERTY TOOLKEEPER_UPX_COMMAND \"$PWD/pbin/upx\")$" "$(printf '%s' "$out" | tr '\n' ' ')"
PATH="$PWD/p;bin" "$TK" cmake >out 2>err
expect "cmake: a provided tool's path that holds a semicolon is refused, and nothing is written" 2 $? "^0 toolkeeper: .* holds .* fragment cannot carry$" "$(wc -c <out) $(cat err)"
out=$("$TK" make 2>&1)
expect "make: no target for a provided tool" 0 $? '^\.PHONY: check-all check-fix check-doctor check-g check-quick$' "$out"
"$TK" image >/dev/null 2>&1
# shellcheck disable=SC2016
expect "the share installs each provided tool that is a package, asking apt for the wanted version, and the tools image none" 0 $? \
	'^ ccache) packages="$packages ccache" ;; doxygen) packages="$packages graphviz doxygen=1.9\*" ;; 0$' \
	"$(share_script toolkeeper.Dockerfile | grep -e ' ccache) ' -e ' doxygen) ' | tr -s '\n ' ' ')$(whole_script toolkeeper.Dockerfile | grep -c -e ccache -e doxygen)"
bad_manifest "a provided tool in a tier is refused" "tool .upx. is provided to the build, not run: it takes no .tiers." $'[tiers]\ng = "x"\n[tool.upx]\ntiers = ["g"]'
printf '[tool.upx]\nbin = "pbin/upx"\n' >bad.toml
out=$("$TK" cmake --manifest bad.toml 2>&1)
expect "cmake: bin names the executable a provided tool is, whatever the path holds" 0 $? "^set(TOOLKEEPER_UPX_EXECUTABLE \"$PWD/pbin/upx\" " "$(printf '%s\n' "$out" | grep '^set(')"
printf '[tiers]\ng = "x"\n[tool.upx]\nrun = "upx -t"\ntiers = ["g"]\n' >bad.toml
out=$("$TK" list --manifest bad.toml 2>&1)
expect "given a run of its own, the same name is a check in a tier" 0 $? "^upx  *any  *fail  *catalogue  *g$" "$out"
# A command of the manifest's own under a catalogue name runs as written:
# no file list, config flag or fix arguments of the catalogue's reach it.
# The tool is still what is asked its version, here a stand-in for it, and
# not the shell its command begins with: one path holds the tool alone, one
# the shell alone.
stand_in pbin/taplo "taplo 0.10.0" "echo catalogue"
mkdir shbin
ln -s "$(command -v sh)" shbin/sh
printf '[tool.taplo]\nrun = ["sh", "-c", "echo own $*", "sh"]\nconfig = "c.toml"\n' >own.toml
out=$(PATH="$PWD/pbin:$PATH" "$TK" run --manifest own.toml 2>&1)
expect "a catalogue name with its own run takes nothing of how the catalogue runs it" 0 $? '^own$' "$(printf '%s\n' "$out" | grep '^own')"
out=$(PATH="$PWD/pbin:$PATH" "$TK" run --manifest own.toml --fix 2>&1)
expect "and has no fix mode the manifest does not give: a fixing run checks with it" 0 $? '^taplo .* pass$' "$out"
out=$(PATH="$PWD/pbin:$PATH" "$TK" doctor --manifest own.toml 2>&1)
expect "doctor: its version is the tool's, and its path the tool's, not the shell's" 0 $? "^taplo  *wanted any  *found 0.10.0  *ok  *$PWD/pbin/taplo$" "$out"
out=$(PATH="$PWD/shbin" "$TK" run --manifest own.toml 2>&1)
expect "the tool missing where the shell is there: unusable, naming the tool" 2 $? "UNUSABLE: .taplo. is not installed, or not executable$" "$out"
out=$(PATH="$PWD/pbin" "$TK" doctor --manifest own.toml 2>&1)
expect "doctor: the shell missing where the tool is there: missing, as the run finds it" 2 $? "^taplo .* MISSING  *-$" "$out"
printf 'version = "0.10"\n' >>own.toml
out=$(PATH="$PWD/pbin:$PATH" "$TK" run --manifest own.toml 2>&1)
expect "a wanted version is compared with the tool's, and the command runs" 0 $? '^own$' "$(printf '%s\n' "$out" | grep '^own')"
sed -i 's/^version = .*/version = "0.9"/' own.toml
out=$(PATH="$PWD/pbin:$PATH" "$TK" run --manifest own.toml 2>&1)
expect "and another version than the tool's is unusable, naming the tool's" 2 $? "UNUSABLE: installed 0.10.0, wanted 0.9$" "$out"
sed -i '/^version = /d' own.toml
"$TK" image --manifest own.toml >/dev/null 2>&1
expect "and the image holds the tool under its own name, not the shell's its command begins with" 0 $? \
	'^COPY --from=tamasfe/taplo:latest --chown=0:0 --chmod=755 /taplo /opt/toolkeeper/bin/taplo$' "$(grep '^COPY --from=tamasfe' toolkeeper.Dockerfile)"
rm toolkeeper.Dockerfile docker-compose.toolkeeper.yml
rm -r bad.toml pbin shbin 'p;bin' out err r.json

# --- the share of the image, which a build image copies ----------------------------------
# The Dockerfile's stage `build` holds what a build calls and no check:
# toolkeeper with its CMake package, the tools taken out of release
# archives, and the script that installs the distribution packages among
# them. It is one directory, put together in a stage on the base image.
fresh
printf '[tool.%s]\nversion = "%s"\n' upx 5.1.0 clang-tidy 21 clang-format 21 prettier 3.1.0 shfmt 3.12.0 >toolkeeper.toml
printf '[tool.ccache]\n[tool.cppcheck]\n[tool.include-what-you-use]\n' >>toolkeeper.toml
"$TK" image >/dev/null
share_script toolkeeper.Dockerfile >"$W/share.sh"
whole_script toolkeeper.Dockerfile >"$W/whole.sh"
# shellcheck disable=SC2016
expect "share: its script installs the packages of the tools a build calls and of the checks that read its compile database, a tool's repository included, and of no other check" 0 "$(code sh -n "$W/share.sh")" \
	'^#!/bin/sh # Written by toolkeeper: installs the distribution packages of the tools # that need the project.s build, .* then packages="" set -- ccache clang-tidy include-what-you-use fi for tool in "$@"; do case $tool in ccache) packages="$packages ccache" ;; clang-tidy) packages="$packages clang-tidy-21" repos=[^;]* ;; include-what-you-use) packages="$packages iwyu" ;; \*) .* --no-install-recommends ca-certificates curl \. .* llvm-toolchain-..VERSION_CODENAME.-21 main" .* --no-install-recommends $packages set +f rm ' \
	"$(tr -s '\n\\ ' ' ' <"$W/share.sh")"
# shellcheck disable=SC2016
expect "share: the tools image's script installs the packages of the checks that need the project's files alone, and of no tool in the share's" 0 "$(code sh -n "$W/whole.sh")" \
	'^#!/bin/sh # Written by toolkeeper: installs the distribution packages of the tools # that need the project.s files alone, .* then packages="ca-certificates git libatomic1" set -- clang-format cppcheck fi for tool in "$@"; do case $tool in clang-format) packages="$packages clang-format-21" repos=[^;]* ;; cppcheck) packages="$packages cppcheck" ;; \*) ' "$(tr -s '\n\\ ' ' ' <"$W/whole.sh")"
# The script given the names of tools, run here on a directory in place of
# /etc/apt, with stand-ins that record what apt-get and curl are asked.
mkdir -p "$W/named/apt/sources.list.d" "$W/named/apt/keyrings" "$W/named/bin"
stand_in "$W/named/bin/apt-get" "" "echo \"apt-get \$*\" >>\"\$CALLS\""
stand_in "$W/named/bin/curl" "" "echo curl >>\"\$CALLS\"; : >\"\$5\""
printf 'VERSION_CODENAME=noble\n' >"$W/named/os-release"
named() { # <script> [<tool>...]: what the script, given the tools, asks apt-get and curl
	rm -rf "$W/named/calls" "$W/named/links" "$W/named/apt/sources.list.d"/*
	mkdir -p "$W/named/lists" && touch "$W/named/lists/old"
	sed -e "s|/etc/apt|$W/named/apt|g" -e "s|/etc/os-release|$W/named/os-release|" -e "s|/var/lib/apt/lists|$W/named/lists|" -e "s|/opt/toolkeeper/bin|$W/named/links|" "$1" >"$W/named/here.sh"
	shift
	CALLS="$W/named/calls" PATH="$W/named/bin:$PATH" sh "$W/named/here.sh" "$@" 2>"$W/named/err"
	local rc=$?
	echo "$rc $(tr '\n' ';' 2>/dev/null <"$W/named/calls")$(find "$W/named/apt/sources.list.d" -mindepth 1 | wc -l)"
}
install='apt-get install -y --no-install-recommends'
expect "share: without a name the script installs the package of each tool that needs the build, a repository first" 0 0 \
	"^0 apt-get update;$install ca-certificates curl;curl;apt-get update;$install ccache clang-tidy-21 iwyu;1\$" "$(named "$W/share.sh")"
expect "share: given the name of a tool it installs that tool's package alone, and adds no repository the tool has no use for" 0 0 \
	"^0 apt-get update;$install ccache;0\$" "$(named "$W/share.sh" ccache)"
expect "share: a named tool that comes from a repository of its own brings the repository" 0 0 \
	"^0 apt-get update;$install ca-certificates curl;curl;apt-get update;$install clang-tidy-21;1\$" "$(named "$W/share.sh" clang-tidy)"
expect "share: and the script leaves none of apt's lists behind" 0 0 '^0$' "$(find "$W/named/lists" -mindepth 1 | wc -l)"
expect "share: a name its script installs nothing for, that of a check on the files alone or of a tool from an archive, stops it before apt is asked anything" 0 0 \
	'^2 0 apt.sh: cppcheck is not a tool this script installs 2 0 apt.sh: upx is not a tool this script installs$' \
	"$(named "$W/share.sh" ccache cppcheck) $(cat "$W/named/err") $(named "$W/share.sh" upx) $(cat "$W/named/err")"
expect "share: the tools image's script given a name installs that tool's package, and not what the image needs beside its tools" 0 0 \
	"^0 apt-get update;$install cppcheck;0\$" "$(named "$W/whole.sh" cppcheck)"
expect "share: and it stops at the name of a tool a build calls, and of a check that reads the compile database, which are the share's to install" 0 0 \
	'^2 0 apt.sh: ccache is not a tool this script installs 2 0 apt.sh: include-what-you-use is not a tool this script installs$' \
	"$(named "$W/whole.sh" ccache) $(cat "$W/named/err") $(named "$W/whole.sh" cppcheck include-what-you-use) $(cat "$W/named/err")"
# A package whose name ends in a star, as a wanted version gives it, in a
# directory that holds a file the pattern would match.
printf '[tool.ccache]\nversion = "4.9"\n' >toolkeeper.toml
"$TK" image >/dev/null
share_script toolkeeper.Dockerfile >"$W/named/star.sh"
touch 'ccache=4.9z'
expect "share: a named tool's package with a version that ends in a star reaches apt as written" 0 0 \
	"^0 apt-get update;$install ccache=4.9\\*;0\$" "$(named "$W/named/star.sh" ccache)"
# Two tools from two repositories.
printf '[tool.clang-tidy]\nversion = "21"\n[tool.llvm-cov]\nversion = "20"\n' >toolkeeper.toml
"$TK" image >/dev/null
share_script toolkeeper.Dockerfile >"$W/named/two.sh"
expect "share: of two repositories a named tool brings its own and not the other's" 0 0 \
	"^0 apt-get update;$install ca-certificates curl;curl;apt-get update;$install llvm-20;1 llvm-toolchain-noble-20 main\$" \
	"$(named "$W/named/two.sh" llvm-cov) $(grep -o 'llvm-toolchain.*' "$W/named/apt/sources.list.d"/*)"
expect "share: and it links the name of that tool alone" 0 0 \
	'^llvm-cov /usr/bin/llvm-cov-20$' "$(find "$W/named/links" -type l -printf '%f %l\n' 2>&1)"
expect "share: and without a name both are added" 0 0 \
	"^0 apt-get update;$install ca-certificates curl;curl;curl;apt-get update;$install clang-tidy-21 llvm-20;2\$" "$(named "$W/named/two.sh")"
rm -r "$W/named" 'ccache=4.9z'
printf '[tool.%s]\nversion = "%s"\n' upx 5.1.0 clang-tidy 21 clang-format 21 prettier 3.1.0 shfmt 3.12.0 >toolkeeper.toml
printf '[tool.ccache]\n[tool.cppcheck]\n[tool.include-what-you-use]\n' >>toolkeeper.toml
"$TK" image >/dev/null
expect "share: both name a repository's files by its line, so an image that runs the two has the repository once" 0 0 \
	'^toolkeeper-\([0-9a-f]\{16\}\)\.asc toolkeeper-\1\.list $' "$(cat "$W/share.sh" "$W/whole.sh" | grep -o 'toolkeeper-[0-9a-f]\{16\}\.[a-z]*' | sort -u | tr '\n' ' ')"
expect "share: a stage on the base image puts it together, the share is its one directory, and the whole image starts from the base again" 0 0 \
	'^FROM ubuntu:24.04 AS build-tools FROM scratch AS build COPY --from=build-tools /opt/toolkeeper /opt/toolkeeper FROM ubuntu:24.04 $' \
	"$(sed -n '/ AS build-tools$/,$p' toolkeeper.Dockerfile | grep -e '^FROM' -e '^COPY --from=build-tools' | tr '\n' ' ')"
expect "share: it holds toolkeeper, and the CMake package toolkeeper writes there" 0 0 \
	'^COPY --from=toolkeeper /toolkeeper /opt/toolkeeper/bin/toolkeeper RUN /opt/toolkeeper/bin/toolkeeper cmake --package /opt/toolkeeper/lib/cmake/Toolkeeper $' \
	"$(sed -n '/ AS build-tools$/,/^FROM scratch AS build$/p' toolkeeper.Dockerfile | grep -e '^COPY --from=toolkeeper' -e '^RUN /opt' | tr '\n' ' ')"
expect "share: a tool from a release archive has a stage for each architecture, and the build takes its own" 0 0 \
	"^FROM scratch AS amd64-upx ADD https://github.com/upx/upx/releases/download/v5.1.0/upx-5.1.0-amd64_linux.tar.xz /archive FROM scratch AS arm64-upx ADD https://github.com/upx/upx/releases/download/v5.1.0/upx-5.1.0-arm64_linux.tar.xz /archive FROM \${TARGETARCH}-upx AS upx-archive \$" \
	"$(grep -B4 -m1 ' AS upx-archive$' toolkeeper.Dockerfile | tr '\n' ' ')"
printf '[tool.cargo-llvm-cov]\nversion = "0.8.7"\n' >machine.toml
"$TK" image --manifest machine.toml >/dev/null
# shellcheck disable=SC2016
expect "share: an address that names the processor as uname does has its two names, one for each architecture" 0 0 \
	'^FROM scratch AS amd64-cargo-llvm-cov ADD [^ ]*/v0.8.7/cargo-llvm-cov-x86_64-unknown-linux-gnu.tar.gz /archive FROM scratch AS arm64-cargo-llvm-cov ADD [^ ]*-aarch64-unknown-linux-gnu.tar.gz /archive FROM ${TARGETARCH}-' \
	"$(grep -B4 -m1 ' AS cargo-llvm-cov-archive$' toolkeeper.Dockerfile | tr '\n' ' ')"
rm machine.toml
"$TK" image >/dev/null
# A step that changes runs those after it again, so xz comes ahead of what
# it reads, the unpacking ahead of the script that names the packages.
expect "share: the archive is mounted where it is unpacked, xz is installed for one packed with it, and the packages' script comes last" 0 0 \
	"^FROM RUN apt-get RUN --mount=type=bind,from=upx-archive,source=/archive,target=/tmp/archive COPY <<'EOF' /opt/toolkeeper/apt.sh COPY --from=toolkeeper \$" \
	"$(sed -n '/ AS build-tools$/,/^COPY --from/p' toolkeeper.Dockerfile | grep -o -e '^FROM' -e '^RUN [^ ]*' -e '^COPY <<.*' -e '^COPY --from=[a-z]*' | tr '\n' ' ')"
# That step, run here on an archive made for the case: a directory in place
# of the image's, and a stand-in for what names the architecture.
mkdir -p "$W/unpack/upx-5.1.0-arm64_linux" "$W/unpack/bin"
printf 'the packer\n' >"$W/unpack/upx-5.1.0-arm64_linux/upx"
tar -C "$W/unpack" -cf "$W/unpack/archive" upx-5.1.0-arm64_linux
stand_in "$W/unpack/bin/dpkg" "" "[ \"\$*\" = --print-architecture ] && echo arm64"
sed -n '/^RUN --mount=.*upx-archive/,/[^\\]$/p' toolkeeper.Dockerfile | sed -e 1d -e "s|/tmp/archive|$W/unpack/archive|" -e "s|/opt/toolkeeper|$W/unpack/opt|g" >"$W/unpack/step.sh"
PATH="$W/unpack/bin:$PATH" sh "$W/unpack/step.sh"
expect "share: the step takes the tool's executable out of the archive of the architecture it runs on" 0 $? '^the packer -rwxr-xr-x$' \
	"$(cat "$W/unpack/opt/bin/upx") $(stat -c %A "$W/unpack/opt/bin/upx")"
printf '[tool.shfmt]\nversion = "3.12.0"\n' >toolkeeper.toml
"$TK" image >/dev/null
share_script toolkeeper.Dockerfile >"$W/share.sh"
expect "share: where the build calls no package its script installs nothing, and where no tool is an archive there is none to unpack" 0 "$(code sh "$W/share.sh")" '^0 0$' \
	"$(grep -c apt-get "$W/share.sh") $(grep -c /archive toolkeeper.Dockerfile)"
rm -r toolkeeper.Dockerfile docker-compose.toolkeeper.yml "$W/share.sh" "$W/whole.sh" "$W/unpack"
printf '[tool.upx]\n' >toolkeeper.toml
out=$("$TK" image 2>&1)
expect "share: a tool from a release archive needs the version that names the archive, and nothing is written without" 2 $? \
	'^toolkeeper: tool .upx.: the image takes it from a release archive, which a version names; give the tool one$' "$out$(ls toolkeeper.Dockerfile 2>/dev/null)"
out=$("$TK" list 2>&1)
expect "share: where it is installed already it is listed and called without one" 0 $? '^upx  *any  *-  *provided$' "$out"

# --- the lock file of image digests -------------------------------------------------
# The registries are asked through docker. A stand-in records what it is asked
# and answers a reference with a digest made from it.
mkdir "$W/stub"
cat >"$W/stub/docker" <<'S'
#!/bin/sh
printf '%s\n' "$*" >>"$ARGS"
for reference; do :; done
case $reference in
nosuch:*)
	echo "no such image" >&2
	exit 1
	;;
odd:*) echo latest ;;
*) printf 'sha256:%s' "$(printf '%s' "$reference" | sha256sum | cut -c 1-64)" ;;
esac
S
chmod +x "$W/stub/docker"
digest() { printf 'sha256:%s' "$(printf '%s' "$1" | sha256sum | cut -c 1-64)"; }
lock() { ARGS="$W/args" PATH="$W/stub:$PATH" "$TK" image "$@" 2>&1; }
tag() { sed -n 's/^ *image: .*:\([0-9a-f]*\)$/\1/p' docker-compose.toolkeeper.yml; }
fresh
printf '[tool.prettier]\nversion = "3.1.0"\n[tool.shfmt]\nversion = "3.12.0"\n' >toolkeeper.toml
"$TK" image >/dev/null
cp toolkeeper.Dockerfile "$W/tagged"
tagged=$(tag)
expect "with no lock file the Dockerfile names its images by tag" 1 "$(code grep '@sha256:' toolkeeper.Dockerfile)"
builder=$(sed -n 's/^FROM \(.*\) AS toolkeeper-source$/\1/p' toolkeeper.Dockerfile)
images=(mvdan/shfmt:v3.12.0 node:22-bookworm-slim "$builder" ubuntu:24.04)
out=$(lock --lock)
expect "image --lock writes the lock file, then the image files" 0 $? "^wrote .*/toolkeeper.lock wrote .*/toolkeeper.Dockerfile wrote " "$(printf '%s' "$out" | tr '\n' ' ')"
expect "docker is asked for each image's digest, by a command that pulls nothing" 0 "$(
	code cmp <(sort "$W/args") <(printf 'buildx imagetools inspect --format {{.Manifest.Digest}} %s\n' "${images[@]}")
)"
expect "the lock file holds a line per image, in the order of their names" 0 "$(
	code cmp <(grep -v '^#' toolkeeper.lock) <(for i in "${images[@]}"; do printf '"%s" = "%s"\n' "$i" "$(digest "$i")"; done)
)"
expect "the Dockerfile names each image with its digest" 0 0 "^4$" "$(
	grep -c -e "^FROM $builder@$(digest "$builder") AS toolkeeper-source$" -e "^FROM node:22-bookworm-slim@$(digest node:22-bookworm-slim) AS node$" \
		-e "^FROM ubuntu:24.04@$(digest ubuntu:24.04) AS build-tools$" -e "^COPY --from=mvdan/shfmt:v3.12.0@$(digest mvdan/shfmt:v3.12.0) --chown=0:0 --chmod=755 /bin/shfmt " toolkeeper.Dockerfile
)"
expect "and is otherwise the Dockerfile without a lock file" 0 "$(code cmp <(sed 's/@sha256:[0-9a-f]*//' toolkeeper.Dockerfile) "$W/tagged")"
locked=$(tag)
expect "the image's tag is another once the digests are in the recipe" 1 "$(code test "$locked" = "$tagged")"
: >"$W/args"
lock >/dev/null && lock --check >/dev/null
expect "with a lock file, image and image --check pass and ask docker nothing" 0 $? "^0$" "$(wc -c <"$W/args")"
sed -i "s|^\"ubuntu:24.04\" = .*|\"ubuntu:24.04\" = \"$(digest moved)\"|" toolkeeper.lock
out=$("$TK" image --check 2>&1)
expect "a digest that changes in the lock file makes the image files stale" 1 $? "toolkeeper.Dockerfile is missing or stale" "$out"
"$TK" image >/dev/null
expect "and gives the image another tag" 0 0 "^1 1$" "$(grep -c "^FROM ubuntu:24.04@$(digest moved) AS build-tools$" toolkeeper.Dockerfile) $(code test "$(tag)" = "$locked")"
cp toolkeeper.Dockerfile "$W/before"
sed -i 's/3\.12\.0/3.11.0/' toolkeeper.toml
for c in "" --check; do
	out=$("$TK" image ${c:+"$c"} 2>&1)
	expect "image${c:+ $c} refuses a lock file without the digest of an image the manifest now names" 2 $? \
		"toolkeeper.lock: no digest for .mvdan/shfmt:v3.11.0.; run .toolkeeper image --lock.$" "$out"
done
expect "and the Dockerfile is not written again with a tag" 0 "$(code cmp toolkeeper.Dockerfile "$W/before")"
printf '[tool.prettier]\nversion = "3.1.0"\n' >toolkeeper.toml
out=$("$TK" image --check 2>&1)
expect "a lock file with an image the manifest no longer names is refused too" 2 $? \
	"toolkeeper.lock: the manifest no longer names .mvdan/shfmt:v3.12.0.; run .toolkeeper image --lock.$" "$out"
out=$("$TK" image --lock --check 2>&1)
expect "--lock with --check is refused" 2 $? "^toolkeeper: --check writes nothing and --lock a file; give one$" "$out"
out=$("$TK" image --lock --check --manifest absent.toml 2>&1)
expect "and before the manifest is read: one that is missing is not what is reported" 2 $? "^toolkeeper: --check writes nothing and --lock a file; give one$" "$out"
printf 'not a table\n' >toolkeeper.lock
out=$("$TK" image 2>&1)
expect "a lock file that is not TOML is refused by its name" 2 $? "^toolkeeper: .*/toolkeeper.lock: TOML parse error" "$out"
# A base the manifest pins itself, one docker cannot resolve, and an answer
# that is no digest.
printf '[image]\nbase = "debian:12@%s"\n' "$(digest given)" >toolkeeper.toml
: >"$W/args"
lock --lock >/dev/null
expect "a base the manifest gives a digest is written as given, and is not in the lock file" 0 $? "^1 0 0$" \
	"$(grep -c "^FROM debian:12@$(digest given) AS build-tools$" toolkeeper.Dockerfile) $(grep -c debian toolkeeper.lock) $(grep -c debian "$W/args")"
cp toolkeeper.lock "$W/before"
printf '[image]\nbase = "nosuch:1"\n' >toolkeeper.toml
out=$(lock --lock)
expect "an image docker cannot resolve stops --lock, with docker's reason" 2 $? "^toolkeeper: docker could not resolve .nosuch:1.: no such image$" "$out"
printf '[image]\nbase = "odd:1"\n' >toolkeeper.toml
out=$(lock --lock)
expect "an answer that is no digest is refused" 2 $? "^toolkeeper: .odd:1.: .latest. is not a sha256 digest$" "$out"
expect "and neither leaves another lock file" 0 "$(code cmp toolkeeper.lock "$W/before")"
# The lock file takes the manifest's name.
printf '[tool.shfmt]\n' >other.toml
lock --lock --manifest other.toml >/dev/null
expect "a manifest of another name has a lock file of that name, and a tool without a version is in it under the tag that means" 0 $? '^"mvdan/shfmt:latest" = "sha256:' "$(cat other.lock 2>/dev/null)"
cp other.toml named.lock
out=$("$TK" image --manifest named.lock 2>&1)
expect "a manifest with its lock file's name is refused, and is left as it was" 2 $? "named.lock: a manifest may not have its lock file's name$" "$out$(cmp other.toml named.lock)"
# An archive has no registry to ask: it is fetched, and the lock file holds
# its checksum. A stand-in for curl answers an address with bytes made from
# it, and with none while a file named refuse is beside it.
cat >"$W/stub/curl" <<'S'
#!/bin/sh
printf 'curl %s\n' "$*" >>"$ARGS"
for url; do :; done
[ -e "$0.refuse" ] && exit 22
printf 'archive at %s' "$url"
S
chmod +x "$W/stub/curl"
urls=(https://github.com/upx/upx/releases/download/v5.1.0/upx-5.1.0-{amd64,arm64}_linux.tar.xz)
printf '[tool.upx]\nversion = "5.1.0"\n' >toolkeeper.toml
: >"$W/args"
lock --lock >/dev/null
expect "image --lock fetches each archive the Dockerfile names, once" 0 $? "^${urls[*]} $" "$(sed -n 's/^curl -fsSL --retry 5 -- //p' "$W/args" | tr '\n' ' ')"
expect "the lock file holds each archive's checksum under its address" 0 "$(
	code cmp <(grep '^"https://' toolkeeper.lock) <(for u in "${urls[@]}"; do printf '"%s" = "%s"\n' "$u" "$(digest "archive at $u")"; done)
)"
expect "and the Dockerfile adds each with its checksum, which the image build holds the archive to" 0 0 '^2$' "$(
	grep -c -e "^ADD --checksum=$(digest "archive at ${urls[0]}") ${urls[0]} /archive$" -e "^ADD --checksum=$(digest "archive at ${urls[1]}") ${urls[1]} /archive$" toolkeeper.Dockerfile
)"
cp toolkeeper.lock "$W/before"
touch "$W/stub/curl.refuse"
out=$(lock --lock)
expect "an archive that cannot be fetched stops --lock, and the lock file is left as it was" 2 $? \
	"^toolkeeper: could not fetch .${urls[0]}.: curl or sha256sum failed$" "$out$(cmp toolkeeper.lock "$W/before")"
rm -r "$W/stub" "$W/args" "$W/tagged" "$W/before"

# --- the catalogue's clippy, taplo and include-what-you-use ---------------------------
# Stand-ins record the command each is given. Only rustc, taplo and
# include-what-you-use give a version, so a tool that ran had it asked of
# the executable the catalogue names for that.
fresh
mkdir bin build
printf '[{"directory": "%s", "command": "c++ -c a.cpp", "file": "a.cpp"}]\n' "$PWD" >build/compile_commands.json
record="echo \"\${0##*/} \$*\" >>calls"
stand_in bin/cargo "" "$record"
stand_in bin/rustc "rustc 1.89.0" "$record"
stand_in bin/cargo-audit "cargo-audit 0.23.0" "$record"
stand_in bin/taplo "taplo 0.10.0" "$record"
stand_in bin/iwyu_tool "" "$record"
stand_in bin/include-what-you-use "include-what-you-use 0.21 based on clang version 17.0.6" "$record"
cat >toolkeeper.toml <<'T'
[tool.clippy]
version = "1.89"
args    = ["--locked"]

[tool.taplo]
version = "0.10.0"

[tool.include-what-you-use]
version = "0.21"
T
printf 'int main() { return 0; }\n' >a.cpp
git add a.cpp
expect "clippy denies warnings over the workspace, the manifest's args ahead of the lint levels" 0 0 \
	'^0 cargo clippy --workspace --all-targets --locked -- -D warnings;$' "$(called run --tool clippy)"
expect "arguments after -- are cargo's too, and a package among them takes the workspace's place" 0 0 \
	'^0 cargo clippy --all-targets --locked -p x -- -D warnings;$' "$(called run --tool clippy -- -p x)"
expect "as one written --package= does, and an option that only begins like it does not" 0 0 \
	'^0 cargo clippy --all-targets --locked --package=x -- -D warnings;0 cargo clippy --workspace --all-targets --locked --profile ci -- -D warnings;$' \
	"$(called run --tool clippy -- --package=x)$(called run --tool clippy -- --profile ci)"
expect "taplo checks the format of the TOML files" 0 0 \
	'^0 taplo format --check toolkeeper.toml;$' "$(called run --tool taplo)"
expect "and with --fix writes it" 0 0 \
	'^0 taplo format toolkeeper.toml;$' "$(called run --tool taplo --fix)"
out=$(PATH="$PWD/bin:$PATH" "$TK" run --tool include-what-you-use 2>&1)
expect "include-what-you-use without a compile database is unusable" 2 $? "UNUSABLE: needs compile_commands.json" "$out"
expect "with one, iwyu_tool is given the files, and --error so that a suggestion fails" 0 0 \
	"^0 iwyu_tool -p $PWD/build a.cpp -- -Xiwyu --error;\$" "$(called run --tool include-what-you-use --build-dir build)"
# include-what-you-use exits 0 where it cannot load a precompiled header,
# having read nothing of the file.
stand_in bin/iwyu_tool "" "echo 'fatal error: malformed or corrupted AST file'; exit 0"
out=$(PATH="$PWD/bin:$PATH" "$TK" run --tool include-what-you-use --build-dir build 2>&1)
expect "a file it gave up on is a finding, though it exits 0, and its reason is shown" 1 $? "^fatal error: malformed .* FINDINGS" "$(printf '%s' "$out" | tr '\n' ' ')"
stand_in bin/iwyu_tool "" "echo '(a.cpp has correct #includes/fwd-decls)'; echo '  // fatal error: in a comment'; exit 0"
out=$(PATH="$PWD/bin:$PATH" "$TK" run --tool include-what-you-use --build-dir build 2>&1)
expect "the same words further along a line are none" 0 $? "^include-what-you-use .* pass" "$out"
"$TK" image >/dev/null
expect "the image takes clippy with the toolchain, iwyu from the distribution and taplo from its image" 0 $? \
	"RUN rustup component add clippy .* iwyu\" .*COPY --from=tamasfe/taplo:0.10.0 --chown=0:0 --chmod=755 /taplo " "$(tr -s '\n\\ ' ' ' <toolkeeper.Dockerfile)"

# --- a project cargo builds ---------------------------------------------------------
# Stand-ins for cargo and rustc record the directory they run in, and rustc
# answers with the version the file `toolchain` there names, as rustup's does.
fresh
mkdir -p bin tools/a
record="echo \"\${PWD##*/}: \${0##*/} \$*\${RUSTDOCFLAGS:+ [\$RUSTDOCFLAGS]}\" >>\"$PWD/calls\""
stand_in bin/cargo "" "$record"
stand_in bin/cargo-audit "cargo-audit 0.23.0" "$record"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "rustc $(cat toolchain)"\n' >bin/rustc
chmod +x bin/rustc
echo 1.70.0 >toolchain
echo 1.89.0 >tools/toolchain
printf '[toolchain]\nchannel = "1.89.0"\n' >tools/rust-toolchain.toml
touch tools/a/lib.rs
git add tools
cat >toolkeeper.toml <<'T'
[tool.cargo-fmt]
dir = "tools"
[tool.clippy]
dir   = "tools"
files = ["*.rs"]
[tool.cargo-test]
dir  = "tools"
args = ["--locked"]
[tool.cargo-doc]
dir = "tools"
[tool.cargo-audit]
version = "0.23.0"
dir     = "tools"
T
expect "cargo: a tool runs in its dir, where its version is asked too, and clippy with files runs once without them" 0 0 \
	'^0 tools: cargo clippy --workspace --all-targets -- -D warnings;$' "$(called run --tool clippy)"
expect "cargo: the tests take the manifest's arguments, and the test programs' after a second --" 0 0 \
	'^0 tools: cargo test --workspace --locked -- --ignored;$' "$(called run --tool cargo-test -- -- --ignored)"
expect "cargo: a -p behind that -- is the test programs' and selects no package" 0 0 \
	'^0 tools: cargo test --workspace --locked -- -p;$' "$(called run --tool cargo-test -- -- -p)"
expect "cargo: a warning of the documentation is an error" 0 0 \
	'^0 tools: cargo doc --workspace --no-deps --config build.rustdocflags=\["-D", "warnings"\];$' "$(called run --tool cargo-doc)"
expect "cargo: where the environment sets RUSTDOCFLAGS, which cargo reads in place of that setting, the flags are added to it" 0 0 \
	'^0 tools: cargo doc --workspace --no-deps --config build.rustdocflags=\["-D", "warnings"\] \[--cfg docsrs -D warnings\];$' "$(RUSTDOCFLAGS='--cfg docsrs' called run --tool cargo-doc)"
expect "cargo: the advisories are those of the lock file in its dir" 0 0 \
	'^0 tools: cargo-audit audit;$' "$(called run --tool cargo-audit)"
expect "cargo: the version is rust-toolchain.toml's, which the manifest does not repeat" 0 $? \
	'^cargo-fmt  *1.89.0 ' "$("$TK" list --tool cargo-fmt)"
echo 1.90.0 >tools/toolchain
expect "cargo: and the installed toolchain is held to it" 0 0 \
	'^2 ;clippy .* UNUSABLE: installed 1.90.0, wanted 1.89.0$' "$(called run --tool clippy);$(grep '^clippy ' out)"
"$TK" image >/dev/null
expect "cargo: the image installs the toolchain the file names, and cargo-audit for the machine it is built for" 0 $? \
	'FROM rust:1.89.0-slim AS rust .*/cargo-audit-aarch64-unknown-linux-gnu-v0.23.0.tgz /archive .* -xOf /tmp/archive "cargo-audit-[$](uname -m)-unknown' "$(tr '\n' ' ' <toolkeeper.Dockerfile)"
printf '[toolchain]\nchannel = "1.89.0"\ncomponents = ["clippy", "llvm-tools-preview"]\n' >tools/rust-toolchain.toml
"$TK" image >/dev/null
expect "cargo: and the components it names, each once beside those the tools need" 0 $? \
	'rustup component add cargo clippy llvm-tools-preview rustfmt && ' "$(tr -s '\n\\ ' ' ' <toolkeeper.Dockerfile)"
printf '[toolchain]\ncomponents = ["--force"]\n' >tools/rust-toolchain.toml
out=$("$TK" list 2>&1)
expect "cargo: one that is no component's name is refused" 2 $? 'tools/rust-toolchain.toml: .--force. is no component' "$out"
printf '[toolchain]\nchannel = "stable"\n' >tools/rust-toolchain.toml
expect "cargo: a channel that is a name gives no version" 0 0 '^cargo-fmt  *any ' "$("$TK" list --tool cargo-fmt)"
printf '[toolchain]\nchannel = 1\n' >tools/rust-toolchain.toml
out=$("$TK" list 2>&1)
expect "cargo: a toolchain file that cannot be read stops the command, and is named" 2 $? 'tools/rust-toolchain.toml: ' "$out"
printf '[toolchain]\nchannel = "1.89.0"\n' >tools/rust-toolchain.toml
printf '[tool.clippy]\nversion = "1.89"\ndir = "tools"\n' >toolkeeper.toml
expect "cargo: a version in the manifest that says less is taken" 0 0 '^clippy  *1.89.0 ' "$("$TK" list)"
printf '[tool.clippy]\nversion = "1.88"\ndir = "tools"\n' >toolkeeper.toml
out=$("$TK" list 2>&1)
expect "cargo: and one that says something else is refused" 2 $? '.version. is 1.88 and rust-toolchain.toml names 1.89.0' "$out"
printf '[tool.clippy]\ndir = "gone"\n' >toolkeeper.toml
expect "cargo: a dir that is not there makes the tool unusable" 0 0 \
	'^2 ;clippy .* UNUSABLE: its .dir. gone is not a directory here$' "$(called run);$(grep '^clippy ' out)"
expect "cargo: and doctor says so" 0 0 '^2 ;clippy .* NO DIRECTORY ' "$(called doctor);$(grep '^clippy ' out)"
for bad in .. /etc ./tools ''; do
	printf '[tool.clippy]\ndir = "%s"\n' "$bad" >toolkeeper.toml
	out=$("$TK" list 2>&1)
	expect "cargo: the dir \`$bad\`, which is not one under the root, is refused" 2 $? '.dir. is a directory under the project root' "$out"
done
for bad in rustfmt upx; do
	printf '[tool.%s]\ndir = "tools"\n' "$bad" >toolkeeper.toml
	out=$("$TK" list 2>&1)
	expect "cargo: so is a dir for $bad, which runs on files or in no run" 2 $? '.dir. is for a tool that runs once' "$out"
done

# --- a reader that has gone, and what the command line refuses -----------------------
fresh
printf 'x  \n' >b.txt
git add b.txt
late() { # <file for the exit status> <command>...: the command writes after its reader has gone
	local status=$1
	shift
	{
		sleep 0.2
		"$@"
		echo $? >"$status"
	} 2>&1 | true
}
late rc "$TK" --help
expect "help written to a reader that has gone is no error" 0 "$(cat rc)"
late rc "$TK" files
expect "nor is a list of files" 0 "$(cat rc)"
rm -f r.json
late rc "$TK" run --tool trailing-whitespace --report r.json
expect "a run nobody reads keeps its exit status and writes its report" 1 "$(cat rc)" '"exit_code": 1, "output_error": null, .*"result": "findings"' "$(tr -s '\n ' ' ' <r.json 2>&1)"
late rc "$TK" builtin trailing-whitespace b.txt
expect "and a built-in check nobody reads keeps its findings' exit status" 1 "$(cat rc)"
# Output that cannot be written is another matter: what toolkeeper had to
# say did not arrive, so the command fails with exit 2 whatever the tools
# found, after finishing and writing its report. /dev/full refuses every
# write.
lost() { # <label> <stream that is lost> <command>...: exit 2, and the report says why beside the tools' own results
	local label=$1 name=$2 rc
	shift 2
	rm -f r.json
	if [ "$name" = "standard output" ]; then "$@" --report r.json 2>/dev/null >/dev/full; else "$@" --report r.json >/dev/null 2>/dev/full; fi
	rc=$?
	expect "$label" 2 $rc "\"exit_code\": 2, \"output_error\": \"could not write to $name: No space left on device.*\"result\": \"${RESULT:-pass}\"" "$(tr -s '\n ' ' ' <r.json 2>&1)"
}
RESULT=findings lost "the same run with standard output full: exit 2, the finding still the tool's result" "standard output" "$TK" run --tool trailing-whitespace
RESULT=findings lost "and with standard error full, where the results table goes" "standard error" "$TK" run --tool trailing-whitespace
lost "a whole-project tool's captured output, standard output full" "standard output" "$TK" run --tool echo
out=$("$TK" --help 2>&1 >/dev/full)
expect "help to a full standard output: exit 2, and the reason" 2 $? "^toolkeeper: could not write to standard output: No space left on device" "$out"
"$TK" builtin trailing-whitespace b.txt >/dev/full 2>/dev/null
expect "a built-in check whose findings cannot be written did not complete" 2 $?
"$TK" image --check 2>/dev/full
expect "a stale image file nobody could be told of: exit 2, not 1" 2 $?
# A diagnostic that cannot be written leaves the exit status as it was.
"$TK" run --nosuch 2>/dev/full
expect "an unknown option with standard error full is still exit 2" 2 $?
"$TK" list --manifest $'\xff' 2>/dev/full
expect "and so is an argument that is not UTF-8" 2 $?
"$TK" run --tool echo --report /dev/full >/dev/null 2>/dev/full
expect "and a report that cannot be written" 2 $?
# The report and the summary are two files, and one that cannot be written
# does not cost the other: the same passing command, three ways.
both() { # <report file> <summary file>: the command's exit status, with its diagnostic in err
	rm -f r.json s.md
	"$TK" run --tool echo --report "$1" --summary "$2" >/dev/null 2>err
}
both r.json s.md
expect "a report and a summary, both written: exit 0, and each says the tool passed" 0 $? \
	'"exit_code": 0, "output_error": null, .*"result": "pass".*| echo | pass |' "$(cat r.json s.md | tr -s '\n ' ' ')"
both r.json /dev/full
expect "a summary that cannot be written: exit 2, and the report says so beside the tool's pass" 2 $? \
	'"exit_code": 2, "output_error": "could not write the summary: /dev/full: No space left on device[^"]*", "stopped": null, .*"result": "pass".*toolkeeper: could not write the summary: /dev/full' "$(cat r.json err | tr -s '\n ' ' ')"
both /dev/full s.md
expect "a report that cannot be written: exit 2, the reason, and the summary still written" 2 $? \
	'| echo | pass | .*toolkeeper: could not write the report: /dev/full: No space left on device' "$(cat s.md err 2>&1 | tr -s '\n ' ' ')"
# One file cannot hold both, however the path to it is written: refused
# before anything runs, so the marker tool leaves no mark, no directory is
# made and what a file held stays. Each name of a path is resolved by the
# system as the write would reach it, links and `..` included, also after
# `..` has left a directory that is not there yet; a name not there yet is
# taken as written. A hard link, or a link to a file not there yet, is not
# seen as the other.
printf '[tool.mark]\nrun = ["touch", "ran"]\n' >mark.toml
mkdir -p normal/deep
ln -s normal/deep link
ln -s loop loop
outputs() { # <report file> <summary file>: the command's exit status, with its diagnostic in err
	rm -rf ran made missing absent.json s.md normal/r.json normal/deep/new.file
	printf 'kept\n' >r.json
	printf 'kept\n' >normal/deep/sub.file
	"$TK" run --manifest mark.toml --report "$1" --summary "$2" >/dev/null 2>err
}
shared() { # <report file> <summary file>
	outputs "$1" "$2"
	expect "one file as the report ($1) and the summary ($2) is refused before anything runs" 2 $? \
		'^toolkeeper: --report and --summary name the same file left= r.json=kept sub.file=kept$' \
		"$(cat err) left=$(for f in ran made missing absent.json normal/deep/new.file; do [ -e "$f" ] && printf '%s ' "$f"; done) r.json=$(cat r.json) sub.file=$(cat normal/deep/sub.file)"
}
shared r.json r.json
shared r.json ./r.json
shared r.json normal/../r.json
shared normal/../r.json r.json
shared absent.json normal/../absent.json
shared made/r.json made/../made/r.json
shared normal/r.json link/../r.json
shared normal/deep/sub.file missing/../link/sub.file
shared missing/../link/sub.file normal/deep/sub.file
shared normal/deep/new.file missing/../link/new.file
shared missing/../link/new.file normal/deep/new.file
apart() { # <report file> <summary file>
	outputs "$1" "$2"
	expect "two files, the report ($1) and the summary ($2): the tool runs and each is written" 0 $? \
		'^ran { "schema": 1, .*"result": "pass".*| mark | pass |' "$([ -e ran ] && echo ran) $(cat "$1" "$2" | tr -s '\n ' ' ')"
}
apart r.json normal/../s.md
apart r.json link/../r.json
apart made/r.json made/s.md
outputs r.json missing/../link/../r.json
expect "a link followed after a missing directory, then left: the summary is normal/r.json, beside the report" 0 $? \
	'^ran { "schema": 1, .*"result": "pass".* } ### toolkeeper: .*| mark | pass |' "$([ -e ran ] && echo ran) $(cat r.json normal/r.json | tr -s '\n ' ' ')"
# A path the system cannot look up is not a missing one: nothing is said of
# where it leads, the tool runs, and the write gives the system's reason.
outputs r.json loop/../r.json
expect "a path that cannot be looked up is not called the report's file: its write fails, the report is written" 2 $? \
	'^ran "output_error": "could not write the summary: loop/../r.json: Too many levels of symbolic links' \
	"$([ -e ran ] && echo ran) $(grep -o '"output_error": "[^"]*' r.json)"
# `..` is taken only where the system takes it. After a file, a link that
# leads nowhere or a directory that may not be searched, the path is one the
# write cannot reach, not another spelling of the file beside it: the tool
# runs, the other output is written and the write gives the reason.
: >plain
ln -s nowhere dangling
unreached() { # <path that cannot be reached> <the reason given>
	outputs r.json "$1"
	expect "a summary that cannot be reached ($1) is not the report's file: the tool runs and the report says why" 2 $? \
		"^ran \"output_error\": \"could not write the summary: $1: $2.*\"result\": \"pass\"" \
		"$([ -e ran ] && echo ran) $(tr -s '\n ' ' ' <r.json | grep -o '"output_error": .*')"
	outputs "$1" r.json
	expect "a report that cannot be reached ($1) is not the summary's file: the tool runs and the summary holds its result" 2 $? \
		"^ran kept .*| mark | pass | .*toolkeeper: could not write the report: $1: $2" \
		"$([ -e ran ] && echo ran) $(cat r.json err | tr -s '\n ' ' ')"
}
unreached plain/../r.json 'Not a directory'
unreached missing/../plain/../r.json 'File exists'
unreached dangling/../r.json 'File exists'
mkdir locked
chmod 000 locked
unreached locked/../r.json 'Permission denied'
chmod 755 locked
out=$("$TK" list --manifest $'\xff' 2>&1)
expect "an argument that is not UTF-8 is refused" 2 $? "^toolkeeper: an argument is not UTF-8" "$out"
out=$("$TK" list --manifest / 2>&1)
expect "a manifest that is a directory is refused" 2 $? "^toolkeeper: /: Is a directory" "$out"
mkdir -p "$W/plain"
out=$(GIT_CEILING_DIRECTORIES=$W "$TK" files --root "$W/plain" 2>&1)
expect "git's own reason is shown when it fails" 2 $? "git ls-files failed in .*: fatal: not a git repository" "$out"
out=$(GIT_CEILING_DIRECTORIES=$W "$TK" files --root "$W/plain" --staged 2>&1)
expect "and for the staged files too, in one line and not as git's usage text" 2 $? "^1 toolkeeper: git rev-parse failed in .*: fatal: not a git repository" "$(printf '%s\n' "$out" | wc -l) $out"
# A Python tool's script names its interpreter on its first line, and that
# is what is asked the package's version: here a stand-in that answers.
mkdir pybin
cat >pybin/fakepy <<'T'
#!/bin/sh
[ "$1" = -c ] && echo 5.0.0
exit 0
T
printf '#!/usr/bin/env fakepy\n' >pybin/check-json
chmod +x pybin/fakepy pybin/check-json
printf '[tool.check-json]\nversion = "5.0.0"\n' >py.toml
out=$(PATH="$PWD/pybin:$PATH" "$TK" doctor --manifest py.toml 2>&1)
expect "a Python tool's version is asked of the interpreter its script names through env" 0 $? "found 5.0.0 .* ok " "$out"
# The keys that choose a project tool's files, arguments, fix mode and
# executable, and the files a project names for every tool.
fresh
printf 'b\n' >b.txt
printf 'skip.txt\n' >.gitignore
printf 's\n' >skip.txt
printf 'c\n' >c.txt
cat >keys.toml <<'T'
include = ["*.txt"]
exclude = ["c.txt"]

[tool.x]
run     = ["sh", "-c", "exit 1", "sh", "{files}"]
fix     = ["-c", "echo \"$@\" >fixed.log", "sh", "{files}"]
files   = ["*.txt"]
exclude = ["b.txt"]

[tool.y]
run  = ["no-such-program", "-c", "echo \"$@\" >args.log", "sh"]
bin  = "sh"
args = ["added"]

[tool.z]
run   = ["true", "{files}"]
files = ["*"]
T
expect "a tool's exclude keeps a file from it" 0 0 '^x	a.txt$' "$("$TK" files --manifest keys.toml --tool x | tr '\n' ' ' | sed 's/ $//')"
expect "the project's include and exclude, and what git ignores, keep files from every tool" 0 0 '^z	a.txt z	b.txt$' "$("$TK" files --manifest keys.toml --tool z | tr '\n' ' ' | sed 's/ $//')"
"$TK" run --manifest keys.toml --tool x >/dev/null 2>&1
expect "without --fix the tool's run is what runs" 1 $?
"$TK" run --manifest keys.toml --tool x --fix >/dev/null 2>&1
expect "with --fix its fix arguments replace run's, after the same executable" 0 $? '^a.txt$' "$(cat fixed.log 2>&1)"
"$TK" run --manifest keys.toml --tool y >/dev/null 2>&1
expect "bin is the executable, in place of run's first word, and args are added to its arguments" 0 $? '^added$' "$(cat args.log 2>&1)"

# --- the CMake module's toolkeeper_init() ------------------------------------------------
# A project that includes the module, with the toolkeeper under test in
# place of one cargo would build. It is configured from another directory
# than its own, as a build started by an editor or a script is.
fresh
cat >CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.24)
project(p NONE)
include("$EXAMPLES/../cmake/Toolkeeper.cmake")
toolkeeper_init(MANIFEST toolkeeper.toml PREFIX tk-)
T
out=$(cd "$W" && cmake -S repo -B repo/build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1 && cmake --build repo/build --target tk-echo 2>&1)
expect "init: a relative MANIFEST is taken from the directory of the call, and a target runs its tool" 0 $? "^args:0$" "$out"
# A word that is no keyword, and a keyword with nothing or an empty text
# after it, are the caller's mistake, and no default is taken in their place.
for call in 'MANIFST toolkeeper.toml' 'MANIFEST toolkeeper.toml PREFIX' 'MANIFEST toolkeeper.toml PREFIX ""' 'MANIFEST ""'; do
	sed -i "s/^toolkeeper_init(.*/toolkeeper_init($call)/" CMakeLists.txt
	out=$(cmake -S . -B refused -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
	expect "init: \`$call\` is refused when configuring" 1 $? \
		"toolkeeper: toolkeeper_init(${call%\"\"}): .*[.] Usage: toolkeeper_init(\[MANIFEST <file>] \[PREFIX <text>] \[NO_TARGETS])" "$(printf '%s' "$out" | tr -s '\n ' ' ')"
done
# A project whose own entry calls toolkeeper for its checks has a second
# name for each in the targets: NO_TARGETS makes none, and the functions of
# the module are told where toolkeeper and the tools are as they are with
# them.
sed -i 's/^toolkeeper_init(.*/toolkeeper_init(NO_TARGETS)\nget_property(_command GLOBAL PROPERTY TOOLKEEPER_COMMAND)\nmessage(STATUS "command: ${_command}")/' CMakeLists.txt
out=$(cmake -S . -B bare -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
expect "init: NO_TARGETS says that it makes no target" 0 $? "^-- toolkeeper: tools, and no targets, from $PWD/toolkeeper.toml$" "$out"
expect "and the module's functions are told where toolkeeper is" 0 0 "^-- command: $TK$" "$out"
expect "and the build has no target of a tool, a tier or the doctor" 0 0 '^0$' "$(cmake --build bare --target help 2>&1 | grep -c -e 'check-' -e 'tk-')"
sed -i 's/^toolkeeper_init(.*/toolkeeper_init(NO_TARGETS PREFIX tk-)/' CMakeLists.txt
out=$(cmake -S . -B refused -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
expect "init: PREFIX beside NO_TARGETS is refused when configuring" 1 $? \
	"toolkeeper: toolkeeper_init() is given PREFIX, which names targets, and NO_TARGETS, which makes none" "$(printf '%s' "$out" | tr -s '\n ' ' ')"
sed -i '/^get_property(_command/d; /^message(STATUS "command/d' CMakeLists.txt
# A project built inside another, as a dependency is: its call makes no
# targets and reads no manifest, so the build's are the top-level project's.
mkdir dep
printf '[tool.inner]\nrun = "true"\n' >dep/toolkeeper.toml
printf 'cmake_minimum_required(VERSION 3.24)\nproject(dep NONE)\ninclude("%s/../cmake/Toolkeeper.cmake")\ntoolkeeper_init()\n' "$EXAMPLES" >dep/CMakeLists.txt
sed -i 's/^toolkeeper_init(.*/toolkeeper_init()\nadd_subdirectory(dep)/' CMakeLists.txt
out=$(cmake -S . -B inside -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
expect "init: called by a project inside another it does nothing, and says so" 0 $? "^-- toolkeeper: no targets for dep, which is not the top-level project$" "$out"
out=$(cmake --build inside --target check-echo 2>&1)
expect "and the build's targets are the top-level project's, from its manifest" 0 $? "^args:0$" "$out"

# --- the README's CMake project ------------------------------------------------------------
# It is the example's own text, and every tool its build calls is called:
# stand-ins on a path ahead of the others record their names. The one for
# ccache runs the compiler it is given.
fresh
cp -r "$EXAMPLES/cmake_demo" demo
mkdir bin
for tool in clang-tidy-21 doxygen llvm-profdata-21 llvm-cov-21 upx; do
	stand_in "bin/$tool" 21.1.0 "echo $tool >>\"$PWD/calls\""
done
stand_in bin/ccache 4.9.1 "echo ccache >>\"$PWD/calls\"; exec \"\$@\""
awk '/^cmake_minimum_required/ { on = 1 } on' demo/CMakeLists.txt >example
awk '/^A whole project/ { near = 1 } near && /^```$/ && on { exit } on; near && /^```cmake$/ { on = 1 }' "$README" >shown
expect "README: the CMake section shows the example project as it is" 0 "$(code cmp example shown)"
"$TK" cmake --package package >/dev/null
cat >build.sh <<'S'
cmake -S demo -B build -DCMAKE_BUILD_TYPE=Release -DToolkeeper_DIR="$PWD/package" &&
	cmake --build build && cmake --build build --target docs && ctest --test-dir build
S
out=$(PATH="$PWD/bin:$PATH" sh -e build.sh 2>&1)
expect "README: it builds and its test passes, and its build calls the cache, clang-tidy, UPX and Doxygen" 0 $? \
	'^ccache clang-tidy-21 doxygen upx $' "$(sort -u calls | tr '\n' ' ')"

# --- the CMake package find_package(Toolkeeper) reads ----------------------------------
# The package is written by the executable it then names: here a copy of
# toolkeeper under a prefix of its own, as an image holds it. CMake searches
# the prefix of each bin directory on PATH for a package.
place package
mkdir -p opt/bin project
cp "$TK" opt/bin/toolkeeper
out=$(opt/bin/toolkeeper cmake --package opt/lib/cmake/Toolkeeper 2>&1)
rc=$?
parts=(Toolkeeper ToolkeeperUpx ToolkeeperCcache ToolkeeperClangTidy ToolkeeperSanitizers ToolkeeperCoverage ToolkeeperDoxygen)
want="wrote opt/lib/cmake/Toolkeeper/ToolkeeperConfig.cmake wrote opt/lib/cmake/Toolkeeper/ToolkeeperConfigVersion.cmake"
for part in "${parts[@]}"; do
	want="$want wrote opt/lib/cmake/Toolkeeper/$part.cmake"
done
expect "package: cmake --package writes the configuration, its version and the module's files, where no manifest is" 0 $rc \
	"^$want\$" "$(printf '%s' "$out" | tr '\n' ' ')"
same=0
for part in "${parts[@]}"; do
	cmp -s "opt/lib/cmake/Toolkeeper/$part.cmake" "$EXAMPLES/../cmake/$part.cmake" || same=1
done
expect "package: the module's files among them are the ones of this source" 0 "$same"
expect "package: and every file of this source's module is among them" \
	"$(find "$EXAMPLES/../cmake" -name 'Toolkeeper*.cmake' | wc -l)" "${#parts[@]}"
for more in "--prefix x-" "--manifest toolkeeper.toml" "--root ."; do
	read -r -a words <<<"$more"
	out=$(opt/bin/toolkeeper cmake --package out "${words[@]}" 2>&1)
	expect "package: --package beside $more is refused, and nothing is written" 2 $? \
		'^toolkeeper: --package reads no manifest and writes no fragment; give it alone$' "$out$(ls out 2>/dev/null)"
done
out=$(opt/bin/toolkeeper make --package out 2>&1)
expect "package: the make fragment has none" 2 $? '^toolkeeper: --package does not apply to .make., but to .[a-z]' "$out"
printf '[tool.quick]\nrun = "true"\n' >project/toolkeeper.toml
package_project() { # <what follows the package name in find_package()>
	cat >project/CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.24)
project(p NONE)
find_package(Toolkeeper $1)
toolkeeper_init()
T
}
# The text ends with the executable the build's cache names.
package_configure() { # <cmake option>...: configure in a new build directory, the package's bin directory on PATH
	local log rc
	rm -rf build
	log=$(PATH="$P/opt/bin:$PATH" cmake -S project -B build "$@" 2>&1)
	rc=$?
	printf '%s\nexecutable=%s\n' "$(printf '%s' "$log" | tr -s '\n ' ' ')" "$(sed -n 's/^TOOLKEEPER_EXECUTABLE:FILEPATH=//p' build/CMakeCache.txt 2>/dev/null)"
	return $rc
}
{
	printf 'cmake_minimum_required(VERSION 3.24)\nproject(p NONE)\n'
	awk '/^find_package\(Toolkeeper REQUIRED\)$/ { on = 1 } on; on && /^toolkeeper_init\(\)$/ { exit }' "$README"
} >project/CMakeLists.txt
out=$(package_configure)
expect "package: the README's lines find it by the bin directory on PATH, and the targets call the executable that wrote it" 0 $? "^executable=$P/opt/bin/toolkeeper$" "$out"
out=$(cmake --build build --target check-quick 2>&1)
expect "package: and a target of the manifest runs" 0 $? '^quick .* pass$' "$out"
out=$(package_configure -DTOOLKEEPER_EXECUTABLE="$TK")
expect "package: an executable the build names is kept" 0 $? "^executable=$TK$" "$out"
package_project "0.1 REQUIRED"
out=$(package_configure)
expect "package: a project that asks for an earlier version is given this one" 0 $? "^executable=$P/opt/bin/toolkeeper$" "$out"
package_project "$("$TK" --version | cut -d' ' -f2) EXACT REQUIRED"
out=$(package_configure)
expect "package: so is one that asks for exactly this version" 0 $? "^executable=$P/opt/bin/toolkeeper$" "$out"
package_project "999 REQUIRED"
out=$(package_configure)
expect "package: one that asks for a later version is refused, in CMake's words" 1 $? 'ToolkeeperConfig.cmake, version: [0-9.]* ' "$out"
# A toolchain file that looks for packages under its sysroot alone sees
# none on the machine that builds: the package is asked for past it.
printf 'set(CMAKE_FIND_ROOT_PATH "%s/sysroot")\nset(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)\n' "$P" >cross.cmake
package_project REQUIRED
out=$(package_configure -DCMAKE_TOOLCHAIN_FILE="$P/cross.cmake")
expect "setup: with a toolchain file that searches its sysroot only, the package is not found" 1 $? 'Could not find a package configuration file provided by "Toolkeeper"' "$out"
package_project "REQUIRED NO_CMAKE_FIND_ROOT_PATH"
out=$(package_configure -DCMAKE_TOOLCHAIN_FILE="$P/cross.cmake")
expect "package: and with NO_CMAKE_FIND_ROOT_PATH it is" 0 $? "^executable=$P/opt/bin/toolkeeper$" "$out"

# --- the CMake module's toolkeeper_upx(), with a stand-in for UPX ----------------------
# A C project that includes the module and calls toolkeeper_init() is
# configured and built with the default generator, and its manifest names
# the stand-in as its UPX. The stand-in marks the file it is given, or with
# -o a copy that must not be there yet, as UPX does, records its arguments
# beside itself, declines with UPX's status 2 while a file named refuse is
# beside it, and fails with 1 beside one named fail: the text of a case ends
# with every call made so far and whether the executable holds the mark.
place upx
cat >upx <<'S'
#!/bin/sh
printf '%s\n' "$*" >>"$0.calls"
[ -e "$0.refuse" ] && exit 2
[ -e "$0.fail" ] && exit 1
for file; do
	[ "$last" = -o ] && out=$file
	last=$file
done
if [ -n "$out" ]; then
	[ ! -e "$out" ] && cp "$file" "$out" || exit 1
	file=$out
fi
printf '\npacked\n' >>"$file"
S
chmod +x upx
printf 'int main(void) { return 0; }\n' >app.c
printf '[tool.upx]\nbin = "%s/upx"\n' "$P" >toolkeeper.toml
upx_project() { # <the call under test>
	cat >CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.24)
project(p C)
include("$EXAMPLES/../cmake/Toolkeeper.cmake")
toolkeeper_init()
add_executable(app app.c)
add_executable(ext IMPORTED)
add_library(lib STATIC app.c)
add_library(shared SHARED app.c)
add_library(plug MODULE app.c)
$1
T
}
upx_build() { # <cmake option>...: configure and build
	local log rc
	log=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" "$@" 2>&1 && cmake --build build 2>&1)
	rc=$?
	printf '%s\ncalls=%s packed=%s\n' "$log" "$(tr '\n' ' ' 2>/dev/null <upx.calls)" "$(grep -a -c '^packed$' build/app 2>/dev/null)"
	return $rc
}
upx_project 'toolkeeper_upx(app)'
out=$(upx_build)
expect "upx: the executable is linked and packed in place, by the UPX the manifest names" 0 $? "^calls=$P/build/app  packed=1$" "$out"
out=$(upx_build)
expect "upx: a build with nothing to link does not pack again" 0 $? "^calls=$P/build/app  packed=1$" "$out"
printf 'args = ["-q"]\n' >>toolkeeper.toml
upx_project 'toolkeeper_upx(app ARGS --best --lzma)'
rm upx.calls
out=$(upx_build)
expect "upx: the manifest's args go to UPX, then ARGS, ahead of the file" 0 $? "^calls=-q --best --lzma $P/build/app  packed=1$" "$out"
sed -i 's/^args = .*/args = ["-q", "-1"]/' toolkeeper.toml
: >upx.calls
out=$(upx_build)
expect "upx: other args in the manifest, and the file is linked and packed in place again" 0 $? "^calls=-q -1 --best --lzma $P/build/app  packed=1$" "$out"
sed -i 's/^args = .*/args = ["-q"]/' toolkeeper.toml
upx_project 'toolkeeper_upx(app OUTPUT packed/app.upx)'
: >upx.calls
out=$(upx_build)
expect "upx: OUTPUT takes the packed file, in a directory made for it, and the executable is left as linked" 0 $? \
	"^calls=-q -o $P/build/packed/app.upx $P/build/app  packed=0 1$" "$out $(grep -a -c '^packed$' build/packed/app.upx)"
printf 'int main(void) { return 1; }\n' >app.c
out=$(upx_build)
expect "upx: the next link replaces the packed file" 0 $? " packed=0 1$" "$out $(grep -a -c '^packed$' build/packed/app.upx)"
# The packed copy is a file of the build's: what the next build does to it
# follows from what changed, and the executable is linked for none of these.
upx_copy() { # build, then say whether it linked, UPX's calls and the copy's mark
	local log
	: >upx.calls
	log=$(upx_build)
	printf 'linked=%s %s copy=%s\n' "$(printf '%s\n' "$log" | grep -c 'Linking')" "$(printf '%s\n' "$log" | tail -n 1)" \
		"$(grep -a -c '^packed$' build/packed/app.upx 2>/dev/null)"
}
expect "upx: a build with nothing new neither links nor packs the copy again" 0 0 "^linked=0 calls= packed=0 copy=1$" "$(upx_copy)"
expect "upx: the copy is the one file of the build directory that is named as UPX's" 0 0 '^build/packed/app.upx$' "$(find build -name '*.upx' | tr '\n' ' ' | sed 's/ $//')"
rm build/packed/app.upx
expect "upx: the copy alone removed is packed again" 0 0 "^linked=0 calls=-q -o $P/build/packed/app.upx $P/build/app  packed=0 copy=1$" "$(upx_copy)"
sed -i 's/^args = .*/args = ["-q", "-1"]/' toolkeeper.toml
expect "upx: other args in the manifest pack the copy again" 0 0 "^linked=0 calls=-q -1 -o $P/build/packed/app.upx $P/build/app  packed=0 copy=1$" "$(upx_copy)"
sed -i 's/^args = .*/args = ["-q"]/' toolkeeper.toml
upx_project 'toolkeeper_upx(app OUTPUT packed/app.upx ARGS --lzma)'
expect "upx: and so do other ARGS" 0 0 "^linked=0 calls=-q --lzma -o $P/build/packed/app.upx $P/build/app  packed=0 copy=1$" "$(upx_copy)"
upx_project 'toolkeeper_upx(app OUTPUT packed/app.upx ARGS --lzma ALLOW_UNPACKED)'
expect "upx: and ALLOW_UNPACKED, which says what a copy may be" 0 0 "^linked=0 calls=-q --lzma -o $P/build/packed/app.upx $P/build/app  packed=0 copy=1$" "$(upx_copy)"
upx_project 'toolkeeper_upx(app OUTPUT packed/app.upx)'
upx_copy >/dev/null
out=$(cmake --build build --target clean 2>&1)
expect "upx: the build's clean removes the packed file" 0 $? "^left=$" "$(printf '%s\nleft=%s' "$out" "$(ls build/packed 2>&1)")"
# A rule of the project's that reads the packed file, as one that bundles
# it does, depends on it by its name: the build knows the pack makes it.
upx_project 'toolkeeper_upx(app OUTPUT packed/app.upx)
add_custom_command(OUTPUT bundle.txt DEPENDS packed/app.upx COMMAND cp packed/app.upx bundle.txt VERBATIM)
add_custom_target(bundle DEPENDS bundle.txt)'
rm -rf build
out=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1 && cmake --build build --target bundle 2>&1)
expect "upx: a rule that depends on the packed file is built after the pack, which the build knows makes it" 0 $? '^1$' \
	"$(grep -a -c '^packed$' build/bundle.txt 2>/dev/null)"
mkdir below
printf 'add_executable(tool ../app.c)\ntoolkeeper_upx(tool OUTPUT packed/tool.upx)\n' >below/CMakeLists.txt
upx_project 'add_subdirectory(below)'
rm -rf build
out=$(upx_build)
expect "upx: OUTPUT in a directory below the project's is taken from that directory's own binary directory" 0 $? '^1$' \
	"$(grep -a -c '^packed$' build/below/packed/tool.upx 2>/dev/null)"
rm -r below
# The copy's path may differ by configuration, and by nothing else that is
# known only once the build files are written.
upx_project 'toolkeeper_upx(app OUTPUT "$<CONFIG>/app.upx")'
out=$(upx_build -DCMAKE_BUILD_TYPE=Release)
expect "upx: OUTPUT may name the configuration" 0 $? '^1$' "$(grep -a -c '^packed$' build/Release/app.upx)"
out=$(cmake --build build --target clean 2>&1)
expect "upx: and the build's clean removes that file too" 0 $? "^left=$" "left=$(ls build/Release 2>&1)"
# One build directory, configured for a build that packs and then for one
# that does not: the copy of the first is not left to be taken for the
# second's.
upx_project 'toolkeeper_upx(app OUTPUT packed/app.upx CONFIGURATIONS Release)'
rm -rf build upx.calls
out=$(upx_build -DCMAKE_BUILD_TYPE=Release)
expect "upx: a copy is packed in a configuration named" 0 $? '^1$' "$(grep -a -c '^packed$' build/packed/app.upx)"
out=$(upx_build -DCMAKE_BUILD_TYPE=Debug)
expect "upx: and is gone once the build directory has a configuration that does not pack" 0 $? '^left=$' "left=$(ls build/packed 2>&1)"
out=$(upx_build -DCMAKE_BUILD_TYPE=Debug)
expect "upx: whose next build links nothing" 0 $? '^0$' "$(printf '%s\n' "$out" | grep -c 'Linking')"
# A build directory of several configurations, which Ninja can write: a
# copy for each, by a path of its own.
if [ "${CMAKE_GENERATOR:-}" = Ninja ]; then
	upx_many() { # <configuration>: build it, then say UPX's calls and the copies there are
		: >upx.calls
		cmake --build build --config "$1" >/dev/null 2>&1
		printf 'rc=%s calls=%s copies=%s\n' $? "$(tr '\n' ' ' <upx.calls)" "$(cd build && find packed -type f 2>/dev/null | sort | tr '\n' ' ')"
	}
	upx_project 'toolkeeper_upx(app OUTPUT "packed/$<CONFIG>/app.upx")'
	rm -rf build
	cmake -G "Ninja Multi-Config" -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" >/dev/null 2>&1
	expect "upx: of several configurations the one built has its copy" 0 $? \
		"^rc=0 calls=-q -o $P/build/packed/Release/app.upx $P/build/Release/app  copies=packed/Release/app.upx $" "$(upx_many Release)"
	expect "upx: and the next one built has its own beside it" 0 0 \
		"^rc=0 calls=-q -o $P/build/packed/Debug/app.upx $P/build/Debug/app  copies=packed/Debug/app.upx packed/Release/app.upx $" "$(upx_many Debug)"
	rm build/packed/Release/app.upx
	expect "upx: a copy removed is packed again by a build of its configuration" 0 0 \
		"^rc=0 calls=-q -o $P/build/packed/Release/app.upx $P/build/Release/app  copies=packed/Debug/app.upx packed/Release/app.upx $" "$(upx_many Release)"
	upx_project 'toolkeeper_upx(app CONFIGURATIONS Release)'
	rm -rf build
	cmake -G "Ninja Multi-Config" -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" >/dev/null 2>&1
	expect "upx: packing in place takes CONFIGURATIONS there: a configuration not named is not packed" 0 $? \
		"^rc=0 calls= copies= 0$" "$(upx_many Debug) $(grep -a -c '^packed$' build/Debug/app)"
	expect "upx: and one named is" 0 0 "^rc=0 calls=-q $P/build/Release/app  copies= 1$" "$(upx_many Release) $(grep -a -c '^packed$' build/Release/app)"
	for call in 'toolkeeper_upx(app OUTPUT packed/app.upx)' 'toolkeeper_upx(app OUTPUT "packed/$<CONFIG>/app.upx" CONFIGURATIONS Release)'; do
		upx_project "$call"
		rm -rf build
		out=$(cmake -G "Ninja Multi-Config" -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
		expect "upx: several configurations keep a copy for each: $call is refused" 1 $? \
			'this build directory has several configurations and keeps a copy for each, so the path holds $<CONFIG> and CONFIGURATIONS is left out' \
			"$(printf '%s' "$out" | tr -s '\n ' ' ')"
	done
	rm -rf build
fi
upx_project 'toolkeeper_upx(app CONFIGURATIONS Release MinSizeRel)'
rm -rf build upx.calls
out=$(upx_build -DCMAKE_BUILD_TYPE=Debug)
expect "upx: with CONFIGURATIONS a build of another configuration links and does not pack" 0 $? "^calls= packed=0$" "$out"
out=$(upx_build -DCMAKE_BUILD_TYPE=MinSizeRel)
expect "upx: and a build of one of those named packs" 0 $? "^calls=-q $P/build/app  packed=1$" "$out"
upx_project 'toolkeeper_upx(app CONFIGURATIONS Release ARGS "--note=a>b")'
rm -rf build upx.calls
out=$(upx_build -DCMAKE_BUILD_TYPE=Release)
expect "upx: with CONFIGURATIONS an argument that holds a > reaches UPX whole" 0 $? "^calls=-q --note=a>b $P/build/app  packed=1$" "$out"
rm -rf build upx.calls
out=$(upx_build -DCMAKE_BUILD_TYPE=Debug)
expect "upx: and the build of another configuration has no step for it" 0 $? "^calls= packed=0$" "$out"
upx_project 'toolkeeper_upx(shared)'
rm -rf build upx.calls
out=$(upx_build)
expect "upx: a shared library is packed as an executable is" 0 $? "^calls=-q $P/build/libshared.so  packed=0$" "$out"
upx_project 'toolkeeper_upx(plug)'
rm -rf build upx.calls
out=$(upx_build)
expect "upx: and so is a module library, which a program loads as it runs" 0 $? "^calls=-q $P/build/libplug.so  packed=0$" "$out"
# A file UPX does not pack: too small, packed already, or of a kind it does
# not know.
touch upx.refuse
upx_project 'toolkeeper_upx(app)'
rm -rf build
out=$(upx_build)
expect "upx: a file UPX does not pack fails the build" 1 "$(($? != 0))" "^toolkeeper: UPX did not pack $P/build/app$" "$out"
upx_project 'toolkeeper_upx(app ALLOW_UNPACKED)'
out=$(upx_build)
expect "upx: with ALLOW_UNPACKED the build says so and goes on, and the file stays as it was" 0 $? \
	"^toolkeeper: UPX did not pack $P/build/app: it stays as it was$" "$out"
upx_project 'toolkeeper_upx(app OUTPUT packed/app.upx ALLOW_UNPACKED)'
out=$(upx_build)
expect "upx: and OUTPUT becomes a copy of it, which is named as not packed" 0 "$(code cmp build/app build/packed/app.upx)" \
	"^toolkeeper: UPX did not pack $P/build/app: $P/build/packed/app.upx is a copy that is not packed$" "$out"
rm upx.refuse
# A UPX that fails, as on an option it does not know, is not a file it
# declines: the build fails whatever is allowed, and keeps no copy.
touch upx.fail
printf 'int main(void) { return 2; }\n' >app.c
out=$(upx_build)
expect "upx: ALLOW_UNPACKED does not pass a UPX that fails" 1 "$(($? != 0))" "^toolkeeper: UPX failed on $P/build/app .exit status: 1.$" "$out"
expect "upx: and the build keeps no copy of that file" 0 0 '^left=$' "left=$(ls build/packed 2>&1)"
rm upx.fail
out=$(upx_build)
expect "upx: so the next build packs it" 0 $? ' packed=0 1$' "$out $(grep -a -c '^packed$' build/packed/app.upx)"
# The command the function's build step is, given by hand: what it refuses
# before UPX is started, and what it exits with.
out=$("$TK" upx 2>&1)
expect "upx: the command takes one file, and says so when it is given none" 2 $? '^toolkeeper: upx takes one file: give one --input$' "$out"
out=$("$TK" upx --input app.c --input upx 2>&1)
expect "upx: or two" 2 $? '^toolkeeper: upx takes one file: give one --input$' "$out"
out=$("$TK" upx --input nosuch 2>&1)
expect "upx: an input that is no file is refused" 2 $? "^toolkeeper: --input $P/nosuch: not a file$" "$out"
printf 'whole\n' >file
ln -s file link
: >upx.calls
for same in file ./file build/../file link; do
	out=$("$TK" upx --input file --output "$same" 2>&1)
	expect "upx: the output $same is the input, which is refused and left whole" 2 $? \
		'^toolkeeper: --output names the input; leave it out to write in place whole$' "$(printf '%s' "$out" | tr '\n' ' ') $(cat file)"
done
expect "upx: and UPX was started for none of them" 0 0 '^0$' "$(wc -c <upx.calls)"
touch upx.refuse
"$TK" upx --input file >/dev/null 2>&1
expect "upx: a file UPX does not pack is exit status 1, a finding and no error of the call" 1 $?
"$TK" upx --input file --allow-unpacked >/dev/null 2>&1
expect "upx: and 0 with --allow-unpacked" 0 $?
out=$("$TK" upx --unpack --input file 2>&1)
expect "upx: a file UPX does not unpack is exit status 1, and the message says so" 1 $? "^toolkeeper: UPX did not unpack $P/file$" "$out"
out=$("$TK" upx --test --input file 2>&1)
expect "upx: so is one that fails its test" 1 $? "^toolkeeper: $P/file does not pass UPX's test of a packed file$" "$out"
for how in unpack test; do
	out=$("$TK" upx "--$how" --input file --allow-unpacked 2>&1)
	expect "upx: --allow-unpacked, which would pass it, is refused with --$how" 2 $? \
		'^toolkeeper: --allow-unpacked is for packing: not with --unpack or --test$' "$out"
done
rm upx.refuse
touch upx.fail
out=$("$TK" upx --input file --output out/file --allow-unpacked 2>&1)
expect "upx: a UPX that fails is exit status 1 whatever is allowed, and no output is left" 1 $? \
	"^toolkeeper: UPX failed on $P/file .exit status: 1. left=$" "$(printf '%s' "$out" | tr '\n' ' ') left=$(ls out 2>&1)"
rm -r upx.fail out
: >upx.calls
"$TK" upx --unpack --input file --output back/file -- -k >/dev/null 2>&1
expect "upx: --unpack has UPX unpack into the output, in a directory made for it" 0 $? "^-q -k -d -o $P/back/file $P/file$" "$(cat upx.calls)"
: >upx.calls
"$TK" upx --unpack --input back/file >/dev/null 2>&1
expect "upx: or in place" 0 $? "^-q -d $P/back/file$" "$(cat upx.calls)"
: >upx.calls
"$TK" upx --test --input file >/dev/null 2>&1
expect "upx: --test has UPX test the file" 0 $? "^-q -t $P/file$" "$(cat upx.calls)"
: >upx.calls
out=$("$TK" upx --test --input file --output back/file 2>&1)
expect "upx: and is refused an output, which it would not write" 2 $? '^toolkeeper: --test writes nothing: give no --output$' "$out"
out=$("$TK" upx --test --unpack --input file 2>&1)
expect "upx: one call unpacks or tests, not both" 2 $? '^toolkeeper: give one of --unpack and --test$' "$out"
expect "upx: and UPX was started for neither" 0 0 '^0$' "$(wc -c <upx.calls)"
rm -r back file link
mkdir old
stand_in old/upx "upx 4.2.2" "exit 0"
printf '[tool.upx]\nbin = "%s/old/upx"\nversion = "5"\n' "$P" >old.toml
out=$("$TK" upx --manifest old.toml --input app.c 2>&1)
expect "upx: a UPX at another version than the manifest wants packs nothing" 2 $? '^toolkeeper: upx: installed 4.2.2, wanted 5$' "$out"
printf '[tool.quick]\nrun = "true"\n' >old.toml
out=$("$TK" upx --manifest old.toml --input app.c 2>&1)
expect "upx: and a manifest that names no UPX has none to pack with" 2 $? '^toolkeeper: the manifest has no .tool.upx.$' "$out"
rm -r old old.toml
upx_refused() { # <label> <reason pattern> <the call under test>
	upx_project "$3"
	unconfigured "upx: $1" "$2"
}
upx_refused "a static library is refused" "toolkeeper: lib is not an executable or a shared or module library this project builds" 'toolkeeper_upx(lib)'
upx_refused "an imported executable is refused" "toolkeeper: ext is not an executable or a shared or module library this project builds" 'toolkeeper_upx(ext)'
upx_refused "a name that is no target is refused" "toolkeeper: toolkeeper_upx(nosuch) names no target" 'toolkeeper_upx(nosuch)'
upx_refused "a word that is neither the target nor after a keyword is refused" "toolkeeper_upx(app --best): no keyword takes --best[.] Usage: toolkeeper_upx(<target> \[OUTPUT <file>] .* \[REQUIRED])" 'toolkeeper_upx(app --best)'
upx_refused "an OUTPUT that names a target is refused: the build knows the file before it links" 'toolkeeper_upx(app) OUTPUT $<TARGET_FILE_DIR:app>/upx/app.upx: the build knows the file before it links, so write its path, with $<CONFIG> and no other generator expression' 'toolkeeper_upx(app OUTPUT "$<TARGET_FILE_DIR:app>/upx/app.upx")'
upx_refused "OUTPUT without a file is refused, not taken as packing in place" "toolkeeper_upx(app OUTPUT ARGS --best): OUTPUT has no value" 'toolkeeper_upx(app OUTPUT ARGS --best)'
upx_refused "so is OUTPUT with an empty file name, as an unset variable gives" "toolkeeper_upx(app OUTPUT ): OUTPUT has no value" 'toolkeeper_upx(app OUTPUT "")'
out=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
expect "upx: and the refusal is the function's alone: CMake has no warning of its own for the project's developer" 1 $? '^0$' "$(printf '%s\n' "$out" | grep -c 'CMake Warning')"
# A UPX the build cannot call: the calls do nothing, and the configure step
# says why once, however many there are.
printf '[tool.quick]\nrun = "true"\n' >toolkeeper.toml
upx_project 'toolkeeper_upx(app)
toolkeeper_upx(shared)'
rm -rf build upx.calls
out=$(upx_build)
expect "upx: where the manifest names no UPX nothing is packed, and the configure step says so once" 0 $? '^1 calls= packed=0$' \
	"$(printf '%s\n' "$out" | grep -c '^-- toolkeeper: no target is packed: upx is not usable here: the manifest has no \[tool.upx\]$') $(printf '%s\n' "$out" | tail -n 1)"
upx_refused "with REQUIRED the configure step stops there instead" "toolkeeper: upx is REQUIRED and not usable here: the manifest has no .tool.upx." 'toolkeeper_upx(app REQUIRED)'
upx_project 'toolkeeper_upx(app)'
sed -i '/^toolkeeper_init()$/d' CMakeLists.txt
out=$(cmake -S . -B uncalled 2>&1)
expect "upx: in a project that has not called toolkeeper_init() the reason is that" 0 $? \
	"^-- toolkeeper: no target is packed: upx is not usable here: toolkeeper_init() has not run in the top-level project$" "$out"

# --- an ordinary variable that would hide a provided tool ---------------------------
# A project reads a provided tool from its cache entry. A set() of the same
# name hides that entry from its own scope and from each scope below, so the
# configure step stops there. The module's functions read what the manifest
# chose and nothing else. The manifest's upx marks what it packs "good", and
# the one a variable or -D names marks it "other": the text of a case ends
# with the marks the built executable holds.
place hidden
mkdir good other sub
for mark in good other; do
	stand_in "$mark/upx" "upx 4.2.2" "for file; do :; done; printf '\n$mark\n' >>\"\$file\""
done
printf 'int main(void) { return 0; }\n' >app.c
printf '[tool.upx]\nversion = "4.2"\nbin = "good/upx"\n' >toolkeeper.toml
printf '[tool.upx]\nversion = "5"\nbin = "good/upx"\n' >refused.toml
printf '[tool.quick]\nrun = "true"\n' >without.toml
printf 'toolkeeper_init()\n' >sub/CMakeLists.txt
HIDES="set(TOOLKEEPER_UPX_EXECUTABLE \"$P/other/upx\")"
hidden_project() { # <lines ahead of the target> [<lines after it> [<minimum CMake version>]]
	cat >CMakeLists.txt <<T
cmake_minimum_required(VERSION ${3:-3.24})
project(p C)
include("$EXAMPLES/../cmake/Toolkeeper.cmake")
$1
add_executable(app app.c)
${2:-}
toolkeeper_upx(app)
T
}
hidden_build() { # <cmake option>...: configure and build in a new directory
	local log rc
	rm -rf build
	log=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" "$@" 2>&1 && cmake --build build 2>&1)
	rc=$?
	printf '%s marks=%s\n' "$(printf '%s' "$log" | tr -s '\n ' ' ')" "$(grep -a -e '^good$' -e '^other$' build/app 2>/dev/null | tr '\n' ' ')"
	return $rc
}
hidden_project 'toolkeeper_init()'
out=$(hidden_build)
expect "hidden: with no such variable the manifest's upx packs" 0 $? " marks=good $" "$out"
hidden_project "set(TOOLKEEPER_UPX_EXECUTABLE \"$P/good/upx\")"$'\n''toolkeeper_init()'
out=$(hidden_build)
expect "hidden: a variable that names the manifest's upx hides nothing" 0 $? " marks=good $" "$out"
hidden_project "$HIDES"$'\n''toolkeeper_init()'
out=$(hidden_build)
expect "hidden: a variable set ahead of the call that names another upx is refused, and nothing is built" 1 $? \
	"TOOLKEEPER_UPX_EXECUTABLE is set as an ordinary variable, $P/other/upx, which hides the cache entry of the upx the manifest names, $P/good/upx: remove that set().* marks=$" "$out"
hidden_project "$HIDES"$'\n''toolkeeper_init()' '' 3.20
out=$(hidden_build)
expect "hidden: so it is under the policies of a CMake before 3.21, where setting a cache entry removes the variable from the scope that does it" 1 $? \
	"which hides the cache entry of the upx the manifest names.* marks=$" "$out"
hidden_project "$HIDES"$'\n''function(tools)'$'\n''  toolkeeper_init()'$'\n''endfunction()'$'\n''tools()'
out=$(hidden_build)
expect "hidden: so is one inherited by the function that makes the call" 1 $? "which hides the cache entry of the upx the manifest names.* marks=$" "$out"
hidden_project "$HIDES"$'\n''add_subdirectory(sub)'
out=$(hidden_build)
expect "hidden: and one inherited by the directory that makes it" 1 $? "which hides the cache entry of the upx the manifest names.* marks=$" "$out"
hidden_project 'toolkeeper_init()' "$HIDES"
out=$(hidden_build)
expect "hidden: one set after the call is the project's own, and toolkeeper_upx() packs with the manifest's upx all the same" 0 $? " marks=good $" "$out"
hidden_project 'toolkeeper_init(MANIFEST refused.toml)'
out=$(hidden_build -DTOOLKEEPER_UPX_EXECUTABLE="$P/other/upx")
expect "hidden: a upx at another version than the manifest wants is not used, and neither is one -D names in its place" 0 $? \
	"toolkeeper: no target is packed: upx is not usable here: installed 4.2.2, wanted 5 .* marks=$" "$out"
hidden_project "$HIDES"$'\n''toolkeeper_init(MANIFEST refused.toml)'
out=$(hidden_build)
expect "hidden: nor one a variable names: the configure step stops at the variable" 1 $? \
	"which hides the cache entry, and the manifest's upx is not usable here: remove that set(); check-doctor says why.* marks=$" "$out"
# The fragment a project writes and includes itself, without the module's call.
"$TK" cmake >usable.cmake
"$TK" cmake --manifest refused.toml >refused.cmake
hidden_project "include(\"$P/usable.cmake\")"
out=$(hidden_build)
expect "hidden: the fragment included by the project sets the entry too" 0 $? " marks=good $" "$out"
hidden_project "$HIDES"$'\n'"include(\"$P/usable.cmake\")"
out=$(hidden_build)
expect "hidden: and refuses the variable that would hide it" 1 $? "which hides the cache entry of the upx the manifest names.* marks=$" "$out"
hidden_project "$HIDES"$'\n'"include(\"$P/refused.cmake\")"
out=$(hidden_build)
expect "hidden: for a upx it found unusable as well" 1 $? "and the manifest's upx is not usable here.* marks=$" "$out"
# A manifest that does not name upx leaves the entry to the caller, and
# gives toolkeeper_upx() nothing to pack with.
hidden_project 'toolkeeper_init(MANIFEST without.toml)'
out=$(hidden_build -DTOOLKEEPER_UPX_EXECUTABLE="$P/other/upx")
expect "hidden: where the manifest names no upx, one -D names is the project's to read and packs nothing" 0 $? \
	"upx is not usable here: the manifest has no .tool.upx. .* marks=$" "$out"

# --- the doxygen command and toolkeeper_doxygen(), with a stand-in for Doxygen ----------
# The stand-in records where it was started, its arguments and what it
# read from standard input, beside itself, writes under the output directory
# that names the first file of the pages and of the LaTeX unless they are
# switched off, as Doxygen does, and the tag file it is asked for, says what
# a file named say beside it holds, and fails while one named refuse is there.
place doxygen
mkdir docs src
cat >doxygen <<'S'
#!/bin/sh
config=$(cat)
{
	echo "started in $PWD with $*"
	printf '%s\n' "$config"
} >"$0.$$"
cat "$0.$$" >>"$0.calls"
rm "$0.$$"
value() { printf '%s\n' "$config" | sed -n "s/^$1 = \"\(.*\)\"\$/\1/p" | tail -n 1; }
all=$(cat "$(value @INCLUDE)" 2>/dev/null; printf '%s\n' "$config")
made() { # <switch> <directory> <file>
	printf '%s\n' "$all" | grep "^$1 *=" | tail -n 1 | grep -q 'NO$' && return
	mkdir -p "$(value OUTPUT_DIRECTORY)/$2" && echo page >"$(value OUTPUT_DIRECTORY)/$2/$3"
}
made GENERATE_HTML html index.html
made GENERATE_LATEX latex refman.tex
tags=$(value GENERATE_TAGFILE)
name=$(value PROJECT_NAME)
if [ -n "$tags" ]; then
	: >"$tags"
	grep -qx "$name" "$0.without" 2>/dev/null ||
		printf '  <compound kind="namespace">\n    <name>%s</name>\n  </compound>\n' shared "$name" >"$tags"
	cat "$0.tags$(printf '%s' "$name" | tr / .)" >>"$tags" 2>/dev/null
fi
case $config in
*"WARNINGS = NO"*) ;;
*) [ ! -e "$0.say" ] || cat "$0.say" >&2 ;;
esac
[ ! -e "$0.refuse" ]
S
chmod +x doxygen
printf 'PROJECT_NAME = demo\nHTML_EXTRA_STYLESHEET = docs/theme.css\n' >docs/Doxyfile
printf 'body {}\n' >docs/theme.css
printf '/** @file */\n' >src/a.h
printf '[tool.doxygen]\nbin = "%s/doxygen"\nconfig = "docs/Doxyfile"\nargs = ["-q"]\n' "$P" >toolkeeper.toml
runs() { grep -c '^started in ' doxygen.calls 2>/dev/null; }
out=$(cd src && "$TK" doxygen --manifest ../toolkeeper.toml --output "$P/out" --input . --input a.h -- GENERATE_LATEX=NO 'PROJECT_BRIEF="two words"' TAGFILES+=a.tag=../a SQLITE3_OUTPUT=db 2>&1)
expect "doxygen: Doxygen is started in the project root, with the manifest's args, to read standard input" 0 $? "^started in $P with -q -$" "$(head -n 1 doxygen.calls)"
expect "doxygen: which holds the manifest's Doxyfile, and laid over it the inputs, the output directory and each setting" 0 "$(
	code cmp <(tail -n +2 doxygen.calls) <(printf '%s\n' "@INCLUDE = \"$P/docs/Doxyfile\"" "INPUT = \"$P/src\" \"$P/src/a.h\"" "OUTPUT_DIRECTORY = \"$P/out\"" \
		'GENERATE_LATEX = NO' 'PROJECT_BRIEF = "two words"' 'TAGFILES += a.tag=../a' 'SQLITE3_OUTPUT = db')
)"
expect "doxygen: the output directory is made" 0 "$(code test -d out)"
rm -r out
# A run with nothing changed generates nothing, and each thing the pages are
# made from is a change: an input, a file the Doxyfile names, a setting.
: >doxygen.calls
generate() { "$TK" doxygen --output out --input src "$@" 2>&1; }
out=$(generate && generate)
expect "doxygen: with nothing changed since the last run Doxygen is not started" 0 $? '^1$' "$(runs)"
printf '/** @file more */\n' >src/a.h
out=$(generate && generate)
expect "doxygen: a header that changed generates again" 0 $? '^2$' "$(runs)"
mkdir src/deep
printf '/** @file */\n' >src/deep/b.h
out=$(generate && generate)
expect "doxygen: and so does a file that is new" 0 $? '^3$' "$(runs)"
printf 'body { margin: 0 }\n' >docs/theme.css
out=$(generate && generate)
expect "doxygen: and a style sheet the Doxyfile names" 0 $? '^4$' "$(runs)"
printf 'QUIET = YES\n' >>docs/Doxyfile
out=$(generate && generate)
expect "doxygen: and the Doxyfile" 0 $? '^5$' "$(runs)"
out=$(generate -- QUIET=NO && generate -- QUIET=NO)
expect "doxygen: and another setting" 0 $? '^6$' "$(runs)"
touch doxygen.refuse
printf '/** @file again */\n' >src/a.h
generate >/dev/null
expect "doxygen: a Doxygen that fails is exit status 1" 1 $? '^7$' "$(runs)"
rm doxygen.refuse
out=$(generate)
expect "doxygen: and the next run generates, having no finished one to compare with" 0 $? '^8$' "$(runs)"
rm -r out src/deep
"$TK" doxygen --output out >/dev/null 2>&1
"$TK" doxygen --output out >/dev/null 2>&1
expect "doxygen: with no input the Doxyfile's own are read, and each run generates" 0 $? '^10$' "$(runs)"
# Warnings: a file and a line, or neither, and lines that carry one on.
printf '%s\n' "$P/src/a.h:3: warning: no such thing" '  a line that carries it on' 'warning: a setting' "$P/src/a.h:9: error: worse" >doxygen.say
out=$(generate)
expect "doxygen: what Doxygen warns of is shown and counted, and is no failure" 0 $? "a.h:3: warning: no such thing   a line .* 1 generated, 0 failed, 3 warning(s): $P/out$" "$(printf '%s' "$out" | tr '\n' ' ')"
: >doxygen.calls
out=$(generate --warnings-as-errors)
expect "doxygen: with --warnings-as-errors it fails, for pages that are up to date as well" 1 $? "^0 1 0 generated, 0 failed, 3 warning(s): $P/out$" \
	"$(runs) $(printf '%s\n' "$out" | grep -c 'a.h:3: warning: ') $(printf '%s\n' "$out" | sed -n 's/^doxygen: 1 set(s) of pages, //p')"
rm doxygen.say
rm -r out
out=$(generate --warnings-as-errors)
expect "doxygen: and without a warning it passes" 0 $? ', 0 warning(s): ' "$out"
# What the run was asked for is a product: one that is gone is made again.
for gone in html/index.html latex/refman.tex html; do
	rm -r "out/$gone"
	: >doxygen.calls
	out=$(generate && generate)
	expect "doxygen: with $gone removed the pages are generated again, once" 0 $? '^1 there$' "$(runs) $(test -e "out/$gone" && echo there)"
done
: >doxygen.calls
out=$(generate -- GENERATE_LATEX=NO && rm -r out/latex && generate -- GENERATE_LATEX=NO)
expect "doxygen: an output that is switched off is not looked for" 0 $? '^1$' "$(runs)"
: >doxygen.calls
out=$("$TK" doxygen --input src 2>&1)
expect "doxygen: no output directory is refused" 2 $? '^toolkeeper: doxygen needs --output$' "$out"
out=$("$TK" doxygen --output out --input src --input nosuch 2>&1)
expect "doxygen: an input that is not there is refused, where Doxygen would warn and document the rest" 2 $? "^toolkeeper: --input $P/nosuch: nothing is there$" "$out"
sed 's:docs/Doxyfile:nosuch:' toolkeeper.toml >odd.toml
out=$("$TK" doxygen --manifest odd.toml --output out 2>&1)
expect "doxygen: a Doxyfile that is no file is refused" 2 $? "^toolkeeper: $P/nosuch: not a file$" "$out"
out=$("$TK" doxygen --output 'o"ut' 2>&1)
expect "doxygen: a path with a quote, which would end its value in the configuration, is refused" 2 $? \
	'holds a quote, backslash or line break, which a Doxygen configuration cannot carry$' "$out"
for bad in 'lower=1' 'NOSIGN' '=1' '3D=1' 'KEY =1' "KEY=carried on\\" $'KEY=two\nLINES=1'; do
	out=$("$TK" doxygen --output out -- "$bad" 2>&1)
	expect "doxygen: the setting \`${bad//$'\n'/\\n}\` is refused" 2 $? ' is not a Doxygen setting: KEY=value or KEY+=value, on one line$' "$out"
done
printf '[tool.quick]\nrun = "true"\n' >odd.toml
out=$("$TK" doxygen --manifest odd.toml --output out 2>&1)
expect "doxygen: a manifest that names no Doxygen has none to run" 2 $? '^toolkeeper: the manifest has no .tool.doxygen.$' "$out"
rm -rf out odd.toml
# One set of pages for each library: two beside each other, one of them
# header-only, and one nested in the first.
mkdir -p src/one/inc src/one/nested/inc src/two/inc
printf '# One\n' >src/one/README.md
printf '/** @file */\n' | tee src/one/inc/one.h src/one/nested/inc/n.h >src/two/inc/two.h
out=$("$TK" doxygen --output out --input src --per inc --jobs 2 2>&1)
expect "doxygen: --per makes a set of each directory that holds the name, and an index page over them" 0 $? "^doxygen: 3 set(s) of pages, 3 generated, 0 failed, 0 warning(s): $P/out/index.html$" "$out"
expect "doxygen: each set is read twice, first for its tag file alone" 0 0 '^6 3 3$' \
	"$(runs) $(grep -c '^GENERATE_HTML = NO$' doxygen.calls) $(sed -n '/^started/h; /^GENERATE_HTML/{s/.*= //;p}' doxygen.calls | head -n 3 | grep -c NO)"
of() { sed -n "\|^PROJECT_NAME = \"$2\"\$|,/^started/p" doxygen.calls | grep -v ^started | tail -n "$1" | tr '\n' ' '; }
expect "doxygen: a set's pages have its directory as input without the sets nested in it, its README as main page and the others' tag files" 0 0 \
	"^PROJECT_NAME = \"src/one\" INPUT = \"$P/src/one\" EXCLUDE += \"$P/src/one/nested\" USE_MDFILE_AS_MAINPAGE = \"$P/src/one/README.md\" OUTPUT_DIRECTORY = \"$P/out/src/one\" HTML_OUTPUT = html GENERATE_HTML = YES GENERATE_TAGFILE = TAGFILES += \"$P/out/src/one/nested/doxygen.links=../../../src/one/nested/html\" TAGFILES += \"$P/out/src/two/doxygen.links=../../../src/two/html\" \$" \
	"$(of 10 src/one)"
expect "doxygen: what the others link by leaves out a scope that more than one set holds" 0 0 '^<name>src/two</name> $' \
	"$(grep -o '<name>.*' out/src/two/doxygen.links | tr '\n' ' ')"
# A namespace of one set's own, beside one whose members another documents.
namespace() { printf '  <compound kind="namespace">\n    <name>%s</name>\n%s  </compound>\n' "$1" "$2"; }
namespace own::within '' >doxygen.tagssrc.two
namespace own $'    <member kind="function">\n    </member>\n' >doxygen.tagssrc.one
"$TK" doxygen --output within --input src --per inc >/dev/null 2>&1
expect "doxygen: and a namespace within one whose members another set documents, which would lose its page" 0 0 '^<name>src/two</name>  <name>src/one</name> <name>own</name> $' \
	"$(grep -o '<name>.*' within/src/two/doxygen.links | tr '\n' ' ') $(grep -o '<name>.*' within/src/one/doxygen.links | tr '\n' ' ')"
rm -r within doxygen.tagssrc.*
expect "doxygen: the index page names the project and links to each set, a nested one by what it adds" 0 0 \
	'^<title>demo</title> src/one/html/index.html">src/one< src/one/nested/html/index.html">nested< src/two/html/index.html">src/two< $' \
	"$(grep -o -e '<title>.*' -e 'src/[^>]*>[^<]*<' out/index.html | tr '\n' ' ')"
: >doxygen.calls
out=$("$TK" doxygen --output out --input src --per inc 2>&1)
expect "doxygen: with nothing changed no set is generated" 0 $? '^0 3 set(s) of pages, 0 generated' "$(runs) ${out#doxygen: }"
printf '/** @file changed */\n' >src/two/inc/two.h
out=$("$TK" doxygen --output out --input src --per inc 2>&1)
expect "doxygen: a header that changed generates its own set, and no other while its tags are the same" 0 $? '^2 3 set(s) of pages, 1 generated' "$(runs) ${out#doxygen: }"
: >doxygen.calls
sed -i 's/echo page/echo another page/' doxygen
out=$("$TK" doxygen --output out --input src --per inc 2>&1)
expect "doxygen: another Doxygen generates every set" 0 $? '^6 3 set(s) of pages, 3 generated' "$(runs) ${out#doxygen: }"
printf 'warning: from a set\n' >doxygen.say
: >doxygen.calls
touch docs/Doxyfile
out=$("$TK" doxygen --output out --input src --per inc --warnings-as-errors 2>&1)
expect "doxygen: the warnings of all sets are counted together" 1 $? ', 3 warning(s): ' "$out"
rm doxygen.say
touch doxygen.refuse docs/Doxyfile
out=$("$TK" doxygen --output out --input src --per inc 2>&1)
expect "doxygen: a set Doxygen fails on is named" 1 $? '^toolkeeper: doxygen failed on src/one$' "$out"
rm doxygen.refuse
: >doxygen.calls
out=$("$TK" doxygen --output out --input src --per README.md --per inc 2>&1)
expect "doxygen: a directory that holds two of the names is one set" 0 $? '^doxygen: 3 set(s)' "$out"
echo src/one/nested >doxygen.without
: >doxygen.calls
touch docs/Doxyfile
out=$("$TK" doxygen --output out --input src --per inc 2>&1)
expect "doxygen: a directory of which Doxygen documents nothing, as the Doxyfile may say, is no set" 0 $? '^5 0 2 set(s) of pages, 2 generated' \
	"$(runs) $(grep -c nested out/index.html) ${out#doxygen: }"
printf 'src/one\nsrc/one/nested\nsrc/two\n' >doxygen.without
touch docs/Doxyfile
out=$("$TK" doxygen --output out --input src --per inc 2>&1)
expect "doxygen: and a Doxyfile that leaves out every one is refused" 2 $? '^toolkeeper: the Doxyfile leaves out every file under the inputs$' "$out"
rm doxygen.without
: >doxygen.calls
out=$("$TK" doxygen --output out --per inc 2>&1)
expect "doxygen: --per without an input has nowhere to look" 2 $? '^toolkeeper: --per looks under the directories --input names: none is given$' "$out"
out=$("$TK" doxygen --output out --input src --per nosuch 2>&1)
expect "doxygen: --per a name no directory holds is refused" 2 $? '^toolkeeper: no directory under the inputs holds nosuch$' "$out"
out=$("$TK" doxygen --output src/out --input src --per inc 2>&1)
expect "doxygen: an output inside an input, whose pages the next run would read, is refused" 2 $? "^toolkeeper: --output $P/src/out is inside --input $P/src$" "$out"
out=$("$TK" doxygen --output out --input src/a.h --per inc 2>&1)
expect "doxygen: with --per an input that is no directory is refused" 2 $? "^toolkeeper: --input $P/src/a.h: with --per an input is a directory of the project$" "$out"
expect "doxygen: and Doxygen was started for none of those" 0 0 '^0$' "$(runs)"
rm -rf out src/out src/one src/two
# The function: a target that runs the command.
doxygen_project() { # <the calls under test>
	cat >CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.24)
project(p NONE)
include("$EXAMPLES/../cmake/Toolkeeper.cmake")
toolkeeper_init()
$1
T
}
# The text ends with the number of times Doxygen has been started.
doxygen_build() { # <target>...: configure, and build each target
	local log rc=0 target
	log=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1) || rc=$?
	for target; do
		[ $rc = 0 ] || break
		log=$log$'\n'$(cmake --build build --target "$target" 2>&1) || rc=$?
	done
	printf '%s\nruns=%s\n' "$log" "$(runs)"
	return $rc
}
: >doxygen.calls
doxygen_project 'toolkeeper_doxygen(docs INPUT src)'
out=$(doxygen_build docs)
expect "doxygen: the target generates into its name under the binary directory, from the manifest's Doxyfile and the INPUT given" 0 $? \
	"^started in $P with -q - @INCLUDE = \"$P/docs/Doxyfile\" INPUT = \"$P/src\" OUTPUT_DIRECTORY = \"$P/build/docs\" $" "$(tr '\n' ' ' <doxygen.calls)"
out=$(doxygen_build docs)
expect "doxygen: and with nothing changed not again" 0 $? '^runs=1$' "$out"
expect "doxygen: what it generates is under that directory" 0 "$(code test -f build/docs/html/index.html)"
out=$(cmake --build build --target clean 2>&1)
expect "doxygen: and the build's clean removes it" 0 $? '^left=$' "left=$(ls build/docs 2>/dev/null)"
: >doxygen.calls
mkdir -p lib/one/inc
printf 'toolkeeper_doxygen(api INPUT one PER inc README.md OUTPUT site/api SET GENERATE_LATEX=NO "PROJECT_BRIEF=\\"two words\\"")\n' >lib/CMakeLists.txt
doxygen_project 'add_subdirectory(lib)'
out=$(doxygen_build api)
expect "doxygen: INPUT from the directory of the call, PER, OUTPUT and each SET reach Doxygen" 0 $? \
	"@INCLUDE = \"$P/docs/Doxyfile\" GENERATE_LATEX = NO PROJECT_BRIEF = \"two words\" PROJECT_NAME = \"lib/one\" INPUT = \"$P/lib/one\" OUTPUT_DIRECTORY = \"$P/build/lib/site/api/lib/one\" " "$(tr '\n' ' ' <doxygen.calls)"
rm -r lib
printf 'warning: one\n' >doxygen.say
doxygen_project 'toolkeeper_doxygen(docs INPUT src)
toolkeeper_doxygen(strict INPUT src WARNINGS_AS_ERRORS)'
out=$(doxygen_build docs)
expect "doxygen: a target whose Doxygen warns is built" 0 $? ', 1 warning(s): ' "$out"
out=$(doxygen_build strict)
expect "doxygen: and with WARNINGS_AS_ERRORS it fails the build" 1 "$(($? != 0))" ', 1 warning(s): ' "$out"
rm doxygen.say
touch doxygen.refuse src/a.h
out=$(doxygen_build docs)
expect "doxygen: a Doxygen that fails fails the build" 1 "$(($? != 0))" ', 1 failed, ' "$out"
rm doxygen.refuse
doxygen_refused() { # <label> <reason pattern> <the call under test>
	doxygen_project "$3"
	unconfigured "doxygen: $1" "$2"
}
# A fragment the project wrote itself, for a manifest outside its root:
# the functions give toolkeeper the root the fragment was written for.
mkdir cfg
cp toolkeeper.toml cfg/toolkeeper.toml
"$TK" cmake --manifest cfg/toolkeeper.toml --root . >rooted.cmake
cat >CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.24)
project(p NONE)
include("$EXAMPLES/../cmake/Toolkeeper.cmake")
include("$P/rooted.cmake")
toolkeeper_doxygen(docs INPUT src)
T
: >doxygen.calls
rm -rf build
out=$(doxygen_build docs)
expect "doxygen: under a fragment written with --root, the manifest's Doxyfile is the one under that root" 0 $? \
	"^started in $P with -q - @INCLUDE = \"$P/docs/Doxyfile\" " "$(tr '\n' ' ' <doxygen.calls)"
rm -r cfg rooted.cmake
doxygen_refused "OUTPUT without a directory is refused" 'toolkeeper_doxygen(docs OUTPUT): OUTPUT has no value' 'toolkeeper_doxygen(docs OUTPUT)'
doxygen_refused "a word no keyword takes is refused" 'toolkeeper_doxygen(docs src): no keyword takes src' 'toolkeeper_doxygen(docs src)'
mkdir old
stand_in old/doxygen "1.9.8" "exit 0"
printf '[tool.doxygen]\nbin = "%s/old/doxygen"\nversion = "1.14"\n' "$P" >toolkeeper.toml
doxygen_project 'toolkeeper_doxygen(docs INPUT src)
toolkeeper_doxygen(more INPUT src)
if(TARGET docs OR TARGET more)
  message(FATAL_ERROR "a target was made")
endif()'
rm -rf build
out=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
expect "doxygen: a Doxygen at another version than the manifest wants makes no target, and the configure step says so in one line" 0 $? '^1 1$' \
	"$(printf '%s\n' "$out" | grep -c '^-- toolkeeper: no documentation target is made: doxygen is not usable here: installed 1.9.8, wanted 1.14$') $(printf '%s\n' "$out" | grep -c 'is not usable')"
doxygen_project ''
rm -rf build
out=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
expect "doxygen: where no function asks for it, the configure step says nothing of the one it cannot use" 0 $? '^0$' "$(printf '%s\n' "$out" | grep -c 'is not usable')"
doxygen_refused "with REQUIRED the configure step stops there instead" 'toolkeeper: doxygen is REQUIRED and not usable here: installed 1.9.8, wanted 1.14' 'toolkeeper_doxygen(docs INPUT src REQUIRED)'

# --- the coverage command and the coverage functions, with stand-ins for LLVM's tools ---
# The two stand-ins record their arguments in one file, in the order they
# were started. llvm-profdata writes the merged profile it is asked for,
# and llvm-cov the page or the figures; each fails while a file named
# refuse- and its kind is beside it, llvm-cov at its pages alone with
# refuse-show, and llvm-cov warns while one named warn is.
place coverage
mkdir -p llvm run/deep elsewhere
cat >llvm/llvm-cov-21 <<'S'
#!/bin/sh
[ "$1" = --version ] && echo "LLVM version 21.1.0" && exit
printf 'llvm-cov %s\n' "$*" >>"${0%/*}/calls"
[ -e "${0%/*}/warn" ] && echo "warning: 1 functions have mismatched data" >&2
[ -e "${0%/*}/refuse-cov" ] && exit 1
[ "$1" = show ] && [ -e "${0%/*}/refuse-show" ] && exit 1
for a; do
	case $a in
	-output-dir=*) mkdir -p "${a#*=}" && echo page >"${a#*=}/index.html" ;;
	esac
done
case "$*" in
*-summary-only*) cat "${0%/*}/summary" ;;
export*) echo "figures of $2" ;;
esac
exit 0
S
# The summary the stand-in prints: <regions covered of 10> <decisions>.
llvm_summary() {
	printf '{"data":[{"files":[{"filename":"/src/a.c","summary":{"lines":{"count":200,"covered":115},"functions":{"count":4,"covered":4},"branches":{"count":0,"covered":0},"regions":{"count":10,"covered":%s},"mcdc":{"count":%s,"covered":0}}}]}]}\n' "$1" "$2" >llvm/summary
}
llvm_summary 6 0
cat >llvm/llvm-profdata-21 <<'S'
#!/bin/sh
printf 'llvm-profdata %s\n' "$*" >>"${0%/*}/calls"
[ -e "${0%/*}/refuse-profdata" ] && exit 1
for a; do last=$a; done
echo merged >"$last"
S
chmod +x llvm/llvm-cov-21 llvm/llvm-profdata-21
printf '[tool.llvm-cov]\nbin = "%s/llvm/llvm-cov-21"\nversion = "21"\n' "$P" >toolkeeper.toml
: >app
: >lib.so
: >run/b.profraw
: >run/deep/a.profraw
: >run/notes.txt
: >elsewhere/c.profraw
ln -s ../elsewhere run/linked
out=$("$TK" coverage 2>&1)
expect "coverage: the command needs the directory of profiles and the one it writes into" 2 $? '^toolkeeper: coverage needs --profiles and --output to write a report, or one --input to read one$' "$out"
out=$("$TK" coverage --profiles elsewhere --output out 2>&1)
expect "coverage: no executable or library after -- is refused" 2 $? \
	'^toolkeeper: coverage reads the instrumented executables and libraries after .--.: none is given$' "$out"
out=$("$TK" coverage --profiles llvm --output out -- app 2>&1)
expect "coverage: a directory without a profile is refused: the programs have not run" 2 $? \
	"^toolkeeper: no .profraw file under $P/llvm: run the instrumented programs first$" "$out"
expect "coverage: and neither tool was started, nor the output directory made" 1 "$(code test -e out)" '^0$' "$(lines_of llvm/calls)"
out=$("$TK" coverage --profiles run --output out -- app lib.so gone 2>&1)
expect "coverage: an object that is not there is left out, by name, and the report is of the rest" 0 $? \
	"^toolkeeper: gone is not there, and is left out coverage of 2 profile(s): $P/out/html/index.html, lcov.info, summary.json ### toolkeeper: coverage of .out/summary.json.: no floor " "$(printf '%s' "$out" | tr '\n' ' ')"
expect "coverage: the profiles are every .profraw file under the directory, through no linked one, named in a file" 0 "$(
	code cmp out/profiles.txt <(printf '%s\n' "$P/run/b.profraw" "$P/run/deep/a.profraw")
)"
merged="-instr-profile=$P/out/merged.profdata"
expect "coverage: llvm-profdata, found beside llvm-cov under its suffix, merges them; llvm-cov writes the summary, the pages with one for each directory, and the LCOV figures" 0 "$(
	code cmp llvm/calls <(printf '%s\n' "llvm-profdata merge -sparse -f $P/out/profiles.txt -o $P/out/merged.profdata" \
		"llvm-cov export app -object=lib.so $merged -summary-only -format=text" \
		"llvm-cov show app -object=lib.so $merged -format=html -output-dir=$P/out/html -show-directory-coverage" \
		"llvm-cov export app -object=lib.so $merged -format=lcov")
)"
expect "coverage: what llvm-cov prints of the figures and the summary is in their files" 0 "$(code cmp llvm/summary out/summary.json)" '^page figures of app $' \
	"$(cat out/html/index.html out/lcov.info | tr '\n' ' ')"
: >llvm/calls
printf 'args = ["-num-threads=1"]\n' >>toolkeeper.toml
llvm_summary 6 2
out=$("$TK" coverage --profiles run --output out --ignore '/usr/.*' -- app 2>&1)
expect "coverage: --ignore and the manifest's args go to each llvm-cov call, and MC/DC is in the pages where it was recorded" 0 "$(
	code cmp <(grep '^llvm-cov ' llvm/calls) <(printf '%s\n' "llvm-cov export app $merged -ignore-filename-regex=/usr/.* -num-threads=1 -summary-only -format=text" \
		"llvm-cov show app $merged -ignore-filename-regex=/usr/.* -num-threads=1 -format=html -output-dir=$P/out/html -show-directory-coverage -show-mcdc -show-mcdc-summary" \
		"llvm-cov export app $merged -ignore-filename-regex=/usr/.* -num-threads=1 -format=lcov")
)"
llvm_summary 6 0
sed 's/21\.1\.0/17.0.6/' llvm/llvm-cov-21 >llvm/llvm-cov-17
cp llvm/llvm-profdata-21 llvm/llvm-profdata-17
chmod +x llvm/llvm-cov-17
sed 's/21/17/g' toolkeeper.toml >seventeen.toml
: >llvm/calls
"$TK" coverage --manifest seventeen.toml --profiles run --output out -- app >/dev/null 2>&1
expect "coverage: an llvm-cov older than 18 knows no pages for directories and is asked for none" 0 $? \
	"^llvm-cov show app $merged -num-threads=1 -format=html -output-dir=$P/out/html\$" "$(grep '^llvm-cov show ' llvm/calls)"
out=$("$TK" coverage --profiles run --output out -- gone also-gone 2>&1)
expect "coverage: with none of the objects there it stops: they are not built" 2 $? \
	'toolkeeper: none of the instrumented executables and libraries is there: build them, and run them, first$' "$out"
touch llvm/refuse-profdata
: >llvm/calls
out=$("$TK" coverage --profiles run --output out -- app 2>&1)
expect "coverage: an llvm-profdata that fails is exit status 1, and llvm-cov is not started on what it left" 1 $? '^1 0$' \
	"$(wc -l <llvm/calls) $(printf '%s' "$out" | grep -c '^coverage of ')"
rm llvm/refuse-profdata
touch llvm/refuse-cov
out=$("$TK" coverage --profiles run --output out -- app 2>&1)
expect "coverage: an llvm-cov that fails is exit status 1, and no report is announced" 1 $? '^0$' "$(printf '%s' "$out" | grep -c '^coverage of ')"
touch llvm/warn
rm llvm/refuse-cov
out=$("$TK" coverage --profiles run --output out -- app 2>&1)
expect "coverage: what llvm-cov warns of is shown once, and not again for each of its calls" 0 $? '^1 1$' \
	"$(printf '%s\n' "$out" | grep -c '^warning: 1 functions have mismatched data$') $(printf '%s\n' "$out" | grep -c '^coverage of ')"
touch llvm/refuse-show
out=$("$TK" coverage --profiles run --output out -- app 2>&1)
expect "coverage: a later call that fails shows what it wrote" 1 $? '^2 0$' \
	"$(printf '%s\n' "$out" | grep -c '^warning: 1 functions have mismatched data$') $(printf '%s\n' "$out" | grep -c '^coverage of ')"
rm llvm/warn llvm/refuse-show
mv llvm/llvm-profdata-21 llvm/llvm-profdata
out=$("$TK" coverage --profiles run --output out -- app 2>&1)
expect "coverage: an llvm-cov with no llvm-profdata of its suffix beside it is refused" 2 $? "^toolkeeper: $P/llvm/llvm-profdata-21 is not there, beside llvm-cov$" "$out"
mv llvm/llvm-cov-21 llvm/llvm-cov
sed -i 's|llvm-cov-21"|llvm-cov"|' toolkeeper.toml
: >llvm/calls
"$TK" coverage --profiles run --output out -- app >/dev/null 2>&1
expect "coverage: one without a suffix has the llvm-profdata without one" 0 $? '^llvm-profdata merge ' "$(head -n 1 llvm/calls)"
rm -r out
# An object that holds maps, in sections named as Clang names them.
for name in one two; do
	printf '__attribute__((section("%s"), used)) static const char %s[] = "'$name' %s";\n' __llvm_covmap a maps __llvm_covfun b functions __llvm_prf_names c names >"$name.c"
	cc -shared -fPIC -o "$name.so" "$name.c"
done
: >llvm/calls
"$TK" coverage --profiles run --output out -- one.so app two.so >/dev/null 2>&1
expect "coverage: the maps of the objects go to llvm-cov as one, which holds them in order, and a file without any as itself" 0 $? \
	"^llvm-cov export $P/out/maps.o -object=app .*-summary-only.* one maps two maps one functions two functions one names two names \$" \
	"$(sed -n 2p llvm/calls) $(tr -s '\0' '\n' <out/maps.o | grep -a '^\(one\|two\) ' | tr '\n' ' ')"
# A profile older than each of the programs was written before any of them
# was linked: it is an earlier build's.
touch -d 2001-01-01 run/deep/a.profraw
out=$("$TK" coverage --profiles run --output out -- app lib.so 2>&1)
expect "coverage: a profile older than each of the programs is an earlier build's, and is left out" 0 $? \
	"^toolkeeper: 1 of the 2 profiles under $P/run are older than each of the programs, so an earlier build.s, and are left out coverage of 1 profile(s): " \
	"$(printf '%s' "$out" | tr '\n' ' ')"
touch -d 2001-01-01 run/b.profraw
: >llvm/calls
out=$("$TK" coverage --profiles run --output out -- app lib.so 2>&1)
expect "coverage: with no other the report is refused, and neither tool started: the programs have not run" 2 $? \
	"^toolkeeper: 2 of the 2 profiles under $P/run are older than each of the programs, so an earlier build.s: run the programs first 0\$" \
	"$(printf '%s' "$out" | tr '\n' ' ') $(lines_of llvm/calls)"
touch -d 2001-01-01 lib.so
out=$("$TK" coverage --profiles run --output out -- app lib.so 2>&1)
expect "coverage: a profile no older than one of them may be that one's, and is read" 0 $? "^coverage of 2 profile(s): " "$out"
touch lib.so run/b.profraw run/deep/a.profraw
out=$("$TK" coverage --profiles nosuch --output out -- app 2>&1)
expect "coverage: a directory of profiles that is not there holds none" 2 $? "^toolkeeper: no .profraw file under $P/nosuch: run the instrumented programs first\$" "$out"
# The flags, which are the same in a directory without a manifest, the
# profiles of an earlier run, and the figures of any tool.
flags() { # <label> <the flags, a pattern> <argument>...
	local label=$1 want=$2 out
	shift 2
	out=$(cd / && "$TK" flags "$@" 2>&1)
	expect "flags: $label" 0 $? "$want" "$(printf '%s' "$out" | tr '\n' '/')"
}
flags "coverage is Clang's source-based instrumentation, a word a line, with no manifest" '^-fprofile-instr-generate/-fcoverage-mapping/-fprofile-update=atomic$' coverage
flags "with --mcdc its record of MC/DC too" '^-fprofile-instr-generate/-fcoverage-mapping/-fprofile-update=atomic/-fcoverage-mcdc$' coverage --mcdc
flags "with --link the runtime alone" '^-fprofile-instr-generate$' coverage --mcdc --link
out=$("$TK" flags coverage --profiles build/profiles 2>&1)
expect "flags: with --profiles the programs write their profiles into that directory, one file for each, whatever directory they run in" 0 $? \
	"^-fprofile-instr-generate=$P/build/profiles/%m.profraw/-fcoverage-mapping/-fprofile-update=atomic\$" "$(printf '%s' "$out" | tr '\n' '/')"
out=$("$TK" flags coverage --profiles 'two words/profiles' 2>&1)
expect "flags: a directory with a space is in the one line of its flag" 0 $? "^-fprofile-instr-generate=$P/two words/profiles/%m.profraw\$" "$(printf '%s\n' "$out" | head -n 1)"
out=$("$TK" flags coverage --profiles '100%' 2>&1)
expect "flags: a directory the runtime would read a pattern in is refused" 2 $? '^toolkeeper: --profiles: a path the runtime reads as written, so no % in it$' "$out"
out=$("$TK" flags 2>&1)
expect "flags: a subject is needed" 2 $? '^toolkeeper: flags needs a subject: sanitizers or coverage$' "$out"
out=$("$TK" flags nosuch 2>&1)
expect "flags: and is one there is" 2 $? '^toolkeeper: flags has no subject .nosuch.; it has sanitizers and coverage$' "$out"
out=$("$TK" flags coverage --rust 2>&1)
expect "flags: coverage has none for rustc, and says what sets them" 2 $? "^toolkeeper: flags coverage gives Clang's; cargo-llvm-cov sets rustc's$" "$out"
out=$("$TK" flags sanitizers address --mcdc 2>&1)
expect "flags: the sanitizers take no MC/DC" 2 $? '^toolkeeper: --mcdc and --profiles are for flags coverage$' "$out"
out=$("$TK" flags coverage lines 2>&1)
expect "flags: coverage takes no name" 2 $? '^toolkeeper: flags coverage takes no name$' "$out"
mkdir -p old/deep
: >old/a.profraw
: >old/deep/b.profraw
: >old/notes.txt
ln -s ../elsewhere old/linked
out=$("$TK" coverage --clean --profiles old 2>&1)
expect "coverage: --clean removes the .profraw files under the directory, through no linked one, and nothing else" 0 $? \
	'^removed 2 profile(s) elsewhere/c.profraw old/notes.txt $' "$out $(find old elsewhere -type f | sort | tr '\n' ' ')"
out=$("$TK" coverage --clean --profiles nosuch 2>&1)
expect "coverage: --clean finds none in a directory that is not there" 0 $? '^removed 0 profile(s)$' "$out"
out=$("$TK" coverage --clean --profiles old --output out 2>&1)
expect "coverage: --clean beside an option of the report is refused" 2 $? '^toolkeeper: coverage --clean takes --profiles and nothing else$' "$out"
printf 'SF:a.py\nDA:1,1\nLF:3\nLH:1\nend_of_record\nSF:b.py\nLF:1\nLH:1\nend_of_record\n' >py.lcov
out=$("$TK" coverage --input py.lcov --floor lines=50 --summary job.md 2>&1)
expect "coverage: an LCOV file's sources are summed, and a figure at its floor passes" 0 $? '^### toolkeeper: coverage of .py.lcov.: passed .*| lines | 50.00% | 2 of 4 | 50% | $' "$(printf '%s\n' "$out" | tr '\n' ' ')"
out=$("$TK" coverage --input llvm/summary --floor lines=58 --floor regions=60 --summary job.md 2>&1)
expect "coverage: llvm-cov's summary is read too, and one figure under its floor is exit status 1, by name" 1 $? '^toolkeeper: lines 57.50% is under the floor of 58%$' "$out"
# shellcheck disable=SC2016
expect "coverage: the summary holds both tables, without what was not counted" 0 "$(
	code cmp job.md <(printf '%s\n' '### toolkeeper: coverage of `py.lcov`: passed' '' '| Metric | Covered | Count | Floor |' '| --- | --- | --- | --- |' \
		'| lines | 50.00% | 2 of 4 | 50% |' '' '### toolkeeper: coverage of `llvm/summary`: under a floor' '' '| Metric | Covered | Count | Floor |' '| --- | --- | --- | --- |' \
		'| lines | 57.50% | 115 of 200 | 58% |' '| functions | 100.00% | 4 of 4 | none |' '| regions | 60.00% | 6 of 10 | 60% |' '')
)"
coverage_figures_refused() { # <label> <reason pattern> <argument>...
	local label=$1 why=$2 out
	shift 2
	out=$("$TK" coverage "$@" 2>&1)
	expect "coverage: $label" 2 $? "$why" "$out"
}
coverage_figures_refused "an option of the report beside --input is refused" '^toolkeeper: coverage needs --profiles and --output' --input py.lcov --ignore x
out=$("$TK" coverage --profiles run --output out --floor lines=58 -- app 2>&1)
expect "coverage: a report is held to the floors as it is written" 1 $? '^toolkeeper: lines 57.50% is under the floor of 58%$' "$out"
coverage_figures_refused "a floor under what the file does not count is refused: nothing would be checked" \
	'^toolkeeper: --floor regions=1: the figures count no regions, so there is nothing to check$' --input py.lcov --floor regions=1
coverage_figures_refused "so is a floor that is no metric and percentage" '^toolkeeper: --floor line=5: a floor is <metric>=<percent>, the metric one of lines, functions, branches, regions, mcdc$' --input py.lcov --floor line=5
coverage_figures_refused "and one over 100" '^toolkeeper: --floor lines=101: a floor is ' --input py.lcov --floor lines=101
coverage_figures_refused "and a second floor for one metric" '^toolkeeper: --floor lines=2: lines has a floor already$' --input py.lcov --floor lines=1 --floor lines=2
coverage_figures_refused "a file that holds no figures is refused" "^toolkeeper: toolkeeper.toml: no coverage figures; an LCOV file or llvm-cov's JSON summary holds them$" --input toolkeeper.toml
coverage_figures_refused "two files of figures are refused" '^toolkeeper: coverage needs --profiles and --output to write a report, or one --input to read one$' --input py.lcov --input llvm/summary
# A cargo project's coverage is a run of cargo-llvm-cov, which is cargo's
# subcommand and is given the word itself.
# shellcheck disable=SC2016
stand_in llvm/cargo-llvm-cov "" '[ "$*" = "llvm-cov --version" ] && echo "cargo-llvm-cov 0.8.7" && exit
echo "$* setup=$CARGO_LLVM_COV_SETUP" >"$0.args"'
printf '[tool.cargo-llvm-cov]\nbin = "%s/llvm/cargo-llvm-cov"\nversion = "0.8.7"\nargs = ["--workspace"]\n' "$P" >cargo.toml
out=$(env -u CARGO_LLVM_COV_SETUP "$TK" run --manifest cargo.toml --tool cargo-llvm-cov -- --lcov 2>&1)
expect "coverage: a run of cargo-llvm-cov gives it the manifest's args and the command line's, and has it install nothing" 0 $? '^llvm-cov --workspace --lcov setup=no$' "$(cat llvm/cargo-llvm-cov.args)"
# The functions. The compiler's name is the project's to read once its
# language is enabled, so the cases set it to say which compiler builds.
printf 'int main(void) { return 0; }\n' >app.c
coverage_project() { # <the compiler's name> <the calls under test>
	cat >CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.24)
project(p C)
include("$EXAMPLES/../cmake/Toolkeeper.cmake")
toolkeeper_init()
set(CMAKE_C_COMPILER_ID $1)
add_executable(app app.c)
add_executable(other app.c)
add_library(flags INTERFACE)
$2
foreach(_target app other)
  get_target_property(_compile \${_target} COMPILE_OPTIONS)
  get_target_property(_link \${_target} LINK_OPTIONS)
  message(STATUS "\${_target}: \${_compile} / \${_link}")
endforeach()
get_target_property(_compile flags INTERFACE_COMPILE_OPTIONS)
get_target_property(_link flags INTERFACE_LINK_OPTIONS)
message(STATUS "flags: \${_compile} / \${_link}")
get_directory_property(_compile COMPILE_OPTIONS)
get_directory_property(_link LINK_OPTIONS)
message(STATUS "directory: \${_compile} / \${_link}")
T
}
coverage_configure() { cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1; }
compile="\$<\$<COMPILE_LANGUAGE:C,CXX>:-fprofile-instr-generate=$P/build/profiles/%m.profraw;-fcoverage-mapping;-fprofile-update=atomic>"
link='$<$<LINK_LANGUAGE:C,CXX>:-fprofile-instr-generate>'
coverage_project Clang 'toolkeeper_coverage(app flags)'
out=$(coverage_configure)
expect "coverage: a target named is compiled and linked with the instrumentation, for C and C++ alone, and no other is" 0 $? \
	"^-- app: $compile / $link -- other: _compile-NOTFOUND / _link-NOTFOUND -- flags: \$<BUILD_INTERFACE:$compile> / \$<BUILD_INTERFACE:$link> -- directory: / \$" \
	"$(printf '%s\n' "$out" | grep -e '^-- app: ' -e '^-- other: ' -e '^-- flags: ' -e '^-- directory: ' | tr -s '\n ' ' ')"
coverage_project Clang 'toolkeeper_coverage(app MCDC)'
out=$(coverage_configure)
expect "coverage: MCDC adds its record to the compile" 0 $? "^-- app: ${compile%>};-fcoverage-mcdc> / $link\$" "$out"
coverage_project Clang 'toolkeeper_coverage()'
out=$(coverage_configure)
expect "coverage: without a target the directory's targets are instrumented" 0 $? "^-- directory: $compile / $link\$" "$out"
coverage_project Clang 'toolkeeper_coverage(app PROFILES prof)'
out=$(coverage_configure)
expect "coverage: the programs write their profiles into the build's own directory for them, or PROFILES, from the binary directory" 0 $? \
	"^-- app: \$<\$<COMPILE_LANGUAGE:C,CXX>:-fprofile-instr-generate=$P/build/prof/%m.profraw;" "$out"
coverage_project GNU 'toolkeeper_coverage(app)
toolkeeper_coverage()'
out=$(coverage_configure)
expect "coverage: with a compiler that is not Clang nothing is instrumented, and the configure step says so" 0 $? '^2 -- app: _compile-NOTFOUND / _link-NOTFOUND -- directory: / $' \
	"$(printf '%s\n' "$out" | grep -c '^-- toolkeeper: nothing is instrumented for coverage: the C compiler is GNU, and the instrumentation is Clang.s$') $(printf '%s\n' "$out" | grep -e '^-- app: ' -e '^-- directory: ' | tr -s '\n ' ' ')"
coverage_refused() { # <label> <reason pattern> <the compiler's name> <the call under test>
	coverage_project "$3" "$4"
	unconfigured "coverage: $1" "$2"
}
coverage_refused "with REQUIRED it stops there instead" 'toolkeeper: coverage is REQUIRED and the C compiler is GNU: the instrumentation is Clang.s' GNU 'toolkeeper_coverage(app REQUIRED)'
coverage_project Clang 'set_property(GLOBAL PROPERTY TOOLKEEPER_COMMAND "")
toolkeeper_coverage(app)'
out=$(coverage_configure)
expect "coverage: the flags need no manifest, so toolkeeper_init() need not have run" 0 $? "^-- app: $compile / $link\$" "$out"
coverage_refused "a name that is no target is refused" 'toolkeeper: toolkeeper_coverage(nosuch) names no target' Clang 'toolkeeper_coverage(nosuch)'
coverage_refused "PROFILES without a directory is refused" 'toolkeeper: toolkeeper_coverage(app;PROFILES): PROFILES has no value' Clang 'toolkeeper_coverage(app PROFILES)'
# The report target. It builds nothing: the programs are the ones that
# wrote the profiles.
: >llvm/calls
coverage_project Clang 'toolkeeper_coverage_report(report OBJECTS app extra/lib.so IGNORE "/usr/.*")'
rm -rf build
coverage_configure >/dev/null
mkdir build/tests build/profiles
: >build/tests/unit.profraw
: >build/profiles/one.profraw
out=$(cmake --build build --target report 2>&1)
expect "coverage: the report target does not build what it reports on, and with nothing built it stops" 1 "$(($? != 0))" \
	"toolkeeper: $P/build/app is not there, and is left out toolkeeper: $P/build/extra/lib.so is not there, and is left out toolkeeper: none of the instrumented executables and libraries is there" \
	"$(printf '%s' "$out" | tr '\n' ' ')"
cmake --build build >/dev/null 2>&1
out=$(cmake --build build --target report 2>&1)
expect "coverage: a profile written before the programs were built is an earlier build's, and a report of it alone is refused" 1 "$(($? != 0))" \
	"^toolkeeper: 1 of the 1 profiles under $P/build/profiles are older than each of the programs, so an earlier build.s: run the programs first\$" "$out"
touch build/tests/unit.profraw build/profiles/one.profraw
: >llvm/calls
out=$(cmake --build build --target report 2>&1)
expect "coverage: built and run, it reads the profiles under the build's directory for them and writes into its name under the binary directory" 0 $? \
	"^llvm-cov show $P/build/app -instr-profile=$P/build/report/merged.profdata -ignore-filename-regex=/usr/.\* -num-threads=1 -format=html -output-dir=$P/build/report/html -show-directory-coverage\$" "$(grep '^llvm-cov show ' llvm/calls)"
expect "coverage: the profiles being those of that directory, and no other of the build" 0 "$(code cmp build/report/profiles.txt <(printf '%s\n' "$P/build/profiles/one.profraw"))"
out=$(cmake --build build --target clean 2>&1)
expect "coverage: the build's clean removes the report" 0 $? '^left=$' "left=$(ls build/report 2>/dev/null)"
: >llvm/calls
coverage_project Clang 'toolkeeper_coverage_report(report OBJECTS app PROFILES tests OUTPUT site/coverage)'
out=$(coverage_configure >/dev/null && cmake --build build --target app >/dev/null 2>&1 && touch build/tests/unit.profraw && cmake --build build --target report 2>&1)
expect "coverage: PROFILES and OUTPUT are taken from the binary directory" 0 $? \
	"^llvm-profdata merge -sparse -f $P/build/site/coverage/profiles.txt -o $P/build/site/coverage/merged.profdata\$" "$(head -n 1 llvm/calls)"
: >llvm/calls
coverage_project Clang 'add_library(parts OBJECT app.c)
toolkeeper_coverage_report(report OBJECTS flags app parts GROUPS app /src)'
out=$(coverage_configure 2>&1 && cmake --build build --target app >/dev/null 2>&1 && touch build/profiles/one.profraw && cmake --build build --target report 2>&1)
expect "coverage: an interface or object library among OBJECTS has no file and is left out, its code being in what uses it" 0 $? \
	"^llvm-cov show $P/build/app -instr-profile=$P/build/report/merged.profdata -num-threads=1 -format=html -output-dir=$P/build/report/html -show-directory-coverage\$" "$(grep '^llvm-cov show ' llvm/calls)"
# shellcheck disable=SC2016
expect "coverage: GROUPS gives the figures of a target's source directory, and of a directory, a row each" 0 0 \
	'^| `.` | - | - | - | - | - | | `/src` | 57.50% | 100.00% | - | 60.00% | - | $' "$(printf '%s\n' "$out" | grep '^| `' | tr '\n' ' ')"
: >llvm/calls
coverage_project Clang 'toolkeeper_coverage_report(report OBJECTS app FLOORS lines=50 functions=100)'
out=$(coverage_configure 2>&1 && cmake --build build --target app >/dev/null 2>&1 && touch build/profiles/one.profraw && cmake --build build --target report 2>&1)
expect "coverage: figures at or over the FLOORS pass" 0 $? '^| ' "$out"
coverage_project Clang 'toolkeeper_coverage_report(report OBJECTS app FLOORS lines=99 functions=100)'
out=$(coverage_configure 2>&1 && cmake --build build --target app >/dev/null 2>&1 && touch build/profiles/one.profraw && cmake --build build --target report 2>&1)
expect "coverage: and one under its floor fails the target and is named" 1 "$(($? != 0))" 'lines.* 99' "$(printf '%s\n' "$out" | grep '^toolkeeper: ')"
coverage_refused "a report of no objects is refused" 'toolkeeper: toolkeeper_coverage_report(report) takes the instrumented targets after OBJECTS' Clang 'toolkeeper_coverage_report(report)'
coverage_refused "so is OBJECTS with none after it" 'toolkeeper_coverage_report(report OBJECTS): OBJECTS has no value' Clang 'toolkeeper_coverage_report(report OBJECTS)'
printf '[tool.quick]\nrun = "true"\n' >toolkeeper.toml
coverage_project Clang 'toolkeeper_coverage_report(report OBJECTS app)
if(TARGET report)
  message(FATAL_ERROR "a target was made")
endif()'
out=$(coverage_configure)
expect "coverage: where the manifest names no llvm-cov no report target is made, and the configure step says so" 0 $? \
	'^-- toolkeeper: no coverage report target is made: llvm-cov is not usable here: the manifest has no .tool.llvm-cov.$' "$out"
coverage_refused "with REQUIRED the configure step stops there instead" 'toolkeeper: llvm-cov is REQUIRED and not usable here: the manifest has no .tool.llvm-cov.' Clang 'toolkeeper_coverage_report(report OBJECTS app REQUIRED)'

# --- toolkeeper_ccache() and the clang-tidy functions, with stand-ins --------------------
# The stand-in for ccache records the command it is given and runs it, so
# the compiler compiles. The one for clang-tidy records its arguments and
# fails while a file named refuse is beside it. A copy of each stands for
# a program the build names itself.
place beside
mkdir -p inc cuda/include
cat >ccache <<'S'
#!/bin/sh
printf '%s\n' "$*" >>"$0.calls"
exec "$@"
S
cp ccache own
cat >clang-tidy <<'S'
#!/bin/sh
printf '%s\n' "$*" >>"$0.calls"
echo "a finding of ${0##*/}"
[ ! -e "$0.refuse" ]
S
cp clang-tidy own-tidy
chmod +x ccache own clang-tidy own-tidy
printf 'int main(void) { return 0; }\n' >app.c
: >k.cu
printf 'Checks: "-*,bugprone-*"\n' >tidy.yaml
printf '[tool.ccache]\nbin = "%s/ccache"\n[tool.clang-tidy]\nbin = "%s/clang-tidy"\nconfig = "tidy.yaml"\nargs = ["--quiet"]\n' "$P" "$P" >toolkeeper.toml
beside_project() { # <the calls ahead of the target> [<those after it>]
	cat >CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.24)
project(p C)
include("$EXAMPLES/../cmake/Toolkeeper.cmake")
toolkeeper_init()
option(CACHED "Start the compiler through ccache" ON)
$1
add_executable(app app.c)
${2:-}
T
}
# The text ends with the number of commands each stand-in was given.
beside_build() { # <cmake option>...: configure and build
	local log rc
	log=$(cmake -S . -B build -Wno-dev -DTOOLKEEPER_EXECUTABLE="$TK" "$@" 2>&1 && cmake --build build 2>&1)
	rc=$?
	printf '%s\nccache=%s own=%s clang-tidy=%s\n' "$log" "$(lines_of ccache.calls)" "$(lines_of own.calls)" "$(lines_of clang-tidy.calls)"
	return $rc
}
beside_refused() { # <label> <reason pattern> <the calls ahead of the target> [<those after it>]
	beside_project "$3" "${4:-}"
	unconfigured "$1" "$2"
}
beside_project 'if(CACHED)
  toolkeeper_ccache()
endif()'
out=$(beside_build)
expect "ccache: the compiler is started through the manifest's ccache, and the program is built" 0 "$(code build/app)" \
	" -o CMakeFiles/app.dir/app.c.o -c $P/app.c ccache=1 own=0 clang-tidy=0$" "$(cat ccache.calls) $(printf '%s\n' "$out" | tail -n 1)"
expect "ccache: the configure step names the languages and the program" 0 0 "^-- toolkeeper: ccache for C CXX OBJC OBJCXX CUDA: $P/ccache$" "$out"
printf 'int main() { return 0; }\n' >plus.cpp
beside_project 'toolkeeper_ccache()' 'enable_language(CXX)
add_executable(plus plus.cpp)'
rm -rf build ccache.calls
out=$(beside_build)
expect "ccache: a C++ compile is started through it as a C one is" 0 $? "^1 1 ccache=2 own=0 clang-tidy=0\$" \
	"$(grep -c -- " -c $P/app.c\$" ccache.calls) $(grep -c -- " -c $P/plus.cpp\$" ccache.calls) $(printf '%s\n' "$out" | tail -n 1)"
beside_project 'if(CACHED)
  toolkeeper_ccache()
endif()'
rm -rf build ccache.calls
out=$(beside_build)
printf 'int main(void) { return 1; }\n' >app.c
out=$(beside_build -DCACHED=OFF)
expect "ccache: a build directory that had it, configured without the call, compiles without it" 1 "$(code build/app)" '^ccache=1 own=0 clang-tidy=0$' "$out"
rm -rf build ccache.calls
out=$(beside_build -DCMAKE_C_COMPILER_LAUNCHER="$P/own")
expect "ccache: a launcher the build names already is kept, and the configure step says so" 0 $? \
	"^-- toolkeeper: CMAKE_C_COMPILER_LAUNCHER is $P/own, which is kept ccache=0 own=1 clang-tidy=0$" \
	"$(printf '%s\n' "$out" | grep -e 'which is kept$' -e '^ccache=' | tr '\n' ' ' | sed 's/ $//')"
rm -rf build own.calls
beside_project 'toolkeeper_ccache()
toolkeeper_ccache()'
out=$(beside_build)
expect "ccache: called again where it is in effect, it has no launcher to keep and says nothing more" 0 $? '^1 0$' \
	"$(printf '%s\n' "$out" | grep -c '^-- toolkeeper: ccache for') $(printf '%s\n' "$out" | grep -c 'which is kept$')"
rm -rf build ccache.calls
beside_refused "ccache: a word no keyword takes is refused" 'toolkeeper_ccache(fast): no keyword takes fast. Usage: toolkeeper_ccache(.REQUIRED])' 'toolkeeper_ccache(fast)'
rm -rf build
beside_project 'toolkeeper_clang_tidy()'
out=$(beside_build)
expect "clang-tidy: it runs beside the compile with the manifest's config and args, then the source and the compiler's command" 0 $? \
	"^--config-file=$P/tidy.yaml --quiet .*$P/app.c -- .* -c $P/app.c ccache=0 own=0 clang-tidy=1$" "$(cat clang-tidy.calls) $(printf '%s\n' "$out" | tail -n 1)"
expect "clang-tidy: the configure step names the languages and the program" 0 0 "^-- toolkeeper: clang-tidy for C CXX OBJC OBJCXX: $P/clang-tidy$" "$out"
touch clang-tidy.refuse
printf 'int main(void) { return 0; }\n' >app.c
out=$(beside_build)
expect "clang-tidy: one that fails, as on a warning it treats as an error, fails the compile, and what it printed is shown" 1 "$(($? != 0))" '^a finding of clang-tidy$' "$out"
rm clang-tidy.refuse
rm -rf build clang-tidy.calls
beside_project 'toolkeeper_ccache()
toolkeeper_clang_tidy()'
out=$(beside_build)
expect "clang-tidy: with ccache also asked for, each is given the compile" 0 $? '^ccache=1 own=0 clang-tidy=1$' "$out"
rm -rf build ccache.calls clang-tidy.calls
out=$(beside_build -DCMAKE_C_CLANG_TIDY="$P/own-tidy")
expect "clang-tidy: a clang-tidy the build names already is kept" 0 $? "^-- toolkeeper: CMAKE_C_CLANG_TIDY is $P/own-tidy, which is kept ccache=1 own=0 clang-tidy=0 1$" \
	"$(printf '%s\n' "$out" | grep -e 'which is kept$' -e '^ccache=' | tr '\n' ' ')$(wc -l <own-tidy.calls)"
rm -rf build ccache.calls own-tidy.calls
beside_project 'toolkeeper_clang_tidy(LANGUAGES CXX)'
out=$(beside_build)
expect "clang-tidy: LANGUAGES names the languages it checks" 0 $? '^ccache=0 own=0 clang-tidy=0$' "$out"
beside_refused "clang-tidy: LANGUAGES without a language is refused" 'toolkeeper_clang_tidy(LANGUAGES): LANGUAGES has no value' 'toolkeeper_clang_tidy(LANGUAGES)'
beside_project 'toolkeeper_clang_tidy(LANGUAGES C)'
out=$(beside_build -DCMAKE_C_CLANG_TIDY="$P/own-tidy")
expect "clang-tidy: where each language named has one already, none is said to be given the manifest's" 0 $? '^0$' \
	"$(printf '%s\n' "$out" | grep -c '^-- toolkeeper: clang-tidy for')"
rm -rf build own-tidy.calls
# The CUDA sources of a target. The toolkit is where the project's CUDA
# language found it, which the cases say themselves: no CUDA compiler is
# needed to read what clang-tidy is given. The stand-in also records what
# the directories searched last hold while it runs; those toolkeeper makes
# are in a temporary directory of the case's own.
cat >>clang-tidy <<'S'
rc=$?
for word; do
	[ "$last" = -idirafter ] && ls "$word" >>"$0.last" 2>/dev/null
	last=$word
done
exit $rc
S
mkdir tmp
export TMPDIR="$P/tmp"
toolkit="set(CMAKE_CUDA_COMPILER_TOOLKIT_ROOT \"$P/cuda\")"
after="-idirafter $P/cuda/include/cccl -idirafter $P/tmp/toolkeeper-[0-9]*-0"
rm -rf build
beside_project "$toolkit" 'target_include_directories(app PRIVATE inc)
target_compile_definitions(app PRIVATE ONE=1 TWO)
set_target_properties(app PROPERTIES CUDA_STANDARD 17 CXX_STANDARD 20 CUDA_ARCHITECTURES "89-real;90")
toolkeeper_clang_tidy_cuda(app FILES k.cu ARGS --header-filter=.*)'
out=$(beside_build)
expect "clang-tidy: a CUDA source is checked when its target is linked, with Clang's own command for it, written from the target and the toolkit" 0 $? \
	"^--config-file=$P/tidy.yaml --quiet --quiet --header-filter=.\* $P/k.cu -- -x cuda -Wno-unknown-cuda-version --cuda-path=$P/cuda --cuda-gpu-arch=sm_89 $after -std=c++17 -I$P/inc -DONE=1 -DTWO$" \
	"$(cat clang-tidy.calls)"
expect "clang-tidy: a header Clang's CUDA headers include and newer toolkits lack is there, searched last, and gone afterwards" 0 0 \
	'^texture_fetch_functions.h 0$' "$(cat clang-tidy.last) $(find tmp -mindepth 1 | wc -l)"
out=$(beside_build)
expect "clang-tidy: a build with nothing to link does not check it again" 0 $? '^ccache=0 own=0 clang-tidy=1$' "$out"
rm -rf build clang-tidy.calls
beside_project "$toolkit" 'set_target_properties(app PROPERTIES CXX_STANDARD 20)
toolkeeper_clang_tidy_cuda(app FILES k.cu)'
out=$(beside_build)
expect "clang-tidy: the C++ standard serves where no CUDA one is set; a target without include directories, definitions or architectures adds none" 0 $? \
	"^--config-file=$P/tidy.yaml --quiet --quiet $P/k.cu -- -x cuda -Wno-unknown-cuda-version --cuda-path=$P/cuda $after -std=c++20$" "$(cat clang-tidy.calls)"
touch clang-tidy.refuse
printf 'int main(void) { return 1; }\n' >app.c
out=$(beside_build)
expect "clang-tidy: a finding in a CUDA source fails the build" 1 "$(($? != 0))" '^a finding of clang-tidy$' "$out"
beside_project "$toolkit" 'toolkeeper_clang_tidy_cuda(app FILES k.cu REPORT)'
out=$(beside_build)
expect "clang-tidy: with REPORT it is printed and the build goes on" 0 $? '^a finding of clang-tidy$' "$out"
rm clang-tidy.refuse
beside_refused "clang-tidy: without the CUDA toolkit the CUDA sources are refused" \
	'toolkeeper: toolkeeper_clang_tidy_cuda(app) needs the CUDA toolkit, which the project.s CUDA language finds: enable that language first' \
	'' 'toolkeeper_clang_tidy_cuda(app FILES k.cu)'
beside_refused "clang-tidy: so is a call that names no CUDA source" 'toolkeeper: toolkeeper_clang_tidy_cuda(app) takes the CUDA sources after FILES' "$toolkit" 'toolkeeper_clang_tidy_cuda(app)'
beside_refused "clang-tidy: and one whose name is no target" 'toolkeeper: toolkeeper_clang_tidy_cuda(nosuch) names no target' "$toolkit" 'toolkeeper_clang_tidy_cuda(nosuch FILES k.cu)'
# A build for another machine reads that machine's headers under the
# sysroot its toolchain file names, and so must Clang.
printf 'set(CMAKE_SYSROOT /)\n' >cross.cmake
rm -rf build clang-tidy.calls
beside_project "$toolkit" 'toolkeeper_clang_tidy_cuda(app FILES k.cu)'
out=$(beside_build -DCMAKE_TOOLCHAIN_FILE="$P/cross.cmake")
expect "clang-tidy: under a toolchain file that names a sysroot, Clang is given it" 0 $? " --cuda-path=$P/cuda $after --sysroot=/\$" "$(cat clang-tidy.calls)"
rm cross.cmake
# The command the function runs, as a build without CMake calls it: its
# exit code, then what clang-tidy was given.
tidied() { # <toolkeeper argument>...
	local rc
	rm -f clang-tidy.calls
	"$TK" clang-tidy "$@" >out 2>&1
	rc=$?
	printf '%s %s' "$rc" "$(cat clang-tidy.calls 2>/dev/null)"
}
lead="--config-file=$P/tidy.yaml --quiet --quiet"
expect "clang-tidy: the command gives it the manifest's config and args, then the sources and the compiler's arguments as written" 0 0 \
	"^0 $lead --fix app.c k.cu -- -std=c11 -DNAME=a b\$" "$(tidied -- --fix app.c k.cu -- -std=c11 "-DNAME=a b")"
expect "clang-tidy: with --cuda the compiler's arguments follow those that make Clang read CUDA; the toolkit is taken from where toolkeeper was started, the architecture by either name" 0 0 \
	"^0 $lead k.cu -- -x cuda -Wno-unknown-cuda-version --cuda-path=$P/cuda --cuda-gpu-arch=sm_75 $after -Iinc\$" "$(tidied --cuda cuda --cuda-arch sm_75 -- k.cu -- -Iinc)"
expect "clang-tidy: and they are there where the call has none of its own" 0 0 \
	"^0 $lead k.cu -- -x cuda -Wno-unknown-cuda-version --cuda-path=$P/cuda $after\$" "$(tidied --cuda cuda -- k.cu)"
touch clang-tidy.refuse
expect "clang-tidy: the command exits 1 on a failure, and has shown it" 0 0 '^1 .* a finding of clang-tidy$' "$(tidied -- app.c --) $(cat out)"
expect "clang-tidy: with --on-finding report it is shown and is no error" 0 0 '^0 .* a finding of clang-tidy$' "$(tidied --on-finding report -- app.c --) $(cat out)"
cp toolkeeper.toml kept.toml
printf 'on_finding = "report"\n' >>toolkeeper.toml
expect "clang-tidy: nor is it where the manifest has findings reported" 0 0 '^0 .* a finding of clang-tidy$' "$(tidied -- app.c --) $(cat out)"
expect "clang-tidy: unless the call has them fail" 0 0 '^1 .* a finding of clang-tidy$' "$(tidied --on-finding fail -- app.c --) $(cat out)"
mv kept.toml toolkeeper.toml
rm clang-tidy.refuse
expect "clang-tidy: the command without a source is refused" 0 0 '^2  toolkeeper: clang-tidy takes its sources after .--.: none is given$' "$(tidied) $(cat out)"
expect "clang-tidy: so is a GPU architecture without a toolkit" 0 0 '^2  toolkeeper: --cuda-arch needs --cuda$' "$(tidied --cuda-arch 89 -- k.cu) $(cat out)"
expect "clang-tidy: and a toolkit that is not there" 0 0 "^2  toolkeeper: --cuda $P/nosuch: not a directory\$" "$(tidied --cuda nosuch -- k.cu) $(cat out)"
# A project built inside another has its sources checked by its own build.
mkdir inner
printf 'int inner(void) { return 0; }\n' >inner/inner.c
cat >inner/CMakeLists.txt <<'T'
project(inner C)
toolkeeper_clang_tidy(REQUIRED)
add_library(inner STATIC inner.c)
toolkeeper_clang_tidy_cuda(inner FILES k.cu)
T
rm -rf build clang-tidy.calls
beside_project "$toolkit"'
add_subdirectory(inner)'
out=$(beside_build)
expect "clang-tidy: in a project built inside another neither function checks a source, and the configure step says so once" 0 $? '^1 ccache=0 own=0 clang-tidy=0$' \
	"$(printf '%s\n' "$out" | grep -c '^-- toolkeeper: clang-tidy checks no source of inner, which is not the top-level project$') $(printf '%s\n' "$out" | tail -n 1)"
unset TMPDIR
# An argument of the manifest's is one element of the command CMake holds
# as a list, which is divided at each semicolon that as many [ as ] stand
# ahead of and no backslash stands before.
printf '[tool.clang-tidy]\nbin = "%s/clang-tidy"\nargs = ["--header-filter=inc/[^/]*[.]h", "--line-filter=a\\\\b"]\n' "$P" >toolkeeper.toml
rm -rf build clang-tidy.calls
beside_project 'toolkeeper_clang_tidy()'
out=$(beside_build)
expect "clang-tidy: arguments of the manifest's with as many [ as ], as a pattern has, and with a backslash inside reach it whole" 0 $? \
	'^--header-filter=inc/\[^/\]\*\[.\]h --line-filter=a\\b --extra-arg-before=' "$(cat clang-tidy.calls)"
# A quote would end the word the fragment writes, and a dollar sign with
# braces would be read as a variable of the project's.
cat >toolkeeper.toml <<T
[tool.clang-tidy]
bin = "$P/clang-tidy"
args = ['--checks="-*"', '--header-filter=\${CMAKE_SOURCE_DIR}\$']
T
rm -rf build clang-tidy.calls
out=$(beside_build)
expect "clang-tidy: and so do a quote and a dollar sign, which is no variable of the build's" 0 $? \
	"^--checks=\"-\\*\" --header-filter=\\\${CMAKE_SOURCE_DIR}\\\$ --extra-arg-before=" "$(cat clang-tidy.calls)"
for bad in '--checks=[' 'a]b[c]' 'one;two' "ends\\\\"; do
	printf '[tool.clang-tidy]\nbin = "%s/clang-tidy"\nargs = ["%s", "next"]\n' "$P" "$bad" >toolkeeper.toml
	"$TK" cmake >out 2>err
	expect "clang-tidy: the argument \`$bad\`, which would join the command's words or divide one, is refused, and no fragment is written" 2 $? \
		'^0 toolkeeper: tool .clang-tidy.: .* fragment cannot carry$' "$(wc -c <out) $(cat err)"
done
rm out err
# What the catalogue places ahead of a configuration is the build's too
# where the manifest runs the tool with a command of its own.
printf '[tiers]\nt = ""\n[tool.clang-tidy]\nbin = "%s/clang-tidy"\nconfig = "tidy.yaml"\nrun = ["sh", "-c", "exit 0"]\ntiers = ["t"]\n' "$P" >toolkeeper.toml
rm -rf build clang-tidy.calls
out=$(beside_build)
expect "clang-tidy: under a manifest that runs it with a command of its own, the build's call still begins with the manifest's config" 0 $? \
	"^--config-file=$P/tidy.yaml --extra-arg-before=" "$(cat clang-tidy.calls)"
# Tools a build cannot call: a ccache that is not installed, and a
# clang-tidy at another version than the manifest wants.
mkdir old
stand_in old/clang-tidy "LLVM version 18.1.3" "exit 1"
printf '[tool.ccache]\nbin = "%s/old/ccache"\n[tool.clang-tidy]\nbin = "%s/old/clang-tidy"\nversion = "21"\n' "$P" "$P" >toolkeeper.toml
rm -rf build ccache.calls clang-tidy.calls
beside_project "$toolkit"'
toolkeeper_ccache()
toolkeeper_clang_tidy()' 'toolkeeper_clang_tidy_cuda(app FILES k.cu)'
out=$(beside_build)
expect "ccache: one that is not installed starts no compiler, the build goes on, and the configure step says so" 0 $? '^1 ccache=0 own=0 clang-tidy=0$' \
	"$(printf '%s\n' "$out" | grep -c "^-- toolkeeper: the compiler is not cached: ccache is not usable here: .$P/old/ccache. is not installed, or not executable\$") $(printf '%s\n' "$out" | tail -n 1)"
expect "clang-tidy: one at another version checks nothing, and the configure step says so in one line for both functions" 0 0 '^1 1$' \
	"$(printf '%s\n' "$out" | grep -c '^-- toolkeeper: no source is checked beside its compile: clang-tidy is not usable here: installed 18.1.3, wanted 21$') $(printf '%s\n' "$out" | grep -c 'clang-tidy is not usable')"
beside_refused "ccache: with REQUIRED the configure step stops there instead" "toolkeeper: ccache is REQUIRED and not usable here: .$P/old/ccache. is not installed, or not executable" 'toolkeeper_ccache(REQUIRED)'
beside_refused "clang-tidy: and so for clang-tidy beside the compile" 'toolkeeper: clang-tidy is REQUIRED and not usable here: installed 18.1.3, wanted 21' 'toolkeeper_clang_tidy(REQUIRED)'
beside_refused "clang-tidy: and on the CUDA sources" 'toolkeeper: clang-tidy is REQUIRED and not usable here: installed 18.1.3, wanted 21' "$toolkit" 'toolkeeper_clang_tidy_cuda(app FILES k.cu REQUIRED)'

# --- the command, ccache and sccache commands, with stand-ins ----------------------------
# The stand-in records each call and starts the compiler it is given, past
# the settings ahead of it as ccache takes them.
rm -rf "$W/cache"
mkdir -p "$W/cache/two words"
cd "$W/cache" || {
	echo "check.sh: could not enter $W/cache" >&2
	exit 2
}
cat >ccache <<'S'
#!/bin/sh
printf '%s\n' "$*" >>"$0.calls"
[ ! -e "$0.refuse" ] || exit 3
case $1 in -*) exit ;; esac
while :; do case $1 in *=*) shift ;; *) break ;; esac done
exec "$@"
S
chmod +x ccache
cp ccache sccache
cp ccache "two words/ccache"
printf 'int main(void) { return 0; }\n' >app.c
printf '[tool.ccache]\nbin = "%s/ccache"\nargs = ["max_size=5G", "compression=false"]\n[tool.sccache]\nbin = "%s/sccache"\n' "$PWD" "$PWD" >toolkeeper.toml
# shellcheck disable=SC2016
printf 'CC := $(shell "%s" command ccache) cc\napp: app.c\n\t$(CC) -o $@ app.c\n' "$TK" >Makefile
out=$("$TK" command ccache 2>&1)
expect "command: a tool's path and the manifest's args are printed, each word a line" 0 $? \
	"^$PWD/ccache;max_size=5G;compression=false$" "$(printf '%s' "$out" | tr '\n' ';')"
out=$("$TK" command sccache 2>&1)
expect "command: a tool without args is its path alone, as RUSTC_WRAPPER takes it" 0 $? "^$PWD/sccache$" "$out"
out=$(make 2>&1)
expect "ccache: a Makefile starts its compiler through what was printed" 0 "$(code ./app)" '^max_size=5G compression=false cc -o app app.c$' "$(cat ccache.calls)"
printf 'cmake_minimum_required(VERSION 3.24)\nproject(p C)\ninclude("%s/../cmake/Toolkeeper.cmake")\ntoolkeeper_init()\ntoolkeeper_ccache()\nadd_executable(app app.c)\n' "$EXAMPLES" >CMakeLists.txt
rm -f ccache.calls
out=$(cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1 && cmake --build build 2>&1)
expect "ccache: toolkeeper_ccache() starts the compiler with the same words" 0 $? '^max_size=5G compression=false /.* -c .*/app.c$' "$(cat ccache.calls)"
rm -f ccache.calls
for o in --stats --zero --clear; do "$TK" ccache $o || echo "failed $o" >>ccache.calls; done
for o in --stats --zero; do "$TK" sccache $o || echo "failed $o" >>sccache.calls; done
expect "ccache, sccache: statistics, zeroing and clearing are each one call of the tool, without the manifest's args" 0 0 \
	'^--show-stats --zero-stats --clear --show-stats --zero-stats [.]$' "$(cat ccache.calls sccache.calls | tr '\n' ' ')."
out=$("$TK" sccache --clear 2>&1)
expect "sccache: it has no way to empty its cache, so --clear is refused" 2 $? '^toolkeeper: --clear does not apply to .sccache., but to .[a-z]' "$out"
out=$("$TK" ccache --stats --zero 2>&1)
expect "ccache: two things at once are refused" 2 $? '^toolkeeper: ccache takes one of --stats, --zero and --clear$' "$out"
touch ccache.refuse
"$TK" ccache --stats
expect "ccache: a ccache that fails is exit 1" 1 $?
rm ccache.refuse
printf '[tool.ccache]\nbin = "%s/two words/ccache"\n' "$PWD" >toolkeeper.toml
out=$("$TK" command ccache 2>&1)
expect "command: a path with a space is one line, without quotes" 0 $? "^$PWD/two words/ccache$" "$out"
printf '[tool.ccache]\nbin = "%s/gone"\n' "$PWD" >toolkeeper.toml
out=$("$TK" command ccache 2>err)
expect "command: where the tool is not installed nothing is printed, and the reason is on standard error" 2 $? \
	"^ toolkeeper: ccache: .$PWD/gone. is not installed, or not executable$" "$out $(cat err)"
rm -f app
out=$(make 2>&1)
expect "ccache: and the Makefile compiles without it" 0 "$(code ./app)" '^cc -o app app.c$' "$out"
stand_in doxygen "1.9.8" "true"
printf 'INPUT = .\n' >Doxyfile
printf '[tool.doxygen]\nbin = "%s/doxygen"\nconfig = "Doxyfile"\nargs = ["-q"]\n' "$PWD" >d.toml
out=$("$TK" command doxygen --manifest d.toml 2>&1)
expect "command: a tool that takes its configuration as a word is given the manifest's config so, ahead of the args" 0 $? \
	"^$PWD/doxygen;$PWD/Doxyfile;-q$" "$(printf '%s' "$out" | tr '\n' ';')"
bad_manifest "a config for a build tool that reads none is refused, as for a check" \
	'tool .upx.: the catalogue knows no option that names its .config.' $'[tool.upx]\nversion = "5.1.0"\nconfig = "upx.conf"'
out=$("$TK" command sccache 2>&1)
expect "command: a tool the manifest does not name is refused" 2 $? '^toolkeeper: the manifest has no .tool.sccache.$' "$out"
out=$("$TK" command 2>&1)
expect "command: so is a call without a tool" 2 $? '^toolkeeper: command takes one tool: ' "$out"
out=$("$TK" command ccache ccache 2>&1)
expect "command: and one with two" 2 $? '^toolkeeper: command takes one tool: ' "$out"
printf '[tool.own]\nrun = "true"\n[tool.clang-tidy]\nbin = "%s/ccache"\nconfig = "tidy.yaml"\n' "$PWD" >toolkeeper.toml
out=$("$TK" command clang-tidy 2>&1)
expect "command: a check that a build calls too is given the manifest's config" 0 $? "^$PWD/ccache;--config-file=$PWD/tidy.yaml$" "$(printf '%s' "$out" | tr '\n' ';')"
out=$("$TK" command own 2>&1)
expect "command: a tool no build calls is refused, with what runs it" 2 $? '^toolkeeper: no build calls own: .toolkeeper run --tool own. runs it$' "$out"
printf '[tool.ccache]\nbin = "%s/ccache"\nargs = ["a\\nb"]\n' "$PWD" >toolkeeper.toml
out=$("$TK" command ccache 2>&1)
expect "command: an argument with a line break, which would be two words, is refused" 2 $? '^toolkeeper: ccache: .*holds a line break' "$out"

# --- sanitizer builds ---------------------------------------------------------------
# The flags `toolkeeper flags sanitizers` prints, in a directory with no manifest,
# and a C program with a signed overflow built with them: by a Makefile, and
# through toolkeeper_sanitizers() by CMake, run as a project command.
fresh
gives() { # <label> <wanted line> <arguments>...
	local label=$1 want=$2 out
	shift 2
	out=$("$TK" flags sanitizers "$@" 2>&1)
	expect "sanitizers: $label" 0 $? "^\[$want\]\$" "[$(printf '%s' "$out" | tr '\n' ' ')]"
}
gives "the flags of two, a short name and the compiler's own, as words" \
	"-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer" asan undefined
gives "and the link is given the same" \
	"-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer" --link asan,undefined
gives "with --rust they are those of rustc" "-Zsanitizer=address -Cforce-frame-pointers=yes" asan --rust
gives "and with none named there are none" "" ""
out=$("$TK" flags sanitizers "address;ls" 2>&1)
expect "sanitizers: a name a shell would read as more than a word is refused" 2 $? 'is not the name of a sanitizer' "$out"
out=$("$TK" flags sanitizers asan --manifest toolkeeper.toml 2>&1)
expect "sanitizers: no manifest is read, and one named is refused" 2 $? '^toolkeeper: flags reads no manifest' "$out"
cat >CMakeLists.txt <<T
cmake_minimum_required(VERSION 3.24)
project(edge LANGUAGES C)
include("$EXAMPLES/../cmake/Toolkeeper.cmake")
# A variable of the project's own, which no name of a sanitizer is read through.
set(_undefined nosuch)
toolkeeper_sanitizers(\${NAMED})
add_executable(overflow overflow.c)
T
cat >overflow.c <<'T'
#include <limits.h>
int main(int argc, char **argv) {
	int big = INT_MAX;
	(void)argv;
	big += argc;
	return big == 0;
}
T
cat >Makefile <<'T'
SANITIZERS := $(shell "$(TOOLKEEPER)" flags sanitizers "$(SANITIZER)")
ifneq ($(.SHELLSTATUS),0)
$(error no flags for the sanitizers $(SANITIZER))
endif
made: overflow.c
	$(CC) $(CFLAGS) $(SANITIZERS) -o $@ $<
T
made=""
for sanitizer in "" ubsan "a;b"; do
	make -B TOOLKEEPER="$TK" SANITIZER="$sanitizer" made >make.log 2>&1 && ./made 2>>make.log
	made="$made$? $(grep -c 'runtime error: signed integer overflow' make.log), "
done
expect "sanitizers: a Makefile builds plain with none named, with the one named, and stops at a name refused" 0 0 '^0 0, 1 1, 2 0, $' "$made"
built() { # <name> <cmake options>: a tool that configures, builds and runs the program
	cat <<T
[tool.$1]
run = ["sh", "-c", "cmake -S . -B build/$1 '-DTOOLKEEPER_EXECUTABLE=$TK' $2 >/dev/null && cmake --build build/$1 && build/$1/overflow"]
T
}
{
	built plain "-DTOOLKEEPER_SANITIZER="
	built commas "-DTOOLKEEPER_SANITIZER=undefined,float-divide-by-zero"
	built semicolons "'-DTOOLKEEPER_SANITIZER=float-divide-by-zero;undefined'"
	built nosuch "-DTOOLKEEPER_SANITIZER=nosuch"
	built short "-DTOOLKEEPER_SANITIZER=ubsan"
	built mixed "-DTOOLKEEPER_SANITIZER=float-divide-by-zero,ubsan"
	built named "-DNAMED=ubsan -DTOOLKEEPER_SANITIZER=nosuch"
} >san.toml
out=$("$TK" run --manifest san.toml --tool plain 2>&1)
expect "sanitizers: none named, the program with the overflow exits 0" 0 $? "^plain .* pass$" "$out"
for form in commas semicolons; do
	out=$("$TK" run --manifest san.toml --tool $form 2>&1)
	expect "sanitizers: two named between $form, the overflow is reported and fails the tool" 1 $? "runtime error: signed integer overflow" "$out"
done
out=$("$TK" run --manifest san.toml --tool nosuch 2>&1)
expect "sanitizers: a name the compiler does not know stops the configure step, in the compiler's words" 1 $? "toolkeeper: the C compiler builds no program with -fsanitize=nosuch" "$out"
out=$("$TK" run --manifest san.toml --tool short 2>&1)
expect "sanitizers: a short name is the sanitizer so called" 1 $? "runtime error: signed integer overflow" "$out"
out=$("$TK" run --manifest san.toml --tool mixed 2>&1)
expect "sanitizers: and so it is between commas, after a name of the compiler's" 1 $? "runtime error: signed integer overflow" "$out"
out=$(cmake -S . -B build/flags -DTOOLKEEPER_EXECUTABLE="$TK" -DTOOLKEEPER_SANITIZER=ubsan 2>&1 && cmake --build build/flags --verbose 2>&1)
expect "sanitizers: the compile and the link are each given the sanitizers, no recovery and frame pointers" 0 $? '^2$' \
	"$(printf '%s\n' "$out" | grep -c -e ' -fsanitize=undefined -fno-sanitize-recover=all -fno-omit-frame-pointer ')"
out=$("$TK" run --manifest san.toml --tool named 2>&1)
expect "sanitizers: named in the call, they are the ones built with, and the cache entry is not read" 1 $? "runtime error: signed integer overflow" "$out"
# A compiler without the runtime: it compiles with the sanitizer and links
# nothing with it, until the runtime is there.
cat >bare-cc <<T
#!/bin/sh
case " \$* " in
*" -c "*) ;;
*" -fsanitize="*) [ -e "$PWD/runtime" ] || { echo "ld: cannot find libclang_rt" >&2; exit 1; } ;;
esac
exec cc "\$@"
T
chmod +x bare-cc
bare() { cmake -S . -B build/bare -DCMAKE_C_COMPILER="$PWD/bare-cc" -DTOOLKEEPER_EXECUTABLE="$TK" -DTOOLKEEPER_SANITIZER=ubsan 2>&1; }
out=$(bare)
expect "sanitizers: a runtime that is not installed stops the configure step, in the linker's words" 1 $? 'ld: cannot find libclang_rt' "$out"
touch runtime
out=$(bare)
expect "sanitizers: and once it is installed the next one in that build directory goes on" 0 $? '^-- toolkeeper: sanitizers -fsanitize=undefined ' "$out"

# --- a run's exit status, output order and batches -------------------------------
# A run's exit status, the order of its output and its batches.
fresh
cat >run.toml <<'T'
[tool.a-gone]
run = "/no/such/program"

[tool.b-finds]
run = "false"

[tool.a-slow]
run   = ["sh", "-c", "sleep 0.3; echo from-a; exit 1", "sh", "{files}"]
files = ["*.txt"]

[tool.b-fast]
run   = ["sh", "-c", "echo from-b; exit 1", "sh", "{files}"]
files = ["*.txt"]

[tool.quiet]
run   = ["sh", "-c", "echo said", "sh", "{files}"]
files = ["*.txt"]

[tool.c-mends]
run   = ["sh", "-c", "exit 0", "sh", "{files}"]
fix   = ["-c", "sleep 0.3; echo mended-c; exit 1", "sh", "{files}"]
files = ["*.txt"]

[tool.d-mends]
run   = ["sh", "-c", "exit 0", "sh", "{files}"]
fix   = ["-c", "grep -c '^mended-c$' shown >d.saw", "sh", "{files}"]
files = ["*.txt"]

[tool.count]
run   = ["sh", "-c", "echo $# >>calls", "sh", "{files}"]
files = ["n/*"]

[tool.terminal]
run = ["sh", "-c", "test -t 1 && test -t 2"]
T
out=$("$TK" run --manifest run.toml --tool a-gone --tool b-finds 2>&1)
expect "an unusable tool and a later tool's finding: exit 2, not the finding's 1" 2 $? "^b-finds .*FINDINGS$" "$out"
out=$("$TK" run --manifest run.toml --tool quiet 2>&1)
expect "a passing file tool's output is not printed" 0 $? '^0$' "$(printf '%s\n' "$out" | grep -c '^said$')"
out=$("$TK" run --manifest run.toml --tool a-slow --tool b-fast --jobs 2 2>&1)
expect "file tools' output is printed in the order of their names, whichever ends first" 1 $? '^from-a from-b $' "$(printf '%s\n' "$out" | grep '^from-' | tr '\n' ' ')"
# Fixing, a tool starts when the one before it has ended and its output has
# been written: the second tool finds the first's line in what the run has
# printed.
"$TK" run --manifest run.toml --tool c-mends --tool d-mends --fix >shown 2>&1
expect "fixing, a tool's output is written before the next tool starts" 1 $? '^1$' "$(cat d.saw)"
mkdir n
for i in $(seq 18); do : >"n/$i"; done
"$TK" run --manifest run.toml --tool count --jobs 4 >/dev/null 2>&1
expect "eighteen files and four jobs are four batches, one per job" 0 "$(code cmp <(sort calls) <(printf '3\n5\n5\n5\n'))"
# A whole-project tool has the terminal toolkeeper has: here a new one, which
# Python makes and reads.
out=$(python3 -c 'import pty, sys; sys.exit(pty.spawn(sys.argv[1:]) >> 8)' "$TK" run --manifest run.toml --tool terminal 2>&1)
expect "a whole-project tool runs with the terminal attached" 0 $? "^terminal .*pass" "$out"

# --- what a report and a summary keep ---------------------------------------------
# What a report and a summary keep.
fresh
cat >keep.toml <<'T'
[tool.advice]
run        = ["sh", "-c", "echo advice-line; exit 1"]
on_finding = "report"

[tool.exact]
run = ["sh", "-c", "head -c 262144 /dev/zero | tr '\\0' x; exit 1"]

[tool.forty]
run = ["sh", "-c", "seq 40; exit 1"]

[tool.gone]
run = "/no/such/program"

[tool.marker]
run = ["sh", "-c", "echo marker-line; exit 1"]

[tool.over]
run = ["sh", "-c", "head -c 262145 /dev/zero | tr '\\0' x; exit 1"]

[tool.ticks]
run = ["sh", "-c", "head -c $N /dev/zero | tr '\\0' '`'; exit 1"]
T
"$TK" run --manifest keep.toml --tool marker --summary s.md >/dev/null 2>&1
expect "--summary alone keeps a whole-project tool's output too" 1 $? '^marker-line$' "$(cat s.md)"
"$TK" run --manifest keep.toml --tool advice --summary sr.md >/dev/null 2>&1
expect "findings that are only reported: the summary says passed, and shows the result without the output" 0 $? \
	'^### toolkeeper: selected tools: passed .*| advice | reported | .* output=0$' "$(tr -s '\n' ' ' <sr.md)output=$(grep -c advice-line sr.md)"
"$TK" run --manifest keep.toml --tool gone --summary su.md >/dev/null 2>&1
expect "an unusable tool: the summary says a tool could not run, and why" 2 $? \
	'^### toolkeeper: selected tools: a tool could not run .*| gone | unusable: .* is not installed' "$(tr -s '\n' ' ' <su.md)"
"$TK" run --manifest keep.toml --tool forty --summary s40.md >/dev/null 2>&1
expect "a failing tool's forty lines are all in the summary, with no count of more" 1 $? '^40 0$' "$(grep -c '^[0-9][0-9]*$' s40.md) $(grep -c 'more lines' s40.md)"
# One line of backticks, longer than the summary shows of a line: the fence
# is as long as what is shown needs, whatever the length of the rest.
N=6554 "$TK" run --manifest keep.toml --tool ticks --summary t1.md >/dev/null 2>&1
N=524288 "$TK" run --manifest keep.toml --tool ticks --summary t2.md >/dev/null 2>&1
expect "a summary's size does not follow the length of a line it cuts, and the line stays fenced" 1 $? "^$(wc -c <t1.md) 6553 6554 6554$" \
	"$(wc -c <t2.md) $(($(sed -n 10p t2.md | wc -c) - 1)) $(($(sed -n 9p t2.md | wc -c) - 5)) $(($(sed -n 11p t2.md | wc -c) - 1))"
"$TK" run --manifest keep.toml --tool exact --tool over --report r.json >/dev/null 2>&1
expect "output of exactly 256 KiB is kept whole in the report, and one byte more is cut to it" 1 $? '^exact 262144 False over 262144 True$' \
	"$(python3 -c 'import json; print(*[x for t in json.load(open("r.json"))["tools"] for x in (t["name"], len(t["output"]), t["output_truncated"])])')"
printf 'bad   \n' >b.txt
git add b.txt
"$TK" run --tier commit --staged --report r.json >/dev/null 2>&1
expect "the report records the toolkeeper, the manifest, the root and what was asked, and each tool's count of files" 1 $? \
	"^1 $("$TK" --version | cut -d ' ' -f 2) $PWD/toolkeeper.toml $PWD commit True False 1 echo:0 trailing-whitespace:1\$" \
	"$(python3 -c 'import json; d = json.load(open("r.json")); print(d["schema"], d["toolkeeper"], d["manifest"], d["root"], d["tier"], d["staged"], d["fix"], d["exit_code"], *[t["name"] + ":" + str(t["files"]) for t in d["tools"]])')"

# --- the files a run is given -----------------------------------------------------
# The files a run is given, and where its tools run.
fresh
printf '\n[tool.rewrite]\nrun = ["sed", "-i", "s/x/y/", "{files}"]\nfiles = ["p*.txt"]\ntiers = ["commit"]\n' >>toolkeeper.toml
for i in $(seq 10 21); do printf 'x\n' >"p$i.txt"; done
git add p1*.txt p2*.txt
out=$("$TK" run --hook pre-commit 2>&1)
expect "twelve staged files that a tool rewrote: ten are named and the rest counted" 2 $? \
	"^toolkeeper: 12 staged file(s) were changed by a tool .*: p10.txt, .*, p19.txt and 2 more\. Stage them" "$out"
fresh
mkdir sub
manifest sub/toolkeeper.toml
printf '\n[tool.rewrite]\nrun = ["sed", "-i", "s/x/y/", "{files}"]\nfiles = ["p*.txt"]\ntiers = ["commit"]\n' >>sub/toolkeeper.toml
printf 'x\n' >sub/p.txt
git add sub
out=$(cd sub && "$TK" run --hook pre-commit 2>&1)
expect "below the repository top too, a staged file that a tool rewrote is named by its path from the root" 2 $? \
	"1 staged file(s) were changed by a tool .*: p.txt\. Stage them" "$out"
fresh
git mv a.txt renamed.txt
out=$("$TK" files --staged --tool trailing-whitespace 2>&1)
expect "a staged rename gives a tool the file under its new name" 0 $? '^trailing-whitespace	renamed.txt$' "$out"
fresh
git checkout -q -b other
printf 'theirs\n' >a.txt
git commit -q -am theirs
git checkout -q main
printf 'ours\n' >a.txt
git commit -q -am ours
git merge -q other >/dev/null 2>&1
out=$("$TK" files --tool trailing-whitespace 2>&1)
expect "a file in conflict, which the index holds once per side, is given to a tool once" 0 $? '^1$' "$(printf '%s\n' "$out" | grep -c '	a.txt$')"

# --- file order, what a path names, where a tool runs -----------------------------
# The order of a tool's files, what a path names, and where a tool runs.
fresh
printf 'x\n' >b.txt
out=$("$TK" files --tool trailing-whitespace 2>&1)
expect "a tool's files are in the order of their paths, the tracked and the untracked together" 0 $? \
	'^a.txt b.txt toolkeeper.toml $' "$(printf '%s\n' "$out" | cut -f 2 | tr '\n' ' ')"
mkdir d
printf 'x\n' >d/x.txt
git add d/x.txt
rm -r d
printf 'y\n' >d
out=$("$TK" files --tool trailing-whitespace 2>&1)
expect "a tracked file whose directory is now a file is absent, not an error" 0 $? '^1 0$' "$(printf '%s\n' "$out" | grep -c '	d$') $(printf '%s\n' "$out" | grep -c 'd/x.txt')"
mkdir -p first/dtool later
printf '#!/bin/sh\necho ran-later\n' >later/dtool
chmod +x later/dtool
printf '[tool.dtool]\nrun = "dtool"\n' >d.toml
out=$(PATH="$PWD/first:$PWD/later:$PATH" "$TK" run --manifest d.toml 2>&1)
expect "a directory of the tool's name on the path is passed over for the file after it" 0 $? '^ran-later$' "$out"
rm -r first later
printf 'bad   \n' >b.txt
printf '[tool.trailing-whitespace]\n[tool.where]\nrun = "pwd"\n' >w.toml
out=$(cd "$W" && "$TK" run --manifest repo/w.toml 2>&1)
expect "started elsewhere, a file tool reads the root's files by their paths from it" 1 $? '^b.txt: trailing whitespace$' "$out"
expect "and a whole-project tool runs in the root" 0 0 "^$PWD\$" "$out"
out=$(cd "$W" && "$TK" run --manifest repo/w.toml --tool where --summary repo/s.md 2>&1)
expect "with its output kept for a summary as well" 0 $? "^$PWD\$" "$out"

# --- what a manifest may hold -----------------------------------------------------
# What a manifest may hold, and what its keys take from the catalogue.
fresh
bad_manifest "a needs that is not compile-db is refused" 'unknown variant .other., expected .compile-db.' $'[tool.x]\nrun = "true"\nneeds = "other"'
bad_manifest "a config no option of the catalogue's names is refused" "tool .shellcheck.: the catalogue knows no option that names its .config." $'[tool.shellcheck]\nconfig = "rc"'
printf '[tool.shellcheck]\nconfig = "rc"\nargs = ["--rcfile={config}"]\n[tool.doxygen]\nconfig = "Doxyfile"\n' >config.toml
out=$("$TK" list --manifest config.toml 2>&1)
expect "one the manifest's args name is taken, and so is a provided tool's" 0 $? '^doxygen .*provided' "$out"
bad_manifest "an empty run is refused" "tool .x.: .run. is empty" $'[tool.x]\nrun = []'
bad_manifest "an on_finding that is neither fail nor report is refused" "unknown variant .warn." $'[tool.x]\nrun = "true"\non_finding = "warn"'
for name in fix doctor; do
	bad_manifest "a tool named $name is refused" ".$name. is a reserved name" "[tool.$name]"$'\nrun = "true"'
done
rm -f bad.toml
printf '[tiers]\n"t.1_a+b-c" = "x"\n[tool."A.2_d+e-f"]\nrun = "true"\ntiers = ["t.1_a+b-c"]\non_finding = "report"\n' >names.toml
out=$("$TK" list --manifest names.toml 2>&1)
expect "a tool and a tier are named with letters, digits and . _ + -" 0 $? '^A\.2_d+e-f .* t\.1_a+b-c$' "$out"
expect "list shows report for a tool whose findings are only reported" 0 0 '^A\.2_d+e-f  *any  *report  *custom ' "$out"
printf '#!/bin/sh\necho "mine $*"\ntouch ran\n' >mine.sh
chmod +x mine.sh
printf '[tool.clippy]\nbin = "./mine.sh"\n[tool.deploy]\nrun = "./mine.sh"\n' >bin.toml
out=$("$TK" run --manifest bin.toml --tool clippy 2>&1)
expect "bin replaces the executable the catalogue names for a tool" 0 $? '^mine clippy --workspace --all-targets -- -D warnings$' "$out"
rm ran
out=$("$TK" doctor --manifest bin.toml --tool deploy 2>&1)
expect "doctor does not start a project command that wants no version" 1 "$(code test -e ran)" "^deploy  *wanted any  *found -  *ok " "$out"
# A command of the manifest's own under the name of a catalogue tool that has
# a config flag and needs the compile database, and under a serial one's,
# with a stand-in for each tool on the path.
mkdir owned
stand_in owned/clang-tidy "tool 1.0" "echo catalogue"
cp owned/clang-tidy owned/mypy
cat >own.toml <<'T'
[tool.clang-tidy]
run    = ["sh", "-c", "echo own $*", "sh"]
config = "c.yaml"

[tool.mypy]
run   = ["sh", "-c", "echo $# >>calls", "sh", "{files}"]
files = ["*.py"]
T
out=$(PATH="$PWD/owned:$PATH" "$TK" run --manifest own.toml --tool clang-tidy 2>&1)
expect "a catalogue name with its own run takes no config flag and no need of a compile database" 0 $? '^own$' "$out"
for i in $(seq 9); do : >"$i.py"; done
PATH="$PWD/owned:$PATH" "$TK" run --manifest own.toml --tool mypy --jobs 4 >/dev/null 2>&1
expect "and is given its files in batches, though the catalogue's tool takes them in one invocation" 0 "$(code cmp <(sort calls) <(printf '1\n4\n4\n'))"

# --- the built-in checks at their limits ------------------------------------------
# The built-in checks.
fresh
printf '[tool.mixed-line-ending]\n[tool.trailing-whitespace]\n[tool.check-added-large-files]\n[tool.forbid-new-submodules]\n[tool.check-merge-conflict]\n' >b.toml
printf 'a\r\nb\r\nc\n' >mixed.txt
printf 'a\r\nb\r\n' >crlf.txt
out=$("$TK" run --manifest b.toml --tool mixed-line-ending 2>&1)
expect "mixed-line-ending: a file with both endings is a finding, a file with one is not" 1 $? \
	'^mixed.txt: mixed line endings $' "$(printf '%s\n' "$out" | grep ': mixed' | tr '\n' ' ')"
"$TK" run --manifest b.toml --tool mixed-line-ending --fix >/dev/null 2>&1
expect "and its fix writes the more frequent ending" 0 "$(code cmp mixed.txt <(printf 'a\r\nb\r\nc\r\n'))"
rm mixed.txt crlf.txt
printf 'x  \n\0' >early.txt
{
	head -c 7999 /dev/zero | tr '\0' x
	printf '\0 \n'
} >last.txt
{
	head -c 8000 /dev/zero | tr '\0' x
	printf '\0 \n'
} >late.txt
out=$("$TK" run --manifest b.toml --tool trailing-whitespace 2>&1)
expect "a file with a NUL in its first 8,000 bytes is left alone; with its first NUL after them it is read as text" 1 $? \
	'^late.txt: trailing whitespace $' "$(printf '%s\n' "$out" | grep ': trailing' | tr '\n' ' ')"
rm early.txt last.txt late.txt
head -c 512000 /dev/zero >at.bin
head -c 512001 /dev/zero >over.bin
git add at.bin over.bin
out=$("$TK" run --manifest b.toml --tool check-added-large-files 2>&1)
expect "an added file of exactly 500 KB passes, and one byte more is a finding" 1 $? \
	'^over.bin: 501 KB, over the 500 KB limit for an added file $' "$(printf '%s\n' "$out" | grep ' KB' | tr '\n' ' ')"
git rm -q -f --cached at.bin over.bin
rm at.bin over.bin
git update-index --add --cacheinfo "160000,$(git rev-parse HEAD),old"
git commit -q -m submodule
printf 'n\n' >new.txt
git add new.txt
out=$("$TK" run --manifest b.toml --tool forbid-new-submodules 2>&1)
expect "a submodule already committed is not a new one, whatever else the index adds" 0 $? "^forbid-new-submodules .*pass" "$out"

# --- conflict markers in a rebase and a squashed merge ----------------------------
# A rebase stops at a conflict, and stops where nothing conflicts when a
# command it runs fails: only the first leaves conflict markers.
fresh
printf '[tool.check-merge-conflict]\n' >b.toml
printf 'Title\n=======\n' >t.txt
git add t.txt
git commit -q -m heading
git checkout -q -b topic
printf 'theirs\n' >a.txt
git commit -q -am theirs
git checkout -q main
printf 'ours\n' >a.txt
git commit -q -am ours
git checkout -q topic
git rebase -q main >/dev/null 2>&1
out=$("$TK" run --manifest b.toml 2>&1)
expect "in a rebase that stopped at a conflict its markers are findings" 1 $? "^a.txt:1: merge conflict marker$" "$out"
git rebase --abort
git rebase -q --exec false HEAD~1 >/dev/null 2>&1
out=$("$TK" run --manifest b.toml 2>&1)
expect "in a rebase stopped where nothing conflicts a line of equals signs is no marker" 0 $? "^check-merge-conflict .*pass" "$out"
git rebase --abort
git rebase -q --apply main >/dev/null 2>&1
out=$("$TK" run --manifest b.toml 2>&1)
expect "a rebase that applies patches leaves no merge message, and its markers are findings too" 1 $? "^a.txt:1: merge conflict marker$" "$out"
git rebase --abort
git checkout -q main
git merge --squash topic >/dev/null 2>&1
out=$("$TK" run --manifest b.toml 2>&1)
expect "so are those of a squashed merge that left a conflict" 1 $? "^a.txt:1: merge conflict marker$" "$out"
git reset -q --hard
git checkout -q -b plain
printf 'more\n' >more.txt
git add more.txt
git commit -q -m more
git checkout -q main
git merge --squash plain >/dev/null 2>&1
out=$("$TK" run --manifest b.toml 2>&1)
expect "after a squashed merge that left none a line of equals signs is no marker" 0 $? "^check-merge-conflict .*pass" "$out"

# --- the pre-push hook, a linked hook and the image hook's user -------------------
# Hooks.
fresh
git init -q --bare "$W/remote.git"
git remote add origin "$W/remote.git"
sed -i 's/^pre-commit = "commit"$/pre-push = "commit"/' toolkeeper.toml
printf 'bad   \n' >b.txt
git add -A
git commit -q -m push
"$TK" install-hooks >/dev/null
out=$(git push -q origin main 2>&1)
expect "a push runs the pre-push hook's tier over the project's files, with nothing staged, and a finding stops it" 1 $? "^b.txt: trailing whitespace$" "$out"
"$TK" remove-hooks >/dev/null 2>&1
expect "remove-hooks removes the pre-push hook as well" 1 "$(code test -e .git/hooks/pre-push)"
rm -rf "$W/remote.git"
fresh
"$TK" install-hooks >/dev/null
mv .git/hooks/pre-commit "$W/moved-hook"
ln -s "$W/moved-hook" .git/hooks/pre-commit
out=$("$TK" install-hooks 2>&1)
expect "a symlink to a script toolkeeper wrote is not written through" 2 $? "not written by toolkeeper" "$out"
"$TK" remove-hooks >/dev/null 2>&1
expect "and remove-hooks leaves the symlink" 0 "$(code test -L .git/hooks/pre-commit)"
rm -f .git/hooks/pre-commit "$W/moved-hook"
"$TK" image >/dev/null
"$TK" install-hooks --image >/dev/null
mkdir "$W/stub"
cat >"$W/stub/docker" <<'S'
#!/bin/sh
echo "$TOOLKEEPER_UID:$TOOLKEEPER_GID" >"$SEEN"
S
chmod +x "$W/stub/docker"
printf 'more\n' >>a.txt
SEEN="$W/seen" TOOLKEEPER_UID=other TOOLKEEPER_GID=other PATH="$W/stub:$PATH" git commit -q -a -m image >/dev/null 2>&1
expect "the image hook gives docker the caller's user and group, whatever the environment held" 0 $? "^$(id -u):$(id -g)\$" "$(cat "$W/seen" 2>&1)"
rm -rf "$W/stub" "$W/seen"

# --- the make fragment's root, fix target, prefix and options ---------------------
# The make fragment.
fresh
mkdir cfg "it's" build
cp toolkeeper.toml cfg/
cp toolkeeper.toml "it's/t.toml"
printf '[]\n' >build/compile_commands.json
printf '[tool.db]\nrun = ["test", "-f", "{build_dir}/compile_commands.json"]\nneeds = "compile-db"\n' >db.toml
printf 'bad   \n' >b.txt
"$TK" make --manifest cfg/toolkeeper.toml --root . >root.mk
out=$(make -s -f root.mk TOOLKEEPER="$TK" check-trailing-whitespace 2>&1)
expect "make: --root is carried into the fragment, and its targets read that root" 2 $? "^b.txt: trailing whitespace$" "$out"
make -s -f root.mk TOOLKEEPER="$TK" check-fix >/dev/null 2>&1
expect "make: the fix target runs the fix mode" 0 $? '^bad$' "$(cat b.txt)"
"$TK" make --prefix lint- >prefix.mk
out=$(make -s -f prefix.mk TOOLKEEPER="$TK" lint-echo 2>&1)
expect "make takes --prefix, for its rules as for the names it declares" 0 $? "args:" "$out"
"$TK" make --manifest "it's/t.toml" >quote.mk
out=$(make -s -f quote.mk TOOLKEEPER="$TK" check-echo 2>&1)
expect "make: a manifest path with a single quote survives" 0 $? "args:" "$out"
"$TK" make --manifest db.toml >db.mk
out=$(make -s -f db.mk TOOLKEEPER="$TK" check-db TOOLKEEPER_OPTS="--manifest db.toml --build-dir build" 2>&1)
expect "make: TOOLKEEPER_OPTS gives a tool that needs the compile database its build directory" 0 $? "^db .*pass" "$out"
# What the CMake fragment cannot carry, beside the cases above.
for bad in "c\$d" 'c\d' 'c]d'; do
	mkdir "$bad"
	cp toolkeeper.toml "$bad/"
	"$TK" cmake --manifest "$bad/toolkeeper.toml" >out 2>err
	expect "cmake: a path that holds ${bad:1:1} is refused, and nothing is written" 2 $? "^0 toolkeeper: .* holds .* fragment cannot carry$" "$(wc -c <out) $(cat err)"
done

# --- the README's CMake lines in a configure --------------------------------------
# The CMake fragment in a configure: the README's lines, with a local
# checkout for the repository and this toolkeeper for the one cargo would
# build. Stand-ins answer for two provided tools, upx at the wanted version
# and doxygen at another, and the cache holds an earlier value for each and
# for ccache, which the manifest does not name.
fresh
cat >toolkeeper.toml <<'T'
[tiers]
g = "x"

[tool.where]
run   = ["sh", "-c", "echo build={build_dir}"]
tiers = ["g"]

[tool.needy]
run   = "true"
needs = "compile-db"

[tool.trailing-whitespace]

[tool.upx]
version = "4.2"

[tool.doxygen]
version = "1.9"
T
{
	printf 'cmake_minimum_required(VERSION 3.24)\nproject(p LANGUAGES NONE)\n'
	awk '/^include\(FetchContent\)$/ { on = 1 } on; on && /^toolkeeper_init\(\)$/ { exit }' "$README"
} >CMakeLists.txt
mkdir pbin
printf '#!/bin/sh\necho "upx 4.2.2"\n' >pbin/upx
printf '#!/bin/sh\necho "doxygen 1.10.0"\n' >pbin/doxygen
chmod +x pbin/upx pbin/doxygen
out=$(PATH="$PWD/pbin:$PATH" cmake -S . -B build -DFETCHCONTENT_SOURCE_DIR_TOOLKEEPER="$EXAMPLES/.." -DTOOLKEEPER_EXECUTABLE="$TK" \
	-DTOOLKEEPER_UPX_EXECUTABLE=/earlier -DTOOLKEEPER_DOXYGEN_EXECUTABLE=/earlier -DTOOLKEEPER_CCACHE_EXECUTABLE=/kept 2>&1)
expect "cmake: the README's lines configure a project, with a local checkout and a toolkeeper built already" 0 $? "toolkeeper: targets check-\* from $PWD/toolkeeper.toml" "$out"
expect "cmake: a tool that needs the compile database brings a warning where the build exports none" 0 0 "toolkeeper: needy needs compile_commands.json" "$out"
printf 'set(CMAKE_EXPORT_COMPILE_COMMANDS ON)\n' >>CMakeLists.txt
out=$(PATH="$PWD/pbin:$PATH" cmake -S . -B build/exports -DFETCHCONTENT_SOURCE_DIR_TOOLKEEPER="$EXAMPLES/.." -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1)
rc=$?
case $out in *"needs compile_commands.json"*) rc=1 ;; esac
expect "cmake: a project that asks for the compile database after the call has no such warning" 0 $rc "toolkeeper: targets check-" "$out"
expect "cmake: a usable provided tool's path replaces an earlier value, an unusable one's is unset, and one the manifest does not name is left alone" 0 0 \
	"^TOOLKEEPER_CCACHE_EXECUTABLE:[A-Z]*=/kept TOOLKEEPER_UPX_EXECUTABLE:FILEPATH=$PWD/pbin/upx \$" "$(grep '^TOOLKEEPER_[A-Z]*_EXECUTABLE' build/CMakeCache.txt | sort | tr '\n' ' ')"

# --- the CMake targets, a changed manifest, a second prefix -----------------------
# The targets of a configure, the manifest changed after it, and a second
# configure with another manifest and another prefix.
fresh
printf '[tiers]\ng = "x"\n[tool.where]\nrun = ["sh", "-c", "echo build={build_dir}"]\ntiers = ["g"]\n[tool.needy]\nrun = "true"\nneeds = "compile-db"\n[tool.trailing-whitespace]\n' >toolkeeper.toml
printf 'cmake_minimum_required(VERSION 3.24)\nproject(p LANGUAGES NONE)\ninclude("%s/../cmake/Toolkeeper.cmake")\ntoolkeeper_init()\n' "$EXAMPLES" >CMakeLists.txt
cmake -S . -B build -DTOOLKEEPER_EXECUTABLE="$TK" >/dev/null 2>&1
out=$(cmake --build build --target check-where 2>&1)
expect "cmake: a tool's target runs it with the build directory" 0 $? "^build=$PWD/build\$" "$out"
out=$(cmake --build build --target check-g 2>&1)
expect "cmake: a tier's target runs the tier" 0 $? '^1 0$' "$(printf '%s\n' "$out" | grep -c '^where .*pass') $(printf '%s\n' "$out" | grep -c '^needy ')"
printf 'bad   \n' >b.txt
out=$(cmake --build build --target check-fix 2>&1)
expect "cmake: the fix target runs the fix mode, and the check of a tool that has none" 0 0 '^bad;1$' "$(cat b.txt);$(printf '%s\n' "$out" | grep -c '^where .*pass')"
printf '[tool.later]\nrun = "true"\n' >>toolkeeper.toml
cmake --build build --target check-where >/dev/null 2>&1
out=$(cmake --build build --target check-later 2>&1)
expect "cmake: a changed manifest configures again at the next build, which then has the new tool's target" 0 $? "^later .*pass" "$out"
mkdir cfg
printf '[tool.elsewhere]\nrun = ["sh", "-c", "echo build={build_dir}"]\n' >cfg/other.toml
printf 'cmake_minimum_required(VERSION 3.24)\nproject(p LANGUAGES NONE)\ninclude("%s/../cmake/Toolkeeper.cmake")\ntoolkeeper_init(MANIFEST "%s/cfg/other.toml" PREFIX lint-)\n' "$EXAMPLES" "$PWD" >CMakeLists.txt
out=$(cmake -S . -B build2 -DTOOLKEEPER_EXECUTABLE="$TK" 2>&1 && cmake --build build2 --target lint-elsewhere 2>&1)
expect "cmake: toolkeeper_init takes another manifest and another prefix" 0 $? "^build=$PWD/build2\$" "$out"

# --- the image recipes no other case installs -------------------------------------
# What the image installs, for the catalogue's tools no row above names: two
# from LLVM's repository at one version, two from one Python package and two
# from another, a version of two parts, a node tool with a package beside it
# and three copied from their images.
fresh
{
	printf '[image]\nname = "edge-tools"\nnode = "20-bookworm-slim"\n'
	printf '[tool.%s]\nversion = "%s"\n' clang-format 21 clang-tidy 21 cmake-format 0.6.13 cmake-lint 0.6.13 isort 5.13 mypy 1.11.2 \
		check-json 5.0.0 check-yaml 5.0.0 shellcheck 0.10.0 hadolint 2.14.0 gitleaks 8.30.1 markdownlint 0.42.0
	printf 'with = ["markdownlint-rule-x@1.0.0"]\n'
} >toolkeeper.toml
out=$("$TK" image --check 2>&1)
expect "image --check with no generated file: exit 1, each file named and none written" 1 $? '^2 0$' \
	"$(printf '%s\n' "$out" | grep -c 'is missing or stale') $(find . -name '*toolkeeper.Dockerfile' -o -name 'docker-compose.*' | wc -l)"
"$TK" image >/dev/null
tr -s '\n\\ ' ' ' <toolkeeper.Dockerfile >recipe
while IFS='|' read -r what text; do
	expect "the image installs $what" 0 "$(code grep -F -q -e "$text" recipe)"
done <<'T'
clang-tidy from LLVM's repository| clang-tidy) packages="$packages clang-tidy-21" repos="$repos
cmake-format and cmake-lint as one package| 'cmakelang[YAML]==0.6.13' 'isort
isort, a version of two parts widened for pip| 'isort==5.13.*' mypy
mypy| mypy==1.11.2 pre-commit-hooks
the syntax checks as one package| pre-commit-hooks==5.0.0 # What needs
markdownlint on the node image the manifest names|FROM node:20-bookworm-slim AS node RUN npm install
markdownlint with the package beside it| markdownlint-cli@0.42.0 markdownlint-rule-x@1.0.0 &&
shellcheck from its image|COPY --from=koalaman/shellcheck:v0.10.0 --chown=0:0 --chmod=755 /bin/shellcheck /opt/toolkeeper/bin/shellcheck
hadolint from its image|COPY --from=hadolint/hadolint:v2.14.0 --chown=0:0 --chmod=755 /bin/hadolint /opt/toolkeeper/bin/hadolint
gitleaks from its image|COPY --from=ghcr.io/gitleaks/gitleaks:v8.30.1 --chown=0:0 --chmod=755 /usr/bin/gitleaks /opt/toolkeeper/bin/gitleaks
T
expect "and a package that two tools share, or need, is named once" 0 0 '^1 1 1$' \
	"$(grep -o cmakelang recipe | wc -l) $(grep -o pre-commit-hooks recipe | wc -l) $(whole_script toolkeeper.Dockerfile | grep -o python3-venv | wc -l)"
expect "the generated Dockerfile is among hadolint's files" 0 0 '^hadolint	toolkeeper.Dockerfile$' "$("$TK" files --tool hadolint 2>&1)"
expect "the README's path line for an image that copies the tools is the tools image's own" 0 "$(code grep -F -x -q -e "$(grep '^ENV PATH=' toolkeeper.Dockerfile)" "$README")"

# --- the compose file's service ---------------------------------------------------
# The compose file's service: the image under the manifest's name unless the
# environment names another, run as the caller, the project at /work.
fresh
printf '[image]\nname = "edge-tools"\n' >toolkeeper.toml
"$TK" image >/dev/null
expect "the compose file names the image by [image] name, or by TOOLKEEPER_IMAGE when that is set" 0 0 \
	"^    image: \${TOOLKEEPER_IMAGE:-edge-tools}:[0-9a-f]\{16\}\$" "$(cat docker-compose.toolkeeper.yml)"
expect "and runs its service as TOOLKEEPER_UID and TOOLKEEPER_GID" 0 0 \
	"^    user: \"\${TOOLKEEPER_UID:-1000}:\${TOOLKEEPER_GID:-1000}\"\$" "$(cat docker-compose.toolkeeper.yml)"
expect "and, written at the root, mounts the directory it is in" 0 0 '^      - \.:/work$' "$(cat docker-compose.toolkeeper.yml)"
# As the container's first process toolkeeper would be sent no signal it
# has no handler for; under docker's init an interrupted run ends.
expect "and runs it under docker's init, which passes an interrupt on" 0 0 '^    init: true$' "$(cat docker-compose.toolkeeper.yml)"
# Compose makes a network for a project at its first run and leaves it; on
# docker's default bridge a run makes none.
expect "and puts it on docker's default bridge, so a run makes no network" 0 0 '^    network_mode: bridge$' "$(cat docker-compose.toolkeeper.yml)"
printf '\n[tiers]\nnew = "x"\n[tool.project]\nrun = "true"\ntiers = ["new"]\nargs = ["-x"]\nexclude = ["*.md"]\n' >>toolkeeper.toml
"$TK" image --check >/dev/null 2>&1
expect "a new tier and a project command with arguments and an exclude leave the image files, and so the tag, as they were" 0 $?
printf '[tool.clang-tidy]\nversion = "21"\n[tool.llvm-cov]\nversion = "21"\n' >toolkeeper.toml
"$TK" image >/dev/null
# shellcheck disable=SC2016
expect "two tools of one script from one repository at one version add it once" 0 $? '^2 1$' \
	"$(share_script toolkeeper.Dockerfile | grep -c 'repos="$repos ') $(share_script toolkeeper.Dockerfile | grep -c 'sources.list.d/toolkeeper-')"
printf '[tool.clang-format]\n[tool.clang-tidy]\n' >toolkeeper.toml
"$TK" image >/dev/null
# shellcheck disable=SC2016
expect "an LLVM tool without a version is the distribution's package, in the share's script and in the tools image's, and no repository is added" 0 $? \
	'^0 *clang-tidy) packages="$packages clang-tidy" ;; *clang-format) packages="$packages clang-format" ;; $' \
	"$(grep -c -e sources.list -e curl toolkeeper.Dockerfile) $(share_script toolkeeper.Dockerfile | grep ') packages=' | tr -s '\n ' ' ')$(whole_script toolkeeper.Dockerfile | grep ') packages=' | tr -s '\n ' ' ')"

# --- what image refuses -----------------------------------------------------------
# What image refuses: an empty revision, and an answer for a digest that has
# the prefix and is too short, or is as long as one and not hexadecimal.
fresh
printf '[image]\ntoolkeeper_rev = ""\n' >toolkeeper.toml
out=$("$TK" image 2>&1)
expect "an empty toolkeeper_rev is refused" 2 $? "toolkeeper_rev takes no spaces, single quotes or backslashes" "$out"
mkdir "$W/stub"
cat >"$W/stub/docker" <<'S'
#!/bin/sh
for reference; do :; done
case $reference in
short:*) echo sha256:0123abcd ;;
other:*) printf 'sha256:%064d' 0 | tr 0 g ;;
*) printf 'sha256:%064d' 0 ;;
esac
S
chmod +x "$W/stub/docker"
for base in short other; do
	printf '[image]\nbase = "%s:1"\n' "$base" >toolkeeper.toml
	out=$(PATH="$W/stub:$PATH" "$TK" image --lock 2>&1)
	expect "a digest from the $base image, too short or of other characters than a digest's, is refused" 2 $? \
		"^toolkeeper: .$base:1.: .sha256:[0-9a-g]*. is not a sha256 digest$" "$out"
done
# Two copied tools under one executable name, or one under toolkeeper's,
# would be one file in the image's bin directory. The manifest is refused
# before docker is asked anything, and what an earlier run wrote stays.
printf '[tool.shellcheck]\nbin = "check"\n[tool.shfmt]\nbin = "fmt"\n' >toolkeeper.toml
out=$("$TK" image 2>&1)
expect "two copied tools under different names are two files of the image" 0 $? '^2$' \
	"$(grep -c -e '^COPY --from=koalaman/shellcheck:latest .* /opt/toolkeeper/bin/check$' -e '^COPY --from=mvdan/shfmt:latest .* /opt/toolkeeper/bin/fmt$' toolkeeper.Dockerfile)"
before=$(cat toolkeeper.Dockerfile docker-compose.toolkeeper.yml | cksum)
printf 'echo asked >>"%s/asked"\n' "$W" >>"$W/stub/docker"
for how in "" --check --lock; do
	printf '[tool.shellcheck]\nbin = "checkfmt"\n[tool.shfmt]\nbin = "checkfmt"\n' >toolkeeper.toml
	out=$(PATH="$W/stub:$PATH" "$TK" image ${how:+"$how"} 2>&1)
	expect "image${how:+ $how}: two copied tools under one name are refused, naming the file and both" 2 $? \
		'^toolkeeper: tool .shfmt.: the image copies it to /opt/toolkeeper/bin/checkfmt, as it does tool .shellcheck.; give the tool another .bin.$' "$out"
	printf '[tool.shellcheck]\nbin = "toolkeeper"\n' >toolkeeper.toml
	out=$(PATH="$W/stub:$PATH" "$TK" image ${how:+"$how"} 2>&1)
	expect "image${how:+ $how}: so is a copied tool under toolkeeper's own name" 2 $? \
		'^toolkeeper: tool .shellcheck.: the image copies it to /opt/toolkeeper/bin/toolkeeper, as it does toolkeeper itself; give the tool another .bin.$' "$out"
done
expect "and the refusals wrote no image file, no lock file, and asked docker nothing" 0 0 "^$before neither$" \
	"$(cat toolkeeper.Dockerfile docker-compose.toolkeeper.yml | cksum) $([ -e toolkeeper.lock ] || [ -e "$W/asked" ] || echo neither)"
rm -r "$W/stub"

# --- the default command of each catalogue tool -----------------------------------
# The command each catalogue tool is given by default, for the tools no row
# above runs: a stand-in under each name records its arguments. A tool with a
# config flag is given a config, which leads. `@B` is the build directory,
# `@R` the root and `@A` every file.
fresh
CAT="$W/catalogue"
rm -rf "$CAT"
mkdir "$CAT"
printf '[{"directory": "%s", "command": "c++ -c a.cpp", "file": "a.cpp"}]\n' "$PWD" >"$CAT/compile_commands.json"
cat >"$CAT/stand-in" <<S
#!/bin/sh
echo "\${0##*/} \$*" >>"$CAT/calls"
S
chmod +x "$CAT/stand-in"
: >toolkeeper.toml
all=(CMakeLists.txt Dockerfile a.cpp a.json a.md a.py a.rs a.sh a.txt a.xml a.yaml toolkeeper.toml)
touch "${all[@]}"
# The command the stand-in for a tool was given, against the one wanted.
catalogue_given() { # <tool> <check|fix> <wanted arguments> [--fix]
	local want=$3
	want=${want//@B/$CAT}
	want=${want//@R/$PWD}
	want=${want//@A/${all[*]}}
	rm -f "$CAT/calls"
	PATH="$CAT:$PATH" "$TK" run --tool "$1" --build-dir "$CAT" --jobs 1 "${@:4}" >/dev/null 2>&1 </dev/null
	# The number of an open file is the process's to choose.
	sed -i 's|/fd/[0-9]* |/fd/N |' "$CAT/calls"
	expect "catalogue: the command $1 is given to $2" 0 "$(code cmp "$CAT/calls" <(echo "$1 $want"))" . "$(cat "$CAT/calls" 2>&1)"
}
while IFS='|' read -r name config check fix; do
	cp "$CAT/stand-in" "$CAT/$name"
	printf '[tool.%s]\n' "$name" >>toolkeeper.toml
	[ -z "$config" ] || printf 'config = "cfg"\n' >>toolkeeper.toml
	catalogue_given "$name" check "$check"
	[ -z "$fix" ] || catalogue_given "$name" fix "$fix" --fix
done <<'T'
clang-format|c|--style=file:cfg --dry-run --Werror a.cpp|--style=file:cfg -i a.cpp
clang-tidy|c|--config-file=cfg -p @B --quiet a.cpp|
cppcheck||--enable=warning,style,performance,portability --inline-suppr --quiet --error-exitcode=1 a.cpp|
cmake-format|c|--config-files=/proc/self/fd/N -c cfg --check CMakeLists.txt|--config-files=/proc/self/fd/N -c cfg -i CMakeLists.txt
cmake-lint|c|-c cfg CMakeLists.txt|
shfmt||-d a.sh|-w a.sh
shellcheck||a.sh|
black|c|--config cfg --check --diff --quiet a.py|--config cfg --quiet a.py
isort|c|--settings-path cfg --check-only --diff a.py|--settings-path cfg a.py
flake8|c|--config cfg --jobs=1 a.py|
mypy|c|--config-file cfg a.py|
ruff|c|--config cfg check --quiet a.py|--config cfg check --fix --quiet a.py
prettier|c|--config cfg --check --ignore-unknown @A|--config cfg --write --ignore-unknown --log-level warn @A
markdownlint|c|--config cfg a.md|--config cfg --fix a.md
hadolint|c|--config cfg Dockerfile|
gitleaks|c|--config cfg dir --no-banner --redact .|
check-json||a.json|
check-toml||toolkeeper.toml|
check-xml||a.xml|
check-yaml||a.yaml|
check-docstring-first||a.py|
rustfmt|c|--config-path cfg --check a.rs|--config-path cfg a.rs
T

# black and flake8 each start a process for each core when given several
# files. flake8's option is in the table above; black is told by a variable.
stand_in "$CAT/black" "black 24.8.0" "echo \"workers \$BLACK_NUM_WORKERS\"; exit 1"
expect "catalogue: black starts one worker, so --jobs bounds its processes" 1 \
	"$(code env PATH="$CAT:$PATH" "$TK" run --tool black)" '^workers 1$' "$(PATH="$CAT:$PATH" "$TK" run --tool black 2>/dev/null)"

# ruff's formatter is the same executable under an entry of its own, and one
# package of the image with the linter.
printf '[tool.ruff]\nversion = "0.15.0"\n[tool.ruff-format]\nversion = "0.15.0"\nconfig = "cfg"\n[tool.black]\n' >ruff.toml
stand_in "$CAT/ruff" "ruff 0.15.0" "echo \"ruff \$*\" >>\"$CAT/calls\""
rm -f "$CAT/calls"
for how in "" --fix; do
	PATH="$CAT:$PATH" "$TK" run --manifest ruff.toml --tool ruff-format ${how:+"$how"} >/dev/null 2>&1
done
expect "catalogue: ruff-format checks with a diff and fixes with the executable ruff" 0 \
	"$(code cmp "$CAT/calls" <(printf 'ruff --config cfg format %s--quiet a.py\n' '--diff ' ''))" . "$(cat "$CAT/calls" 2>&1)"
"$TK" image --manifest ruff.toml >/dev/null
expect "and the image installs the two as one package" 0 0 '^1$' "$(grep -c 'ruff==0.15.0' toolkeeper.Dockerfile)"
touch a.pyi
expect "a stub file is among the files of black and of both of ruff's entries" 0 0 '^3$' \
	"$("$TK" files --manifest ruff.toml | grep -c 'a\.pyi$')"

# --- a Python tool without its plugin ---------------------------------------------
# A linter passes what its missing plugin would have found. The package is
# asked of the interpreter the tool's script names: here the system's, whose
# search path holds one plugin and not the other.
fresh
mkdir -p bin site/edge_plugin-1.0.dist-info
printf 'Metadata-Version: 2.1\nName: edge_plugin\nVersion: 1.0\n' >site/edge_plugin-1.0.dist-info/METADATA
printf '#!%s\nprint("7.1.1")\n' "$(command -v python3)" >bin/flake8
chmod +x bin/flake8
: >a.py
plugin() { # <command> <with>...: what toolkeeper says of flake8 with these beside it
	printf '[tool.flake8]\nversion = "7.1.1"\nwith = [%s]\n' "$2" >toolkeeper.toml
	PYTHONPATH="$PWD/site" PATH="$PWD/bin:$PATH" "$TK" "$1" --tool flake8 2>&1
}
out=$(plugin run '"edge-plugin==1.0", "edge-absent"')
expect "a Python tool whose with package is not installed is unusable, and the package is named" 2 $? \
	'^flake8 .*UNUSABLE: .edge-absent. is not installed beside it$' "$out"
out=$(plugin doctor '"edge-absent"')
expect "and doctor says so" 2 $? '^flake8 .*found 7.1.1 .*LACKS A PACKAGE' "$out"
out=$(plugin run '"Edge.Plugin[x]>=1", "edge-absent; python_version < \"3\""')
expect "one that is installed is found under any spelling of its name, and one with a marker is not asked after" 0 $? '^flake8 .*pass$' "$out"
stand_in bin/flake8 7.1.1 "exit 0"
out=$(plugin run '"edge-absent"')
expect "an executable that is no Python script has no environment to ask, and runs" 0 $? '^flake8 .*pass$' "$out"

# --- the files of a tool that reads the compile database --------------------------
# Such a tool is given the files the database holds: for another one it would
# make up a command from a neighbour's. A stand-in records what it is given,
# and prints a line that a passing run shows only when asked.
fresh
mkdir bin build sub "$W/elsewhere"
stand_in bin/clang-tidy "" "echo \"\$*\" >>\"$PWD/calls\"; echo advice"
printf '[tool.clang-tidy]\n' >toolkeeper.toml
touch a.cpp b.cpp d.c e.c sub/c.cpp "$W/elsewhere/b.cpp"
ln -s "$PWD" "$W/linked"
database() { # <entry>...: the build directory's database, holding these
	local IFS=,
	printf '[%s]\n' "$*" >build/compile_commands.json
}
entry() { # <directory> <file>
	printf '{"directory": "%s", "command": "c++ -c x", "file": "%s"}' "$1" "$2"
}
given() { called run --tool clang-tidy --build-dir build --jobs 1 "$@"; }
database "$(entry "$PWD/build" "$PWD/a.cpp")" "$(entry "$W/linked/sub" c.cpp)" \
	"$(entry "$PWD/build" "$PWD/gone.cpp")" "$(entry "$W/elsewhere" "$W/elsewhere/b.cpp")" "$(entry "$PWD" d.c)"
expect "compile database: the tool is given the files the database holds, C sources too, one named from its entry's directory and through a link too, and no other that matches" 0 0 \
	"^0 -p $PWD/build --quiet a.cpp d.c sub/c.cpp;\$" "$(given)"
expect "compile database: the files it was given are the ones counted, and what it printed as it passed is not shown" 0 0 \
	'^clang-tidy  *3 files .* pass;$' "$(grep -e '^clang-tidy ' -e advice out | tr '\n' ';')"
given --verbose >/dev/null
expect "compile database: with --verbose it is" 0 0 \
	'^advice;clang-tidy  *3 files .* pass;$' "$(grep -e '^clang-tidy ' -e advice out | tr '\n' ';')"
database "$(entry "$PWD" "$PWD/sub/c.cpp")"
printf 'files = ["*.cpp"]\nexclude = ["sub/**"]\n' >>toolkeeper.toml
expect "compile database: a tool none of whose files the database holds is skipped, and not started" 0 0 \
	'^0 ;clang-tidy  *- files .* skipped: the compile database holds none of its files$' "$(given);$(grep '^clang-tidy ' out)"
expect "compile database: under --no-skip that is exit status 2, for a gate that must have read a file" 0 0 \
	'^2 ;clang-tidy  *- files .* SKIPPED: the compile database holds none of its files$' "$(given --no-skip);$(grep '^clang-tidy ' out)"
database "$(entry "$W/elsewhere" "$W/elsewhere/b.cpp")"
expect "compile database: one that holds no file of the project is another tree's, and the tool is unusable" 0 0 \
	"^2 ;clang-tidy .* UNUSABLE: $PWD/build/compile_commands.json holds no file of this project\$" "$(given);$(grep '^clang-tidy ' out)"
database
expect "compile database: so is the tool with one that holds nothing" 0 0 \
	"^2 ;clang-tidy .* UNUSABLE: $PWD/build/compile_commands.json holds no file of this project\$" "$(given);$(grep '^clang-tidy ' out)"
printf '[{"directory": "%s"}]\n' "$PWD" >build/compile_commands.json
expect "compile database: and with one that is not a compile database, which is named with what is wrong in it" 0 0 \
	"^2 ;clang-tidy .* UNUSABLE: $PWD/build/compile_commands.json: missing field .file. at line 1 column " "$(given);$(grep '^clang-tidy ' out)"
rm -r "$W/elsewhere" "$W/linked"

# --- what else the catalogue says of a tool ---------------------------------------
# What else the catalogue says of a tool: that it needs the compile database,
# that it takes its files in one invocation, and where its version is asked.
fresh
CAT="$W/catalogue"
rm -rf "$CAT"
mkdir "$CAT"
stand_in "$CAT/stand-in" "" "echo \"\${0##*/} \$*\" >>\"$CAT/calls\""
cp "$CAT/stand-in" "$CAT/clang-tidy"
cp "$CAT/stand-in" "$CAT/rustfmt"
printf '[tool.clang-tidy]\n[tool.rustfmt]\n' >toolkeeper.toml
touch a.cpp a.rs
out=$(PATH="$CAT:$PATH" "$TK" run --tool clang-tidy 2>&1)
expect "catalogue: clang-tidy without a compile database is unusable" 2 $? "UNUSABLE: needs compile_commands.json" "$out"
for i in $(seq 9); do : >"$i.rs"; done
rm -f "$CAT/calls"
PATH="$CAT:$PATH" "$TK" run --tool rustfmt --jobs 2 >/dev/null 2>&1
expect "catalogue: rustfmt is given its ten files in one invocation" 0 $? '^1$' "$(wc -l <"$CAT/calls")"
cp "$CAT/stand-in" "$CAT/cppcheck"
printf '[tool.cppcheck]\n' >>toolkeeper.toml
touch b.c c.cc d.cxx e.tpp f.hpp
rm -f "$CAT/calls"
PATH="$CAT:$PATH" "$TK" run --tool cppcheck --jobs 2 >/dev/null 2>&1
expect "catalogue: cppcheck is given its files in one invocation, as it compares them with each other, and no header" 0 $? \
	'^cppcheck .* a.cpp b.c c.cc d.cxx e.tpp$' "$(cat "$CAT/calls" 2>&1)"
# A syntax check's executable reports no version: its package's is asked of
# the interpreter its script names, here a stand-in that answers.
cat >"$CAT/interpreter" <<'S'
#!/bin/sh
[ "$1" = -c ] && echo 5.0.0
exit 0
S
chmod +x "$CAT/interpreter"
for name in check-toml check-xml check-yaml check-docstring-first; do
	printf '#!%s/interpreter\n' "$CAT" >"$CAT/$name"
	printf '[tool.%s]\nversion = "5.0.0"\n' "$name"
done >python.toml
chmod +x "$CAT"/check-*
out=$(PATH="$CAT:$PATH" "$TK" doctor --manifest python.toml 2>&1)
expect "catalogue: each syntax check's version is its Python package's" 0 $? '^4$' "$(printf '%s\n' "$out" | grep -c 'found 5.0.0 .* ok ')"

# --- the full image ----------------------------------------------------------------------
# The tools [image] full_only names are in the Dockerfile's stage `full` and
# not in the tools image, which stays the one a build makes that names no
# stage. Beside each kind left out is one of its kind that is not.
fresh
printf '[tool.%s]\nversion = "%s"\n' black 24.8.0 semgrep 1.165.0 shfmt 3.12.0 trivy 0.71.0 prettier 3.1.0 clang-format 21 >every.toml
{
	cat every.toml
	printf '[image]\nfull_only = ["semgrep", "trivy"]\n'
} >toolkeeper.toml
"$TK" image >/dev/null
part() { # <first line> <line after the last>: that much of the Dockerfile, as one line
	sed -n "/^$1/,/^$2/p" toolkeeper.Dockerfile | tr -s '\n\\ ' ' '
}
expect "full image: the tools image holds none of the tools left out of it" 0 0 '^0 1 1$' \
	"$(part '# The tools image' '# The full image' | grep -c -e trivy -e semgrep) $(part 'FROM ubuntu:24.04 AS python' '# What' | grep -c 'pip install --no-cache-dir black==24.8.0 #') $(grep -c '^FROM ubuntu:24.04 AS tools$' toolkeeper.Dockerfile)"
expect "full image: its stage adds them to the tools image, the Python ones in one environment with that image's, and ends as an ordinary user" 0 0 \
	'^# The full image: [^#]* FROM tools AS full USER root RUN python3 -m venv /opt/toolkeeper/python && /opt/toolkeeper/python/bin/pip install --no-cache-dir black==24.8.0 semgrep==1.165.0 COPY --from=ghcr.io/aquasecurity/trivy:0.71.0 --chown=0:0 --chmod=755 /usr/local/bin/trivy /opt/toolkeeper/bin/trivy USER 1000:1000 # A build' \
	"$(part '# The full image' '# A build')"
expect "full image: the last stage is the tools image" 0 0 '^FROM tools USER 1000:1000 $' "$(tail -n 2 toolkeeper.Dockerfile | tr '\n' ' ')"
# shellcheck disable=SC2016
expect "full image: a service of its own, in a profile, builds that stage under the tools image's tag and a suffix" 0 0 \
	'^ toolkeeper: image: ${TOOLKEEPER_IMAGE:-toolkeeper-tools}:\([0-9a-f]\{16\}\) .* toolkeeper-full: profiles: \["full"\] image: ${TOOLKEEPER_IMAGE:-toolkeeper-tools}:\1-full build: context: . dockerfile: toolkeeper.Dockerfile target: full init: true ' \
	"$(sed -n '/^  toolkeeper:/,$p' docker-compose.toolkeeper.yml | tr -s '\n ' ' ')"
# What the tools image lacks of the distribution's, node and the Rust
# toolchain comes with the first tool left out that needs it.
{
	cat every.toml
	printf '[tool.cppcheck]\n[tool.rustfmt]\nversion = "1.89"\n[image]\nfull_only = ["cppcheck", "prettier", "rustfmt"]\n'
} >toolkeeper.toml
"$TK" image >/dev/null
expect "full image: a distribution package, a node tool and a Rust tool are left out, with what each brings" 0 0 '^0$' \
	"$(part '# The tools image' 'FROM node:' | grep -c -e cppcheck -e --from=node -e libatomic1 -e --from=rust)"
expect "full image: and its stage takes them from stages of its own, with a script for every package" 0 0 \
	'^FROM rust:1.89-slim AS rust-full .* FROM node:22-bookworm-slim AS node-full .* FROM tools AS full USER root COPY .*packages="ca-certificates git libatomic1 python3-venv" set -- clang-format cppcheck .* RUN sh /opt/toolkeeper/apt.sh COPY --from=rust-full /opt/rust /opt/toolkeeper/rust COPY --from=node-full /opt/toolkeeper/node /opt/toolkeeper/node USER ' \
	"$(part 'FROM rust:1.89-slim AS rust-full' '# A build')"
cp every.toml toolkeeper.toml
"$TK" image >/dev/null
expect "full image: a manifest that leaves no tool out has one service, and no stage beside the tools image's" 0 0 '^0 1$' \
	"$(cat toolkeeper.Dockerfile docker-compose.toolkeeper.yml | grep -c -e full -e 'AS tools$') $(grep -c '^    image: ' docker-compose.toolkeeper.yml)"
while IFS='|' read -r name why; do
	printf '[image]\nfull_only = ["%s"]\n[tool.ccache]\n[tool.cargo-audit]\nversion = "0.23.0"\n[tool.clang-tidy]\n[tool.check-symlinks]\n[tool.own]\nrun = "true"\n' "$name" >toolkeeper.toml
	out=$("$TK" list 2>&1)
	expect "full image: $name, which the tools image would not install, is refused" 2 $? "\[image\] full_only: $why" "$out"
done <<'T'
absent|tool .absent. is not in the manifest$
cargo-audit|the tools image does not install .cargo-audit. itself$
ccache|the tools image does not install .ccache. itself$
clang-tidy|the tools image does not install .clang-tidy. itself$
check-symlinks|the tools image does not install .check-symlinks. itself$
own|the tools image does not install .own. itself$
T
# --- one run's on_finding ---------------------------------------------------------
fresh
# What the manifest says of findings holds for every run but one that says
# otherwise itself, and a tool that cannot run is unusable either way.
cat >toolkeeper.toml <<'T'
[tool.advises]
run        = "false"
on_finding = "report"

[tool.gates]
run = "false"
T
for c in "advises  0 (reported)" "advises fail 1 FINDINGS" "gates  1 FINDINGS" "gates report 0 (reported)"; do
	IFS=' ' read -r tool policy want shown <<<"${c/  / - }"
	[ "$policy" = - ] && policy=
	out=$("$TK" run --tool "$tool" ${policy:+--on-finding "$policy"} 2>&1)
	expect "on_finding: a finding of the tool that $tool, in a run that says ${policy:-nothing}, is shown as $shown" "$want" $? "$shown" "$out"
done
out=$("$TK" run --on-finding warn 2>&1)
expect "on_finding: another word is refused" 2 $? '^toolkeeper: --on-finding takes fail or report$' "$out"
printf '[tool.gone]\nrun = "./gone"\n' >toolkeeper.toml
out=$("$TK" run --on-finding report 2>&1)
expect "on_finding: a tool that cannot run is unusable in a run that only reports" 2 $? 'UNUSABLE' "$out"
# --- semgrep's usage reports, and a bill of materials ------------------------------
fresh
# semgrep's usage reports are off by a variable, which the option it may be
# given once can answer. A command of the manifest's own is started without.
mkdir bin
# shellcheck disable=SC2016
stand_in bin/semgrep "" 'echo "metrics=$SEMGREP_SEND_METRICS $*"'
printf '[tool.semgrep]\nconfig = "auto"\nargs = ["--metrics=on"]\n' >toolkeeper.toml
out=$(PATH="$PWD/bin:$PATH" "$TK" run --report r.json 2>&1)
expect "semgrep: its usage reports are off by a variable, and --metrics is the manifest's to give" 0 $? \
	'^metrics=off --config auto --error --disable-version-check --metrics=on$' "$out"
out=$(PATH="$PWD/bin:$PATH" "$TK" run 2>&1)
expect "semgrep: with no report written too" 0 $? '^metrics=off ' "$out"
printf '[tool.semgrep]\nrun = ["semgrep", "ci"]\n' >toolkeeper.toml
out=$(PATH="$PWD/bin:$PATH" SEMGREP_SEND_METRICS=mine "$TK" run 2>&1)
expect "semgrep: the manifest's own command is given the caller's variables alone" 0 $? '^metrics=mine ci$' "$out"
# The bill of materials, by a stand-in that writes where it is told.
# shellcheck disable=SC2016
stand_in bin/trivy "Version: 0.71.0" 'echo "$PWD $*" >"$7"; exit "${FAILS:-0}"'
printf '[tool.trivy]\nversion = "0.71.0"\nargs = ["--scanners", "secret"]\n' >toolkeeper.toml
mkdir sub
out=$(cd sub && PATH="$W/../nowhere:$PWD/../bin:$PATH" "$TK" sbom --manifest ../toolkeeper.toml --output new/dir/s.json -- --skip-dirs build 2>&1)
expect "sbom: Trivy writes the file of the call, in a directory made for it, of the project root, with the call's arguments and not the check's" 0 $? \
	"^$PWD fs --format cyclonedx --skip-version-check --disable-telemetry --output $PWD/sub/new/dir/s.json --skip-dirs build \.\$" "$(cat sub/new/dir/s.json 2>&1)$out"
out=$(FAILS=5 PATH="$PWD/bin:$PATH" "$TK" sbom --output s.json 2>&1)
expect "sbom: Trivy's failure is exit 1" 1 $?
out=$(PATH="$PWD/bin:$PATH" "$TK" sbom 2>&1)
expect "sbom: it needs the file to write" 2 $? '^toolkeeper: sbom needs --output$' "$out"
sed -i 's/0\.71\.0/0.70.0/' toolkeeper.toml
out=$(PATH="$PWD/bin:$PATH" "$TK" sbom --output s.json 2>&1)
expect "sbom: another Trivy than the manifest's is refused" 2 $? '^toolkeeper: trivy: installed 0.71.0, wanted 0.70.0$' "$out"
printf '[tool.own]\nrun = "true"\n' >toolkeeper.toml
out=$("$TK" sbom --output s.json 2>&1)
expect "sbom: a manifest without trivy is refused" 2 $? '^toolkeeper: the manifest has no \[tool.trivy\]$' "$out"

# --- a directory named to a run, scripts, default tiers, a fixing run that checks ---
# --path keeps the files under a directory or one file; a shell tool is given
# the scripts a name does not show; default_tiers are the tiers of a tool
# that names none; --fix checks with the tools that cannot fix.
names() { cut -f 2 | tr '\n' ' '; }
fresh
mkdir -p src/deep srcx tools
printf 'x \n' >src/deep/s.txt
printf 'x\n' >srcx/n.txt
printf 'x \n' >tools/t.txt
printf 'x \n' >top.txt
out=$("$TK" files --tool trailing-whitespace --path src 2>&1)
expect "--path: a tool is given the files under the directory, and none of one whose name begins the same" 0 $? '^src/deep/s.txt $' "$(printf '%s\n' "$out" | names)"
out=$("$TK" files --tool trailing-whitespace --path src --path tools/t.txt 2>&1)
expect "--path: given twice, a directory and a file" 0 $? '^src/deep/s.txt tools/t.txt $' "$(printf '%s\n' "$out" | names)"
out=$(cd src && "$TK" files --manifest ../toolkeeper.toml --tool trailing-whitespace --path deep/ 2>&1)
expect "--path: it is taken from the current directory" 0 $? '^src/deep/s.txt $' "$(printf '%s\n' "$out" | names)"
out=$("$TK" files --tool trailing-whitespace --path . 2>&1)
expect "--path: the root is the whole project" 0 $? '^a.txt src/deep/s.txt srcx/n.txt toolkeeper.toml tools/t.txt top.txt $' "$(printf '%s\n' "$out" | names)"
git add top.txt src
out=$("$TK" files --tool trailing-whitespace --staged --path src --path tools 2>&1)
expect "--path: with --staged, the staged files under it" 0 $? '^src/deep/s.txt $' "$(printf '%s\n' "$out" | names)"
out=$("$TK" run --tool trailing-whitespace --path tools 2>&1)
expect "--path: a run reads those files" 1 $? '^trailing-whitespace  *1 files .*FINDINGS$' "$out"
printf 'clean\n' >tools/t.txt
out=$("$TK" run --tool trailing-whitespace --path tools 2>&1)
expect "--path: and no other, whatever the rest of the project holds" 0 $? '^trailing-whitespace  *1 files .* pass$' "$out"
out=$("$TK" run --tool echo --path tools 2>&1)
expect "--path: a tool that reads no files runs as in any run" 0 $? '^echo .* pass$' "$out"
out=$("$TK" run --path sr 2>&1)
expect "--path: one that is not there is refused" 2 $? '^toolkeeper: --path sr: No such file or directory' "$out"
out=$("$TK" run --path .. 2>&1)
expect "--path: one outside the project is refused" 2 $? '^toolkeeper: --path \.\. is not under the project root, ' "$out"
out=$("$TK" list --path src 2>&1)
expect "--path: it belongs to run and files" 2 $? '^toolkeeper: --path does not apply to .list., but to .run., .files.$' "$out"

fresh
mkdir tools
printf '[tool.shellcheck]\n[tool.shfmt]\n[tool.black]\n[tool.mypy]\n[tool.check-json]\n' >s.toml
printf '#!/bin/sh\n' >named.sh
printf '#!/bin/sh\n' >run-me
printf '#! /usr/bin/env -S bash -e\n' >tools/env-bash
printf '#!/usr/bin/env python3\n' >py-script
printf '#!/bin/sh\n' >not-executable
printf 'echo\n#!/bin/sh\n' >second-line
chmod +x run-me tools/env-bash py-script second-line
out=$("$TK" files --manifest s.toml --tool shellcheck 2>&1)
expect "scripts: a shell tool is given each executable file whose first line names a shell, beside the files of its globs" 0 $? \
	'^named.sh run-me tools/env-bash $' "$(printf '%s\n' "$out" | names)"
out=$("$TK" files --manifest s.toml --tool shfmt 2>&1)
expect "scripts: the formatter the same" 0 $? '^named.sh run-me tools/env-bash $' "$(printf '%s\n' "$out" | names)"
printf 'x = 1\n' >named.py
out=$("$TK" files --manifest s.toml --tool black --tool mypy 2>&1)
expect "scripts: a Python tool is given those whose first line names Python" 0 $? '^black named.py;black py-script;mypy named.py;mypy py-script;$' "$(printf '%s\n' "$out" | tr '\t' ' ' | tr '\n' ';')"
out=$("$TK" files --manifest s.toml --tool check-json 2>&1)
expect "scripts: a tool the catalogue gives no interpreters takes files by name alone" 0 $? '^ $' "$(printf '%s\n' "$out" | names)"
out=$("$TK" files --manifest s.toml --tool shellcheck --path tools 2>&1)
expect "scripts: under --path, those under it" 0 $? '^tools/env-bash $' "$(printf '%s\n' "$out" | names)"
rm named.py
printf '[tool.shellcheck]\nexclude = ["tools/**"]\n' >s.toml
out=$("$TK" files --manifest s.toml 2>&1)
expect "scripts: the tool's exclude leaves a script out as any file" 0 $? '^named.sh run-me $' "$(printf '%s\n' "$out" | names)"
printf '[tool.shellcheck]\nfiles = ["*.sh"]\n' >s.toml
out=$("$TK" files --manifest s.toml 2>&1)
expect "scripts: a manifest that gives the tool files gives all of them" 0 $? '^named.sh $' "$(printf '%s\n' "$out" | names)"
# The stand-in is a shell script too, so it is kept where git ignores it.
printf 'stand/\n' >.gitignore
mkdir stand
stand_in stand/shellcheck "version: 0.11.0" 'printf "%s\n" "$@" >seen'
printf '[tool.shellcheck]\nbin = "%s/stand/shellcheck"\n' "$PWD" >s.toml
out=$("$TK" run --manifest s.toml 2>&1)
expect "scripts: a run hands them to the tool" 0 $? '^named.sh run-me tools/env-bash $' "$(sort seen | tr '\n' ' ')"

fresh
printf 'default_tiers = ["commit"]\n[tiers]\ncommit = "c"\nother = "o"\n[tool.trailing-whitespace]\n[tool.end-of-file-fixer]\ntiers = ["other"]\n[tool.check-json]\ntiers = []\n[tool.upx]\nversion = "5.1.0"\n' >d.toml
out=$("$TK" list --manifest d.toml --tier commit 2>&1)
expect "default_tiers: a tool that names no tier is in them, and no other" 0 $? '^trailing-whitespace $' "$(printf '%s\n' "$out" | cut -d ' ' -f 1 | tr '\n' ' ')"
out=$("$TK" list --manifest d.toml 2>&1)
expect "default_tiers: a tool keeps the tiers it names, an empty list is no tier, and a provided tool is in none" 0 $? \
	'^check-json any fail catalogue;end-of-file-fixer any fail catalogue other;trailing-whitespace any fail catalogue commit;upx 5.1.0 - provided;$' \
	"$(printf '%s\n' "$out" | tr -s ' ' | sed 's/ $//' | tr '\n' ';')"
bad_manifest "default_tiers: a tier not in [tiers] is refused" 'default_tiers names tier .nightly., not in \[tiers\]' \
	$'default_tiers = ["nightly"]\n[tiers]\ncommit = "c"'

fresh
# `first` sorts ahead of the fixer and fails on what the fixer removes.
cat >f.toml <<'T'
[tool.first]
run   = ["sh", "-c", "! grep -q ' $' \"$@\"", "sh", "{files}"]
files = ["*.txt"]

[tool.lint]
run   = ["sh", "-c", "! grep -q '^{$' \"$@\"", "sh", "{files}"]
files = ["*.json"]

[tool.trailing-whitespace]

[tool.whole]
run = ["sh", "-c", "! grep -q ' $' w.txt"]
T
printf 'x \n' >w.txt
printf '{\n' >bad.json
out=$("$TK" run --manifest f.toml --fix 2>&1)
expect "--fix: a tool without a fix mode checks, and its findings fail the run" 1 $? '^lint  *1 files .*FINDINGS$' "$out"
expect "--fix: the fixers ran all the same" 0 "$(code cmp w.txt <(printf 'x\n'))"
printf 'x \n' >w.txt
printf '{}\n' >bad.json
out=$("$TK" run --manifest f.toml --fix 2>&1)
expect "--fix: the tools that check read what the fixers left, whatever the order of their names" 0 $? \
	'^first  *[0-9]* files .* pass;whole .* pass;$' "$(printf '%s\n' "$out" | grep -E '^(first|whole) ' | tr '\n' ';')"
printf 'x \n' >w.txt
out=$("$TK" run --manifest f.toml 2>&1)
expect "--fix: without it the same tools fail on the same file" 1 $? '^first .*FINDINGS;trailing-whitespace .*FINDINGS;whole .*FINDINGS;$' \
	"$(printf '%s\n' "$out" | grep -E '^(first|whole|trailing-whitespace) ' | tr '\n' ';')"
# A gate that must have checked something: a tool with no file to read
# fails the run, and a tool the build calls, which a run never checks, does
# not.
printf '[tool.check-xml]\n[tool.check-merge-conflict]\n[tool.ccache]\n' >n.toml
out=$("$TK" run --manifest n.toml 2>&1)
expect "--no-skip: without it a tool no file matches is passed over" 0 $? '^ccache .* skipped: provided, not run;check-merge-conflict .* pass;check-xml .* skipped: no matching files;$' \
	"$(printf '%s\n' "$out" | grep -E '^(ccache|check-merge-conflict|check-xml) ' | tr '\n' ';')"
out=$("$TK" run --manifest n.toml --no-skip --report n.json 2>&1)
expect "--no-skip: with it that tool is exit status 2, the others run, and a tool the build calls is none of its matter" 2 $? \
	'^ccache .* skipped: provided, not run;check-merge-conflict .* pass;check-xml .* SKIPPED: no matching files;$' \
	"$(printf '%s\n' "$out" | grep -E '^(ccache|check-merge-conflict|check-xml) ' | tr '\n' ';')"
expect "--no-skip: the report has the tool skipped with its reason, and the run's exit status" 0 0 \
	'"exit_code": 2,.*{"name": "check-xml", "result": "skipped", "reason": "no matching files",' "$(tr -d '\n' <n.json)"
out=$("$TK" run --manifest n.toml --tool check-merge-conflict --no-skip 2>&1)
expect "--no-skip: a run whose tools each read a file passes" 0 $?

# --- the action's step ------------------------------------------------------------
# The action's one step, as its file gives it and under the shell options a
# runner gives a bash step, with a stand-in for docker that records the user
# it is given and its arguments, and fails.
awk '/^      run: \|$/ { on = 1; next } on' "$EXAMPLES/../action.yml" | sed 's/^        //' >"$W/step.sh"
mkdir "$W/stub"
cat >"$W/stub/docker" <<'S'
#!/bin/sh
printf '%s\n' "$TOOLKEEPER_UID:$TOOLKEEPER_GID" "$@" >"$SEEN"
exit 3
S
chmod +x "$W/stub/docker"
SEEN="$W/seen" TIER=pr SERVICE=toolkeeper-full COMPOSE=ci/compose.yml GITHUB_STEP_SUMMARY="$W/summary.md" PATH="$W/stub:$PATH" bash -eo pipefail "$W/step.sh"
expect "the action's step runs the tier in the service it is given as the runner's user, the job summary mounted for it, and ends with its exit status" 3 $? \
	"^$(id -u):$(id -g) compose -f ci/compose.yml run --rm -T -v $W/summary.md:/summary.md toolkeeper-full run --tier pr --summary /summary.md\$" "$(tr '\n' ' ' <"$W/seen" | sed 's/ $//')"
rm "$W/seen"
stand_in "$W/stub/id" "" "exit 1"
SEEN="$W/seen" TIER=pr SERVICE=toolkeeper COMPOSE=ci/compose.yml GITHUB_STEP_SUMMARY="$W/summary.md" PATH="$W/stub:$PATH" bash -eo pipefail "$W/step.sh" 2>/dev/null
expect "where the runner's ids cannot be read the step fails, and docker is not started" 1 $? '^none$' "$([ -e "$W/seen" ] && echo started || echo none)"
rm -r "$W/stub" "$W/step.sh"
