//! Finding the tools, choosing the files and running the checks.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::fmt::Write as _;
use std::io::{BufRead as _, Read as _};
use std::os::fd::{AsFd as _, AsRawFd as _, BorrowedFd};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, ExitStatus, Output, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Condvar, Mutex, OnceLock};
use std::time::{Duration, Instant};

use crate::git;
use crate::manifest::{Absent, OnFinding, Place, Project, Recipe, Tool};
use crate::report::{Entry, Report};

/* ----------------------------- Constants ----------------------------- */

/// Every project file: tracked, plus untracked ones git does not ignore.
const ALL: &[&str] = &[
    "ls-files",
    "-z",
    "--cached",
    "--others",
    "--exclude-standard",
];

/// The index entries a commit is about to record: added, copied, modified,
/// renamed, or changed in type, as a link that became a file is.
const STAGED: &[&str] = &[
    "diff",
    "--cached",
    "--name-only",
    "--relative",
    "-z",
    "--diff-filter=ACMRT",
];

/// The most staged files git is asked about by name.
const NAMED_FILES: usize = 16;

/// The most bytes of paths one batch holds: what `xargs` puts on a command
/// line unless told otherwise, and below every system's limit.
const BATCH_BYTES: usize = 128 * 1024;

/// The most of a file read for the line that names its interpreter.
const SHEBANG_BYTES: u64 = 256;

/// The most of a whole-project tool's output kept for the report and the
/// summary, in bytes. What it prints beyond that still reaches the terminal,
/// and of each line there the end is kept, a byte, which the summary counts.
const KEPT_BYTES: usize = 1024 * 1024;

/// The time between two looks at whether a running tool has ended. It is how
/// late a tool that left a process holding its output is seen to have ended;
/// any other is seen at once, by its pipes.
const PAUSE: Duration = Duration::from_millis(100);

/// How long output is still read after its tool has ended, while another
/// process holds the pipe open.
const GRACE: Duration = Duration::from_millis(500);

/// The names of a cmake-format configuration file, in the order that tool
/// looks for them in a directory.
const CMAKE_FORMAT: [&str; 7] = [
    ".cmake-format",
    ".cmake-format.py",
    ".cmake-format.json",
    ".cmake-format.yaml",
    "cmake-format.py",
    "cmake-format.json",
    "cmake-format.yaml",
];

/// The first failure to write output that is toolkeeper's own to deliver.
static LOST: OnceLock<String> = OnceLock::new();

/* ----------------------------- Types ----------------------------- */

/// Where and how a run happens.
pub struct Ctx {
    pub root: PathBuf,
    pub build_dir: Option<PathBuf>,
    pub fix: bool,
    /// The files staged for commit, when tools are given only those.
    pub staged: Option<Vec<String>>,
    /// The directories and files, as paths from the root, that tools are
    /// given files under. Empty: the whole project.
    pub paths: Vec<String>,
    /// Arguments added to the one selected tool, ahead of its file list.
    pub extra: Vec<String>,
    /// Keep what tools without a file list print, for a report. They still
    /// print as they go.
    pub capture: bool,
    /// What a finding does in this run, in place of each tool's own.
    pub on_finding: Option<OnFinding>,
    /// Show what a tool that is given files prints when it passes as well.
    pub verbose: bool,
    pub idle: Idle,
    pub jobs: usize,
}

/// What a tool with no file to read is to a run: passed over, or the run's
/// failure, for a gate that must have checked something.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Idle {
    Skips,
    Fails,
}

/// Why a tool the build calls, which has no check, is skipped by a run.
const PROVIDED: &str = "provided, not run";

/// What became of one tool in a run.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outcome {
    Pass,
    Findings,
    /// The tool could not be run, or a built-in check did not complete; the
    /// reason is kept.
    Unusable(String),
    /// Nothing for the tool to do, such as no matching file.
    Skipped(&'static str),
}

impl Outcome {
    /// What two calls of one tool come to: one that did not run to its end
    /// outranks one with findings, and the first of two such stands.
    fn and(self, next: Self) -> Self {
        if next == Self::Pass || matches!(self, Self::Unusable(_)) {
            self
        } else {
            next
        }
    }
}

/// The project's files that a run's tools may be given.
#[derive(Default)]
struct Scope {
    /// In path order.
    files: Vec<String>,
    /// The interpreter each script among them names on its first line.
    scripts: HashMap<String, String>,
}

/// One entry of a compile database, as far as it is read here.
#[derive(serde::Deserialize)]
struct Compiled {
    directory: PathBuf,
    file: PathBuf,
}

/// Bounds how many tool processes run at once, across every tool.
struct Slots {
    free: Mutex<usize>,
    freed: Condvar,
}

impl Slots {
    fn new(count: usize) -> Self {
        Self {
            free: Mutex::new(count),
            freed: Condvar::new(),
        }
    }

    /// Run `work` while holding one slot.
    fn hold<T>(&self, work: impl FnOnce() -> T) -> T {
        let mut free = self.free.lock().expect("no thread panics holding it");
        while *free == 0 {
            free = self.freed.wait(free).expect("no thread panics holding it");
        }
        *free -= 1;
        drop(free);
        let out = work();
        *self.free.lock().expect("no thread panics holding it") += 1;
        self.freed.notify_one();
        out
    }
}

/// What running one tool gave, before its `on_finding` says how findings
/// count. The report's entry is made from it.
struct Done {
    outcome: Outcome,
    /// How many files the tool was given, or was run for.
    files: usize,
    secs: f64,
    /// What its failing batches printed.
    output: Vec<u8>,
}

/* ----------------------------- Helpers ----------------------------- */

/// Whether `path` is a file this process may execute, asked of the system
/// for the effective user, so access lists and mount options count. Only a
/// refusal of access says no: where the question cannot be put, starting the
/// tool answers it.
fn executable(path: &Path) -> bool {
    use rustix::fs::{Access, AtFlags, CWD, accessat};
    path.is_file()
        && accessat(CWD, path, Access::EXEC_OK, AtFlags::EACCESS) != Err(rustix::io::Errno::ACCESS)
}

/// The program the first line of the file at `path` has run it: `sh` for
/// `#!/bin/sh`, and for `#!/usr/bin/env -S bash -e` what `env` starts.
fn interpreter(path: &Path) -> Option<String> {
    let mut first = Vec::new();
    let file = std::fs::File::open(path).ok()?;
    file.take(SHEBANG_BYTES).read_to_end(&mut first).ok()?;
    let first = String::from_utf8_lossy(first.split(|&b| b == b'\n').next()?);
    let mut words = first.strip_prefix("#!")?.split_whitespace();
    let name = |word: &str| word.rsplit('/').next().map(str::to_owned);
    match name(words.next()?)? {
        env if env == "env" => name(words.find(|w| !w.starts_with('-') && !w.contains('='))?),
        program => Some(program),
    }
}

/// What the Python program `code` prints when the interpreter the script
/// `bin` names on its first line runs it with `args`. Nothing when that is
/// a shell, which would read the code as commands.
fn ask_python(bin: &Path, code: &str, args: &[&str]) -> Option<String> {
    let mut line = String::new();
    std::io::BufReader::new(std::fs::File::open(bin).ok()?)
        .read_line(&mut line)
        .ok()?;
    let mut python = line.strip_prefix("#!")?.split_whitespace();
    if python.clone().any(|word| word.ends_with("sh")) {
        return None;
    }
    let query = output(
        Command::new(python.next()?)
            .args(python)
            .args(["-c", code])
            .args(args)
            .stdin(Stdio::null()),
    );
    let out = query.ok().filter(|o| o.status.success())?;
    Some(String::from_utf8_lossy(&out.stdout).into_owned())
}

/// The version of the Python package that installed the script `bin`.
fn pip_version(bin: &Path, package: &str) -> Option<String> {
    let name = package.split(['=', '{', '[']).next()?;
    let code = "import importlib.metadata, sys; print(importlib.metadata.version(sys.argv[1]))";
    version_in(&ask_python(bin, code, &[name])?).map(str::to_owned)
}

/// The name of the Python package `package` asks for, when the text says it
/// without a condition: a requirement with a marker may be one pip leaves
/// out, and an address or a path names no package.
fn package_name(package: &str) -> Option<&str> {
    let inside = |c: char| c.is_ascii_alphanumeric() || "-_.".contains(c);
    let (name, rest) = package.split_at(package.find(|c| !inside(c)).unwrap_or(package.len()));
    let named = rest.is_empty() || rest.starts_with(['[', '<', '>', '=', '!', '~', '@', ' ']);
    (named && !rest.contains(';') && name.contains(char::is_alphanumeric)).then_some(name)
}

/// Whether cargo's arguments `args` select packages, with `-p` or
/// `--package`. Those after a `--` are another program's.
pub fn names_package(args: &[String]) -> bool {
    args.iter()
        .take_while(|a| *a != "--")
        .any(|a| a.starts_with("-p") || a == "--package" || a.starts_with("--package="))
}

/// The arguments of one invocation of `tool` over `files`: `template` with
/// its placeholders filled in, `{root}` with `root`, and the run's extra
/// arguments added, at `{args}`, else ahead of the first file list or,
/// without one, at the end.
fn expand(
    template: &[String],
    tool: &Tool,
    ctx: &Ctx,
    root: &Path,
    files: &[String],
) -> Vec<String> {
    let build = ctx
        .build_dir
        .as_deref()
        .map(|p| p.to_string_lossy())
        .unwrap_or_default();
    let mut args = Vec::with_capacity(template.len() + ctx.extra.len() + files.len());
    let mut extra = ctx.extra.as_slice();
    // cargo ignores a `-p` beside `--workspace`, so the whole workspace is
    // asked for only where no package is.
    let some = names_package(template) || names_package(extra);
    // A tool that runs elsewhere than in the root is given its config by a
    // path that leads there from anywhere.
    let config = tool.config.as_deref().map(|c| match tool.place {
        Place::Dir(_) | Place::Copy => ctx.root.join(c).to_string_lossy().into_owned(),
        Place::Root => c.to_owned(),
    });
    let config = config.unwrap_or_default();
    let placed = template.iter().any(|a| a == "{args}");
    for a in template {
        if a == "{args}" {
            args.extend_from_slice(std::mem::take(&mut extra));
        } else if a == "{packages}" {
            args.extend((!some).then(|| "--workspace".to_owned()));
        } else if a == "{files}" {
            // Options go ahead of the paths: some tools stop reading them at
            // the first path.
            if !placed {
                args.extend_from_slice(std::mem::take(&mut extra));
            }
            // A path is never read as an option: `-x` is passed as `./-x`.
            args.extend(files.iter().map(|f| {
                if f.starts_with('-') {
                    format!("./{f}")
                } else {
                    f.clone()
                }
            }));
        } else {
            args.push(
                a.replace("{build_dir}", &build)
                    .replace("{root}", &root.to_string_lossy())
                    .replace("{config}", &config),
            );
        }
    }
    args.extend_from_slice(extra);
    args
}

/// What a tool that was started came to. A built-in check exits 0 or 1; any
/// other end means it did not complete, which is an error of the run and not
/// a finding, and its last line says why. Another program's exit codes are
/// its own, and one a signal ended, as the system does to a process out of
/// memory, did not run to its end: it is unusable, whatever it had printed.
fn passed(tool: &Tool, status: ExitStatus, said: &[u8]) -> Result<Outcome, String> {
    if tool.recipe == Recipe::Builtin && !matches!(status.code(), Some(0 | 1)) {
        let said = String::from_utf8_lossy(said);
        let why = said.trim().lines().last().unwrap_or_default();
        return Err(match why.strip_prefix("toolkeeper: ").unwrap_or(why) {
            "" => "the check did not complete".to_owned(),
            why => why.to_owned(),
        });
    }
    Ok(match status.code() {
        Some(0) => Outcome::Pass,
        Some(_) => Outcome::Findings,
        None => Outcome::Unusable(format!("ended by {status}")),
    })
}

/// Whether `tool` says in `said` that it gave up on a file, which its exit
/// status does not tell.
fn unread(tool: &Tool, said: &[u8]) -> bool {
    tool.unread.as_ref().is_some_and(|mark| {
        said.split(|&byte| byte == b'\n')
            .any(|line| line.starts_with(mark.as_bytes()))
    })
}

/// Wait for `child`, handing `take` what is written into each of `pipes`, by
/// the pipe's place in the list, as it comes. The output ends where every
/// pipe does, which is as a rule when the child ends. A process the child
/// started and left holding a pipe open, a server in the background, does
/// not keep the run waiting as reading to the pipe's end would: [`GRACE`]
/// after the child is seen to have ended the rest is left unread. Until then
/// it is read, since a process that passes the tool's output on, as `tee`
/// does, may end a moment after the tool.
///
/// The wait is for the pipes, which say when there is something to read and
/// when the last process holding them has gone. Only a child that has ended
/// with its pipe still held says nothing there, so the child is asked each
/// [`PAUSE`] as well, and before the pipes are read: what it wrote is then
/// in them.
fn attend(
    child: &mut Child,
    pipes: &[BorrowedFd],
    mut take: impl FnMut(usize, &[u8]),
) -> std::io::Result<ExitStatus> {
    use rustix::event::{PollFd, PollFlags, Timespec, poll};
    let mut buffer = vec![0u8; 64 * 1024];
    let mut open: Vec<usize> = (0..pipes.len()).collect();
    let mut ended = None;
    while !open.is_empty() {
        if ended.is_none() {
            ended = child.try_wait()?.map(|status| (status, Instant::now()));
        }
        let wait = match ended.map(|(status, at)| (status, at.elapsed())) {
            Some((status, since)) if since >= GRACE => return Ok(status),
            Some((_, since)) => GRACE - since,
            None => PAUSE,
        };
        let watch = |&i: &usize| PollFd::new(&pipes[i], PollFlags::IN);
        let mut watched: Vec<PollFd> = open.iter().map(watch).collect();
        match poll(&mut watched, Timespec::try_from(wait).ok().as_ref()) {
            Ok(_) | Err(rustix::io::Errno::INTR) => {}
            Err(e) => return Err(e.into()),
        }
        for (i, pipe) in open.clone().into_iter().zip(watched) {
            // A pipe with something to say holds output or is at its end,
            // so reading it does not wait.
            if pipe.revents().is_empty() {
                continue;
            }
            match rustix::io::read(pipes[i], &mut *buffer)? {
                0 => open.retain(|&other| other != i),
                n => take(i, &buffer[..n]),
            }
        }
    }
    match ended {
        Some((status, _)) => Ok(status),
        None => child.wait(),
    }
}

/// Run `command` to its end with both its streams kept, as its own `output`
/// does, read as [`attend`] reads them.
fn output(command: &mut Command) -> std::io::Result<Output> {
    let mut child = command
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let out = child.stdout.take().expect("it was piped");
    let err = child.stderr.take().expect("it was piped");
    let mut said = [Vec::new(), Vec::new()];
    let take = |i: usize, bytes: &[u8]| said[i].extend_from_slice(bytes);
    let status = attend(&mut child, &[out.as_fd(), err.as_fd()], take)?;
    let [stdout, stderr] = said;
    Ok(Output {
        status,
        stdout,
        stderr,
    })
}

/// Run `bin` over `files` in parallel batches, each process holding a slot.
/// Returns the worst of the batches' outcomes, and the failing batches'
/// output in file order; an error when a batch could not be started or a
/// built-in check did not complete. A serial tool is given every file in one
/// invocation, and when they do not fit one command line the error is the
/// system's.
fn run_batches(
    bin: &Path,
    template: &[String],
    tool: &Tool,
    ctx: &Ctx,
    slots: &Slots,
    files: &[String],
) -> Result<(Outcome, Vec<u8>), String> {
    let batches: Vec<&[String]> = if tool.serial {
        vec![files]
    } else {
        // One batch per job: a tool's start-up, an interpreter's above all,
        // costs more than an uneven share of the files does.
        let size = files.len().div_ceil(ctx.jobs).clamp(4, 1000);
        // A batch also ends before the path that would take it past what
        // one command line is sure to hold.
        let (mut count, mut bytes) = (0, 0);
        let fits = |path: &String, next: &String| {
            (count, bytes) = (count + 1, bytes + path.len() + 1);
            let fits = count < size && bytes + next.len() < BATCH_BYTES;
            if !fits {
                (count, bytes) = (0, 0);
            }
            fits
        };
        files.chunk_by(fits).collect()
    };
    let next = AtomicUsize::new(0);
    let results = Mutex::new(vec![None; batches.len()]);
    let work = || {
        loop {
            let i = next.fetch_add(1, Ordering::Relaxed);
            let Some(batch) = batches.get(i) else { break };
            let out = slots.hold(|| {
                output(
                    Command::new(bin)
                        .args(expand(template, tool, ctx, &ctx.root, batch))
                        .envs(tool.environment())
                        .current_dir(&ctx.root)
                        .stdin(Stdio::null()),
                )
            });
            // A passing batch's output is dropped here unless the run
            // asked for it: only a failing one is shown.
            let cell = out
                .map_err(|e| format!("{}: {e}", bin.display()))
                .and_then(|o| {
                    let unread = unread(tool, &o.stdout) || unread(tool, &o.stderr);
                    if o.status.success() && !unread && !ctx.verbose {
                        return Ok((Outcome::Pass, Vec::new()));
                    }
                    let mut said = o.stdout;
                    said.extend_from_slice(&o.stderr);
                    Ok(match passed(tool, o.status, &said)? {
                        Outcome::Pass if unread => (Outcome::Findings, said),
                        outcome => (outcome, said),
                    })
                });
            results.lock().expect("no thread panics holding it")[i] = Some(cell);
        }
    };
    // This thread takes batches beside the ones it starts, so every batch
    // is run when the system grants fewer threads than asked, or none.
    std::thread::scope(|s| {
        for _ in 1..ctx.jobs.min(batches.len()) {
            if start_thread(s, work).is_err() {
                break;
            }
        }
        work();
    });

    let (mut worst, mut shown) = (Outcome::Pass, Vec::new());
    for cell in results
        .into_inner()
        .expect("threads have joined")
        .into_iter()
        .flatten()
    {
        let (outcome, mut text) = cell?;
        worst = worst.and(outcome);
        // The first output is taken as it is and not copied.
        if shown.is_empty() {
            shown = text;
        } else {
            shown.append(&mut text);
        }
    }
    Ok((worst, shown))
}

/// Run `bin` over `files` as [`run_batches`] does, with the functions of the
/// CMake module declared to it in a configuration file of their own.
///
/// A tool given a configuration file looks for no other, so the one it would
/// have found for a file, the nearest at or above the file's directory, is
/// named after it: what both say is then the project's. Files with different
/// ones are different calls. A command that names a file already is given
/// the declarations and that one.
///
/// The declarations are in memory, under a name that only this process and
/// those it starts can open, so a run leaves no file behind.
fn run_declared(
    bin: &Path,
    (declares, template): (&str, &[String]),
    tool: &Tool,
    ctx: &Ctx,
    slots: &Slots,
    files: &[String],
) -> Result<(Outcome, Vec<u8>), String> {
    use rustix::fs::{MemfdFlags, memfd_create};
    use std::io::Write as _;
    let failed = |e: std::io::Error| format!("the declarations for cmake-format: {e}");
    let memory = memfd_create("toolkeeper", MemfdFlags::empty()).map_err(|e| failed(e.into()))?;
    let mut memory = std::fs::File::from(memory);
    memory
        .write_all(crate::emit::declarations().as_bytes())
        .map_err(failed)?;
    let option = |path: &str| format!("{declares}{path}");
    let module = option(&format!("/proc/self/fd/{}", memory.as_raw_fd()));

    let chosen = |arg: &String| arg.starts_with("-c") || arg.starts_with("--config");
    let chosen = template.iter().chain(&ctx.extra).any(chosen);
    let nearest = |file: &String| {
        let path = ctx.root.join(file);
        let mut dirs = path.ancestors().skip(1).filter(|_| !chosen);
        dirs.find_map(|dir| {
            let mut paths = CMAKE_FORMAT.iter().map(|name| dir.join(name));
            paths.find(|path| path.exists())
        })
    };
    let mut groups: BTreeMap<Option<PathBuf>, Vec<String>> = BTreeMap::new();
    for file in files {
        groups.entry(nearest(file)).or_default().push(file.clone());
    }
    let (mut worst, mut shown) = (Outcome::Pass, Vec::new());
    for (config, files) in groups {
        let mut command = vec![module.clone()];
        command.extend(config.map(|path| option(&path.to_string_lossy())));
        command.extend_from_slice(template);
        let (outcome, mut said) = run_batches(bin, &command, tool, ctx, slots, &files)?;
        worst = worst.and(outcome);
        shown.append(&mut said);
    }
    Ok((worst, shown))
}

/// A temporary directory that holds a copy of some of the project's files,
/// removed when it goes out of scope.
struct Copied(PathBuf);

impl Copied {
    fn new(root: &Path, files: &[String]) -> Result<Self, String> {
        use crate::build::{at, scratch};
        let copied = Self(scratch()?);
        for file in files {
            let to = copied.0.join(file);
            let dir = to.parent().unwrap_or(&copied.0);
            std::fs::create_dir_all(dir).map_err(at(dir))?;
            std::fs::copy(root.join(file), &to).map_err(at(Path::new(file)))?;
        }
        Ok(copied)
    }
}

impl Drop for Copied {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Run a tool that takes no file list, once, in `dir`. Its output
/// goes to the terminal as it is produced. With `ctx.capture` it is also
/// kept: both streams go into one pipe, so their order is the tool's.
/// Returns an error when the tool could not be started, or is a built-in
/// check that did not complete.
fn run_whole(
    bin: &Path,
    tool: &Tool,
    args: &[String],
    dir: &Path,
    ctx: &Ctx,
) -> Result<(Outcome, Vec<u8>), String> {
    let failed = |e: std::io::Error| format!("{}: {e}", bin.display());
    if !ctx.capture {
        let status = Command::new(bin)
            .args(args)
            .envs(tool.environment())
            .current_dir(dir)
            .stdin(Stdio::null())
            .status()
            .map_err(failed)?;
        return Ok((passed(tool, status, &[])?, Vec::new()));
    }
    let (pipe, writer) = std::io::pipe().map_err(failed)?;
    // The command holds copies of the pipe's writing end; it goes out of
    // scope once the child is started, so the pipe ends when the child does.
    let mut child = Command::new(bin)
        .args(args)
        .envs(tool.environment())
        .current_dir(dir)
        .stdin(Stdio::null())
        .stdout(writer.try_clone().map_err(failed)?)
        .stderr(writer)
        .spawn()
        .map_err(failed)?;
    let (mut kept, mut last) = (Vec::new(), b'\n');
    let mut terminal = std::io::stdout();
    let read = attend(&mut child, &[pipe.as_fd()], |_, said| {
        deliver("standard output", &mut terminal, said);
        let room = KEPT_BYTES.saturating_sub(kept.len());
        let (whole, ends) = said.split_at(said.len().min(room));
        kept.extend_from_slice(whole);
        kept.extend(ends.iter().filter(|&&byte| byte == b'\n'));
        last = *said.last().unwrap_or(&last);
    });
    // A last line without its end, past what is kept, is a line too.
    if kept.len() >= KEPT_BYTES && last != b'\n' {
        kept.push(b'\n');
    }
    // The child is waited for even when reading failed, with the pipe closed
    // so a child still writing ends: none outlives its check.
    drop(pipe);
    let status = child.wait().map_err(failed)?;
    read.map_err(failed)?;
    Ok((passed(tool, status, &kept)?, kept))
}

/// Run one tool, or say why it was not run.
fn run_tool(tool: &Tool, ctx: &Ctx, scope: &Scope, slots: &Slots) -> Done {
    let start = Instant::now();
    let done = |outcome, files, output| Done {
        outcome,
        files,
        secs: start.elapsed().as_secs_f64(),
        output,
    };
    let Some(template) = tool.command(ctx.fix) else {
        return done(Outcome::Skipped(PROVIDED), 0, Vec::new());
    };
    if !ctx.extra.is_empty() && tool.recipe == Recipe::Builtin {
        let why = "a built-in check takes no extra arguments".to_owned();
        return done(Outcome::Unusable(why), 0, Vec::new());
    }
    // A tool with nothing to read is skipped before it is looked for: a
    // commit that touches none of its files does not pay for its start-up,
    // and does not need it installed.
    let matched = files_for(scope, tool);
    if !tool.files.is_empty() && matched.is_empty() {
        return done(Outcome::Skipped("no matching files"), 0, Vec::new());
    }
    if tool.absent == Absent::Skipped && tool.locate(&ctx.root).is_none() {
        return done(Outcome::Skipped("not installed"), 0, Vec::new());
    }
    // Asking a tool its version starts a process too, so it takes a slot.
    let bin = match slots.hold(|| usable(tool, &ctx.root, ctx.build_dir.as_deref())) {
        Ok(bin) => bin,
        Err(why) => return done(Outcome::Unusable(why), 0, Vec::new()),
    };
    // A tool that reads the compile database is given the files it holds.
    let matched = match ctx.build_dir.as_deref() {
        Some(dir) if tool.needs_compile_db && tool.batched(ctx.fix) => {
            match compiled(&ctx.root, dir, matched) {
                Ok(held) if held.is_empty() => {
                    let why = "the compile database holds none of its files";
                    return done(Outcome::Skipped(why), 0, Vec::new());
                }
                Ok(held) => held,
                Err(why) => return done(Outcome::Unusable(why), 0, Vec::new()),
            }
        }
        _ => matched,
    };
    // With no build directory `{build_dir}` would expand to nothing, and
    // `{build_dir}/x` to `/x`.
    if ctx.build_dir.is_none() && template.iter().any(|a| a.contains("{build_dir}")) {
        let why = "its command names {build_dir}: pass --build-dir".to_owned();
        return done(Outcome::Unusable(why), 0, Vec::new());
    }
    // A tool that takes no file list runs once with the terminal attached, so
    // a long project command shows its progress as it goes. Only a tool that
    // ran to its end can have findings: one that could not be started, one a
    // signal ended, or a built-in check that did not complete, is unusable.
    let ran = if tool.batched(ctx.fix) {
        match &tool.declares {
            Some(option) => run_declared(&bin, (option, template), tool, ctx, slots, &matched),
            None => run_batches(&bin, template, tool, ctx, slots, &matched),
        }
    } else {
        let copied = (tool.place == Place::Copy).then(|| Copied::new(&ctx.root, &matched));
        match copied.transpose() {
            Ok(copied) => {
                let root = copied.as_ref().map_or(&*ctx.root, |copied| &copied.0);
                let args = expand(template, tool, ctx, root, &[]);
                run_whole(&bin, tool, &args, &tool.workdir(root), ctx)
            }
            Err(why) => Err(why),
        }
    };
    match ran {
        Ok((outcome, output)) => done(outcome, matched.len(), output),
        Err(why) => done(Outcome::Unusable(why), 0, Vec::new()),
    }
}

/// Starts `work` on a thread of its own within `s`, or gives the system's
/// reason for granting none. Each caller then does the work itself.
fn start_thread<'scope, T: Send + 'scope>(
    s: &'scope std::thread::Scope<'scope, '_>,
    work: impl FnOnce() -> T + Send + 'scope,
) -> std::io::Result<std::thread::ScopedJoinHandle<'scope, T>> {
    #[cfg(test)]
    if tests::refuses_a_thread() {
        return Err(std::io::ErrorKind::WouldBlock.into());
    }
    std::thread::Builder::new().spawn_scoped(s, work)
}

/// The project's files that `tools` may be given: those under `root`, or only
/// the `staged` ones, under one of `paths` when there are any, inside the
/// manifest's `include` when it has one, outside its `exclude`. Paths are
/// relative to `root`, so a manifest below the repository's top works.
fn scope(
    project: &Project,
    tools: &[&Tool],
    root: &Path,
    staged: Option<Vec<String>>,
    paths: &[String],
) -> Result<Scope, String> {
    // A tool without `files` is given none, and a run of such tools alone
    // asks git nothing.
    if tools.iter().all(|t| t.files.is_empty()) {
        return Ok(Scope::default());
    }
    let under = |f: &str, dir: &String| {
        let rest = f.strip_prefix(dir.as_str());
        dir.is_empty() || rest.is_some_and(|rest| rest.is_empty() || rest.starts_with('/'))
    };
    // A symlink, or a file below one, is not given to a tool: a fixer
    // would write through it, possibly outside the project.
    // `check-symlinks` reads them from the index.
    let (mut files, mut real) = (Vec::new(), HashSet::new());
    let listed = match staged {
        Some(staged) => staged,
        None => git::paths(root, ALL)?,
    };
    for f in listed {
        if (paths.is_empty() || paths.iter().any(|dir| under(&f, dir)))
            && (project.include.is_empty() || project.include.is_match(&f))
            && !project.exclude.is_match(&f)
            && regular(root, &f, &mut real)?
        {
            files.push(f);
        }
    }
    // A script is known by its first line, which is read of the files that
    // may be run, and only for a tool that takes scripts.
    let mut scripts = HashMap::new();
    if tools.iter().any(|t| !t.shebang.is_empty()) {
        for f in &files {
            let path = root.join(f);
            if let Some(program) = Some(&path)
                .filter(|p| executable(p))
                .and_then(|p| interpreter(p))
            {
                scripts.insert(f.clone(), program);
            }
        }
    }
    Ok(Scope { files, scripts })
}

/// The files of `scope` that `tool` is given, in path order.
fn files_for(scope: &Scope, tool: &Tool) -> Vec<String> {
    let script = |f: &String| {
        scope
            .scripts
            .get(f)
            .is_some_and(|s| tool.shebang.contains(s))
    };
    let given = |f: &&String| (tool.files.is_match(f) || script(f)) && !tool.exclude.is_match(f);
    scope.files.iter().filter(given).cloned().collect()
}

/// Of `files`, those the compile database in `build_dir` holds. For any
/// other a tool that reads the database makes up a command from a
/// neighbour's, and reports on a compile the build does not make. An entry
/// is taken as the system resolves it, since a build may have been
/// configured through a link; `root` and the files under it already are.
/// An error when the database cannot be read, or holds no file of this
/// project: it is then another tree's, and leaving every file out would
/// read as a pass.
fn compiled(root: &Path, build_dir: &Path, files: Vec<String>) -> Result<Vec<String>, String> {
    let db = build_dir.join("compile_commands.json");
    let failed = |e: &dyn std::fmt::Display| format!("{}: {e}", db.display());
    let text = std::fs::read(&db).map_err(|e| failed(&e))?;
    let entries: Vec<Compiled> = serde_json::from_slice(&text).map_err(|e| failed(&e))?;
    let held: HashSet<PathBuf> = entries
        .iter()
        .filter_map(|e| e.directory.join(&e.file).canonicalize().ok())
        .filter(|path| path.starts_with(root))
        .collect();
    if held.is_empty() {
        return Err(format!("{} holds no file of this project", db.display()));
    }
    let given = |f: &String| held.contains(&root.join(f));
    Ok(files.into_iter().filter(given).collect())
}

/* ----------------------------- API ----------------------------- */

/// What `work` gives for each of `items`, in their order, every one on a
/// thread of its own. An item the system grants no thread is worked on here.
pub fn at_once<T: Sync, R: Send>(items: &[T], work: impl Fn(&T) -> R + Sync) -> Vec<R> {
    std::thread::scope(|s| {
        let work = &work;
        let started: Vec<_> = items
            .iter()
            .map(|item| start_thread(s, move || work(item)))
            .collect();
        let ended = items
            .iter()
            .zip(started)
            .map(|(item, thread)| match thread {
                Ok(thread) => thread.join().expect("no item's thread panics"),
                Err(_) => work(item),
            });
        ended.collect()
    })
}

/// Write `bytes` to `stream`, which a failure's message calls `name`. A
/// reader that has gone, such as `head`, is no failure. Any other is, and
/// the first is remembered while the work goes on: the command finishes,
/// writes the report it was asked for, and then fails, see [`lost`].
pub fn deliver(name: &str, mut stream: impl std::io::Write, bytes: &[u8]) {
    if let Err(e) = stream.write_all(bytes).and_then(|()| stream.flush())
        && e.kind() != std::io::ErrorKind::BrokenPipe
    {
        let _ = LOST.set(format!("could not write to {name}: {e}"));
    }
}

/// Why output could not be delivered, when any could not.
pub fn lost() -> Option<&'static str> {
    LOST.get().map(String::as_str)
}

/// Locate the executable `name`, as an absolute path: on `PATH`, or when it
/// holds a `/`, at that path taken from `root`, so a project command such as
/// `./check.sh` is the same file wherever toolkeeper is started. A `PATH`
/// entry that is relative or empty is taken from the directory toolkeeper
/// was started in, here, once: the file whose version is asked is then the
/// file that is run, though a tool runs in the project root.
pub fn which(name: &str, root: &Path) -> Option<PathBuf> {
    if name.contains('/') {
        return Some(root.join(name)).filter(|p| executable(p));
    }
    std::env::split_paths(&std::env::var_os("PATH")?)
        .filter_map(|dir| std::path::absolute(dir.join(name)).ok())
        .find(|p| executable(p))
}

/// The first part of `path`, taken from `root`, that is a symlink.
pub fn symlink_in(root: &Path, path: &Path) -> Option<PathBuf> {
    let mut at = root.to_path_buf();
    path.components().find_map(|part| {
        at.push(part);
        at.symlink_metadata()
            .is_ok_and(|m| m.is_symlink())
            .then(|| at.clone())
    })
}

/// What is at `path`, following a final symlink when `follow`: `None` when
/// nothing is there, and an error when it cannot be examined. The two are
/// kept apart because a check may pass over what is absent, and may not
/// pass over what it could not look at.
pub fn examine(path: &Path, follow: bool) -> std::io::Result<Option<std::fs::Metadata>> {
    use std::io::ErrorKind::{NotADirectory, NotFound};
    let found = if follow {
        path.metadata()
    } else {
        path.symlink_metadata()
    };
    match found {
        Ok(meta) => Ok(Some(meta)),
        Err(e) if matches!(e.kind(), NotFound | NotADirectory) => Ok(None),
        Err(e) => Err(e),
    }
}

/// Whether `file`, taken from `root`, is a regular file reached through no
/// symlink: a tool given it reads and writes inside the project. A file the
/// working tree does not hold is not one; a file that cannot be examined is
/// an error, since leaving it out would pass a check that never read it.
/// `real` holds the directories already seen to be no symlink, so each is
/// looked at once however many files it holds.
pub fn regular(root: &Path, file: &str, real: &mut HashSet<String>) -> Result<bool, String> {
    for (end, _) in file.match_indices('/') {
        let dir = &file[..end];
        if real.contains(dir) {
            continue;
        }
        match root.join(dir).symlink_metadata() {
            Ok(meta) if meta.is_symlink() => return Ok(false),
            Ok(_) => _ = real.insert(dir.to_owned()),
            Err(_) => {}
        }
    }
    examine(&root.join(file), false)
        .map(|found| found.is_some_and(|meta| meta.is_file()))
        .map_err(|e| format!("{file}: {e}"))
}

/// The first dotted number in `text`: `21.1.8` from a version banner. A
/// leading `v` and a suffix such as `-rc1` are not part of it.
pub fn version_in(text: &str) -> Option<&str> {
    text.split(|c: char| c.is_whitespace() || "(),;".contains(c))
        .find_map(|token| {
            let token = token.strip_prefix('v').unwrap_or(token);
            let end = token
                .find(|c: char| !(c.is_ascii_digit() || c == '.'))
                .unwrap_or(token.len());
            let found = token[..end].trim_end_matches('.');
            (found.starts_with(|c: char| c.is_ascii_digit()) && found.contains('.'))
                .then_some(found)
        })
}

/// Whether an installed version satisfies a wanted one: equal, or the wanted
/// one is a prefix on a component boundary (`21` accepts `21.1.8`).
pub fn version_ok(wanted: &str, found: &str) -> bool {
    found == wanted
        || found
            .strip_prefix(wanted)
            .is_some_and(|rest| rest.starts_with('.'))
}

/// Why the program `bin` cannot be started.
fn missing(bin: &str) -> String {
    format!("`{bin}` is not installed, or not executable")
}

/// The executable of `tool` itself, at the wanted version when one is
/// wanted, or why there is none here. It is what a build calls.
pub fn installed(tool: &Tool, root: &Path) -> Result<PathBuf, String> {
    let bin = tool.locate(root).ok_or_else(|| missing(&tool.bin))?;
    if let Place::Dir(dir) = &tool.place
        && !root.join(dir).is_dir()
    {
        return Err(format!("its `dir` {dir} is not a directory here"));
    }
    if let Some(wanted) = tool.version.as_deref() {
        match tool.installed_version(&bin, root) {
            Some(found) if version_ok(wanted, &found) => {}
            Some(found) => return Err(format!("installed {found}, wanted {wanted}")),
            None => return Err("version unknown".to_owned()),
        }
    }
    match tool.lacks(&bin) {
        Some(package) => Err(format!("`{package}` is not installed beside it")),
        None => Ok(bin),
    }
}

/// The usable binary for `tool`, or why it cannot be run here.
pub fn usable(tool: &Tool, root: &Path, build_dir: Option<&Path>) -> Result<PathBuf, String> {
    let bin = installed(tool, root)?;
    let db = build_dir.map(|d| d.join("compile_commands.json"));
    if tool.needs_compile_db && !db.is_some_and(|p| p.is_file()) {
        return Err("needs compile_commands.json: pass --build-dir".to_owned());
    }
    // The tool was asked its version; what its own command begins with runs.
    match &tool.wrapper {
        Some(first) => which(first, root).ok_or_else(|| missing(first)),
        None => Ok(bin),
    }
}

impl Tool {
    /// The installed binary: `<bin>-<major>` when a version is wanted and such
    /// a binary exists, as distributions name side-by-side installs, else
    /// `<bin>`. A tool of the Rust toolchain is `<bin>` alone: a toolchain is
    /// one directory, and the first on the path is the one meant. A built-in
    /// check is this executable.
    pub fn locate(&self, root: &Path) -> Option<PathBuf> {
        if self.recipe == Recipe::Builtin {
            return std::env::current_exe().ok();
        }
        let major = match self.recipe {
            Recipe::Rustup(_) => None,
            _ => self.version.as_deref().and_then(|v| v.split('.').next()),
        };
        major
            .and_then(|m| which(&format!("{}-{m}", self.bin), root))
            .or_else(|| which(&self.bin, root))
    }

    /// The first `with` package the Python environment of the installed
    /// binary says it does not hold. A linter runs without its plugin and
    /// passes what the plugin would have found. An executable that is no
    /// Python script has no environment to ask, and then none is missing.
    pub fn lacks(&self, bin: &Path) -> Option<String> {
        let names: Vec<&str> = match self.recipe {
            Recipe::Pip(_) => self.with.iter().filter_map(|p| package_name(p)).collect(),
            _ => Vec::new(),
        };
        if names.is_empty() {
            return None;
        }
        let code = "import importlib.metadata as m, sys\n\
                    have = {d.metadata['Name'].lower().replace('_', '-').replace('.', '-') \
                    for d in m.distributions() if d.metadata['Name']}\n\
                    print(*(n for n in sys.argv[1:] \
                    if n.lower().replace('_', '-').replace('.', '-') not in have))";
        let said = ask_python(bin, code, &names)?;
        said.split_whitespace().next().map(str::to_owned)
    }

    /// The version the installed binary reports, when it reports one. A
    /// query that fails says nothing about the version, whatever it prints.
    pub fn installed_version(&self, bin: &Path, root: &Path) -> Option<String> {
        if let (true, Recipe::Pip(package)) = (self.version_args.is_empty(), &self.recipe) {
            return pip_version(bin, package);
        }
        let reporter = match &self.version_bin {
            Some(name) => bin.with_file_name(name),
            None => bin.to_path_buf(),
        };
        let query = output(
            Command::new(reporter)
                .args(&self.version_args)
                .current_dir(self.workdir(root))
                .stdin(Stdio::null()),
        );
        let out = query.ok().filter(|o| o.status.success())?;
        let text = [out.stdout, out.stderr].concat();
        version_in(&String::from_utf8_lossy(&text)).map(str::to_owned)
    }
}

/// The files staged for commit, in path order.
pub fn staged(root: &Path) -> Result<Vec<String>, String> {
    git::paths(root, STAGED)
}

/// The files of `staged` whose working copy differs from what is staged.
///
/// The tools read the working copy, so for these files a check would judge
/// content the commit does not record.
pub fn partly_staged(root: &Path, staged: &[String]) -> Result<Vec<String>, String> {
    // Given a few names, git looks at those working copies alone and not
    // at every file of the project. Given many it is the slower way, each
    // index entry being compared with each name, so none is given then.
    let named: Vec<String> = match staged.len() {
        0..=NAMED_FILES => staged.iter().map(|f| format!(":(literal){f}")).collect(),
        _ => Vec::new(),
    };
    let mut diff = vec!["diff", "--name-only", "--relative", "-z", "--"];
    diff.extend(named.iter().map(String::as_str));
    let unstaged = git::paths(root, &diff)?;
    let both = staged.iter().filter(|f| unstaged.binary_search(f).is_ok());
    Ok(both.cloned().collect())
}

/// Run `tools` and print a summary. The report's code is the process exit
/// code: 0 clean, 1 a failing tool had findings, 2 a tool could not be run
/// or output could not be delivered.
///
/// The tools that read files run at the same time, sharing `ctx.jobs`
/// processes, and their output is shown in the order of their names. The
/// tools without a file list then run one at a time with the terminal
/// attached. A run that fixes starts with the tools that have a fix mode,
/// one at a time, since two may write the same file; the others then check
/// what those left.
pub fn run(project: &Project, tools: &[&Tool], ctx: &Ctx) -> Result<Report, String> {
    let start = Instant::now();
    let scope = scope(project, tools, &ctx.root, ctx.staged.clone(), &ctx.paths)?;
    let slots = Slots::new(ctx.jobs);

    let mut done: Vec<Option<Done>> = tools.iter().map(|_| None).collect();
    let (fixing, checking): (Vec<usize>, Vec<usize>) =
        (0..tools.len()).partition(|&i| ctx.fix && tools[i].fix.is_some());
    for (group, at_once) in [(fixing, 1), (checking, usize::MAX)] {
        let (reading, whole): (Vec<usize>, Vec<usize>) =
            group.into_iter().partition(|&i| tools[i].batched(ctx.fix));
        std::thread::scope(|s| {
            let (scope, slots) = (&scope, &slots);
            // Waiting for the tools in their order shows their output in
            // that order.
            for group in reading.chunks(at_once) {
                let workers: Vec<_> = group
                    .iter()
                    .map(|&i| start_thread(s, move || run_tool(tools[i], ctx, scope, slots)))
                    .collect();
                for (&i, worker) in group.iter().zip(workers) {
                    // A tool the system grants no thread runs on this one.
                    let result = match worker {
                        Ok(worker) => worker.join().expect("no tool's thread panics"),
                        Err(_) => run_tool(tools[i], ctx, scope, slots),
                    };
                    deliver("standard output", std::io::stdout(), &result.output);
                    done[i] = Some(result);
                }
            }
        });
        for i in whole {
            done[i] = Some(run_tool(tools[i], ctx, &scope, &slots));
        }
    }

    let mut code = 0u8;
    let width = tools.iter().map(|t| t.name.len()).max().unwrap_or(0);
    let mut table = String::new();
    let mut entries = Vec::with_capacity(tools.len());
    for (tool, d) in tools.iter().zip(done) {
        let d = d.expect("every tool was run");
        let on_finding = ctx.on_finding.unwrap_or(tool.on_finding);
        let (result, reason, label) = match &d.outcome {
            Outcome::Pass => ("pass", None, "pass".to_owned()),
            Outcome::Findings if on_finding == OnFinding::Report => {
                ("reported", None, "findings (reported)".to_owned())
            }
            Outcome::Findings => {
                code = code.max(1);
                ("findings", None, "FINDINGS".to_owned())
            }
            Outcome::Unusable(why) => {
                code = 2;
                ("unusable", Some(why.clone()), format!("UNUSABLE: {why}"))
            }
            // A tool the build calls has no check a run could have made.
            Outcome::Skipped(why) if ctx.idle == Idle::Fails && *why != PROVIDED => {
                code = 2;
                let label = format!("SKIPPED: {why}");
                ("skipped", Some((*why).to_owned()), label)
            }
            Outcome::Skipped(why) => (
                "skipped",
                Some((*why).to_owned()),
                format!("skipped: {why}"),
            ),
        };
        let files = if d.files == 0 {
            "    - files".to_owned()
        } else {
            format!("{:>5} files", d.files)
        };
        let _ = writeln!(
            table,
            "{:<width$}  {files}  {:>7.2}s  {label}",
            tool.name, d.secs
        );
        entries.push(Entry {
            name: tool.name.clone(),
            result,
            reason,
            files: d.files,
            secs: d.secs,
            // Output that is text, as most is, is taken as it is and not
            // copied.
            output: String::from_utf8(d.output)
                .unwrap_or_else(|e| String::from_utf8_lossy(e.as_bytes()).into_owned()),
        });
    }
    let secs = start.elapsed().as_secs_f64();
    let total = format!("{:<width$}  {:>11}  {secs:>7.2}s", "total", "");
    deliver(
        "standard error",
        std::io::stderr(),
        format!("\n{table}{total}\n").as_bytes(),
    );
    // Findings nobody could be shown are not a result to pass on as 0 or 1.
    let lost = lost().map(str::to_owned);
    Ok(Report {
        code: if lost.is_some() { 2 } else { code },
        secs,
        entries,
        lost,
        stopped: None,
    })
}

/// The files each of `tools` would be given, as `tool<TAB>path` lines.
pub fn files(
    project: &Project,
    tools: &[&Tool],
    root: &Path,
    staged: bool,
    paths: &[String],
) -> Result<String, String> {
    let staged = staged.then(|| self::staged(root)).transpose()?;
    let scope = scope(project, tools, root, staged, paths)?;
    let mut out = String::new();
    for tool in tools.iter().filter(|t| !t.files.is_empty()) {
        for f in files_for(&scope, tool) {
            let _ = writeln!(out, "{}\t{f}", tool.name);
        }
    }
    Ok(out)
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use std::cell::Cell;

    use super::{Ctx, at_once, interpreter, package_name, run, version_in, version_ok};
    use crate::manifest::Project;

    thread_local! {
        /// While it holds a count, `start_thread` grants this thread no other and
        /// adds one to the count.
        static REFUSED: Cell<Option<usize>> = const { Cell::new(None) };
    }

    /// Whether a test has the calling thread refused another, counting the
    /// refusal.
    pub(super) fn refuses_a_thread() -> bool {
        REFUSED.with(|refused| {
            let count = refused.get();
            refused.set(count.map(|n| n + 1));
            count.is_some()
        })
    }

    /// Runs two file tools over twelve files with four jobs in a new
    /// directory named after `case`, each tool writing the files of every
    /// call to a log of its own: the two logs, sorted, and each tool's
    /// result with its count of files.
    fn two_tools_over_twelve_files(case: &str) -> (Vec<String>, Vec<(&'static str, usize)>) {
        let root = std::env::temp_dir().join(format!("toolkeeper-{}-{case}", std::process::id()));
        std::fs::create_dir(&root).unwrap();
        let names: Vec<String> = (1..=12).map(|i| format!("f{i:02}.txt")).collect();
        for name in &names {
            std::fs::write(root.join(name), "").unwrap();
        }
        let tool = |name: &str| {
            format!(
                "[tool.{name}]\nrun = [\"sh\", \"-c\", \"printf '%s\\\\n' \\\"$@\\\" >>{name}.log\", \
                 \"sh\", \"{{files}}\"]\nfiles = [\"*.txt\"]\n"
            )
        };
        let project = Project::parse(&(tool("one") + &tool("two"))).unwrap();
        let ctx = Ctx {
            root: root.clone(),
            build_dir: None,
            fix: false,
            staged: Some(names),
            paths: Vec::new(),
            extra: Vec::new(),
            capture: false,
            on_finding: None,
            verbose: false,
            idle: super::Idle::Skips,
            jobs: 4,
        };
        let tools: Vec<_> = project.tools.iter().collect();
        let report = run(&project, &tools, &ctx).unwrap();
        let mut logged = Vec::new();
        for log in ["one.log", "two.log"] {
            let text = std::fs::read_to_string(root.join(log)).unwrap();
            let mut lines: Vec<_> = text.lines().map(|line| format!("{log} {line}")).collect();
            lines.sort();
            logged.extend(lines);
        }
        std::fs::remove_dir_all(&root).unwrap();
        let results = report.entries.iter().map(|e| (e.result, e.files));
        (logged, results.collect())
    }

    /// @test A script's interpreter is the program its first line starts,
    /// through `env` or not, and a file without that line has none.
    #[test]
    fn a_first_line_names_the_interpreter() {
        let dir = std::env::temp_dir().join(format!("toolkeeper-shebang-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let named = |text: &str| {
            let path = dir.join("script");
            std::fs::write(&path, text).unwrap();
            interpreter(&path)
        };
        assert_eq!(named("#!/bin/sh\necho\n").as_deref(), Some("sh"));
        assert_eq!(named("#! /usr/bin/env bash\n").as_deref(), Some("bash"));
        assert_eq!(
            named("#!/usr/bin/env -S A=b python3 -u\n").as_deref(),
            Some("python3")
        );
        assert_eq!(named("#!/usr/bin/env\n"), None);
        assert_eq!(named("echo\n#!/bin/sh\n"), None);
        assert_eq!(named(""), None);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// @test Where the system grants no thread, for a tool or for a batch,
    /// each batch still runs once, on the thread that asked.
    #[test]
    fn work_no_thread_is_granted_for_runs_once_on_the_asking_thread() {
        let granted = two_tools_over_twelve_files("granted");
        REFUSED.set(Some(0));
        let refused = two_tools_over_twelve_files("refused");
        // One refusal for each tool's own thread, and one where each tool
        // asks for a second thread to share its three batches.
        assert_eq!(REFUSED.take(), Some(4));
        assert_eq!(refused, granted);
        assert_eq!(refused.1, [("pass", 12), ("pass", 12)]);
        let once =
            |log: &str| -> Vec<String> { (1..=12).map(|i| format!("{log} f{i:02}.txt")).collect() };
        assert_eq!(refused.0, [once("one.log"), once("two.log")].concat());
    }

    /// @test What is worked on at once comes back in the order asked, where
    /// the system grants threads and where it grants none.
    #[test]
    fn at_once_keeps_the_order_with_threads_and_without() {
        let double = || at_once(&[1, 2, 3], |n| n * 2);
        assert_eq!(double(), [2, 4, 6]);
        REFUSED.set(Some(0));
        assert_eq!(double(), [2, 4, 6]);
        assert_eq!(REFUSED.take(), Some(3));
    }

    /// @test A tool is given its files only where it has some and the
    /// command asks for them; its check and its fix are each read alone.
    #[test]
    fn a_command_takes_files_only_with_globs_and_the_placeholder() {
        let project = Project::parse(
            "[tool.each]\nrun = [\"t\", \"{files}\"]\nfix = [\"-w\"]\nfiles = [\"*.txt\"]\n\
             [tool.whole]\nrun = [\"t\"]\nfiles = [\"*.txt\"]\n",
        )
        .unwrap();
        let tool = |name: &str| project.tools.iter().find(|t| t.name == name).unwrap();
        assert!(tool("each").batched(false));
        assert!(!tool("each").batched(true));
        assert!(!tool("whole").batched(false));
    }

    /// @test The first dotted number of a version banner is the version.
    #[test]
    fn finds_the_version_in_a_banner() {
        assert_eq!(
            version_in("Ubuntu clang-format version 21.1.8 (++2025)"),
            Some("21.1.8")
        );
        assert_eq!(version_in("Cppcheck 2.13.0"), Some("2.13.0"));
        assert_eq!(version_in("v3.12.0"), Some("3.12.0"));
        assert_eq!(version_in("black, 24.8.0 (compiled: yes)"), Some("24.8.0"));
        assert_eq!(version_in("hadolint 2.14.0-no-git"), Some("2.14.0"));
        assert_eq!(version_in("x86_64 build 7"), None);
    }

    /// @test A wanted version accepts itself and longer versions below it.
    #[test]
    fn a_wanted_version_matches_on_component_boundaries() {
        assert!(version_ok("21", "21.1.8"));
        assert!(version_ok("21.1.8", "21.1.8"));
        assert!(!version_ok("2", "21.1.8"));
        assert!(!version_ok("21.2", "21.1.8"));
    }

    /// @test The name is what a requirement begins with. One with a marker,
    /// an address and a path are not asked after.
    #[test]
    fn a_requirement_names_its_package() {
        for (package, name) in [
            ("flake8-bugbear", Some("flake8-bugbear")),
            ("flake8_bugbear==24.12.12", Some("flake8_bugbear")),
            ("black[d]", Some("black")),
            ("setuptools<81", Some("setuptools")),
            ("plugin @ https://example.org/p.whl", Some("plugin")),
            ("tomli; python_version < '3.11'", None),
            ("git+https://example.org/p", None),
            ("./plugin", None),
        ] {
            assert_eq!(package_name(package), name, "{package}");
        }
    }
}
