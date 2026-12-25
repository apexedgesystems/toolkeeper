//! toolkeeper: one manifest for a project's check tools.

mod builtin;
mod emit;
mod git;
mod hook;
mod manifest;
mod report;
mod run;

use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::path::{Component, Path, PathBuf};
use std::process::{Command, ExitCode};

use manifest::Project;

/* ----------------------------- Constants ----------------------------- */

const USAGE: &str = "\
toolkeeper <command> [options]
toolkeeper --version

Commands:
  run            run the selected tools; exit 1 when a tool has findings it
                 fails on, 2 when a tool cannot run
  list           show the selected tools: version, policy, source, tiers
  files          print the files each selected tool is given, as tool<TAB>path
  doctor         check each selected tool is installed at the wanted version,
                 and with --build-dir that the compile database it needs is
                 there
  cmake          print a CMake fragment with a target per tool and per tier
  make           print a make fragment with a target per tool and per tier
  image          write a Dockerfile and a compose file for an image of the tools
  install-hooks  write the git hooks [hooks] names; each runs its tier
  remove-hooks   remove the git hooks toolkeeper wrote

Options:
  --help, -h          print this text, with a command or without one
  --manifest <file>   the manifest (default: toolkeeper.toml)
  --root <dir>        the project root (default: the manifest's directory)
  --build-dir <dir>   run, doctor: the build directory, for tools that need the
                      compile database
  --tier <name>       run, list, files, doctor: select the tools in one tier
  --tool <name>       run, list, files, doctor: select one tool; repeatable
  --fix               run: apply each tool's fix mode instead of checking
  --staged            run, files: give tools only the files staged for commit
  --hook <name>       run: the tier [hooks] gives this git hook, so not with --tier;
                      pre-commit implies --staged
  --jobs <n>          run: tool processes at once, version queries included
                      (default: all cores)
  --report <file>     run: write the results as JSON
  --summary <file>    run: append the results as Markdown (a CI job summary)
  --prefix <text>     cmake, make: target name prefix; letters, digits and . _ + -,
                      not beginning with - or . (default: check-)
  --check             image: write nothing; exit 1 when a file is missing or stale
  --lock              image: ask the registries, through docker, for the digest of
                      each image the Dockerfile names, and write the lock file
  --image             install-hooks: the hooks run their tier in the tools image
  -- <args>           run: arguments added to the one tool --tool selects
";

/// The commands `USAGE` lists. A first word that is none of them is refused
/// before the manifest is looked for.
const COMMANDS: [&str; 9] = [
    "run",
    "list",
    "files",
    "doctor",
    "cmake",
    "make",
    "image",
    "install-hooks",
    "remove-hooks",
];

/* ----------------------------- Types ----------------------------- */

#[derive(Default)]
struct Opts {
    command: String,
    manifest: PathBuf,
    root: Option<PathBuf>,
    build_dir: Option<PathBuf>,
    tier: Option<String>,
    tools: Vec<String>,
    /// The options given that take no value: `--fix`, `--staged`, `--check`,
    /// `--lock`, `--image`.
    switches: Vec<String>,
    hook: Option<String>,
    extra: Vec<String>,
    report: Option<PathBuf>,
    summary: Option<PathBuf>,
    jobs: Option<usize>,
    prefix: String,
}

impl Opts {
    fn on(&self, switch: &str) -> bool {
        self.switches.iter().any(|s| s == switch)
    }
}

/* ----------------------------- Helpers ----------------------------- */

/// The commands an option belongs to, which are the commands it changes
/// the result of. An empty list is every command: each reads the manifest
/// and has a project root. The generators and the hook commands work from
/// the whole manifest, so a selection is not theirs.
fn commands_of(option: &str) -> &'static [&'static str] {
    match option {
        "--tier" | "--tool" => &["run", "list", "files", "doctor"],
        "--build-dir" => &["run", "doctor"],
        "--fix" | "--hook" | "--jobs" | "--report" | "--summary" | "--" => &["run"],
        "--staged" => &["run", "files"],
        "--prefix" => &["cmake", "make"],
        "--check" | "--lock" => &["image"],
        "--image" => &["install-hooks"],
        _ => &[],
    }
}

fn parse(mut args: impl Iterator<Item = String>) -> Result<Opts, String> {
    let mut o = Opts {
        command: args.next().ok_or("no command given")?,
        manifest: PathBuf::from("toolkeeper.toml"),
        prefix: "check-".to_owned(),
        ..Opts::default()
    };
    if o.command.starts_with('-') {
        return Err(format!("the command comes first, ahead of `{}`", o.command));
    }
    if !COMMANDS.contains(&o.command.as_str()) {
        return Err(format!("unknown command `{}`", o.command));
    }
    // Every option but `--tool` is given once. A second value would replace
    // the first without a word, and a run asked for two tiers would check one.
    let mut given = Vec::new();
    while let Some(flag) = args.next() {
        let commands = commands_of(&flag);
        if !commands.is_empty() && !commands.contains(&o.command.as_str()) {
            return Err(format!("{flag} does not apply to `{}`", o.command));
        }
        if flag == "--" {
            o.extra = args.collect();
            break;
        }
        if flag != "--tool" {
            if given.contains(&flag) {
                return Err(format!("{flag} is given twice; only --tool may be"));
            }
            given.push(flag.clone());
        }
        let mut value = || args.next().ok_or(format!("{flag} needs a value"));
        match flag.as_str() {
            "--report" => o.report = Some(value()?.into()),
            "--summary" => o.summary = Some(value()?.into()),
            "--manifest" => o.manifest = value()?.into(),
            "--root" => o.root = Some(value()?.into()),
            "--build-dir" => o.build_dir = Some(value()?.into()),
            "--tier" => o.tier = Some(value()?),
            "--tool" => o.tools.push(value()?),
            "--prefix" => o.prefix = value()?,
            "--jobs" => {
                let n: usize = value()?.parse().map_err(|_| "--jobs needs a number")?;
                o.jobs = Some(n.max(1));
            }
            "--hook" => o.hook = Some(value()?),
            "--fix" | "--staged" | "--check" | "--lock" | "--image" => o.switches.push(flag),
            other => return Err(format!("unknown option `{other}`")),
        }
    }
    // A hook and a tier would each name the tier to run, and running one
    // would pass or fail in place of the other.
    if o.hook.is_some() && o.tier.is_some() {
        return Err("--hook and --tier each name the tier to run; give one of them".to_owned());
    }
    if o.on("--check") && o.on("--lock") {
        return Err("--check writes nothing and --lock a file; give one".to_owned());
    }
    // The prefix begins every target's name, so it is held to what a name
    // may be, and to a first character the build tools do not read as an
    // option, nor make as a special target such as `.PHONY` or as a suffix
    // rule. Without a prefix a target would take the name of a tool or a
    // tier: `all` is CMake's own, and a make target named after the
    // project's own would call itself for ever.
    if !manifest::target_name(&o.prefix) || o.prefix.starts_with(['-', '.']) {
        return Err(
            "--prefix takes letters, digits and . _ + - only, and does not begin with - or ."
                .to_owned(),
        );
    }
    Ok(o)
}

/// Print `text` on standard output.
fn show(text: &str) {
    run::deliver("standard output", std::io::stdout(), text.as_bytes());
}

/// Print a diagnostic on standard error.
fn complain(why: &str) {
    let line = format!("toolkeeper: {why}\n");
    run::deliver("standard error", std::io::stderr(), line.as_bytes());
}

/// Write the generated files into `dir` under `root`, or with `check`
/// compare them with what is there and return 1 when any differs. A path
/// through a symlink is refused, so the files land under the root.
fn write_or_check(
    root: &Path,
    dir: &Path,
    files: &[(&str, String)],
    check: bool,
) -> Result<u8, String> {
    let mut stale = false;
    for (name, text) in files {
        let path = root.join(dir).join(name);
        if let Some(link) = run::symlink_in(root, &dir.join(name)) {
            return Err(format!(
                "{} is a symlink; the image files are written under the project root only",
                link.display()
            ));
        }
        if !check {
            write_file(&path, text, false)?;
            show(&format!("wrote {}\n", path.display()));
        } else if std::fs::read_to_string(&path).ok().as_ref() != Some(text) {
            complain(&format!(
                "{} is missing or stale; run `toolkeeper image`",
                path.display()
            ));
            stale = true;
        }
    }
    Ok(u8::from(stale))
}

/// The digest a registry gives the image `reference` now, asked through
/// docker, which pulls nothing. For an image of several platforms it is the
/// digest of their index, which a Dockerfile takes for any of them.
fn registry_digest(reference: &str) -> Result<String, String> {
    let failed = |why: &str| format!("docker could not resolve `{reference}`: {why}");
    let out = Command::new("docker")
        .args(["buildx", "imagetools", "inspect", "--format"])
        .args(["{{.Manifest.Digest}}", reference])
        .output()
        .map_err(|e| failed(&e.to_string()))?;
    if !out.status.success() {
        return Err(failed(String::from_utf8_lossy(&out.stderr).trim()));
    }
    Ok(String::from_utf8_lossy(&out.stdout).trim().to_owned())
}

/// The image files for `project`. The lock file, named as the manifest with
/// the extension `lock`, gives each image the Dockerfile names its digest,
/// and the reference is written with it; without a lock file the references
/// are written as they are. With `renew` the digests are asked of the
/// registries and the lock file is written.
///
/// A lock file that does not hold exactly the Dockerfile's images is an
/// error: a reference left as a tag would build from bytes nobody recorded.
fn image_files(
    project: &Project,
    manifest: &Path,
    renew: bool,
) -> Result<[(&'static str, String); 2], String> {
    let path = manifest.with_extension("lock");
    let named = |why: &dyn std::fmt::Display| format!("{}: {why}", path.display());
    if path == manifest {
        return Err(named(&"a manifest may not have its lock file's name"));
    }
    let old: Option<BTreeMap<String, String>> = match std::fs::read_to_string(&path) {
        _ if renew => None,
        Ok(text) => Some(toml::from_str(&text).map_err(|e| named(&e))?),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
        Err(e) => return Err(named(&e)),
    };
    let mut new = BTreeMap::new();
    let files = emit::image(project, |reference| {
        // A reference the manifest gives a digest is pinned there.
        if reference.contains('@') || !(renew || old.is_some()) {
            return Ok(reference.to_owned());
        }
        if !new.contains_key(reference) {
            let digest = match &old {
                Some(old) => old.get(reference).cloned().ok_or_else(|| {
                    named(&format_args!(
                        "no digest for `{reference}`; run `toolkeeper image --lock`"
                    ))
                })?,
                None => registry_digest(reference)?,
            };
            // The digest becomes part of a Dockerfile line and of the lock.
            let hex = digest.strip_prefix("sha256:").unwrap_or_default();
            if hex.len() != 64 || !hex.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f')) {
                return Err(format!("`{reference}`: `{digest}` is not a sha256 digest"));
            }
            new.insert(reference.to_owned(), digest);
        }
        Ok(format!("{reference}@{}", new[reference]))
    })?;
    if renew {
        let mut text = "# Written by `toolkeeper image --lock`. Do not edit.\n".to_owned();
        for (reference, digest) in &new {
            let _ = writeln!(text, "{reference:?} = \"{digest}\"");
        }
        write_file(&path, &text, false)?;
        show(&format!("wrote {}\n", path.display()));
    } else if let Some(gone) = old.iter().flatten().find(|(r, _)| !new.contains_key(*r)) {
        return Err(named(&format_args!(
            "the manifest no longer names `{}`; run `toolkeeper image --lock`",
            gone.0
        )));
    }
    Ok(files)
}

/// Write `text` to `path`, creating its directory. With `append` the file's
/// earlier content stays, which is what a CI job summary file expects.
fn write_file(path: &Path, text: &str, append: bool) -> Result<(), String> {
    use std::io::Write as _;
    let failed = |e: std::io::Error| format!("{}: {e}", path.display());
    if let Some(dir) = path.parent().filter(|d| !d.as_os_str().is_empty()) {
        std::fs::create_dir_all(dir).map_err(failed)?;
    }
    std::fs::OpenOptions::new()
        .create(true)
        .write(true)
        .append(append)
        .truncate(!append)
        .open(path)
        .and_then(|mut file| file.write_all(text.as_bytes()))
        .map_err(failed)
}

/// The file `path` will be written as. Each name and each `..` is resolved
/// by the system as the write would reach it, links included, so a link met
/// after `..` has left a directory that is not there yet is still followed,
/// and `..` after a name that is no directory leads nowhere. A name not
/// there until the write creates it is taken as written, and `..` leaves
/// it. `None` for a path the system cannot look up; the write reports that
/// itself.
fn destination(path: &Path) -> Option<PathBuf> {
    let absent = |e: &std::io::Error| e.kind() == std::io::ErrorKind::NotFound;
    let mut real = PathBuf::new();
    for part in std::path::absolute(path).ok()?.components() {
        match part {
            // The system is asked whether `..` can be taken from here: not
            // from a file, nor from a directory that may not be searched.
            // With nothing by the last name the write makes the directory;
            // a link there that leads nowhere is not one it can make.
            Component::ParentDir => match real.join("..").metadata() {
                Ok(_) => _ = real.pop(),
                Err(e) if absent(&e) && real.symlink_metadata().is_err() => _ = real.pop(),
                Err(_) => return None,
            },
            Component::Normal(name) => {
                real.push(name);
                match real.canonicalize() {
                    Ok(found) => real = found,
                    Err(e) if absent(&e) => {}
                    Err(_) => return None,
                }
            }
            other => real.push(other),
        }
    }
    Some(real)
}

/// The `run` command: run `tools`, write the report and the summary when
/// asked, and return the exit code.
fn run_tools(
    o: Opts,
    project: &Project,
    tools: &[&manifest::Tool],
    manifest: &Path,
    root: PathBuf,
    tier: Option<&str>,
    staged: bool,
) -> Result<u8, String> {
    // A run of nothing would pass, and a gate that checks nothing must not
    // look like one that passed. Provided tools are never run.
    if tools.iter().all(|t| t.check.is_none()) {
        return Err("no tools are selected".to_owned());
    }
    if !o.extra.is_empty() && o.tools.len() != 1 {
        return Err("arguments after `--` need exactly one --tool".to_owned());
    }
    // One file cannot hold both: the report replaces what the summary is
    // appended to. Refused before anything runs.
    if let (Some(report), Some(summary)) = (&o.report, &o.summary)
        && let (Some(report), Some(summary)) = (destination(report), destination(summary))
        && report == summary
    {
        return Err("--report and --summary name the same file".to_owned());
    }
    // A check of the staged files reads the working copy. Where the two
    // differ it would pass or refuse content the commit does not record, so
    // the run stops instead: before the tools run, and after them, when one
    // has written a file it was given to check. A fixing run writes the
    // working copy and is restaged by the caller, so it goes ahead.
    let fix = o.on("--fix");
    let same_as_staged = |root: &Path, staged: &Option<Vec<String>>, found: &str, to_do: &str| {
        // With nothing staged no file can differ, and git, given no name,
        // would compare every file of the project.
        let (Some(staged), false) = (staged.as_ref().filter(|s| !s.is_empty()), fix) else {
            return Ok(());
        };
        let partly = run::partly_staged(root, staged)?;
        if partly.is_empty() {
            return Ok(());
        }
        let shown: Vec<&str> = partly.iter().take(10).map(String::as_str).collect();
        let more = partly.len() - shown.len();
        Err(format!(
            "{} staged file(s) {found}: {}{}. {to_do}, then commit again",
            partly.len(),
            shown.join(", "),
            if more > 0 {
                format!(" and {more} more")
            } else {
                String::new()
            }
        ))
    };
    let jobs = o
        .jobs
        .unwrap_or_else(|| std::thread::available_parallelism().map_or(1, usize::from));
    let mut ctx = run::Ctx {
        root,
        build_dir: o.build_dir,
        fix,
        staged: None,
        extra: o.extra,
        capture: o.report.is_some() || o.summary.is_some(),
        jobs,
    };
    // A run that stops is recorded as one, with the results it reached, so
    // that neither file is left saying what an earlier run found.
    let mut report = report::Report {
        code: 2,
        secs: 0.0,
        entries: Vec::new(),
        lost: None,
    };
    let ran = (|| {
        ctx.staged = staged.then(|| run::staged(&ctx.root)).transpose()?;
        same_as_staged(
            &ctx.root,
            &ctx.staged,
            "also have unstaged changes, and the checks read the working copy",
            "Stage or stash those changes",
        )?;
        report = run::run(project, tools, &ctx)?;
        same_as_staged(
            &ctx.root,
            &ctx.staged,
            "were changed by a tool during the run, and the commit would record them as staged",
            "Stage them",
        )
    })();
    if let Err(why) = &ran {
        report.code = 2;
        report.lost.get_or_insert(format!("stopped: {why}"));
    }
    let request = report::Request {
        manifest: &manifest.to_string_lossy(),
        root: &ctx.root.to_string_lossy(),
        tier,
        staged,
        fix,
    };
    // The summary is written first, so that the report can say what became
    // of it: a summary that could not be written fails the command, and the
    // report's exit code is the command's. A report that cannot be written
    // leaves the summary as the run's record.
    if let Some(path) = &o.summary
        && let Err(why) = write_file(path, &report.markdown(&request), true)
    {
        let why = format!("could not write the summary: {why}");
        complain(&why);
        report.code = 2;
        report.lost.get_or_insert(why);
    }
    // The reason a run stopped is the command's error, whatever became of
    // the report.
    let written = o.report.as_ref().map_or(Ok(()), |path| {
        write_file(path, &report.json(&request), false)
            .map_err(|why| format!("could not write the report: {why}"))
    });
    ran.and(written).map(|()| report.code)
}

/// Paths on the command line are taken from the directory toolkeeper is
/// started in, once, here; the commands then use them as given. Paths in the
/// manifest are taken from the project root.
fn dispatch(mut o: Opts) -> Result<u8, String> {
    let canonical = |p: &PathBuf| {
        p.canonicalize()
            .map_err(|e| format!("{}: {e}", p.display()))
    };
    o.build_dir = o
        .build_dir
        .map(std::path::absolute)
        .transpose()
        .map_err(|e| format!("--build-dir: {e}"))?;
    let manifest = canonical(&o.manifest)?;
    let project = Project::load(&manifest)?;
    let root = match &o.root {
        Some(r) => canonical(r)?,
        None => manifest
            .parent()
            .expect("a file that was read has a parent")
            .to_path_buf(),
    };
    // Every tool is started in the root. One that cannot be entered, a file
    // or a directory without search permission, would make each tool
    // unusable with the system's reason, where no tool is at fault.
    if let Err(e) = root.join(".").metadata() {
        return Err(format!("--root {}: {e}", root.display()));
    }
    // A git hook runs the tier the manifest gives it; the commit hook reads
    // only what is being committed.
    let tier = match &o.hook {
        Some(hook) => Some(project.hook_tier(hook)?.to_owned()),
        None => o.tier.clone(),
    };
    let staged = o.on("--staged") || o.hook.as_deref() == Some("pre-commit");
    let tools = project.select(tier.as_deref(), &o.tools)?;

    let (text, code) = match o.command.as_str() {
        "run" => {
            return run_tools(
                o,
                &project,
                &tools,
                &manifest,
                root,
                tier.as_deref(),
                staged,
            );
        }
        "image" => {
            let files = image_files(&project, &manifest, o.on("--lock"))?;
            return write_or_check(&root, emit::image_dir(&project)?, &files, o.on("--check"));
        }
        "list" => (emit::list(&tools), 0),
        "files" => (run::files(&project, &tools, &root, staged)?, 0),
        "doctor" => {
            let (report, healthy) = emit::doctor(&tools, &root, o.build_dir.as_deref());
            (report, if healthy { 0 } else { 2 })
        }
        "cmake" => {
            let exe = std::env::current_exe().map_err(|e| e.to_string())?;
            (emit::cmake(&project, &exe, &manifest, &root, &o.prefix)?, 0)
        }
        "make" => {
            let root = o.root.as_ref().map(|r| r.to_string_lossy());
            let manifest = o.manifest.to_string_lossy();
            (
                emit::make(&project, &manifest, root.as_deref(), &o.prefix)?,
                0,
            )
        }
        "install-hooks" => (
            hook::install(&project, &manifest, &root, o.on("--image"))?,
            0,
        ),
        "remove-hooks" => (hook::remove(&root)?, 0),
        other => unreachable!("`{other}` is in COMMANDS and has no arm here"),
    };
    show(&text);
    Ok(code)
}

/* ----------------------------- API ----------------------------- */

fn main() -> ExitCode {
    let args = std::env::args_os()
        .skip(1)
        .map(std::ffi::OsString::into_string);
    let Ok(args) = args.collect::<Result<Vec<_>, _>>() else {
        complain("an argument is not UTF-8, and toolkeeper takes only UTF-8");
        return ExitCode::from(2);
    };
    // Help is asked for with no word at all, or with `--help` or `-h`
    // wherever it stands ahead of a `--`, whose arguments are a tool's own.
    let mut options = args.iter().take_while(|a| *a != "--");
    let help =
        args.first().is_none_or(|a| a == "help") || options.any(|a| a == "--help" || a == "-h");
    let result = match args.first().map(String::as_str) {
        // What a built-in catalogue tool runs.
        Some("builtin") => builtin::main(&args[1..]),
        _ if help => {
            show(USAGE);
            Ok(0)
        }
        Some("--version") => {
            show(concat!("toolkeeper ", env!("CARGO_PKG_VERSION"), "\n"));
            Ok(0)
        }
        _ => parse(args.into_iter()).and_then(dispatch),
    };
    let code = result.unwrap_or_else(|why| {
        complain(&why);
        2
    });
    // Output that could not be written fails the command whatever its
    // result: what it had to say did not arrive.
    ExitCode::from(match run::lost() {
        Some(why) => {
            complain(why);
            2
        }
        None => code,
    })
}
