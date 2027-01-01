//! Checks toolkeeper carries itself, which need no tool installed: whitespace
//! hygiene on text files, and what git records about the tree (large added
//! files, conflict markers git left, broken symlinks, submodules). They
//! run in the project root.

use std::collections::HashSet;
use std::io::Read as _;
use std::path::Path;

use crate::git;
use crate::run::{deliver, examine, regular};

/* ----------------------------- Constants ----------------------------- */

/// Bytes read to decide whether a file is text.
const SNIFF: usize = 8000;

/// The size above which an added file is a finding, in kibibytes, unless
/// `--maxkb` gives another.
const LARGE_KB: u64 = 500;

/// What a line begins with when git left a conflict in the file.
const CONFLICT: [&[u8]; 5] = [
    b"<<<<<<< ",
    b"======= ",
    b"=======\r\n",
    b"=======\n",
    b">>>>>>> ",
];

/// How many links `leads_nowhere` reads; Linux follows no more than this in
/// one lookup.
const MAX_LINKS: usize = 40;

/* ----------------------------- Helpers ----------------------------- */

/// Whether `data` is a binary file's: a NUL in its first bytes, the test git
/// applies.
fn binary(data: &[u8]) -> bool {
    data[..data.len().min(SNIFF)].contains(&0)
}

/// What `file` holds when it is text; `None` for a binary file, which is
/// told from its first bytes and read no further, whatever its size.
fn read_text(file: &str) -> std::io::Result<Option<Vec<u8>>> {
    let mut from = std::fs::File::open(file)?;
    let mut data = Vec::new();
    from.by_ref().take(SNIFF as u64).read_to_end(&mut data)?;
    if binary(&data) {
        return Ok(None);
    }
    from.read_to_end(&mut data)?;
    Ok(Some(data))
}

/// `data` with spaces, tabs, vertical tabs and form feeds removed from the
/// end of each line. A line's ending, `\n` or `\r\n`, is kept.
fn without_trailing_whitespace(data: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(data.len());
    for line in data.split_inclusive(|&b| b == b'\n') {
        let eol = if line.ends_with(b"\r\n") {
            2
        } else {
            usize::from(line.ends_with(b"\n"))
        };
        let (text, ending) = line.split_at(line.len() - eol);
        let kept = text
            .iter()
            .rposition(|b| !matches!(b, b' ' | b'\t' | 0x0b | 0x0c | b'\r'))
            .map_or(0, |i| i + 1);
        out.extend_from_slice(&text[..kept]);
        out.extend_from_slice(ending);
    }
    out
}

/// `data` with every line ending made the file's most frequent one; `\n`
/// when `\n` and `\r\n` are equally frequent. A lone `\r` is not an ending.
fn with_one_line_ending(data: &[u8]) -> Vec<u8> {
    let crlf = data.windows(2).filter(|w| w == b"\r\n").count();
    let lf = data.split(|&b| b == b'\n').count() - 1 - crlf;
    if crlf == 0 || lf == 0 {
        return data.to_vec();
    }
    let mut out = Vec::with_capacity(data.len() + lf);
    for line in data.split_inclusive(|&b| b == b'\n') {
        let Some(text) = line.strip_suffix(b"\n") else {
            out.extend_from_slice(line);
            continue;
        };
        out.extend_from_slice(text.strip_suffix(b"\r").unwrap_or(text));
        out.extend_from_slice(if crlf > lf { b"\r\n" } else { b"\n" });
    }
    out
}

/// `data` with every line ending made `\n`.
fn with_lf(data: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(data.len());
    for line in data.split_inclusive(|&b| b == b'\n') {
        match line.strip_suffix(b"\r\n") {
            Some(text) => out.extend_from_slice(&[text, b"\n"].concat()),
            None => out.extend_from_slice(line),
        }
    }
    out
}

/// `data` with one line ending at its end: the first of those it ends with,
/// or `\n` when it ends with none. Nothing stays of a file of empty lines.
fn with_one_end(data: &[u8]) -> Vec<u8> {
    let Some(last) = data.iter().rposition(|b| !matches!(b, b'\r' | b'\n')) else {
        return Vec::new();
    };
    let (text, end) = data.split_at(last + 1);
    let end: &[u8] = if end.starts_with(b"\r\n") {
        b"\r\n"
    } else {
        b"\n"
    };
    [text, end].concat()
}

/// Run a text check over `files`: a file `clean` would change is a finding,
/// or is rewritten when `fix`. Only regular files reached through no symlink
/// are read, so a fix never writes through one.
fn text(
    clean: fn(&[u8]) -> Vec<u8>,
    finding: &str,
    fix: bool,
    files: &[String],
) -> Result<u8, String> {
    let mut real = HashSet::new();
    let mut code = 0;
    for file in files {
        if !regular(Path::new("."), file, &mut real)? {
            continue;
        }
        let Some(data) = read_text(file).map_err(|e| format!("{file}: {e}"))? else {
            continue;
        };
        let wanted = clean(&data);
        if wanted == data {
            continue;
        }
        if fix {
            std::fs::write(file, wanted).map_err(|e| format!("{file}: {e}"))?;
        } else {
            say(&format!("{file}: {finding}"));
            code = 1;
        }
    }
    Ok(code)
}

/// The paths the index holds with file mode `mode`, in path order: `120000`
/// is a symlink, `160000` a submodule. A path in conflict is in the index
/// once per side and is listed once. Every entry is read as text, and only
/// those of that mode are kept and sorted: they are few, and the index may
/// hold very many.
fn index_paths(mode: &str) -> Result<Vec<String>, String> {
    let index = git::output(Path::new("."), &["ls-files", "-s", "-z"])?;
    let mut paths = Vec::new();
    for entry in index.split(|&b| b == 0) {
        if let Some((meta, path)) = git::text(entry)?.split_once('\t')
            && meta.starts_with(mode)
        {
            paths.push(path.to_owned());
        }
    }
    paths.sort_unstable();
    paths.dedup();
    Ok(paths)
}

/// The paths the index adds relative to the last commit, in path order.
fn staged_added() -> Result<Vec<String>, String> {
    let added = [
        "diff",
        "--cached",
        "--name-only",
        "--relative",
        "-z",
        "--diff-filter=A",
    ];
    git::paths(Path::new("."), &added)
}

/// Whether a merge, a squashed merge, a rebase, a cherry-pick or a revert
/// has stopped at a conflict: only then is a line of equals signs a conflict
/// marker and not a heading underline.
fn merging() -> Result<bool, String> {
    // What git keeps beside its merge message while one of them is stopped.
    const UNDER_WAY: [&str; 5] = [
        "MERGE_HEAD",
        "SQUASH_MSG",
        "CHERRY_PICK_HEAD",
        "REVERT_HEAD",
        "rebase-merge",
    ];
    let dir = git::line(Path::new("."), &["rev-parse", "--git-dir"])?;
    let has = |name: &str| Path::new(&dir).join(name).exists();
    // A rebase that applies patches stops only at a conflict, and writes no
    // merge message.
    Ok(has("rebase-apply") || (has("MERGE_MSG") && UNDER_WAY.iter().any(|name| has(name))))
}

/// The 1-based numbers of the lines in `data` that begin with a conflict marker.
fn conflict_lines(data: &[u8]) -> Vec<usize> {
    data.split_inclusive(|&b| b == b'\n')
        .enumerate()
        .filter(|(_, line)| CONFLICT.iter().any(|mark| line.starts_with(mark)))
        .map(|(i, _)| i + 1)
        .collect()
}

/// Print one line of findings on standard output.
fn say(line: &str) {
    deliver(
        "standard output",
        std::io::stdout(),
        format!("{line}\n").as_bytes(),
    );
}

/// Print one finding per item and return the exit code for the list.
fn report(items: &[String], finding: &str) -> u8 {
    for item in items {
        say(&format!("{item}: {finding}"));
    }
    u8::from(!items.is_empty())
}

/// Name each of `files` that is over `limit` kibibytes, of those the index
/// adds or, with `all`, of those it holds. Returns the exit code.
fn large(files: &[String], limit: u64, all: bool) -> Result<u8, String> {
    // git is asked what the index adds, or holds, once, and only when
    // a file is over the limit or cannot be measured: most runs have
    // neither.
    let mut judged = None;
    let mut code = 0;
    for file in files {
        let size = std::fs::metadata(file).map(|meta| meta.len().div_ceil(1024));
        if size.as_ref().is_ok_and(|&kb| kb <= limit) {
            continue;
        }
        let judged = match &judged {
            Some(judged) => judged,
            None if all => judged.insert(git::paths(Path::new("."), &["ls-files", "-z"])?),
            None => judged.insert(staged_added()?),
        };
        // git names a path without the `./` an operand may begin with.
        let name = file.strip_prefix("./").unwrap_or(file);
        if judged.binary_search_by(|a| a.as_str().cmp(name)).is_err() {
            continue;
        }
        size.map_err(|e| format!("{file}: {e}"))?;
        // The commit records what the index holds, and a clean
        // filter may store far less than the file: Git LFS keeps a
        // pointer of three lines. The stored size is the one judged.
        let stored = git::line(Path::new("."), &["cat-file", "-s", &format!(":./{name}")])?;
        let size = stored
            .parse::<u64>()
            .map_err(|e| format!("{file}: {e}"))?
            .div_ceil(1024);
        if size <= limit {
            continue;
        }
        say(&format!(
            "{file}: {size} KB, over the {limit} KB limit for {} file",
            if all { "a" } else { "an added" }
        ));
        code = 1;
    }
    Ok(code)
}

/// Refuse an option the check `name` does not have, and give the limit
/// `--maxkb` sets or else the one of every project.
fn limit_of(name: &str, options: &[String]) -> Result<u64, String> {
    let mut limit = LARGE_KB;
    for option in options {
        let refused = || format!("`{name}` has no option `{option}`");
        match (name, option.as_str()) {
            ("check-added-large-files", "--enforce-all")
            | ("check-merge-conflict", "--assume-in-merge")
            | ("mixed-line-ending", "--fix=lf") => {}
            ("check-added-large-files", option) => {
                let value = option.strip_prefix("--maxkb=").ok_or_else(refused)?;
                let number = |_| format!("--maxkb takes a number, and not `{value}`");
                limit = value.parse().map_err(number)?;
            }
            _ => return Err(refused()),
        }
    }
    Ok(limit)
}

/// Whether reading the links from `link` one at a time reaches a path that
/// is not there, or more than `MAX_LINKS` links in a row. Asked only of a
/// link the system refused to follow; a step it cannot read answers no. A no
/// does not make the link sound: each step is a lookup of its own, with the
/// links in its directory part counted afresh, so every step can succeed
/// where the one lookup of the whole path failed.
fn leads_nowhere(link: &Path) -> bool {
    let mut at = link.to_path_buf();
    for _ in 0..MAX_LINKS {
        let Ok(target) = std::fs::read_link(&at) else {
            return false;
        };
        // A target is taken from the directory its link is in. Its parts are
        // added one by one, which leaves out a closing `/`: with one, the
        // system would follow the link this step is meant to look at.
        at.pop();
        at.extend(target.components());
        match examine(&at, false) {
            Ok(None) => return true,
            Ok(Some(meta)) if meta.is_symlink() => {}
            _ => return false,
        }
    }
    true
}

/* ----------------------------- API ----------------------------- */

/// Run `builtin <check> [--fix] [<option>...] <file>...`: the check over the
/// files, rewriting them with `--fix`. The options are those of the
/// pre-commit hook the check is named for, where it has any here. A file
/// operand never begins with `-`; toolkeeper passes such a path as `./-name`.
/// Returns the exit code: 0 clean or fixed, 1 findings. An error is a check
/// that did not complete.
pub fn main(args: &[String]) -> Result<u8, String> {
    let Some((name, rest)) = args.split_first() else {
        return Err("builtin needs a check name".to_owned());
    };
    let fix = rest.first().is_some_and(|a| a == "--fix");
    let rest = &rest[usize::from(fix)..];
    let options = rest.iter().take_while(|a| a.starts_with("--")).count();
    let (options, files) = rest.split_at(options);
    if let Some(f) = files.iter().find(|f| f.starts_with('-')) {
        return Err(format!(
            "builtin: `{f}` is not a file operand; write it as ./{f}"
        ));
    }
    let on = |option: &str| options.iter().any(|o| o == option);
    let limit = limit_of(name, options)?;
    match name.as_str() {
        "trailing-whitespace" => text(
            without_trailing_whitespace,
            "trailing whitespace",
            fix,
            files,
        ),
        "mixed-line-ending" if on("--fix=lf") => {
            text(with_lf, "a line ending that is not \\n", fix, files)
        }
        "mixed-line-ending" => text(with_one_line_ending, "mixed line endings", fix, files),
        "end-of-file-fixer" => text(
            with_one_end,
            "does not end with one line ending",
            fix,
            files,
        ),
        "check-added-large-files" => large(files, limit, on("--enforce-all")),
        "check-merge-conflict" => {
            if !on("--assume-in-merge") && !merging()? {
                return Ok(0);
            }
            let mut code = 0;
            for file in files {
                let data = std::fs::read(file).map_err(|e| format!("{file}: {e}"))?;
                for line in conflict_lines(&data) {
                    say(&format!("{file}:{line}: merge conflict marker"));
                    code = 1;
                }
            }
            Ok(code)
        }
        "check-symlinks" => {
            // A link the working tree does not hold has nothing to check.
            // A link is sound when the system follows it, in one lookup of
            // its own path, and broken when its target is not there. One
            // the system refuses for another reason is broken only where
            // the walk finds it so; otherwise the refusal stops the check.
            let mut broken = Vec::new();
            for link in index_paths("120000")? {
                let at = Path::new(&link);
                let failed = |e| format!("{link}: {e}");
                let is_link = examine(at, false)
                    .map_err(failed)?
                    .is_some_and(|meta| meta.is_symlink());
                if !is_link {
                    continue;
                }
                match examine(at, true) {
                    Ok(Some(_)) => {}
                    Err(refused) if !leads_nowhere(at) => return Err(failed(refused)),
                    _ => broken.push(link),
                }
            }
            Ok(report(&broken, "broken symlink"))
        }
        "forbid-submodules" => Ok(report(
            &index_paths("160000")?,
            "submodules are not allowed",
        )),
        "forbid-new-submodules" => {
            // With nothing added no submodule is new, and the index is not
            // read: the common commit.
            let added = staged_added()?;
            let mut new = if added.is_empty() {
                Vec::new()
            } else {
                index_paths("160000")?
            };
            new.retain(|s| added.binary_search(s).is_ok());
            Ok(report(&new, "new submodules are not allowed"))
        }
        other => Err(format!("no built-in check `{other}`")),
    }
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{
        binary, conflict_lines, with_lf, with_one_end, with_one_line_ending,
        without_trailing_whitespace,
    };

    /// @test Conflict markers count only at the start of a line.
    #[test]
    fn conflict_markers_are_found_at_the_start_of_a_line() {
        let text = b"a\n<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> branch\nb\n";
        assert_eq!(conflict_lines(text), [2, 4, 6]);
        assert_eq!(
            conflict_lines(b"Title\n========\n x <<<<<<< y\n"),
            [0usize; 0]
        );
    }

    /// @test Trailing whitespace is removed and each line keeps its ending.
    #[test]
    fn trailing_whitespace_goes_and_line_endings_stay() {
        assert_eq!(
            without_trailing_whitespace(b"a \t\nb\r\n\t\n c\x0c"),
            b"a\nb\r\n\n c"
        );
        assert_eq!(without_trailing_whitespace(b"a \r\r\n"), b"a\r\n");
    }

    /// @test Mixed line endings become the most frequent one, `\n` on a tie.
    #[test]
    fn mixed_line_endings_become_the_most_frequent() {
        assert_eq!(with_one_line_ending(b"a\r\nb\nc\n"), b"a\nb\nc\n");
        assert_eq!(with_one_line_ending(b"a\r\nb\r\nc\n"), b"a\r\nb\r\nc\r\n");
        assert_eq!(with_one_line_ending(b"a\r\nb\n"), b"a\nb\n");
        assert_eq!(with_one_line_ending(b"a\r\nb\r\n"), b"a\r\nb\r\n");
        assert_eq!(with_one_line_ending(b"a\nb"), b"a\nb");
    }

    /// @test Every line ending becomes `\n` when that one is asked for.
    #[test]
    fn every_line_ending_becomes_the_one_asked_for() {
        assert_eq!(with_lf(b"a\r\nb\r\nc"), b"a\nb\nc");
        assert_eq!(with_lf(b"a\rb\n"), b"a\rb\n");
    }

    /// @test A file ends with one line ending, and an empty one with none.
    #[test]
    fn a_file_ends_with_one_line_ending() {
        for (data, wanted) in [
            (&b"a"[..], &b"a\n"[..]),
            (b"a\n", b"a\n"),
            (b"a\n\n\n", b"a\n"),
            (b"a\r\n\r\n", b"a\r\n"),
            (b"\n\n", b""),
            (b"", b""),
        ] {
            assert_eq!(with_one_end(data), wanted);
        }
    }

    /// @test A NUL in the first bytes marks a file as binary.
    #[test]
    fn a_nul_marks_a_binary_file() {
        assert!(binary(b"\x7fELF\x00\x01"));
        assert!(!binary(b"plain text\n"));
    }
}
