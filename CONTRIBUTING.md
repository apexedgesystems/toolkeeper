# Contributing to toolkeeper

How to build, test and change toolkeeper, and the conventions a
contribution follows.

---

## Table of Contents

1. [Ways to Contribute](#1-ways-to-contribute)
2. [Development Environment](#2-development-environment)
3. [Build and Test](#3-build-and-test)
4. [Quality Gates](#4-quality-gates)
5. [Conventions](#5-conventions)
6. [Review and Merge](#6-review-and-merge)
7. [Releases](#7-releases)

---

## 1. Ways to Contribute

- **A question, a bug or an idea**: use the issue forms; [SUPPORT.md](SUPPORT.md)
  says which one.
- **A vulnerability**: privately, as [SECURITY.md](SECURITY.md) describes.
- **A change**: open a pull request against `main`. For anything larger
  than a fix, open an issue first so the design is agreed before the work.
- **A new catalogue tool**: an entry in
  [catalogue.toml](crates/toolkeeper/src/catalogue.toml) says how the tool
  is run, which files it reads and how an image gets it. State in the pull
  request what you ran the entry against.

---

## 2. Development Environment

- Rust, at the version [rust-toolchain.toml](rust-toolchain.toml) pins.
  rustup installs it on the first `cargo` command.
- git, Bash, Python 3, GNU make, Ninja, and CMake 3.24 or newer with a C
  and a C++ compiler, for the edge cases in the `build` tier, run as an
  ordinary user and not as root. The C compiler needs its
  UndefinedBehaviorSanitizer runtime: the cases build through the sanitizer
  helper.
- Docker with the compose plugin, only for the format tier, the share tier
  and work on image generation.

---

## 3. Build and Test

```bash
cargo build --release --locked                # target/release/toolkeeper
target/release/toolkeeper run --tier build    # clippy, tests, docs, edge cases
```

toolkeeper checks itself with its own manifest,
[toolkeeper.toml](toolkeeper.toml). The `format` tier runs the document and
shell tools from the tools image, given the toolkeeper just built rather
than the one the image would build from the repository:

```bash
docker build -f dist.Dockerfile -t toolkeeper:dev .
export TOOLKEEPER_UID=$(id -u) TOOLKEEPER_GID=$(id -g)
docker compose -f docker/docker-compose.toolkeeper.yml build --build-arg TOOLKEEPER=toolkeeper:dev
docker compose -f docker/docker-compose.toolkeeper.yml run --rm toolkeeper run --tier format
```

The manifest also names a `commit` tier for a `pre-commit` hook, the same
tools on the staged files. `toolkeeper install-hooks` installs it where
the tools are on the host, and the same command run in the image with
`--image` where they are not.

The edge cases in [examples/edge/check.sh](examples/edge/check.sh) make a
new git repository per case and need no check tool installed, only the
programs of section 2. Its sections, each under a `# --- ... ---` heading,
run beside one another, each as a script of its own in its own directory, so
a section shares no file, variable or function with another. The script
clears git's environment before it touches a repository, so it is safe to
start from a git hook: each section is started with the environment of a
calling repository, whose index and staged content must be the same bytes
afterwards. Each section also runs with a toolkeeper that fails every call,
and must then have a row that fails. A change to behavior adds a case; a
case is worth having only once it has been seen to fail without the change.

The `build` tier starts the script, and so does
`bash examples/edge/check.sh "$PWD/target/release/toolkeeper" <new directory>`
on its own; its last line counts the rows that passed and failed, and it
exits 1 when any failed. A third argument, such as `upx`, runs only the
sections whose heading holds that text. To stop a run, signal its process id:
another checkout's run has the same command line, which `pkill -f` would
match too. A row is one call of `expect`. Most assert what
toolkeeper does. A row whose label begins `setup:` checks the conditions
a case rests on, such as that the system refuses a chain of links, and
nothing toolkeeper does; it fails the run as any other row does. The tier
starts the script a second time with `CMAKE_GENERATOR=Ninja`, which runs the
sections that configure or build with CMake, so their projects are built by
each of the two generators.

The `share` tier builds [examples/build_demo](examples/build_demo) the way
a project is built: it generates that example's Dockerfile, builds the
share from it, builds the example's own image, which copies the share, and
there configures, builds and tests the example and checks what each tool
its build called did. It needs docker, the network, and the image
`toolkeeper:dev` of the first command above. A change to a CMake function,
to a command it runs or to the share is run through it.

---

## 4. Quality Gates

Every pull request runs four jobs. Each has a local command.

| CI job                                      | Runs                                                              | Locally                                                                                                  |
| ------------------------------------------- | ----------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| Clippy, tests, docs and edge cases          | The `build` tier                                                  | `target/release/toolkeeper run --tier build`                                                             |
| Format and lint (tools image)               | `image --check`, then the `format` tier in image, with no network | `target/release/toolkeeper image --check`; the compose commands of section 3                             |
| Dependency advisories                       | The `audit` tier: `cargo audit` on `Cargo.lock`                   | `cargo install --locked cargo-audit@0.23.0`, then `target/release/toolkeeper run --tier audit`           |
| Build example (image that copies the share) | The `share` tier: the build example, built in its own image       | `docker build -f dist.Dockerfile -t toolkeeper:dev .`, then `target/release/toolkeeper run --tier share` |

---

## 5. Conventions

### Versioning

toolkeeper follows
[Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html) without
changes. The major version is 0, the initial development phase in which the
specification lets anything change: a minor release may contain breaking
changes, and every one is marked in the changelog.

The public API that a breaking change is measured against is what a project
using a release depends on:

- the keys of `toolkeeper.toml`, and the names of the catalogue's tools;
- the commands, options and exit codes of the `toolkeeper` executable;
- the JSON report, versioned by its `schema` field;
- the names of the generated files, the lock file among them, of the
  targets in the CMake and make fragments, and of the variables those
  fragments read;
- the functions of the CMake module, which the README's CMake section
  lists, the package `find_package(Toolkeeper)` reads, and the cache
  variables the functions and the fragment read or set:
  `TOOLKEEPER_EXECUTABLE`, `TOOLKEEPER_SANITIZER` and
  `TOOLKEEPER_<NAME>_EXECUTABLE`;
- the generated image's tools directory `/opt/toolkeeper`, with its
  `apt.sh`, its CMake package under `lib/cmake/Toolkeeper` and the four
  directories its path line names, which another image copies, runs and
  names, and the generated Dockerfile's stages `build`, which holds the
  part of that directory a build calls, and `full`;
- the generated compose file's services `toolkeeper` and
  `toolkeeper-full`, their `/work` mount, and the variables they and the
  Dockerfile read: `TOOLKEEPER_IMAGE`,
  `TOOLKEEPER_UID`, `TOOLKEEPER_GID` and the build argument `TOOLKEEPER`;
- the inputs of the GitHub action.

How a catalogue tool is invoked, the text of the generated Dockerfile, lock
file and hook scripts, and the wording of messages are not part of it.

### Changelog Entries

`CHANGELOG.md` follows
[Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/): an
`Unreleased` section at the top, releases newest first with ISO 8601
dates, and entries grouped under `Added`, `Changed`, `Deprecated`,
`Removed`, `Fixed` and `Security`. That standard does not say how an entry
is written, so the project adds these rules. Their aim is a changelog that
is comprehensive and concise: every change a user would notice is there,
in one sentence.

1. **What earns an entry.** Every change that someone using toolkeeper
   in a project would notice. Refactors, test-only changes and CI
   housekeeping with no visible effect need none, and the pull request
   says so. A correction to
   something added since the last release has no entry of its own: add its
   pull request to the entry for the feature, and keep there anything the
   correction requires a reader to do.
2. **One sentence.** State the result for the reader, leading with the
   command, manifest key or tool affected, under the name it has now. Add
   a second sentence only for something the reader must do or a
   compatibility limit they need to know.
3. **The pull request.** End with the pull request in parentheses, as a
   link. An entry that covers several pull requests lists each. Automated
   dependency updates share one entry per release that links to their
   list; an update that clears a published advisory has its own entry
   under `Security`.
4. **Breaking changes.** Begin the entry with `**Breaking:**`, say what to
   do about it, and place it at the top of its section.
5. **Where it goes.** At the top of its section, below any breaking
   entries, so each section reads newest first.
6. **What stays out.** How the change works, measurements, test lists and
   the history of the fix belong in the pull request description.

Two entries in this form, with made-up options and numbers:

```markdown
- `toolkeeper run --summary <file>`, which appends the results as a
  Markdown table. ([#12](https://github.com/apexedgesystems/toolkeeper/pull/12))
- **Breaking:** the `--out` option of `toolkeeper image`. Set `[image] dir`
  in the manifest. ([#15](https://github.com/apexedgesystems/toolkeeper/pull/15))
```

### Commits and Pull Request Titles

A pull request is merged as one commit whose subject is the pull request
title, so the title follows the rule for a commit subject. The project
uses its own rule here rather than a prefix scheme such as Conventional
Commits:

- Imperative voice, capitalized, no trailing period: "Add a pre-push
  hook", not "Added" or "Adds".
- At most 65 characters, so the subject fits in 72 with the pull request
  number appended.
- No type prefix (`feat:`, `fix:`, `chore:`) and no ticket number.
- Code identifiers as written, without backticks.

Commit messages on the branch describe the change as present fact and
explain why it is correct; they do not narrate how the work went.

### Pull Request Description

The description is where the detail lives. The template provides three
sections:

- **Summary** -- one to three bullets: what changes and why.
- **Details** -- the problem, the resulting behavior, design decisions,
  limits and compatibility. Leave it out of a small change.
- **Test plan** -- a checklist of what was run, with results.

Describe the final change, not the path to it.

### Code and Documentation

- Formatting is mechanical: `cargo fmt --all` for Rust, and the `format`
  tier's tools for everything else (`toolkeeper run --tier format --fix`
  in the tools image).
- Zero warnings from the compiler, clippy and the documentation build.
- The code stays small. A change that adds a second way to do something
  the tool already does removes the first, and a feature is weighed
  against what it costs every reader of the code.
- ASCII only, in every file.
- No `TODO` or `FIXME`, and no commented-out code: finish it, file an
  issue, or leave it out.
- Comments and documents say what the code does and why it is shaped
  that way, never how it used to be.
- The executable is the API and the CMake module a binding of it: what a
  project does with a tool is a command of toolkeeper's, and a CMake
  function writes no option of the tool's. The tests in
  [api.rs](crates/toolkeeper/src/api.rs) hold both, and list the compiler
  options a function still writes.
- New behavior comes with tests; a fix comes with the test that fails
  without it.
- [README.md](README.md) is the one document of the tool. Update it in the
  same pull request as the code it describes.

### Licensing

Contributions are accepted under the project's [MIT License](LICENSE):
by opening a pull request you agree that your contribution is licensed
under those terms.

---

## 6. Review and Merge

- Every pull request is reviewed by a maintainer (see
  [CODEOWNERS](.github/CODEOWNERS)) and must pass all three jobs.
- Keep a pull request small and on one theme; unrelated changes go in
  separate pull requests.
- Pull requests are squash-merged, so the branch history does not need to
  be tidy but the title and description do.
- Before merging, the maintainer checks that the title, the description
  and the changelog entry describe the final revision, and that the test
  plan was run on it.

---

## 7. Releases

Releases are cut from tags by maintainers and published to the
[GitHub Releases](https://github.com/apexedgesystems/toolkeeper/releases)
page. At a release the `Unreleased` section of the changelog becomes that
version's section and its release notes. A release is tagged `v<version>`;
a generated Dockerfile without `[image] toolkeeper_rev` builds toolkeeper
from that tag.

Pushing the tag starts the
[Release tag](.github/workflows/release.yml) workflow, which publishes
nothing. It fails when the tag is not `v` followed by the version of the
`toolkeeper` package, and when `cargo install --locked --git` at that tag
does not build an executable that reports the version. The maintainer
publishes the release once it has passed.
