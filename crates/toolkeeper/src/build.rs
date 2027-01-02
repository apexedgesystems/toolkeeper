//! The commands a build calls beside compiling. Each runs the tool the
//! manifest names, at the version it names, and says what of the manifest's
//! `args` it gives the tool. The tool's output is the build's.

use std::fmt::Write as _;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::covmap::Maps;
use crate::figures::Figures;
use crate::manifest::{OnFinding, Project, Tool};
use crate::run::installed;

/* ----------------------------- Types ----------------------------- */

/// What `upx` does with its file.
pub enum Upx {
    /// Pack it. With `allow` a file UPX does not pack is no error: it stays
    /// as it was, and the output becomes a copy of it, so what a later step
    /// collects is there either way.
    Pack { allow: bool },
    /// Write the file as it was before it was packed.
    Unpack,
    /// Check that it is a packed file that unpacks whole, and write nothing.
    Test,
}

/* ----------------------------- Helpers ----------------------------- */

/// The manifest's tool `name` and its executable, or why a build cannot
/// call it here.
pub fn tool<'a>(
    project: &'a Project,
    name: &str,
    root: &Path,
) -> Result<(&'a Tool, PathBuf), String> {
    let tool = project
        .tools
        .iter()
        .find(|t| t.name == name)
        .ok_or_else(|| format!("the manifest has no [tool.{name}]"))?;
    let bin = installed(tool, root).map_err(|why| format!("{name}: {why}"))?;
    Ok((tool, bin))
}

/// `path` from the directory toolkeeper was started in. The tools are given
/// absolute paths: one that began with `-` would be read as an option, and
/// Doxygen is started in the project root.
pub fn absolute(path: &Path) -> Result<PathBuf, String> {
    std::path::absolute(path).map_err(at(path))
}

/// Whether `command` ran and succeeded. With `quiet` what it writes to
/// standard error is kept, and shown only when it fails.
fn ran(command: &mut Command, quiet: bool) -> Result<bool, String> {
    let name = command.get_program().to_string_lossy().into_owned();
    let failed = |e: std::io::Error| format!("{name}: {e}");
    if !quiet {
        return Ok(command.status().map_err(failed)?.success());
    }
    let child = command.stderr(Stdio::piped()).spawn().map_err(failed)?;
    let out = child.wait_with_output().map_err(failed)?;
    if !out.status.success() {
        crate::run::deliver("standard error", std::io::stderr(), &out.stderr);
    }
    Ok(out.status.success())
}

/// What went wrong with the file or directory at `path`.
pub fn at(path: &Path) -> impl Fn(std::io::Error) -> String {
    move |e| format!("{}: {e}", path.display())
}

/// Every `.profraw` file under `dir`, through no symlinked directory.
fn profiles(dir: &Path, found: &mut Vec<PathBuf>) -> Result<(), String> {
    for entry in std::fs::read_dir(dir).map_err(at(dir))? {
        let path = entry.map_err(at(dir))?.path();
        let kind = path.symlink_metadata().map_err(at(&path))?;
        if kind.is_dir() {
            profiles(&path, found)?;
        } else if kind.is_file() && path.extension().is_some_and(|e| e == "profraw") {
            found.push(path);
        }
    }
    Ok(())
}

/// A new directory among the system's temporary files, this process's own
/// and closed to other users: it may hold the project's files.
pub fn scratch() -> Result<PathBuf, String> {
    use std::os::unix::fs::DirBuilderExt as _;
    let (base, pid) = (std::env::temp_dir(), std::process::id());
    // Another container that shares the directory may hold this number.
    for n in 0.. {
        let dir = base.join(format!("toolkeeper-{pid}-{n}"));
        match std::fs::DirBuilder::new().mode(0o700).create(&dir) {
            Ok(()) => return Ok(dir),
            Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => {}
            Err(e) => return Err(at(&dir)(e)),
        }
    }
    unreachable!("a free name ends the loop")
}

/* ----------------------------- API ----------------------------- */

/// Print the command line of the manifest's tool `name`, which a build puts
/// into a command of its own: the path, then what the manifest's `config`
/// and `args` add, one word a line. A compiler cache is called this way: the
/// build starts it ahead of the compiler, and toolkeeper runs once for a
/// build and not once for a source.
pub fn command(project: &Project, root: &Path, name: &str) -> Result<u8, String> {
    let (tool, bin) = tool(project, name, root)?;
    if tool.build.is_none() {
        return Err(format!(
            "no build calls {name}: `toolkeeper run --tool {name}` runs it"
        ));
    }
    let mut text = String::new();
    for word in std::iter::once(bin.to_string_lossy().into_owned()).chain(tool.build_args(root)) {
        if word.contains('\n') {
            return Err(format!(
                "{name}: {word:?} holds a line break, and a word is a line"
            ));
        }
        let _ = writeln!(text, "{word}");
    }
    crate::show(&text);
    Ok(0)
}

/// Act on the cache of ccache or sccache, as `name` says: print its
/// statistics, set them to zero or empty it. The manifest's `args` are not
/// given: ccache reads settings from them only ahead of a compiler.
pub fn cache(project: &Project, root: &Path, name: &str, action: &str) -> Result<u8, String> {
    let (_, bin) = tool(project, name, root)?;
    let flag = match action {
        "--stats" => "--show-stats",
        "--zero" => "--zero-stats",
        other => other,
    };
    Ok(u8::from(!ran(Command::new(bin).arg(flag), false)?))
}

/// Do `what` with `input`, by UPX: in place, or into `output`. UPX writes
/// into a directory that exists and not over a file, so the directory of
/// `output` is made and an earlier `output` removed first.
pub fn upx(
    project: &Project,
    root: &Path,
    input: &Path,
    output: Option<&Path>,
    what: &Upx,
    args: &[String],
) -> Result<u8, String> {
    let (tool, bin) = tool(project, "upx", root)?;
    let input = absolute(input)?;
    if !input.is_file() {
        return Err(format!("--input {}: not a file", input.display()));
    }
    let output = output.map(absolute).transpose()?;
    let mut command = Command::new(bin);
    command.args(tool.build_args(root)).args(args);
    // UPX packs unless it is told otherwise. It takes the arguments for
    // packing, which the manifest's are, beside either of the other two.
    command.args(match what {
        Upx::Pack { .. } => None,
        Upx::Unpack => Some("-d"),
        Upx::Test => Some("-t"),
    });
    if let Some(output) = &output {
        // The earlier output is removed below, so one that is the input by
        // another path, or by a link, would take the input with it.
        if matches!((output.canonicalize(), input.canonicalize()), (Ok(o), Ok(i)) if o == i) {
            return Err("--output names the input; leave it out to write in place".to_owned());
        }
        if let Some(dir) = output.parent() {
            std::fs::create_dir_all(dir).map_err(at(dir))?;
        }
        match std::fs::remove_file(output) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(at(output)(e)),
            _ => {}
        }
        command.arg("-o").arg(output);
    }
    let status = command
        .arg(&input)
        .status()
        .map_err(|e| format!("{}: {e}", command.get_program().to_string_lossy()))?;
    if status.success() {
        return Ok(0);
    }
    // UPX exits 2 where it declines the file and 1 where it fails: a file
    // packed already or one that would not get smaller against an option
    // it does not know or a file it cannot write.
    let declined = status.code() == Some(2);
    let shown = input.display();
    let (failure, allowed) = match what {
        Upx::Pack { allow } if declined => (format!("UPX did not pack {shown}"), *allow),
        Upx::Pack { .. } => (format!("UPX failed on {shown} ({status})"), false),
        Upx::Unpack => (format!("UPX did not unpack {shown}"), false),
        Upx::Test => (
            format!("{shown} does not pass UPX's test of a packed file"),
            false,
        ),
    };
    if !allowed {
        // What UPX wrote before it stopped is no packed file.
        if let Some(output) = &output {
            match std::fs::remove_file(output) {
                Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(at(output)(e)),
                _ => {}
            }
        }
        crate::complain(&failure);
        return Ok(1);
    }
    match &output {
        Some(output) => {
            std::fs::copy(&input, output).map_err(at(output))?;
            let output = output.display();
            crate::complain(&format!("{failure}: {output} is a copy that is not packed"));
        }
        None => crate::complain(&format!("{failure}: it stays as it was")),
    }
    Ok(0)
}

/// Write what the project at `root` is made of, as its lock files say, into
/// the file `output`: a `CycloneDX` bill of materials, by Trivy. The
/// manifest's `args` are the check's, which choose what is scanned for, and
/// nothing is here; `args` are the call's own.
pub fn sbom(project: &Project, root: &Path, output: &Path, args: &[String]) -> Result<u8, String> {
    let (_, bin) = tool(project, "trivy", root)?;
    let output = absolute(output)?;
    if let Some(dir) = output.parent() {
        std::fs::create_dir_all(dir).map_err(at(dir))?;
    }
    let mut command = Command::new(bin);
    command
        .args(["fs", "--format", "cyclonedx", "--skip-version-check"])
        .args(["--disable-telemetry", "--output"])
        .arg(output)
        .args(args)
        .arg(".")
        .current_dir(root);
    Ok(u8::from(!ran(&mut command, false)?))
}

/// Remove every profile under `dir`, so that the next report counts only
/// the programs run after it. A directory that is not there holds none.
pub fn coverage_clean(dir: &Path) -> Result<u8, String> {
    let mut raw = Vec::new();
    if dir.try_exists().map_err(at(dir))? {
        profiles(dir, &mut raw)?;
    }
    for path in &raw {
        std::fs::remove_file(path).map_err(at(path))?;
    }
    crate::show(&format!("removed {} profile(s)\n", raw.len()));
    Ok(0)
}

/// The profiles under `dir` that runs of `built`, the instrumented
/// executables and libraries there are, may have written, in order. A
/// profile older than each of those was written before any of them was
/// linked: it is an earlier build's, and is left out by count. With none
/// left the programs have not run, which is an error.
fn recorded(dir: &Path, built: &[&String]) -> Result<Vec<PathBuf>, String> {
    let mut raw = Vec::new();
    if dir.try_exists().map_err(at(dir))? {
        profiles(dir, &mut raw)?;
    }
    raw.sort();
    let dir = dir.display();
    if raw.is_empty() {
        return Err(format!(
            "no .profraw file under {dir}: run the instrumented programs first"
        ));
    }
    let modified = |path: &Path| std::fs::metadata(path).and_then(|m| m.modified()).ok();
    let linked = built.iter().filter_map(|o| modified(Path::new(o))).min();
    let found = raw.len();
    raw.retain(|profile| !matches!((modified(profile), linked), (Some(p), Some(l)) if p < l));
    if raw.len() < found {
        let earlier = format!("{} of the {found} profiles under {dir}", found - raw.len());
        let why = "older than each of the programs, so an earlier build's";
        if raw.is_empty() {
            return Err(format!("{earlier} are {why}: run the programs first"));
        }
        crate::complain(&format!("{earlier} are {why}, and are left out"));
    }
    Ok(raw)
}

/// Write a coverage report into the directory `output` from the profiles
/// under `profiles`, which the instrumented programs wrote, and from
/// `objects`, the instrumented executables and libraries that hold the
/// coverage maps: the merged profile, annotated sources as HTML with the
/// figures of each directory, the figures as LCOV and a summary as JSON.
/// Source files whose path matches `ignore` are left out.
///
/// llvm-profdata is the file beside llvm-cov under the same suffix: the
/// two come as one package and read one format.
///
/// llvm-cov has no switch for its warnings, and each of its calls repeats
/// them: the first call's are shown, and another's when it fails.
pub fn coverage(
    project: &Project,
    root: &Path,
    profiles_dir: &Path,
    output: &Path,
    ignore: Option<&str>,
    objects: &[String],
) -> Result<u8, String> {
    let (tool, cov) = tool(project, "llvm-cov", root)?;
    let name = cov.file_name().unwrap_or_default().to_string_lossy();
    let profdata = cov.with_file_name(name.replacen("cov", "profdata", 1));
    if !profdata.is_file() {
        return Err(format!(
            "{} is not there, beside llvm-cov",
            profdata.display()
        ));
    }
    // An object that was not built has nothing to report, and the rest do.
    let (built, absent): (Vec<&String>, Vec<&String>) =
        objects.iter().partition(|o| Path::new(o).is_file());
    for object in absent {
        crate::complain(&format!("{object} is not there, and is left out"));
    }
    if built.is_empty() {
        return Err(if objects.is_empty() {
            "coverage reads the instrumented executables and libraries after `--`: none is given"
        } else {
            "none of the instrumented executables and libraries is there: build them, and run \
             them, first"
        }
        .to_owned());
    }
    let raw = recorded(&absolute(profiles_dir)?, &built)?;
    let output = absolute(output)?;
    std::fs::create_dir_all(&output).map_err(at(&output))?;
    // The maps go to llvm-cov as one object. Where there are none to take,
    // in a static library for one, llvm-cov is given the file itself.
    let mut maps = Maps::default();
    let mut read = Vec::new();
    for object in built {
        let path = Path::new(object);
        if !maps.take(&std::fs::read(path).map_err(at(path))?) {
            read.push(object.clone());
        }
    }
    if !maps.is_empty() {
        let path = output.join("maps.o");
        std::fs::write(&path, maps.object()).map_err(at(&path))?;
        read.insert(0, path.to_string_lossy().into_owned());
    }
    // The profiles are named in a file: a build's worth of them is more
    // than one command line holds.
    let list = output.join("profiles.txt");
    let names: Vec<_> = raw.iter().map(|p| p.to_string_lossy()).collect();
    std::fs::write(&list, names.join("\n") + "\n").map_err(at(&list))?;
    let merged = output.join("merged.profdata");
    let mut merge = Command::new(profdata);
    merge.args(["merge", "-sparse", "-f"]).arg(&list);
    if !ran(merge.arg("-o").arg(&merged), false)? {
        return Ok(1);
    }
    let lead = tool.build_args(root);
    let report =
        |kind: &str, more: &[&str], into: Option<&Path>, quiet: bool| -> Result<bool, String> {
            let mut command = Command::new(&cov);
            command.arg(kind).arg(&read[0]);
            command.args(read[1..].iter().map(|o| format!("-object={o}")));
            command.arg(format!("-instr-profile={}", merged.display()));
            command.args(ignore.map(|i| format!("-ignore-filename-regex={i}")));
            command.args(&lead).args(more);
            if let Some(into) = into {
                command.stdout(std::fs::File::create(into).map_err(at(into))?);
            }
            ran(&mut command, quiet)
        };
    let summary = output.join("summary.json");
    let only = ["-summary-only", "-format=text"];
    if !report("export", &only, Some(&summary), false)? {
        return Ok(1);
    }
    let figures = Figures::read(&summary)?;
    let html = format!("-output-dir={}", output.join("html").display());
    let mut show = vec!["-format=html", &html];
    // A page for each directory with its figures, from LLVM 18 on.
    let version = tool.installed_version(&cov, root).unwrap_or_default();
    let major = version.split('.').next().and_then(|m| m.parse().ok());
    if major.is_some_and(|major: u32| major >= 18) {
        show.push("-show-directory-coverage");
    }
    if figures.mcdc() {
        show.extend(["-show-mcdc", "-show-mcdc-summary"]);
    }
    let lcov = output.join("lcov.info");
    let done = report("show", &show, None, true)?
        && report("export", &["-format=lcov"], Some(&lcov), true)?;
    if done {
        crate::show(&format!(
            "coverage of {} profile(s): {}/html/index.html, lcov.info, summary.json\n",
            raw.len(),
            output.display()
        ));
    }
    Ok(u8::from(!done))
}

/// Run clang-tidy with `args`, its own command line: options, sources and,
/// after a `--`, the compiler's arguments. Its failure is none here where
/// findings are reported, by `on_finding` or else by the manifest.
///
/// With `cuda`, a toolkit's directory and the GPU architecture, the sources
/// are CUDA ones and the compiler's arguments begin with what makes Clang
/// read them. Clang looks for the toolkit's headers in its `include` alone,
/// where nvcc also reads `include/cccl`, which holds Thrust and libcu++ from
/// 13.0 on. Clang's own CUDA headers include one that toolkits from 12.0 on
/// no longer hold: an empty one stands in. Both directories are searched
/// after every other, so a header found elsewhere is the one read. Of a
/// toolkit newer than it knows Clang warns for every file, which is no
/// finding in the file: that one warning is switched off.
pub fn clang_tidy(
    project: &Project,
    root: &Path,
    cuda: Option<(&Path, Option<&str>)>,
    on_finding: Option<OnFinding>,
    args: &[String],
) -> Result<u8, String> {
    let (tool, bin) = tool(project, "clang-tidy", root)?;
    if args.is_empty() {
        return Err("clang-tidy takes its sources after `--`: none is given".to_owned());
    }
    let mut command = Command::new(bin);
    command.args(tool.build_args(root)).arg("--quiet");
    let passed = match cuda {
        None => ran(command.args(args), false)?,
        Some((toolkit, arch)) => {
            let toolkit = absolute(toolkit)?;
            if !toolkit.is_dir() {
                return Err(format!("--cuda {}: not a directory", toolkit.display()));
            }
            let own = args.iter().position(|a| a == "--").unwrap_or(args.len());
            command.args(&args[..own]).args(["--", "-x", "cuda"]);
            command.arg("-Wno-unknown-cuda-version");
            command.arg(format!("--cuda-path={}", toolkit.display()));
            command.args(arch.map(|a| {
                let number = a.strip_prefix("sm_").unwrap_or(a);
                format!("--cuda-gpu-arch=sm_{number}")
            }));
            let stand_in = scratch()?;
            command.arg("-idirafter").arg(toolkit.join("include/cccl"));
            command.arg("-idirafter").arg(&stand_in);
            command.args(args.iter().skip(own + 1));
            let header = stand_in.join("texture_fetch_functions.h");
            let passed = std::fs::write(&header, "")
                .map_err(at(&header))
                .and_then(|()| ran(&mut command, false));
            // What is left behind is an empty file among temporary ones.
            let _ = std::fs::remove_dir_all(&stand_in);
            passed?
        }
    };
    let reported = on_finding.unwrap_or(tool.on_finding) == OnFinding::Report;
    Ok(u8::from(!(passed || reported)))
}
