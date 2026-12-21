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

/// The NUL-separated paths git prints for `args`, sorted, without repeats. A
/// path that is not UTF-8 is an error: it could be neither matched nor passed
/// on as it is, and leaving it out would pass a check that never read it.
pub fn paths(dir: &Path, args: &[&str]) -> Result<Vec<String>, String> {
    let mut paths = output(dir, args)?
        .split(|&b| b == 0)
        .filter(|p| !p.is_empty())
        .map(|p| {
            String::from_utf8(p.to_vec()).map_err(|_| {
                format!(
                    "`{}` is not a UTF-8 path, and toolkeeper handles only those; rename it",
                    String::from_utf8_lossy(p)
                )
            })
        })
        .collect::<Result<Vec<String>, String>>()?;
    paths.sort_unstable();
    paths.dedup();
    Ok(paths)
}
