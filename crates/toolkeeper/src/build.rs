//! The commands a build calls beside compiling. Each runs the tool the
//! manifest names, at the version it names, and says what of the manifest's
//! `args` it gives the tool. The tool's output is the build's.

use std::fmt::Write as _;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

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

/// How a coverage report is written.
pub struct Cover<'a> {
    /// Leave out the source files whose path matches.
    pub ignore: Option<&'a str>,
    /// Show modified condition/decision coverage in the annotated sources.
    pub mcdc: bool,
    /// Show what llvm-cov warns of only when it fails.
    pub quiet: bool,
}

/* ----------------------------- Helpers ----------------------------- */

/// The manifest's tool `name` and its executable, or why a build cannot
/// call it here.
fn tool<'a>(project: &'a Project, name: &str, root: &Path) -> Result<(&'a Tool, PathBuf), String> {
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
/// Doxygen is started in another directory.
fn absolute(path: &Path) -> Result<PathBuf, String> {
    std::path::absolute(path).map_err(|e| format!("{}: {e}", path.display()))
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
fn at(path: &Path) -> impl Fn(std::io::Error) -> String {
    move |e| format!("{}: {e}", path.display())
}

/// `path` as one quoted value of a Doxygen configuration, where a quote or
/// a backslash would end the value early or carry it on.
fn quoted(path: &Path) -> Result<String, String> {
    let text = path.to_string_lossy();
    if text.contains(['"', '\\', '\n', '\r']) {
        return Err(format!(
            "{text:?} holds a quote, backslash or line break, which a Doxygen configuration \
             cannot carry"
        ));
    }
    Ok(format!("\"{text}\""))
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

/// A new directory for the system's temporary files, this process's own.
fn scratch() -> Result<PathBuf, String> {
    let (base, pid) = (std::env::temp_dir(), std::process::id());
    // Another container that shares the directory may hold this number.
    for n in 0.. {
        let dir = base.join(format!("toolkeeper-{pid}-{n}"));
        match std::fs::create_dir(&dir) {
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
    if ran(command.arg(&input), false)? {
        return Ok(0);
    }
    let input = input.display();
    let failure = match what {
        Upx::Pack { allow: true } => None,
        Upx::Pack { allow: false } => Some(format!("UPX did not pack {input}")),
        Upx::Unpack => Some(format!("UPX did not unpack {input}")),
        Upx::Test => Some(format!("{input} does not pass UPX's test of a packed file")),
    };
    if let Some(failure) = failure {
        crate::complain(&failure);
        return Ok(1);
    }
    match &output {
        Some(output) => {
            std::fs::copy(input.to_string(), output).map_err(at(output))?;
            let output = output.display();
            crate::complain(&format!(
                "UPX did not pack {input}: {output} is a copy that is not packed"
            ));
        }
        None => crate::complain(&format!("UPX did not pack {input}: it stays as it was")),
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

/// Generate documentation with Doxygen into the directory `output`. The
/// configuration is `config`, or the manifest's, and over it are laid the
/// `inputs`, the output directory and each of `settings`, a `KEY=value` in
/// Doxygen's own syntax: what comes later in a configuration replaces what
/// came before. Doxygen is started in the configuration file's directory,
/// where that file's relative paths lead, and reads the whole from standard
/// input, so no file is written beside the project's.
///
/// An input that is not there is an error here: Doxygen itself only warns,
/// and goes on to document what is left.
pub fn doxygen(
    project: &Project,
    root: &Path,
    config: Option<&Path>,
    inputs: &[PathBuf],
    output: &Path,
    settings: &[String],
) -> Result<u8, String> {
    let (tool, bin) = tool(project, "doxygen", root)?;
    let config = match (config, &tool.config) {
        (Some(config), _) => Some(absolute(config)?),
        (None, Some(config)) => Some(root.join(config)),
        (None, None) => None,
    };
    let mut text = String::new();
    if let Some(config) = &config {
        if !config.is_file() {
            return Err(format!("{}: not a file", config.display()));
        }
        let _ = writeln!(text, "@INCLUDE = {}", quoted(config)?);
    }
    if !inputs.is_empty() {
        text.push_str("INPUT =");
        for input in inputs {
            let input = absolute(input)?;
            if !input.exists() {
                return Err(format!("--input {}: nothing is there", input.display()));
            }
            let _ = write!(text, " {}", quoted(&input)?);
        }
        text.push('\n');
    }
    let output = absolute(output)?;
    std::fs::create_dir_all(&output).map_err(at(&output))?;
    let _ = writeln!(text, "OUTPUT_DIRECTORY = {}", quoted(&output)?);
    for setting in settings {
        // A setting's name, as Doxygen writes them: `EXTRACT_ALL`, `SQLITE3_OUTPUT`.
        let key = |k: &str| {
            k.starts_with(|c: char| c.is_ascii_uppercase())
                && k.bytes()
                    .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_')
        };
        // `KEY+=value` adds to a list where `KEY=value` replaces it.
        let parts = setting.split_once('=').map(|(k, value)| {
            let (k, sign) = k.strip_suffix('+').map_or((k, "="), |k| (k, "+="));
            (k, sign, value)
        });
        match parts {
            Some((k, sign, value)) if key(k) && !value.contains('\n') && !value.ends_with('\\') => {
                let _ = writeln!(text, "{k} {sign} {value}");
            }
            _ => {
                return Err(format!(
                    "`{setting}` is not a Doxygen setting: KEY=value or KEY+=value, on one line"
                ));
            }
        }
    }
    let mut command = Command::new(bin);
    command
        .args(tool.build_args(root))
        .arg("-")
        .stdin(Stdio::piped());
    if let Some(dir) = config.as_deref().and_then(Path::parent) {
        command.current_dir(dir);
    }
    let mut child = command.spawn().map_err(|e| format!("doxygen: {e}"))?;
    // A Doxygen that stops before it has read everything fails by its status.
    let _ = child
        .stdin
        .take()
        .expect("the input was piped")
        .write_all(text.as_bytes());
    let status = child.wait().map_err(|e| format!("doxygen: {e}"))?;
    Ok(u8::from(!status.success()))
}

/// Write a coverage report into the directory `output` from the profiles
/// under `profiles`, which the instrumented programs wrote, and from
/// `objects`, the instrumented executables and libraries that hold the
/// coverage maps: the merged profile, annotated sources as HTML, the
/// figures as LCOV and a summary as JSON.
///
/// llvm-profdata is the file beside llvm-cov under the same suffix: the
/// two come as one package and read one format.
///
/// llvm-cov has no switch for its warnings, and each of its calls repeats
/// them: `how.quiet` keeps them for a call that fails.
pub fn coverage(
    project: &Project,
    root: &Path,
    profiles_dir: &Path,
    output: &Path,
    how: &Cover,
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
    let profiles_dir = absolute(profiles_dir)?;
    let mut raw = Vec::new();
    profiles(&profiles_dir, &mut raw)?;
    raw.sort();
    if raw.is_empty() {
        return Err(format!(
            "no .profraw file under {}: run the instrumented programs first",
            profiles_dir.display()
        ));
    }
    // An object that was not built has nothing to report, and the rest do.
    let (built, absent): (Vec<&String>, Vec<&String>) =
        objects.iter().partition(|o| Path::new(o).is_file());
    for object in absent {
        crate::complain(&format!("{object} is not there, and is left out"));
    }
    let Some((first, rest)) = built.split_first() else {
        return Err(if objects.is_empty() {
            "coverage reads the instrumented executables and libraries after `--`: none is given"
        } else {
            "none of the instrumented executables and libraries is there: build them, and run \
             them, first"
        }
        .to_owned());
    };
    let output = absolute(output)?;
    std::fs::create_dir_all(&output).map_err(at(&output))?;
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
    let report = |kind: &str, more: &[&str], into: Option<&Path>| -> Result<bool, String> {
        let mut command = Command::new(&cov);
        command.arg(kind).arg(first);
        command.args(rest.iter().map(|o| format!("-object={o}")));
        command.arg(format!("-instr-profile={}", merged.display()));
        command.args(how.ignore.map(|i| format!("-ignore-filename-regex={i}")));
        command.args(&lead).args(more);
        if let Some(into) = into {
            command.stdout(std::fs::File::create(into).map_err(at(into))?);
        }
        ran(&mut command, how.quiet)
    };
    let html = format!("-output-dir={}", output.join("html").display());
    let mut show = vec!["-format=html", &html];
    if how.mcdc {
        show.push("-show-mcdc");
    }
    let done = report("show", &show, None)?
        && report("export", &["-format=lcov"], Some(&output.join("lcov.info")))?
        && report(
            "export",
            &["-summary-only", "-format=text"],
            Some(&output.join("summary.json")),
        )?;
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
/// after a `--`, the compiler's arguments. With `allow`, or where the
/// manifest has the tool's findings reported, its failure is none here.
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
    allow: bool,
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
    Ok(u8::from(
        !(passed || allow || tool.on_finding == OnFinding::Report),
    ))
}
