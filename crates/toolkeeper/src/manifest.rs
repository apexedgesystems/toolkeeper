//! The project manifest (`toolkeeper.toml`) and the built-in tool catalogue,
//! merged into the list of tools a command works on.

use std::collections::BTreeMap;
use std::path::{Component, Path, PathBuf};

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

/// What a tool needs of a run beside its files.
#[derive(Clone, Copy, Debug, Deserialize)]
enum Need {
    /// The compile database in the directory `--build-dir` names.
    #[serde(rename = "compile-db")]
    CompileDb,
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
    /// The tiers of each tool that is run and names none itself.
    default_tiers: Vec<String>,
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
    /// Tools the tools image leaves out and the Dockerfile's stage `full`
    /// holds beside all the others.
    pub full_only: Vec<String>,
    /// The git repository the image builds toolkeeper from; toolkeeper's own
    /// when omitted.
    pub toolkeeper_git: Option<String>,
    /// The revision of that repository to build, best a commit id; the tag
    /// of the generating version when omitted.
    pub toolkeeper_rev: Option<String>,
}

/// The part of a `rust-toolchain.toml` read here.
#[derive(Deserialize)]
struct ToolchainFile {
    toolchain: Toolchain,
}

/// Its `[toolchain]` table.
#[derive(Deserialize)]
struct Toolchain {
    channel: Option<String>,
    #[serde(default)]
    components: Vec<String>,
}

/// One `[tool.<name>]` table.
#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
struct ToolEntry {
    version: Option<String>,
    /// None: the manifest's `default_tiers`. An empty list is no tier.
    tiers: Option<Vec<String>>,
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
    needs: Option<Need>,
    /// The directory the tool runs in, for one that runs once.
    dir: Option<String>,
    /// Run the tool in a directory that holds a copy of its files alone.
    copy: bool,
    /// A run passes over the tool where it is not installed.
    optional: bool,
}

/// One catalogue entry.
#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
struct ToolDef {
    bin: Option<String>,
    version_args: Option<Vec<String>>,
    version_bin: Option<String>,
    files: Vec<String>,
    shebang: Vec<String>,
    check: Option<Vec<String>>,
    fix: Option<Vec<String>>,
    config_args: Vec<String>,
    env: BTreeMap<String, String>,
    env_add: BTreeMap<String, String>,
    needs: Option<Need>,
    serial: bool,
    unread: Option<String>,
    declares: Option<String>,
    builtin: bool,
    build: bool,
    apt: Option<String>,
    apt_key: Option<String>,
    apt_repo: Option<String>,
    pip: Option<String>,
    npm: Option<String>,
    rustup: Option<String>,
    image: Option<String>,
    image_path: Option<String>,
    archive: Option<String>,
    archive_path: Option<String>,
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
    /// Components of the Rust toolchain: the tool's own, and those the
    /// project's `rust-toolchain.toml` names. The tool's version is the
    /// toolchain's, and every such tool in a manifest shares it.
    Rustup(Vec<String>),
    /// One executable copied from a published image, at this path in it,
    /// and installed under the name `bin`.
    Copy {
        image: String,
        path: String,
        bin: String,
    },
    /// One executable taken from a release archive: the archive's address,
    /// the executable's path in it, and the name `bin` it is installed
    /// under. `{arch}` in the first two is the architecture the image is
    /// built for, as docker names it, and `{machine}` in the first the same
    /// as `uname -m` does.
    Archive {
        url: String,
        path: String,
        bin: String,
    },
    /// Part of toolkeeper itself.
    Builtin,
    /// The project's own command: not in the catalogue, nothing to install.
    Project,
}

impl ToolDef {
    /// How the image installs the tool, whose executable is `bin`: the
    /// entry's recipe, taken out of it.
    fn recipe(&mut self, bin: &str) -> Option<Recipe> {
        if self.builtin {
            return Some(Recipe::Builtin);
        }
        let bin = || bin.to_owned();
        let copied = self.image.take().zip(self.image_path.take());
        let archive = self.archive.take().zip(self.archive_path.take());
        let repo = self.apt_key.take().zip(self.apt_repo.take());
        copied
            .map(|(image, path)| Recipe::Copy {
                image,
                path,
                bin: bin(),
            })
            .or(archive.map(|(url, path)| Recipe::Archive {
                url,
                path,
                bin: bin(),
            }))
            .or(self.apt.take().map(|package| Recipe::Apt { package, repo }))
            .or(self.pip.take().map(Recipe::Pip))
            .or(self.npm.take().map(Recipe::Npm))
            .or(self.rustup.take().map(|own| Recipe::Rustup(vec![own])))
    }
}

/// Where a tool runs.
#[derive(Debug, PartialEq, Eq)]
pub enum Place {
    /// In the project root.
    Root,
    /// In this directory under it.
    Dir(String),
    /// In a temporary directory that holds a copy of the tool's files and
    /// nothing else, for a tool that reads a directory whole.
    Copy,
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
    /// The arguments that print the version. None: the executable prints no
    /// version, and the installed one is read from the metadata of the
    /// Python package the tool came in.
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
    /// The interpreters of the scripts the tool is given beside its `files`:
    /// a script is an executable file whose first line names the program
    /// that runs it, which its name need not show.
    pub shebang: Vec<String>,
    /// Arguments after the binary, with `{...}` placeholders unexpanded.
    /// `None` for a provided tool: the build calls it, and no run does.
    pub check: Option<Vec<String>>,
    pub fix: Option<Vec<String>>,
    pub config: Option<String>,
    /// Variables the tool is started with, over the run's own environment.
    pub env: BTreeMap<String, String>,
    /// Text added to a variable that the run's own environment sets, which
    /// would otherwise take the place of what the tool's command says.
    pub env_add: BTreeMap<String, String>,
    pub place: Place,
    /// What a build's call of the tool begins with, placeholders
    /// unexpanded: what the catalogue places first when the manifest sets
    /// `config`, then the manifest's `args`. `None`: no build calls the
    /// tool. One does where the catalogue says so or gives the tool no
    /// check, whatever the manifest runs under the name.
    pub build: Option<Vec<String>>,
    pub needs_compile_db: bool,
    /// Run once over all its files: the tool reads them as one program.
    pub serial: bool,
    /// What a line of its output begins with where the tool gave up on a
    /// file and exits 0 all the same.
    pub unread: Option<String>,
    /// The option that names a configuration file to a tool that reads
    /// cmake-format's: it is given one that declares the functions of the
    /// CMake module.
    pub declares: Option<String>,
    pub recipe: Recipe,
    /// Packages installed beside the tool, by the same installer.
    pub with: Vec<String>,
    /// The tools image leaves the tool out: the stage `full` installs it.
    pub full_only: bool,
    pub absent: Absent,
}

/// What a run makes of a tool that is not installed.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Absent {
    /// It cannot be run, and the run fails.
    #[default]
    Unusable,
    /// It is skipped, and the run says so: the manifest's `optional`.
    Skipped,
}

impl Tool {
    /// The arguments a run starts the tool with: its check, or in a run that
    /// fixes its fix mode, where it has one. None for a provided tool.
    pub fn command(&self, fix: bool) -> Option<&Vec<String>> {
        let check = self.check.as_ref()?;
        Some(self.fix.as_ref().filter(|_| fix).unwrap_or(check))
    }

    /// Whether the tool is given its files, in batches, by the command a
    /// run starts, one that fixes when `fix`: it has `files`, and that
    /// command holds `{files}`. Any other command runs once, for the whole
    /// project; `files` then say which files make it run.
    pub fn batched(&self, fix: bool) -> bool {
        let command = self.command(fix).into_iter().flatten();
        !self.files.is_empty() && command.into_iter().any(|a| a == "{files}")
    }

    /// Whether the image's share installs the tool, and not the tools
    /// image: a build calls it, it reads a build's compile database, or it
    /// comes from a release archive, which the share alone unpacks.
    pub fn in_share(&self) -> bool {
        self.build.is_some()
            || self.needs_compile_db
            || matches!(self.recipe, Recipe::Archive { .. })
    }

    /// Whether the executable is a file of the project's own, as one a
    /// package manager of the project's installed at the version its lock
    /// file holds: the manifest's `bin` is a path from the project root. The
    /// image then installs none.
    pub fn in_project(&self) -> bool {
        use std::path::Component::{CurDir, Normal};
        let mut parts = Path::new(&self.bin).components();
        self.bin.contains('/') && parts.all(|part| matches!(part, CurDir | Normal(_)))
    }

    /// The variables the tool is started with, over the run's own: `env`,
    /// and each variable of `env_add` that the run's environment sets, with
    /// the text added to its value.
    pub fn environment(&self) -> Vec<(String, String)> {
        let added = self.env_add.iter().filter_map(|(name, text)| {
            let set = std::env::var(name).ok()?;
            Some((name.clone(), set + text))
        });
        let own = self
            .env
            .iter()
            .map(|(name, value)| (name.clone(), value.clone()));
        own.chain(added).collect()
    }

    /// The directory the tool runs in, and is asked its version in: under
    /// rustup the directory selects the toolchain.
    pub fn workdir(&self, root: &Path) -> PathBuf {
        match &self.place {
            Place::Dir(dir) => root.join(dir),
            Place::Root | Place::Copy => root.to_path_buf(),
        }
    }

    /// What a build's call of the tool begins with, `{config}` being the
    /// manifest's `config` under `root`. Nothing where no build calls it.
    pub fn build_args(&self, root: &Path) -> Vec<String> {
        let config = self.config.as_deref().map(|c| root.join(c));
        let config = config.as_deref().map(Path::to_string_lossy);
        let filled = |arg: &String| arg.replace("{config}", config.as_deref().unwrap_or_default());
        self.build.iter().flatten().map(filled).collect()
    }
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

/// Whether `text` is a version: numbers between dots.
fn numbered(text: &str) -> bool {
    text.split('.')
        .all(|part| !part.is_empty() && part.bytes().all(|b| b.is_ascii_digit()))
}

/// The `[toolchain]` table of the `rust-toolchain.toml` nearest to `dir`,
/// looked for as rustup does, from `dir` upward, but not above `root`. None
/// where there is no file. A channel that is a name such as `stable` is left
/// out: it says nothing a version can be compared with.
fn toolchain(root: &Path, dir: &Path) -> Result<Option<Toolchain>, String> {
    for at in dir.ancestors().take_while(|at| at.starts_with(root)) {
        let path = at.join("rust-toolchain.toml");
        let failed = |e: &dyn std::fmt::Display| format!("{}: {e}", path.display());
        let text = match std::fs::read_to_string(&path) {
            Ok(text) => text,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => continue,
            Err(e) => return Err(failed(&e)),
        };
        let mut file: ToolchainFile = toml::from_str(&text).map_err(|e| failed(&e))?;
        file.toolchain.channel.take_if(|c| !numbered(c));
        // Each is a word of the image's install command.
        let word = |c: &String| {
            let plain = |c: char| c.is_ascii_alphanumeric() || "_-".contains(c);
            !c.is_empty() && !c.starts_with('-') && c.chars().all(plain)
        };
        if let Some(odd) = file.toolchain.components.iter().find(|c| !word(c)) {
            return Err(failed(&format!("`{odd}` is no component's name")));
        }
        return Ok(Some(file.toolchain));
    }
    Ok(None)
}

/// Refuse a value of the tool `name` that is not what its key holds, before
/// it is compared with anything or written into a generated file.
fn validate(name: &str, entry: &ToolEntry) -> Result<(), String> {
    // The version is compared with the dotted number a tool reports, and it
    // becomes part of package names, image tags and lines of the generated
    // Dockerfile, none of which carries anything else.
    if let Some(version) = &entry.version
        && !numbered(version)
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
    if let Some(dir) = &entry.dir {
        let mut parts = Path::new(dir).components();
        if dir.is_empty() || !parts.all(|part| matches!(part, Component::Normal(_))) {
            return Err(format!(
                "tool `{name}`: `dir` is a directory under the project root, without `.` or `..`"
            ));
        }
    }
    Ok(())
}

/// Put the configuration's arguments, `lead`, at the front of `command`, and
/// the manifest's `args` where `{args}` stands or else ahead of the file
/// list, so a tool that stops reading options at the first path sees them.
/// Without either placeholder they go at the end, and the command is given
/// no file.
fn place(command: &mut Vec<String>, lead: &[String], args: &[String]) {
    let at = |mark| command.iter().position(|a| a == mark);
    let at = at("{args}").or_else(|| at("{files}"));
    let at = at.unwrap_or(command.len());
    command.splice(at..at, args.iter().cloned());
    command.splice(0..0, lead.iter().cloned());
}

/// Where a tool runs whose entry holds `dir` and `copy`. `once`: a run
/// starts it once, without a file list; `fixes`: it has a fix mode, and what
/// that changes in a copy would be lost.
fn place_of(
    name: &str,
    dir: Option<String>,
    copy: bool,
    once: bool,
    fixes: bool,
) -> Result<Place, String> {
    match dir {
        None if !copy => Ok(Place::Root),
        None if once && !fixes => Ok(Place::Copy),
        Some(dir) if once && !copy => Ok(Place::Dir(dir)),
        _ if copy => Err(format!(
            "tool `{name}`: `copy` is for a tool that runs once, in the project root and without \
             a fix mode"
        )),
        _ => Err(format!(
            "tool `{name}`: `dir` is for a tool that runs once, without a file list"
        )),
    }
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
    let build = (!custom && (def.build || def.check.is_none())).then(|| {
        let lead = entry.config.iter().flat_map(|_| &def.config_args);
        lead.chain(&entry.args).cloned().collect()
    });
    // The manifest's own command runs as written. A catalogue entry of its
    // name says how the image installs the tool and how its version is
    // asked, and nothing of how it is run.
    let own_run = entry.run.is_some();
    if own_run {
        (def.files, def.fix, def.config_args, def.needs, def.serial) = Default::default();
        def.shebang.clear();
        def.env.clear();
        def.env_add.clear();
        def.declares = None;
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
        None => (None, def.check.take()),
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
    let recipe = match def.recipe(&bin) {
        _ if custom => Recipe::Project,
        Some(recipe) => recipe,
        None => return Err(format!("catalogue `{name}` has no install recipe")),
    };
    let mut fix = entry.fix.map(Cmd::into_args).or(def.fix);

    // A catalogue tool that would be given no config is not run, nor called
    // by a build, as though it had read one.
    let named = || entry.args.iter().chain(fix.iter().flatten());
    if entry.config.is_some()
        && !own_run
        && def.config_args.is_empty()
        && !named().any(|a| a.contains("{config}"))
    {
        return Err(format!(
            "tool `{name}`: the catalogue knows no option that names its `config`; give the \
             option in `args`"
        ));
    }
    let lead: Vec<String> = if entry.config.is_some() {
        def.config_args
    } else {
        Vec::new()
    };
    // The manifest's `files` are all the tool is given: the scripts the
    // catalogue adds go with the catalogue's own.
    if entry.files.is_some() {
        def.shebang.clear();
    }
    let mut files = entry.files.unwrap_or(def.files);
    if entry.copy && files.is_empty() {
        files = vec!["*".to_owned()];
    }
    for command in check.iter_mut().chain(fix.as_mut()) {
        place(command, &lead, &entry.args);
    }

    // Files are given by their path from the root, and a tool no run calls
    // has no directory to be in.
    let given = |c: &Option<Vec<String>>| c.iter().flatten().any(|a| a == "{files}");
    let batched = !files.is_empty() && (given(&check) || given(&fix));
    let once = check.is_some() && !batched;
    let place = place_of(&name, entry.dir, entry.copy, once, fix.is_some())?;

    // A pattern that is no glob is the manifest's error, whichever command
    // reads it.
    let globs = |patterns| globs(patterns).map_err(|e| format!("tool `{name}`: {e}"));
    let (files, exclude) = (globs(&files)?, globs(&entry.exclude)?);

    let tool = Tool {
        bin,
        wrapper,
        version: entry.version,
        version_args: def
            .version_args
            .unwrap_or_else(|| vec!["--version".to_owned()]),
        version_bin: def.version_bin,
        tiers: entry.tiers.unwrap_or_default(),
        on_finding: entry.on_finding,
        files,
        exclude,
        shebang: def.shebang,
        check,
        fix,
        config: entry.config,
        env: def.env,
        env_add: def.env_add,
        place,
        build,
        needs_compile_db: entry.needs.or(def.needs).is_some(),
        serial: def.serial,
        unread: def.unread,
        declares: def.declares,
        recipe,
        with: entry.with,
        full_only: false,
        absent: [Absent::Unusable, Absent::Skipped][usize::from(entry.optional)],
        name,
    };
    agree(&tool)?;
    Ok(tool)
}

/// Refuse a key that would do nothing for what `tool` turned out to be.
fn agree(tool: &Tool) -> Result<(), String> {
    let name = &tool.name;
    // A catalogue tool is one the image installs, and a check that reads
    // nothing where its tool is missing would pass for it.
    if tool.absent == Absent::Skipped && tool.recipe != Recipe::Project {
        return Err(format!(
            "tool `{name}`: `optional` is for a project command; toolkeeper installs a \
             catalogue tool"
        ));
    }
    // No run calls a provided tool, so a tier that named it would check
    // nothing.
    if tool.check.is_none() && !tool.tiers.is_empty() {
        return Err(format!(
            "tool `{name}` is provided to the build, not run: it takes no `tiers`"
        ));
    }
    if !tool.with.is_empty() && !matches!(tool.recipe, Recipe::Pip(_) | Recipe::Npm(_)) {
        return Err(format!(
            "tool `{name}`: `with` adds packages beside a pip or node tool only"
        ));
    }
    if !tool.with.is_empty() && tool.in_project() {
        return Err(format!(
            "tool `{name}`: `with` names packages the image installs, and `bin` an executable of \
             the project's own"
        ));
    }
    Ok(())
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

    /// Every catalogue entry as a tool of one manifest that says nothing
    /// more of it.
    pub fn catalogue() -> Result<Self, String> {
        let entries: BTreeMap<String, toml::Table> =
            toml::from_str(CATALOGUE).map_err(|e| format!("built-in catalogue: {e}"))?;
        let tables: Vec<String> = entries.keys().map(|n| format!("[tool.{n}]")).collect();
        Self::parse(&tables.join("\n"))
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

        if let Some(tier) = file
            .default_tiers
            .iter()
            .find(|t| !file.tiers.contains_key(*t))
        {
            return Err(format!("default_tiers names tier `{tier}`, not in [tiers]"));
        }
        let mut tools = Vec::with_capacity(file.tools.len());
        for (name, entry) in file.tools {
            for tier in entry.tiers.iter().flatten() {
                if !file.tiers.contains_key(tier) {
                    return Err(format!("tool `{name}` names tier `{tier}`, not in [tiers]"));
                }
            }
            validate(&name, &entry)?;
            // A provided tool is in no tier: no run calls it.
            let named = entry.tiers.is_some();
            let mut tool = resolve(name, entry, &mut catalogue)?;
            if !named && tool.check.is_some() {
                tool.tiers.clone_from(&file.default_tiers);
            }
            tools.push(tool);
        }
        // A name that would change nothing is refused: one not in the
        // manifest, or of a tool no stage for the checks installs.
        for name in &file.image.full_only {
            let tool = tools.iter_mut().find(|t| &t.name == name);
            let tool = tool.ok_or_else(|| {
                format!("[image] full_only: tool `{name}` is not in the manifest")
            })?;
            if tool.in_share() || matches!(tool.recipe, Recipe::Builtin | Recipe::Project) {
                return Err(format!(
                    "[image] full_only: the tools image does not install `{name}` itself"
                ));
            }
            tool.full_only = true;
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

    /// Give each tool of the Rust toolchain the version the project's
    /// `rust-toolchain.toml` names, which is then its one statement: cargo,
    /// editors and toolkeeper read the same file. A `version` in the
    /// manifest beside it may say less, `1.89` for `1.89.0`, and not
    /// something else. The image installs the components the file names.
    pub fn read_toolchain(&mut self, root: &Path) -> Result<(), String> {
        for tool in &mut self.tools {
            let dir = tool.workdir(root);
            let Recipe::Rustup(components) = &mut tool.recipe else {
                continue;
            };
            let Some(toolchain) = toolchain(root, &dir)? else {
                continue;
            };
            components.extend(toolchain.components);
            let Some(channel) = toolchain.channel else {
                continue;
            };
            if let Some(version) = &tool.version
                && !crate::run::version_ok(version, &channel)
            {
                return Err(format!(
                    "tool `{}`: `version` is {version} and rust-toolchain.toml names {channel}; \
                     leave `version` out",
                    tool.name
                ));
            }
            tool.version = Some(channel);
        }
        Ok(())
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
    use super::{CATALOGUE, Project, Recipe, ToolDef};
    use std::collections::BTreeMap;

    /// Every catalogue entry as a tool of one manifest.
    fn catalogue_project() -> (BTreeMap<String, ToolDef>, Project) {
        let catalogue: BTreeMap<String, ToolDef> = toml::from_str(CATALOGUE).unwrap();
        (catalogue, Project::catalogue().unwrap())
    }

    /// @test Every catalogue entry becomes a tool when a manifest names it.
    #[test]
    fn every_catalogue_entry_resolves() {
        let (catalogue, project) = catalogue_project();
        assert_eq!(project.tools.len(), catalogue.len());
    }

    /// @test A tool a build calls is a distribution package or comes from a
    /// release archive: the share of the image carries those two kinds.
    #[test]
    fn a_build_tool_is_a_package_or_an_archive() {
        let (_, project) = catalogue_project();
        let build: Vec<_> = project.tools.iter().filter(|t| t.build.is_some()).collect();
        assert!(!build.is_empty());
        for tool in build {
            assert!(
                matches!(tool.recipe, Recipe::Apt { .. } | Recipe::Archive { .. }),
                "{}",
                tool.name
            );
        }
    }

    /// @test The README's catalogue table has a row for each catalogue
    /// entry, one for the compiler and no other, and each function a row
    /// names is one of the CMake module's. A row says a run checks, or fixes,
    /// with the tool exactly when the catalogue gives it the command, and
    /// every tool has something a project calls: a tool without a check
    /// names a command of toolkeeper's. Each function of that module has a
    /// row in the README that gives its call as the module's comment does.
    #[test]
    fn the_readme_says_what_a_project_calls_for_each_tool() {
        let readme = include_str!("../../../README.md");
        let module: String = crate::emit::MODULE.iter().map(|(_, text)| *text).collect();
        let (catalogue, _) = catalogue_project();
        let section = readme.split("### Catalogue\n").nth(1).unwrap();
        let section = section.split("\n### ").next().unwrap();
        // The first table of the section: its rows begin with a tool's name.
        let table = section.split("\n\n").find(|part| part.starts_with('|'));
        let mut rows = BTreeMap::new();
        for line in table.unwrap().lines().skip(2) {
            let cells: Vec<&str> = line.split('|').map(str::trim).collect();
            rows.insert(cells[1].trim_matches('`'), cells[2]);
        }
        assert!(rows.remove("compiler").is_some());
        let named: Vec<&str> = catalogue.keys().map(String::as_str).collect();
        assert_eq!(
            rows.keys().copied().collect::<Vec<_>>(),
            named,
            "the tools of the README's Catalogue (left) are not the catalogue's (right)"
        );
        for (name, calls) in &rows {
            let calls = calls.split(", ").map(|call| call.trim_matches('`'));
            for function in calls.filter_map(|call| call.strip_suffix("()")) {
                assert!(
                    module.contains(&format!("\nfunction({function}")),
                    "{name}: the README names {function}(), which no CMake file defines"
                );
            }
        }
        // The module's comments as one line, whatever their line breaks.
        let comments = module.replace("\n#", " ");
        let comments = comments.split_whitespace().collect::<Vec<_>>().join(" ");
        let functions = module
            .lines()
            .filter_map(|l| l.strip_prefix("function(toolkeeper_"));
        for function in functions {
            let name = function.split([' ', ')']).next().unwrap();
            let row = format!("| `toolkeeper_{name}(");
            let row = readme.lines().find(|l| l.starts_with(&row));
            let call = row.and_then(|l| l.split('`').nth(1));
            assert!(
                call.is_some_and(|call| comments.contains(call)),
                "toolkeeper_{name}(): the README's row and the comment in its CMake file do \
                 not give the same call"
            );
        }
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
