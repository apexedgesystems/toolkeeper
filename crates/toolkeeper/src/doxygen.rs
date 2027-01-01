//! Documentation with the manifest's Doxygen: one set of pages over the
//! inputs, or one for each library beneath them, which link into each other
//! and have an index page over them. A set is generated again when something
//! it is made from has changed, and the warnings of every set are counted,
//! those of a set that is up to date as well.

use std::fmt::Write as _;
use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Mutex, PoisonError};

use crate::build::{absolute, at, tool};
use crate::manifest::Project;

/* ----------------------------- Types ----------------------------- */

/// What the command line asks of Doxygen.
pub struct Ask<'a> {
    /// The files and directories documented; none leaves the Doxyfile's.
    pub inputs: &'a [PathBuf],
    /// A directory under the inputs that holds an entry of one of these
    /// names is a set of its own; with none the inputs are one set.
    pub per: &'a [String],
    /// The directory written into.
    pub output: &'a Path,
    /// Settings in Doxygen's own syntax, each `KEY=value` or `KEY+=value`.
    pub settings: &'a [String],
    /// Fail when Doxygen warned.
    pub strict: bool,
    /// Doxygen processes at once.
    pub jobs: usize,
}

/// One set of pages.
struct Set {
    /// The directory it documents, from the project root; also where its
    /// pages are under the output. Empty for the one set of a plain call.
    name: PathBuf,
    /// The files and directories it reads.
    inputs: Vec<PathBuf>,
    /// Directories beneath those that are sets themselves.
    inner: Vec<PathBuf>,
}

/// A call of Doxygen, without what differs from one set to the next.
struct Call<'a> {
    bin: PathBuf,
    args: Vec<String>,
    root: &'a Path,
    /// The project's Doxyfile, as the line that includes it, and its text.
    include: String,
    doxyfile: String,
    /// The command line's settings, as lines.
    settings: String,
    /// Files whose change concerns every set: Doxygen itself, the Doxyfile
    /// and the files it and the settings name.
    shared: Vec<PathBuf>,
}

/* ----------------------------- Constants ----------------------------- */

/// The tag file of a set, and what of it the others link into the set by.
const TAGS: &str = "doxygen.tag";
const LINKS: &str = "doxygen.links";

/// What begins each thing a tag file holds.
const COMPOUND: &str = "  <compound kind=\"";

/// What a set's first pass leaves out: it writes the tag file alone, and
/// cannot resolve a link into a set that has none yet.
const TAGS_ONLY: &str = "GENERATE_HTML = NO\nGENERATE_LATEX = NO\nGENERATE_XML = NO\n\
    GENERATE_RTF = NO\nGENERATE_MAN = NO\nGENERATE_DOCBOOK = NO\nHAVE_DOT = NO\n\
    WARNINGS = NO\nWARN_AS_ERROR = NO\n";

/* ----------------------------- Helpers ----------------------------- */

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

/// The configuration line that gives `key` the `paths`.
fn listed(key: &str, paths: &[PathBuf]) -> Result<String, String> {
    let paths: Result<Vec<_>, _> = paths.iter().map(|p| quoted(p)).collect();
    Ok(format!("{key} {}\n", paths?.join(" ")))
}

/// The command line's `settings` as configuration lines.
fn setting_lines(settings: &[String]) -> Result<String, String> {
    let mut text = String::new();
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
    Ok(text)
}

/// The value the configuration text last gives `key`, without its quotes.
fn value_of<'a>(text: &'a str, key: &str) -> Option<&'a str> {
    let mut values = text.lines().filter_map(|line| {
        let value = line.trim_start().strip_prefix(key)?.trim_start();
        Some(value.strip_prefix('=')?.trim().trim_matches('"'))
    });
    values.next_back().filter(|v| !v.is_empty())
}

impl<'a> Call<'a> {
    /// A call of the manifest's Doxygen with the command line's `settings`.
    fn new(project: &Project, root: &'a Path, settings: &[String]) -> Result<Self, String> {
        let (tool, bin) = tool(project, "doxygen", root)?;
        let settings = setting_lines(settings)?;
        let mut shared = vec![bin.clone()];
        let (mut include, mut doxyfile) = (String::new(), String::new());
        if let Some(config) = &tool.config {
            let config = root.join(config);
            if !config.is_file() {
                return Err(format!("{}: not a file", config.display()));
            }
            include = listed("@INCLUDE =", std::slice::from_ref(&config))?;
            let text = std::fs::read(&config).map_err(at(&config))?;
            doxyfile = String::from_utf8_lossy(&text).into_owned();
            shared.push(config);
        }
        let parts = |c: char| c.is_whitespace() || c == '"' || c == '=';
        let named = doxyfile.split(parts).chain(settings.split(parts));
        let named = named.filter(|w| !w.is_empty()).map(|w| root.join(w));
        shared.extend(named.filter(|p| p.is_file()));
        shared.sort_unstable();
        shared.dedup();
        // Of a build's words for the tool the first names the Doxyfile,
        // which the configuration written here includes instead.
        let mut args = tool.build_args(root);
        args.drain(..usize::from(tool.config.is_some()));
        Ok(Call {
            bin,
            args,
            root,
            include,
            doxyfile,
            settings,
            shared,
        })
    }
}

/// Call `see` with every file and directory under `dir`, in order, through
/// no symlink, into no hidden directory and into none of `skip`.
fn walk(dir: &Path, skip: &[PathBuf], see: &mut impl FnMut(&Path, bool)) -> Result<(), String> {
    let mut paths = Vec::new();
    for entry in std::fs::read_dir(dir).map_err(at(dir))? {
        paths.push(entry.map_err(at(dir))?.path());
    }
    paths.sort_unstable();
    for path in paths {
        let is_dir = path.symlink_metadata().map_err(at(&path))?.is_dir();
        see(&path, is_dir);
        let hidden = path
            .file_name()
            .is_some_and(|n| n.to_string_lossy().starts_with('.'));
        if is_dir && !hidden && !skip.contains(&path) {
            walk(&path, skip, see)?;
        }
    }
    Ok(())
}

/// The sets of a call with `per`: each directory at or under an input that
/// holds an entry of one of those names. What lies in a set nested in
/// another belongs to the nested one alone.
fn sets(ask: &Ask, root: &Path, output: &Path) -> Result<Vec<Set>, String> {
    let mut dirs = Vec::new();
    for input in ask.inputs {
        let input = input.canonicalize().map_err(at(input))?;
        if !input.is_dir() || !input.starts_with(root) {
            return Err(format!(
                "--input {}: with --per an input is a directory of the project",
                input.display()
            ));
        }
        // The pages would be among what the next run reads.
        if output.starts_with(&input) {
            return Err(format!(
                "--output {} is inside --input {}",
                output.display(),
                input.display()
            ));
        }
        walk(&input, &[], &mut |path, _| {
            let name = path.file_name().unwrap_or_default();
            if ask.per.iter().any(|p| name == p.as_str()) {
                dirs.extend(path.parent().map(Path::to_path_buf));
            }
        })?;
    }
    dirs.sort_unstable();
    dirs.dedup();
    if dirs.is_empty() {
        return Err(format!(
            "no directory under the inputs holds {}",
            ask.per.join(" or ")
        ));
    }
    let set = |dir: &PathBuf| Set {
        name: dir.strip_prefix(root).unwrap_or(dir).to_path_buf(),
        inputs: vec![dir.clone()],
        inner: dirs
            .iter()
            .filter(|d| *d != dir && d.starts_with(dir))
            .cloned()
            .collect(),
    };
    Ok(dirs.iter().map(set).collect())
}

/// What a run is made from, as text that is another when any of it has
/// changed: the configuration, and the size and time of each file.
fn recipe(call: &Call, config: &str, set: &Set, more: &[PathBuf]) -> Result<String, String> {
    let mut files: Vec<PathBuf> = call.shared.iter().chain(more).cloned().collect();
    for input in &set.inputs {
        files.push(input.clone());
        if input.is_dir() {
            walk(input, &set.inner, &mut |path, is_dir| {
                if !is_dir {
                    files.push(path.to_path_buf());
                }
            })?;
        }
    }
    let mut text = format!("{}\n{config}", call.args.join(" "));
    for file in files {
        // A link that leads nowhere has no time to compare, and Doxygen
        // does not read it. A directory's own time is no change to a file.
        if let Ok(about) = file.metadata() {
            let time = about.modified().map_err(at(&file))?;
            if about.is_file() {
                let _ = writeln!(text, "{} {} {time:?}", file.display(), about.len());
            }
        }
    }
    Ok(text)
}

/// Run Doxygen on the configuration `config`. Its standard error, where its
/// warnings are, and whether it succeeded; what it prints of its progress
/// is shown when `shown`.
fn run(call: &Call, config: &str, shown: bool) -> Result<(bool, String), String> {
    let failed = |e: std::io::Error| format!("doxygen: {e}");
    let mut child = Command::new(&call.bin)
        .args(&call.args)
        .arg("-")
        .current_dir(call.root)
        .stdin(Stdio::piped())
        .stdout(if shown {
            Stdio::inherit()
        } else {
            Stdio::null()
        })
        .stderr(Stdio::piped())
        .spawn()
        .map_err(failed)?;
    // A Doxygen that stops before it has read everything fails by its status.
    let _ = child
        .stdin
        .take()
        .expect("the input was piped")
        .write_all(config.as_bytes());
    let out = child.wait_with_output().map_err(failed)?;
    let said = String::from_utf8_lossy(&out.stderr).into_owned();
    Ok((out.status.success(), said))
}

/// Call `work` with each of `items` in up to `jobs` threads. The results are
/// in the order of the items; the first error stops what has not begun.
fn each<T: Sync, R: Send>(
    items: &[T],
    jobs: usize,
    work: impl Fn(&T) -> Result<R, String> + Sync,
) -> Result<Vec<R>, String> {
    let next = AtomicUsize::new(0);
    let done = Mutex::new(Vec::new());
    std::thread::scope(|scope| {
        for _ in 0..jobs.min(items.len()) {
            scope.spawn(|| {
                loop {
                    let i = next.fetch_add(1, Ordering::Relaxed);
                    let Some(item) = items.get(i) else { break };
                    let result = work(item);
                    if result.is_err() {
                        next.store(items.len(), Ordering::Relaxed);
                    }
                    let mut done = done.lock().unwrap_or_else(PoisonError::into_inner);
                    done.push((i, result));
                }
            });
        }
    });
    let mut done = done.into_inner().unwrap_or_else(PoisonError::into_inner);
    done.sort_unstable_by_key(|(i, _)| *i);
    done.into_iter().map(|(_, r)| r).collect()
}

/// How many warnings and errors Doxygen wrote in `said`: each begins with
/// the word, after the file and line it concerns when there is one, and the
/// lines that carry it on do not.
fn count(said: &str) -> usize {
    let marks = ["warning: ", "error: "];
    let begins = |line: &str| {
        marks
            .iter()
            .any(|m| line.starts_with(m) || line.contains(&format!(": {m}")))
    };
    said.lines().filter(|line| begins(line)).count()
}

/// The outputs Doxygen has a switch for, each with whether it is written
/// unless switched off, the setting that names its directory, that
/// directory's own name and the file Doxygen writes there whatever it reads.
const OUTPUTS: [(&str, bool, &str, &str, &str); 3] = [
    ("GENERATE_HTML", true, "HTML_OUTPUT", "html", "index.html"),
    (
        "GENERATE_LATEX",
        true,
        "LATEX_OUTPUT",
        "latex",
        "refman.tex",
    ),
    ("GENERATE_XML", false, "XML_OUTPUT", "xml", "index.xml"),
];

/// One file of each output the configuration `config` has Doxygen write
/// under `dir`: while they are there, the pages are.
fn written(call: &Call, config: &str, dir: &Path) -> Vec<PathBuf> {
    let text = format!("{}\n{config}", call.doxyfile);
    let outputs = OUTPUTS.iter().filter(|(switch, default, ..)| {
        value_of(&text, switch).map_or(*default, |v| {
            !["no", "false", "0"].contains(&v.to_ascii_lowercase().as_str())
        })
    });
    let file = |(_, _, key, name, file): &(_, _, &str, &str, &str)| {
        dir.join(value_of(&text, key).unwrap_or(name)).join(file)
    };
    outputs.map(file).collect()
}

/// Whether each of `products` is there and they were made `from` what the
/// file `record` holds. Where they were not the record is taken away: with
/// none the next run generates again, whatever stops this one.
fn up_to_date(products: &[PathBuf], record: &Path, from: &str) -> Result<bool, String> {
    let there = products.iter().all(|p| p.is_file());
    if there && std::fs::read_to_string(record).is_ok_and(|old| old == from) {
        return Ok(true);
    }
    if record.exists() {
        std::fs::remove_file(record).map_err(at(record))?;
    }
    Ok(false)
}

/// Write a set's tag file, when what it is made from has changed.
fn tags(call: &Call, set: &Set, config: &str, output: &Path) -> Result<bool, String> {
    let dir = output.join(&set.name);
    std::fs::create_dir_all(&dir).map_err(at(&dir))?;
    let path = dir.join(TAGS);
    let config = format!("{config}{TAGS_ONLY}GENERATE_TAGFILE = {}\n", quoted(&path)?);
    let record = dir.join("doxygen.tag.from");
    let from = recipe(call, &config, set, &[])?;
    if up_to_date(std::slice::from_ref(&path), &record, &from)? {
        return Ok(true);
    }
    let (ok, said) = run(call, &config, false)?;
    if !ok {
        crate::complain(&format!("doxygen failed on {}", set.name.display()));
        crate::run::deliver("standard error", std::io::stderr(), said.as_bytes());
        return Ok(false);
    }
    std::fs::write(&record, from).map_err(at(&record))?;
    Ok(true)
}

/// A scope of a tag file: a namespace, a class or the like.
struct Scope {
    name: String,
    /// A namespace that documents functions, types or the like of its own.
    speaks: bool,
    /// A namespace, in which others may be.
    space: bool,
}

/// The scopes a tag file holds, and the file without those named in `out`.
fn scopes(tags: &str, out: &[String]) -> (Vec<Scope>, String) {
    const CLOSE: &str = "  </compound>\n";
    // What goes by its path or its page's name is one set's alone.
    let scope = |part: &str| {
        !["file\"", "page\"", "dir\""]
            .iter()
            .any(|k| part.starts_with(k))
    };
    let (mut held, mut kept) = (Vec::new(), String::new());
    let mut parts = tags.split(COMPOUND);
    kept += parts.next().unwrap_or_default();
    for part in parts {
        let (body, rest) = part.split_once(CLOSE).unwrap_or((part, ""));
        let name = body.split_once("<name>").map_or("", |(_, rest)| rest);
        let name = name.split_once("</name>").map_or("", |(name, _)| name);
        if scope(part) {
            let space = part.starts_with("namespace\"");
            held.push(Scope {
                name: name.to_owned(),
                speaks: space && body.contains("<member "),
                space,
            });
        }
        if !scope(part) || !out.iter().any(|s| s == name) {
            let _ = write!(kept, "{COMPOUND}{body}{CLOSE}");
        }
        kept += rest;
    }
    (held, kept)
}

/// What each set's tag file gives the others: all of it but the scopes that
/// more than one set holds, such as the project's namespace or a class two
/// programs each define. Doxygen takes a scope it finds in a tag file to be
/// documented there alone: a set would have no page for its own, and the
/// sets' links would lead to pages none of them has. It takes the namespaces
/// around one it finds there for the same, so a namespace is left out as
/// well when another set documents members of one around it.
fn linkable(tags: &[String]) -> Vec<String> {
    let held: Vec<Vec<Scope>> = tags.iter().map(|t| scopes(t, &[]).0).collect();
    let mut names: Vec<&str> = held.iter().flatten().map(|s| s.name.as_str()).collect();
    names.sort_unstable();
    let twice = names.windows(2).filter(|w| w[0] == w[1]);
    let mut out: Vec<String> = twice.map(|w| w[0].to_owned()).collect();
    out.dedup();
    for (i, set) in held.iter().enumerate() {
        let others = held.iter().enumerate().filter(|(j, _)| *j != i);
        let around: Vec<&Scope> = others
            .flat_map(|(_, o)| o.iter().filter(|s| s.speaks))
            .collect();
        let inside = |inner: &str| {
            around.iter().any(|a| {
                let rest = inner.strip_prefix(a.name.as_str());
                rest.is_some_and(|rest| rest.starts_with("::"))
            })
        };
        let inner = set.iter().filter(|s| s.space && inside(&s.name));
        out.extend(inner.map(|s| s.name.clone()));
    }
    tags.iter().map(|t| scopes(t, &out).1).collect()
}

/// Write what each set's tag file gives the others. A file that comes out the
/// same is left as it was, so the sets that read it have nothing new.
fn links(sets: &[Set], output: &Path) -> Result<(), String> {
    let mut texts = Vec::new();
    for set in sets {
        let path = output.join(&set.name).join(TAGS);
        let text = std::fs::read(&path).map_err(at(&path))?;
        texts.push(String::from_utf8_lossy(&text).into_owned());
    }
    for (set, text) in sets.iter().zip(linkable(&texts)) {
        let path = output.join(&set.name).join(LINKS);
        if std::fs::read_to_string(&path).ok().as_ref() != Some(&text) {
            std::fs::write(&path, text).map_err(at(&path))?;
        }
    }
    Ok(())
}

/// What became of one set's pages.
struct Made {
    ok: bool,
    /// Doxygen ran; otherwise the pages were up to date.
    ran: bool,
    said: String,
}

/// Generate a set's pages, when what they are made from has changed, which
/// a set with no inputs of the call's, whose Doxyfile names them, is taken
/// to have. What Doxygen said is kept beside the pages.
fn pages(
    call: &Call,
    set: &Set,
    config: &str,
    dir: &Path,
    tags: &[PathBuf],
) -> Result<Made, String> {
    std::fs::create_dir_all(dir).map_err(at(dir))?;
    let (record, heard) = (dir.join("doxygen.from"), dir.join("doxygen.warnings"));
    let from = recipe(call, config, set, tags)?;
    let mut products = written(call, config, dir);
    products.push(heard.clone());
    if !set.inputs.is_empty() && up_to_date(&products, &record, &from)? {
        return Ok(Made {
            ok: true,
            ran: false,
            said: std::fs::read_to_string(&heard).map_err(at(&heard))?,
        });
    }
    let (ok, said) = run(call, config, set.name.as_os_str().is_empty())?;
    if ok {
        std::fs::write(&heard, &said).map_err(at(&heard))?;
        std::fs::write(&record, from).map_err(at(&record))?;
    }
    Ok(Made {
        ok,
        ran: true,
        said,
    })
}

/// The page over the sets: a list of them, each beneath the one it is
/// nested in.
fn index(title: &str, sets: &[Set]) -> String {
    let plain = |text: &str| text.replace('&', "&amp;").replace('<', "&lt;");
    let title = plain(title);
    let mut page = format!(
        "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n\
         <title>{title}</title>\n<style>\n\
         body {{ font-family: sans-serif; max-width: 60em; margin: 2em auto; padding: 0 1em; }}\n\
         ul {{ list-style: none; padding: 0; }}\nli {{ padding: 0.15em 0; }}\n\
         </style>\n</head>\n<body>\n<h1>{title}</h1>\n<ul>\n"
    );
    for set in sets {
        let outer = || {
            sets.iter()
                .filter(|s| s.name != set.name && set.name.starts_with(&s.name))
        };
        let near = outer().max_by_key(|s| s.name.components().count());
        let text = near.map_or(set.name.as_path(), |s| {
            set.name.strip_prefix(&s.name).unwrap_or(&set.name)
        });
        let _ = writeln!(
            page,
            "<li style=\"margin-left: {}em\"><a href=\"{}/html/index.html\">{}</a></li>",
            outer().count() * 2,
            plain(&set.name.to_string_lossy()),
            plain(&text.to_string_lossy())
        );
    }
    page + "</ul>\n</body>\n</html>\n"
}

/* ----------------------------- API ----------------------------- */

/// Generate documentation into `ask.output`. The configuration is the
/// manifest's Doxyfile, and over it are laid the inputs, the output
/// directory and each setting: what comes later in a configuration replaces
/// what came before. Doxygen is started in the project root, where the
/// Doxyfile's relative paths lead, and reads the whole from standard input,
/// so no file is written beside the project's.
///
/// An input that is not there is an error here: Doxygen itself only warns,
/// and goes on to document what is left.
///
/// With `ask.per` each set is read twice: first for its tag file, and when
/// every set has one, for its pages, whose links into the other sets their
/// tag files resolve.
pub fn doxygen(project: &Project, root: &Path, ask: &Ask) -> Result<u8, String> {
    let call = Call::new(project, root, ask.settings)?;
    let output = absolute(ask.output)?;
    quoted(&output)?;
    let mut inputs = Vec::new();
    for input in ask.inputs {
        let input = absolute(input)?;
        if !input.exists() {
            return Err(format!("--input {}: nothing is there", input.display()));
        }
        inputs.push(input);
    }
    std::fs::create_dir_all(&output).map_err(at(&output))?;

    let (made, place) = if ask.per.is_empty() {
        let mut config = call.include.clone();
        if !inputs.is_empty() {
            config += &listed("INPUT =", &inputs)?;
        }
        config += &listed("OUTPUT_DIRECTORY =", std::slice::from_ref(&output))?;
        config += &call.settings;
        let set = Set {
            name: PathBuf::new(),
            inputs,
            inner: Vec::new(),
        };
        (vec![pages(&call, &set, &config, &output, &[])?], output)
    } else {
        let output = output.canonicalize().map_err(at(&output))?;
        let mut sets = sets(ask, root, &output)?;
        let config = |set: &Set| -> Result<String, String> {
            let mut text = call.include.clone() + &call.settings;
            let dir = output.join(&set.name);
            text += &listed("PROJECT_NAME =", std::slice::from_ref(&set.name))?;
            text += &listed("INPUT =", &set.inputs)?;
            if !set.inner.is_empty() {
                text += &listed("EXCLUDE +=", &set.inner)?;
            }
            let readme = set.inputs[0].join("README.md");
            if readme.is_file() {
                text += &listed("USE_MDFILE_AS_MAINPAGE =", &[readme])?;
            }
            text += &listed("OUTPUT_DIRECTORY =", &[dir])?;
            Ok(text + "HTML_OUTPUT = html\n")
        };
        let tagged = each(&sets, ask.jobs, |set| {
            tags(&call, set, &config(set)?, &output)
        })?;
        if tagged.contains(&false) {
            return Ok(1);
        }
        // The Doxyfile may leave out all that a directory holds, such as its
        // tests: a set Doxygen found nothing in has no pages.
        sets.retain(|set| {
            std::fs::read(output.join(&set.name).join(TAGS))
                .is_ok_and(|text| String::from_utf8_lossy(&text).contains(COMPOUND))
        });
        if sets.is_empty() {
            return Err("the Doxyfile leaves out every file under the inputs".to_owned());
        }
        links(&sets, &output)?;
        let made = each(&sets, ask.jobs, |set| {
            let up = "../".repeat(set.name.components().count() + 1);
            let mut text = config(set)? + "GENERATE_HTML = YES\nGENERATE_TAGFILE =\n";
            let mut read = Vec::new();
            for other in sets.iter().filter(|s| s.name != set.name) {
                let (tag, name) = (output.join(&other.name).join(LINKS), other.name.display());
                let pair = format!("{}={up}{name}/html", tag.display());
                text += &listed("TAGFILES +=", &[pair.into()])?;
                read.push(tag);
            }
            pages(&call, set, &text, &output.join(&set.name), &read)
        })?;
        let named = value_of(&call.settings, "PROJECT_NAME")
            .or_else(|| value_of(&call.doxyfile, "PROJECT_NAME"))
            .map(str::to_owned);
        let title = named.or_else(|| Some(root.file_name()?.to_string_lossy().into_owned()));
        let page = output.join("index.html");
        let text = index(&title.unwrap_or_default(), &sets);
        std::fs::write(&page, text).map_err(at(&page))?;
        (made, page)
    };

    let mut warnings = 0;
    for one in &made {
        crate::run::deliver("standard error", std::io::stderr(), one.said.as_bytes());
        warnings += count(&one.said);
    }
    let failed = made.iter().filter(|m| !m.ok).count();
    crate::show(&format!(
        "doxygen: {} set(s) of pages, {} generated, {failed} failed, {warnings} warning(s): {}\n",
        made.len(),
        made.iter().filter(|m| m.ran && m.ok).count(),
        place.display()
    ));
    Ok(u8::from(failed > 0 || (ask.strict && warnings > 0)))
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{count, linkable, scopes};

    /// @test A warning or an error begins a line, after its file and line
    /// when it has them; a line that carries one on is no other.
    #[test]
    fn each_warning_counts_once() {
        let said = "/a/b.h:12: warning: no x\n  parameter 'y'\nwarning: z\n\
                    <unknown>:1: error: w\nsee the warnings: none\n";
        assert_eq!(count(said), 3);
        assert_eq!(count(""), 0);
    }

    /// @test A tag file loses the shared scopes and nothing else: a file of
    /// a shared name stays.
    #[test]
    fn a_shared_scope_is_left_out() {
        let part = |kind: &str, name: &str| {
            format!(
                "  <compound kind=\"{kind}\">\n    <name>{name}</name>\n    \
                 <member kind=\"function\">\n      <name>f</name>\n    </member>\n  </compound>\n"
            )
        };
        let (file, space, class) = (
            part("file", "a"),
            part("namespace", "a"),
            part("class", "a::K"),
        );
        let text = format!("<tagfile>\n{file}{space}{class}</tagfile>\n");
        let (held, kept) = scopes(&text, &["a".to_owned()]);
        let names: Vec<&str> = held.iter().map(|s| s.name.as_str()).collect();
        assert_eq!(names, ["a", "a::K"]);
        assert_eq!(kept, format!("<tagfile>\n{file}{class}</tagfile>\n"));
        assert_eq!(scopes(&text, &[]).1, text);
    }

    /// @test A namespace one set holds is left out when another documents
    /// members of one around it, and stays where nobody does.
    #[test]
    fn a_namespace_within_a_documented_one_is_left_out() {
        let space = |name: &str, member: &str| {
            format!(
                "  <compound kind=\"namespace\">\n    <name>{name}</name>\n{member}  </compound>\n"
            )
        };
        let member = "    <member kind=\"function\">\n      <name>f</name>\n    </member>\n";
        let inner = space("a::in", member);
        let apart = space("ab", member);
        let sets = [
            space("a", ""),
            format!("{}{inner}{apart}", space("a", "")),
            space("a", member),
        ];
        assert_eq!(
            linkable(&sets),
            [String::new(), apart.clone(), String::new()]
        );
        assert_eq!(linkable(&sets[..2]), [String::new(), inner + &apart]);
    }
}
