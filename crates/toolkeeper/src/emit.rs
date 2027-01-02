//! What toolkeeper writes for other programs and for people: the tool table,
//! the health report, the CMake and make fragments and the image files.

use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;
use std::path::Path;

use crate::manifest::{Absent, OnFinding, Project, Recipe, Tool};
use crate::run::{at_once, installed, version_ok, which};

/* ----------------------------- Constants ----------------------------- */

/// The generated Dockerfile's name. Linters find it by the suffix.
pub const DOCKERFILE: &str = "toolkeeper.Dockerfile";

/// The generated compose file's name.
pub const COMPOSE: &str = "docker-compose.toolkeeper.yml";

const VERSION: &str = env!("CARGO_PKG_VERSION");
const REPOSITORY: &str = env!("CARGO_PKG_REPOSITORY");
/// The Rust toolchain toolkeeper is built with in the image. An older
/// Debian release than the tools image's base keeps the executable's glibc
/// requirement low.
const BUILDER: &str = concat!("rust:", env!("CARGO_PKG_RUST_VERSION"), "-slim-bullseye");

/// Where the image keeps all it installs that is not a distribution
/// package: `bin` for single executables, a directory per other kind of
/// tool, and `apt.sh`, which installs the packages. Another image on the
/// same base takes the tools by copying it to the same path.
const PREFIX: &str = "/opt/toolkeeper";

/// The node image that node tools are installed with, when none is named.
const NODE: &str = "22-bookworm-slim";

/// The architectures a release archive is fetched for, each under docker's
/// name for it and the processor's own, which `uname -m` prints. An image
/// for another has no stage to take the archive from.
const ARCHS: [(&str, &str); 2] = [("amd64", "x86_64"), ("arm64", "aarch64")];

/// The CMake module: the functions a project calls, as file name and text.
/// The first file includes the others, one for each tool a build calls. The
/// package holds them all, and a project that fetches the repository reads
/// them there.
pub const MODULE: [(&str, &str); 7] = [
    (
        "Toolkeeper.cmake",
        include_str!("../../../cmake/Toolkeeper.cmake"),
    ),
    (
        "ToolkeeperUpx.cmake",
        include_str!("../../../cmake/ToolkeeperUpx.cmake"),
    ),
    (
        "ToolkeeperCcache.cmake",
        include_str!("../../../cmake/ToolkeeperCcache.cmake"),
    ),
    (
        "ToolkeeperClangTidy.cmake",
        include_str!("../../../cmake/ToolkeeperClangTidy.cmake"),
    ),
    (
        "ToolkeeperSanitizers.cmake",
        include_str!("../../../cmake/ToolkeeperSanitizers.cmake"),
    ),
    (
        "ToolkeeperCoverage.cmake",
        include_str!("../../../cmake/ToolkeeperCoverage.cmake"),
    ),
    (
        "ToolkeeperDoxygen.cmake",
        include_str!("../../../cmake/ToolkeeperDoxygen.cmake"),
    ),
];

/* ----------------------------- Helpers ----------------------------- */

/// `text` as one word of a make recipe line: quoted for the shell, with `$`
/// doubled so make leaves it alone.
fn make_word(text: &str) -> String {
    shell_word(text).replace('$', "$$")
}

/// Refuse `path` when it holds one of `bad`, the characters `what` cannot
/// carry. The path is shown escaped, on one line.
fn carried(path: &str, bad: &[char], what: &str) -> Result<(), String> {
    if path.contains(bad) {
        return Err(format!("{path:?} holds {what} cannot carry"));
    }
    Ok(())
}

/// A package name from a catalogue recipe: `{major}`, `{version}` and
/// `{given}` filled from the wanted version, or the versioned tail dropped
/// when none is wanted.
fn package(recipe: &str, version: Option<&str>) -> String {
    match version {
        Some(v) => {
            let major = v.split('.').next().unwrap_or(v);
            // pip reads a partial version as exact, so `24` is widened to `24.*`.
            let full = if v.matches('.').count() >= 2 {
                v.to_owned()
            } else {
                format!("{v}.*")
            };
            recipe
                .replace("{major}", major)
                .replace("{version}", &full)
                .replace("{given}", v)
        }
        None => recipe
            .split_once('{')
            .map_or(recipe, |(head, _)| head.trim_end_matches(['-', '=', '@']))
            .to_owned(),
    }
}

/// An image reference from a catalogue recipe: `{version}` filled as written,
/// or the tag `latest` when no version is wanted. That is what a reference
/// without a tag means, and written out, hadolint does not take the
/// reference for the name of a stage the Dockerfile lacks.
fn image_ref(recipe: &str, version: Option<&str>) -> String {
    match version {
        Some(v) => recipe.replace("{version}", v),
        None => format!(
            "{}:latest",
            recipe
                .rsplit_once(':')
                .map_or(recipe, |(repository, _)| repository)
        ),
    }
}

/// 64-bit FNV-1a. Names an image by its recipe; it is a cache key and gives
/// no protection against a deliberately colliding file.
fn fnv1a(text: &str) -> u64 {
    text.bytes().fold(0xcbf2_9ce4_8422_2325, |hash, byte| {
        (hash ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3)
    })
}

/// The stage that builds toolkeeper from its repository in the image
/// `builder`, which the build argument `TOOLKEEPER` can replace with an image
/// holding `/toolkeeper`.
fn source_stage(project: &Project, builder: &str) -> Result<String, String> {
    let git = project
        .image
        .toolkeeper_git
        .as_deref()
        .unwrap_or(REPOSITORY);
    let rev = project.image.toolkeeper_rev.as_deref();
    // Each value is one single-quoted word of the stage's command, so the
    // shell passes it on as written; a quote would end the word, and a
    // backslash at a line's end would join the Dockerfile's next line. The
    // word follows an option of cargo's, which takes none that begins as
    // an option does.
    for (key, value) in [("toolkeeper_git", Some(git)), ("toolkeeper_rev", rev)] {
        let plain = |c: char| c.is_ascii_graphic() && !"'\\".contains(c);
        if value.is_some_and(|v| v.is_empty() || v.starts_with('-') || !v.chars().all(plain)) {
            return Err(format!(
                "[image] {key} takes no spaces, single quotes or backslashes, and does not \
                 begin with -"
            ));
        }
    }
    let at = rev.map_or_else(|| format!("--tag v{VERSION}"), |r| format!("--rev '{r}'"));
    Ok(format!(
        "# toolkeeper is built from its repository. To use one built already,\n\
         # pass --build-arg TOOLKEEPER=<an image holding /toolkeeper>.\n\
         ARG TOOLKEEPER=toolkeeper-source\n\
         FROM {builder} AS toolkeeper-source\n\
         RUN cargo install --locked --root /usr/local --git '{git}' {at} toolkeeper \\\n \
          && mv /usr/local/bin/toolkeeper /toolkeeper\n\
         FROM ${{TOOLKEEPER}} AS toolkeeper\n"
    ))
}

/// The distribution packages `[image] packages` names. Each is one word of
/// the install command: the characters of a Debian package name, which hold
/// nothing a shell or apt reads as more.
fn extra_packages(project: &Project) -> Result<Vec<String>, String> {
    let plain = |c: char| c.is_ascii_lowercase() || c.is_ascii_digit() || "+-.".contains(c);
    for name in &project.image.packages {
        if !name.starts_with(|c: char| c.is_ascii_alphanumeric()) || !name.chars().all(plain) {
            return Err(format!(
                "[image] packages: `{name}` is not a distribution package name"
            ));
        }
    }
    Ok(project.image.packages.clone())
}

/// `items` sorted, without repeats, one per continued line. An item that
/// holds more than a plain package name, such as `setuptools<81` or
/// `black==24.*`, is one single-quoted word, so the shell passes it on as
/// written and matches no pattern against the files where the line runs.
fn lines(mut items: Vec<String>) -> String {
    items.sort_unstable();
    items.dedup();
    for item in &mut items {
        let plain = |c: char| c.is_ascii_alphanumeric() || "._=@/+-:".contains(c);
        if !item.chars().all(plain) {
            *item = shell_word(item);
        }
    }
    items.join(" \\\n      ")
}

/// The word of the install script that names the executable of `tool` whose
/// package carries its release in its name, as `recipe` says, and installs
/// it under that name alone, `clang-format-21`. The script links the tool's
/// own name to it in `PREFIX`'s `bin`, for an editor or a shell, which ask
/// for `clang-format`; toolkeeper itself looks for the numbered name first.
fn numbered(tool: &str, recipe: &str, version: Option<&str>) -> String {
    if version.is_none() || !recipe.ends_with("-{major}") {
        return String::new();
    }
    let name = package(&format!("{tool}-{{major}}"), version);
    format!(" links=\"$links {name}\"")
}

/// The script that installs distribution packages: each apt tool, from its
/// own repository when it has one. A tool's package is one script's to
/// install. The share's, with `share`, has what needs the project's build
/// and nothing else: the tools a build calls, and the checks that read its
/// compile database. The whole image's has the checks that need the
/// project's files alone, and git, what the other kinds of tool load and
/// `[image] packages`: naming a tool the build needs adds nothing to an
/// image that only checks. Nor is a tool of `[image] full_only` in it, but
/// with `full`. Given the names of tools as its arguments the
/// script installs the packages of those alone. The image keeps the script,
/// so an image that copies `PREFIX` installs the same packages by running
/// it, or those of the tools it has a use for by naming them.
///
/// A package is a word of the script as it is of the command: the
/// catalogue's name for it with a version that is numbers between dots, or
/// one of `[image] packages`. Neither holds what a shell reads as more than
/// a word, but for the star a wanted version ends in, which is apt's to
/// match and no pattern for file names. A recipe may name two packages,
/// with a space between them.
fn apt_script(project: &Project, share: bool, full: bool) -> Result<String, String> {
    let mut whole = BTreeSet::new();
    if !share {
        whole.extend(["ca-certificates".to_owned(), "git".to_owned()]);
        whole.extend(extra_packages(project)?);
    }
    // For each apt tool, the line that adds its package when it is named,
    // and its repository with it: a repository goes by a number made from
    // its line.
    let (mut names, mut arms, mut repos) = (String::new(), String::new(), BTreeSet::new());
    for t in &project.tools {
        let version = t.version.as_deref();
        match &t.recipe {
            _ if share != t.in_share() || (t.full_only && !full) => {}
            Recipe::Apt { .. } if t.in_project() => {}
            Recipe::Apt {
                package: name,
                repo,
            } => {
                let (tool, spec) = (&t.name, package(name, version));
                let _ = write!(names, " {tool}");
                let _ = write!(arms, "  {tool}) packages=\"$packages {spec}\"");
                // An unversioned tool is the distribution's own package.
                if let (Some((key, source)), Some(_)) = (repo, version) {
                    let source = package(source, version);
                    let _ = write!(arms, " repos=\"$repos {:016x}\"", fnv1a(&source));
                    repos.insert((key.clone(), source));
                }
                let _ = writeln!(arms, "{} ;;", numbered(tool, name, version));
            }
            Recipe::Pip(_) => drop(whole.insert("python3-venv".to_owned())),
            // The node binary is taken alone from its image, and from node
            // 25 on it loads this library, which the base images do not hold.
            Recipe::Npm(_) => drop(whole.insert("libatomic1".to_owned())),
            _ => {}
        }
    }
    let needing = if share {
        "that need the project's build, or of those among them its arguments\n\
         # name. Run as root, in the image the tools are copied to."
    } else {
        "that need the project's files alone, or of those among them its\n\
         # arguments name. Run as root, in the image the tools are copied to."
    };
    // Without a name every tool is installed, and what the image needs
    // whichever tools it holds.
    let all: Vec<&str> = whole.iter().map(String::as_str).collect();
    let mut out = format!(
        "#!/bin/sh\n\
         # Written by toolkeeper: installs the distribution packages of the tools\n\
         # {needing}\n\
         set -eu\n\
         packages=\n\
         repos=\n\
         links=\n\
         if [ $# -eq 0 ]; then\n  \
           packages=\"{}\"\n  \
           set --{names}\n\
         fi\n\
         for tool in \"$@\"; do\n  \
           case $tool in\n\
         {arms}  \
           *)\n    \
             echo \"apt.sh: $tool is not a tool this script installs\" >&2\n    \
             exit 2\n    \
             ;;\n  \
           esac\n\
         done\n",
        all.join(" ")
    );
    // A script with nothing to install runs no command of apt's.
    if whole.is_empty() && names.is_empty() {
        return Ok(out);
    }
    let install = "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends";
    out.push_str("apt-get update\n");
    if !repos.is_empty() {
        let _ = write!(
            out,
            "if [ -n \"$repos\" ]; then\n  \
               {install} ca-certificates curl\n  \
               . /etc/os-release\n"
        );
        // A repository the image has already, as one that copies the tools
        // directory may, is left as it is: apt refuses a source named twice
        // with two keys. It is known by its line without the scheme. Its
        // files are named by that line, so the script of another manifest
        // writes over none of them. `{codename}` in a source line is the
        // base image's release name.
        for (key, source) in &repos {
            let i = format!("{:016x}", fnv1a(source));
            let source = source.replace("{codename}", "${VERSION_CODENAME}");
            let known = source.split_once("://").map_or(&*source, |(_, rest)| rest);
            let _ = write!(
                out,
                "  case \" $repos \" in *\" {i} \"*)\n    \
                   if ! grep -rqsF \"{known}\" /etc/apt/sources.list \
                   /etc/apt/sources.list.d; then\n      \
                     curl -fsSL --retry 5 -o /etc/apt/keyrings/toolkeeper-{i}.asc {key}\n      \
                     echo \"deb [signed-by=/etc/apt/keyrings/toolkeeper-{i}.asc] \
                   {source}\" \\\n          \
                       > /etc/apt/sources.list.d/toolkeeper-{i}.list\n    \
                   fi\n    \
                   ;;\n  \
                 esac\n"
            );
        }
        out.push_str("  apt-get update\nfi\n");
    }
    let _ = write!(
        out,
        "set -f\n\
         {install} $packages\n\
         set +f\n\
         rm -rf /var/lib/apt/lists/*\n\
         mkdir -p {PREFIX}/bin\n\
         for name in $links; do\n  \
           ln -sf \"/usr/bin/$name\" \"{PREFIX}/bin/${{name%-*}}\"\n\
         done\n"
    );
    Ok(out)
}

/// Copied tools, those unpacked from an archive and toolkeeper go into one
/// directory of the image, where a second file of a name replaces the
/// first: each name there has one owner, and a manifest that gives one two
/// is refused before an image is asked its digest.
fn one_owner(project: &Project) -> Result<(), String> {
    let mut owners = BTreeMap::from([("toolkeeper", "toolkeeper itself".to_owned())]);
    for t in &project.tools {
        if t.in_project() {
            continue;
        }
        if let Recipe::Copy { bin, .. } | Recipe::Archive { bin, .. } = &t.recipe {
            // The executable's name ends a path under `PREFIX`: a file
            // name, with nothing that leaves that directory or that a
            // Dockerfile reads as more.
            if !crate::manifest::target_name(bin) || bin.starts_with('.') {
                return Err(format!(
                    "tool `{}`: the image copies it under its executable's name, which must \
                     be a file name of letters, digits and . _ + -",
                    t.name
                ));
            }
            let owner = format!("tool `{}`", t.name);
            if let Some(first) = owners.insert(bin.as_str(), owner) {
                return Err(format!(
                    "tool `{}`: the image copies it to {PREFIX}/bin/{bin}, as it does {first}; \
                     give the tool another `bin`",
                    t.name
                ));
            }
        }
    }
    Ok(())
}

/// `reference` as a Dockerfile names it: with the digest `digest` gives it,
/// when it gives one.
fn pinned(
    reference: &str,
    digest: &mut impl FnMut(&str) -> Result<Option<String>, String>,
) -> Result<String, String> {
    Ok(match digest(reference)? {
        Some(digest) => format!("{reference}@{digest}"),
        None => reference.to_owned(),
    })
}

/// What takes the tools that come as release archives out of them: the
/// stages that hold the archives, the steps that unpack them, and whether
/// one is packed with xz.
#[derive(Default)]
struct Archives {
    stages: String,
    steps: String,
    xz: bool,
}

impl Archives {
    /// Add the tool `t`, whose archive is at `url` and holds the executable
    /// at `path`, which the image installs as `bin`. One stage holds the
    /// archive for each architecture, and the build takes the one of the
    /// image it makes: a checksum is of one file. tar writes the executable
    /// out of the archive, which is mounted and so in no layer. The step
    /// runs on the architecture it is for, which names itself in `path`.
    fn add(
        &mut self,
        t: &Tool,
        (url, path, bin): (&str, &str, &str),
        digest: &mut impl FnMut(&str) -> Result<Option<String>, String>,
    ) -> Result<(), String> {
        let name = &t.name;
        // An archive is one file of one release: there is none to take
        // without a version, as a package or a tag can be.
        let Some(version) = t.version.as_deref() else {
            return Err(format!(
                "tool `{name}`: the image takes it from a release archive, which a version \
                 names; give the tool one"
            ));
        };
        let fill = |text: &str, arch: &str, machine: &str| {
            text.replace("{version}", version)
                .replace("{arch}", arch)
                .replace("{machine}", machine)
        };
        for (arch, machine) in ARCHS {
            let url = fill(url, arch, machine);
            let sum = digest(&url)?.map(|sum| format!("--checksum={sum} "));
            let _ = writeln!(
                self.stages,
                "FROM scratch AS {arch}-{name}\nADD {}{url} /archive",
                sum.unwrap_or_default()
            );
        }
        let _ = writeln!(self.stages, "FROM ${{TARGETARCH}}-{name} AS {name}-archive");
        let _ = writeln!(
            self.steps,
            "RUN --mount=type=bind,from={name}-archive,source=/archive,target=/tmp/archive \\\n    \
                 mkdir -p {PREFIX}/bin \\\n \
              && tar -xOf /tmp/archive \"{}\" >{PREFIX}/bin/{bin} \\\n \
              && chmod 755 {PREFIX}/bin/{bin}",
            fill(path, "$(dpkg --print-architecture)", "$(uname -m)")
        );
        let packed = Path::new(url).extension();
        self.xz |= packed.is_some_and(|x| x.eq_ignore_ascii_case("xz"));
        Ok(())
    }
}

/// The step of a stage that installs the distribution package `name`, which
/// the stage's own work needs and no image keeps: it is a step by itself,
/// so a new version of a tool leaves it in the build cache. The stage ends
/// with the build, and the package lists with it.
fn stage_package(name: &str) -> String {
    format!(
        "# hadolint ignore=DL3008,DL3009\n\
         RUN apt-get update \\\n \
          && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends {name}\n"
    )
}

/// The stages that hold what needs the project's build. One on the base
/// image `base` puts it together: the script that installs the distribution
/// packages among it, the tools taken out of their archives, toolkeeper,
/// and the CMake package toolkeeper writes. The stage `build` is the share,
/// that one directory and nothing else, which an image that builds the
/// project copies.
///
/// The script comes after the unpacked tools, so another package in it
/// leaves them in the build cache. The empty line ends it for hadolint,
/// which reads no instruction straight after one.
fn share_stages(project: &Project, base: &str, archives: &Archives) -> Result<String, String> {
    // tar calls xz for an archive packed with it, and the base images do
    // not hold it.
    let xz = archives.xz.then(|| stage_package("xz-utils"));
    Ok(format!(
        "{}\
         # What needs the project's build: the tools a build calls and the checks\n\
         # that read its compile database. The stage `build` is the share,\n\
         # {PREFIX} and nothing else: an image that builds the project\n\
         # copies it and runs the apt.sh there.\n\
         FROM {base} AS build-tools\n\
         {}{}\
         COPY <<'EOF' {PREFIX}/apt.sh\n\
         {}EOF\n\n\
         COPY --from=toolkeeper /toolkeeper {PREFIX}/bin/toolkeeper\n\
         RUN {PREFIX}/bin/toolkeeper cmake --package {PREFIX}/lib/cmake/Toolkeeper\n\
         FROM scratch AS build\n\
         COPY --from=build-tools {PREFIX} {PREFIX}\n",
        archives.stages,
        xz.unwrap_or_default(),
        archives.steps,
        apt_script(project, true, false)?
    ))
}

/// The stage `name` that holds `packages`, the node packages the image
/// installs, and the node that runs them: that one alone where each node
/// tool is the project's own.
fn node_stage(
    project: &Project,
    name: &str,
    packages: Vec<String>,
    digest: &mut impl FnMut(&str) -> Result<Option<String>, String>,
) -> Result<String, String> {
    let node = format!("node:{}", project.image.node.as_deref().unwrap_or(NODE));
    let install = if packages.is_empty() {
        format!("mkdir -p {PREFIX}/node/bin")
    } else {
        let packages = lines(packages);
        format!("npm install --global --prefix {PREFIX}/node \\\n      {packages}")
    };
    Ok(format!(
        "FROM {} AS {name}\n\
         RUN {install} \\\n \
          && cp /usr/local/bin/node {PREFIX}/node/bin/\n",
        pinned(&node, digest)?
    ))
}

/// What installs the checks the tools image holds, or with `full` those
/// `[image] full_only` adds to it: the stages that node and the Rust
/// toolchain are taken from, and the lines of the image itself. Tools that
/// share an installer are installed together, so where the full image adds
/// one it installs all of that kind again, and their versions are chosen as
/// for one image.
///
/// Each installer runs in a stage of its own on the image `base` or its
/// maker's, so a new version of one tool runs no installer but its own. What is
/// large is copied first and the single executables last: a layer is made,
/// pushed and pulled anew whenever one ahead of it changes.
fn checks(
    project: &Project,
    base: &str,
    full: bool,
    digest: &mut impl FnMut(&str) -> Result<Option<String>, String>,
) -> Result<(String, String), String> {
    let (mut pip, mut npm, mut rust, mut toolchain) = (Vec::new(), Vec::new(), Vec::new(), None);
    let (mut stages, mut layers, mut copied) = (String::new(), String::new(), String::new());
    let mut node = false;
    let kind = |t: &Tool| std::mem::discriminant(&t.recipe);
    let tools = || project.tools.iter().filter(|t| full || !t.full_only);
    // The full image installs again each kind of tool it adds one of. A
    // tool of the project's own adds no package, only itself.
    let adds = |o: &Tool| o.full_only && !o.in_project();
    let added = |t: &&Tool| {
        !full || (t.full_only && t.in_project()) || tools().any(|o| adds(o) && kind(o) == kind(t))
    };
    for t in tools().filter(added) {
        let version = t.version.as_deref();
        match &t.recipe {
            // The project's own executable is in its tree. Only the node
            // that runs one of a node package is the image's to hold.
            recipe if t.in_project() => node |= matches!(recipe, Recipe::Npm(_)),
            Recipe::Copy { image, path, bin } if t.full_only == full => {
                let from = pinned(&image_ref(image, version), digest)?;
                // A published image may hold it under any owner and mode.
                let _ = writeln!(
                    copied,
                    "COPY --from={from} --chown=0:0 --chmod=755 {path} {PREFIX}/bin/{bin}"
                );
            }
            Recipe::Pip(name) => {
                pip.push(package(name, version));
                pip.extend(t.with.iter().cloned());
            }
            Recipe::Npm(name) => {
                node = true;
                npm.push(package(name, version));
                npm.extend(t.with.iter().cloned());
            }
            Recipe::Rustup(components) => {
                if *toolchain.get_or_insert(version) != version {
                    return Err(format!(
                        "tool `{}`: the Rust toolchain tools name different versions",
                        t.name
                    ));
                }
                rust.extend(components.iter().cloned());
            }
            _ => {}
        }
    }
    let stage = if full { "-full" } else { "" };
    // Where the full image adds no node package, the node the tools image
    // holds runs the project's own.
    let held = |o: &Tool| !o.full_only && matches!(o.recipe, Recipe::Npm(_));
    if full && npm.is_empty() && project.tools.iter().any(held) {
        node = false;
    }
    if !rust.is_empty() {
        let tag = toolchain.flatten().map(|v| format!("{v}-"));
        let _ = write!(
            stages,
            "FROM {} AS rust{stage}\n\
             RUN rustup component add {} \\\n \
              && mv \"$(rustc --print sysroot)\" /opt/rust\n",
            pinned(&format!("rust:{}slim", tag.unwrap_or_default()), digest)?,
            lines(rust)
        );
        // The toolchain alone, with no rustup: called directly its tools
        // read no toolchain file, so no run fetches a toolchain or a
        // component. cargo keeps what it writes under the home directory
        // of whoever runs it.
        let _ = writeln!(layers, "COPY --from=rust{stage} /opt/rust {PREFIX}/rust");
    }
    if node {
        let name = format!("node{stage}");
        stages.push_str(&node_stage(project, &name, npm, digest)?);
        let _ = writeln!(layers, "COPY --from={name} {PREFIX}/node {PREFIX}/node");
    }
    if !pip.is_empty() {
        let install = format!(
            "RUN python3 -m venv {PREFIX}/python \\\n \
              && {PREFIX}/python/bin/pip install --no-cache-dir \\\n      \
                   {}\n",
            lines(pip)
        );
        // The full image installs into the environment it has: a package
        // that changes version there is replaced, where a copy laid over it
        // would leave the files of both.
        if full {
            layers.push_str(&install);
        } else {
            let venv = stage_package("python3-venv");
            let _ = write!(stages, "FROM {base} AS python\n{venv}{install}");
            let _ = writeln!(layers, "COPY --from=python {PREFIX}/python {PREFIX}/python");
        }
    }
    layers.push_str(&copied);
    Ok((stages, layers))
}

/// The stage `full`, the tools image with the tools of `[image] full_only`
/// on top, and the last stage, which is the tools image again: a build that
/// names no stage makes the last one, and builds no stage that one does not
/// need. Nothing for a manifest that leaves no tool out.
fn full_stages(
    project: &Project,
    base: &str,
    digest: &mut impl FnMut(&str) -> Result<Option<String>, String>,
) -> Result<String, String> {
    if !project.tools.iter().any(|t| t.full_only) {
        return Ok(String::new());
    }
    let (stages, layers) = checks(project, base, true, digest)?;
    let script = apt_script(project, false, true)?;
    // The script is every tool's here, as it is for the image that copies
    // the tools directory from this one.
    let install = if script == apt_script(project, false, false)? {
        String::new()
    } else {
        format!("COPY <<'EOF' {PREFIX}/apt.sh\n{script}EOF\n\nRUN sh {PREFIX}/apt.sh\n")
    };
    Ok(format!(
        "{stages}\
         # The full image: the tools image and the tools it leaves out.\n\
         FROM tools AS full\n\
         USER root\n\
         {install}{layers}\
         USER 1000:1000\n\
         # A build that names no stage makes the tools image.\n\
         FROM tools\n\
         USER 1000:1000\n"
    ))
}

/// A Dockerfile that installs the manifest's tools from their catalogue
/// recipes, all but the distribution packages under `PREFIX`, and builds
/// toolkeeper. `digest` is asked for each image and each archive it names,
/// and what it answers is written beside the name.
fn dockerfile(
    project: &Project,
    mut digest: impl FnMut(&str) -> Result<Option<String>, String>,
) -> Result<String, String> {
    one_owner(project)?;
    let mut archives = Archives::default();
    for t in project.tools.iter().filter(|t| !t.in_project()) {
        if let Recipe::Archive { url, path, bin } = &t.recipe {
            archives.add(t, (url, path, bin), &mut digest)?;
        }
    }
    let base = pinned(
        project.image.base.as_deref().unwrap_or("ubuntu:24.04"),
        &mut digest,
    )?;
    let (stages, layers) = checks(project, &base, false, &mut digest)?;
    let mut out = format!(
        "# Generated by toolkeeper {VERSION} from the project manifest. Do not edit.\n{}{stages}",
        source_stage(project, &pinned(BUILDER, &mut digest)?)?
    );
    out.push_str(&share_stages(project, &base, &archives)?);
    let full = full_stages(project, &base, &mut digest)?;
    // The stage has a name only where another is built on it.
    let name = if full.is_empty() { "" } else { " AS tools" };
    // What needs the build comes first, in the stages above, and the whole
    // image takes its executables and the package from the share last, so
    // a new toolkeeper leaves every layer of tools in the build cache. A
    // build's tool that comes as a file is among them; one that is a
    // distribution package is the share's script's to install.
    //
    // The path is the same whatever the manifest holds. The toolchain is
    // ahead of the base image's entries: toolkeeper looks cargo and rustfmt
    // up by those names only, so the ones it runs, and the rustc beside
    // them that gives the version, are these and not any the base image
    // holds. The Python environment and node are behind them, so the base
    // image's python3, pip and node stay its own. The image runs as an
    // ordinary user by number, which needs no account on any base; the
    // compose service names the caller's in its place.
    let _ = write!(
        out,
        "# The tools image: toolkeeper and the checks that need the project's files\n\
         # alone. What needs its build is the share's, above.\n\
         FROM {base}{name}\n\
         COPY <<'EOF' {PREFIX}/apt.sh\n\
         {}EOF\n\n\
         RUN sh {PREFIX}/apt.sh \\\n \
          && git config --system --add safe.directory '*'\n\
         {layers}\
         COPY --from=build {PREFIX}/bin {PREFIX}/bin\n\
         COPY --from=build {PREFIX}/lib {PREFIX}/lib\n\
         ENV PATH=\"{PREFIX}/bin:{PREFIX}/rust/bin:${{PATH}}:\
         {PREFIX}/python/bin:{PREFIX}/node/bin\"\n\
         USER 1000:1000\n\
         {full}",
        apt_script(project, false, false)?
    );
    Ok(out)
}

/// A compose file whose service `toolkeeper` builds the Dockerfile beside
/// it, mounts the project and runs toolkeeper. `mount` is the project root as
/// seen from the compose file's directory. The service runs under docker's
/// init: as the container's first process toolkeeper would be sent no
/// interrupt or termination signal it has no handler for, and a run that
/// is interrupted would go on to its end.
///
/// The service is on docker's default bridge. Compose would otherwise make
/// a network for the project at the first run and leave it there, and a host
/// with no address range left for one more could not start a check.
///
/// Where the Dockerfile has a stage `full` the service `toolkeeper-full`
/// does the same with that image. It has a profile, so a command that names
/// no service, such as a build, leaves it out.
fn compose(project: &Project, dockerfile: &str, mount: &str) -> String {
    let name = project.image.name.as_deref().unwrap_or("toolkeeper-tools");
    let tag = fnv1a(dockerfile);
    let service = |suffix: &str, profile: &str, target: &str| {
        format!(
            "  toolkeeper{suffix}:\n    \
               {profile}image: ${{TOOLKEEPER_IMAGE:-{name}}}:{tag:016x}{suffix}\n    \
               build:\n      \
                 context: .\n      \
                 dockerfile: {DOCKERFILE}\n    \
               {target}init: true\n    \
               network_mode: bridge\n    \
               user: \"${{TOOLKEEPER_UID:-1000}}:${{TOOLKEEPER_GID:-1000}}\"\n    \
               environment:\n      \
                 HOME: /tmp\n    \
               working_dir: /work\n    \
               volumes:\n      \
                 - {mount}:/work\n    \
               entrypoint: [\"toolkeeper\"]\n"
        )
    };
    let mut out = format!(
        "# Generated by toolkeeper {VERSION} from the project manifest. Do not edit.\n\
         # The tag is a hash of {DOCKERFILE}: it changes when the image would.\n\
         # The project is named: under the directory's name docker counts the\n\
         # containers of a compose file beside this one as this one's orphans.\n\
         name: toolkeeper\n\
         services:\n{}",
        service("", "", "")
    );
    if project.tools.iter().any(|t| t.full_only) {
        let profile = "profiles: [\"full\"]\n    ";
        out.push_str(&service("-full", profile, "  target: full\n    "));
    }
    out
}

/// Whether a CMake fragment can carry `path`, which goes into it as a
/// quoted argument and into a comment line.
fn fits(path: &Path) -> Result<(), String> {
    carried(
        &path.to_string_lossy(),
        &['"', '\\', '$', ';', '[', ']', '\n', '\r'],
        "a quote, backslash, dollar, semicolon, square bracket or line break, which a CMake \
         fragment",
    )
}

/// `text` as one quoted argument of a CMake command, which is then one
/// element of a list. A list is divided at each semicolon that as many `[`
/// as `]` stand ahead of and no backslash stands before. So a semicolon in
/// an element would make it two, and an element with more of one bracket
/// than of the other, or with a backslash at its end, would take in those
/// after it. A pattern such as `[^/]*` has as many of each.
fn cmake_word(text: &str) -> Result<String, String> {
    let one = !text.contains([';', '\n', '\r'])
        && !text.ends_with('\\')
        && text.matches('[').count() == text.matches(']').count();
    if !one {
        return Err(format!(
            "{text:?} holds a semicolon or line break, more of one square bracket than of the \
             other, or a backslash at its end, which a CMake fragment cannot carry"
        ));
    }
    let escaped = text
        .replace('\\', "\\\\")
        .replace('"', "\\\"")
        .replace('$', "\\$");
    Ok(format!("\"{escaped}\""))
}

/// The lines of a CMake fragment for one tool a build calls, when the tool
/// is installed, at the wanted version when one is wanted: its path in a
/// cache variable, which is the project's to read, and its command in a
/// global property, which is what the module's functions call. The command
/// is the path, what the catalogue places ahead of a `config`, and the
/// manifest's `args`. Otherwise the property says why the tool is not usable,
/// and the configure step says so too.
///
/// An ordinary variable of the cache variable's name hides the entry from
/// the scope that set it and from every scope below, and nothing written
/// here can remove it from a caller's scope. With the cache entry taken
/// away first, the name is defined only where such a variable is, under
/// every policy setting, so one that would hide what the manifest chose
/// stops the configure step. A property has one value for the whole build
/// and is set anew by each configure step, so the functions read that.
fn build_entry(t: &Tool, root: &Path, doctor: &str) -> Result<String, String> {
    let key = format!("TOOLKEEPER_{}", t.name.to_uppercase().replace('-', "_"));
    let var = format!("{key}_EXECUTABLE");
    let hidden = format!(
        "toolkeeper: {var} is set as an ordinary variable, ${{{var}}}, which hides the cache entry"
    );
    let mut out = String::new();
    let _ = match installed(t, root) {
        Ok(path) => {
            fits(&path)?;
            let path = path.display();
            let word = |text: &str| cmake_word(text).map_err(|e| format!("tool `{}`: {e}", t.name));
            let mut command = String::new();
            for arg in t.build_args(root) {
                let _ = write!(command, " {}", word(&arg)?);
            }
            writeln!(
                out,
                "unset({var} CACHE)\n\
                 if(DEFINED {var} AND NOT \"${{{var}}}\" STREQUAL \"{path}\")\n  \
                   message(FATAL_ERROR \"{hidden} of the {} the manifest names, {path}: \
                   remove that set()\")\n\
                 endif()\n\
                 set({var} \"{path}\" CACHE FILEPATH \"found by toolkeeper\" FORCE)\n\
                 set_property(GLOBAL PROPERTY {key}_COMMAND \"{path}\"{command})",
                t.name
            )
        }
        Err(why) => {
            // The reason holds the names the manifest gave, written here
            // as text a message shows.
            let plain = |c: char| !";[]\"\\$".contains(c) && !c.is_control();
            let why: String = why.chars().filter(|c| plain(*c)).collect();
            writeln!(
                out,
                "unset({var} CACHE)\n\
                 if(DEFINED {var})\n  \
                   message(FATAL_ERROR \"{hidden}, and the manifest's {} is not usable here: \
                   remove that set(); {doctor} says why\")\n\
                 endif()\n\
                 set_property(GLOBAL PROPERTY {key}_UNUSABLE \"{why}\")\n\
                 message(STATUS \"toolkeeper: {} is not usable here: {why}\")",
                t.name, t.name
            )
        }
    };
    Ok(out)
}

/// The usage that heads the comment of each public function in `text`, a
/// file of the CMake module, as the function's name and what is between its
/// parentheses.
fn usages(text: &str) -> Vec<(&str, &str)> {
    let usage = |at: usize| {
        let (call, _) = text[at..].split_once(')')?;
        let (name, usage) = call.split_once('(')?;
        let defined = text.contains(&format!("\nfunction({name}"));
        defined.then_some((name, usage))
    };
    let comments = text.match_indices("\n# toolkeeper_");
    comments.filter_map(|(at, _)| usage(at + 3)).collect()
}

/// What cmake-format is told of a function that takes `usage`, in which a
/// value is `<...>`, `...` after it says there may be several, and every
/// other word is a keyword.
///
/// A function with a flag and no value ahead of its keywords is declared to
/// take any number of leading words, not none: cmake-format 0.6.13 stops
/// with "parsed an empty subtree" at a flag of a function declared with
/// none, and formats the call as it stands under the wider declaration.
fn declaration(usage: &str) -> serde_json::Value {
    // Every second part is a value's name, and the one after it begins with
    // what follows the value.
    let parts: Vec<&str> = usage.split(['<', '>']).collect();
    let (mut flags, mut keywords) = (Vec::new(), serde_json::Map::new());
    let (mut first, mut open) = (serde_json::json!(0), None);
    for (i, part) in parts.iter().enumerate() {
        if i % 2 == 0 {
            let words = part.split(|c: char| !(c.is_ascii_uppercase() || c == '_'));
            for word in words.filter(|w| !w.is_empty()) {
                // A keyword that another follows takes no value.
                flags.extend(open.replace(word));
            }
            continue;
        }
        let several = parts.get(i + 1).is_some_and(|next| next.starts_with("..."));
        match open.take() {
            Some(word) => {
                let count = if several { "+".into() } else { 1.into() };
                keywords.insert(word.to_owned(), count);
            }
            None => first = if several { "*".into() } else { 1.into() },
        }
    }
    flags.extend(open);
    if first == 0 && !flags.is_empty() {
        first = "*".into();
    }
    serde_json::json!({"pargs": first, "flags": flags, "kwargs": keywords})
}

/* ----------------------------- API ----------------------------- */

/// `text` as one word of a POSIX shell command.
pub fn shell_word(text: &str) -> String {
    format!("'{}'", text.replace('\'', "'\\''"))
}

/// The tools with their tiers and policy, one per line.
pub fn list(tools: &[&Tool]) -> String {
    let width = tools.iter().map(|t| t.name.len()).max().unwrap_or(0);
    let mut out = String::new();
    for t in tools {
        // A provided tool is not run: it has no findings to have a policy on.
        let (policy, kind) = match (&t.check, t.on_finding, &t.recipe) {
            (None, ..) => ("-", "provided"),
            (_, OnFinding::Fail, Recipe::Project) => ("fail", "custom"),
            (_, OnFinding::Fail, _) => ("fail", "catalogue"),
            (_, OnFinding::Report, Recipe::Project) => ("report", "custom"),
            (_, OnFinding::Report, _) => ("report", "catalogue"),
        };
        let row = format!(
            "{:<width$}  {:<8}  {:<6}  {:<9}  {}",
            t.name,
            t.version.as_deref().unwrap_or("any"),
            policy,
            kind,
            t.tiers.join(" ")
        );
        // A tool in no tier ends its row at the kind, not at the padding.
        out.push_str(row.trim_end());
        out.push('\n');
    }
    out
}

/// The line [`doctor`] gives `t`, its name padded to `width`, and whether the
/// tool is usable.
fn examined(t: &Tool, width: usize, root: &Path, build_dir: Option<&Path>) -> (String, bool) {
    let wanted = t.version.as_deref();
    // Missing is the tool, or the program its own command begins with.
    let starts = |w| which(w, root).is_some();
    let starts = t.wrapper.as_deref().is_none_or(starts);
    let path = t.locate(root).filter(|_| starts);
    // A project command with no wanted version has no version to report:
    // its first word is a shell or a build tool.
    let probed = wanted.is_some() || t.recipe != Recipe::Project;
    let found = path
        .as_deref()
        .filter(|_| probed)
        .and_then(|p| t.installed_version(p, root));
    let no_db =
        t.needs_compile_db && build_dir.is_some_and(|d| !d.join("compile_commands.json").is_file());
    let verdict = match (&path, wanted, found.as_deref()) {
        (None, _, _) if t.absent == Absent::Skipped => "absent",
        (None, _, _) => "MISSING",
        _ if !t.workdir(root).is_dir() => "NO DIRECTORY",
        (Some(_), Some(w), Some(f)) if !version_ok(w, f) => "WRONG VERSION",
        (Some(_), Some(_), None) => "VERSION UNKNOWN",
        (Some(p), _, _) if t.lacks(p).is_some() => "LACKS A PACKAGE",
        _ if no_db => "NO COMPILE DB",
        _ => "ok",
    };
    let line = format!(
        "{:<width$}  wanted {:<8}  found {:<10}  {:<15}  {}\n",
        t.name,
        wanted.unwrap_or("any"),
        found.as_deref().unwrap_or("-"),
        verdict,
        path.as_deref()
            .map_or_else(|| "-".into(), |p| p.display().to_string())
    );
    (line, ["ok", "absent"].contains(&verdict))
}

/// Check that each tool is installed at the wanted version, and when a
/// build directory is given, that it holds the compile database a tool
/// needs. Returns the report and whether every tool is usable. The tools are
/// asked at the same time, since each answers in a process of its own.
pub fn doctor(tools: &[&Tool], root: &Path, build_dir: Option<&Path>) -> (String, bool) {
    let width = tools.iter().map(|t| t.name.len()).max().unwrap_or(0);
    let lines = at_once(tools, |t| examined(t, width, root, build_dir));
    let healthy = lines.iter().all(|(_, usable)| *usable);
    (lines.into_iter().map(|(line, _)| line).collect(), healthy)
}

/// A CMake fragment that defines one target per tool that has a check and
/// per tier, each calling back into this executable, and hands the build
/// the path of each tool it calls. The consumer includes it. Without a
/// `prefix` it defines no target: a project whose own entry calls this
/// executable has a second name for each check in them.
///
/// The paths go into the fragment as quoted arguments and into a comment
/// line, which cannot carry every character.
pub fn cmake(
    project: &Project,
    exe: &Path,
    manifest: &Path,
    root: &Path,
    prefix: Option<&str>,
) -> Result<String, String> {
    for path in [exe, manifest, root] {
        fits(path)?;
    }
    let checks = project.tools.iter().filter(|t| t.check.is_some());
    let tools: Vec<&str> = checks.map(|t| t.name.as_str()).collect();
    let tiers: Vec<&str> = project.tiers.keys().map(String::as_str).collect();
    // The module's functions call toolkeeper as the targets do: its path
    // and the options that name the project are theirs to read.
    let mut out = format!(
        "# Generated by toolkeeper from {m}. Do not edit.\n\
         set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS \"{m}\")\n\
         set(_tk \"{e}\")\n\
         set(_tk_opts --manifest \"{m}\" --root \"{r}\" --build-dir \"${{CMAKE_BINARY_DIR}}\")\n\
         set_property(GLOBAL PROPERTY TOOLKEEPER_COMMAND \"{e}\")\n\
         set_property(GLOBAL PROPERTY TOOLKEEPER_OPTIONS --manifest \"{m}\" --root \"{r}\")\n",
        m = manifest.display(),
        e = exe.display(),
        r = root.display()
    );
    for (items, flag) in [(&tools, "--tool"), (&tiers, "--tier")] {
        let Some(prefix) = prefix.filter(|_| !items.is_empty()) else {
            continue;
        };
        let _ = write!(
            out,
            "foreach(_t IN ITEMS {})\n  \
               add_custom_target({prefix}${{_t}} \
               COMMAND ${{_tk}} run ${{_tk_opts}} {flag} ${{_t}}\n    \
                 USES_TERMINAL VERBATIM COMMENT \"toolkeeper: ${{_t}}\")\n\
             endforeach()\n",
            items.join(" ")
        );
    }
    for (name, args) in [
        ("all", "run ${_tk_opts}"),
        ("fix", "run ${_tk_opts} --fix"),
        ("doctor", "doctor ${_tk_opts}"),
    ] {
        let Some(prefix) = prefix else { break };
        let _ = writeln!(
            out,
            "add_custom_target({prefix}{name} COMMAND ${{_tk}} {args} USES_TERMINAL VERBATIM)"
        );
    }
    // The fragment is included into the project's own scope, so it takes
    // its variables out again. A project whose policies predate CMake 3.21
    // is left the loop variable too.
    out.push_str("unset(_t)\nunset(_tk)\nunset(_tk_opts)\n");
    let doctor = prefix.map_or("`toolkeeper doctor`".to_owned(), |p| format!("{p}doctor"));
    for t in project.tools.iter().filter(|t| t.build.is_some()) {
        out.push_str(&build_entry(t, root, &doctor)?);
    }
    let needy: Vec<&str> = project
        .tools
        .iter()
        .filter(|t| t.needs_compile_db)
        .map(|t| t.name.as_str())
        .collect();
    if !needy.is_empty() {
        // Asked at the directory's end: a project may set the variable
        // anywhere ahead of its targets.
        let _ = write!(
            out,
            "cmake_language(DEFER CALL cmake_language EVAL CODE [[\n\
             if(NOT CMAKE_EXPORT_COMPILE_COMMANDS)\n  \
               message(WARNING \"toolkeeper: {} needs compile_commands.json; \
               set CMAKE_EXPORT_COMPILE_COMMANDS to ON\")\n\
             endif()]])\n",
            needy.join(", ")
        );
    }
    Ok(out)
}

/// A configuration file of cmake-format's, as JSON, that declares each
/// function of the CMake module: how many words come first, which keywords
/// are flags, and whether another takes one value or several. Without it
/// cmake-format knows none of a call's keywords, and lays it out one word to
/// a line. Each declaration is read from the usage the function's comment
/// gives, so the module says once what a function takes.
pub fn declarations() -> String {
    let mut commands = serde_json::Map::new();
    for (_, text) in MODULE {
        for (name, usage) in usages(text) {
            commands.insert(name.to_owned(), declaration(usage));
        }
    }
    serde_json::json!({"parse": {"additional_commands": commands}}).to_string()
}

/// The files of the CMake package that `find_package(Toolkeeper)` reads, as
/// name and content: the configuration file that includes the module and
/// names `exe` as the executable its targets call, the version that
/// configuration answers for, which is any at or below this one, and the
/// module's files.
pub fn cmake_package(exe: &Path) -> Result<Vec<(&'static str, String)>, String> {
    fits(exe)?;
    let config = format!(
        "# Written by toolkeeper {VERSION}. Do not edit.\n\
         # The executable that wrote this package is the one its targets call,\n\
         # unless the build names another.\n\
         if(\"$CACHE{{TOOLKEEPER_EXECUTABLE}}\" STREQUAL \"\")\n  \
           set(TOOLKEEPER_EXECUTABLE \"{}\" CACHE FILEPATH\n      \
               \"The toolkeeper executable the targets call\" FORCE)\n\
         endif()\n\
         include(\"${{CMAKE_CURRENT_LIST_DIR}}/Toolkeeper.cmake\")\n",
        exe.display()
    );
    let version = format!(
        "# Written by toolkeeper {VERSION}. Do not edit.\n\
         set(PACKAGE_VERSION \"{VERSION}\")\n\
         if(PACKAGE_FIND_VERSION VERSION_GREATER PACKAGE_VERSION)\n  \
           set(PACKAGE_VERSION_COMPATIBLE FALSE)\n\
         else()\n  \
           set(PACKAGE_VERSION_COMPATIBLE TRUE)\n  \
           if(PACKAGE_FIND_VERSION VERSION_EQUAL PACKAGE_VERSION)\n    \
             set(PACKAGE_VERSION_EXACT TRUE)\n  \
           endif()\n\
         endif()\n"
    );
    let mut files = vec![
        ("ToolkeeperConfig.cmake", config),
        ("ToolkeeperConfigVersion.cmake", version),
    ];
    files.extend(
        MODULE
            .iter()
            .map(|(name, text)| (*name, (*text).to_owned())),
    );
    Ok(files)
}

/// A make fragment that defines one target per tool and per tier. It names
/// the executable and the manifest as the caller gave them, so a project may
/// commit the fragment: `TOOLKEEPER` and `TOOLKEEPER_OPTS` are the project's
/// to override, and `ARGS` adds arguments to a single tool.
///
/// The paths go into a variable and a comment line, where a `#` or a line
/// break would end them.
pub fn make(
    project: &Project,
    manifest: &str,
    root: Option<&str>,
    prefix: &str,
) -> Result<String, String> {
    for path in std::iter::once(manifest).chain(root) {
        carried(
            path,
            &['#', '\n', '\r'],
            "a # or a line break, which a make fragment",
        )?;
    }
    let mut opts = format!("--manifest {}", make_word(manifest));
    if let Some(root) = root {
        let _ = write!(opts, " --root {}", make_word(root));
    }
    let mut out = format!(
        "# Generated by toolkeeper from {manifest}. Do not edit.\n\
         # Add arguments to one tool with ARGS: make {prefix}<tool> ARGS=\"...\"\n\
         TOOLKEEPER ?= toolkeeper\n\
         TOOLKEEPER_OPTS ?= {opts}\n\n"
    );
    let run = "run $(TOOLKEEPER_OPTS)";
    let mut rules = vec![
        ("all", run.to_owned()),
        ("fix", format!("{run} --fix")),
        ("doctor", "doctor $(TOOLKEEPER_OPTS)".to_owned()),
    ];
    for tier in project.tiers.keys() {
        rules.push((tier, format!("{run} --tier {tier}")));
    }
    // A provided tool is not run, so it has no target.
    for tool in project.tools.iter().filter(|t| t.check.is_some()) {
        // `value` gives ARGS's text without a reference to it, which a make
        // told to warn of undefined variables reports when none is given.
        let args = format!("{run} --tool {} $(if $(value ARGS),-- $(ARGS))", tool.name);
        rules.push((&tool.name, args));
    }
    let names: Vec<String> = rules.iter().map(|(n, _)| format!("{prefix}{n}")).collect();
    let _ = writeln!(out, ".PHONY: {}\n", names.join(" "));
    for (name, args) in rules {
        let _ = writeln!(out, "{prefix}{name}:\n\t@$(TOOLKEEPER) {args}");
    }
    Ok(out)
}

/// The directory under the project root that holds the generated image
/// files: `[image] dir`, or the root itself. The compose file reaches the
/// root by counting that directory's depth, so it is plain names only.
pub fn image_dir(project: &Project) -> Result<&Path, String> {
    let dir = Path::new(project.image.dir.as_deref().unwrap_or(""));
    if dir
        .components()
        .any(|c| !matches!(c, std::path::Component::Normal(_)))
    {
        return Err(format!(
            "[image] dir `{}` must be a directory under the project root, without `.` or `..`",
            dir.display()
        ));
    }
    Ok(dir)
}

/// The generated image files, as name and content. `digest` is given each
/// image and each archive the Dockerfile names, and returns the digest
/// written beside it there, or none to have the name alone.
pub fn image(
    project: &Project,
    digest: impl FnMut(&str) -> Result<Option<String>, String>,
) -> Result<[(&'static str, String); 2], String> {
    // Each is part of an image reference, written as it is into a line of
    // the Dockerfile or of the compose file: letters, digits and the marks
    // a reference holds, none of which either file reads as its own.
    let image = &project.image;
    for (key, value) in [
        ("base", &image.base),
        ("node", &image.node),
        ("name", &image.name),
    ] {
        let plain = |c: char| c.is_ascii_alphanumeric() || "._-/:@".contains(c);
        if value.as_deref().is_some_and(|v| {
            !v.starts_with(|c: char| c.is_ascii_alphanumeric()) || !v.chars().all(plain)
        }) {
            return Err(format!(
                "[image] {key} takes letters, digits and . _ - / : @ only, beginning with a \
                 letter or digit"
            ));
        }
    }
    let mount = match image_dir(project)?.components().count() {
        0 => ".".to_owned(),
        depth => vec![".."; depth].join("/"),
    };
    let dockerfile = dockerfile(project, digest)?;
    let compose = compose(project, &dockerfile, &mount);
    Ok([(DOCKERFILE, dockerfile), (COMPOSE, compose)])
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{MODULE, declarations, fnv1a, image_ref, package};

    /// @test A package recipe is filled from the wanted version, or loses
    /// its versioned tail when none is wanted.
    #[test]
    fn a_recipe_takes_the_wanted_version_or_drops_its_tail() {
        assert_eq!(
            package("clang-format-{major}", Some("21.1")),
            "clang-format-21"
        );
        assert_eq!(package("clang-format-{major}", None), "clang-format");
        assert_eq!(package("black=={version}", Some("24.8.0")), "black==24.8.0");
        assert_eq!(package("black=={version}", Some("24")), "black==24.*");
        assert_eq!(package("black=={version}", None), "black");
        assert_eq!(package("cppcheck", Some("2.13")), "cppcheck");
        assert_eq!(package("ccache={given}*", Some("4.9")), "ccache=4.9*");
        assert_eq!(package("ccache={given}*", None), "ccache");
    }

    /// @test An image recipe takes the version as written, or the tag `latest`.
    #[test]
    fn an_image_recipe_takes_the_version_as_written_or_the_latest_tag() {
        let recipe = "ghcr.io/gitleaks/gitleaks:v{version}";
        assert_eq!(
            image_ref(recipe, Some("8.30.1")),
            "ghcr.io/gitleaks/gitleaks:v8.30.1"
        );
        assert_eq!(image_ref(recipe, None), "ghcr.io/gitleaks/gitleaks:latest");
    }

    /// The three lists of the first call of `cmake_parse_arguments` in
    /// `code`, sorted; empty where there is none.
    fn parsed(code: &str) -> [Vec<&str>; 3] {
        let call = code.split_once("cmake_parse_arguments(");
        let call = call.map_or("", |(_, rest)| rest.split(')').next().unwrap());
        let list = |i| {
            let words = call.split('"').nth(i).unwrap_or_default().split(';');
            let mut words: Vec<_> = words.filter(|w| !w.is_empty()).collect();
            words.sort_unstable();
            words
        };
        [list(1), list(3), list(5)]
    }

    /// @test Each public function of the CMake module is declared to
    /// cmake-format, with the keywords its own code parses: the flags, those
    /// with one value and those with several.
    #[test]
    fn cmake_format_is_told_what_each_function_parses() {
        let told: serde_json::Value = serde_json::from_str(&declarations()).unwrap();
        let told = told["parse"]["additional_commands"].as_object().unwrap();
        let module: String = MODULE.iter().map(|(_, text)| *text).collect();
        let mut functions = 0;
        for part in module.split("\nfunction(toolkeeper_").skip(1) {
            let body = part.split("\nendfunction()").next().unwrap();
            let name = body.split([' ', ')']).next().unwrap();
            let wanted = parsed(body);
            let entry = &told[&format!("toolkeeper_{name}")];
            let flags = entry["flags"].as_array().unwrap().iter();
            let mut flags: Vec<_> = flags.map(|f| f.as_str().unwrap()).collect();
            flags.sort_unstable();
            let with = |one: bool| {
                let all = entry["kwargs"].as_object().unwrap().iter();
                let some = all.filter(|(_, count)| (**count == 1) == one);
                let mut some: Vec<_> = some.map(|(word, _)| word.as_str()).collect();
                some.sort_unstable();
                some
            };
            assert_eq!([flags, with(true), with(false)], wanted, "{name}");
            functions += 1;
        }
        assert_eq!(told.len(), functions);
        assert_eq!(told["toolkeeper_upx"]["pargs"], 1);
        assert_eq!(told["toolkeeper_sanitizers"]["pargs"], "*");
        // A flag of a function declared with no leading word stops
        // cmake-format 0.6.13, so none that has a flag is declared so.
        for (name, entry) in told {
            let flags = entry["flags"].as_array().unwrap();
            assert!(flags.is_empty() || entry["pargs"] != 0, "{name}");
        }
        assert_eq!(told["toolkeeper_init"]["pargs"], "*");
        assert_eq!(told["toolkeeper_ccache"]["pargs"], "*");
    }

    /// @test The hash agrees with the published FNV-1a test vectors.
    #[test]
    fn the_hash_matches_the_published_fnv1a_vectors() {
        assert_eq!(fnv1a(""), 0xcbf2_9ce4_8422_2325);
        assert_eq!(fnv1a("a"), 0xaf63_dc4c_8601_ec8c);
        assert_eq!(fnv1a("foobar"), 0x8594_4171_f739_67e8);
    }
}
