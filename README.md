# toolkeeper

**Platform:** Linux, in a git repository
**Language:** Rust 1.89
**License:** MIT

One manifest for a project's check tools: which run, on which files, at which version, in which tier.

---

## Overview

A project's formatters, linters, analyzers and scanners are usually
described several times over: an install step in an image, a hook
configuration, a make target, a CI job. `toolkeeper` reads one file,
`toolkeeper.toml`, and from it runs the tools, reports whether each is
installed at the wanted version, writes git hooks, writes CMake and make
targets, and writes the Dockerfile for an image that holds the tools. A
tool the build calls and no tier runs, such as UPX, is installed and
reported the same way, and CMake is handed its path.

The version is 0.x: the manifest keys and the command line may still
change, and every breaking change is marked in the
[changelog](CHANGELOG.md).

---

## Install

```bash
git clone https://github.com/apexedgesystems/toolkeeper
cargo install --locked --path toolkeeper/crates/toolkeeper   # puts toolkeeper in ~/.cargo/bin
```

This needs Rust 1.89 or newer and git. toolkeeper itself is one executable
of about 2 MB. The tools a manifest names are separate programs: they come
from the host or from the [generated image](#image), and `toolkeeper
doctor` says which are present. The [built-in checks](#catalogue) need
nothing else.

The first check, in a git repository of your own:

```bash
cat >toolkeeper.toml <<'EOF'
[tiers]
commit = "before each commit"

[tool.trailing-whitespace]
tiers = ["commit"]
EOF
printf 'hello \n' >note.txt
git add toolkeeper.toml note.txt
toolkeeper run --tier commit          # exit 1
toolkeeper run --tier commit --fix    # removes the space
git add note.txt                      # stages the fixed file
toolkeeper run --tier commit          # exit 0
```

The first run prints:

```text
note.txt: trailing whitespace

trailing-whitespace      2 files     0.00s  FINDINGS
total                                0.00s
```

---

## Commands

```text
toolkeeper <command> [options]
toolkeeper --version | --help
```

### run

Runs the selected tools and prints one line per tool.

```text
toolkeeper run [--tier <name>] [--tool <name>]... [options] [-- <args>]
```

| Option             | Description                                                                                        |
| ------------------ | -------------------------------------------------------------------------------------------------- |
| `--fix`            | Apply each tool's fix mode instead of checking (optional).                                         |
| `--hook <name>`    | Run the tier `[hooks]` gives this git hook, so not with `--tier`; `pre-commit` implies `--staged`. |
| `--jobs <n>`       | Tool processes at once, version queries included (default: every core).                            |
| `--report <file>`  | Write the results as JSON (optional).                                                              |
| `--summary <file>` | Append the results as Markdown (optional).                                                         |
| `-- <args>`        | Arguments added to the one tool `--tool` selects (optional).                                       |

- A tool with file globs runs in parallel batches, about one per job, of at
  most 1,000 files and at least 4 where there are that many. Only a failing
  batch's output is printed. A tool the catalogue marks `serial` (mypy,
  rustfmt) is given every file in one invocation.
- When checking, the tools with file globs run at the same time and share
  `--jobs` processes; their output is printed in the order of their names.
  A tool's time includes its wait for a free process, so the times do not
  add up to the `total` line. With `--fix` they run one at a time, since
  two fixers may write the same file.
- A tool without globs then runs once with the terminal attached, one at a
  time.
- Everything after `--` is added to the selected tool's arguments, before
  its file list. It needs exactly one `--tool`, and that tool must be the
  whole selection. A built-in check takes none.
- A selection that names no tool (an empty tier) is an error: a gate that
  checked nothing does not pass.

### list

Prints the selected tools: version, policy, catalogue, custom or provided,
tiers.

```text
toolkeeper list [--tier <name>] [--tool <name>]...
```

### files

Prints the files each selected tool is given, as `tool<TAB>path`.

```text
toolkeeper files [--tier <name>] [--tool <name>]... [--staged]
```

### doctor

Prints each selected tool's path and installed version against the wanted
one. With `--build-dir` it also checks that the directory holds the compile
database a tool needs, as a run with that directory would.

```text
toolkeeper doctor [--tier <name>] [--tool <name>]... [--build-dir <dir>]
```

### install-hooks

Writes the [git hooks](#git-hooks) `[hooks]` names; each runs its tier.

```text
toolkeeper install-hooks [--image]
```

| Option    | Description                                             |
| --------- | ------------------------------------------------------- |
| `--image` | The hooks run their tier in the tools image (optional). |

### remove-hooks

Removes the git hooks toolkeeper wrote.

```text
toolkeeper remove-hooks
```

### image

Writes a Dockerfile and a compose file for an [image](#image) of the
manifest's tools.

```text
toolkeeper image [--check | --lock]
```

| Option    | Description                                                                                                              |
| --------- | ------------------------------------------------------------------------------------------------------------------------ |
| `--check` | Write nothing; exit 1 when a file is missing or stale (optional).                                                        |
| `--lock`  | First ask the registries for the digest of each image the Dockerfile names and write the [lock file](#image) (optional). |

### cmake

Prints a [CMake](#cmake-1) fragment with a target per tool and per tier,
and the path of each [provided tool](#provided-tools).

```text
toolkeeper cmake [--prefix <text>]
```

### make

Prints a [make](#make-1) fragment with a target per tool and per tier.

```text
toolkeeper make [--prefix <text>]
```

### Common options

| Option              | Commands                         | Description                                                                                    |
| ------------------- | -------------------------------- | ---------------------------------------------------------------------------------------------- |
| `--manifest <file>` | every command                    | The manifest (default: `toolkeeper.toml` in the current directory).                            |
| `--root <dir>`      | every command                    | The project root (default: the manifest's directory).                                          |
| `--tier <name>`     | `run`, `list`, `files`, `doctor` | Select the tools in one tier (optional).                                                       |
| `--tool <name>`     | `run`, `list`, `files`, `doctor` | Select one tool; repeatable (optional).                                                        |
| `--staged`          | `run`, `files`                   | Give tools only the files staged for commit (optional).                                        |
| `--build-dir <dir>` | `run`, `doctor`                  | The build directory, for tools that need the compile database.                                 |
| `--prefix <text>`   | `cmake`, `make`                  | Target name prefix: letters, digits and `. _ + -`, not beginning with `-` (default: `check-`). |

Paths on the command line are taken from the directory toolkeeper is
started in. Paths in the manifest, such as a `run` of `./check.sh` or a
`config` file, are taken from the project root, where every tool runs.

An option is refused with a command whose result it does not change:
`run --check` and `image --tool x` are errors.

---

## Exit Codes

| Code | Meaning                                                                                                                                                                                                                                                        |
| ---- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0    | No tool was unusable, and no tool whose `on_finding` is `fail` had findings.                                                                                                                                                                                   |
| 1    | A tool whose `on_finding` is `fail` had findings; or `image --check` found a stale file.                                                                                                                                                                       |
| 2    | A tool was unusable, `doctor` found one, or the command stopped: a wrong command line or manifest, a lock file that does not match the manifest, a staged file that also has unstaged changes, a path that is not UTF-8, or output toolkeeper could not write. |

---

## Reference

### Manifest

```toml
include = ["src/**", "README.md"]    # globs tools may be given; omitted: every file
exclude = ["**/.auto/**"]            # globs no tool is given

[image]
base = "ubuntu:24.04"                # the default
name = "myproject-toolkeeper"        # the image's repository name (default: toolkeeper-tools)
node = "22-bookworm-slim"            # node image for node tools (the default)
packages = ["make"]                  # distribution packages beside the tools; omitted: none
dir  = "docker"                      # where the generated files go; omitted: the root
# toolkeeper_rev = "..."             # the toolkeeper commit the image builds; omitted: this version's tag
# toolkeeper_git = "..."             # another repository to build it from, such as a mirror

[tiers]                              # the project's own tier names
pr      = "every pull request"
nightly = "scheduled, on the main branch"

[hooks]                              # git hook to the tier it runs
pre-commit = "pr"

[tool.clang-format]                  # a catalogue tool
version = "21"
config  = ".clang-format"
tiers   = ["pr"]

[tool.flake8]
version    = "7.1.1"
with       = ["flake8-bugbear"]
tiers      = ["nightly"]
on_finding = "report"

[tool.trailing-whitespace]           # built in: nothing to install
tiers = ["pr"]

[tool.unit-tests]                    # the project's own command
run   = "ctest --test-dir {build_dir} --output-on-failure"
tiers = ["pr", "nightly"]

[tool.upx]                           # provided to the build: in no tier, never run
version = "4.2"
```

The keys of a `[tool.<name>]` table:

| Key          | Meaning                                                                       | Default                                                                |
| ------------ | ----------------------------------------------------------------------------- | ---------------------------------------------------------------------- |
| `tiers`      | The tiers the tool runs in; each is in `[tiers]`.                             | No tiers: a plain `run` includes the tool, a named tier leaves it out. |
| `version`    | The wanted version, a prefix on a component boundary: `21` accepts `21.1.8`.  | Any version.                                                           |
| `on_finding` | `fail` or `report`.                                                           | `fail`                                                                 |
| `config`     | A config file, passed with the tool's own config flag and as `{config}`.      | None.                                                                  |
| `args`       | Arguments added ahead of the file list.                                       | None.                                                                  |
| `files`      | Globs of the files the tool is given.                                         | The catalogue's; none for a project tool.                              |
| `exclude`    | Globs of files this tool is not given.                                        | None.                                                                  |
| `run`        | The command, executable first: a list, or one string split on whitespace.     | The catalogue's; required for any other name.                          |
| `fix`        | The arguments that replace `run`'s under `--fix`, without the executable.     | The catalogue's; else the tool has no fix mode.                        |
| `bin`        | The executable, in place of the catalogue's or of `run`'s first word.         | The catalogue's, or `run`'s first word.                                |
| `needs`      | `"compile-db"`: the tool is unusable unless `--build-dir` holds the database. | The catalogue's.                                                       |
| `with`       | Packages the image installs beside a pip or node tool, such as its plugins.   | None.                                                                  |

- A string `run` gets no shell quoting: give a list for an argument that
  holds a space, and `["sh", "-c", "..."]` for shell syntax.
- `{root}`, `{build_dir}` and `{config}` expand in `run`, `fix` and `args`.
  `{files}` is where the matched files go: a tool with `files` must have it
  in its command, and a tool without `files` runs once, for the whole
  project. `args` go ahead of `{files}`, which a tool without `files` may
  hold to say where, and else at the end.
- A name in the [catalogue](#catalogue) needs only its tiers, and semgrep
  its `config` as well; any other name must give `run`. An unknown key, a
  tier not in `[tiers]`, a glob that does not parse and `with` on a tool
  that is neither pip nor node are errors.
- Tool and tier names become target names in CMake and make: letters,
  digits, `.`, `_`, `+` and `-`. `all`, `fix` and `doctor` are reserved,
  and a tool and a tier may not share a name.

### Catalogue

The [catalogue](crates/toolkeeper/src/catalogue.toml) says how each tool is
run, which files it reads, and how the image gets it:

| The image installs it as                              | Tools                                                                                                                                                        |
| ----------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| An apt package, from LLVM's repository when versioned | clang-format, clang-tidy, cppcheck and include-what-you-use (the last two the distribution's packages)                                                       |
| An apt package, at the wanted version or not at all   | upx, doxygen, ccache: the [provided tools](#provided-tools)                                                                                                  |
| A pip package, in one virtual environment             | cmake-format, cmake-lint, black, isort, flake8, mypy, semgrep; check-json, check-toml, check-xml, check-yaml and check-docstring-first from pre-commit-hooks |
| A node package                                        | prettier, markdownlint                                                                                                                                       |
| One executable copied from the tool's image           | shfmt, shellcheck, hadolint, gitleaks, trivy, osv-scanner, taplo                                                                                             |
| A component of the Rust toolchain                     | rustfmt (given files), cargo-fmt and clippy (given the workspace); their version is the toolchain's                                                          |
| Nothing: toolkeeper carries it                        | the seven checks below                                                                                                                                       |

- `clippy` runs `cargo clippy --workspace --all-targets -- -D warnings`.
  Its `args`, and the arguments after `--` on the command line, are cargo's
  and go ahead of that `--`: `args = ["--locked"]`. It has no fix mode
  here: cargo's rewrites source beyond its format, and passes what it
  leaves.
- `taplo` is the formatter, `taplo format`. A file it cannot parse is a
  finding; a key given twice is not, and is `check-toml`'s. It reads a
  `.taplo.toml` in the project root by itself; another file is named with
  `args = ["--config", "<file>"]`.
- `include-what-you-use` runs `iwyu_tool` on the files with the compile
  database, and with `--error`, so that a suggested change is a finding;
  `on_finding = "report"` makes it advice. Its `args` are `iwyu_tool`'s,
  such as `["-o", "clang"]`. Arguments for include-what-you-use itself
  follow a `--` after the files, which takes the manifest's own `run`.

The built-in checks are named as the pre-commit-hooks they match. The first
two read text files, leaving alone a file with a NUL in its first 8,000
bytes; the others look at what git records.

| Check                     | Finding                                                               | Fix mode                          |
| ------------------------- | --------------------------------------------------------------------- | --------------------------------- |
| `trailing-whitespace`     | Spaces or tabs at the end of a line.                                  | Removes them.                     |
| `mixed-line-ending`       | A file with both `\n` and `\r\n` endings.                             | The more frequent; `\n` on a tie. |
| `check-added-large-files` | A file the index adds that is over 500 KB.                            | None.                             |
| `check-merge-conflict`    | A conflict marker at the start of a line, during a merge or a rebase. | None.                             |
| `check-symlinks`          | An indexed link that leads nowhere.                                   | None.                             |
| `forbid-submodules`       | A submodule in the index.                                             | None.                             |
| `forbid-new-submodules`   | A submodule the index adds.                                           | None.                             |

`check-symlinks` skips a link the working tree does not hold and passes a
link the system follows in one lookup. A link whose target is not there, or
whose own chain of links has no end (links that lead to each other, or more
in a row than the 40 Linux follows), is a finding. Any other refusal makes
the check unusable, with the path and the system's reason: a directory
without search permission, a path through a directory link that leads to
itself, or a target that is there but takes more than 40 links to reach
once the links in its directories are counted.

trivy, osv-scanner and semgrep each scan the whole project once, and
unlike the other tools they use the network when they run. What trivy
0.77.0, osv-scanner 2.8.1 and semgrep 1.190.0 did in the generated image:

| Scanner       | Scans                                                                        | Uses the network for                                                                | With no network                                                         |
| ------------- | ---------------------------------------------------------------------------- | ----------------------------------------------------------------------------------- | ----------------------------------------------------------------------- |
| `trivy`       | Lock files and secrets, in every file under the root, those git ignores too. | Its vulnerability database, when it holds none or a newer one is due, daily.        | Exits 1 before it scans.                                                |
| `osv-scanner` | The lock files git does not ignore.                                          | Every run: it asks `api.osv.dev` about the packages the lock files name.            | Exits 127 after 19 seconds.                                             |
| `semgrep`     | The files git does not ignore, with the rules `config` names.                | Rules that `config` names in semgrep's registry, such as `p/default`, at every run. | Rules in the project: scans. Registry rules: exits 2 after 100 seconds. |

- Each of those exits is a status other than 0, so the result is `findings`
  and the scanner's own output says why.
- semgrep has no default rules, so a `[tool.semgrep]` without `config` is
  no check: semgrep exits 2 at once with "Cannot create auto config when
  metrics are off", and the result is `findings`. Add a `config` that names
  a rule file or directory in the project, or a registry set.
- osv-scanner exits 128 on a project with no lock file.
- trivy keeps its database, 1.9 GB, below the home directory. The image
  holds none and `docker compose run --rm` keeps none, so each run there
  fetched it, in 18 to 26 seconds. `args = ["--scanners", "secret"]`
  leaves the database out and needs no network.
- trivy and semgrep are given their options that turn off usage reports
  and the look for a newer version.

### Provided tools

upx, doxygen and ccache are in the catalogue as tools a build calls and no
tier runs. A manifest names one with its version and without `tiers`, which
are an error for it:

- `toolkeeper image` installs it, `doctor` reports its path and version,
  and `list` shows it as `provided`.
- A run skips it without looking for it. It is in no tier, so that shows
  only in a run that names none. The CMake and make fragments define no
  target for it.
- The CMake fragment hands the build its path in the cache variable
  `TOOLKEEPER_<NAME>_EXECUTABLE`, `<NAME>` being the tool's name in upper
  case with `-` written `_`: `TOOLKEEPER_UPX_EXECUTABLE`. Every directory of
  the build reads it, so the project calls no `find_program`:

  ```cmake
  if(TOOLKEEPER_CCACHE_EXECUTABLE)
    set(CMAKE_CXX_COMPILER_LAUNCHER "${TOOLKEEPER_CCACHE_EXECUTABLE}")
  endif()
  ```

- The fragment owns that variable for each provided tool the manifest
  names. A tool that is installed, at the wanted version when one is wanted,
  has it set to its path, in place of any earlier value. A tool that is
  absent or at another version has it unset, and `doctor` says which. For a
  tool the manifest does not name the fragment leaves the variable alone: a
  value passed with `-D` stays, and so does one from a configure made while
  the manifest named the tool.
- `bin` names the executable, in place of the first of that name on the
  path.
- The make fragment carries no path. A recipe calls the tool by its name,
  which the image has on its path.

### Files and results

- The project's files are its tracked files plus untracked ones git does
  not ignore, so build output is skipped without a prune list; with
  `--staged`, the files the index adds, copies, modifies or renames.
  `include` and `exclude` narrow them for every tool, and a tool's `files`
  and `exclude` choose among them by name.
- A symlink, and a file below a symlinked directory, is in no list, so a
  fix never writes through one.
- A file whose name begins with `-` is passed as `./<name>`, so no tool
  reads it as an option.
- A tool named without a `/` is the first match on `PATH`; a relative
  `PATH` entry is taken from the directory toolkeeper is started in. When a
  version is wanted, `<name>-<major>` anywhere on `PATH` is taken before
  `<name>`, as distributions name side-by-side installs (`clang-format-21`).
  The Rust toolchain's tools are the exception: `cargo` and `rustfmt` are
  looked up by those names alone. The one file found is asked its version,
  or the `rustc` beside it is, and it is the file run. Whether it may be
  executed is asked of the system.

Each tool of a run ends with one result:

| Result     | When                                                                                                                                                                                                                   |
| ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `pass`     | The tool exited 0.                                                                                                                                                                                                     |
| `findings` | It exited with another status, and its `on_finding` is `fail`. The run exits 1.                                                                                                                                        |
| `reported` | The same, and its `on_finding` is `report`.                                                                                                                                                                            |
| `skipped`  | No file matched, so the tool was not looked for and need not be installed; or `--fix` was given and it has no fix mode; or it is a [provided tool](#provided-tools).                                                   |
| `unusable` | It is not installed or not executable, could not be started, reports no version or another one, lacks its compile database, or is a built-in check that did not complete or was given `--` arguments. The run exits 2. |

### Reports

`--report <file>` writes JSON: `schema`, `toolkeeper` (its version),
`manifest`, `root`, `tier`, `staged`, `fix`, `exit_code`, `output_error`,
`seconds`, and per tool `name`, `result`, `reason`, `files`, `seconds`,
`output` and `output_truncated`. A tool's output is cut at 256 KiB.
`output_error` is null, or the first reason toolkeeper could not write to
the terminal or to the summary file: the exit code is then 2 and each
tool's `result` is still its own. A reader that stops early, such as
`head`, is no such failure. `--summary <file>`
appends a Markdown table and each failing tool's first 40 lines of output,
which is what a CI job summary file takes. Both are written when tools
have findings or are unusable too. The summary is written first: when the
report then cannot be written the exit code is 2, and the summary already
holds the tools' results under a heading that does not mention that
failure. A report and a summary that would be one file are refused before
anything runs: each name of a path is resolved as the write would reach
it, links and `..` included, and a name that does not exist yet is taken
as written. A hard link, or a link to a file that does not exist yet, is
not seen as the other file, so name two files. A path the system cannot
look up is not compared; its write fails with the system's reason. With either option a whole-project tool's output is captured as
well as shown.

### Git hooks

```toml
[tiers]
commit = "what runs when a commit is made"

[hooks]
pre-commit = "commit"
```

`[hooks]` gives `pre-commit` or `pre-push` the tier it runs. `install-hooks`
writes a script per entry into git's hooks directory (asked of git, so a
worktree and `core.hooksPath` are honoured); the script calls `toolkeeper
run --hook <name>`, naming the executable by the path it was installed
from, and fails with a message when that is gone.

- The commit hook gives the tools the staged files only, and checks without
  fixing: run `toolkeeper run --fix` and stage the result.
- The tools read the working copy. When a staged file also has unstaged
  changes the hook stops and names the files: stage or stash the changes,
  then commit again. `run --staged --fix` goes ahead, since it writes the
  working copy for the caller to stage.
- A hook script is toolkeeper's when its second line begins with the mark
  toolkeeper writes there. Any other file, or a symlink, is never
  overwritten or removed. `remove-hooks` removes both hooks' scripts
  whatever `[hooks]` holds now.
- A commit from a subdirectory or another worktree finds the manifest and
  the root at the same place relative to the top of its own tree.

With `install-hooks --image`, run from the image as in the
[examples](#examples), each hook runs its tier there, so the host needs
docker and neither toolkeeper nor a tool:

- `toolkeeper image` must have written the compose file first. When the
  image is missing, `docker compose run` builds it without a notice.
- `git commit -a` and `git commit <path>` stage into a temporary index;
  the script passes it on, so the image checks what that commit records.
- The image is given the project root and nothing above it, so `--image`
  is refused unless that root is the top of the repository, and in a
  linked worktree (whose git directory is elsewhere) the hook stops and
  says so.

### CMake

```cmake
include(FetchContent)
FetchContent_Declare(toolkeeper
  GIT_REPOSITORY https://github.com/apexedgesystems/toolkeeper
  GIT_TAG v0.1.0)
FetchContent_MakeAvailable(toolkeeper)
toolkeeper_init()
```

`toolkeeper_init([MANIFEST <file>] [PREFIX <text>])` defines `check-<tool>`,
`check-<tier>`, `check-all`, `check-fix` and `check-doctor`, each calling
`toolkeeper` with the build directory, and re-runs the configure step when
the manifest changes. The executable is built by cargo into the project's
build directory at configure time, or `TOOLKEEPER_EXECUTABLE` names one.
`-DFETCHCONTENT_SOURCE_DIR_TOOLKEEPER=<dir>` uses a local checkout.

Without FetchContent, the generated fragment can be included directly, as
[examples/cmake_demo](examples/cmake_demo) does:

```cmake
find_program(TOOLKEEPER toolkeeper REQUIRED)
execute_process(
  COMMAND ${TOOLKEEPER} cmake --manifest ${CMAKE_SOURCE_DIR}/toolkeeper.toml
  OUTPUT_FILE ${CMAKE_BINARY_DIR}/toolkeeper.cmake COMMAND_ERROR_IS_FATAL ANY)
include(${CMAKE_BINARY_DIR}/toolkeeper.cmake)
```

`toolkeeper cmake` refuses a manifest, root or executable path that holds
`"`, `\`, `$`, `;`, `[`, `]` or a line break, which the fragment cannot
carry. A path with spaces is carried.

The module also packs an executable with [UPX](https://upx.github.io),
one call per target:

```cmake
add_executable(app src/main.cpp)
toolkeeper_upx(app)
```

`toolkeeper_upx(<target> [OUTPUT <file>] [ARGS <upx arguments>...])` does
this when the cache option `TOOLKEEPER_UPX` is on:

- Packing is off by default (`-DTOOLKEEPER_UPX=ON` turns it on): it adds to
  every link, and a debugger finds no `main` in a packed executable. Off,
  the call checks the target and adds nothing to the build.
- The executable is packed in place as the last step of its link, so what
  the build runs, tests and installs is the packed file. A build with
  nothing to link packs nothing, and turning the option on or off links the
  executable again.
- With `OUTPUT <file>` the executable is left as linked and the packed
  file is written there instead, after every link, in place of an earlier
  one. A relative path is taken from the current binary directory, its
  directory is made, and the build's `clean` removes the file. Nothing
  installs it: the project does, or leaves it.
- `ARGS` are given to UPX ahead of the file; without them UPX chooses the
  compression. Its output is shown as it prints it. `ARGS -qq` makes that
  one line, and UPX then gives no reason when it refuses a file that is
  packed already.
- UPX is the file the cache entry `TOOLKEEPER_UPX_EXECUTABLE` names, and
  the function looks for no other. `toolkeeper_init()` sets the entry for a
  manifest that names `[tool.upx]`, so call it first; without that entry
  in the manifest, pass `-DTOOLKEEPER_UPX_EXECUTABLE=<path>`. With packing
  on and the entry empty, configuring fails and says both.
- A target that is not an executable the project builds, such as a library
  or an imported executable, is refused when configuring, with packing off
  too. What UPX refuses fails the build with UPX's message: an executable
  for a processor it does not pack, or a second call for one target.

### Make

```make
build/toolkeeper.mk: toolkeeper.toml
	@mkdir -p $(dir $@)
	@toolkeeper make --manifest toolkeeper.toml > $@.tmp
	@mv $@.tmp $@
include build/toolkeeper.mk
```

The recipe lines begin with a tab, as make requires. The fragment defines
the same targets as the CMake one. `make check-shellcheck
ARGS="--severity=error"` passes `ARGS` after `--`, and `TOOLKEEPER` and
`TOOLKEEPER_OPTS` are make variables a caller may override. Writing through
a temporary file means a manifest toolkeeper refuses leaves no empty
fragment for the next run to include. `toolkeeper make` refuses a manifest
or root path that holds `#` or a line break; a path with spaces is carried.

### Sanitizer builds

```cmake
toolkeeper_sanitizers()              # then the targets
```

`toolkeeper_sanitizers()` comes with `toolkeeper_init()`, or from an
`include()` of this repository's `cmake/Toolkeeper.cmake`. It compiles and
links every target made after the call, in its directory and below, with
the sanitizers the cache variable `TOOLKEEPER_SANITIZER` lists. Empty, as
it is by default, nothing is added: the call stays in the project and each
build directory chooses.

```bash
cmake -S . -B build/asan -DTOOLKEEPER_SANITIZER=address,undefined
```

- The names are the compiler's own, between commas or semicolons, and go
  to it as written. The flags, to compile and to link, are
  `-fsanitize=<names>`, `-fno-sanitize-recover=all` and
  `-fno-omit-frame-pointer`. Without the second, undefined behaviour is
  reported and the program goes on to exit 0; with it, a finding gives the
  process a status other than 0, so the test that meets it fails.
- Nothing else is set. Optimization and debug information stay the build
  type's, and runtime options such as `ASAN_OPTIONS` stay with the command
  that runs the tests.
- Where the call stands decides what is instrumented: every target and
  subdirectory made after it, a dependency fetched after it included, and
  nothing made before it. There is no form for named targets, since a
  sanitizer's runtime has to be in the whole program. It needs no
  `toolkeeper_init()`.
- toolkeeper keeps no list of names. The compiler knows which sanitizers
  it has and which combine, and what it refuses fails the build, not the
  configure step, in its words. A toolchain without the sanitizer's
  runtime is given the flags like any other: for `address`,
  arm-none-eabi-gcc 13.2 ended the link with `cannot find -lasan`. Below,
  `nosuch` and `address,thread` from GCC 14 and Clang 21, and
  `realtime,undefined` from Clang 21:

```text
g++-14: error: unrecognized argument to '-fsanitize=' option: 'nosuch'
clang++-21: error: unsupported argument 'nosuch' to option '-fsanitize='
cc1plus: error: '-fsanitize=thread' is incompatible with '-fsanitize=address'
clang++-21: error: invalid argument '-fsanitize=address' not allowed with '-fsanitize=thread'
clang++-21: error: invalid argument '-fsanitize=realtime' not allowed with '-fsanitize=undefined'
```

A sanitizer run joins a tier as a project command, with a build directory
of its own:

```toml
[tool.asan]
run = ["sh", "-c", """
  cmake -S . -B build/asan -DTOOLKEEPER_SANITIZER=address,undefined &&
  cmake --build build/asan &&
  ctest --test-dir build/asan --output-on-failure"""]
tiers = ["nightly"]
```

`toolkeeper run --tier nightly` then builds and tests under the sanitizer
beside the tier's other tools, and `check-asan` is its CMake and make
target. It runs where the compiler is, which is not the generated
[image](#image-1).

### Image

`toolkeeper image` writes `toolkeeper.Dockerfile` and
`docker-compose.toolkeeper.yml` into `[image] dir`, a directory under the
project root written without `.` or `..` and reached through no symlink. A
project commits both and uses them the same way on a workstation and in CI;
`image --check` exits 1 when either is stale.

- The Dockerfile installs each catalogue tool by its recipe. Python tools
  share one virtual environment. Node tools are installed in a stage on the
  official node image, and the final image takes that stage's `node` and
  the packages, not npm. Rust tools bring the toolchain at the wanted
  version from the official rust image, about 600 MB, and not rustup.
  Called directly its tools read no `rust-toolchain.toml`, and no run
  fetches a toolchain or a component.
- All of that is under `/opt/toolkeeper`: `bin` holds toolkeeper and the
  executables copied from other images, and `python`, `node` and `rust`
  each have a `bin` of their own. The path names the four in one line,
  the same whatever the manifest holds. `bin` and the toolchain are ahead
  of the base image's entries: toolkeeper looks `cargo` and `rustfmt` up
  by those names alone, so the ones it runs, and the `rustc` it asks the
  version of, are the recipe's on a base image that holds its own too.
  The Python environment and node are behind them, so the base image's
  `python3`, `pip` and `node` stay its own.
- The distribution packages, a tool's own apt repository included, are
  installed by `/opt/toolkeeper/apt.sh`, which the image keeps.
- `[image] packages` names distribution packages the image installs beside
  the tools, for what the project's own commands call: `packages = ["make"]`
  when a tier is started through make inside the image. A name holds
  lowercase letters, digits, `+`, `-` and `.`, and carries no version.
- toolkeeper is built in a first stage with `cargo install --locked`, from
  `[image] toolkeeper_git` at `[image] toolkeeper_rev` (best a commit id,
  which cannot move), or else at the tag of the version that generated the
  file. Each is one quoted word of the build command and may hold no space,
  single quote or backslash. A `TOOLKEEPER` build argument naming an image
  that holds `/toolkeeper` replaces that stage.
- The compose file has one service that builds the Dockerfile, mounts the
  project at `/work` and runs `toolkeeper` as `TOOLKEEPER_UID` and
  `TOOLKEEPER_GID`, so a fix writes files the caller owns.
- `toolkeeper image --lock` also writes a lock file beside the manifest,
  under the manifest's name with the extension `lock` (`toolkeeper.lock`):
  a line per image the Dockerfile names, with the digest its registry
  gives that reference now. Those are the base, the images toolkeeper,
  the node tools and the Rust toolchain are installed in, and the image
  of each copied tool. The digests are asked through
  `docker buildx imagetools inspect`, which pulls nothing. A project
  commits the file, and while it is there `image` and `image --check`
  write each reference with its digest (`ubuntu:24.04@sha256:...`) and
  need neither docker nor a network, so a build starts from the same
  images whatever a tag has come to name since. `image --lock` asks for
  every digest again, which is how a base image's updates are taken.
- The lock file holds exactly the images the Dockerfile names. When a
  change to the manifest or to toolkeeper names another image (a copied
  tool's version, `base`, `node`) or drops one, both `image` and
  `image --check` stop with exit 2 and name the image until
  `image --lock` is run again: no reference is written without its
  digest. A base the manifest writes with a digest of its own, as in
  `base = "debian:12@sha256:..."`, is written as given and is not in the
  lock file.
- The image's tag is a 64-bit hash of the Dockerfile's text. Changing a
  tool, a version or a digest in the lock file changes it; changing a
  tier, an argument or an exclude does not.
- The image holds the check and provided tools, not compilers: a tool that
  needs the project's build, such as clang-tidy with its compile database,
  is not served by it. A project command that needs only a shell runs there.
- Two such tools run there once the manifest brings the rest. clippy
  compiles the project's dependencies: without a network they must be in
  the tree, where `cargo vendor` puts them, and a build script or a
  procedural macro among them is linked, which takes
  `packages = ["gcc", "libc6-dev"]`. The include-what-you-use package of
  Ubuntu 24.04 brings clang and the C++ library's headers, so with
  `packages = ["cmake", "make"]` a database configured there with
  `clang++` serves it.

A project's own image on the same base takes the tools from the tools
image with one copy, one command and one path line:

```dockerfile
ARG TOOLS=myproject-toolkeeper
FROM ${TOOLS} AS tools
FROM ubuntu:24.04
COPY --from=tools /opt/toolkeeper /opt/toolkeeper
RUN sh /opt/toolkeeper/apt.sh
ENV PATH="/opt/toolkeeper/bin:/opt/toolkeeper/rust/bin:${PATH}:/opt/toolkeeper/python/bin:/opt/toolkeeper/node/bin"
```

```bash
docker build --build-arg TOOLS="$(docker compose -f docker-compose.toolkeeper.yml config --images)" .
```

- The build argument names the tools image with its tag, which changes
  with the recipe; `docker compose config --images` prints it.
- The directory goes to the same path: the Python environment names its
  files by absolute path.
- `apt.sh` installs what the tools image installed from the distribution:
  git, the apt tools with their repository, `[image] packages`, and what
  the copied tools load there, a `python3` for the environment and
  `libatomic1` for node. Without it the copied executables and the Rust
  toolchain run, and the Python, node and apt tools do not.
- The path line is the tools image's own, and the image that copies the
  directory decides where each entry sits: ahead of `${PATH}` it is found
  before the image's own executables of the same name, behind it after
  them. `/opt/toolkeeper/python/bin` holds the environment's `python3`
  and `pip`, so it stays behind.
- An image with its own Rust toolchain keeps it for its builds by moving
  that entry behind `${PATH}`. toolkeeper then runs that image's `cargo`
  and `rustfmt`, and `doctor` reports their version against the wanted
  one:

  ```dockerfile
  ENV PATH="/opt/toolkeeper/bin:${PATH}:/opt/toolkeeper/rust/bin:/opt/toolkeeper/python/bin:/opt/toolkeeper/node/bin"
  ```

- An image with its own `node` runs the node tools on it. Moving
  `/opt/toolkeeper/node/bin` ahead of `${PATH}` runs them, and everything
  else in the image, on the tools image's.

CI pulls the tag, and builds and pushes only when the pull finds nothing.
`TOOLKEEPER_IMAGE` names the repository; unset, the image is local under
`[image] name`:

```bash
export TOOLKEEPER_IMAGE=registry.example/myproject-toolkeeper
docker compose -f docker-compose.toolkeeper.yml pull toolkeeper \
  || { docker compose -f docker-compose.toolkeeper.yml build toolkeeper \
       && docker compose -f docker-compose.toolkeeper.yml push toolkeeper; }
```

### GitHub Actions

This repository is also an action: a step that runs one tier in the
project's [image](#image), on a runner with docker and its compose plugin.
The [examples](#examples) show a job.

| Input          | Description                                                                                                                                 |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| `tier`         | The tier to run (required).                                                                                                                 |
| `compose-file` | The generated compose file, as a path from the workspace (default: `docker-compose.toolkeeper.yml`, its place when `[image] dir` is unset). |

- The step is one `docker compose run` of the generated service, as the
  runner's user. Docker builds the image when it holds none under the
  compose file's tag; one an earlier step put there is used as it is, which
  is where a registry or a `TOOLKEEPER` build argument comes in. The action
  caches no layers itself.
- The results go to the job summary. The step's summary file is mounted
  into the container beside the project, so the checkout gains no file.
- The step ends with toolkeeper's [exit code](#exit-codes). When docker
  cannot read the compose file or build the image, no tool has run, the
  summary is empty and the code is docker's: 1 in both cases.
- The toolkeeper that runs is the image's, whichever commit the action is
  pinned to.

### Limits

- The lock file pins images and nothing else. A tool without a version, a
  `with` package without one and every apt package are installed at
  whatever their source serves on the day of the build, and no apt, pip
  or node package is held to a checksum. Without a lock file the images
  are named by tag as well, and a tag can be moved. The image tag
  therefore says "same recipe", not "same bytes"; without
  `toolkeeper_rev` the recipe names toolkeeper by a tag, which can be
  moved, and a `TOOLKEEPER` build argument gives a different image under
  the same tag.
- `image --lock` needs docker with its buildx plugin and every image in a
  registry that answers. An image that is only on the build machine, or
  a registry that refuses the request as Docker Hub does past its rate
  limit, stops it with docker's reason, and nothing is written. For an
  image of several platforms the digest names the list of them; a build
  from one has been run on x86_64 only.
- An apt recipe ignores a wanted version unless the package name carries
  it; `doctor` reports the mismatch. A [provided tool](#provided-tools)'s
  recipe asks apt for a package version that begins with the wanted one
  (`upx-ucl=4.2*`), and the image build fails where the base's release
  carries none. The version is the release's to choose: Ubuntu 24.04 carries
  upx 4.2.2, doxygen 1.9.8 and ccache 4.9.1. Debian 12 carries no
  `upx-ucl` package, and versions its ccache package `4.8+really4.7.5`,
  which a wanted `4.7` does not match.
- toolkeeper is built in the image on Debian 11, so the base needs glibc
  2.31 or newer. CI builds and runs it on an Ubuntu 24.04 base only; a
  Debian base (`rust:1.88-slim`) has been built and run by hand.
- The tools directory serves another image on the tools image's base
  only. Copied from an `ubuntu:24.04` tools image into `ubuntu:22.04`,
  `apt.sh` ran and every tool worked but the Python ones: their
  environment holds packages for the `python3` it was built with.
- The generated Dockerfile holds a here-document, which BuildKit reads.
  With BuildKit switched off (`DOCKER_BUILDKIT=0`), docker 29 stops at
  that line.
- A Rust tool's version is asked of the `rustc` beside it, run in the
  directory toolkeeper was started from. Under rustup that is the toolchain
  a `rust-toolchain.toml` there selects. In the generated image both are
  the image's toolchain.
- clippy fetches a dependency that is not in the tree at every run in the
  image, into a home directory that ends with the container; without a
  network the run ends as findings, with cargo's message.
- include-what-you-use passes over a file the compile database does not
  hold, with a warning that a passing run does not show. Its package
  carries no version: Ubuntu 24.04 gives 0.21, built on clang 17, the one
  it has been run at.
- taplo's image holds the executable where the recipe looks from 0.10.0
  on; the image for 0.9.3 does not build.
- A serial tool's files must fit one command line; when they do not, the
  tool is unusable and the system's reason is shown.
- Files are chosen by name: a script without an extension is not given to
  the tools for its language. The large-file limit and the batch size are
  not settings.
- A tool's usage error is counted as findings.
- `check-symlinks` puts each link to the system once. On the one
  workstation it was measured on, Linux 6.8 now and then refused a path
  through more than 20 links that it otherwise follows. The check is then
  unusable for that run, not a finding; run it again.
- `toolkeeper_upx()` has been run with CMake 3.24 and 3.28, UPX 4.2.2, and
  the Makefile and Ninja generators. Called with packing on from another
  directory than the one that creates the target, or with an alias, CMake
  stops with `TARGET ... was not created in this directory`.
- With a multi-configuration generator the option packs every
  configuration, each into the one `OUTPUT` unless that holds `$<CONFIG>`;
  an expression that names a target is refused there by CMake.
  Turning the option off leaves an earlier `OUTPUT` where it is. One
  deleted by hand comes back at the next link under the Makefile
  generators; Ninja links again for it.
- Installing a packed executable: CMake cannot rewrite the run path of
  one, so an executable that links a shared library of the build tree is
  installed still naming that tree, without a message;
  `CMAKE_BUILD_WITH_INSTALL_RPATH` links it with the installed run path
  from the start. `cmake --install --strip` prints `strip`'s refusal of
  each packed file and installs it as packed; `-s` on the link line strips
  before the packing.
- `toolkeeper_sanitizers()` has been run with `address`, `undefined` and
  `thread` under GCC 13, 14 and 16 and Clang 19, 20 and 21, with `memory`
  under those Clangs and with `realtime` under Clang 20 and 21: a program
  with a defect its sanitizer finds exited with a failure status each
  time. GCC refused `memory` and `realtime`, and Clang 19 `realtime`.
- In a Docker container with the default seccomp profile, on a host with
  32 bits of address randomization (`vm.mmap_rnd_bits`), a program with no
  defect failed as it started in 9 or more of 20 runs under the thread and
  memory sanitizers. With `--security-opt seccomp=unconfined` it ran every
  time under Clang 19 and 21 and GCC 16; under GCC 13 and 14 it needed
  `setarch -R` in front of it too.
- Linux is the supported system, and x86_64 the only processor it has been
  run on. Nothing in it is written for one processor.

---

## Examples

The four below assume a manifest with a `commit` and a `pr` tier, a
`shellcheck` entry, a `[hooks]` entry for `pre-commit`, and `[image] dir`
unset. A project's first use:

```bash
toolkeeper list                  # what the manifest selects
toolkeeper doctor                # what is installed, at which version
toolkeeper run --tier commit     # run a tier
toolkeeper run --tool shellcheck -- --severity=error
toolkeeper install-hooks         # the tiers [hooks] names run at commit time
```

Without the tools on the host:

```bash
toolkeeper image
export TOOLKEEPER_UID=$(id -u) TOOLKEEPER_GID=$(id -g)   # so --fix writes your files
docker compose -f docker-compose.toolkeeper.yml build
docker compose -f docker-compose.toolkeeper.yml run --rm toolkeeper run --tier commit
docker compose -f docker-compose.toolkeeper.yml run --rm toolkeeper install-hooks --image
```

In CI, with a report and a job summary:

```bash
toolkeeper run --tier pr --report build/toolkeeper/pr.json --summary "$GITHUB_STEP_SUMMARY"
```

On GitHub with the tools in the image, where `toolkeeper image` has written
the two files and they are committed; `<commit>` is a commit of this
repository:

```yaml
jobs:
  pr:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7
      - uses: apexedgesystems/toolkeeper@<commit>
        with:
          tier: pr
```

Complete projects: [examples/cmake_demo](examples/cmake_demo) takes its
targets from the CMake fragment and has a sanitizer build in a tier, and
[examples/image_demo](examples/image_demo) takes its tools from an image;
run `toolkeeper image` there first.
[examples/edge/check.sh](examples/edge/check.sh) runs the edge cases, and
at its end runs itself as a git hook would start it, to check the calling
repository is left as it was.

---

## See Also

- [CONTRIBUTING.md](CONTRIBUTING.md) -- building, the gates, and the conventions a change follows.
- [CHANGELOG.md](CHANGELOG.md) -- release history.
- [SECURITY.md](SECURITY.md) -- how to report a vulnerability.
- [SUPPORT.md](SUPPORT.md) -- where questions, bugs and ideas go.
