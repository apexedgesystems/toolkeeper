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

- A tool with `files` whose command holds no `{files}` runs once, for the
  whole project, when a file that matches is in the run, and is skipped
  when none is: `cargo-fmt` with `files = ["*.rs"]` runs at a commit that
  stages a Rust file. Such a manifest was refused.
- `action.yml`, a GitHub action whose step runs the tier its `tier` input
  names in the project's tools image and writes the job summary.
- `clippy`, `taplo` and `include-what-you-use` in the catalogue, each with
  its default arguments and its recipe for the image; taplo has a fix
  mode.
- `trivy`, `osv-scanner` and `semgrep` in the catalogue, with default
  arguments that fail on a finding and a recipe for the image. `semgrep`
  needs a `config` that names its rules.
- `toolkeeper_sanitizers()`, a CMake function that builds a project with
  the sanitizers the `TOOLKEEPER_SANITIZER` cache variable names, so that a
  finding fails the test that meets it.
- `toolkeeper_upx(<target>)`, a CMake function that packs an executable
  with UPX after each link when the `TOOLKEEPER_UPX` option is on, in place
  or into the file `OUTPUT` names.
- `toolkeeper cmake` sets the cache variable `TOOLKEEPER_<NAME>_EXECUTABLE`
  to the path of each provided tool that is installed at the wanted version.
- `upx`, `doxygen` and `ccache` in the catalogue as provided tools, which a
  build calls and no tier runs: the image installs them at the wanted
  version, `doctor` reports them, `list` shows them as `provided`, and `run`
  skips them.
- `toolkeeper image --lock`, which writes `toolkeeper.lock` with the digest
  of each image the generated Dockerfile names; while that file is there,
  `image` and `image --check` write each image with its digest and stop
  when it does not match the manifest.
- `toolkeeper image`: the image keeps `/opt/toolkeeper/apt.sh`, which
  installs its distribution packages, so another image on the same base
  takes every tool with one `COPY` of `/opt/toolkeeper`, that script and
  one `PATH` line.

### Changed

- **Breaking:** `toolkeeper run`: a tool whose command names `{build_dir}`
  is `unusable` in a run without `--build-dir`; the placeholder became
  nothing there, so `{build_dir}/x` was `/x`. Pass `--build-dir`.
- **Breaking:** `toolkeeper_init()` refuses an argument it does not know
  and a `MANIFEST` or `PREFIX` without a value; it configured with the
  default in their place. Correct the call.
- **Breaking:** `toolkeeper make` and `cmake` refuse a `--prefix` that
  begins with `.`; with `--prefix .` a tool named `PHONY` or `DEFAULT` was
  written as make's own `.PHONY:` or `.DEFAULT:` with a recipe. Begin the
  prefix with a letter or a digit.
- **Breaking:** an option given twice is refused, `--tool` aside; the first
  value was dropped without a message, so `run --tier a --tier b` ran tier
  `b` alone and passed. Give each option once, and run once for each tier.
- **Breaking:** `gitleaks` scans the project root as `.` and no longer by
  its absolute path, so a finding names its file from the root. Write an
  allowlist path in its config from the root too: `^config\.toml$`.
- **Breaking:** `toolkeeper image` refuses a tool copied from its image
  whose executable name is not a file name of letters, digits and
  `. _ + -`; the name was written into the Dockerfile's `COPY` line as
  given, where `..` left the tools directory and a space or a line break
  added words or instructions. Give `bin` a file name.
- **Breaking:** `[image] base`, `node` and `name` hold letters, digits and
  `. _ - / : @` only, and begin with a letter or digit; `toolkeeper image`
  wrote any other text into the Dockerfile or the compose file, where a
  space or a line break added words, instructions or keys. Give the
  reference alone.
- **Breaking:** a `with` package that is empty, begins with `-` or holds a
  control character is refused when the manifest is read; `toolkeeper image`
  wrote it into the install command, where a line break added a Dockerfile
  instruction and a leading `-` was the installer's option. Name packages
  only.
- **Breaking:** a tool's `version` that is not numbers between dots, such
  as `v21`, is refused when the manifest is read; no installed tool matched
  one, and the image's install commands took it as written. Give the number
  alone.
- **Breaking:** a manifest tool that gives its own `run` under one of the
  nine names new to the catalogue (`clippy`, `taplo`, `include-what-you-use`,
  `trivy`, `osv-scanner`, `semgrep`, `upx`, `doxygen`, `ccache`) is a
  catalogue tool, which the image installs. Run `toolkeeper image` again,
  or rename the tool to keep it a project command.
- **Breaking:** a tool that gives its own `run` under a catalogue name runs
  as written, with no `files`, `fix`, config flag or `needs` of the
  catalogue's; it took them before. Give the tool its own `files`.
- **Breaking:** the generated Dockerfile ends with `USER 1000:1000`, so the
  image runs as an ordinary user where no user is named. An image built
  `FROM` it writes `USER root` before it installs anything.
- **Breaking:** `toolkeeper image`: every tool that is not a distribution
  package, toolkeeper among them, is in `bin`, `python`, `node` or `rust`
  under `/opt/toolkeeper`, and none in `/usr/local/bin`, `/opt/node` or
  `/opt/rust`; the Python environment was `/opt/toolkeeper` itself. Reach a
  tool through the image's `PATH`, and build with BuildKit, which reads
  the Dockerfile's here-document. An image that copied the tools from the
  old paths copies `/opt/toolkeeper`, and a hook that `install-hooks` wrote
  inside the image names toolkeeper at its old path: write it again.
- `toolkeeper image`: the Python packages are installed ahead of the
  copied tools, so a new version of a copied tool no longer installs them
  all again. Run `toolkeeper image` again.
- The built-in checks take less time at a commit in a repository of many
  files.
- A commit with nothing staged, as `git commit --amend` of the message
  alone, takes less time in a repository of many files.
- `toolkeeper image`: the Dockerfile no longer lists the project's own
  commands in a comment, so adding or renaming one leaves the image tag as
  it was. Every tag changes once.
- `toolkeeper image`: the compose file names its project `toolkeeper`.
  Docker named it after the file's directory, so beside a project's own
  compose file a run in the tools image reported that project's containers
  as orphans. Run `toolkeeper image` again.
- `toolkeeper run --fix` prints a tool's output once that tool and those
  named before it have ended; it waited for the last fixer.

### Fixed

- **Breaking:** `toolkeeper doctor` and `run`: a catalogue tool with a
  `run` of its own is asked its version through its own executable, not
  through the first word of that command; a command that began with
  `python3` or a shell gave that program's version, or none. Install the
  tool's executable: without it the command no longer runs.
- `toolkeeper run --report` and `--summary`: a run that stops, as at a
  staged file with unstaged changes, writes both files with exit code 2 and
  the reason; the report of an earlier run stayed as it was, and could say
  `"exit_code": 0`.
- `toolkeeper_init()` called in a project that is built inside another, as
  a fetched dependency is, defines nothing and says so; it read the
  top-level project's manifest, and failed the configure where that project
  had none or had called it too. Call it in the top-level project.
- `toolkeeper run --summary`: the count of further lines holds every line
  a whole-project tool printed; past 1 MiB of output it left the rest out.
- `toolkeeper run` and `doctor`: a process a tool leaves running with its
  output open, such as a server started in the background, holds the run
  for about half a second after the tool has ended, and no longer until
  that process ends. What it writes later is not read, and the write fails.
- `toolkeeper run` where the system grants no further thread, as under a
  container's process limit, runs the tools on the threads it has; it
  ended with a panic and exit 101.
- A `--root` that is a file, or a directory without search permission, is
  refused by name before any tool starts; a run of whole-project tools
  called each one unusable with the system's reason.
- `--help` or `-h` after a command, anywhere ahead of a `--`, prints the
  usage text; it was refused as an unknown option. An option ahead of the
  command is told that the command comes first.
- `toolkeeper image`: a copied tool without a version is named with the
  tag `latest`, which its reference already meant; hadolint took the
  reference without a tag for a stage the Dockerfile lacks. Run
  `toolkeeper image` again, and `toolkeeper image --lock` where a lock
  file names such a tool.
- `toolkeeper image`: the compose service runs under docker's init, so an
  interrupted `docker compose run` stops the run in the container; it went
  on to its end, under `--fix` still writing the project. Run
  `toolkeeper image` again.
- `apt.sh` leaves a tool's repository that the image names already as it
  is. It added the repository a second time under its own key, and apt
  then read no source at all: an image that installs its compiler from
  that repository could not take the tools by the copy recipe.
- `toolkeeper run`: a batch holds at most 128 KiB of paths, so a tool given
  many files with long paths is no longer unusable with the system's
  `Argument list too long`.
- `toolkeeper install-hooks`: each script is moved into place whole, so
  one of two installs at once no longer stops at a hook it takes for
  someone else's.
- `toolkeeper run`: a tool that a signal ended, as the system does to a
  process out of memory, is `unusable` and the run exits 2; it was counted
  as findings, which `on_finding = "report"` let pass with exit 0.
- A tool or tier name of more than 255 characters is refused; `run`,
  `list` and `doctor` ended without a result on one of more than 65,535.
- `toolkeeper image`: a catalogue tool with a `run` of its own is copied
  into the image under its own name; one whose command begins with a shell
  was copied over the name `sh`, ahead of the image's shell on the path.
- `trailing-whitespace` and `mixed-line-ending` read a binary file's
  first 8,000 bytes and no more; a binary file larger than memory made
  both unusable.
- `check-added-large-files` judges an added file by the size the index
  stores, so a large file that a clean filter stores as a pointer, as Git
  LFS does, is no finding; it was measured as the working tree holds it.
- `check-merge-conflict` finds the markers of a cherry-pick and of a revert
  that stopped on a conflict, as it does those of a merge; they passed.
- `toolkeeper image`: an `[image] toolkeeper_git` or `toolkeeper_rev` that
  begins with `-` is refused; cargo read it as an option of its own, and
  the image build stopped there.
- `toolkeeper run --summary`: a line break in the reason a tool is
  unusable no longer ends its row of the table.
- `toolkeeper run --summary`: a failing tool's output that holds a code
  fence stays inside the summary's code block; a line of four backticks
  ended the block, and the lines after it were read as Markdown.
- `toolkeeper run --staged` and `files --staged` where git finds no
  repository, or refuses the one it finds, stop with git's reason; they
  printed the usage text of `git diff`, over a hundred lines.
- `toolkeeper run --staged` and the commit hook give the tools a staged
  file that replaces a symlink or a submodule of the same name; it was
  committed unchecked.
- `toolkeeper run --staged` and the commit hook stop with exit code 2
  when a tool has rewritten a staged file during the run, and name the
  files to stage; the hook passed, and the commit recorded the file as it
  was staged, without what the tool wrote.
- `toolkeeper_init(MANIFEST <file>)`: a relative path is taken from the
  directory of the calling `CMakeLists.txt`, not from the one cmake was
  started in.
- `toolkeeper make`: a tool's target no longer reads `ARGS` when none is
  given, so `make --warn-undefined-variables` has nothing to report.
- `toolkeeper <word>` names a word that is no command as an unknown
  command before it reads the manifest; it reported a missing manifest, or
  an option that does not apply, instead.
- `toolkeeper image`: a `with` package or a version that holds more than a
  plain name, such as `setuptools<81`, `black[d]` or `black==24.*`, is one
  quoted word of the install command; unquoted, the shell read `<81` as a
  file to open and the build failed, and gave the installer the name of a
  file that `24.*` matched. Run `toolkeeper image` again.
- `toolkeeper run --summary`: a line of a failing tool's output is cut at
  6.4 KiB, so one long line no longer makes a summary of megabytes.
- A tool name the catalogue does not hold is reported with the version of
  the toolkeeper that was asked, since a newer one may hold it.
- `toolkeeper image`: the stage that builds toolkeeper installs it into a
  directory on the path, so the image build no longer prints cargo's
  warning about one that is not.

## [0.1.0] - 2026-12-20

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

[Unreleased]: https://github.com/apexedgesystems/toolkeeper/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/apexedgesystems/toolkeeper/releases/tag/v0.1.0
