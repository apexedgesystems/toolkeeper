//! toolkeeper: one manifest for a project's tools, those that check it and
//! those its build calls.

mod api;
mod aside;
mod build;
mod builtin;
mod covmap;
mod doxygen;
mod emit;
mod figures;
mod flags;
mod git;
mod hook;
mod manifest;
mod report;
mod run;

use std::collections::BTreeMap;
use std::fmt::Write as _;
use std::path::{Component, Path, PathBuf};
use std::process::{Command, ExitCode};

use manifest::{OnFinding, Project};

/* ----------------------------- Constants ----------------------------- */

const USAGE: &str = "\
toolkeeper <command> [options]
toolkeeper --version

Commands:
  run            run the selected tools; exit 1 when a tool has findings it
                 fails on, 2 when a tool cannot run
  list           show the selected tools: version, policy, source, tiers; with
                 --catalogue, what to call for each tool toolkeeper knows
  files          print the files each selected tool is given, as tool<TAB>path
  doctor         check each selected tool is installed at the wanted version,
                 and with --build-dir that the compile database it needs is
                 there
  cmake          print a CMake fragment with a target per tool and per tier
  make           print a make fragment with a target per tool and per tier
  image          write a Dockerfile and a compose file for an image of the tools
  install-hooks  write the git hooks [hooks] names; each runs its tier
  remove-hooks   remove the git hooks toolkeeper wrote
  upx            pack a linked file with the manifest's UPX, or unpack or test
                 a packed one; exit 1 when UPX does not
  doxygen        generate documentation with the manifest's Doxygen; exit 1
                 when Doxygen fails, or warns under --warnings-as-errors
  coverage       write a coverage report with the manifest's llvm-cov, or with
                 --input read one of any language, and print its figures; exit
                 1 when one is under its --floor or one of LLVM's tools fails
  flags sanitizers [<name>...]
                 print the flags that build with the sanitizers named, address
                 or asan, one to a line, and nothing for none; it reads no
                 manifest
  flags coverage print the flags that have Clang record coverage, one to a
                 line; it reads no manifest
  command <tool> print the command line of a tool the build starts itself, one
                 word a line, as for ccache ahead of a compiler
  ccache         act on the cache of the manifest's ccache: --stats, --zero or
                 --clear; exit 1 when ccache fails
  sccache        the same for sccache, which has no --clear
  clang-tidy     run the manifest's clang-tidy on the sources named, without
                 a compile database; exit 1 when it fails
  sbom           write a CycloneDX bill of materials of the project with the
                 manifest's Trivy; exit 1 when Trivy fails

Options:
  --help, -h          print this text, with a command or without one
  --manifest <file>   the manifest (default: toolkeeper.toml)
  --root <dir>        the project root (default: the manifest's directory)
  --build-dir <dir>   run, doctor: the build directory, for tools that need the
                      compile database
  --tier <name>       run, list, files, doctor: select the tools in one tier
  --tool <name>       run, list, files, doctor: select one tool; repeatable
  --fix               run: apply the fix mode of each tool that has one, then
                      check with the others
  --on-finding <policy>
                      run, clang-tidy: fail or report, for every tool of this
                      run, in place of the manifest's on_finding
  --staged            run, files: give tools only the files staged for commit
  --path <path>       run, files: give tools only the files under this
                      directory of the project, or this file; repeatable
  --hook <name>       run: the tier [hooks] gives this git hook, so not with --tier;
                      pre-commit implies --staged
  --jobs <n>          run: tool processes at once, version queries included;
                      doxygen: Doxygen processes at once (default: all cores)
  --verbose           run: print what a tool given files prints when it passes
                      too, not only when it fails
  --no-skip           run: a selected tool that has no file to read is exit 2,
                      for a gate that must have checked something
  --report <file>     run: write the results as JSON
  --summary <file>    run, coverage: append the results as Markdown (a CI
                      job summary)
  --prefix <text>     cmake, make: target name prefix; letters, digits and . _ + -,
                      not beginning with - or . (default: check-)
  --no-targets        cmake: write where the tools are and define no target, for
                      a project whose own entry calls toolkeeper
  --catalogue         list: print the commands a project calls for each tool of the
                      catalogue, and for its compiler's flags, as
                      tool<TAB>command; it reads no manifest, so it is given alone
  --package <dir>     cmake: write the package find_package(Toolkeeper) reads into
                      <dir> and no fragment; it reads no manifest, so it is
                      given alone
  --check             image: write nothing; exit 1 when a file is missing or stale
  --lock              image: ask the registries, through docker, for the digest of
                      each image the Dockerfile names, fetch each release archive
                      for its checksum, and write the lock file
  --image             install-hooks: the hooks run their tier in the tools image
  --input <path>      upx: the one file it takes; doxygen: a file or directory it
                      reads, repeatable; coverage: the figures to read in place of
                      writing a report, an LCOV file or a summary.json
  --output <path>     upx: the file written, in place of the input being changed
                      where it is; doxygen, coverage: the directory written into;
                      sbom: the file written
  --allow-unpacked    upx: a file UPX does not pack is no error: it stays as it
                      was, and --output becomes a copy of it
  --unpack            upx: write the file as it was before it was packed
  --test              upx: check that the file is packed and unpacks whole, and
                      write nothing
  --per <name>        doxygen: one set of pages for each directory under the
                      inputs that holds an entry of this name, such as README.md
                      or inc, linked to each other, and an index page over them;
                      repeatable
  --warnings-as-errors
                      doxygen: exit 1 when Doxygen warned
  --profiles <dir>    coverage: the directory searched for .profraw files;
                      flags coverage: the directory the programs write them
                      into, one file for each program
  --clean             coverage: remove the .profraw files under --profiles, and
                      do no more
  --ignore <regex>    coverage: leave out the source files whose path matches
  --mcdc              flags coverage: record MC/DC as well
  --link              flags: those of the link, in place of the compile's
  --rust              flags: those of rustc, for RUSTFLAGS, in place of a C or
                      C++ compiler's
  --stats             ccache, sccache: print the cache's statistics
  --zero              ccache, sccache: set the statistics to zero
  --clear             ccache: empty the cache
  --cuda <dir>        clang-tidy: the sources are CUDA, and <dir> is the toolkit
  --cuda-arch <n>     clang-tidy: the GPU architecture --cuda compiles for, 89 or
                      sm_89 (default: Clang's)
  --floor <metric=percent>
                      coverage: the least that may be covered of lines,
                      functions, branches, regions or mcdc; repeatable
  --group <dir>       coverage: a directory whose own figures are printed too;
                      repeatable
  -- <args>           run: arguments added to the one tool --tool selects;
                      upx: arguments for UPX; doxygen: settings, each KEY=value;
                      coverage: the instrumented executables and libraries;
                      clang-tidy: its own command line, which is options, sources
                      and after another -- the compiler's arguments;
                      sbom: arguments for Trivy
";

/// The commands `USAGE` lists. A first word that is none of them is refused
/// before the manifest is looked for.
const COMMANDS: [&str; 18] = [
    "run",
    "list",
    "files",
    "doctor",
    "cmake",
    "make",
    "image",
    "install-hooks",
    "remove-hooks",
    "upx",
    "doxygen",
    "coverage",
    "flags",
    "command",
    "ccache",
    "sccache",
    "clang-tidy",
    "sbom",
];

/// The options that may be given more than once.
const REPEATED: [&str; 6] = ["--tool", "--path", "--input", "--per", "--floor", "--group"];

/* ----------------------------- Types ----------------------------- */

#[derive(Default)]
struct Opts {
    command: String,
    manifest: PathBuf,
    root: Option<PathBuf>,
    build_dir: Option<PathBuf>,
    tier: Option<String>,
    tools: Vec<String>,
    /// What `--path` names; once the root is known, as paths from it.
    paths: Vec<PathBuf>,
    /// The options given that take no value, as written.
    switches: Vec<String>,
    hook: Option<String>,
    on_finding: Option<OnFinding>,
    /// What follows `--`, or the words of `flags` and `command`.
    extra: Vec<String>,
    report: Option<PathBuf>,
    summary: Option<PathBuf>,
    jobs: Option<usize>,
    prefix: String,
    /// The directory `cmake` writes the CMake package into.
    package: Option<PathBuf>,
    /// What a build's operation reads and writes.
    inputs: Vec<PathBuf>,
    output: Option<PathBuf>,
    per: Vec<String>,
    profiles: Option<PathBuf>,
    ignore: Option<String>,
    cuda: Option<PathBuf>,
    cuda_arch: Option<String>,
    floors: Vec<String>,
    groups: Vec<PathBuf>,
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
        "--fix" | "--hook" | "--report" | "--verbose" | "--no-skip" => &["run"],
        "--on-finding" => &["run", "clang-tidy"],
        "--summary" => &["run", "coverage"],
        "--jobs" => &["run", "doxygen"],
        "--" => &["run", "upx", "doxygen", "coverage", "clang-tidy", "sbom"],
        "--staged" | "--path" => &["run", "files"],
        "--prefix" => &["cmake", "make"],
        "--package" | "--no-targets" => &["cmake"],
        "--catalogue" => &["list"],
        "--check" | "--lock" => &["image"],
        "--image" => &["install-hooks"],
        "--input" => &["upx", "doxygen", "coverage"],
        "--output" => &["upx", "doxygen", "coverage", "sbom"],
        "--allow-unpacked" | "--unpack" | "--test" => &["upx"],
        "--per" | "--warnings-as-errors" => &["doxygen"],
        "--profiles" => &["coverage", "flags"],
        "--ignore" | "--clean" | "--floor" | "--group" => &["coverage"],
        "--mcdc" | "--link" | "--rust" => &["flags"],
        "--stats" | "--zero" => &["ccache", "sccache"],
        "--clear" => &["ccache"],
        "--cuda" | "--cuda-arch" => &["clang-tidy"],
        _ => &[],
    }
}

/// Why `command` is refused, and what to call in its place: few tools of the
/// catalogue have a command of their own name.
fn unknown_command(command: &str) -> String {
    let calls = Project::catalogue().map(|p| api::calls(&p.tools, command));
    match calls {
        Ok(calls) if !calls.is_empty() => format!(
            "unknown command `{command}`; for that tool call `{}`",
            calls.join("` or `")
        ),
        _ => format!("unknown command `{command}`; `toolkeeper --help` lists them"),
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
        return Err(unknown_command(&o.command));
    }
    // Every option but those of `REPEATED` is given once. A second value
    // would replace the first without a word, and a run asked for two tiers
    // would check one.
    let mut given = Vec::new();
    while let Some(flag) = args.next() {
        if !flag.starts_with('-') {
            if !["flags", "command"].contains(&o.command.as_str()) {
                return Err(format!(
                    "`{}` does not take the word `{flag}`; `toolkeeper --help` lists its options",
                    o.command
                ));
            }
            o.extra.push(flag);
            continue;
        }
        let commands = commands_of(&flag);
        if !commands.is_empty() && !commands.contains(&o.command.as_str()) {
            return Err(format!(
                "{flag} does not apply to `{}`, but to `{}`",
                o.command,
                commands.join("`, `")
            ));
        }
        if flag == "--" {
            o.extra = args.collect();
            break;
        }
        if !given.contains(&flag) {
            given.push(flag.clone());
        } else if !REPEATED.contains(&flag.as_str()) {
            return Err(format!(
                "{flag} is given twice; only {} may be",
                REPEATED.join(", ")
            ));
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
            "--path" => o.paths.push(value()?.into()),
            "--prefix" => o.prefix = value()?,
            "--package" => o.package = Some(value()?.into()),
            "--jobs" => {
                let n: usize = value()?.parse().map_err(|_| "--jobs needs a number")?;
                o.jobs = Some(n.max(1));
            }
            "--hook" => o.hook = Some(value()?),
            "--on-finding" => {
                o.on_finding = Some(match value()?.as_str() {
                    "fail" => OnFinding::Fail,
                    "report" => OnFinding::Report,
                    _ => return Err("--on-finding takes fail or report".to_owned()),
                });
            }
            "--input" => o.inputs.push(value()?.into()),
            "--output" => o.output = Some(value()?.into()),
            "--per" => o.per.push(value()?),
            "--profiles" => o.profiles = Some(value()?.into()),
            "--ignore" => o.ignore = Some(value()?),
            "--floor" => o.floors.push(value()?),
            "--group" => o.groups.push(value()?.into()),
            "--cuda" => o.cuda = Some(value()?.into()),
            "--cuda-arch" => o.cuda_arch = Some(value()?),
            // An option that belongs to a command and takes no value.
            _ if !commands.is_empty() => o.switches.push(flag),
            other => {
                return Err(format!(
                    "unknown option `{other}`; `toolkeeper --help` lists them, and a value is a word of its own"
                ));
            }
        }
    }
    together(&o, &given)?;
    Ok(o)
}

/// Refuse options that do not go together. `given` holds each option once.
fn together(o: &Opts, given: &[String]) -> Result<(), String> {
    // A hook and a tier would each name the tier to run, and running one
    // would pass or fail in place of the other.
    if o.hook.is_some() && o.tier.is_some() {
        return Err("--hook and --tier each name the tier to run; give one of them".to_owned());
    }
    if o.on("--check") && o.on("--lock") {
        return Err("--check writes nothing and --lock a file; give one".to_owned());
    }
    // The package is the same for every project: an option beside it would
    // name a manifest, a root or a prefix that nothing reads.
    if o.package.is_some() && given.len() > 1 {
        return Err("--package reads no manifest and writes no fragment; give it alone".to_owned());
    }
    if o.on("--no-targets") && given.iter().any(|g| g == "--prefix") {
        return Err("--prefix names targets and --no-targets writes none; give one".to_owned());
    }
    if o.on("--catalogue") && given.len() > 1 {
        return Err("--catalogue reads no manifest; give it alone".to_owned());
    }
    if o.command == "flags" && given.iter().any(|g| g == "--manifest" || g == "--root") {
        return Err("flags reads no manifest; it takes no --manifest and no --root".to_owned());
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
    Ok(())
}

/// How many tool processes run at once: `--jobs`, or one for each core.
fn jobs(o: &Opts) -> usize {
    o.jobs
        .unwrap_or_else(|| std::thread::available_parallelism().map_or(1, usize::from))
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

/// The SHA-256 of the archive at `url` now, as a digest. curl fetches it
/// and sha256sum reads it as it arrives, so nothing is kept.
fn archive_digest(url: &str) -> Result<String, String> {
    use std::process::Stdio;
    let failed = |why: &dyn std::fmt::Display| format!("could not fetch `{url}`: {why}");
    let mut curl = Command::new("curl")
        .args(["-fsSL", "--retry", "5", "--", url])
        .stdout(Stdio::piped())
        .spawn()
        .map_err(|e| failed(&format_args!("curl: {e}")))?;
    let sum = Command::new("sha256sum")
        .stdin(curl.stdout.take().expect("the output was piped"))
        .stderr(Stdio::inherit())
        .output()
        .map_err(|e| failed(&format_args!("sha256sum: {e}")));
    // An archive that did not arrive whole has a checksum all the same.
    let fetched = curl.wait().map_err(|e| failed(&e))?;
    let sum = sum?;
    if !fetched.success() || !sum.status.success() {
        return Err(failed(&"curl or sha256sum failed"));
    }
    let hex = String::from_utf8_lossy(&sum.stdout);
    Ok(format!(
        "sha256:{}",
        hex.split(' ').next().unwrap_or_default()
    ))
}

/// The image files for `project`. The lock file, named as the manifest with
/// the extension `lock`, gives each image and each archive the Dockerfile
/// names its digest, which is written beside it; without a lock file the
/// names are written alone. With `renew` the digests are asked of the
/// registries, the archives are fetched, and the lock file is written.
///
/// A lock file that does not hold exactly what the Dockerfile names is an
/// error: a name left without a digest would build from bytes nobody
/// recorded.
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
            return Ok(None);
        }
        if !new.contains_key(reference) {
            let digest = match &old {
                Some(old) => old.get(reference).cloned().ok_or_else(|| {
                    named(&format_args!(
                        "no digest for `{reference}`; run `toolkeeper image --lock`"
                    ))
                })?,
                None if reference.starts_with("https://") => archive_digest(reference)?,
                None => registry_digest(reference)?,
            };
            // The digest becomes part of a Dockerfile line and of the lock.
            let hex = digest.strip_prefix("sha256:").unwrap_or_default();
            if hex.len() != 64 || !hex.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f')) {
                return Err(format!("`{reference}`: `{digest}` is not a sha256 digest"));
            }
            new.insert(reference.to_owned(), digest);
        }
        Ok(Some(new[reference].clone()))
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

/// What `--path` named, as paths from `root`: the root itself is the empty
/// one. A path that is not there, or not in the project, is refused: a run
/// given no file of it would pass.
fn under(root: &Path, paths: &[PathBuf]) -> Result<Vec<String>, String> {
    let from_root = |path: &PathBuf| {
        let real = path
            .canonicalize()
            .map_err(|e| format!("--path {}: {e}", path.display()))?;
        match real.strip_prefix(root).map(Path::to_str) {
            Ok(Some(inside)) => Ok(inside.to_owned()),
            _ => Err(format!(
                "--path {} is not under the project root, {}",
                path.display(),
                root.display()
            )),
        }
    };
    paths.iter().map(from_root).collect()
}

/// An error that names the staged files whose working copy differs from
/// what is staged, none in a run that fixes or has nothing staged: with
/// nothing staged no file can differ, and git, given no name, would
/// compare every file of the project.
fn same_as_staged(ctx: &run::Ctx, found: &str, to_do: &str) -> Result<(), String> {
    let (Some(staged), false) = (ctx.staged.as_ref().filter(|s| !s.is_empty()), ctx.fix) else {
        return Ok(());
    };
    let partly = run::partly_staged(&ctx.root, staged)?;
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
}

/// Run `tools` into `report`, a check of the staged files on what is staged.
///
/// Such a check reads the working copy, which holds what is staged while
/// the run lasts: the unstaged changes are set aside before the tools run.
/// Where a staged file differs all the same, a check would pass or refuse
/// content the commit does not record, so the run stops: before the tools
/// run, at a difference that is not set aside, as a submodule's is not, and
/// after them, when one has written a file it was given to check. A fixing
/// run writes the working copy and is restaged by the caller, so it reads
/// that copy as it is.
fn run_as_staged(
    project: &Project,
    tools: &[&manifest::Tool],
    ctx: &run::Ctx,
    report: &mut report::Report,
) -> Result<(), String> {
    let aside = match &ctx.staged {
        Some(staged) if !ctx.fix && !staged.is_empty() => aside::set_aside(&ctx.root)?,
        _ => None,
    };
    if let Some(aside) = &aside {
        complain(&format!(
            "unstaged changes are set aside while the checks run, in {}",
            aside.patch().display()
        ));
    }
    let checked = same_as_staged(
        ctx,
        "have unstaged changes that are not set aside, and the checks read the working copy",
        "Stage or stash those changes",
    )
    .and_then(|()| run::run(project, tools, ctx))
    .and_then(|ran| {
        *report = ran;
        same_as_staged(
            ctx,
            "were changed by a tool during the run, and the commit would record them as staged",
            "Stage them",
        )
    });
    aside.map_or(Ok(()), aside::Aside::put_back).and(checked)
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
    if tools.is_empty() {
        return Err("no tools are selected; `toolkeeper list` shows each tool's tiers".to_owned());
    }
    if tools.iter().all(|t| t.check.is_none()) {
        return Err(
            "no tool selected has a check; `toolkeeper list --catalogue` prints what a build calls"
                .to_owned(),
        );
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
    let fix = o.on("--fix");
    let mut ctx = run::Ctx {
        jobs: jobs(&o),
        paths: under(&root, &o.paths)?,
        root,
        on_finding: o.on_finding,
        verbose: o.on("--verbose"),
        idle: [run::Idle::Skips, run::Idle::Fails][usize::from(o.on("--no-skip"))],
        build_dir: o.build_dir,
        fix,
        staged: None,
        extra: o.extra,
        capture: o.report.is_some() || o.summary.is_some(),
    };
    // A run that stops is recorded as one, with the results it reached, so
    // that neither file is left saying what an earlier run found.
    let mut report = report::Report {
        code: 2,
        secs: 0.0,
        entries: Vec::new(),
        lost: None,
        stopped: None,
    };
    let ran = (|| {
        ctx.staged = staged.then(|| run::staged(&ctx.root)).transpose()?;
        run_as_staged(project, tools, &ctx, &mut report)
    })();
    if let Err(why) = &ran {
        report.code = 2;
        report.stopped = Some(why.clone());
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

/// The `coverage` command: write a report from the profiles, or take the
/// figures of the one `--input`; then print them beside their floors, and
/// append them to the summary when asked. With `--clean` only the profiles
/// of earlier runs are removed.
fn coverage(o: &Opts, project: &Project, root: &Path) -> Result<u8, String> {
    let reports = o.output.is_some() || o.ignore.is_some() || !o.extra.is_empty();
    let figures = [o.inputs.len(), o.floors.len(), o.groups.len()] != [0; 3] || o.summary.is_some();
    if o.on("--clean") {
        return match &o.profiles {
            Some(profiles) if !reports && !figures => build::coverage_clean(profiles),
            _ => Err("coverage --clean takes --profiles and nothing else".to_owned()),
        };
    }
    let from = match (o.inputs.as_slice(), &o.profiles, &o.output) {
        ([input], None, _) if !reports => input.clone(),
        ([], Some(profiles), Some(output)) => {
            let ignore = o.ignore.as_deref();
            let code = build::coverage(project, root, profiles, output, ignore, &o.extra)?;
            if code != 0 {
                return Ok(code);
            }
            output.join("summary.json")
        }
        _ => {
            return Err(
                "coverage needs --profiles and --output to write a report, or one --input to \
                 read one"
                    .to_owned(),
            );
        }
    };
    let figures = figures::Figures::read(&from)?;
    let (mut text, under) = figures.check(&from.to_string_lossy(), &o.floors)?;
    if !o.groups.is_empty() {
        text.push_str(&figures.by_directory(&o.groups, root)?);
    }
    show(&text);
    for why in &under {
        complain(why);
    }
    if let Some(path) = &o.summary {
        write_file(path, &text, true)
            .map_err(|why| format!("could not write the summary: {why}"))?;
    }
    Ok(u8::from(!under.is_empty()))
}

/// One of the commands a build calls, with what the command line gave it.
fn build_command(o: &Opts, project: &Project, root: &Path) -> Result<u8, String> {
    match o.command.as_str() {
        "upx" => {
            let [input] = o.inputs.as_slice() else {
                return Err("upx takes one file: give one --input".to_owned());
            };
            let output = o.output.as_deref();
            let allow = o.on("--allow-unpacked");
            let what = match (o.on("--unpack"), o.on("--test")) {
                (false, false) => build::Upx::Pack { allow },
                _ if allow => {
                    return Err(
                        "--allow-unpacked is for packing: not with --unpack or --test".into(),
                    );
                }
                (true, true) => return Err("give one of --unpack and --test".to_owned()),
                (true, false) => build::Upx::Unpack,
                (false, true) if output.is_some() => {
                    return Err("--test writes nothing: give no --output".to_owned());
                }
                (false, true) => build::Upx::Test,
            };
            build::upx(project, root, input, output, &what, &o.extra)
        }
        "doxygen" => {
            let output = o.output.as_deref().ok_or("doxygen needs --output")?;
            if !o.per.is_empty() && o.inputs.is_empty() {
                return Err(
                    "--per looks under the directories --input names: none is given".into(),
                );
            }
            let ask = doxygen::Ask {
                inputs: &o.inputs,
                per: &o.per,
                output,
                settings: &o.extra,
                strict: o.on("--warnings-as-errors"),
                jobs: jobs(o),
            };
            doxygen::doxygen(project, root, &ask)
        }
        "command" => {
            let [name] = o.extra.as_slice() else {
                return Err("command takes one tool: `toolkeeper command <tool>`".to_owned());
            };
            build::command(project, root, name)
        }
        "ccache" | "sccache" => match o.switches.as_slice() {
            [action] => build::cache(project, root, &o.command, action),
            _ if o.command == "ccache" => {
                Err("ccache takes one of --stats, --zero and --clear".to_owned())
            }
            _ => Err("sccache takes one of --stats and --zero".to_owned()),
        },
        "clang-tidy" => {
            let arch = o.cuda_arch.as_deref();
            let cuda = match (&o.cuda, arch) {
                (Some(toolkit), arch) => Some((toolkit.as_path(), arch)),
                (None, Some(_)) => return Err("--cuda-arch needs --cuda".to_owned()),
                (None, None) => None,
            };
            build::clang_tidy(project, root, cuda, o.on_finding, &o.extra)
        }
        "sbom" => {
            let output = o.output.as_deref().ok_or("sbom needs --output")?;
            build::sbom(project, root, output, &o.extra)
        }
        "coverage" => coverage(o, project, root),
        other => Err(unknown_command(other)),
    }
}

/// Do what the command line asks where that reads no manifest: write the
/// CMake package, list the catalogue's commands, print a build's flags.
/// Whether it was one of those.
fn without_manifest(o: &Opts) -> Result<bool, String> {
    if let Some(dir) = &o.package {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        for (name, text) in emit::cmake_package(&exe)? {
            let path = dir.join(name);
            write_file(&path, &text, false)?;
            show(&format!("wrote {}\n", path.display()));
        }
        return Ok(true);
    }
    if o.on("--catalogue") {
        show(&api::commands(&Project::catalogue()?.tools));
        return Ok(true);
    }
    if o.command == "flags" {
        let kind = flags::Kind {
            link: o.on("--link"),
            rust: o.on("--rust"),
            mcdc: o.on("--mcdc"),
            profiles: o.profiles.clone(),
        };
        let flags = flags::of(&o.extra, &kind)?;
        show(
            &flags
                .iter()
                .fold(String::new(), |out, flag| out + flag + "\n"),
        );
        return Ok(true);
    }
    Ok(false)
}

/// Paths on the command line are taken from the directory toolkeeper is
/// started in, once, here; the commands then use them as given. Paths in the
/// manifest are taken from the project root.
fn dispatch(mut o: Opts) -> Result<u8, String> {
    if without_manifest(&o)? {
        return Ok(0);
    }
    let canonical = |p: &PathBuf| {
        p.canonicalize()
            .map_err(|e| format!("{}: {e}", p.display()))
    };
    o.build_dir = o
        .build_dir
        .map(std::path::absolute)
        .transpose()
        .map_err(|e| format!("--build-dir: {e}"))?;
    let manifest = canonical(&o.manifest).map_err(|e| {
        format!("{e}; start in the directory that holds the manifest, or name it with --manifest")
    })?;
    let mut project = Project::load(&manifest)?;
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
    project.read_toolchain(&root)?;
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
        "files" => {
            let paths = under(&root, &o.paths)?;
            (run::files(&project, &tools, &root, staged, &paths)?, 0)
        }
        "doctor" => {
            let (report, healthy) = emit::doctor(&tools, &root, o.build_dir.as_deref());
            (report, if healthy { 0 } else { 2 })
        }
        "cmake" => {
            let exe = std::env::current_exe().map_err(|e| e.to_string())?;
            let prefix = (!o.on("--no-targets")).then_some(o.prefix.as_str());
            (emit::cmake(&project, &exe, &manifest, &root, prefix)?, 0)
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
        _ => return build_command(&o, &project, &root),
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

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{USAGE, commands_of};

    /// @test The README's two tables of options hold the options the usage
    /// text lists and no other, and name for each the commands that take
    /// it: `run` alone for an option of its table. The synopsis of each
    /// other command shows the option.
    #[test]
    fn the_readme_names_the_commands_of_each_option() {
        let readme = include_str!("../../../README.md");
        let first_word = |text: &'static str| text.split([' ', ',', '`']).next().unwrap();
        let mut listed = Vec::new();
        for row in readme.lines().filter(|l| l.starts_with("| `--")) {
            let cells: Vec<&str> = row.split('|').map(str::trim).collect();
            let option = first_word(cells[1].trim_start_matches('`'));
            let commands: Vec<&str> = match cells.as_slice() {
                [_, _, _, _] => vec!["run"],
                [_, _, every, _, _] if every.starts_with("every command") => Vec::new(),
                [_, _, named, _, _] => named.split(", ").map(|c| c.trim_matches('`')).collect(),
                _ => panic!("{row}"),
            };
            assert_eq!(
                commands_of(option),
                commands,
                "{option}: the commands that take it (left) are not the README's (right)"
            );
            for command in commands.iter().filter(|c| **c != "run") {
                let synopsis = format!("| `toolkeeper {command} ");
                let shown = [" ", "]", "`"].map(|end| format!("{option}{end}"));
                let mut rows = readme.lines().filter(|l| l.contains(&synopsis));
                assert!(
                    rows.any(|row| shown.iter().any(|form| row.contains(form))),
                    "the README's row of `toolkeeper {command}` does not show {option}"
                );
            }
            listed.push(option);
        }
        let mut usage: Vec<&str> = USAGE
            .lines()
            .filter_map(|l| l.strip_prefix("  --"))
            .map(|l| &l[..first_word(l).len()])
            .collect();
        usage.sort_unstable();
        listed.sort_unstable();
        let listed: Vec<&str> = listed.iter().map(|o| &o[2..]).collect();
        assert_eq!(
            listed, usage,
            "the options of the README's tables (left) are not the usage text's (right)"
        );
    }
}
