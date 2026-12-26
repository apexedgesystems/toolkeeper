//! What toolkeeper writes for other programs and for people: the tool table,
//! the health report, the CMake and make fragments and the image files.

use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::path::Path;

use crate::manifest::{OnFinding, Project, Recipe, Tool};
use crate::run::{usable, version_ok, which};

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

/// The script that installs the image's distribution packages: git, what
/// the other kinds of tool load, `[image] packages`, and each apt tool, from
/// its own repository when it has one. The image keeps it, so an image that
/// copies `PREFIX` installs the same packages by running it.
fn apt_script(project: &Project) -> Result<String, String> {
    let mut first = vec!["ca-certificates".to_owned(), "git".to_owned()];
    let (mut apt, mut repos) = (Vec::new(), Vec::new());
    for t in &project.tools {
        let version = t.version.as_deref();
        match &t.recipe {
            Recipe::Apt {
                package: name,
                repo,
            } => {
                apt.push(package(name, version));
                // An unversioned tool is the distribution's own package.
                if let (Some((key, source)), Some(_)) = (repo, version) {
                    repos.push((key.clone(), package(source, version)));
                }
            }
            Recipe::Pip(_) => first.push("python3-venv".to_owned()),
            // The node binary is taken alone from its image, and from node
            // 25 on it loads this library, which the base images do not hold.
            Recipe::Npm(_) => first.push("libatomic1".to_owned()),
            _ => {}
        }
    }
    repos.sort_unstable();
    repos.dedup();
    first.extend(extra_packages(project)?);
    if repos.is_empty() {
        // Without a repository to add first, one command installs everything.
        first.append(&mut apt);
    } else {
        first.push("curl".to_owned());
    }
    let install = "apt-get update\n\
         DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \\\n      ";
    let mut out = format!(
        "#!/bin/sh\n\
         # Written by toolkeeper: installs the distribution packages of the\n\
         # manifest's tools. Run as root, in the image the tools are copied to.\n\
         set -eu\n{install}{}\n",
        lines(first)
    );
    if !repos.is_empty() {
        // `{codename}` in a source line is the base image's release name.
        out.push_str(". /etc/os-release\n");
        // A repository the image has already, as one that copies the tools
        // directory may, is left as it is: apt refuses a source named twice
        // with two keys. It is known by its line without the scheme.
        for (i, (key, source)) in repos.iter().enumerate() {
            let source = source.replace("{codename}", "${VERSION_CODENAME}");
            let known = source.split_once("://").map_or(&*source, |(_, rest)| rest);
            let _ = write!(
                out,
                "if ! grep -rqsF \"{known}\" /etc/apt/sources.list \
                 /etc/apt/sources.list.d; then\n  \
                   curl -fsSL --retry 5 -o /etc/apt/keyrings/toolkeeper-{i}.asc {key}\n  \
                   echo \"deb [signed-by=/etc/apt/keyrings/toolkeeper-{i}.asc] \
                   {source}\" \\\n      \
                     > /etc/apt/sources.list.d/toolkeeper-{i}.list\nfi\n"
            );
        }
        let _ = writeln!(out, "{install}{}", lines(apt));
    }
    Ok(out + "rm -rf /var/lib/apt/lists/*\n")
}

/// Copied tools and toolkeeper go into one directory of the image, where a
/// second file of a name replaces the first: each name there has one owner,
/// and a manifest that gives one two is refused before an image is asked
/// its digest.
fn one_owner(project: &Project) -> Result<(), String> {
    let mut owners = BTreeMap::from([("toolkeeper", "toolkeeper itself".to_owned())]);
    for t in &project.tools {
        if let Recipe::Copy { bin, .. } = &t.recipe {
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

/// A Dockerfile that installs the manifest's tools from their catalogue
/// recipes, all but the distribution packages under `PREFIX`, and builds
/// toolkeeper. Each image it names is written as `pinned` returns it.
fn dockerfile(
    project: &Project,
    mut pinned: impl FnMut(&str) -> Result<String, String>,
) -> Result<String, String> {
    let (mut pip, mut npm, mut rust, mut toolchain) = (Vec::new(), Vec::new(), Vec::new(), None);
    let mut layers = String::new();
    one_owner(project)?;
    for t in &project.tools {
        let version = t.version.as_deref();
        match &t.recipe {
            Recipe::Copy { image, path, bin } => {
                // The executable's name ends the line's last word, a path
                // under `PREFIX`: a file name, with nothing that leaves that
                // directory or that a Dockerfile reads as more.
                if !crate::manifest::target_name(bin) || bin.starts_with('.') {
                    return Err(format!(
                        "tool `{}`: the image copies it under its executable's name, which must \
                         be a file name of letters, digits and . _ + -",
                        t.name
                    ));
                }
                let from = pinned(&image_ref(image, version))?;
                let _ = writeln!(layers, "COPY --from={from} {path} {PREFIX}/bin/{bin}");
            }
            Recipe::Pip(name) => {
                pip.push(package(name, version));
                pip.extend(t.with.iter().cloned());
            }
            Recipe::Npm(name) => {
                npm.push(package(name, version));
                npm.extend(t.with.iter().cloned());
            }
            Recipe::Rustup(component) => {
                if *toolchain.get_or_insert(version) != version {
                    return Err(format!(
                        "tool `{}`: the Rust toolchain tools name different versions",
                        t.name
                    ));
                }
                rust.push(component.clone());
            }
            Recipe::Apt { .. } | Recipe::Builtin | Recipe::Project => {}
        }
    }
    let mut out = format!(
        "# Generated by toolkeeper {VERSION} from the project manifest. Do not edit.\n{}",
        source_stage(project, &pinned(BUILDER)?)?
    );
    if !pip.is_empty() {
        // Ahead of the copied tools, so a new version of one of those
        // leaves the Python layer in the build cache.
        let install = format!(
            "RUN python3 -m venv {PREFIX}/python \\\n \
              && {PREFIX}/python/bin/pip install --no-cache-dir \\\n      \
                   {}\n",
            lines(pip)
        );
        layers.insert_str(0, &install);
    }
    if !npm.is_empty() {
        let node = format!("node:{}", project.image.node.as_deref().unwrap_or(NODE));
        let _ = write!(
            out,
            "FROM {} AS node\n\
             RUN npm install --global --prefix {PREFIX}/node \\\n      \
                   {} \\\n \
              && cp /usr/local/bin/node {PREFIX}/node/bin/\n",
            pinned(&node)?,
            lines(npm)
        );
        let _ = writeln!(layers, "COPY --from=node {PREFIX}/node {PREFIX}/node");
    }
    if !rust.is_empty() {
        let tag = toolchain.flatten().map(|v| format!("{v}-"));
        let _ = write!(
            out,
            "FROM {} AS rust\n\
             RUN rustup component add {} \\\n \
              && mv \"$(rustc --print sysroot)\" /opt/rust\n",
            pinned(&format!("rust:{}slim", tag.unwrap_or_default()))?,
            lines(rust)
        );
        // The toolchain alone, with no rustup: called directly its tools
        // read no toolchain file, so no run fetches a toolchain or a
        // component. cargo keeps what it writes under the home directory
        // of whoever runs it.
        let _ = writeln!(layers, "COPY --from=rust /opt/rust {PREFIX}/rust");
    }
    // The empty line ends the script for hadolint, which reads no
    // instruction straight after one. The path is the same whatever the
    // manifest holds. The toolchain is ahead of the base image's entries:
    // toolkeeper looks cargo and rustfmt up by those names only, so the ones
    // it runs, and the rustc beside them that gives the version, are these
    // and not any the base image holds. The Python environment and node are
    // behind them, so the base image's python3, pip and node stay its own.
    // The image runs as an ordinary user by number, which needs no account
    // on any base; the compose service names the caller's in its place.
    let _ = write!(
        out,
        "FROM {}\n\
         COPY <<'EOF' {PREFIX}/apt.sh\n\
         {}EOF\n\n\
         RUN sh {PREFIX}/apt.sh \\\n \
          && git config --system --add safe.directory '*'\n\
         {layers}\
         COPY --from=toolkeeper /toolkeeper {PREFIX}/bin/toolkeeper\n\
         ENV PATH=\"{PREFIX}/bin:{PREFIX}/rust/bin:${{PATH}}:\
         {PREFIX}/python/bin:{PREFIX}/node/bin\"\n\
         USER 1000:1000\n",
        pinned(project.image.base.as_deref().unwrap_or("ubuntu:24.04"))?,
        apt_script(project)?
    );
    Ok(out)
}

/// A compose file with one service that builds the Dockerfile beside it,
/// mounts the project and runs toolkeeper. `mount` is the project root as
/// seen from the compose file's directory. The service runs under docker's
/// init: as the container's first process toolkeeper would be sent no
/// interrupt or termination signal it has no handler for, and a run that
/// is interrupted would go on to its end.
fn compose(project: &Project, dockerfile: &str, mount: &str) -> String {
    let name = project.image.name.as_deref().unwrap_or("toolkeeper-tools");
    format!(
        "# Generated by toolkeeper {VERSION} from the project manifest. Do not edit.\n\
         # The tag is a hash of {DOCKERFILE}: it changes when the image would.\n\
         # The project is named: under the directory's name docker counts the\n\
         # containers of a compose file beside this one as this one's orphans.\n\
         name: toolkeeper\n\
         services:\n  \
           toolkeeper:\n    \
             image: ${{TOOLKEEPER_IMAGE:-{name}}}:{:016x}\n    \
             build:\n      \
               context: .\n      \
               dockerfile: {DOCKERFILE}\n    \
             init: true\n    \
             user: \"${{TOOLKEEPER_UID:-1000}}:${{TOOLKEEPER_GID:-1000}}\"\n    \
             environment:\n      \
               HOME: /tmp\n    \
             working_dir: /work\n    \
             volumes:\n      \
               - {mount}:/work\n    \
             entrypoint: [\"toolkeeper\"]\n",
        fnv1a(dockerfile)
    )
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

/// The lines of a CMake fragment for one provided tool, which has no
/// target. Its path goes into a cache variable, which every directory and
/// function of the build reads, when the tool is one a run would call
/// usable: installed, at the wanted version. Otherwise the configure step
/// says so and names the target that says why.
///
/// An ordinary variable of the same name hides a cache entry from the
/// scope that set it and from every scope below, and nothing written here
/// can remove it from a caller's scope. With the cache entry taken away
/// first, the name is defined only where such a variable is, under every
/// policy setting, so one that would hide what the manifest chose stops
/// the configure step.
fn provided_entry(t: &Tool, root: &Path, prefix: &str) -> Result<String, String> {
    let var = format!(
        "TOOLKEEPER_{}_EXECUTABLE",
        t.name.to_uppercase().replace('-', "_")
    );
    let hidden = format!(
        "toolkeeper: {var} is set as an ordinary variable, ${{{var}}}, which hides the cache entry"
    );
    let mut out = String::new();
    let _ = match usable(t, root, None) {
        Ok(path) => {
            fits(&path)?;
            let path = path.display();
            writeln!(
                out,
                "unset({var} CACHE)\n\
                 if(DEFINED {var} AND NOT \"${{{var}}}\" STREQUAL \"{path}\")\n  \
                   message(FATAL_ERROR \"{hidden} of the {} the manifest names, {path}: \
                   remove that set()\")\n\
                 endif()\n\
                 set({var} \"{path}\" CACHE FILEPATH \"found by toolkeeper\" FORCE)",
                t.name
            )
        }
        Err(_) => writeln!(
            out,
            "unset({var} CACHE)\n\
             if(DEFINED {var})\n  \
               message(FATAL_ERROR \"{hidden}, and the manifest's {} is not usable here: \
               remove that set(); {prefix}doctor says why\")\n\
             endif()\n\
             message(STATUS \"toolkeeper: {} is not usable here; {prefix}doctor says why\")",
            t.name, t.name
        ),
    };
    Ok(out)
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

/// Check that each tool is installed at the wanted version, and when a
/// build directory is given, that it holds the compile database a tool
/// needs. Returns the report and whether every tool is usable.
pub fn doctor(tools: &[&Tool], root: &Path, build_dir: Option<&Path>) -> (String, bool) {
    let width = tools.iter().map(|t| t.name.len()).max().unwrap_or(0);
    let mut out = String::new();
    let mut healthy = true;
    for t in tools {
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
            .and_then(|p| t.installed_version(p));
        let no_db = t.needs_compile_db
            && build_dir.is_some_and(|d| !d.join("compile_commands.json").is_file());
        let verdict = match (&path, wanted, found.as_deref()) {
            (None, _, _) => "MISSING",
            (Some(_), Some(w), Some(f)) if !version_ok(w, f) => "WRONG VERSION",
            (Some(_), Some(_), None) => "VERSION UNKNOWN",
            _ if no_db => "NO COMPILE DB",
            _ => "ok",
        };
        healthy &= verdict == "ok";
        let _ = writeln!(
            out,
            "{:<width$}  wanted {:<8}  found {:<10}  {:<15}  {}",
            t.name,
            wanted.unwrap_or("any"),
            found.as_deref().unwrap_or("-"),
            verdict,
            path.as_deref()
                .map_or_else(|| "-".into(), |p| p.display().to_string())
        );
    }
    (out, healthy)
}

/// A CMake fragment that defines one target per tool and per tier, each
/// calling back into this executable, and hands the build the path of each
/// provided tool. The consumer includes it.
///
/// The paths go into the fragment as quoted arguments and into a comment
/// line, which cannot carry every character.
pub fn cmake(
    project: &Project,
    exe: &Path,
    manifest: &Path,
    root: &Path,
    prefix: &str,
) -> Result<String, String> {
    for path in [exe, manifest, root] {
        fits(path)?;
    }
    let (provided, tools): (Vec<&Tool>, Vec<&Tool>) =
        project.tools.iter().partition(|t| t.check.is_none());
    let tools: Vec<&str> = tools.iter().map(|t| t.name.as_str()).collect();
    let tiers: Vec<&str> = project.tiers.keys().map(String::as_str).collect();
    let mut out = format!(
        "# Generated by toolkeeper from {m}. Do not edit.\n\
         set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS \"{m}\")\n\
         set(_tk \"{e}\")\n\
         set(_tk_opts --manifest \"{m}\" --root \"{r}\" --build-dir \"${{CMAKE_BINARY_DIR}}\")\n",
        m = manifest.display(),
        e = exe.display(),
        r = root.display()
    );
    for (items, flag) in [(&tools, "--tool"), (&tiers, "--tier")] {
        if items.is_empty() {
            continue;
        }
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
        let _ = writeln!(
            out,
            "add_custom_target({prefix}{name} COMMAND ${{_tk}} {args} USES_TERMINAL VERBATIM)"
        );
    }
    // The fragment is included into the project's own scope, so it takes
    // its variables out again. A project whose policies predate CMake 3.21
    // is left the loop variable too.
    out.push_str("unset(_t)\nunset(_tk)\nunset(_tk_opts)\n");
    for t in provided {
        out.push_str(&provided_entry(t, root, prefix)?);
    }
    let needy: Vec<&str> = project
        .tools
        .iter()
        .filter(|t| t.needs_compile_db)
        .map(|t| t.name.as_str())
        .collect();
    if !needy.is_empty() {
        let _ = write!(
            out,
            "if(NOT CMAKE_EXPORT_COMPILE_COMMANDS)\n  \
               message(WARNING \"toolkeeper: {} needs compile_commands.json; \
               set CMAKE_EXPORT_COMPILE_COMMANDS to ON\")\n\
             endif()\n",
            needy.join(", ")
        );
    }
    Ok(out)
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

/// The generated image files, as name and content. `pinned` is given each image
/// the Dockerfile names and returns the reference written there.
pub fn image(
    project: &Project,
    pinned: impl FnMut(&str) -> Result<String, String>,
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
    let dockerfile = dockerfile(project, pinned)?;
    let compose = compose(project, &dockerfile, &mount);
    Ok([(DOCKERFILE, dockerfile), (COMPOSE, compose)])
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{fnv1a, image_ref, package};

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

    /// @test The hash agrees with the published FNV-1a test vectors.
    #[test]
    fn the_hash_matches_the_published_fnv1a_vectors() {
        assert_eq!(fnv1a(""), 0xcbf2_9ce4_8422_2325);
        assert_eq!(fnv1a("a"), 0xaf63_dc4c_8601_ec8c);
        assert_eq!(fnv1a("foobar"), 0x8594_4171_f739_67e8);
    }
}
