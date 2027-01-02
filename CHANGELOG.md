# Changelog

All notable changes to toolkeeper are documented in this file. The format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) with the
project's own entry form, stated in
[CONTRIBUTING.md](CONTRIBUTING.md#changelog-entries), and the project adheres
to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) for the public
API stated in [CONTRIBUTING.md](CONTRIBUTING.md#versioning). While the major
version is 0, minor releases may contain breaking changes; each one is an
entry that begins with **Breaking:**.

## [Unreleased]

### Added

- `toolkeeper_init(NO_TARGETS)` and `toolkeeper cmake --no-targets`, which
  say where the tools are and define no target, for a project whose own
  entry calls toolkeeper for its checks.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper list --catalogue`, which prints the commands a project calls
  for each catalogue tool and for its compiler's flags, and reads no
  manifest.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper flags sanitizers`, a command that prints the flags of a
  sanitizer build for a C or C++ compiler, or for rustc with `--rust`;
  `toolkeeper_sanitizers()` calls it, and stops the configure step when the
  compiler links no program with them.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper command <tool>`, which prints the command line of a tool the
  build calls, such as ccache ahead of a compiler in a Makefile.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper ccache` and `toolkeeper sccache`, which print or zero the
  cache's statistics, and for ccache empty it; `sccache` is in the catalogue.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper clang-tidy`, which runs the manifest's clang-tidy on named
  sources with the compiler's arguments of the call, CUDA sources among
  them, for a build without a compile database.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `[image] full_only`, the tools left out of the tools image and installed
  in the Dockerfile's stage `full`, which the compose service
  `toolkeeper-full` runs; the action's `service` input chooses it.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `--on-finding <policy>` of `toolkeeper run` and `toolkeeper clang-tidy`,
  which makes the findings of one run fail it or only be reported, whatever
  the manifest says.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper sbom --output <file>`, which writes a CycloneDX bill of
  materials of the project with the manifest's Trivy.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `ruff` and `ruff-format` are in the catalogue.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `cargo-test`, `cargo-doc` and `cargo-audit` are in the catalogue.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- A Rust tool takes its version from the project's `rust-toolchain.toml`,
  and the image installs the components that file names.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `copy` in a tool's table, which runs a scanner that reads a directory
  whole on the project's files alone, or at a commit on the staged ones.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `dir` in a tool's table, the directory a tool that runs once runs in.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper_ccache()`, `toolkeeper_clang_tidy()` and
  `toolkeeper_clang_tidy_cuda()`, CMake functions that start the compiler
  through the manifest's ccache and run its clang-tidy beside each compile
  and on a target's CUDA sources.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper upx --unpack` and `--test`, which unpack a packed file and
  check that one unpacks whole.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper_coverage()` and `toolkeeper_coverage_report()`, CMake
  functions that build with Clang's coverage instrumentation and define a
  target that writes the report and, with `FLOORS`, fails on a figure under
  one; `llvm-cov` is in the catalogue.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper_doxygen()`, a CMake function that defines a documentation
  target from the manifest's Doxyfile: one set of pages, or with `PER` one
  for each library, linked to each other under an index page.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper doxygen` counts Doxygen's warnings, fails on them with
  `--warnings-as-errors`, and generates only what has changed or is gone.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper coverage --input`, which reads the figures of an LCOV file
  or of llvm-cov's summary, and `--floor`, `--group` and `--summary`, which
  hold figures to a least percentage, print them for each directory named
  and append them to a CI job summary.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper flags coverage`, which prints Clang's instrumentation flags,
  with `--profiles` those that have each program write one profile into
  that directory, and `toolkeeper coverage --clean`, which removes earlier
  runs' profiles.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `cargo-llvm-cov` is in the catalogue, and a run of it installs no missing
  component by itself.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper upx`, `toolkeeper doxygen` and `toolkeeper coverage`, the
  commands those functions run, for a build without CMake.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper cmake --package <dir>`, which writes the package
  `find_package(Toolkeeper)` reads; the image holds it.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- A stage `build` in the generated Dockerfile, the share: toolkeeper, its
  CMake package, the build's tools and an `apt.sh` for them, which an image
  that builds the project copies in place of the whole tools image.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `apt.sh` takes the names of tools and installs the distribution packages
  of those alone, for an image that calls only some of them.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `apt.sh` links `clang-format`, `clang-tidy` and `llvm-cov` in
  `/opt/toolkeeper/bin` to the numbered executables it installs, for editors
  and shells that ask for those names.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `run --verbose` prints what a tool given files prints when it passes as
  well, such as the warnings clang-tidy's configuration does not treat as
  errors.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper_upx()` packs shared and module libraries, and takes
  `CONFIGURATIONS`, `ALLOW_UNPACKED`, `REQUIRED` and an `OUTPUT` that
  holds `$<CONFIG>`.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper_sanitizers()` takes the sanitizers as arguments, and the
  short names `asan`, `tsan`, `ubsan`, `msan`, `lsan` and `rtsan`.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper image --lock` records the SHA-256 of each release archive the
  Dockerfile names, and the image build holds the archive to it.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `eslint`, `tsc`, `actionlint` and the built-in `end-of-file-fixer` in the
  catalogue. ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- The built-in checks take `--maxkb=<n>`, `--enforce-all`,
  `--assume-in-merge` and `--fix=lf` in `args`, as the hooks they are named
  for do. ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `--path <path>` of `toolkeeper run` and `toolkeeper files`, repeatable,
  which gives the tools only the files under a directory of the project, or
  one file.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `default_tiers`, the tiers of every tool that is run and names none
  itself; `tiers = []` keeps a tool out of them.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `--no-skip` of `toolkeeper run`, with which a selected tool that has no
  file to read is exit status 2, for a gate that must have checked
  something.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `optional` in a tool's table: a project command whose program is not
  installed is skipped, and the run says so, where it could only be written
  to pass.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))

### Changed

- **Breaking:** `toolkeeper run --fix` checks with each tool that has no
  fix mode, after the fixers, where it skipped it: one call fixes what can
  be fixed and exits 1 on what is left.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** The shell and Python tools are also given each executable
  file whose first line names their interpreter, such as a script without
  an extension, and markdownlint reads `*.markdown`. Give the tool `files`
  or `exclude` to leave one out.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** `cppcheck` is given every file in one process, which finds a
  class defined twice whatever `--jobs` is, and reads `*.c` and `*.tpp` files
  too. Set `files` to leave some out.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** `include-what-you-use` has findings for a file it could not
  read for its precompiled header, where it passed. Give `--build-dir` a
  build without precompiled headers. It reads the database's `*.c` files too.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** A Python tool whose environment lacks a `with` package is
  unusable, and `doctor` says so, where it ran without its plugin. Install
  the package beside the tool.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** The black check reads `*.pyi` files as well. Give
  `files = ["*.py"]` to leave them out.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** The image installs nothing for a tool whose `bin` is a path
  in the project, such as `node_modules/.bin/prettier`. Name the executable
  without a directory to have the image's.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** `config` on a catalogue tool that has no config flag, such
  as `shellcheck` or `upx`, is refused, where it did nothing. Name the file
  in `args`.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** A Rust tool's `version` that disagrees with the project's
  `rust-toolchain.toml` is refused. Leave `version` out.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** The clang-tidy check no longer passes
  `--warnings-as-errors=*`: it fails on what the project's configuration
  treats as an error, as the build's own clang-tidy does. Give
  `args = ["--warnings-as-errors=*"]` to fail on every warning.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** A tool that needs the compile database is given, of its
  files, those the database holds. It is skipped when the database holds
  none of them, and unusable with one that holds no file of the project.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** With `OUTPUT`, `toolkeeper_upx()` packs a copy the build
  keeps up to date, by the target `<target>-upx` of `all`, where the copy
  was written at each link. Write `OUTPUT` as a path, with `$<CONFIG>` and
  no other generator expression, and build `<target>-upx` for the copy.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** `toolkeeper_upx()` packs with the manifest's UPX and no
  other, in every build: the `TOOLKEEPER_UPX` option and the
  `-DTOOLKEEPER_UPX_EXECUTABLE=<path>` override are gone. Name UPX in the
  manifest, and give `CONFIGURATIONS` to pack in some builds only.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** Where the manifest's UPX is not usable `toolkeeper_upx()`
  packs nothing and says so, where the configure step stopped. Give
  `REQUIRED` to stop it.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** The image takes UPX from its release archive, not from the
  distribution's `upx-ucl` package, and `image` refuses a `[tool.upx]`
  without a `version`. Give the version of a UPX release, such as `5.1.0`.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** The tools image installs the distribution package of no
  tool that needs the project's build (doxygen, ccache, llvm-cov,
  clang-tidy, include-what-you-use): the share's `apt.sh` installs it, in
  the image that builds the project.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- **Breaking:** `toolkeeper cmake` refuses a manifest whose `args` or
  `config` path for clang-tidy, ccache, doxygen, llvm-cov or upx would not
  each stay one word of a CMake list: a semicolon or line break, more of
  one square bracket than of the other, or a backslash at the end.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- A refused command line says what to do instead: the commands an option
  belongs to, or the calls for a tool that is no command.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper doctor` asks the tools their versions at the same time, and
  not one after another.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- In the generated image a new version of one tool runs no other kind of
  tool's installer again, and the large directories come ahead of the
  single executables.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- The clang-tidy check reads C sources, `*.c`, as well.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `[tool.semgrep]` takes `--metrics` in its `args`, which
  `config = "auto"` needs; the usage reports stay off without it.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `cmake-format` lays out a call of the CMake module's functions by its
  keywords: run `--fix` once where a project declared none of them.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper run --staged` and the commit hook set the unstaged changes
  aside while the tools run and put them back after, where they refused a
  partly staged file: a commit of part of a file is checked as it is staged.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `toolkeeper install-hooks` replaces the hook that pre-commit generates,
  where it stopped at it, and writes no hook when it cannot write each.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- The image hook runs in a linked worktree, where it stopped. Run
  `toolkeeper install-hooks --image` again.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- The CMake module is `Toolkeeper.cmake` and one file beside it for each
  tool a build calls, which it includes: a project that copied the one
  file copies the `cmake` directory.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))

- `toolkeeper image`: the compose service is on docker's default bridge,
  so a run makes no network, and a host with no address range left for one
  more can run a check. Write the files again.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))

### Fixed

- `run --jobs` bounds black and flake8, which each started a process for
  every core in every batch. Give a `jobs` setting of flake8's in `args`.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- An executable the generated image copies from a published image belongs
  to root and is writable by root alone, whatever its own image gives it.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `-p` given to `clippy` checks the package it names, where the whole
  workspace was checked.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- `files` on `clippy` says when it runs, as for any tool that reads the
  whole project, where the files were passed to cargo and refused.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))
- The configure step warns of a missing compile database only where the
  project leaves `CMAKE_EXPORT_COMPILE_COMMANDS` unset, where it also warned
  a project that sets it after `toolkeeper_init()`.
  ([#3](https://github.com/apexedgesystems/toolkeeper/pull/3))

## [0.2.0] - 2026-12-29

### Added

- A tool with `files` whose command holds no `{files}` runs once for the
  whole project when a file that matches is in the run, and is skipped when
  none is. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `action.yml`, a GitHub action that runs a tier in the project's tools
  image and writes the job summary.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `clippy`, `taplo` and `include-what-you-use` in the catalogue, with
  default arguments and image recipes; taplo has a fix mode.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `trivy`, `osv-scanner` and `semgrep` in the catalogue, failing on a
  finding by default. `semgrep` needs a `config` that names its rules.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper_sanitizers()`, a CMake function that builds a project with the
  sanitizers the `TOOLKEEPER_SANITIZER` cache variable names.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper_upx(<target>)`, a CMake function that packs an executable with
  UPX after each link when the `TOOLKEEPER_UPX` option is on.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `upx`, `doxygen` and `ccache` in the catalogue as provided tools, which
  the image installs, `doctor` reports and no tier runs; `toolkeeper cmake`
  sets `TOOLKEEPER_<NAME>_EXECUTABLE` to the path of each.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image --lock`, which writes `toolkeeper.lock` with the digest
  of each image the generated Dockerfile names; `image` and `image --check`
  then hold each image to it.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `/opt/toolkeeper/apt.sh` in the image, which installs its distribution
  packages, so another image on the same base takes every tool with one
  `COPY` of `/opt/toolkeeper`, that script and one `PATH` line.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))

### Changed

- **Breaking:** `toolkeeper run`: a tool whose command names `{build_dir}`
  is `unusable` in a run without `--build-dir`. Pass `--build-dir`.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** `toolkeeper_init()` refuses an argument it does not know,
  and a `MANIFEST` or `PREFIX` with no value or an empty one. Correct the
  call. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** `toolkeeper make` and `cmake` refuse a `--prefix` that
  begins with `.`. Begin the prefix with a letter or a digit.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** An option given twice is refused, `--tool` aside. Give each
  option once, and run once for each tier.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** `gitleaks` scans the project root as `.`, so a finding names
  its file from the root. Write an allowlist path in its config from the
  root too: `^config\.toml$`.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** `toolkeeper image` refuses a copied tool whose executable
  name is not a file name of letters, digits and `. _ + -`. Give `bin` a
  file name. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** `toolkeeper image` refuses two copied tools under one
  executable name, and one under the name `toolkeeper`. Give each its own
  `bin`. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** `[image] base`, `node` and `name` hold letters, digits and
  `. _ - / : @` only, and begin with a letter or digit. Give the reference
  alone. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** A `with` package that is empty, begins with `-` or holds a
  control character is refused when the manifest is read. Name packages
  only. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** A tool's `version` that is not numbers between dots, such as
  `v21`, is refused when the manifest is read. Give the number alone.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** A manifest tool that gives its own `run` under one of the
  nine names new to the catalogue (`clippy`, `taplo`,
  `include-what-you-use`, `trivy`, `osv-scanner`, `semgrep`, `upx`,
  `doxygen`, `ccache`) is a catalogue tool, which the image installs. Run
  `toolkeeper image` again, or rename the tool to keep it a project command.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** A tool that gives its own `run` under a catalogue name runs
  as written, without the catalogue's `files`, `fix`, config flag or
  `needs`. Give the tool its own `files`.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** The generated Dockerfile ends with `USER 1000:1000`, so the
  image runs as an ordinary user where no user is named. An image built
  `FROM` it writes `USER root` before it installs anything.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- **Breaking:** `toolkeeper image`: every tool that is not a distribution
  package, toolkeeper among them, is in `bin`, `python`, `node` or `rust`
  under `/opt/toolkeeper`, and the Dockerfile needs BuildKit. Copy
  `/opt/toolkeeper`, reach a tool through the image's `PATH`, and write
  again a hook that `install-hooks` wrote inside the image.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image`: a new version of a copied tool alone does not install
  the Python packages again. Run `toolkeeper image` again.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- The built-in checks, and a commit with nothing staged, take less time in a
  repository of many files.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image`: the Dockerfile does not list the project's own
  commands, so adding or renaming one leaves the image tag as it was. Every
  tag changes once.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image`: the compose file names its project `toolkeeper`, so a
  run beside a project's own compose file does not report that project's
  containers as orphans. Run `toolkeeper image` again.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run --fix` prints a tool's output once that tool and those
  named before it have ended.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))

### Fixed

- **Breaking:** `toolkeeper doctor` and `run` ask a catalogue tool with a
  `run` of its own its version through the tool's executable, not through
  the first word of that command. Install the tool's executable: without it
  the command does not run.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run --report` and `--summary`: a run that stops, as at a
  staged file with unstaged changes, writes both files with exit code 2, the
  reason in the report's new `stopped` field and in the summary's heading.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper_init()` called in a project that is built inside another, as a
  fetched dependency is, defines nothing and says so. Call it in the
  top-level project.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run --summary`: the count of further lines holds every line a
  whole-project tool printed, past 1 MiB of output too.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run` and `doctor`: a process a tool leaves running with its
  output open holds the run for about half a second after the tool has
  ended, not until that process ends.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run` where the system grants no further thread, as under a
  container's process limit, runs the tools on the threads it has.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- A `--root` that is a file, or a directory without search permission, is
  refused by name before any tool starts.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `--help` or `-h` after a command prints the usage text, and an option
  ahead of the command is told that the command comes first.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image`: a copied tool without a version is named with the tag
  `latest`, which hadolint accepts. Run `toolkeeper image` again, and
  `toolkeeper image --lock` where a lock file names such a tool.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image`: an interrupt from the terminal of `docker compose run`
  stops the run in the container. Run `toolkeeper image` again.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- The image hook stops when the caller's user and group ids cannot be read.
  Run `toolkeeper install-hooks --image` again.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run`: a batch holds at most 128 KiB of paths, so a tool given
  many files with long paths stays within the system's argument limit.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper install-hooks`: two installs at once both succeed, and neither
  leaves a hook written in part.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run`: a tool that a signal ended, as the system does to a
  process out of memory, is `unusable` and the run exits 2, whatever its
  `on_finding`. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- A tool or tier name of more than 255 characters is refused.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image`: a catalogue tool with a `run` of its own is copied
  into the image under its own name, not under the first word of that
  command. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `trailing-whitespace` and `mixed-line-ending` read no more than a binary
  file's first 8,000 bytes.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `check-added-large-files` judges an added file by the size the index
  stores, so a large file that a clean filter stores as a pointer, as Git
  LFS does, is no finding.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `check-merge-conflict` finds the markers of a cherry-pick, a revert, a
  squashed merge and a rebase that applies patches, as it does those of a
  merge. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image`: an `[image] toolkeeper_git` or `toolkeeper_rev` that
  begins with `-` is refused.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run --summary`: a reason with a line break stays on its row of
  the table, a tool's output that holds a code fence stays inside the code
  block, and a line is cut at 6.4 KiB.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run --staged` and `files --staged` where git finds no
  repository, or refuses the one it finds, stop with git's reason.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run --staged` and the commit hook give the tools a staged file
  that replaces a symlink or a submodule of the same name.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper run --staged` and the commit hook stop with exit code 2 when a
  tool has rewritten a staged file during the run, and name the files to
  stage. ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper_init(MANIFEST <file>)`: a relative path is taken from the
  directory of the calling `CMakeLists.txt`.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper make`: a tool's target does not read `ARGS` when none is
  given, so `make --warn-undefined-variables` has nothing to report.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper <word>` names a word that is no command as an unknown command
  before it reads the manifest.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image` keeps a `with` package or a version that holds more
  than a plain name, such as `setuptools<81`, `black[d]` or `black==24.*`,
  as written in the image's install commands. Run `toolkeeper image` again.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- A tool name the catalogue does not hold is reported with the version of
  the toolkeeper that was asked, since a newer one may hold it.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))
- `toolkeeper image`: building the generated Dockerfile prints no warning
  from cargo about the directory toolkeeper is installed in.
  ([#1](https://github.com/apexedgesystems/toolkeeper/pull/1))

## [0.1.0] - 2026-12-25

### Added

- `toolkeeper.toml`, one manifest that names a project's check tools, the
  version of each, the files each reads and the tiers each runs in, over a
  built-in catalogue of 29 tools.
- `toolkeeper run`, which runs one tool, several, or a tier, with `--fix`,
  `--staged`, extra arguments for a single tool after `--`, a JSON report
  (`--report`) and a Markdown summary (`--summary`).
- `toolkeeper list`, `files` and `doctor`, which show the selected tools,
  the files each is given, and whether each is installed at the wanted
  version.
- `toolkeeper install-hooks` and `remove-hooks`, which write git hooks that
  run a tier; with `--image` the hook runs in the tools image.
- `toolkeeper image`, which writes a Dockerfile and a compose file for an
  image that installs the manifest's tools, at the wanted version where the
  tool's source can pin one, the distribution packages the manifest names,
  and toolkeeper built from its repository at a chosen revision; `--check`
  fails when they are stale.
- `toolkeeper cmake` and `toolkeeper make`, which write a fragment with a
  target per tool and per tier, and a `toolkeeper_init()` CMake function
  for projects that fetch this repository.
- Built-in checks that need no tool installed: `trailing-whitespace`,
  `mixed-line-ending`, `check-added-large-files`, `check-merge-conflict`,
  `check-symlinks`, `forbid-submodules` and `forbid-new-submodules`.

[Unreleased]: https://github.com/apexedgesystems/toolkeeper/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/apexedgesystems/toolkeeper/releases/tag/v0.2.0
[0.1.0]: https://github.com/apexedgesystems/toolkeeper/releases/tag/v0.1.0
