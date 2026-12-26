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

| Option             | Description                                                                                        |
| ------------------ | -------------------------------------------------------------------------------------------------- |
| `--fix`            | Apply each tool's fix mode instead of checking (optional).                                         |
| `--hook <name>`    | Run the tier `[hooks]` gives this git hook, so not with `--tier`; `pre-commit` implies `--staged`. |
| `--jobs <n>`       | Tool processes at once, version queries included (default: every core).                            |
| `--report <file>`  | Write the results as JSON (optional).                                                              |
| `--summary <file>` | Append the results as Markdown (optional).                                                         |
| `-- <args>`        | Arguments added to the one tool `--tool` selects (optional).                                       |

- A tool given files runs in parallel batches, about one per job, of at
  most 1,000 files or 128 KiB of paths, and at least 4 files where there are
  that many. Only a failing batch's output is printed. A tool the catalogue
  marks `serial` (mypy, rustfmt) is given every file in one invocation.
- When checking, the tools given files run at the same time and share
  `--jobs` processes; their output is printed in the order of their names.
  A tool's time includes its wait for a free process, so the times do not
  add up to the `total` line. With `--fix` they run one at a time, since
  two fixers may write the same file.
- A tool without globs, or whose command holds no `{files}`, then runs once
  with the terminal attached, one at a time.
- A tool's output is read until the tool and every process it started have
  closed it. A process it leaves running with the output open, such as a
  server started in the background, holds the run for about half a second
  after the tool has ended; what that process writes later is not read,
  and the write fails.
- The arguments after `--` go ahead of the tool's file list, and need
  exactly one `--tool`. A built-in check takes none.
- A selection that names no tool (an empty tier) is an error: a gate that
  checked nothing does not pass.

### Other commands

| Command         | Synopsis                                                                   | Result                                                                                                                        |
| --------------- | -------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| `list`          | `toolkeeper list [--tier <name>] [--tool <name>]...`                       | Prints the selected tools: version, policy, catalogue, custom or provided, tiers.                                             |
| `files`         | `toolkeeper files [--tier <name>] [--tool <name>]... [--staged]`           | Prints the files each selected tool is given, as `tool<TAB>path`.                                                             |
| `doctor`        | `toolkeeper doctor [--tier <name>] [--tool <name>]... [--build-dir <dir>]` | Prints each selected tool's path and installed version against the wanted one.                                                |
| `install-hooks` | `toolkeeper install-hooks [--image]`                                       | Writes the [git hooks](#git-hooks) `[hooks]` names; each runs its tier.                                                       |
| `remove-hooks`  | `toolkeeper remove-hooks`                                                  | Removes the git hooks toolkeeper wrote.                                                                                       |
| `image`         | `toolkeeper image [--check \| --lock]`                                     | Writes a Dockerfile and a compose file for an [image](#image) of the manifest's tools.                                        |
| `cmake`         | `toolkeeper cmake [--prefix <text>]`                                       | Prints a [CMake](#cmake) fragment with a target per tool and per tier, and the path of each [provided tool](#provided-tools). |
| `make`          | `toolkeeper make [--prefix <text>]`                                        | Prints a [make](#make) fragment with a target per tool and per tier.                                                          |

### Options

The options of `run` alone are in its table.

| Option              | Commands                         | Description                                                                                                              |
| ------------------- | -------------------------------- | ------------------------------------------------------------------------------------------------------------------------ |
| `--help`, `-h`      | every command, or none           | Print the usage text; taken anywhere ahead of a `--`.                                                                    |
| `--manifest <file>` | every command                    | The manifest (default: `toolkeeper.toml` in the current directory).                                                      |
| `--root <dir>`      | every command                    | The project root (default: the manifest's directory).                                                                    |
| `--tier <name>`     | `run`, `list`, `files`, `doctor` | Select the tools in one tier (optional).                                                                                 |
| `--tool <name>`     | `run`, `list`, `files`, `doctor` | Select one tool; repeatable (optional).                                                                                  |
| `--staged`          | `run`, `files`                   | Give tools only the files staged for commit (optional).                                                                  |
| `--build-dir <dir>` | `run`, `doctor`                  | The build directory, for tools that need the compile database; `doctor` checks that it holds one, as a run would.        |
| `--prefix <text>`   | `cmake`, `make`                  | Target name prefix: letters, digits and `. _ + -`, not beginning with `-` or `.` (default: `check-`).                    |
| `--check`           | `image`                          | Write nothing; exit 1 when a file is missing or stale (optional).                                                        |
| `--lock`            | `image`                          | First ask the registries for the digest of each image the Dockerfile names and write the [lock file](#image) (optional). |
| `--image`           | `install-hooks`                  | The hooks run their tier in the tools image (optional).                                                                  |

Paths on the command line are taken from the directory toolkeeper is
started in. Paths in the manifest, such as a `run` of `./check.sh` or a
`config` file, are taken from the project root, where every tool runs.

`--tier` and `--tool` together select the tools that are in both. An option
is refused with a command whose result it does not change: `run --check`
and `image --tool x` are errors. So is any option but `--tool` given twice:
two tiers are two runs. The command comes first, and an option ahead of it
is refused.

---

## Exit Codes

| Code | Meaning                                                                                                                                                                                                                                                        |
| ---- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0    | No tool was unusable, and no tool whose `on_finding` is `fail` had findings.                                                                                                                                                                                   |
| 1    | A tool whose `on_finding` is `fail` had findings; or `image --check` found a stale file.                                                                                                                                                                       |
| 2    | A tool was unusable, `doctor` found one, or the command stopped: a wrong command line or manifest, a lock file that does not match the manifest, a staged file that also has unstaged changes, a path that is not UTF-8, or output toolkeeper could not write. |

A run in which every selected tool was `skipped` for want of matching
files exits 0, as a commit that stages none of the tools' files must. A
gate on the whole project names at least one tool that runs for the whole
project, or reads each tool's `result` in the [report](#reports).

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
tiers = ["nightly"]                  # not the hook's tier: a hook gives no build directory

[tool.upx]                           # provided to the build: in no tier, never run
version = "4.2"
```

The keys of a `[tool.<name>]` table:

| Key          | Meaning                                                                                             | Default                                                                |
| ------------ | --------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------- |
| `tiers`      | The tiers the tool runs in; each is in `[tiers]`.                                                   | No tiers: a plain `run` includes the tool, a named tier leaves it out. |
| `version`    | The wanted version, a prefix on a component boundary: `21` accepts `21.1.8`.                        | Any version.                                                           |
| `on_finding` | `fail` or `report`.                                                                                 | `fail`                                                                 |
| `config`     | A config file, passed with the tool's config flag where the catalogue gives one, and as `{config}`. | None.                                                                  |
| `args`       | Arguments added ahead of the file list.                                                             | None.                                                                  |
| `files`      | Globs of the files the tool is given, or, without `{files}`, is run for.                            | The catalogue's; none for a project tool.                              |
| `exclude`    | Globs of files this tool is not given.                                                              | None.                                                                  |
| `run`        | The command, executable first: a list, or one string split on whitespace.                           | The catalogue's; required for any other name.                          |
| `fix`        | The arguments that replace `run`'s under `--fix`, without the executable.                           | The catalogue's; else the tool has no fix mode.                        |
| `bin`        | The executable, in place of the catalogue's or of `run`'s first word.                               | The catalogue's, or `run`'s first word.                                |
| `needs`      | `"compile-db"`: the tool is unusable unless `--build-dir` holds the database.                       | The catalogue's.                                                       |
| `with`       | Packages the image installs beside a pip or node tool, such as its plugins.                         | None.                                                                  |

- A string `run` gets no shell quoting: give a list for an argument that
  holds a space, and `["sh", "-c", "..."]` for shell syntax.
- `{root}`, `{build_dir}` and `{config}` expand in `run`, `fix` and `args`.
  `{files}` is where the matched files go. A command without it, and every
  command of a tool without `files`, runs once, for the whole project;
  [Files and results](#files-and-results) says when. `args` go ahead of
  `{files}`, which a tool without `files` may hold to say where, and else
  at the end. A command that names `{build_dir}` is unusable in a run
  without `--build-dir`.
- A name in the [catalogue](#catalogue) needs only its tiers, and semgrep
  its `config` as well; any other name must give `run`. An unknown key, a
  tier not in `[tiers]`, a glob that does not parse, a `version` that is
  not numbers between dots and `with` on a tool that is neither pip nor
  node are errors. So is a `with` package that is empty, begins with `-`
  or holds a control character such as a line break.
- A catalogue name that gives its own `run` runs as written: its `files`,
  `fix` and `needs` are the manifest's alone, and `config` reaches it as
  `{config}` only. The catalogue still says how the image installs the
  tool and how its version is asked. The version is asked of the tool's own
  executable, which must be installed, and not of a program the command
  begins with: `python3 -m black` is asked as `black`.
- Tool and tier names become target names in CMake and make: letters,
  digits, `.`, `_`, `+` and `-`, at most 255 of them. `all`, `fix` and
  `doctor` are reserved, and a tool and a tier may not share a name.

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
  and go ahead of that `--`: `args = ["--locked"]`. It has no fix mode.
- `taplo` is the formatter, `taplo format`. A file it cannot parse is a
  finding; a key given twice is not, and is `check-toml`'s. It reads a
  `.taplo.toml` in the project root by itself; another file is named with
  `args = ["--config", "<file>"]`.
- `gitleaks` scans the project root as `.`, so a finding names its file
  from the root and an allowlist path in its config is written the same
  way: `^config\.toml$`. It reads every file there, those git ignores
  too, such as build output and fetched dependencies.
- `include-what-you-use` runs `iwyu_tool` on the files with the compile
  database, and with `--error`, so that a suggested change is a finding;
  `on_finding = "report"` makes it advice. Its `args` are `iwyu_tool`'s,
  such as `["-o", "clang"]`. Arguments for include-what-you-use itself
  follow a `--` after the files, which takes the manifest's own `run`
  with its `files` and `needs = "compile-db"`.

The built-in checks are named as the pre-commit-hooks they match. The first
two read text files, leaving alone a file with a NUL in its first 8,000
bytes; `check-merge-conflict` reads the working files while git is stopped
at a conflict; the others look at what git records.

| Check                     | Finding                                                                                                                                  | Fix mode                          |
| ------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------- |
| `trailing-whitespace`     | Spaces, tabs, vertical tabs, form feeds or stray carriage returns at the end of a line.                                                  | Removes them.                     |
| `mixed-line-ending`       | A file with both `\n` and `\r\n` endings.                                                                                                | The more frequent; `\n` on a tie. |
| `check-added-large-files` | A file the index adds that is over 500 KB in the working tree and as git stores it.                                                      | None.                             |
| `check-merge-conflict`    | A conflict marker at the start of a line, while a merge, a squashed merge, a rebase, a cherry-pick or a revert is stopped at a conflict. | None.                             |
| `check-symlinks`          | An indexed link that leads nowhere.                                                                                                      | None.                             |
| `forbid-submodules`       | A submodule in the index.                                                                                                                | None.                             |
| `forbid-new-submodules`   | A submodule the index adds.                                                                                                              | None.                             |

`check-symlinks` skips a link the working tree does not hold and passes a
link the system follows in one lookup. A link whose target is not there, or
whose own chain of links has no end (links that lead to each other, or more
in a row than the 40 Linux follows), is a finding. Any other refusal makes
the check unusable, with the path and the system's reason: a directory
without search permission, a path through a directory link that leads to
itself, or a target that is there but takes more than 40 links to reach
once the links in its directories are counted.

trivy, osv-scanner and semgrep each scan the whole project once, and use
the network when they run. A scanner that cannot reach it exits with a
status other than 0, so the result is `findings` and its own output says
why.

- `trivy` reads lock files and secrets in every file under the root, those
  git ignores too. It fetches its vulnerability database, 1.9 GB, when it
  holds none or a newer one is due; the image holds none, so each run in a
  new container fetches it. `args = ["--scanners", "secret"]` leaves the
  database out and needs no network. The default arguments need a trivy
  that knows `--skip-version-check`: 0.65.0 does, 0.58.1 does not.
- `osv-scanner` reads the lock files git does not ignore and asks
  `api.osv.dev` about their packages at every run. A project with no lock
  file is a status other than 0 too.
- `semgrep` reads the files git does not ignore with the rules `config`
  names: a rule file or directory in the project, which needs no network,
  or a set in semgrep's registry, fetched at every run. It has no default
  rules, so `[tool.semgrep]` without `config` fails at once.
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
- The variable is a cache entry, and an ordinary `set()` of the same name
  hides a cache entry from its scope and from each scope below. For a tool
  the manifest names, the fragment stops the configure step at such a
  variable, unless it holds the path the fragment found: remove the `set()`.
- `bin` names the executable, in place of the first of that name on the
  path.
- The make fragment carries no path. A recipe calls the tool by its name,
  which the image has on its path.

### Files and results

- The project's files are its tracked files plus untracked ones git does
  not ignore, so build output is skipped without a prune list; with
  `--staged`, the files the index adds, copies, modifies or renames, and
  those whose type it changes, as a link that became a file.
  `include` and `exclude` narrow them for every tool, and a tool's `files`
  and `exclude` choose among them by name.
- A command without `{files}` is given no file and runs once, in the
  project root. Where its tool has `files` it runs when at least one of
  them is in the run, which under `--staged` and at a commit is a staged
  one, and is `skipped` when none is; its row counts them and
  `toolkeeper files` lists them. A tool's `run` and `fix` are each read
  alone, so one may take the files and the other not. A catalogue tool
  that reads the whole project takes `files` for this:

  ```toml
  [tool.cargo-fmt]
  files = ["*.rs", "Cargo.toml"]       # at a commit: only when one is staged
  tiers = ["commit"]
  ```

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

Each tool of a run ends with one result:

| Result     | When                                                                                                                                                                                                                                                                                              |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `pass`     | The tool exited 0.                                                                                                                                                                                                                                                                                |
| `findings` | It exited with another status, and its `on_finding` is `fail`. The run exits 1.                                                                                                                                                                                                                   |
| `reported` | The same, and its `on_finding` is `report`.                                                                                                                                                                                                                                                       |
| `skipped`  | No file matched, so the tool was not looked for and need not be installed; or `--fix` was given and it has no fix mode; or it is a [provided tool](#provided-tools).                                                                                                                              |
| `unusable` | It is not installed or not executable, could not be started, was ended by a signal, reports no version or another one, lacks its compile database, names `{build_dir}` in a run without `--build-dir`, or is a built-in check that did not complete or was given `--` arguments. The run exits 2. |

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

A run that stops, as at a staged file with unstaged changes or a failure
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
- The tools read the working copy. When a staged file also has unstaged
  changes the hook stops and names the files: stage or stash the changes,
  then commit again. It stops in the same way after the tools have run
  when one of them has rewritten a staged file, as a formatter given as
  the check does: stage the files it names, then commit again.
  `run --staged --fix` goes ahead in both cases, since it writes the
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

`toolkeeper_init([MANIFEST <file>] [PREFIX <text>])` defines
`check-<tool>`, `check-<tier>`, `check-all`, `check-fix` and
`check-doctor`, each calling `toolkeeper` with the build directory, and
re-runs the configure step when the manifest changes. `MANIFEST` defaults
to `toolkeeper.toml` beside the top-level `CMakeLists.txt`. Any other
argument, and a keyword with no value or an empty one, is refused. The
executable is built by cargo into the project's build directory at
configure time, or `TOOLKEEPER_EXECUTABLE` names one.
`-DFETCHCONTENT_SOURCE_DIR_TOOLKEEPER=<dir>` uses a local checkout.

`v0.1.0` holds `toolkeeper_init()` alone. `toolkeeper_upx()`,
`toolkeeper_sanitizers()` and the [provided tools](#provided-tools) came
after it: for those, name a later revision in `GIT_TAG` or use a local
checkout, until a release holds them.

Called in a project that is built inside another, as a fetched dependency
is, `toolkeeper_init()` does nothing and says so: a build has the targets,
and the `TOOLKEEPER_<NAME>_EXECUTABLE` values, of the project it was
started for. `toolkeeper_upx()` and `toolkeeper_sanitizers()` act there as
anywhere.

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

`toolkeeper_upx(<target> [OUTPUT <file>] [ARGS <upx arguments>...])` packs
when the cache option `TOOLKEEPER_UPX` is on. It is off by default: packing
adds to every link, and a debugger finds no `main` in a packed executable.

- The executable is packed in place as the last step of its link, so what
  the build runs, tests and installs is the packed file. With
  `OUTPUT <file>` it is left as linked and the packed file is written
  there, from the current binary directory when the path is relative; the
  build's `clean` removes it and nothing installs it.
- `ARGS` go to UPX ahead of the file; without them UPX chooses the
  compression.
- UPX is the file the cache entry `TOOLKEEPER_UPX_EXECUTABLE` names, and
  the function looks for no other. The fragment sets that entry for a
  [provided](#provided-tools) `[tool.upx]`, so call `toolkeeper_init()`
  first; without `[tool.upx]`, pass `-DTOOLKEEPER_UPX_EXECUTABLE=<path>`.
  With packing on and the entry empty, configuring fails, and so it does
  where an ordinary variable of that name holds anything but the entry's
  value.
- A target that is not an executable the project builds is refused when
  configuring, with packing off too. What UPX refuses fails the build with
  UPX's message.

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

### Sanitizer builds

```cmake
toolkeeper_sanitizers()              # then the targets
```

`toolkeeper_sanitizers()` compiles and links every target made after the
call, in its directory and below, with the sanitizers the cache variable
`TOOLKEEPER_SANITIZER` lists. Empty, as it is by default, nothing is added:
the call stays in the project and each build directory chooses, with
`-DTOOLKEEPER_SANITIZER=address,undefined`.

- The names are the compiler's own, between commas or semicolons, and go
  to it as written: what it refuses fails the build in its words. The
  flags are `-fsanitize=<names>`, `-fno-sanitize-recover=all` and
  `-fno-omit-frame-pointer`, so a finding ends the process with a failure
  status and the test that meets it fails.
- Nothing else is set: optimization, debug information and runtime options
  such as `ASAN_OPTIONS` stay the project's. There is no form for named
  targets, since a sanitizer's runtime has to be in the whole program.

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

- The Dockerfile installs each catalogue tool by its recipe. Python tools
  share one virtual environment, installed ahead of the copied tools so
  that a new version of one of those leaves it in the build cache. Node
  tools are installed in a stage on the official node image, and the final
  image takes that stage's `node` and the packages, not npm. Rust tools
  bring the toolchain at the wanted version from the official rust image,
  about 600 MB, and not rustup. Called directly its tools read no
  `rust-toolchain.toml`, and no run fetches a toolchain or a component.
- A package is one word of its install command, quoted where a shell
  reads more than a name, so a `with` package such as `setuptools<81` or
  `black[d]` reaches its installer as written.
- All of that is under `/opt/toolkeeper`: `bin` holds toolkeeper and the
  executables copied from other images, and `python`, `node` and `rust`
  each have a `bin` of their own. The path names the four in one line,
  the same whatever the manifest holds. `bin` and the toolchain are ahead
  of the base image's entries, so the `cargo` and `rustfmt` toolkeeper
  [finds by name](#files-and-results) are the recipe's on a base image
  that holds its own too. The Python environment and node are behind
  them, so the base image's `python3`, `pip` and `node` stay its own.
- The distribution packages, a tool's own apt repository included, are
  installed by `/opt/toolkeeper/apt.sh`, which the image keeps.
- `[image] packages` names distribution packages the image installs beside
  the tools, for what the project's own commands call: `packages = ["make"]`
  when a tier is started through make inside the image. A name holds
  lowercase letters, digits, `+`, `-` and `.`, and carries no version.
- A tool copied from its image lands in `/opt/toolkeeper/bin` under the
  name of its executable, so a `bin` the manifest gives it is a file name
  of letters, digits and `. _ + -`, or `image` refuses the manifest. It
  refuses two copied tools under one name too, and one under the name
  `toolkeeper`, which is toolkeeper's own file there. Without a `version`
  a tool is copied from its image's tag `latest`.
- `[image] base`, `node` and `name` are each written as given into a line
  of a generated file, so each holds letters, digits and `. _ - / : @`
  only, and begins with a letter or digit.
- toolkeeper is built in a first stage with `cargo install --locked`, from
  `[image] toolkeeper_git` at `[image] toolkeeper_rev` (best a commit id,
  which cannot move), or else at the tag of the version that generated the
  file. A toolkeeper built from a revision later than `v0.1.0` still
  carries that version, and the tag lacks the catalogue tools and commands
  added since: give `toolkeeper_rev` there. Each is one quoted word of the build command and may hold no space,
  single quote or backslash, nor begin with `-`. A `TOOLKEEPER` build
  argument naming an image that holds `/toolkeeper` replaces that stage.
- The compose file has one service that builds the Dockerfile, mounts the
  project at `/work` and runs `toolkeeper` as `TOOLKEEPER_UID` and
  `TOOLKEEPER_GID`, so a fix writes files the caller owns. The
  Dockerfile's last instruction is `USER 1000:1000`, an ordinary user by
  number, which the service's user replaces; an image built `FROM` the
  tools image writes `USER root` before it installs anything.
- The service runs under docker's init (`init: true`), which passes a
  signal on to toolkeeper: an interrupt from the terminal, which goes to
  the process group of `docker compose run`, ends the run, and the
  container and every tool in it end with toolkeeper. A signal sent to the
  `docker` process alone can leave the container running; see
  [Limits](#limits).
- The compose file names its project `toolkeeper`. Without a name docker
  takes the directory's, and counts the containers of a compose file of
  the project's own in that directory as this one's orphans.
- `toolkeeper image --lock` also writes a lock file beside the manifest,
  under the manifest's name with the extension `lock` (`toolkeeper.lock`):
  a line per image the Dockerfile names, with the digest its registry gives
  that reference now. Those are the base, the images toolkeeper, the node
  tools and the Rust toolchain are installed in, and the image of each
  copied tool. The digests are asked through docker, which pulls nothing;
  for an image of several platforms the digest names the list of them. A
  project commits the file, and while it is there `image` and
  `image --check` write each reference with its digest
  (`ubuntu:24.04@sha256:...`) and need neither docker nor a network, so a
  build starts from the same images whatever a tag has come to name since.
  `image --lock` asks for every digest again, which is how a base image's
  updates are taken.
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
  compiles the project's dependencies, and a build script or a procedural
  macro among them is linked, which takes
  `packages = ["gcc", "libc6-dev"]`. A dependency that is not in the tree,
  where `cargo vendor` puts them, is fetched at every run, into a home
  directory that ends with the container; without a network the run ends as
  findings, with cargo's message. The include-what-you-use package of
  Ubuntu 24.04 brings clang and the C++ library's headers, so with
  `packages = ["cmake", "make"]` a database configured there with `clang++`
  serves it.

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
  or node package is held to a checksum. The image tag therefore says
  "same recipe", not "same bytes", and a `TOOLKEEPER` build argument
  gives a different image under the same tag.
- A toolkeeper built from a commit after a release carries that release's
  version until the next one, so the Dockerfile it writes builds toolkeeper
  from that release's tag, which lacks what was added since. Name the
  commit in `[image] toolkeeper_rev`, and in `GIT_TAG` where CMake fetches
  the repository.
- hadolint reports a node package without a version in the generated
  Dockerfile (DL3016): a project that lints that file gives each node tool
  a `version`, and each `with` package beside one its own.
- `image --lock` needs docker with its buildx plugin and every image in a
  registry that answers. An image that is only on the build machine, or
  a registry that refuses the request as Docker Hub does past its rate
  limit, stops it with docker's reason, and nothing is written.
- An apt recipe ignores a wanted version unless the package name carries
  it; `doctor` reports the mismatch. A [provided tool](#provided-tools)'s
  recipe asks apt for a package version that begins with the wanted one
  (`upx-ucl=4.2*`): the version is the base release's to choose, and the
  image build fails where it carries none. Debian 12 carries no `upx-ucl`
  package.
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
- A repository has one hook of each name, and one value of each
  `TOOLKEEPER_<NAME>_EXECUTABLE`. With several manifests the last
  `install-hooks`, and the last fragment included, replaces the one
  before without a message. A manifest includes no other.
- Git starts the `pre-commit` hook for `git commit` alone. A merge that
  git commits itself, `git rebase`, `git cherry-pick`, `git revert` and
  `git am` record their commits without it, and `git commit --amend`
  gives the hook only what differs from the commit it replaces.
- The hook reads the manifest of the tree being committed. On a branch
  that holds none it stops every commit and names the missing file.
- A check reads the working file and the commit records the index. A
  partly staged file is refused; two other differences are not seen. A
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
  or holds modified files, is refused as a file with unstaged changes.
- The oldest git toolkeeper has been run with is 2.34.
- toolkeeper is built in the image on Debian 11, so the base needs glibc
  2.31 or newer.
- The tools directory serves another image on the tools image's base
  only: the Python environment holds packages for the `python3` it was
  built with.
- The generated Dockerfile holds a here-document, which BuildKit reads.
  With BuildKit switched off (`DOCKER_BUILDKIT=0`) the build stops at
  that line.
- A Rust tool's version is asked of the `rustc` beside it, run in the
  directory toolkeeper was started from. Under rustup that is the toolchain
  a `rust-toolchain.toml` there selects.
- include-what-you-use passes over a file the compile database does not
  hold, with a warning that a passing run does not show. Its package
  carries no version: Ubuntu 24.04 gives 0.21.
- taplo's image holds the executable where the recipe looks from 0.10.0
  on; the image for 0.9.3 does not build.
- A serial tool's files must fit one command line; when they do not, the
  tool is unusable and the system's reason is shown.
- Files are chosen by name: a script without an extension is not given to
  the tools for its language. The large-file limit and the batch size are
  not settings.
- A tool's usage error is counted as findings.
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
- `toolkeeper_upx()` called with packing on from another directory than
  the one that creates the target, or with an alias, is stopped by CMake.
  With a multi-configuration generator every configuration is packed into
  the one `OUTPUT` unless that holds `$<CONFIG>`. Turning the option off
  leaves an earlier `OUTPUT` where it is.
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

Complete projects: [examples/cmake_demo](examples/cmake_demo) takes its
targets from the CMake fragment and has a sanitizer build in a tier, and
[examples/image_demo](examples/image_demo) takes its tools from an image;
run `toolkeeper image` there first.
[examples/edge/check.sh](examples/edge/check.sh) runs the edge cases.

---

## See Also

- [CONTRIBUTING.md](CONTRIBUTING.md) -- building, the gates, and the conventions a change follows.
- [CHANGELOG.md](CHANGELOG.md) -- release history.
- [SECURITY.md](SECURITY.md) -- how to report a vulnerability.
- [SUPPORT.md](SUPPORT.md) -- where questions, bugs and ideas go.
