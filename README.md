# toolkeeper

**Platform:** Linux, in a git repository
**Language:** Rust 1.89
**License:** MIT

One manifest for a project's tools, and one way to call each: the checks a tier runs and the tools a build calls.

---

## Overview

A project's formatters, linters, analyzers and scanners are usually
described several times over: an install step in an image, a hook
configuration, a make target, a CI job. `toolkeeper` reads one file,
`toolkeeper.toml`, and from it runs the tools, reports whether each is
installed at the wanted version, writes git hooks, writes CMake and make
targets, and writes the Dockerfile for an image that holds the tools.

The tools a build calls, a compiler cache, a packer, a documentation
generator, are usually wrapped once more in each project's build files.
Here the manifest names them as it names the checks, the generated
Dockerfile installs them where the project is built, and a build of any
kind calls each through a [command](#build-commands) of toolkeeper's, or in
CMake through a [function](#cmake) that runs it. The project then keeps no
wrapper of its own.

The version is 0.x: the manifest keys and the command line may still
change, and every breaking change is marked in the
[changelog](CHANGELOG.md).

---

## Install

```bash
git clone https://github.com/apexedgesystems/toolkeeper
cargo install --locked --path toolkeeper/crates/toolkeeper   # puts toolkeeper in ~/.cargo/bin
toolkeeper cmake --package ~/.cargo/lib/cmake/Toolkeeper     # for find_package(Toolkeeper)
```

This needs Rust 1.89 or newer and git. toolkeeper itself is one executable
of about 2 MB. The tools a manifest names are separate programs: they come
from the host or from the [generated image](#image), and `toolkeeper
doctor` says which are present. The [built-in checks](#catalogue) need
nothing else.

A CI job, or a project that needs a commit no release holds, installs that
commit:

```bash
cargo install --locked --git https://github.com/apexedgesystems/toolkeeper --rev <commit> toolkeeper
```

---

## Quick Start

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
toolkeeper --version
```

### run

Runs the selected tools and prints one line per tool.

```text
toolkeeper run [--tier <name>] [--tool <name>]... [options] [-- <args>]
```

| Option            | Description                                                                                        |
| ----------------- | -------------------------------------------------------------------------------------------------- |
| `--fix`           | Apply the fix mode of each tool that has one, then check with the others (optional).               |
| `--hook <name>`   | Run the tier `[hooks]` gives this git hook, so not with `--tier`; `pre-commit` implies `--staged`. |
| `--report <file>` | Write the results as JSON (optional).                                                              |
| `--verbose`       | Print what a tool given files prints when it passes as well (optional).                            |
| `--no-skip`       | A selected tool that has no file to read is exit 2 (optional).                                     |

- A tool given files runs in parallel batches, about one per job, of at
  most 1,000 files or 128 KiB of paths, and at least 4 files where there are
  that many. Only a failing batch's output is printed, and with `--verbose`
  a passing one's as well. A tool the [catalogue](#catalogue) lists with
  "in one invocation" is given every file at once.
- When checking, the tools given files run at the same time and share
  `--jobs` processes; their output is printed in the order of their names.
  A tool's time includes its wait for a free process, so the times do not
  add up to the `total` line. With `--fix` the tools that have a fix mode
  run first, one at a time, since two fixers may write the same file; the
  others then check what those left.
- A tool without globs, or whose command holds no `{files}`, then runs once
  with the terminal attached, one at a time.
- A tool's output is read until the tool and every process it started have
  closed it. A process it leaves running with the output open, such as a
  server started in the background, holds the run for about half a second
  after the tool has ended; what that process writes later is not read,
  and the write fails.
- `--fix` runs the check of a tool without a fix mode, so one call fixes
  what can be fixed and fails on the rest.
- The arguments after `--` go ahead of the tool's file list, and need
  exactly one `--tool`. A built-in check takes none.
- A selection that names no tool (an empty tier) is an error: a gate that
  checked nothing does not pass.

### Other commands

| Command         | Synopsis                                                                                                                                                    | Result                                                                                                               |
| --------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| `list`          | `toolkeeper list [--tier <name>] [--tool <name>]...`                                                                                                        | Prints the selected tools: version, policy, catalogue, custom or provided, tiers.                                    |
| `list`          | `toolkeeper list --catalogue`                                                                                                                               | Prints what a project calls for each catalogue tool and its compiler, as `tool<TAB>command`. It reads no manifest.   |
| `files`         | `toolkeeper files [--tier <name>] [--tool <name>]... [--staged] [--path <path>]...`                                                                         | Prints the files each selected tool is given, as `tool<TAB>path`.                                                    |
| `doctor`        | `toolkeeper doctor [--tier <name>] [--tool <name>]... [--build-dir <dir>]`                                                                                  | Prints each selected tool's path and installed version against the wanted one.                                       |
| `install-hooks` | `toolkeeper install-hooks [--image]`                                                                                                                        | Writes the [git hooks](#git-hooks) `[hooks]` names; each runs its tier.                                              |
| `remove-hooks`  | `toolkeeper remove-hooks`                                                                                                                                   | Removes the git hooks toolkeeper wrote.                                                                              |
| `image`         | `toolkeeper image [--check \| --lock]`                                                                                                                      | Writes a Dockerfile and a compose file for an [image](#image) of the manifest's tools.                               |
| `cmake`         | `toolkeeper cmake [--prefix <text> \| --no-targets]`                                                                                                        | Prints a [CMake](#cmake) fragment with a target per tool and per tier, and where each [build tool](#build-tools) is. |
| `cmake`         | `toolkeeper cmake --package <dir>`                                                                                                                          | Writes the package `find_package(Toolkeeper)` reads into `<dir>`. It reads no manifest and takes no other option.    |
| `make`          | `toolkeeper make [--prefix <text>]`                                                                                                                         | Prints a [make](#make) fragment with a target per tool and per tier.                                                 |
| `upx`           | `toolkeeper upx --input <file> [--output <file>] [--unpack \| --test \| --allow-unpacked] [-- <args>]`                                                      | Packs a linked file with the manifest's UPX, or unpacks or tests a packed one.                                       |
| `doxygen`       | `toolkeeper doxygen --output <dir> [--input <path>]... [--per <name>]... [--warnings-as-errors] [--jobs <n>] [-- <KEY=value>...]`                           | Generates documentation with the manifest's Doxygen.                                                                 |
| `coverage`      | `toolkeeper coverage --profiles <dir> --output <dir> [--ignore <regex>] [--floor <metric=percent>]... [--group <dir>]... [--summary <file>] -- <object>...` | Writes a coverage report with the manifest's llvm-cov, and prints its figures.                                       |
| `coverage`      | `toolkeeper coverage --input <file> [--floor <metric=percent>]... [--group <dir>]... [--summary <file>]`                                                    | Prints the figures of a report another tool wrote, in any language.                                                  |
| `coverage`      | `toolkeeper coverage --clean --profiles <dir>`                                                                                                              | Removes the profiles earlier runs left.                                                                              |
| `flags`         | `toolkeeper flags sanitizers [<name>...] [--link] [--rust]`                                                                                                 | Prints the flags of a [sanitizer build](#sanitizer-builds), one to a line. It reads no manifest.                     |
| `flags`         | `toolkeeper flags coverage [--mcdc] [--link] [--profiles <dir>]`                                                                                            | Prints the flags of a build with Clang's [coverage](#coverage) instrumentation, one to a line. It reads no manifest. |
| `command`       | `toolkeeper command <tool>`                                                                                                                                 | Prints the command line of a [build tool](#build-tools), one word a line.                                            |
| `ccache`        | `toolkeeper ccache --stats \| --zero \| --clear`                                                                                                            | Prints or zeroes the statistics of the manifest's ccache, or empties its cache.                                      |
| `sccache`       | `toolkeeper sccache --stats \| --zero`                                                                                                                      | The same for sccache, which has no option to empty its cache.                                                        |
| `clang-tidy`    | `toolkeeper clang-tidy [--cuda <dir> [--cuda-arch <n>]] [--on-finding <policy>] -- <source>... [-- <args>]`                                                 | Runs the manifest's clang-tidy on the sources named, without a compile database.                                     |
| `sbom`          | `toolkeeper sbom --output <file> [-- <args>]`                                                                                                               | Writes a CycloneDX bill of materials of the project with the manifest's Trivy.                                       |

`upx` and the commands after it are for a build;
[Build commands](#build-commands) says what each does, and
[Coverage figures](#coverage-figures) what `coverage` does with figures. A
command named after a tool has the tool do something; `command <tool>` runs
nothing and prints how a build starts the tool itself; `coverage` and `sbom`
are named after what they write. `toolkeeper list --catalogue` prints the
ones that serve each tool.

### Options

The options of `run` alone are in its table.

| Option                     | Commands                                                  | Description                                                                                                                                                                                                                                                                                                                                                                               |
| -------------------------- | --------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `--help`, `-h`             | every command, or none                                    | Print the usage text; taken anywhere ahead of a `--`.                                                                                                                                                                                                                                                                                                                                     |
| `--manifest <file>`        | every command but `flags`                                 | The manifest (default: `toolkeeper.toml` in the current directory).                                                                                                                                                                                                                                                                                                                       |
| `--root <dir>`             | every command but `flags`                                 | The project root (default: the manifest's directory).                                                                                                                                                                                                                                                                                                                                     |
| `--tier <name>`            | `run`, `list`, `files`, `doctor`                          | Select the tools in one tier (optional).                                                                                                                                                                                                                                                                                                                                                  |
| `--tool <name>`            | `run`, `list`, `files`, `doctor`                          | Select one tool; repeatable (optional).                                                                                                                                                                                                                                                                                                                                                   |
| `--staged`                 | `run`, `files`                                            | Give tools only the files staged for commit (optional).                                                                                                                                                                                                                                                                                                                                   |
| `--path <path>`            | `run`, `files`                                            | Give tools only the files under this directory of the project, or this file; repeatable (optional).                                                                                                                                                                                                                                                                                       |
| `--build-dir <dir>`        | `run`, `doctor`                                           | The build directory, for tools that need the compile database; `doctor` checks that it holds one, as a run would.                                                                                                                                                                                                                                                                         |
| `--prefix <text>`          | `cmake`, `make`                                           | Target name prefix: letters, digits and `. _ + -`, not beginning with `-` or `.` (default: `check-`).                                                                                                                                                                                                                                                                                     |
| `--check`                  | `image`                                                   | Write nothing; exit 1 when a file is missing or stale (optional).                                                                                                                                                                                                                                                                                                                         |
| `--lock`                   | `image`                                                   | First ask the registries for the digest of each image the Dockerfile names, fetch each release archive for its checksum, and write the [lock file](#image) (optional).                                                                                                                                                                                                                    |
| `--image`                  | `install-hooks`                                           | The hooks run their tier in the tools image (optional).                                                                                                                                                                                                                                                                                                                                   |
| `--catalogue`              | `list`                                                    | Print the commands a project calls for each tool of the [catalogue](#catalogue), a manifest's or not, and for its compiler's flags; given alone.                                                                                                                                                                                                                                          |
| `--package <dir>`          | `cmake`                                                   | Write the CMake package into `<dir>` and print no fragment; given alone.                                                                                                                                                                                                                                                                                                                  |
| `--no-targets`             | `cmake`                                                   | Write where the tools are and define no target, for a project whose own entry calls toolkeeper (optional).                                                                                                                                                                                                                                                                                |
| `--summary <file>`         | `run`, `coverage`                                         | Append the results as Markdown, for a CI job summary (optional).                                                                                                                                                                                                                                                                                                                          |
| `--input <path>`           | `upx`, `doxygen`, `coverage`                              | `upx`: the one file it takes. `doxygen`: a file or directory it reads; repeatable (optional). `coverage`: the figures to read in place of writing a report, an LCOV file or a `summary.json`.                                                                                                                                                                                             |
| `--output <path>`          | `upx`, `doxygen`, `coverage`, `sbom`                      | `upx`: the file written, in place of the input being changed where it is (optional). `doxygen`, `coverage`: the directory written into. `sbom`: the file written.                                                                                                                                                                                                                         |
| `--unpack`                 | `upx`                                                     | Write the file as it was before it was packed (optional).                                                                                                                                                                                                                                                                                                                                 |
| `--test`                   | `upx`                                                     | Check that the file is packed and unpacks whole, and write nothing (optional).                                                                                                                                                                                                                                                                                                            |
| `--allow-unpacked`         | `upx`                                                     | A file UPX declines to pack is no error (optional).                                                                                                                                                                                                                                                                                                                                       |
| `--jobs <n>`               | `run`, `doxygen`                                          | Tool processes at once, `run`'s version queries included (default: every core).                                                                                                                                                                                                                                                                                                           |
| `--per <name>`             | `doxygen`                                                 | One set of pages for each directory under the inputs that holds an entry of this name; repeatable (optional).                                                                                                                                                                                                                                                                             |
| `--warnings-as-errors`     | `doxygen`                                                 | Exit 1 when Doxygen warned (optional).                                                                                                                                                                                                                                                                                                                                                    |
| `--profiles <dir>`         | `coverage`, `flags`                                       | `coverage`: the directory searched for `.profraw` files. `flags`: the directory the programs write them into (optional).                                                                                                                                                                                                                                                                  |
| `--ignore <regex>`         | `coverage`                                                | Leave out the source files whose path matches (optional).                                                                                                                                                                                                                                                                                                                                 |
| `--link`                   | `flags`                                                   | Print the flags of the link, in place of the compile's (optional).                                                                                                                                                                                                                                                                                                                        |
| `--rust`                   | `flags`                                                   | Print the flags of rustc, for `RUSTFLAGS`, in place of a C or C++ compiler's (optional).                                                                                                                                                                                                                                                                                                  |
| `--stats`                  | `ccache`, `sccache`                                       | Print the cache's statistics.                                                                                                                                                                                                                                                                                                                                                             |
| `--zero`                   | `ccache`, `sccache`                                       | Set the statistics to zero.                                                                                                                                                                                                                                                                                                                                                               |
| `--clear`                  | `ccache`                                                  | Empty the cache.                                                                                                                                                                                                                                                                                                                                                                          |
| `--cuda <dir>`             | `clang-tidy`                                              | The sources are CUDA, and `<dir>` is the toolkit (optional).                                                                                                                                                                                                                                                                                                                              |
| `--cuda-arch <n>`          | `clang-tidy`                                              | The GPU architecture `--cuda` compiles for, `89` or `sm_89` (default: Clang's).                                                                                                                                                                                                                                                                                                           |
| `--on-finding <policy>`    | `run`, `clang-tidy`                                       | `fail` or `report`, for every tool of this run, in place of the manifest's `on_finding` (optional).                                                                                                                                                                                                                                                                                       |
| `--mcdc`                   | `flags`                                                   | `coverage`: record modified condition/decision coverage as well (optional).                                                                                                                                                                                                                                                                                                               |
| `--clean`                  | `coverage`                                                | Remove the `.profraw` files under `--profiles`, and do no more (optional).                                                                                                                                                                                                                                                                                                                |
| `--floor <metric=percent>` | `coverage`                                                | The least that may be covered of `lines`, `functions`, `branches`, `regions` or `mcdc`; repeatable (optional).                                                                                                                                                                                                                                                                            |
| `--group <dir>`            | `coverage`                                                | A directory whose own figures are printed too; repeatable (optional).                                                                                                                                                                                                                                                                                                                     |
| `-- <words>`               | `run`, `upx`, `doxygen`, `coverage`, `clang-tidy`, `sbom` | The words after it are no options. `run`: arguments added to the one tool `--tool` selects. `upx`: arguments for UPX. `doxygen`: settings laid over the Doxyfile, each `KEY=value`. `coverage`: the instrumented executables and libraries. `clang-tidy`: its own command line, which is options, sources and, after another `--`, the compiler's arguments. `sbom`: arguments for Trivy. |

Paths on the command line are taken from the directory toolkeeper is
started in. Paths in the manifest, such as a `run` of `./check.sh` or a
`config` file, are taken from the project root, where every tool runs.

`--tier` and `--tool` together select the tools that are in both. An option
is refused with a command whose result it does not change: `run --check`
and `image --tool x` are errors. So is any option but `--tool`,
`--input`, `--per`, `--floor` and `--group` given twice: two tiers are two
runs. An option's value is the word after it. The command comes first, and
an option ahead of it is refused.

---

## Exit Codes

| Code | Meaning                                                                                                                                                                                                                                                                                                  |
| ---- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0    | No tool was unusable, and no tool whose `on_finding` is `fail` had findings.                                                                                                                                                                                                                             |
| 1    | A tool whose `on_finding` is `fail` had findings; `image --check` found a stale file; the tool a [build command](#build-commands) ran failed, or warned under `--warnings-as-errors`; or a coverage figure is under its `--floor`.                                                                       |
| 2    | A tool was unusable, or under `--no-skip` had no file to read, `doctor` found one, or the command stopped: a wrong command line or manifest, a lock file that does not match the manifest, unstaged changes that could not be set aside, a path that is not UTF-8, or output toolkeeper could not write. |

A run in which every selected tool was `skipped` for want of matching
files exits 0, as a commit that stages none of the tools' files must. A
gate that must have checked something is run with `--no-skip`: a selected
tool that no file matched, or whose files the compile database holds none
of, is then `SKIPPED` in the table, `skipped` in the
[report](#reports), and the run exits 2.

---

## Reference

### Manifest

The smallest useful manifest is the one of the [Quick Start](#quick-start):
a tier and a tool in it. This one shows the other tables and keys:

```toml
include = ["src/**", "README.md"]    # globs tools may be given; omitted: every file
exclude = ["**/.auto/**"]            # globs no tool is given
default_tiers = ["pr"]               # the tiers of a tool that names none; omitted: none

[image]
base = "ubuntu:24.04"                # the default
name = "myproject-toolkeeper"        # the image's repository name (default: toolkeeper-tools)
node = "22-bookworm-slim"            # node image for node tools (the default)
packages = ["make"]                  # distribution packages beside the tools; omitted: none
full_only = ["trivy"]                # tools the full image holds and this one does not; omitted: none
dir  = "docker"                      # where the generated files go; omitted: the root
# toolkeeper_rev = "..."             # the toolkeeper commit the image builds; omitted: this version's tag
# toolkeeper_git = "..."             # another repository to build it from, such as a mirror

[tiers]                              # the project's own tier names
pr      = "every pull request"
nightly = "scheduled, on the main branch"

[hooks]                              # git hook to the tier it runs
pre-commit = "pr"

[tool.clang-format]                  # a catalogue tool, in the default tier
version = "21"
config  = ".clang-format"

[tool.flake8]
version    = "7.1.1"
with       = ["flake8-bugbear"]
tiers      = ["nightly"]
on_finding = "report"

[tool.trivy]
version = "0.71.0"
tiers = ["nightly"]

[tool.trailing-whitespace]           # built in: nothing to install

[tool.unit-tests]                    # the project's own command
run   = "ctest --test-dir {build_dir} --output-on-failure"
tiers = ["nightly"]                  # not the hook's tier: a hook gives no build directory

[tool.upx]                           # called by the build: in no tier, never run
version = "5.1.0"
args    = ["--best"]
```

The keys of a `[tool.<name>]` table:

| Key          | Meaning                                                                                                                                                     | Default                                                                                                               |
| ------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `tiers`      | The tiers the tool runs in; each is in `[tiers]`.                                                                                                           | The manifest's `default_tiers`. Without those, no tiers: a plain `run` includes the tool, a named tier leaves it out. |
| `version`    | The wanted version, a prefix on a component boundary: `21` accepts `21.1.8`. A Rust tool's comes from [`rust-toolchain.toml`](#cargo-projects).             | Any version.                                                                                                          |
| `on_finding` | `fail` or `report`.                                                                                                                                         | `fail`                                                                                                                |
| `config`     | A config file, passed with the tool's config flag, and as `{config}`. Refused for a catalogue tool without such a flag, unless `args` names `{config}`.     | None.                                                                                                                 |
| `args`       | Arguments added ahead of the file list, and ahead of a build function's own.                                                                                | None.                                                                                                                 |
| `files`      | Globs of the files the tool is given, or, without `{files}`, is run for.                                                                                    | The catalogue's; none for a project tool.                                                                             |
| `dir`        | The directory under the root the tool runs in, for a tool that runs once, without a file list.                                                              | The project root.                                                                                                     |
| `copy`       | `true`: a tool that runs once does so in a temporary copy of its `files`, every project file by default, and not in the tree.                               | `false`                                                                                                               |
| `optional`   | `true`: a project command whose program is not installed is skipped, and the run says so: `skipped: not installed`, never a pass. Not for a catalogue tool. | `false`                                                                                                               |
| `exclude`    | Globs of files this tool is not given.                                                                                                                      | None.                                                                                                                 |
| `run`        | The command, executable first: a list, or one string split on whitespace.                                                                                   | The catalogue's; required for any other name.                                                                         |
| `fix`        | The arguments that replace `run`'s under `--fix`, without the executable.                                                                                   | The catalogue's; else `--fix` runs the tool's check.                                                                  |
| `bin`        | The executable, in place of the catalogue's or of `run`'s first word; a [path](#a-projects-own-packages) is from the root.                                  | The catalogue's, or `run`'s first word.                                                                               |
| `needs`      | `"compile-db"`: the tool is unusable unless `--build-dir` holds the database.                                                                               | The catalogue's.                                                                                                      |
| `with`       | Packages the image installs beside a pip or node tool, such as its plugins.                                                                                 | None.                                                                                                                 |

- A glob is matched against the whole path from the root, and its `*` and
  `?` match a `/` too: `*.py` is a file at any depth, `src/*.py` one at any
  depth under `src`, `Makefile` the root's alone and `**/Makefile` every
  one.
- A string `run` gets no shell quoting: give a list for an argument that
  holds a space, and `["sh", "-c", "..."]` for shell syntax.
- `{root}`, `{build_dir}` and `{config}` expand in `run`, `fix` and `args`.
  `{files}` is where the matched files go. A command without it, and every
  command of a tool without `files`, runs once, for the whole project;
  [Files and results](#files-and-results) says when. `args` go where
  `{args}` is, else ahead of `{files}`, and else at the end. `{packages}`
  is for a command of cargo's: see [Cargo projects](#cargo-projects). A
  command that names `{build_dir}` is unusable in a run without
  `--build-dir`.
- A tool that needs the compile database and takes `{files}` is given, of
  its files, those the database holds: for a file the build does not
  compile it would make up a command from a neighbour's. When the database
  holds none of them the tool is `skipped`. A database that cannot be
  read, or that holds no file of the project, as another tree's does,
  makes the tool `unusable`.
- `default_tiers` are the tiers of every tool that is run and has no
  `tiers` of its own; `tiers = []` keeps a tool out of them.
- A name in the [catalogue](#catalogue) needs only its tiers, and semgrep
  its `config` as well; any other name must give `run`. An unknown key, a
  tier not in `[tiers]`, a glob that does not parse, a `version` that is
  not numbers between dots and `with` on a tool that is neither pip nor
  node are errors. So is a `with` package that is empty, begins with `-`
  or holds a control character such as a line break.
- A catalogue name that gives its own `run` runs as written: its `files`,
  `fix` and `needs` are the manifest's alone, and `config` reaches it as
  `{config}` only. The catalogue still says how the image installs the
  tool, how its version is asked and what a [build](#build-tools) calls,
  which is the tool itself with the manifest's `config` and `args`
  whatever the tier runs. The version is asked of the tool's own
  executable, which must be installed, and not of a program the command
  begins with: `python3 -m black` is asked as `black`.
- Tool and tier names become target names in CMake and make: letters,
  digits, `.`, `_`, `+` and `-`, at most 255 of them. `all`, `fix` and
  `doctor` are reserved, and a tool and a tier may not share a name.

### Catalogue

The [catalogue](crates/toolkeeper/src/catalogue.toml) holds the tools
below. A row is what a project has once its manifest names the tool: what
it calls, the files the tool is given unless the manifest says otherwise,
and what the image installs. The last row is the project's own compiler,
which no manifest names: toolkeeper gives a build the flags for it.

| Tool                      | A project calls                                                                                                            | Files                                                                            | The image installs                                                                                                                                                                                                                          |
| ------------------------- | -------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `clang-format`            | check, fix                                                                                                                 | `*.c` `*.cc` `*.cpp` `*.cxx` `*.cu` `*.cuh` `*.h` `*.hh` `*.hpp` `*.hxx` `*.tpp` | apt `clang-format-{major}`, from LLVM's repository when versioned                                                                                                                                                                           |
| `clang-tidy`              | check, `toolkeeper_clang_tidy()`, `toolkeeper_clang_tidy_cuda()`, `toolkeeper clang-tidy`, `toolkeeper command clang-tidy` | `*.c` `*.cc` `*.cpp` `*.cxx`, with the compile database                          | apt `clang-tidy-{major}`, from LLVM's repository when versioned                                                                                                                                                                             |
| `cppcheck`                | check                                                                                                                      | `*.c` `*.cc` `*.cpp` `*.cxx` `*.tpp`, in one invocation                          | apt `cppcheck`                                                                                                                                                                                                                              |
| `include-what-you-use`    | check                                                                                                                      | `*.c` `*.cc` `*.cpp` `*.cxx`, with the compile database                          | apt `iwyu`                                                                                                                                                                                                                                  |
| `cmake-format`            | check, fix                                                                                                                 | `**/CMakeLists.txt` `*.cmake`                                                    | pip `cmakelang[YAML]=={version}`                                                                                                                                                                                                            |
| `cmake-lint`              | check                                                                                                                      | `**/CMakeLists.txt` `*.cmake`                                                    | pip `cmakelang[YAML]=={version}`                                                                                                                                                                                                            |
| `shfmt`                   | check, fix                                                                                                                 | `*.sh` `*.bash`, scripts of `sh` `bash` `dash` `ksh`                             | the executable `/bin/shfmt` of the image `mvdan/shfmt:v{version}`                                                                                                                                                                           |
| `shellcheck`              | check                                                                                                                      | `*.sh` `*.bash`, scripts of `sh` `bash` `dash` `ksh`                             | the executable `/bin/shellcheck` of the image `koalaman/shellcheck:v{version}`                                                                                                                                                              |
| `black`                   | check, fix                                                                                                                 | `*.py` `*.pyi`, scripts of `python` `python3`                                    | pip `black=={version}`                                                                                                                                                                                                                      |
| `isort`                   | check, fix                                                                                                                 | `*.py` `*.pyi`, scripts of `python` `python3`                                    | pip `isort=={version}`                                                                                                                                                                                                                      |
| `flake8`                  | check                                                                                                                      | `*.py`, scripts of `python` `python3`                                            | pip `flake8=={version}`                                                                                                                                                                                                                     |
| `mypy`                    | check                                                                                                                      | `*.py` `*.pyi`, in one invocation, scripts of `python` `python3`                 | pip `mypy=={version}`                                                                                                                                                                                                                       |
| `ruff`                    | check, fix                                                                                                                 | `*.py` `*.pyi`, scripts of `python` `python3`                                    | pip `ruff=={version}`                                                                                                                                                                                                                       |
| `ruff-format`             | check, fix                                                                                                                 | `*.py` `*.pyi`, scripts of `python` `python3`                                    | pip `ruff=={version}`                                                                                                                                                                                                                       |
| `prettier`                | check, fix                                                                                                                 | `*`                                                                              | npm `prettier@{version}`                                                                                                                                                                                                                    |
| `markdownlint`            | check, fix                                                                                                                 | `*.md` `*.markdown`                                                              | npm `markdownlint-cli@{version}`                                                                                                                                                                                                            |
| `eslint`                  | check, fix                                                                                                                 | `*.js` `*.cjs` `*.mjs` `*.jsx` `*.ts` `*.cts` `*.mts` `*.tsx`, in one invocation | npm `eslint@{version}`                                                                                                                                                                                                                      |
| `tsc`                     | check                                                                                                                      | the project, in one run                                                          | npm `typescript@{version}`                                                                                                                                                                                                                  |
| `taplo`                   | check, fix                                                                                                                 | `*.toml`                                                                         | the executable `/taplo` of the image `tamasfe/taplo:{version}`                                                                                                                                                                              |
| `hadolint`                | check                                                                                                                      | `**/Dockerfile` `**/Dockerfile.*` `*.Dockerfile` `*.dockerfile`                  | the executable `/bin/hadolint` of the image `hadolint/hadolint:v{version}`                                                                                                                                                                  |
| `actionlint`              | check                                                                                                                      | `.github/workflows/*.yml` `.github/workflows/*.yaml`                             | the executable `/usr/local/bin/actionlint` of the image `rhysd/actionlint:{version}`                                                                                                                                                        |
| `gitleaks`                | check                                                                                                                      | the project, in one run                                                          | the executable `/usr/bin/gitleaks` of the image `ghcr.io/gitleaks/gitleaks:v{version}`                                                                                                                                                      |
| `trivy`                   | check, `toolkeeper sbom`                                                                                                   | the project, in one run                                                          | the executable `/usr/local/bin/trivy` of the image `ghcr.io/aquasecurity/trivy:{version}`                                                                                                                                                   |
| `osv-scanner`             | check                                                                                                                      | the project, in one run                                                          | the executable `/osv-scanner` of the image `ghcr.io/google/osv-scanner:v{version}`                                                                                                                                                          |
| `semgrep`                 | check                                                                                                                      | the project, in one run                                                          | pip `semgrep=={version}`                                                                                                                                                                                                                    |
| `rustfmt`                 | check, fix                                                                                                                 | `*.rs`, in one invocation                                                        | Rust toolchain component `rustfmt`                                                                                                                                                                                                          |
| `cargo-fmt`               | check, fix                                                                                                                 | the project, in one run                                                          | Rust toolchain component `rustfmt`                                                                                                                                                                                                          |
| `cargo-llvm-cov`          | check                                                                                                                      | the project, in one run                                                          | the executable `cargo-llvm-cov` of the release archive `https://github.com/taiki-e/cargo-llvm-cov/releases/download/v{version}/cargo-llvm-cov-{machine}-unknown-linux-gnu.tar.gz`                                                           |
| `clippy`                  | check                                                                                                                      | the project, in one run                                                          | Rust toolchain component `clippy`                                                                                                                                                                                                           |
| `cargo-test`              | check                                                                                                                      | the project, in one run                                                          | Rust toolchain component `cargo`                                                                                                                                                                                                            |
| `cargo-doc`               | check                                                                                                                      | the project, in one run                                                          | Rust toolchain component `cargo`                                                                                                                                                                                                            |
| `cargo-audit`             | check                                                                                                                      | the project, in one run                                                          | the executable `cargo-audit-{machine}-unknown-linux-gnu-v{version}/cargo-audit` of the release archive `https://github.com/rustsec/rustsec/releases/download/cargo-audit/v{version}/cargo-audit-{machine}-unknown-linux-gnu-v{version}.tgz` |
| `check-json`              | check                                                                                                                      | `*.json`                                                                         | pip `pre-commit-hooks=={version}`                                                                                                                                                                                                           |
| `check-toml`              | check                                                                                                                      | `*.toml` `**/Cargo.lock` `**/poetry.lock` `**/uv.lock`                           | pip `pre-commit-hooks=={version}`                                                                                                                                                                                                           |
| `check-xml`               | check                                                                                                                      | `*.xml`                                                                          | pip `pre-commit-hooks=={version}`                                                                                                                                                                                                           |
| `check-yaml`              | check                                                                                                                      | `*.yaml` `*.yml` `**/.clang-format` `**/.clang-tidy`                             | pip `pre-commit-hooks=={version}`                                                                                                                                                                                                           |
| `check-docstring-first`   | check                                                                                                                      | `*.py`, scripts of `python` `python3`                                            | pip `pre-commit-hooks=={version}`                                                                                                                                                                                                           |
| `trailing-whitespace`     | check, fix                                                                                                                 | `*`                                                                              | built in                                                                                                                                                                                                                                    |
| `mixed-line-ending`       | check, fix                                                                                                                 | `*`                                                                              | built in                                                                                                                                                                                                                                    |
| `end-of-file-fixer`       | check, fix                                                                                                                 | `*`                                                                              | built in                                                                                                                                                                                                                                    |
| `check-added-large-files` | check                                                                                                                      | `*`                                                                              | built in                                                                                                                                                                                                                                    |
| `check-merge-conflict`    | check                                                                                                                      | `*`                                                                              | built in                                                                                                                                                                                                                                    |
| `check-symlinks`          | check                                                                                                                      | the project, in one run                                                          | built in                                                                                                                                                                                                                                    |
| `forbid-submodules`       | check                                                                                                                      | the project, in one run                                                          | built in                                                                                                                                                                                                                                    |
| `forbid-new-submodules`   | check                                                                                                                      | the project, in one run                                                          | built in                                                                                                                                                                                                                                    |
| `upx`                     | `toolkeeper_upx()`, `toolkeeper upx`, `toolkeeper command upx`                                                             |                                                                                  | the executable `upx-{version}-{arch}_linux/upx` of the release archive `https://github.com/upx/upx/releases/download/v{version}/upx-{version}-{arch}_linux.tar.xz`                                                                          |
| `doxygen`                 | `toolkeeper_doxygen()`, `toolkeeper doxygen`, `toolkeeper command doxygen`                                                 |                                                                                  | apt `graphviz doxygen={given}*`                                                                                                                                                                                                             |
| `ccache`                  | `toolkeeper_ccache()`, `toolkeeper ccache`, `toolkeeper command ccache`                                                    |                                                                                  | apt `ccache={given}*`                                                                                                                                                                                                                       |
| `sccache`                 | `toolkeeper sccache`, `toolkeeper command sccache`                                                                         |                                                                                  | apt `sccache={given}*`                                                                                                                                                                                                                      |
| `llvm-cov`                | `toolkeeper_coverage_report()`, `toolkeeper coverage`, `toolkeeper command llvm-cov`                                       |                                                                                  | apt `llvm-{major}`, from LLVM's repository when versioned                                                                                                                                                                                   |
| `compiler`                | `toolkeeper_sanitizers()`, `toolkeeper_coverage()`, `toolkeeper flags sanitizers`, `toolkeeper flags coverage`             |                                                                                  | nothing                                                                                                                                                                                                                                     |

- `check` and `fix` are what [`run`](#run) does with the tool, and so what
  the `check-` targets of the [CMake](#cmake) and [make](#make) fragments,
  a [git hook](#git-hooks) and the [action](#github-actions) do.
- `toolkeeper list --catalogue` prints the commands among these from the
  executable itself, each with its options.
- A name that ends in `()` is a function of the [CMake](#cmake) module, and
  one that begins with `toolkeeper` a [command](#build-commands), for a
  build of any kind.
- In a recipe `{major}` is the first number of the manifest's version,
  `{version}` the whole of it, widened for pip (`24` to `24.*`), and
  `{given}` the version as written. Without a version the recipe ends
  ahead of the placeholder, and an image is taken at its tag `latest`. A
  release archive is the one of its version, which the manifest then
  gives, `{arch}` is the image's architecture, `amd64` or `arm64`, and
  `{machine}` the same as `x86_64` or `aarch64`.
- Python tools share one virtual environment, cmake-format with
  cmake-lint, ruff with ruff-format and the five syntax checks with each
  other one package; the Rust tools' version is the toolchain's.
  llvm-cov's package brings llvm-profdata.

- `cmake-format` is told what the functions of the [CMake](#cmake) module
  take, so a call of one is laid out by its keywords with nothing written
  in the project's configuration. It is given two configuration files: the
  module's declarations, and after them the one the manifest's `config`
  names, or else the nearest cmake-format finds at or above each file. What
  the project's says of a function stands. A cmake-format started without
  toolkeeper, by an editor, does not have the declarations.
- `eslint` and `tsc` read the project's packages: its configuration imports
  plugins and its sources import types. A project runs its own copies, as
  [A project's own packages](#a-projects-own-packages) says. `eslint` is
  given every file in one run, so `--max-warnings` in its `args` counts
  over all of them, and passes over the files the project's configuration
  ignores. It finds the configuration above each file by itself. One named
  with `config` has its patterns read from the root, so leave `config` out
  for a configuration below it. `tsc` runs `tsc --noEmit`, and `args = ["-p", "<dir>"]` names
  the directory of the `tsconfig.json`.
- `actionlint` checks the shell steps of a workflow with shellcheck where
  one is on the path, as it is in an image whose manifest names
  `shellcheck` too.
- What the Rust tools run is under [Cargo projects](#cargo-projects).
- `taplo` is the formatter, `taplo format`. A file it cannot parse is a
  finding; a key given twice is not, and is `check-toml`'s. It reads a
  `.taplo.toml` in the project root by itself; another file is named with
  `args = ["--config", "<file>"]`. Its defaults take the spaces that
  align values away and break an array longer than the line.
- `gitleaks` scans the project root as `.`, so a finding names its file
  from the root and an allowlist path in its config is written the same
  way: `^config\.toml$`. It reads every file there, those git ignores
  too, such as build output and fetched dependencies. With `copy = true`
  it reads the [project's files](#files-and-results) alone, and in a hook
  the staged ones.
- `clang-tidy` fails on what its configuration treats as an error, which
  is `WarningsAsErrors` in the project's `.clang-tidy`, and on a file that
  does not compile. A warning beside those is advice: the tool passes, and
  `--verbose` shows it. `args = ["--warnings-as-errors=*"]` makes every
  warning a finding.
- `black`, `isort`, `flake8`, `mypy` and `ruff` read their settings from
  the project by themselves: flake8 from `.flake8`, the others from a
  `pyproject.toml` in the root. Settings kept there are also what an
  editor and the tool started by hand use, and the manifest then names
  the version alone. Neither sees a setting in `args`. black and isort
  take the settings of one run from the place of the files they are given,
  which a settings file below the root makes different from run to run:
  name such a file with `config`.
- Those five are installed for toolkeeper and need no place among the
  project's own Python dependencies. A second version there is ahead on
  the path in an active virtual environment, and the tool is then
  `unusable` for its version.
- black and flake8 run one process for each of toolkeeper's batches, in
  place of one for each core, so `--jobs` bounds them. A `jobs` setting of
  flake8's belongs in `args`; one in `.flake8` is not read.
- `prettier` is given every file, as a plugin may format any, and takes
  several milliseconds over each one it then skips. Where the project has
  many such files, name those it formats: `files = ["*.md", "*.json", "*.yml"]`.
- `mypy` sees the project's sources and the stub packages of `with`; an
  import of anything else is missing to it, which its setting
  `ignore_missing_imports` allows. To check against the project's own
  dependencies, install them and name their interpreter, as
  `python_executable = ".venv/bin/python"` in its settings. Stubs are then
  read from that environment, and those of `with` are not.
- A test runner such as pytest imports the project and its dependencies, so
  it is installed with them and is a command of the project's own:
  `run = ["uv", "run", "--frozen", "pytest"]`.
- `include-what-you-use` runs `iwyu_tool` on the files with the compile
  database, and with `--error`, so that a suggested change is a finding;
  `on_finding = "report"` makes it advice. Its `args` are `iwyu_tool`'s,
  such as `["-o", "clang"]`. Arguments for include-what-you-use itself
  follow a `--` after the files, which takes the manifest's own `run`
  with its `files` and `needs = "compile-db"`. It cannot load a
  precompiled header another compiler wrote: a file compiled with one is a
  finding, `fatal error: malformed or corrupted AST file`, so give it the
  database of a build without them.
- `cppcheck` reads every file in one process, since it compares them with
  each other at the end: a class defined twice is found in no other way.
  It reads a header through the sources that include it. Its `args` are
  where the language standard and the suppressions go, as
  `["--std=c++20", "--suppressions-list=cppcheck.supp"]`, and a macro it
  stops at (`unknownMacro`) is defined in a file of its own format that
  `--library=<file>` names. To take include paths and definitions from a
  build, give a `run` of its own that holds
  `--project={build_dir}/compile_commands.json`.
- The compile database is the file `compile_commands.json` in the
  directory `--build-dir` names, whatever wrote it: CMake, `bear`, Clang's
  `-MJ`, or a generator given that directory as its output.

The built-in checks are named as the pre-commit-hooks they match. The first
three read text files, leaving alone a file with a NUL in its first 8,000
bytes; `check-merge-conflict` reads the working files while git is stopped
at a conflict; the others look at what git records.

| Check                     | Finding                                                                                                                                  | Fix mode                          |
| ------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------- |
| `trailing-whitespace`     | Spaces, tabs, vertical tabs, form feeds or stray carriage returns at the end of a line.                                                  | Removes them.                     |
| `mixed-line-ending`       | A file with both `\n` and `\r\n` endings.                                                                                                | The more frequent; `\n` on a tie. |
| `end-of-file-fixer`       | A file that does not end with one line ending, unless it is empty.                                                                       | Leaves one.                       |
| `check-added-large-files` | A file the index adds that is over 500 KB in the working tree and as git stores it.                                                      | None.                             |
| `check-merge-conflict`    | A conflict marker at the start of a line, while a merge, a squashed merge, a rebase, a cherry-pick or a revert is stopped at a conflict. | None.                             |
| `check-symlinks`          | An indexed link that leads nowhere.                                                                                                      | None.                             |
| `forbid-submodules`       | A submodule in the index.                                                                                                                | None.                             |
| `forbid-new-submodules`   | A submodule the index adds.                                                                                                              | None.                             |

Three take options of those hooks in the manifest's `args`. A check is
unusable with any other.

| Check                     | Option              | Result                                                           |
| ------------------------- | ------------------- | ---------------------------------------------------------------- |
| `check-added-large-files` | `--maxkb=<n>`       | The limit, in place of 500 KB.                                   |
| `check-added-large-files` | `--enforce-all`     | Each file the index holds is judged, not only those it adds.     |
| `check-merge-conflict`    | `--assume-in-merge` | The files are read whether or not git is stopped at a conflict.  |
| `mixed-line-ending`       | `--fix=lf`          | The one ending is `\n`: a file with any `\r\n` is a finding too. |

Without `--enforce-all` or `--assume-in-merge` these two check a commit
and a merge, and pass a clean checkout, such as a CI job's, unread.

`check-symlinks` skips a link the working tree does not hold and passes a
link the system follows in one lookup. A link whose target is not there, or
whose own chain of links has no end (links that lead to each other, or more
in a row than the 40 Linux follows), is a finding. Any other refusal makes
the check unusable, with the path and the system's reason: a directory
without search permission, a path through a directory link that leads to
itself, or a target that is there but takes more than 40 links to reach
once the links in its directories are counted.

trivy, osv-scanner and semgrep each scan the whole project once, and use
the network when they run. A project that leaves them out of the image its
other jobs pull names them in [`full_only`](#the-full-image), and one whose
scans advise by day and gate at night writes `on_finding = "report"` and
runs the gate with `--on-finding fail`. A scanner that cannot reach the
network exits with a status other than 0, so the result is `findings` and
its own output says why.

- `trivy` reads lock files and secrets in every file under the root, those
  git ignores too. It fetches its vulnerability database, 1.9 GB, when it
  holds none or a newer one is due; the image holds none, so each run in a
  new container fetches it. `args = ["--scanners", "secret"]` leaves the
  database out and needs no network. The default arguments need a trivy
  that knows `--skip-version-check`: 0.65.0 does, 0.58.1 does not.
  `args = ["--scanners", "vuln,secret,misconfig", "--skip-dirs", "build"]`
  adds the configuration checks and leaves a directory out. Trivy reads
  `.trivyignore` and `trivy.yaml` in the project root by itself. With
  `copy = true` it reads the project's files alone.
- `osv-scanner` reads the lock files git does not ignore and asks
  `api.osv.dev` about their packages at every run. A project with no lock
  file is a status other than 0 too.
- `semgrep` reads the files git does not ignore with the rules `config`
  names: a rule file or directory in the project, which needs no network,
  or a set in semgrep's registry, fetched at every run. It has no default
  rules, so `[tool.semgrep]` without `config` fails at once. The set
  `config = "auto"`, which semgrep chooses for the project, is given only
  with its usage reports on: `args = ["--metrics=on"]` beside it allows
  them.
- trivy and semgrep are started with their usage reports and the look for
  a newer version turned off.

### A project's own packages

A project whose package manager installs its tools has their versions in a
lock file already. Its manifest names each by its path, and gives no
`version`, which would be a second one to keep:

```toml
[tool.prettier]
bin   = "node_modules/.bin/prettier"
tiers = ["commit", "pr"]

[tool.eslint]
bin   = "node_modules/.bin/eslint"
args  = ["--max-warnings=0"]
tiers = ["pr"]

[tool.tsc]
bin   = "node_modules/.bin/tsc"
tiers = ["pr"]

[tool.unit-tests]
run   = ["node_modules/.bin/vitest", "run"]
tiers = ["pr"]
```

- For a package in a directory such as `web/`, each path begins with it:
  `bin = "web/node_modules/.bin/eslint"`, and for `tsc` also
  `args = ["-p", "web"]`. prettier, and eslint from version 10, find the
  configuration beside the files they are given. A command of the
  project's own takes `dir = "web"`, and its path is still from the root:
  `run = ["web/node_modules/.bin/vitest", "run"]`. An npm script there
  names the manifest: `toolkeeper run --manifest ../toolkeeper.toml --tier pr`.
- The catalogue still gives each its files and its commands, and the calls
  are those of any tool: `toolkeeper run --tier pr`, or an npm script that
  holds it.
- A `bin` that is a path under the project root, without `..`, is a file of
  the project's own, whatever put it there: `.venv/bin/black` is one too.
  The [image](#image) installs nothing for such a tool, and `with` is
  refused beside it. For a node tool the image holds the `node` that
  `[image] node` names, to run it, and not npm, which a command that
  begins with `npm` needs.
- toolkeeper does not install the packages. Before the project's own
  `npm ci` the tools are `unusable`, and the run exits 2.

### Cargo projects

A project written in Rust, or one that keeps Rust tools in a directory of
its own, has one manifest entry for each thing it does with cargo:

```toml
[tool.cargo-fmt]
files = ["*.rs"]                     # at a commit: only when one is staged
tiers = ["commit", "pr"]

[tool.clippy]
args  = ["--all-features", "--locked"]
tiers = ["pr"]

[tool.cargo-test]
args  = ["--all-features", "--locked"]
tiers = ["pr"]

[tool.cargo-doc]
args  = ["--all-features", "--locked"]
tiers = ["pr"]

[tool.cargo-audit]
version = "0.23.0"
tiers   = ["nightly"]

[tool.build-msrv]                    # the oldest Rust the project supports
run   = ["cargo", "+1.85.1", "build", "--workspace", "--all-features"]
tiers = ["msrv"]
```

| Tool          | Runs                                                               |
| ------------- | ------------------------------------------------------------------ |
| `cargo-fmt`   | `cargo fmt --all --check`, and to fix `cargo fmt --all`            |
| `clippy`      | `cargo clippy --workspace --all-targets <args> -- -D warnings`     |
| `cargo-test`  | `cargo test --workspace <args>`                                    |
| `cargo-doc`   | `cargo doc --workspace --no-deps <args>`, a warning being an error |
| `cargo-audit` | `cargo-audit audit <args>` on the `Cargo.lock` of its directory    |

- The project's `rust-toolchain.toml` is the one statement of the Rust
  version. `cargo-fmt`, `rustfmt`, `clippy`, `cargo-test` and `cargo-doc`
  take its `channel` as their version where it is a number, so `doctor`
  and a run hold the installed toolchain to it, and the [image](#image)
  installs it. It is looked for from the tool's directory up to the root. A
  `version` in the manifest beside it is refused where the two disagree. A
  channel such as `stable` is no version: the manifest may give one.
  The image installs the file's `components` too.
- A build with another Rust, as `build-msrv` above, names it with
  `cargo +<version>`: a default set with rustup yields to
  `rust-toolchain.toml`, and the build is then one with the pinned version.
  It needs rustup, so it runs on the host or a CI runner and not in the
  generated image.
- A workspace below the root is named with `dir = "tools"`: the tool runs
  there, where cargo and rustup find the files that configure them.
- Packages named with `-p` or `--package`, in `args` or after `--`, take
  the place of `--workspace`, beside which cargo ignores them:
  `toolkeeper run --tool clippy -- -p one -p two`. `{packages}` does the
  same in a `run` of the project's own, such as
  `run = ["cargo", "nextest", "run", "{packages}"]`.
- Arguments for the test programs follow a second `--`:
  `toolkeeper run --tool cargo-test -- -- --ignored`.
- `cargo-doc` sets its flags as cargo's `build.rustdocflags`, beside those
  of the project's `.cargo/config.toml`. Where the environment sets
  `RUSTDOCFLAGS`, which cargo reads in place of both, the flags are added
  to it.
- `cargo-audit` fetches the advisory database at every run. An advisory
  that is a warning, as for a crate without a maintainer, is printed and
  passes; `args = ["--deny", "warnings"]` makes it a finding.
- clippy, the tests and the documentation compile the project: an image
  that runs them needs a [linker](#image).

An image of the project's own that installs Rust with rustup takes the
version from the same file:

```dockerfile
COPY rust-toolchain.toml /opt/rust/
RUN env -C /opt/rust rustup toolchain install \
 && rustup default "$(env -C /opt/rust rustup show active-toolchain | cut -d ' ' -f 1)"
```

### Build tools

upx, doxygen, ccache, sccache and llvm-cov are in the catalogue as tools a
build calls and no tier runs, and clang-tidy is a check that a build calls
too. A manifest names one with its version, and the first five without
`tiers`, which are an error for them:

- `toolkeeper image` installs it in the [share](#the-share), which an image
  that builds the project copies. One that is a distribution package is in
  no other place: the tools image, which only checks, installs none. One
  taken from a release archive is in the share's `bin`, which the tools
  image copies with toolkeeper. `doctor` reports its path and version, and
  `list` shows one without a check as `provided`.
- A run skips a tool without a check, and does not look for it. It is in no
  tier, so that shows only in a run that names none. The CMake and make
  fragments define no target for it.
- A build calls it through its function of the [CMake](#cmake) module, or
  through the [command](#build-commands) that function runs. The function
  looks for nothing itself: the CMake fragment says where the manifest's
  tool is, at the version the manifest wants, and what the manifest's
  `config` and `args` add to its command.
- Each of those `args` is one word of a command CMake holds as a list, so
  `toolkeeper cmake` refuses one that would not stay one: an argument with
  a semicolon or a line break, with more of one square bracket than of the
  other, or with a backslash at its end. A pattern such as `[^/]*` is
  carried. The same holds for the path of a `config`.
- The fragment also gives the tool's path in the cache variable
  `TOOLKEEPER_<NAME>_EXECUTABLE`, `<NAME>` being the tool's name in upper
  case with `-` written `_`: `TOOLKEEPER_UPX_EXECUTABLE`. That is for a
  command of the project's own; the functions do not read it. The fragment
  owns the variable for each build tool the manifest names: set to the
  tool's path where it is installed at the wanted version, and unset where
  it is not. For a tool the manifest does not name it leaves the variable
  alone.
- The variable is a cache entry, and an ordinary `set()` of the same name
  hides a cache entry from its scope and from each scope below. For a tool
  the manifest names, the fragment stops the configure step at such a
  variable, unless it holds the path the fragment found: remove the `set()`.
- `bin` names the executable, in place of the first of that name on the
  path. llvm-profdata is the file beside llvm-cov under the same suffix:
  `llvm-profdata-21` beside `llvm-cov-21`.
- The make fragment carries no path. A recipe calls a
  [build command](#build-commands), or the tool by its name, which the
  image has on its path.

### Files and results

- The project's files are its tracked files plus untracked ones git does
  not ignore, so build output is skipped without a prune list; with
  `--staged`, the files the index adds, copies, modifies or renames, and
  those whose type it changes, as a link that became a file.
  `include` and `exclude` narrow them for every tool, and a tool's `files`
  and `exclude` choose among them by name. `--path src --path tools` keeps
  the files under those directories, which are taken from the current
  directory; one that is not there, or not in the project, is an error.
- A script is known by its first line where its name says nothing. The
  catalogue's shell and Python tools are also given each executable file
  whose first line names their interpreter, as `#!/bin/sh` and
  `#!/usr/bin/env python3` do. A manifest that gives such a tool `files`
  gives all of them, and the tool takes no script beside.
- A command without `{files}` is given no file and runs once, in the
  project root or the tool's `dir`. Where its tool has `files` it runs
  when at least one of them is in the run, which under `--staged` and at a
  commit is a staged one, and is `skipped` when none is; its row counts
  them and `toolkeeper files` lists them. A tool's `run` and `fix` are
  each read alone, so one may take the files and the other not. A
  catalogue tool that reads the whole project takes `files` for this, as
  `cargo-fmt` does under [Cargo projects](#cargo-projects).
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
  or the `rustc` beside it is, and it is the file run, unless a catalogue
  tool's own `run` begins with another program. Whether it may be executed
  is asked of the system.

Each tool of a run ends with one result, a line of the table the run
closes with. The table is written to standard error, and what the tools
given files printed to standard output: where the two reach a log by
separate ways, as from a container without a terminal, `2>&1` on the
command keeps them in order.

| Result     | When                                                                                                                                                                                                                                                                                                                                                             |
| ---------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `pass`     | The tool exited 0.                                                                                                                                                                                                                                                                                                                                               |
| `findings` | It exited with another status, and its `on_finding` is `fail`. The run exits 1.                                                                                                                                                                                                                                                                                  |
| `reported` | The same, and its `on_finding` is `report`.                                                                                                                                                                                                                                                                                                                      |
| `skipped`  | No file matched, so the tool was not looked for and need not be installed; or it is a [build tool](#build-tools) without a check; or the compile database holds none of its files.                                                                                                                                                                               |
| `unusable` | It is not installed or not executable, could not be started, was ended by a signal, reports no version or another one, lacks its compile database or has one that cannot be read or holds no file of the project, names `{build_dir}` in a run without `--build-dir`, or is a built-in check that did not complete or was given `--` arguments. The run exits 2. |

### Reports

`--report <file>` writes JSON: `schema`, `toolkeeper` (its version),
`manifest`, `root`, `tier`, `staged`, `fix`, `exit_code`, `output_error`,
`stopped`, `seconds`, and under `tools`, per tool, `name`, `result`, `reason`,
`files`, `seconds`, `output` and `output_truncated`. A tool's output is cut
at 256 KiB. `output_error` is null, or the first reason toolkeeper could
not write to the terminal or to the summary file: the exit code is then 2
and each tool's `result` is still its own. A reader that stops early, such
as `head`, is no such failure.

`--summary <file>` appends a Markdown table and each failing tool's first
40 lines of output, which is what a CI job summary file takes. Both files
are written when tools have findings or are unusable too, and with either
option a whole-project tool's output is captured as well as shown.

A run that stops, as at a tool that rewrote a staged file or a failure
of git, writes both as well, so that neither is left saying what an
earlier run found: the exit code is 2, `stopped` is the reason, which
heads the summary too after `stopped:`, and `tools` holds the results the
run reached, none where it stopped before its tools started. `stopped` is
null for a run that reached its end, and `output_error` keeps its one
meaning beside it: a run may have both. A command
that is refused, as for an unknown option or an empty selection, writes
neither.

The summary is written first: when the report then cannot be written the
exit code is 2, and the summary already holds the tools' results under a
heading that does not mention that failure. A report and a summary that
would be one file, through links and `..` too, are refused before anything
runs. A hard link, or a link to a file that does not exist yet, is not seen
as the other file, so name two files.

### Git hooks

`[hooks]` gives `pre-commit` or `pre-push` the tier it runs. `install-hooks`
writes a script per entry into git's hooks directory (asked of git, so a
worktree and `core.hooksPath` are honoured); the script calls `toolkeeper
run --hook <name>`, naming the executable by the path it was installed
from, and fails with a message when that is gone.

- The commit hook gives the tools the staged files only, and checks without
  fixing: run `toolkeeper run --fix` and stage the result.
- The tools read the working copy, so a check of the staged files first
  sets the unstaged changes to tracked files aside: it saves them as a
  patch in the git directory, says where, and takes them out of the
  working copy. Every tool then reads what the commit records, a partly
  staged file as it is staged, and the changes are put back when the run
  ends, also when it is interrupted or killed. Untracked files stay.
- A patch found in the git directory stops the run, which names it: a
  run is going on, or one was stopped before it could put the changes
  back, as by a power cut. `git apply` the patch and remove it.
- The run stops after the tools when one of them has rewritten a staged
  file, as a formatter given as the check does: stage the files it
  names, then commit again. Where the unstaged changes no longer apply
  over what the tool wrote, that is undone and the changes are put back.
- `run --staged --fix` sets nothing aside: it writes the working copy for
  the caller to stage.
- A hook script is toolkeeper's when its second line begins with the mark
  toolkeeper writes there. `install-hooks` also replaces the script
  pre-commit generates, which a project that moves from that manager has
  in every checkout, unless a `.legacy` hook beside it shows that it runs
  a hook of someone's own first. Any other file, or a symlink, is never
  overwritten or removed, and an install that cannot write every hook
  writes none. `remove-hooks` removes both hooks' scripts whatever
  `[hooks]` holds now.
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
  is refused unless that root is the top of the repository. In a linked
  worktree, whose git directory is in the repository it belongs to, the
  script gives the image that directory as well.
- A container ends with its first process, so a run that is interrupted
  there may not get to put the unstaged changes back. The script waits
  for the container to end and puts back what such a run left.

### CMake

```cmake
find_package(Toolkeeper REQUIRED)
toolkeeper_init()
```

`find_package(Toolkeeper)` reads the package that
`toolkeeper cmake --package <dir>` writes: the module's files, and a
configuration that names the executable which wrote it as the one the targets call. The
[image](#image) holds it in `/opt/toolkeeper/lib/cmake/Toolkeeper`, and an
[installed](#install) toolkeeper writes it beside itself; CMake finds
either through the `bin` directory on the path. The package answers for
its own version and each earlier one. A toolchain file that looks for
packages under its sysroot alone (`CMAKE_FIND_ROOT_PATH_MODE_PACKAGE` set
to `ONLY`) does not see the build machine's, and the call is then
`find_package(Toolkeeper REQUIRED NO_CMAKE_FIND_ROOT_PATH)`.

Where toolkeeper is not installed, CMake fetches its repository and builds
it:

```cmake
include(FetchContent)
FetchContent_Declare(toolkeeper
  GIT_REPOSITORY https://github.com/apexedgesystems/toolkeeper
  GIT_TAG <commit>)
FetchContent_MakeAvailable(toolkeeper)
toolkeeper_init()
```

`GIT_TAG` names the revision this README is of: the functions below are
not in `v0.2.0`, the last release, so until the next one it is a commit.
The executable is then built by cargo into the project's build directory
at configure time, from the checkout the module was read from, so the two
are of one revision; `TOOLKEEPER_EXECUTABLE` names an executable to call
instead, which must then be of that revision.
`-DFETCHCONTENT_SOURCE_DIR_TOOLKEEPER=<dir>` uses a local checkout.

A library that other projects fetch and build looks for toolkeeper in its own
build alone, and makes the calls where it was found:

```cmake
if(PROJECT_IS_TOP_LEVEL)
  find_package(Toolkeeper)
endif()
if(Toolkeeper_FOUND)
  toolkeeper_init()
endif()
```

A whole project, [examples/cmake_demo](examples/cmake_demo), with each tool
its build has a use for:

```toml
# toolkeeper.toml
[tool.ccache]

[tool.clang-tidy]
config = ".clang-tidy"

[tool.doxygen]
config = "docs/Doxyfile"

[tool.llvm-cov]

[tool.upx]
```

```cmake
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
```

```bash
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release && cmake --build build   # cached, checked, packed
cmake --build build --target docs                                      # build/docs/html
cmake -S . -B asan -DTOOLKEEPER_SANITIZER=address,undefined            # then build and test there
cmake -S . -B cov -DCMAKE_CXX_COMPILER=clang++ -DCOVERAGE=ON
cmake --build cov && ctest --test-dir cov && cmake --build cov --target coverage   # cov/coverage/html
```

Either way the project has the functions below, and keeps no wrapper of
its own around a tool. The module is `Toolkeeper.cmake` and, beside it, one
file for each tool a build calls (`ToolkeeperUpx.cmake`,
`ToolkeeperCcache.cmake`, `ToolkeeperClangTidy.cmake`,
`ToolkeeperSanitizers.cmake`, `ToolkeeperCoverage.cmake`,
`ToolkeeperDoxygen.cmake`): the first includes the others, so a project
loads it alone, and the comment above a function in its file is that
function's reference.

| Function                                                                                                                                                                              | Result                                                                                       |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- |
| `toolkeeper_init([MANIFEST <file>] [PREFIX <text>] [NO_TARGETS])`                                                                                                                     | The check targets, and where the manifest's tools are.                                       |
| `toolkeeper_ccache([REQUIRED])`                                                                                                                                                       | The compiler is started through ccache.                                                      |
| `toolkeeper_clang_tidy([LANGUAGES <language>...] [REQUIRED])`                                                                                                                         | clang-tidy runs beside each compile.                                                         |
| `toolkeeper_clang_tidy_cuda(<target> FILES <file>... [ARGS <argument>...] [REPORT] [REQUIRED])`                                                                                       | clang-tidy runs on a target's CUDA sources.                                                  |
| `toolkeeper_sanitizers([<name>...])`                                                                                                                                                  | The targets are built with the compiler's sanitizers.                                        |
| `toolkeeper_coverage([<target>...] [MCDC] [PROFILES <dir>] [REQUIRED])`                                                                                                               | The targets are built with Clang's coverage instrumentation.                                 |
| `toolkeeper_coverage_report(<name> OBJECTS <target or file>... [PROFILES <dir>] [OUTPUT <dir>] [IGNORE <regex>] [GROUPS <target or dir>...] [FLOORS <metric=percent>...] [REQUIRED])` | A target that writes the coverage report.                                                    |
| `toolkeeper_doxygen(<name> [INPUT <path>...] [PER <name>...] [OUTPUT <dir>] [SET <KEY=value>...] [WARNINGS_AS_ERRORS] [REQUIRED])`                                                    | A target that generates documentation.                                                       |
| `toolkeeper_upx(<target> [OUTPUT <file>] [ARGS <argument>...] [CONFIGURATIONS <configuration>...] [ALLOW_UNPACKED] [REQUIRED])`                                                       | The target's file is packed with UPX at each link, or into `OUTPUT`, a copy the build keeps. |

What holds for each of them:

- The tool is the manifest's. A function calls the tool where
  `toolkeeper_init()` found it, at the version the manifest wants, with
  the manifest's `config` and `args` ahead of the call's own arguments. It
  looks for no other, and no variable or option names one in its place.
- A tool that is not usable is no error. Where the manifest does not name
  the tool, or it is not installed, or is at another version, the function
  does nothing and the configure step says so, once for the tool:
  `toolkeeper: no target is packed: upx is not usable here: installed
4.2.2, wanted 5`. The build goes on without it. With `REQUIRED` the
  configure step stops there instead.
- A word no keyword takes, and a keyword with no value or an empty one, is
  refused when configuring, with the function's usage.
- `toolkeeper_ccache()`, `toolkeeper_clang_tidy()`,
  `toolkeeper_sanitizers()` and `toolkeeper_coverage()` without a target
  act on the targets made after the call, in its directory and below, so
  they come ahead of the targets. The others name theirs.
- The first two of those set CMake's own variables, which a function
  keeps to itself: called inside a function of the project's they reach
  the targets that function makes and no other. A `CMakeLists.txt`, or a
  file it includes, makes the call for a directory.

#### Targets

`toolkeeper_init([MANIFEST <file>] [PREFIX <text>] [NO_TARGETS])` defines
`check-<tool>`, `check-<tier>`, `check-all`, `check-fix` and
`check-doctor`, each calling `toolkeeper` with the build directory, and
re-runs the configure step when the manifest changes. `MANIFEST` defaults
to `toolkeeper.toml` beside the top-level `CMakeLists.txt`.

With `NO_TARGETS` it defines none of them and the functions below work as
they do with them: for a project whose own entry, a Makefile say, calls
`toolkeeper run` for its checks, where a target would be a second name for
each. `toolkeeper cmake --no-targets` writes that fragment.

Called in a project that is built inside another, as a fetched dependency
is, `toolkeeper_init()` does nothing and says so: a build has the targets
and the tools of the project it was started for, and the other functions
call those wherever they are called from. The [clang-tidy](#clang-tidy)
ones alone do nothing there.

`toolkeeper_init()` includes the fragment `toolkeeper cmake` prints, which
a project that wants the targets alone may write to a file and include
itself. `toolkeeper cmake` refuses a manifest, root or executable path that
holds `"`, `\`, `$`, `;`, `[`, `]` or a line break, which the fragment
cannot carry. A path with spaces is carried.

#### Compiler cache

```cmake
toolkeeper_ccache()                  # then the targets
```

- The compilers of C, CXX, OBJC, OBJCXX and CUDA are started through the
  manifest's ccache: the function sets `CMAKE_<LANG>_COMPILER_LAUNCHER` in
  the calling directory, and `unset()` after the call leaves a language out.
- Those are ordinary variables and not cache entries, so a configure step
  that does not make the call leaves no launcher behind: an option of the
  project's own around the call switches the cache off in a build
  directory that had it on.
- A launcher the build names already, as
  `-DCMAKE_CXX_COMPILER_LAUNCHER=sccache` does, is kept, and the configure
  step says so.
- The compiler is started with the words `toolkeeper command ccache`
  prints. [Build commands](#build-commands) says where the cache's settings
  are read and what prints its statistics.

#### clang-tidy

```cmake
toolkeeper_clang_tidy(LANGUAGES CXX)     # then the targets
```

- The manifest's clang-tidy runs beside each compile of C, CXX, OBJC and
  OBJCXX, or of the `LANGUAGES` named, with the manifest's `config` as
  `--config-file` and its `args`: the function sets
  `CMAKE_<LANG>_CLANG_TIDY` in the calling directory, and keeps a value
  the build names already.
- What clang-tidy prints is in the build's output. It fails the compile
  when it exits with a failure, as it does on a warning its configuration
  treats as an error.
- The check `check-clang-tidy` is apart from this: it runs the same tool
  over the project's files with the compile database, which a build
  writes with `CMAKE_EXPORT_COMPILE_COMMANDS` set.
- In a project that is built inside another, as a fetched dependency is,
  this function and the next do nothing, and the configure step says so:
  a dependency's sources are checked by its own build, and the project
  that fetches it has nothing to switch off. One that is added after the
  call, below its directory, inherits CMake's variables all the same.

CMake runs no clang-tidy beside a CUDA compile, and the compile database
holds the CUDA compiler's command, which Clang cannot read.
`toolkeeper_clang_tidy_cuda(<target> FILES <file>...)` checks each of
`FILES` when the target is linked, through
[`toolkeeper clang-tidy --cuda`](#clang-tidy-on-named-sources):

- The command is given the target's CUDA standard or else its C++ one, its
  include directories and definitions, the first numbered entry of its
  `CUDA_ARCHITECTURES`, the toolkit CMake's CUDA language found, and the
  sysroot when there is one.
- `ARGS` follow the manifest's `config` and `args`, as in
  `ARGS "--header-filter=^${CMAKE_SOURCE_DIR}/src/"`.
- With `REPORT` what clang-tidy finds is printed and the build goes on;
  without it a failure fails the link step.
- The project's CUDA language must be enabled first: the call is refused
  where no toolkit was found.

#### Coverage

```cmake
toolkeeper_coverage(mylib mylib_test MCDC)
toolkeeper_coverage_report(coverage OBJECTS mylib_test)
```

- `toolkeeper_coverage()` compiles the C and C++ sources of each target,
  and links it, with Clang's source-based instrumentation (the words
  `toolkeeper flags coverage` prints, with `MCDC` those that record modified
  condition/decision coverage too). Without a target it does so for every
  target made after the call, in its directory and below. An interface
  library hands the instrumentation to what links it, in this build only.
- The instrumentation is Clang's. With another compiler nothing is
  instrumented and the configure step says so; with `REQUIRED` it stops.
- The counters are updated atomically (`-fprofile-update=atomic`), so code
  that runs on several threads is counted exactly. Plain updates lose
  counts there, and a branch that never ran can then show as covered.
- A program built so writes its profile when it ends into `PROFILES`, the
  directory `profiles` of the build unless named, whatever directory it
  runs in: one `.profraw` file for each program, which its runs add to,
  those at once as well, so tests run in parallel need nothing more.
  `LLVM_PROFILE_FILE` in a run's environment names another file.
- A program's file holds every run since it was made, so a session is:
  `toolkeeper coverage --clean --profiles <dir>`, the tests, the report.
- `toolkeeper_coverage_report(<name> OBJECTS ...)` defines the target
  `<name>`. Built, it merges every `.profraw` file under `PROFILES`, the
  build's `profiles` directory unless named, and lays the result over
  `OBJECTS`, the
  instrumented executables and shared libraries; a static library's code
  is in what links it. An interface or object library among them has no
  file to read and is left out: its code is in the targets that use it.
  `OUTPUT`, `<name>` under the current binary directory unless named,
  then holds the annotated sources in `html`, with a page for each
  directory that gives the figures of what is in it, so a library kept in
  a directory has its own (llvm-cov 18 and newer), the figures as
  `lcov.info` and a summary as `summary.json`, beside the merged profile,
  `merged.profdata`, and the list of the profiles it was merged from,
  `profiles.txt`.
- `IGNORE <regex>` leaves out the source files whose path matches. MC/DC
  is in the pages where the programs recorded it. The manifest's `args` for
  llvm-cov go to each of its calls.
- llvm-cov is given the coverage maps of all `OBJECTS` as one object,
  `maps.o`. Given them apart it keeps the first map it meets of an inline
  function, the empty one of a program that includes it without a call as
  well, and reports code that ran as never run. An object whose maps are
  not in the sections of a 64-bit ELF file, a static library for one, is
  given to it as it is.
- What llvm-cov warns of is shown once, though each of its three calls
  repeats it.
- The target builds nothing and runs nothing: it reports on the programs
  as they are, which are the ones that wrote the profiles. An object that
  is not there is left out, by name; with no object there, or no profile,
  it fails. The order is therefore: build, run the tests, build `<name>`.
- A profile older than each of `OBJECTS` was written before any of them
  was linked, by an earlier build: it is left out and the report says so,
  and with no other profile the report fails, the programs not having
  run. A profile copied from elsewhere keeps its place by being copied
  after the programs.
- llvm-cov reads the profiles of the Clang of its own release, so the
  manifest's version of it is the compiler's.

#### Documentation

One set of pages over the whole project, or one for each library:

```cmake
toolkeeper_doxygen(docs INPUT include src)
toolkeeper_doxygen(docs INPUT src PER README.md inc WARNINGS_AS_ERRORS)
```

```bash
toolkeeper doxygen --output build/docs --input include --input src
toolkeeper doxygen --output build/docs --input src --per README.md --per inc --warnings-as-errors
```

The target runs the command, and a build without CMake runs it itself, so
what follows holds for both.

- The documentation is written into `OUTPUT`, `<name>` under the current
  binary directory unless named. The build's `clean` removes it.
- The configuration is the manifest's `config`, the project's one
  Doxyfile. Over it are laid the `INPUT` files and directories, the output
  directory and each `SET`, a setting in Doxygen's own form:
  `SET GENERATE_LATEX=NO "PROJECT_BRIEF=\"A small library\""`, with
  `KEY+=value` to add to a list. Nothing is written beside the project's
  files: Doxygen reads the whole from standard input.
- Doxygen runs in the project root, where the relative paths in the
  Doxyfile and in a `SET` lead, as for a `doxygen docs/Doxyfile` typed
  there. The pages show each file's path from that root.
- With `PER` each directory at or under an `INPUT` that holds an entry of
  one of the names, a `README.md` or an `inc` directory, is a set of pages
  of its own. A file belongs to the nearest such directory above it; one
  with none above it is not documented. A set is named after its directory
  and written to `<output>/<directory>/html`, its `README.md` is its main
  page, and each set links into the others through their tag files; a
  namespace or a class that several sets hold has a page in each, and no
  other set links into it, nor into a namespace within one that they document.
  `<output>/index.html` lists the sets. A library needs no call of its
  own, nor compiled sources: a header-only one is a directory as any other.
- What a library holds and its documentation leaves out, such as its tests,
  the Doxyfile names: `EXCLUDE_PATTERNS = */test/*`. With `PER` a directory
  the Doxyfile leaves out whole is no set.
- Documentation is generated again when something it is made from has
  changed: a file under its `INPUT`, the Doxyfile, a file that the Doxyfile
  or a `SET` names, such as a style sheet, a setting, or Doxygen itself.
  With `PER` that is decided for each set, and a set whose own files are the
  same is generated again only when another's tag file is not. A file that
  an `@INCLUDE`d file names, or one in a directory the Doxyfile names, is
  not seen. Without an `INPUT` each run generates.
- It is also generated again when what it wrote is gone: the first page of
  the HTML, `html/index.html`, `latex/refman.tex` or `xml/index.xml`, each
  where the Doxyfile has that output written and by the directory it names
  for it, or a set's tag file.
- Every run ends with the number of warnings Doxygen gave, and prints
  them, for pages that were up to date as well.
  `WARNINGS_AS_ERRORS` fails the target when there is one. What Doxygen
  warns of is the Doxyfile's to say, as with `WARN_IF_UNDOCUMENTED`; with
  `WARNINGS = NO` there is nothing to count.
- A theme is a style sheet the Doxyfile names with `HTML_EXTRA_STYLESHEET`.
- An `INPUT` that is not there fails the target, where Doxygen would warn
  and document the rest.
- A target that reads what the build generates is given
  `add_dependencies(<name> <target>)`.
- The share installs graphviz with Doxygen, whose `dot` draws the graphs a
  Doxyfile asks for with `HAVE_DOT`. Where a machine has none, Doxygen's
  errors about it are counted with the warnings.

#### UPX

```cmake
add_executable(app src/main.cpp)
toolkeeper_upx(app CONFIGURATIONS Release MinSizeRel)
```

- The executable, or the shared or module library, is packed in place as
  the last step of its link, so what the build runs, tests and installs is
  the packed file.
- With `OUTPUT <file>` it is left as linked and the packed file is a copy
  the build keeps, made by the target `<target>-upx`, which is part of
  `all`. The copy is packed again when the target is linked again, when
  the manifest's `args`, `ARGS` or UPX itself change, and when it is
  missing; a build with none of those does nothing. Its directory is made,
  the build's `clean` removes it and nothing installs it.
- `OUTPUT` is a file the build knows before it links: a path from the
  current binary directory, or an absolute one, as in
  `OUTPUT "${CMAKE_RUNTIME_OUTPUT_DIRECTORY}/packed/app"`. Of the generator
  expressions it may hold `$<CONFIG>` and no other.
- A shared library that another target of the build links is packed into
  `OUTPUT`, not in place: the linker does not read a packed library, and
  the link after it fails with undefined references. The loader does read
  one, so the packed copy stands in for the linked library where the
  program runs.
- A rule of the project's that reads the packed file, to bundle it for
  one, names `OUTPUT` among its `DEPENDS` and is run after the pack. A
  rule in another directory depends on the target `<target>-upx` as well.
- `ARGS` go to UPX after the manifest's `args`, ahead of the file; without
  either UPX chooses the compression. UPX prints a banner and a table for
  each file: `-qq` among them leaves one line for a file it packs, and its
  reason for one it does not.
- With `CONFIGURATIONS` only those builds pack. Packing adds to every
  link, and a debugger finds no `main` in a packed executable. A build
  directory that is configured again for a build that does not pack keeps
  no copy the earlier one left at `OUTPUT`.
- With `ALLOW_UNPACKED` a file UPX declines, one that is packed already or
  would not get smaller, is no error: it stays as it was, `OUTPUT` becomes
  a copy of it, and the build says so. Without it such a file fails the
  build. A UPX that fails, on an option it does not know or a file of a
  kind it does not read, fails the build either way and leaves no
  `OUTPUT`: UPX tells the two apart by its exit status, 2 and 1.
- A target that is not an executable or a shared or module library the
  project builds is refused when configuring.

### Build commands

The [CMake](#cmake) functions that act when the project is built run
toolkeeper, and a build without CMake runs the same commands:

```bash
toolkeeper upx --input build/app --output dist/app -- --best
toolkeeper upx --test --input dist/app
toolkeeper upx --unpack --input dist/app --output build/app.unpacked
toolkeeper doxygen --output build/docs --input include --input src -- GENERATE_LATEX=NO
make CC=clang CFLAGS="$(toolkeeper flags coverage --mcdc --profiles build/profiles | xargs)" LDFLAGS="$(toolkeeper flags coverage --link)"
toolkeeper coverage --clean --profiles build/profiles      # then run the tests
toolkeeper coverage --profiles build/profiles --output build/coverage -- build/app_test
toolkeeper clang-tidy -- src/app.c -- -std=c11 -Iinclude
toolkeeper sbom --output build/sbom.cdx.json -- --skip-dirs build
```

Each but `flags` calls the manifest's tool, at the version and with the
`args` the manifest gives, and does what the section on its function says.
It exits 0 when the work is done, 1 when the tool ran and failed or a
coverage figure is under its floor, and 2 when it could not be run: the
manifest does not name the tool, it is not installed or is at another
version, or the command line is wrong.

`sbom` has no function. It writes what the lock files under the project
root name to one file, whose directory it makes, checks nothing and needs
no network. The `args` of `[tool.trivy]` are the check's and not read for
it.

`toolkeeper upx` takes one file a call, so a directory of them is the
shell's to walk. xargs goes on past a file that fails, and then exits with
a status that is not 0:

```bash
find dist -type f -print0 | xargs -0 -n 1 -P 8 toolkeeper upx --test --input
```

`--unpack` and `--test` are given the manifest's `args` as packing is, so
one that keeps UPX quiet does there too. A file that is not packed fails
both, as one that is damaged does.

Packing exits 1 for a file UPX declines, and 0 with `--allow-unpacked`,
which then writes `--output` as a copy that is not packed. It exits 1 for
a UPX that fails, whatever is allowed. No `--output` is left by a call
that exits 1.

A compiler cache is started by the build itself, ahead of the compiler.
`toolkeeper command <tool>` prints the command line of a tool the build
calls, its path and then what the manifest's `config` and `args` add:

```make
CC := $(shell toolkeeper command ccache) gcc
```

ccache stores what C, C++, Objective-C and CUDA compilers write. It passes
a Rust compile on without storing it; sccache stores those, and cargo takes
it from the environment:

```bash
RUSTC_WRAPPER=$(toolkeeper command sccache) cargo build --release
```

- Where the tool is not usable, nothing is printed on standard output, the
  reason is on standard error and the exit code is 2. Both lines then
  compile without a cache.
- Each word is a line, as it is and without quotes, so a script reads them
  whole with `mapfile -t`. `$(shell)` joins them with spaces, which suits a
  path and arguments that hold none. `RUSTC_WRAPPER` is a path alone:
  sccache then has no `args` in the manifest.
- `toolkeeper ccache` with `--stats`, `--zero` or `--clear` prints the
  cache's statistics, sets them to zero or empties the cache; sccache has
  the first two.
- The cache's directory, size and other settings are the tool's own, read
  from its environment and configuration: `CCACHE_DIR` and `SCCACHE_DIR`
  name the directory, which an image mounts or a CI job keeps, and
  `CCACHE_DISABLE=1` compiles without ccache for one build.
- sccache stores no crate that is compiled incrementally, as cargo's `dev`
  profile does the workspace's own, and none that is linked, such as an
  executable or a procedural macro.

#### clang-tidy on named sources

`toolkeeper run --tool clang-tidy` takes the sources from the manifest and
their compile commands from a build's compile database. `toolkeeper
clang-tidy` is given both by the call: after `--` stands clang-tidy's own
command line, its options and the sources, and after another `--` the
compiler's arguments. A Makefile that writes no database calls it with what
it compiles with:

```make
tidy: $(wildcard src/*.c)
	toolkeeper clang-tidy -- $^ -- $(CFLAGS)
```

- The manifest's `config` and `args` go ahead, and `--quiet`, as in a run.
- A failure, which a finding treated as an error is, exits 1. With
  `--on-finding report`, or `on_finding = "report"` in the manifest, it is
  printed and the command exits 0.
- With `--cuda <toolkit>` the sources are CUDA ones, and the compiler's
  arguments, which are Clang's and not nvcc's, follow those that make Clang
  read CUDA: `-x cuda`, `--cuda-path`, and `--cuda-gpu-arch=sm_<n>` with
  `--cuda-arch <n>`:

  ```bash
  toolkeeper clang-tidy --cuda /usr/local/cuda --cuda-arch 89 -- src/k.cu -- -std=c++20 -Iinclude
  ```

- The toolkit's `include/cccl` is searched too, where toolkits from 13.0 on
  hold Thrust and libcu++ and nvcc looks by itself. Clang's CUDA headers
  include `texture_fetch_functions.h`, which toolkits from 12.0 on no
  longer hold: an empty one, in a temporary directory, stands in. Both are
  searched after every other directory.
- Clang's warning that a toolkit is newer than it knows is switched off
  (`-Wno-unknown-cuda-version`): it would be counted for every file and is
  no finding in one.
- Clang ends a file it had a diagnostic for with a count,
  `1 warning generated when compiling for sm_75.`, which holds the
  compiler warnings clang-tidy's checks left out as well.
  `--extra-arg=-fno-caret-diagnostics` takes it away; a finding is printed
  the same.

#### Coverage figures

`toolkeeper coverage --input` reads the figures a coverage tool wrote, in any
language, prints them as a table and holds them to the project's floors. The
same `--floor` and `--summary` hold for a report it writes itself:

```bash
toolkeeper coverage --input build/coverage/summary.json --floor lines=80 --floor regions=75

toolkeeper run --tool cargo-llvm-cov -- --workspace --lcov --output-path rust.lcov
toolkeeper coverage --input rust.lcov --floor lines=80

pytest --cov=mypackage --cov-report=lcov:python.lcov
toolkeeper coverage --input python.lcov --floor lines=80

npx vitest run --coverage --coverage.reporter=lcovonly
toolkeeper coverage --input coverage/lcov.info --floor lines=80
```

- `--input` is an LCOV file, whose sources are summed, or the JSON summary
  llvm-cov writes, which `toolkeeper coverage` leaves as `summary.json`.
  LCOV counts lines, functions and branches; the summary counts regions and
  MC/DC as well.
- A figure under its `--floor` is exit status 1, and is named. One is cut
  to two decimals and compared uncut, so a figure that reads as the floor
  meets it. A floor for a metric the file counts nothing of, and a file
  without figures, are exit status 2: a gate that checked nothing does not
  pass.
- With `--group <dir>` a second table gives the figures of each directory
  named. A source file counts for the innermost one that holds it, and the
  files in none of them are the last row, so the rows add up to the whole.
  A relative path, in the file as on the command line, is taken from the
  current directory. `GROUPS` of `toolkeeper_coverage_report()` does this for
  the source directories of targets, and its `FLOORS lines=80 regions=75`
  holds the report's figures to floors.
- Without `--floor` the figures are only printed. `--summary <file>`
  appends the table to a file, which is what a CI job summary takes: one
  call for each language puts them under each other.
- pytest-cov and vitest's coverage provider run inside the project's own
  Python environment and node packages, so the project's lock file pins
  them. cargo-llvm-cov is in the catalogue, and the
  [share](#image) holds it; the Rust toolchain it is used with needs the
  component `llvm-tools-preview`, which a project names in the
  `components` of its `rust-toolchain.toml`. A run without it stops with
  cargo-llvm-cov's message and installs nothing.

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

Where toolkeeper is not installed, `include` stops every target of the
Makefile at the fragment's rule. Written `-include`, make prints the
failed command once and goes on without the fragment's targets.

The fragment names no build directory. A tool that needs the compile
database is given one through the variable:
`make check-clang-tidy TOOLKEEPER_OPTS="--manifest toolkeeper.toml --build-dir build"`.

The fragment's targets are the checks. A recipe that packs, documents,
reports coverage, compiles through a cache or has clang-tidy read named
sources calls the [build command](#build-commands) for it.

### Sanitizer builds

```bash
toolkeeper flags sanitizers asan ubsan           # to compile with
toolkeeper flags sanitizers asan ubsan --link    # to link with
toolkeeper flags sanitizers asan --rust          # for RUSTFLAGS
```

The command prints the flags, one to a line, and every kind of build asks it
for them: `-fsanitize=<names>`, `-fno-sanitize-recover=all` and
`-fno-omit-frame-pointer`, for the compile and the link alike, or with
`--rust` `-Zsanitizer=<names>` and `-Cforce-frame-pointers=yes`. It reads no
manifest: the sanitizers are the compiler's, and each build directory
chooses its own.

- The names are words, or stand between commas. They are the compiler's own
  and go to it as written: it says which it has and which combine.
  `asan`, `tsan`, `ubsan`, `msan`, `lsan` and `rtsan` are read as address,
  thread, undefined, memory, leak and realtime. With none nothing is
  printed. A name that holds more than letters, digits, `-` and `_` is
  refused with exit 2.
- A finding ends the process with a failure status, so the test that meets
  it fails: each runtime does so by itself, and `-fno-sanitize-recover=all`
  has undefined behaviour, which is otherwise printed and passed over, do it
  too. No runtime option such as `ASAN_OPTIONS` is needed for that, and
  those a project does set are its own, as are optimization and debug
  information.

In CMake:

```cmake
toolkeeper_sanitizers()              # then the targets
```

- `toolkeeper_sanitizers([<name>...])` compiles and links every target made
  after the call, in its directory and below, with those flags, for the
  sanitizers named in the call, or without any for those the cache variable
  `TOOLKEEPER_SANITIZER` lists, between commas or semicolons. Empty, as it
  is by default, nothing is added: the call stays in the project and each
  build directory chooses, with `-DTOOLKEEPER_SANITIZER=address,undefined`.
- The configure step links an empty program with the flags, and stops with
  the compiler's message when that fails: a sanitizer the compiler does not
  have, two it does not combine, or a runtime library that is not installed.
- There is no form for named targets, since a sanitizer's runtime has to be
  in the whole program.

In a Makefile, whose `$(shell)` goes on with no flags when the command
fails unless its status is read:

```make
SANITIZERS := $(shell toolkeeper flags sanitizers $(SANITIZER))
ifneq ($(.SHELLSTATUS),0)
$(error no flags for the sanitizers $(SANITIZER))
endif
CFLAGS   += $(SANITIZERS)
CXXFLAGS += $(SANITIZERS)
LDFLAGS  += $(shell toolkeeper flags sanitizers $(SANITIZER) --link)
```

With cargo, on a nightly toolchain, which alone takes the flag:

```bash
flags=$(toolkeeper flags sanitizers asan --rust) &&
  RUSTFLAGS=$(echo $flags) cargo +nightly test --target x86_64-unknown-linux-gnu
```

- cargo splits `RUSTFLAGS` at spaces alone, and the unquoted `echo` puts the
  lines on one.
- `--target` keeps the flags from build scripts and procedural macros,
  which cargo otherwise builds with them too. `tsan` and `msan` need the
  standard library built with them as well: `-Zbuild-std`, and the
  toolchain's `rust-src`.
- C sources a build script compiles with the `cc` crate take the flags of
  the C compiler from `TARGET_CFLAGS` and `TARGET_CXXFLAGS`:
  `TARGET_CFLAGS="$(echo $(toolkeeper flags sanitizers asan))"`.

A sanitizer run joins a tier as a project command, with a build directory
of its own. It runs where the compiler is, which is not the generated
[image](#image):

```toml
[tool.asan]
run = ["sh", "-c", """
  cmake -S . -B build/asan -DTOOLKEEPER_SANITIZER=address,undefined &&
  cmake --build build/asan &&
  ctest --test-dir build/asan --output-on-failure"""]
tiers = ["nightly"]
```

### Image

`toolkeeper image` writes `toolkeeper.Dockerfile` and
`docker-compose.toolkeeper.yml` into `[image] dir`, a directory under the
project root written without `.` or `..` and reached through no symlink. A
project commits both and uses them the same way on a workstation and in CI.

- The Dockerfile installs each catalogue tool by its recipe, but for one
  that is a file of the [project's own](#a-projects-own-packages). Each
  installer but apt's runs in a stage of its own, so a new version of one
  tool runs no installer but its own again. Python tools share one virtual
  environment. Node tools are installed on the official node image, and the
  final image takes that stage's `node` and the packages, not npm. Rust
  tools bring the toolchain at the wanted version from the official rust
  image, about 600 MB, and not rustup. Called directly its tools read no
  `rust-toolchain.toml`, and no run fetches a toolchain or a component.
- A package is one word of its install command, quoted where a shell
  reads more than a name, so a `with` package such as `setuptools<81` or
  `black[d]` reaches its installer as written.
- All of that is under `/opt/toolkeeper`: `bin` holds toolkeeper, the
  executables copied from other images and those taken from release
  archives, `lib` the [CMake package](#cmake), and `python`, `node` and
  `rust` each have a `bin` of their own. The path names the four in one line,
  the same whatever the manifest holds. `bin` and the toolchain are ahead
  of the base image's entries, so the `cargo` and `rustfmt` toolkeeper
  [finds by name](#files-and-results) are the recipe's on a base image
  that holds its own too. The Python environment and node are behind
  them, so the base image's `python3`, `pip` and `node` stay its own.
  A check of the project's own that imports a package installed there, as
  one that reads CMake files with cmakelang does, names that interpreter:
  `run = "/opt/toolkeeper/python/bin/python3 tools/check.py"`.
- The distribution packages, a tool's own apt repository included, are
  installed by `/opt/toolkeeper/apt.sh`, which the image keeps. Given the
  names of tools, as in `sh /opt/toolkeeper/apt.sh clang-format cppcheck`,
  the script installs the packages of those tools alone.
- A tool from LLVM's repository installs its executable under a numbered
  name alone, `clang-format-21`. `apt.sh` links the tool's own name to it in
  `/opt/toolkeeper/bin`, so an editor or a shell in the image finds
  `clang-format`, `clang-tidy` and `llvm-cov` at the manifest's version.
- `[image] packages` names distribution packages the image installs beside
  the tools, for what the project's own commands call: `packages = ["make"]`
  when a tier is started through make inside the image. A name holds
  lowercase letters, digits, `+`, `-` and `.`, and carries no version.
- A tool copied from its image, or taken from a release archive, lands in
  `/opt/toolkeeper/bin` under the name of its executable, so a `bin` the
  manifest gives it is a file name of letters, digits and `. _ + -`, or
  `image` refuses the manifest. It refuses two such tools under one name
  too, and one under the name `toolkeeper`, which is toolkeeper's own file
  there. Without a `version` a tool is copied from its image's tag
  `latest`.
- A release archive, as UPX and cargo-audit come in, is the one of the
  manifest's `version`, which such a tool must give for an image, and of
  the architecture the image is built for, `amd64` or `arm64`. The image
  build fetches it and keeps the one executable.
- `[image] base`, `node` and `name` are each written as given into a line
  of a generated file, so each holds letters, digits and `. _ - / : @`
  only, and begins with a letter or digit.
- toolkeeper is built in a first stage with `cargo install --locked`, from
  `[image] toolkeeper_git` at `[image] toolkeeper_rev` (best a commit id,
  which cannot move), or else at the tag of the version that generated the
  file. Each is one quoted word of the build command and may hold no space,
  single quote or backslash, nor begin with `-`. A `TOOLKEEPER` build
  argument naming an image that holds `/toolkeeper` replaces that stage.
- The compose file has one service that builds the Dockerfile, mounts the
  project at `/work` and runs `toolkeeper` as `TOOLKEEPER_UID` and
  `TOOLKEEPER_GID`, so a fix writes files the caller owns. The
  Dockerfile's last instruction is `USER 1000:1000`, an ordinary user by
  number, which the service's user replaces; an image built `FROM` the
  tools image writes `USER root` before it installs anything.
- The service is given the project root and nothing above it. A linked git
  worktree keeps its git directory elsewhere, so a run there stops with
  git's `not a git repository`: run in the main checkout.
- The service runs under docker's init (`init: true`), which passes a
  signal on to toolkeeper: an interrupt from the terminal, which goes to
  the process group of `docker compose run`, ends the run, and the
  container and every tool in it end with toolkeeper. A signal sent to the
  `docker` process alone can leave the container running; see
  [Limits](#limits).
- The service is on docker's default bridge (`network_mode: bridge`), so
  a run makes no network. Compose would otherwise make one for the project
  at the first run and leave it, and a host with no address range left for
  one more network could not start a check.
- The compose file names its project `toolkeeper`. Without a name docker
  takes the directory's, and counts the containers of a compose file of
  the project's own in that directory as this one's orphans.
- The service's entry point is `toolkeeper`, and the image has none: a
  plain `docker run` of the image names the program, with
  `--entrypoint toolkeeper`. A second compose file that gives the service
  `network_mode: none` runs a tier without a network.
- `toolkeeper image --lock` also writes a lock file beside the manifest,
  under the manifest's name with the extension `lock` (`toolkeeper.lock`):
  a line per image the Dockerfile names, with the digest its registry gives
  that reference now. Those are the base, the images toolkeeper, the node
  tools and the Rust toolchain are installed in, and the image of each
  copied tool. The digests are asked through docker, which pulls nothing;
  for an image of several platforms the digest names the list of them. A
  release archive has a line for each architecture, with the SHA-256 of
  the file its address serves now, which `image --lock` fetches with curl
  to sum; the Dockerfile then adds the archive with that checksum, and the
  image build stops at an archive that has come to differ. A project
  commits the file, and while it is there `image` and `image --check`
  write each reference with its digest
  (`ubuntu:24.04@sha256:...`) and need neither docker nor a network, so a
  build starts from the same images whatever a tag has come to name since.
  `image --lock` asks for every digest again, which is how a base image's
  updates are taken.
- The lock file holds exactly the images and archives the Dockerfile
  names. When a change to the manifest or to toolkeeper names another (a
  copied tool's version, `base`, `node`) or drops one, both `image` and
  `image --check` stop with exit 2 and name the image until
  `image --lock` is run again: no reference is written without its
  digest. A base the manifest writes with a digest of its own, as in
  `base = "debian:12@sha256:..."`, is written as given and is not in the
  lock file.
- The image's tag is a 64-bit hash of the Dockerfile's text. Changing a
  tool, a version or a digest in the lock file changes it; changing a
  tier, an argument or an exclude does not.
- The image holds the checks that need the project's files alone, and no
  compiler. What needs the project's build is [the share](#the-share)'s,
  installed in the image that builds: the tools a build calls, and the
  checks that read its compile database, clang-tidy and
  include-what-you-use. Naming one of those in the manifest adds no
  distribution package to an image that only checks, and a run of one
  there finds it missing. A `doctor` asked about every tool exits 2
  there, and in an image that holds the share alone, since each lacks
  the other's tools: `doctor --tier <name>` asks about one tier's, and
  `doctor --tool <name>` about the tools named. A project command that
  needs only a shell runs there.
- clippy runs there once the manifest brings the rest. It compiles the
  project's dependencies, and a build script or a procedural macro among
  them is linked, which takes `packages = ["gcc", "libc6-dev"]`. A
  dependency that is not in the tree, where `cargo vendor` puts them, is
  fetched at every run, into a home directory that ends with the
  container; without a network the run ends as findings, with cargo's
  message.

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
- The tools image tells git to trust a tree that another user owns, with
  `git config --system --add safe.directory '*'`. An image whose user is
  not the tree's owner does the same, or git refuses the tree and every
  command that lists files stops.
- `apt.sh` installs what the tools image installed from the distribution:
  git, the apt tools with their repository, `[image] packages`, and what
  the copied tools load there, a `python3` for the environment and
  `libatomic1` for node. Without it the copied executables and the Rust
  toolchain run, and the Python, node and apt tools do not.
  A tool's repository that the copying image names already, in a one-line
  `.list` entry, is left as it is and its key is not fetched.
- The path line is the tools image's own, and the copying image may move
  an entry to the other side of `${PATH}`. With `/opt/toolkeeper/rust/bin`
  behind, an image keeps its own Rust toolchain for its builds: toolkeeper
  then runs that image's `cargo` and `rustfmt`, and `doctor` reports their
  version against the wanted one. With `/opt/toolkeeper/node/bin` ahead,
  the node tools, and everything else in the image, run on the tools
  image's `node` and not on the image's own.
- An image that runs no Rust tool leaves the toolchain behind with
  `COPY --from=tools --exclude=rust`; `doctor` then reports the Rust
  tools as missing.
- What needs the project's build is not among these. An image that builds
  as well takes [the share](#the-share) too, its copy and its command
  after these: each `apt.sh` installs the packages of the part it came
  with, and the second copy replaces the first's.

CI pulls the tag, and builds and pushes only when the pull finds nothing.
`TOOLKEEPER_IMAGE` names the repository; unset, the image is local under
`[image] name`:

```bash
export TOOLKEEPER_IMAGE=registry.example/myproject-toolkeeper
docker compose -f docker-compose.toolkeeper.yml pull toolkeeper \
  || { docker compose -f docker-compose.toolkeeper.yml build toolkeeper \
       && docker compose -f docker-compose.toolkeeper.yml push toolkeeper; }
```

#### The full image

Each tool in `[image] full_only` is left out of the tools image, which
every job pulls, and is in the full image, for the jobs that call it:

```toml
[image]
full_only = ["osv-scanner", "semgrep", "trivy"]   # about 0.5 GB
```

```bash
docker compose -f docker-compose.toolkeeper.yml run --rm toolkeeper-full run --tier nightly
```

- The full image is the Dockerfile's stage `full`: the tools image and, on
  top of it, those tools, so a tier may mix both kinds and another image
  copies `/opt/toolkeeper` from it as from the tools image. Python tools
  share one environment there, so one that is left out may bring another
  version of a package a check depends on; the tools image keeps its own.
- The compose file's service `toolkeeper-full` runs it, under the tools
  image's name and tag with `-full` behind. The service has the compose
  profile `full`, so `docker compose build` and `pull` take it only when
  they name it. A build that names no stage makes the tools image.
- In the tools image a run of such a tool finds it missing, and is
  `unusable`: keep it out of the tiers run there, a hook's above all.
- A tool is named there only if the tools image would install it. A
  built-in check, a project command, and what [the share](#the-share)
  installs, a tool from a release archive among it, are refused. Without
  `full_only` neither the stage nor the service is written.

#### The share

An image that builds the project takes what needs its build, and none of
the checks on the files alone, from the Dockerfile's stage `build`:

```bash
docker build --target build -t myproject-toolkeeper-build -f toolkeeper.Dockerfile .
```

```dockerfile
ARG SHARE=myproject-toolkeeper-build
FROM ${SHARE} AS share
FROM ubuntu:24.04
COPY --from=share /opt/toolkeeper /opt/toolkeeper
RUN sh /opt/toolkeeper/apt.sh
ENV PATH="/opt/toolkeeper/bin:${PATH}"
```

- The stage is `/opt/toolkeeper` and nothing else, a few megabytes and 15
  more with cargo-audit: `bin` with toolkeeper and the tools taken from
  release archives, which are [build tools](#build-tools) and cargo-audit,
  `lib` with the [CMake package](#cmake), and an `apt.sh` that installs
  the distribution packages among the build tools and the checks that read
  the compile database, a tool's own repository included. Building it
  installs none of them, and no other check.
- An image that calls only some of those tools names them:
  `RUN sh /opt/toolkeeper/apt.sh ccache llvm-cov` installs the packages of
  those two and of no other tool, with a repository only where one of the
  two comes from it. The functions of the tools left out do nothing in
  that image and its configure step says so. A name the script installs
  nothing for, as that of a check on the files alone or of a tool from a
  release archive, stops it with exit 2 before anything is installed.
- With `bin` on the path `find_package(Toolkeeper)` finds the package, and
  each function finds its tool.
- The rest of a build is the copying image's own: CMake, a build program,
  and the compiler with its runtime libraries, which the sanitizer and
  coverage functions link (`libclang-rt-<n>-dev` for Clang on Debian and
  Ubuntu). A check that runs there needs git as well, through which
  toolkeeper lists the project's files, and git's `safe.directory`
  setting where the image's user does not own the tree, as
  [above](#image).
- With `[image] dir` the Dockerfile and its build context are that
  directory: `-f docker/toolkeeper.Dockerfile docker`.
- The copying image need not be on the tools image's base: the share holds
  no Python environment. It needs apt, and glibc 2.31 or newer.
- [examples/build_demo](examples/build_demo) is built in such an image.

### GitHub Actions

This repository is also an action: a step that runs one tier in the
project's [image](#image), on a runner with docker and its compose plugin.
The [examples](#examples) show a job.

| Input          | Description                                                                                                                                 |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| `tier`         | The tier to run (required).                                                                                                                 |
| `compose-file` | The generated compose file, as a path from the workspace (default: `docker-compose.toolkeeper.yml`, its place when `[image] dir` is unset). |
| `service`      | The compose file's service: `toolkeeper-full` for a tier that holds a [full image](#the-full-image)'s tool (default: `toolkeeper`).         |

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

- The lock file pins images and release archives and nothing else. A tool
  without a version, a `with` package without one, what a pip or node
  package itself depends on and every apt package are installed at whatever
  their source serves on the day of the build, and no apt, pip or node
  package is held to a checksum. An older release of a tool can so stop
  working with a newer package it depends on; name that package in the
  tool's `with` at a version that works. The image tag therefore says
  "same recipe", not "same bytes", and a `TOOLKEEPER` build argument
  gives a different image under the same tag.
- A toolkeeper built from a commit after a release carries that release's
  version until the next one, so the Dockerfile it writes builds toolkeeper
  from that release's tag, which lacks what was added since. Name the
  commit in `[image] toolkeeper_rev`, and in `GIT_TAG` where CMake fetches
  the repository.
- A Python tool whose environment lacks a `with` package is `unusable`. The
  package is looked for by its name, and its version is not compared. One
  given with a marker, by address or by path is not looked for, nor is one
  beside a node tool or beside an executable that is no Python script.
- hadolint reports a node package without a version in the generated
  Dockerfile (DL3016): a project that lints that file gives each node tool
  a `version`, and each `with` package beside one its own.
- `image --lock` needs docker with its buildx plugin and every image in a
  registry that answers. An image that is only on the build machine, or
  a registry that refuses the request as Docker Hub does past its rate
  limit, stops it with docker's reason, and nothing is written. For a
  release archive it needs curl and sha256sum, and the archive's address
  to answer.
- A release archive is taken for `amd64` and `arm64`. An image built for
  another architecture, with a tool that comes as one, does not build.
- An apt recipe ignores a wanted version unless the package name carries
  it; `doctor` reports the mismatch. The recipe of doxygen and of ccache
  asks apt for a package version that begins with the wanted one
  (`doxygen=1.9*`): the version is the base release's to choose, and the
  image build fails where it carries none.
- The image's base is Debian or Ubuntu: its packages are installed with
  apt, whatever `base` names, and `image` does not check it.
- A tool with an apt repository of its own, as clang-format and
  clang-tidy have at a wanted version, does not install on Ubuntu 20.04
  or Debian 11: the image build stops in `apt.sh`.
- The image tag does not name the processor. Runners of two processors
  that share one `TOOLKEEPER_IMAGE` would take each other's image under
  the same tag; give each processor a name of its own.
- A hook gives no build directory. A tool in a hook's tier that names
  `{build_dir}` or needs the compile database is unusable there, and the
  hook refuses every commit or push: give such a tool a tier no hook runs.
- A repository has one hook of each name, and a build one value of each
  `TOOLKEEPER_<NAME>_EXECUTABLE` and one set of tools its functions call.
  With several manifests the last `install-hooks`, and the last fragment
  included, replaces the one before without a message. A manifest includes
  no other.
- Git starts the `pre-commit` hook for `git commit` alone. A merge that
  git commits itself, `git rebase`, `git cherry-pick`, `git revert` and
  `git am` record their commits without it, and `git commit --amend`
  gives the hook only what differs from the commit it replaces.
- The hook reads the manifest of the tree being committed. On a branch
  that holds none it stops every commit and names the missing file.
- A check reads the working file and the commit records the index.
  Unstaged changes are set aside; two other differences are not seen. A
  clean filter, or an `eol` or `working-tree-encoding` attribute, stores
  other bytes than the file holds: a UTF-16 working file is passed over
  as binary. A file marked `assume-unchanged` or `skip-worktree` is not
  reported as changed.
- `check-merge-conflict` passes the markers a `git stash pop` in conflict
  leaves: git keeps no record that one is under way.
- A submodule's files, and those of another repository nested in the
  tree, are in no list: run toolkeeper in that repository. Nor is a file
  the index holds and the working tree does not, as outside a sparse
  checkout. A staged submodule whose own checkout is at another commit,
  or holds modified files, is not set aside, and stops a check of the
  staged files as a file with unstaged changes.
- The oldest git toolkeeper has been run with is 2.34.
- toolkeeper is built in the image on Debian 11, so the base needs glibc
  2.31 or newer.
- The tools directory serves another image on the tools image's base
  only: the Python environment holds packages for the `python3` it was
  built with.
- The generated Dockerfile holds here-documents, a mount for each release
  archive and, with a lock file, a checksum on each, all of which BuildKit
  reads. With BuildKit switched off (`DOCKER_BUILDKIT=0`) the build stops
  at the first.
- A Rust tool's version is asked of the `rustc` beside it, run in the
  tool's directory. Under rustup that is the toolchain a
  `rust-toolchain.toml` there selects, unless `RUSTUP_TOOLCHAIN` or a
  `rustup override` names another.
- The include-what-you-use package carries no version: Ubuntu 24.04 gives
  0.21.
- taplo's image holds the executable where the recipe looks from 0.10.0
  on; the image for 0.9.3 does not build.
- A serial tool's files must fit one command line; when they do not, the
  tool is unusable and the system's reason is shown.
- Only the shell and Python tools know a script by its first line: a
  script in another language without an extension is not given to the
  tools for that language, unless `files` names it. The batch size is not
  a setting.
- A tool's usage error is counted as findings.
- A `copy` directory is left among the system's temporary files when
  toolkeeper is ended by a signal.
- No tool has a time limit. A `SIGTERM` sent to toolkeeper ends it and,
  outside the [image](#image)'s service, leaves the tools it started
  running; an interrupt from the terminal reaches them all. A signal sent
  to the `docker` process of a `docker compose run` alone, and not to its
  process group as a terminal's interrupt is, ends that command and
  leaves the container running: docker 29.10 does not pass it on.
- The installed version is the first number with a dot in what the tool
  prints when asked, a leading `v` aside. A banner that names another such
  number first is read wrong; a version of one number (`7`), one joined to
  a word (`go1.22.2`) and one inside colour codes are not read, and the
  tool is unusable.
- `--fix` is one pass: each fixer runs once, in the order of the names, on
  the files listed before the first ran. Where one fixer undoes another's
  work the check afterwards still fails.
- The summary holds a failing tool's output as the tool wrote it, colour
  codes included.
- A manifest that is a symlink is read where it leads: the default root is
  the directory of the file it names, not of the link. `--root` names
  another.
- A project whose own path is not UTF-8 runs, with the odd bytes replaced
  wherever the path is written: `{root}`, the report and the CMake fragment
  then name a directory that is not there, and `install-hooks` stops.
- `check-symlinks` puts each link to the system once. Linux 6.8 has been
  seen to refuse, now and then, a path through more than 20 links that it
  otherwise follows. The check is then unusable for that run, not a
  finding; run it again.
- The build functions are CMake's. A Makefile calls the
  [build commands](#build-commands) for UPX, Doxygen, the coverage report
  and the other tools, and asks for the flags of a build, by lines of its
  own.
- `toolkeeper_upx()` without `OUTPUT` and `toolkeeper_clang_tidy_cuda()`
  called from another directory than the one that creates the target, or
  either with an alias, are stopped by CMake.
- A build directory of several configurations keeps a packed copy for
  each: `OUTPUT` holds `$<CONFIG>` there, and `CONFIGURATIONS` is for
  packing in place alone. A call that asks otherwise is refused.
- A packed copy is not made again because UPX would now pack a file it
  declined: the copy `ALLOW_UNPACKED` left is current until the target is
  linked again or what UPX is called with changes.
- The functions have been built with the Unix Makefiles and Ninja
  generators, and `toolkeeper_upx()` with Ninja Multi-Config as well.
- `toolkeeper_clang_tidy_cuda()` gives Clang the target's include
  directories, definitions and language standard, and not its other
  compile options. It has been run with clang-tidy 21 against the CUDA
  13.0 toolkit, and with stand-ins for both.
- Coverage is Clang's source-based kind, read by the llvm-cov of the same
  release as the compiler; gcov's is not served.
- A `SET` of `toolkeeper_doxygen()` and an `ARGS` value cannot hold a
  semicolon, which CMake reads as the end of an argument.
- CMake cannot rewrite the run path of a packed executable at install: one
  that links a shared library of the build tree is installed still naming
  that tree, without a message, unless `CMAKE_BUILD_WITH_INSTALL_RPATH`
  links it with the installed run path from the start.
  `cmake --install --strip` installs each packed file as packed, with
  `strip`'s refusal printed; `-s` on the link line strips before the
  packing.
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

Complete projects: [examples/cmake_demo](examples/cmake_demo) is the
[CMake](#cmake) section's, with its checks and a sanitizer build in tiers;
[examples/image_demo](examples/image_demo) takes its tools from an image,
after `toolkeeper image` there; and
[examples/build_demo](examples/build_demo) is built in an image that
copies the share, with its compiler cache, clang-tidy, UPX, coverage and
documentation each called through a function, and again by its `Makefile`,
which calls the executable for each. Its `run.sh` builds the two images
and checks what each tool did.
[examples/edge/check.sh](examples/edge/check.sh) runs the edge cases.

---

## See Also

- [CONTRIBUTING.md](CONTRIBUTING.md) -- building, the gates, and the conventions a change follows.
- [CHANGELOG.md](CHANGELOG.md) -- release history.
- [SECURITY.md](SECURITY.md) -- how to report a vulnerability.
- [SUPPORT.md](SUPPORT.md) -- where questions, bugs and ideas go.
