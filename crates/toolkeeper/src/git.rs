//! Questions asked of git.

use std::path::Path;
use std::process::Command;

/* ----------------------------- API ----------------------------- */

/// git's standard output for `args`, run in `dir`.
pub fn output(dir: &Path, args: &[&str]) -> Result<Vec<u8>, String> {
    let out = Command::new("git")
        .arg("-C")
        .arg(dir)
        .args(args)
        .output()
        .map_err(|e| format!("git {}: {e}", args[0]))?;
    if out.status.success() {
        Ok(out.stdout)
    } else {
        // Where git finds no repository, `diff` compares two paths instead
        // and fails with its usage text; `rev-parse` says why it found none.
        if args[0] == "diff" {
            output(dir, &["rev-parse", "--git-dir"])?;
        }
        Err(format!(
            "git {} failed in {}: {}",
            args[0],
            dir.display(),
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

/// The one line git prints for `args`.
pub fn line(dir: &Path, args: &[&str]) -> Result<String, String> {
    Ok(String::from_utf8_lossy(&output(dir, args)?)
        .trim()
        .to_owned())
}

/// `path` as text. A path that is not UTF-8 is an error: it could be neither
/// matched nor passed on as it is, and leaving it out would pass a check that
/// never read it.
pub fn text(path: &[u8]) -> Result<&str, String> {
    std::str::from_utf8(path).map_err(|_| {
        format!(
            "`{}` is not a UTF-8 path, and toolkeeper handles only those; rename it",
            String::from_utf8_lossy(path)
        )
    })
}

/// The NUL-separated paths git prints for `args`, sorted, without repeats.
pub fn paths(dir: &Path, args: &[&str]) -> Result<Vec<String>, String> {
    let mut paths = output(dir, args)?
        .split(|&b| b == 0)
        .filter(|p| !p.is_empty())
        .map(|p| text(p).map(str::to_owned))
        .collect::<Result<Vec<String>, String>>()?;
    paths.sort_unstable();
    paths.dedup();
    Ok(paths)
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::text;

    /// @test A UTF-8 path is taken as it is, and any other is refused by name.
    #[test]
    fn a_path_that_is_not_utf8_is_an_error() {
        assert_eq!(text(b"a/b.txt"), Ok("a/b.txt"));
        assert_eq!(text("caf\u{e9}".as_bytes()), Ok("caf\u{e9}"));
        let why = text(b"a\xff.txt").unwrap_err();
        assert!(
            why.starts_with("`a\u{fffd}.txt` is not a UTF-8 path"),
            "{why}"
        );
    }
}
