//! What toolkeeper writes for other programs and for people: the tool table,
//! the health report, the CMake and make fragments and the image files.

use std::fmt::Write as _;
use std::path::Path;

use crate::manifest::{OnFinding, Project, Recipe, Tool};
use crate::run::version_ok;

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

/// Goes above each apt layer. Packages come at the version the base image's
/// release carries, which is the lint rule this line answers.
const UNPINNED: &str = "# hadolint ignore=DL3008\n";

/// The node image that node tools are installed with, when none is named.
const NODE: &str = "22-bookworm-slim";

/* ----------------------------- Helpers ----------------------------- */

/// `text` as one word of a make recipe line: quoted for the shell, with `$`
/// doubled so make leaves it alone.
fn make_word(text: &str) -> String {
    format!("'{}'", text.replace('\'', "'\\''").replace('$', "$$"))
}

/// Refuse `path` when it holds one of `bad`, the characters `what` cannot
/// carry. The path is shown escaped, on one line.
fn carried(path: &str, bad: &[char], what: &str) -> Result<(), String> {
    if path.contains(bad) {
        return Err(format!("{path:?} holds {what} cannot carry"));
    }
    Ok(())
}

/// A package name from a catalogue recipe: `{major}` and `{version}` filled
/// from the wanted version, or the versioned tail dropped when none is wanted.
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
            recipe.replace("{major}", major).replace("{version}", &full)
        }
        None => recipe
            .find(['{'])
            .map_or(recipe, |i| recipe[..i].trim_end_matches(['-', '=', '@']))
            .to_owned(),
    }
}

/// An image reference from a catalogue recipe: `{version}` filled as written,
/// or the tag dropped when no version is wanted.
fn image_ref(recipe: &str, version: Option<&str>) -> String {
    match version {
        Some(v) => recipe.replace("{version}", v),
        None => recipe
            .rsplit_once(':')
            .map_or(recipe, |(repository, _)| repository)
            .to_owned(),
    }
}

/// 64-bit FNV-1a. Names an image by its recipe; it is a cache key and gives
/// no protection against a deliberately colliding file.
fn fnv1a(text: &str) -> u64 {
    text.bytes().fold(0xcbf2_9ce4_8422_2325, |hash, byte| {
        (hash ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3)
    })
}

/// The stage that builds toolkeeper from its repository, which the build
/// argument `TOOLKEEPER` can replace with an image holding `/toolkeeper`.
fn source_stage(project: &Project) -> Result<String, String> {
    let git = project
        .image
        .toolkeeper_git
        .as_deref()
        .unwrap_or(REPOSITORY);
    let rev = project.image.toolkeeper_rev.as_deref();
    // Each value is one single-quoted word of the stage's command, so the
    // shell passes it on as written; a quote would end the word, and a
    // backslash at a line's end would join the Dockerfile's next line.
    for (key, value) in [("toolkeeper_git", Some(git)), ("toolkeeper_rev", rev)] {
        let plain = |c: char| c.is_ascii_graphic() && !"'\\".contains(c);
        if value.is_some_and(|v| v.is_empty() || !v.chars().all(plain)) {
            return Err(format!(
                "[image] {key} takes no spaces, single quotes or backslashes"
            ));
        }
    }
    let at = rev.map_or_else(|| format!("--tag v{VERSION}"), |r| format!("--rev '{r}'"));
    Ok(format!(
        "# toolkeeper is built from its repository. To use one built already,\n\
         # pass --build-arg TOOLKEEPER=<an image holding /toolkeeper>.\n\
         ARG TOOLKEEPER=toolkeeper-source\n\
         FROM {BUILDER} AS toolkeeper-source\n\
         RUN cargo install --locked --root /opt/build --git '{git}' {at} toolkeeper \\\n \
          && mv /opt/build/bin/toolkeeper /toolkeeper\n\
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

/// `items` sorted, without repeats, one per continued line.
fn lines(mut items: Vec<String>) -> String {
    items.sort_unstable();
    items.dedup();
    items.join(" \\\n      ")
}

/// A Dockerfile that installs the manifest's tools from their catalogue
/// recipes, builds toolkeeper, and names the tools the catalogue has no
/// recipe for.
fn dockerfile(project: &Project) -> Result<String, String> {
    let (mut apt, mut repos, mut pip, mut npm) = (Vec::new(), Vec::new(), Vec::new(), Vec::new());
    let (mut copy, mut custom) = (String::new(), Vec::new());
    let (mut rust, mut toolchain) = (Vec::new(), None);
    for t in &project.tools {
        let version = t.version.as_deref();
        match &t.recipe {
            Recipe::Copy { image, path } => {
                let _ = writeln!(
                    copy,
                    "COPY --from={} {path} /usr/local/bin/{}",
                    image_ref(image, version),
                    t.bin
                );
            }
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
            Recipe::Builtin => {}
            Recipe::Project => custom.push(t.name.as_str()),
        }
    }
    repos.sort_unstable();
    repos.dedup();

    let mut first = vec!["ca-certificates".to_owned(), "git".to_owned()];
    if !repos.is_empty() {
        first.push("curl".to_owned());
    }
    if !pip.is_empty() {
        first.push("python3-venv".to_owned());
    }
    if !npm.is_empty() {
        // The node binary is copied alone from its image, and from node 25
        // on it loads this library, which the base images do not hold.
        first.push("libatomic1".to_owned());
    }
    first.extend(extra_packages(project)?);
    // Without a repository to add first, one layer installs everything.
    if repos.is_empty() {
        first.append(&mut apt);
    }

    let install = "apt-get update \\\n \
          && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \\\n      ";
    let base = project.image.base.as_deref().unwrap_or("ubuntu:24.04");
    let mut out = format!(
        "# Generated by toolkeeper {VERSION} from the project manifest. Do not edit.\n{}",
        source_stage(project)?
    );
    if !npm.is_empty() {
        let _ = write!(
            out,
            "FROM node:{} AS node\n\
             RUN npm install --global --prefix /opt/node \\\n      \
                   {}\n",
            project.image.node.as_deref().unwrap_or(NODE),
            lines(npm.clone())
        );
    }
    if !rust.is_empty() {
        let tag = toolchain
            .flatten()
            .map_or_else(|| "slim".to_owned(), |v| format!("{v}-slim"));
        let _ = write!(
            out,
            "FROM rust:{tag} AS rust\n\
             RUN rustup component add {} \\\n \
              && mv \"$(rustc --print sysroot)\" /opt/rust\n",
            lines(rust.clone())
        );
    }
    let _ = write!(
        out,
        "FROM {base}\n\
         {UNPINNED}\
         RUN {install}{} \\\n \
          && rm -rf /var/lib/apt/lists/* \\\n \
          && git config --system --add safe.directory '*'\n",
        lines(first)
    );
    if !repos.is_empty() {
        // `{codename}` in a source line is the base image's release name.
        out.push_str(UNPINNED);
        out.push_str("RUN . /etc/os-release \\\n");
        for (i, (key, source)) in repos.iter().enumerate() {
            let _ = write!(
                out,
                " && curl -fsSL --retry 5 -o /etc/apt/keyrings/toolkeeper-{i}.asc {key} \\\n \
                  && echo \"deb [signed-by=/etc/apt/keyrings/toolkeeper-{i}.asc] {}\" \\\n      \
                       > /etc/apt/sources.list.d/toolkeeper-{i}.list \\\n",
                source.replace("{codename}", "${VERSION_CODENAME}")
            );
        }
        let _ = write!(
            out,
            " && {install}{} \\\n \
              && rm -rf /var/lib/apt/lists/*\n",
            lines(apt)
        );
    }
    if !pip.is_empty() {
        let _ = write!(
            out,
            "RUN python3 -m venv /opt/toolkeeper \\\n \
              && /opt/toolkeeper/bin/pip install --no-cache-dir \\\n      \
                   {}\n\
             ENV PATH=\"${{PATH}}:/opt/toolkeeper/bin\"\n",
            lines(pip)
        );
    }
    if !npm.is_empty() {
        out.push_str(
            "COPY --from=node /usr/local/bin/node /usr/local/bin/node\n\
             COPY --from=node /opt/node /opt/node\n\
             ENV PATH=\"${PATH}:/opt/node/bin\"\n",
        );
    }
    if !rust.is_empty() {
        // The toolchain alone, first on the path. toolkeeper looks cargo and
        // rustfmt up by those names only, so the ones it runs, and the
        // rustc beside them that gives the version, are these and not any
        // the base image holds, a rustup there included. Called directly
        // they read no toolchain file, so no run fetches a toolchain or a
        // component. cargo keeps what it
        // writes under the home directory of whoever runs it.
        out.push_str(
            "COPY --from=rust /opt/rust /opt/rust\n\
             ENV PATH=\"/opt/rust/bin:${PATH}\"\n",
        );
    }
    out.push_str(&copy);
    out.push_str("COPY --from=toolkeeper /toolkeeper /usr/local/bin/toolkeeper\n");
    if !custom.is_empty() {
        let _ = writeln!(
            out,
            "# Project commands, not installed here: {}",
            custom.join(", ")
        );
    }
    Ok(out)
}

/// A compose file with one service that builds the Dockerfile beside it,
/// mounts the project and runs toolkeeper. `mount` is the project root as
/// seen from the compose file's directory.
fn compose(project: &Project, dockerfile: &str, mount: &str) -> String {
    let name = project.image.name.as_deref().unwrap_or("toolkeeper-tools");
    format!(
        "# Generated by toolkeeper {VERSION} from the project manifest. Do not edit.\n\
         # The tag is a hash of {DOCKERFILE}: it changes when the image would.\n\
         services:\n  \
           toolkeeper:\n    \
             image: ${{TOOLKEEPER_IMAGE:-{name}}}:{:016x}\n    \
             build:\n      \
               context: .\n      \
               dockerfile: {DOCKERFILE}\n    \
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

/* ----------------------------- API ----------------------------- */

/// The tools with their tiers and policy, one per line.
pub fn list(tools: &[&Tool]) -> String {
    let width = tools.iter().map(|t| t.name.len()).max().unwrap_or(0);
    let mut out = String::new();
    for t in tools {
        let policy = if t.on_finding == OnFinding::Fail {
            "fail"
        } else {
            "report"
        };
        let kind = if t.recipe == Recipe::Project {
            "custom"
        } else {
            "catalogue"
        };
        let _ = writeln!(
            out,
            "{:<width$}  {:<8}  {:<6}  {:<9}  {}",
            t.name,
            t.version.as_deref().unwrap_or("any"),
            policy,
            kind,
            t.tiers.join(" ")
        );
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
        let path = t.locate(root);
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
/// calling back into this executable. The consumer includes it.
///
/// The three paths go into the fragment as quoted arguments and into a
/// comment line, which cannot carry every character.
pub fn cmake(
    project: &Project,
    exe: &Path,
    manifest: &Path,
    root: &Path,
    prefix: &str,
) -> Result<String, String> {
    for path in [exe, manifest, root] {
        carried(
            &path.to_string_lossy(),
            &['"', '\\', '$', ';', '[', ']', '\n', '\r'],
            "a quote, backslash, dollar, semicolon, square bracket or line break, which a CMake \
             fragment",
        )?;
    }
    let tools: Vec<&str> = project.tools.iter().map(|t| t.name.as_str()).collect();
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
               add_custom_target({prefix}${{_t}} COMMAND ${{_tk}} run ${{_tk_opts}} {flag} ${{_t}}\n    \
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
    let mut names = vec!["all".to_owned(), "fix".to_owned(), "doctor".to_owned()];
    names.extend(project.tiers.keys().cloned());
    names.extend(project.tools.iter().map(|t| t.name.clone()));
    let _ = writeln!(
        out,
        ".PHONY: {}\n",
        names
            .iter()
            .map(|n| format!("{prefix}{n}"))
            .collect::<Vec<_>>()
            .join(" ")
    );
    let _ = write!(
        out,
        "{prefix}all:\n\t@$(TOOLKEEPER) run $(TOOLKEEPER_OPTS)\n\
         {prefix}fix:\n\t@$(TOOLKEEPER) run $(TOOLKEEPER_OPTS) --fix\n\
         {prefix}doctor:\n\t@$(TOOLKEEPER) doctor $(TOOLKEEPER_OPTS)\n"
    );
    for tier in project.tiers.keys() {
        let _ = write!(
            out,
            "{prefix}{tier}:\n\t@$(TOOLKEEPER) run $(TOOLKEEPER_OPTS) --tier {tier}\n"
        );
    }
    for tool in &project.tools {
        let _ = write!(
            out,
            "{prefix}{0}:\n\t@$(TOOLKEEPER) run $(TOOLKEEPER_OPTS) --tool {0} $(if $(ARGS),-- $(ARGS))\n",
            tool.name
        );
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

/// The generated image files, as name and content.
pub fn image(project: &Project) -> Result<[(&'static str, String); 2], String> {
    let mount = match image_dir(project)?.components().count() {
        0 => ".".to_owned(),
        depth => vec![".."; depth].join("/"),
    };
    let dockerfile = dockerfile(project)?;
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
    }

    /// @test An image recipe takes the version as written, or loses its tag.
    #[test]
    fn an_image_recipe_takes_the_version_as_written_or_drops_its_tag() {
        let recipe = "ghcr.io/gitleaks/gitleaks:v{version}";
        assert_eq!(
            image_ref(recipe, Some("8.30.1")),
            "ghcr.io/gitleaks/gitleaks:v8.30.1"
        );
        assert_eq!(image_ref(recipe, None), "ghcr.io/gitleaks/gitleaks");
    }

    /// @test The hash agrees with the published FNV-1a test vectors.
    #[test]
    fn the_hash_matches_the_published_fnv1a_vectors() {
        assert_eq!(fnv1a(""), 0xcbf2_9ce4_8422_2325);
        assert_eq!(fnv1a("a"), 0xaf63_dc4c_8601_ec8c);
        assert_eq!(fnv1a("foobar"), 0x8594_4171_f739_67e8);
    }
}
