//! The project manifest (`toolkeeper.toml`) and the built-in tool catalogue,
//! merged into the list of tools a command works on.

use std::collections::BTreeMap;
use std::path::Path;

use globset::{Glob, GlobSet, GlobSetBuilder};
use serde::Deserialize;

/* ----------------------------- Constants ----------------------------- */

/// The catalogue shipped in the binary.
const CATALOGUE: &str = include_str!("catalogue.toml");

/// The git hooks `[hooks]` may name.
pub const HOOKS: [&str; 2] = ["pre-commit", "pre-push"];

/* ----------------------------- Types ----------------------------- */

/// What a finding does to the run's exit status.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum OnFinding {
    /// A finding fails the run.
    #[default]
    Fail,
    /// A finding is printed and the run still passes.
    Report,
}

/// A command given either as one string, split on whitespace, or as a list.
#[derive(Clone, Debug, Deserialize)]
#[serde(untagged, expecting = "a string or a list of strings")]
enum Cmd {
    Line(String),
    Args(Vec<String>),
}

impl Cmd {
    fn into_args(self) -> Vec<String> {
        match self {
            Cmd::Line(s) => s.split_whitespace().map(str::to_owned).collect(),
            Cmd::Args(v) => v,
        }
    }
}

/// `toolkeeper.toml` as written. An omitted key takes its type's empty value,
/// here and in every table below.
#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
struct ManifestFile {
    /// Tier name to a one-line description. A tool may only name these.
    tiers: BTreeMap<String, String>,
    /// Globs of the files tools may be given. Empty: every project file.
    include: Vec<String>,
    /// Globs no tool is given, on top of what git already ignores.
    exclude: Vec<String>,
    image: Image,
    /// Git hook name to the tier it runs: `pre-commit` or `pre-push`.
    hooks: BTreeMap<String, String>,
    #[serde(rename = "tool")]
    tools: BTreeMap<String, ToolEntry>,
}

/// Settings for the generated image.
#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Image {
    /// Base image; Debian or Ubuntu, since recipes are apt and pip.
    pub base: Option<String>,
    /// Directory under the project root that holds the two generated files;
    /// the root itself when omitted.
    pub dir: Option<String>,
    /// Repository name of the built image, without registry or tag.
    pub name: Option<String>,
    /// Tag of the official node image that node tools are installed with and
    /// whose node runs them.
    pub node: Option<String>,
    /// Distribution packages installed beside the tools: what the project's
    /// own commands call, such as `make`.
    pub packages: Vec<String>,
    /// The git repository the image builds toolkeeper from; toolkeeper's own
    /// when omitted.
    pub toolkeeper_git: Option<String>,
    /// The revision of that repository to build, best a commit id; the tag
    /// of the generating version when omitted.
    pub toolkeeper_rev: Option<String>,
}

/// One `[tool.<name>]` table.
#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
struct ToolEntry {
    version: Option<String>,
    tiers: Vec<String>,
    on_finding: OnFinding,
    config: Option<String>,
    args: Vec<String>,
    /// Packages installed beside the tool, such as its plugins.
    with: Vec<String>,
    files: Option<Vec<String>>,
    exclude: Vec<String>,
    bin: Option<String>,
    run: Option<Cmd>,
    fix: Option<Cmd>,
    needs: Option<String>,
}

/// One catalogue entry.
#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
struct ToolDef {
    bin: Option<String>,
    version_args: Option<Vec<String>>,
    version_bin: Option<String>,
    files: Vec<String>,
    check: Option<Vec<String>>,
    fix: Option<Vec<String>>,
    config_args: Vec<String>,
    needs: Option<String>,
    serial: bool,
    builtin: bool,
    probe_pip: bool,
    apt: Option<String>,
    apt_key: Option<String>,
    apt_repo: Option<String>,
    pip: Option<String>,
    npm: Option<String>,
    rustup: Option<String>,
    image: Option<String>,
    image_path: Option<String>,
}

/// How a catalogue tool gets into the generated image.
#[derive(Debug, PartialEq, Eq)]
pub enum Recipe {
    /// A distribution package, and when the distribution does not carry it,
    /// the signing key and source line of the repository that does.
    Apt {
        package: String,
        repo: Option<(String, String)>,
    },
    /// A Python package, installed into the image's one virtual environment.
    Pip(String),
    /// A node package, installed globally under one prefix.
    Npm(String),
    /// A component of the Rust toolchain. The tool's version is the
    /// toolchain's, and every such tool in a manifest shares it.
    Rustup(String),
    /// One executable copied from a published image, at this path in it,
    /// and installed under the name `bin`.
    Copy {
        image: String,
        path: String,
        bin: String,
    },
    /// Part of toolkeeper itself.
    Builtin,
    /// The project's own command: not in the catalogue, nothing to install.
    Project,
}

/// A tool ready to run: the manifest entry laid over its catalogue entry.
#[derive(Debug)]
pub struct Tool {
    pub name: String,
    pub bin: String,
    /// The program a catalogue tool's own `run` begins with, when that is not
    /// the tool: it is started, and `bin` is only asked the version.
    pub wrapper: Option<String>,
    pub version: Option<String>,
    pub version_args: Vec<String>,
    /// The executable beside the tool that reports the version, for a tool
    /// versioned with the toolchain it belongs to.
    pub version_bin: Option<String>,
    pub tiers: Vec<String>,
    pub on_finding: OnFinding,
    /// The files the tool is given, and those among them it is not. Empty
    /// `files`: the tool is run once, with no file list. So is a command
    /// without `{files}`, when a file matches.
    pub files: GlobSet,
    pub exclude: GlobSet,
    /// Arguments after the binary, with `{...}` placeholders unexpanded.
    /// `None` for a provided tool: the build calls it, and no run does.
    pub check: Option<Vec<String>>,
    pub fix: Option<Vec<String>>,
    pub config: Option<String>,
    pub needs_compile_db: bool,
    /// Run once over all its files: the tool reads them as one program.
    pub serial: bool,
    /// The installed version comes from the Python package metadata, for a
    /// tool whose executable does not report one.
    pub probe_pip: bool,
    pub recipe: Recipe,
    /// Packages installed beside the tool, by the same installer.
    pub with: Vec<String>,
}

/// The loaded project: tiers, file scope, image settings and tools.
#[derive(Debug)]
pub struct Project {
    pub tiers: BTreeMap<String, String>,
    pub include: GlobSet,
    pub exclude: GlobSet,
    pub image: Image,
    pub hooks: BTreeMap<String, String>,
    pub tools: Vec<Tool>,
}

/* ----------------------------- Helpers ----------------------------- */

/// Refuse a value of the tool `name` that is not what its key holds, before
/// it is compared with anything or written into a generated file.
fn validate(name: &str, entry: &ToolEntry) -> Result<(), String> {
    // The version is compared with the dotted number a tool reports, and it
    // becomes part of package names, image tags and lines of the generated
    // Dockerfile, none of which carries anything else.
    let number = |part: &str| !part.is_empty() && part.bytes().all(|b| b.is_ascii_digit());
    if let Some(version) = &entry.version
        && !version.split('.').all(number)
    {
        return Err(format!(
            "tool `{name}`: `version` is numbers between dots, such as 21 or 3.12.0"
        ));
    }
    // A package beside the tool is one quoted word of the image's install
    // command. Quoted it may hold a space or a comparison; no quoting keeps
    // a line break on one Dockerfile line, or a leading `-` from being the
    // installer's option.
    let package =
        |p: &String| !(p.is_empty() || p.starts_with('-') || p.contains(char::is_control));
    if !entry.with.iter().all(package) {
        return Err(format!(
            "tool `{name}`: a `with` package is not empty, does not begin with `-` and holds no \
             control character"
        ));
    }
    Ok(())
}

/// The manifest entry `entry` laid over its catalogue entry, or made a
/// project tool when the catalogue has none of that name.
fn resolve(
    name: String,
    entry: ToolEntry,
    catalogue: &mut BTreeMap<String, ToolDef>,
) -> Result<Tool, String> {
    let def = catalogue.remove(&name);
    let custom = def.is_none();
    let mut def = def.unwrap_or_default();
    // The manifest's own command runs as written. A catalogue entry of its
    // name says how the image installs the tool and how its version is
    // asked, and nothing of how it is run.
    if entry.run.is_some() {
        (def.files, def.fix, def.config_args, def.needs, def.serial) = Default::default();
    }

    let (first, mut check) = match entry.run.map(Cmd::into_args) {
        Some(mut args) if !args.is_empty() => (Some(args.remove(0)), Some(args)),
        Some(_) => return Err(format!("tool `{name}`: `run` is empty")),
        None if custom => {
            return Err(format!(
                "tool `{name}` is not in the catalogue of toolkeeper {}; give it a `run`",
                env!("CARGO_PKG_VERSION")
            ));
        }
        None => (None, def.check),
    };
    // The tool's executable: what is asked the version, and the name the
    // image installs a copied tool under. The manifest's `bin` names it, and
    // else a project command's is its first word. A catalogue tool's never
    // is: that may be a shell, which the image holds already and whose
    // version is not the tool's, so it is kept apart as what starts the
    // command.
    let own = first.clone().filter(|_| custom).or(def.bin.take());
    let bin = entry.bin.clone().or(own).unwrap_or_else(|| name.clone());
    let wrapper = first.filter(|first| entry.bin.is_none() && *first != bin);
    // A catalogue entry without `check` is provided to the build. No run
    // calls it, so a tier that named it would check nothing.
    if check.is_none() && !entry.tiers.is_empty() {
        return Err(format!(
            "tool `{name}` is provided to the build, not run: it takes no `tiers`"
        ));
    }
    let mut fix = entry.fix.map(Cmd::into_args).or(def.fix);

    // Config arguments lead; the manifest's extra arguments go ahead of the
    // file list so tools that stop reading options at the first path see them.
    let lead: Vec<String> = if entry.config.is_some() {
        def.config_args
    } else {
        Vec::new()
    };
    let files = entry.files.unwrap_or(def.files);
    for args in check.iter_mut().chain(fix.as_mut()) {
        let at = args.iter().position(|a| a == "{files}");
        // Without the placeholder they go at the end, and the command is
        // given no file.
        let at = at.unwrap_or(args.len());
        args.splice(at..at, entry.args.iter().cloned());
        args.splice(0..0, lead.iter().cloned());
    }

    let needs = entry.needs.or(def.needs);
    match needs.as_deref() {
        None | Some("compile-db") => {}
        Some(other) => return Err(format!("tool `{name}`: unknown `needs = \"{other}\"`")),
    }

    let recipe = if custom {
        Recipe::Project
    } else if def.builtin {
        Recipe::Builtin
    } else {
        let copied = def.image.zip(def.image_path);
        let repo = def.apt_key.zip(def.apt_repo);
        copied
            .map(|(image, path)| Recipe::Copy {
                image,
                path,
                bin: bin.clone(),
            })
            .or(def.apt.map(|package| Recipe::Apt { package, repo }))
            .or(def.pip.map(Recipe::Pip))
            .or(def.npm.map(Recipe::Npm))
            .or(def.rustup.map(Recipe::Rustup))
            .ok_or_else(|| format!("catalogue `{name}` has no install recipe"))?
    };
    if !entry.with.is_empty() && !matches!(recipe, Recipe::Pip(_) | Recipe::Npm(_)) {
        return Err(format!(
            "tool `{name}`: `with` adds packages beside a pip or node tool only"
        ));
    }

    // A pattern that is no glob is the manifest's error, whichever command
    // reads it.
    let globs = |patterns| globs(patterns).map_err(|e| format!("tool `{name}`: {e}"));
    let (files, exclude) = (globs(&files)?, globs(&entry.exclude)?);

    Ok(Tool {
        bin,
        wrapper,
        version: entry.version,
        version_args: def
            .version_args
            .unwrap_or_else(|| vec!["--version".to_owned()]),
        version_bin: def.version_bin,
        tiers: entry.tiers,
        on_finding: entry.on_finding,
        files,
        exclude,
        check,
        fix,
        config: entry.config,
        needs_compile_db: needs.is_some(),
        serial: def.serial,
        probe_pip: def.probe_pip,
        recipe,
        with: entry.with,
        name,
    })
}

/// `patterns` as one matcher, or the pattern that is not a glob.
fn globs(patterns: &[String]) -> Result<GlobSet, String> {
    let mut set = GlobSetBuilder::new();
    for p in patterns {
        set.add(Glob::new(p).map_err(|e| e.to_string())?);
    }
    set.build().map_err(|e| e.to_string())
}

/* ----------------------------- API ----------------------------- */

/// Whether `text` can be part of a target's name in both CMake and make:
/// letters, digits and `. _ + -`, and at least one of them.
pub fn target_name(text: &str) -> bool {
    !text.is_empty()
        && text
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '+' | '-'))
}

impl Project {
    /// Read and validate the manifest at `path`.
    pub fn load(path: &Path) -> Result<Self, String> {
        let text = std::fs::read_to_string(path).map_err(|e| format!("{}: {e}", path.display()))?;
        Self::parse(&text).map_err(|e| format!("{}: {e}", path.display()))
    }

    /// Validate the manifest `text`.
    pub(crate) fn parse(text: &str) -> Result<Self, String> {
        let file: ManifestFile = toml::from_str(text).map_err(|e| e.to_string())?;
        let mut catalogue: BTreeMap<String, ToolDef> =
            toml::from_str(CATALOGUE).map_err(|e| format!("built-in catalogue: {e}"))?;

        // A tool and a tier each become a target named <prefix><name> in the
        // generated CMake and make fragments, beside all, fix and doctor.
        for name in file.tiers.keys().chain(file.tools.keys()) {
            if !target_name(name) {
                return Err(format!(
                    "`{name}`: a tool or tier name is letters, digits and . _ + - only"
                ));
            }
            // The tables pad every name to the longest, and the formatter
            // takes no width past 65,535.
            if name.len() > 255 {
                return Err(format!(
                    "`{name:.40}...`: a tool or tier name is at most 255 characters"
                ));
            }
            if matches!(name.as_str(), "all" | "fix" | "doctor") {
                return Err(format!("`{name}` is a reserved name: pick another"));
            }
        }
        if let Some(name) = file.tools.keys().find(|n| file.tiers.contains_key(*n)) {
            return Err(format!("`{name}` is both a tool and a tier: rename one"));
        }

        let mut tools = Vec::with_capacity(file.tools.len());
        for (name, entry) in file.tools {
            for tier in &entry.tiers {
                if !file.tiers.contains_key(tier) {
                    return Err(format!("tool `{name}` names tier `{tier}`, not in [tiers]"));
                }
            }
            validate(&name, &entry)?;
            tools.push(resolve(name, entry, &mut catalogue)?);
        }
        for (hook, tier) in &file.hooks {
            if !HOOKS.contains(&hook.as_str()) {
                return Err(format!(
                    "[hooks] `{hook}`: only pre-commit and pre-push are supported"
                ));
            }
            if !file.tiers.contains_key(tier) {
                return Err(format!(
                    "[hooks] `{hook}` names tier `{tier}`, not in [tiers]"
                ));
            }
        }
        Ok(Self {
            tiers: file.tiers,
            include: globs(&file.include)?,
            exclude: globs(&file.exclude)?,
            image: file.image,
            hooks: file.hooks,
            tools,
        })
    }

    /// The tier `[hooks]` gives the git hook `name`.
    pub fn hook_tier(&self, name: &str) -> Result<&str, String> {
        self.hooks
            .get(name)
            .map(String::as_str)
            .ok_or_else(|| format!("[hooks] has no `{name}`"))
    }

    /// The tools a command applies to: those in `tier` when one is given,
    /// narrowed to `names` when any are given.
    pub fn select(&self, tier: Option<&str>, names: &[String]) -> Result<Vec<&Tool>, String> {
        if let Some(t) = tier
            && !self.tiers.contains_key(t)
        {
            return Err(format!("tier `{t}` is not in [tiers]"));
        }
        for n in names {
            if !self.tools.iter().any(|t| &t.name == n) {
                return Err(format!("tool `{n}` is not in the manifest"));
            }
        }
        Ok(self
            .tools
            .iter()
            .filter(|t| tier.is_none_or(|x| t.tiers.iter().any(|y| y == x)))
            .filter(|t| names.is_empty() || names.contains(&t.name))
            .collect())
    }
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{CATALOGUE, Project, ToolDef};
    use std::collections::BTreeMap;

    /// @test Every catalogue entry becomes a tool when a manifest names it.
    #[test]
    fn every_catalogue_entry_resolves() {
        let catalogue: BTreeMap<String, ToolDef> = toml::from_str(CATALOGUE).unwrap();
        let tables: Vec<String> = catalogue.keys().map(|n| format!("[tool.{n}]")).collect();
        let project = Project::parse(&tables.join("\n")).unwrap();
        assert_eq!(project.tools.len(), catalogue.len());
    }

    /// @test A version is numbers between dots, and a `with` package a name.
    #[test]
    fn a_value_that_is_not_what_its_key_holds_is_refused() {
        let parse = |entry: &str| Project::parse(&format!("[tool.black]\n{entry}"));
        assert!(parse("version = \"24.8\"").is_ok());
        for version in ["v24", "24.", "24.8-rc1", ""] {
            assert!(
                parse(&format!("version = \"{version}\"")).is_err(),
                "{version}"
            );
        }
        assert!(parse("with = [\"setuptools<81\"]").is_ok());
        for package in ["", "-r", "a\\nb"] {
            assert!(
                parse(&format!("with = [\"{package}\"]")).is_err(),
                "{package}"
            );
        }
    }
}
