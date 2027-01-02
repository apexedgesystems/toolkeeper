//! Unstaged changes set aside while a commit's checks run.
//!
//! The tools read the working copy, and a commit records the index. Where
//! the two differ, the difference is saved as a patch in the git directory
//! and taken out of the working copy, so every tool reads what the commit
//! holds: a partly staged file as it is staged, and no unstaged edit to
//! another file. The patch is applied again when the run ends.

use std::io::Write as _;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};

use crate::git;

/* ----------------------------- Constants ----------------------------- */

/// The patch's name in the git directory. One name: a patch found there
/// was left by a run that is going on or was stopped, and the next run
/// stops at it.
pub const PATCH: &str = "toolkeeper-unstaged.patch";

/// What every call of `git apply` here is given.
const APPLY: [&str; 2] = ["apply", "--whitespace=nowarn"];

/// Shell commands that put back the changes of the patch `$1`, in the
/// project root, and end the shell with 1 when they cannot.
///
/// A tool of a check has no business writing a file. Where one did, and the
/// patch no longer applies, the files that differ from what is staged are
/// made what is staged again, and the patch then applies.
pub const PUT_BACK: &str = "git apply --whitespace=nowarn \"$1\" 2>/dev/null || {\n  \
      git diff --name-only --relative -z --no-renames --ignore-submodules --diff-filter=MT -- . |\n    \
        git checkout-index -f -z --stdin &&\n    \
        git apply --whitespace=nowarn \"$1\" || {\n    \
        echo \"toolkeeper: the unstaged changes could not be put back: they are in $1\" >&2\n    \
        exit 1\n  \
      }\n  \
      echo 'toolkeeper: the unstaged changes did not apply over what a tool wrote, \
      so that was undone' >&2\n\
    }\n\
    rm -f \"$1\"";

/// What the shell that keeps the changes does before `PUT_BACK`. It waits
/// for its input to end, which is when the run ends, however it ends, and
/// ignores the signals a terminal sends the run: a run that is interrupted
/// or killed leaves the working copy as it found it. A patch that is gone
/// has been put back by another, as the image hook's script does for a run
/// whose container ended first.
const KEEP: &str = "trap '' INT TERM HUP QUIT\ncat >/dev/null\n[ -e \"$1\" ] || exit 0\n";

/* ----------------------------- Types ----------------------------- */

/// Changes that are out of the working copy until `put_back`.
pub struct Aside {
    patch: PathBuf,
    keeper: Child,
}

/* ----------------------------- API ----------------------------- */

/// Take the unstaged changes to tracked files under `root` out of the
/// working copy. `None` where there are none. Untracked files stay.
pub fn set_aside(root: &Path) -> Result<Option<Aside>, String> {
    let place = ["rev-parse", "--path-format=absolute", "--git-path", PATCH];
    let patch = PathBuf::from(git::line(root, &place)?);
    if patch.symlink_metadata().is_ok() {
        return Err(format!(
            "{} holds unstaged changes that a run set aside: one that is going on, or one that \
             was stopped before it put them back. For the second, `git apply` it and remove it",
            patch.display()
        ));
    }
    // The prefixes and the converters are named, so that no configuration
    // of the caller's changes what the patch holds.
    let diff = git::output(
        root,
        &[
            "diff",
            "--binary",
            "--no-color",
            "--no-ext-diff",
            "--no-textconv",
            "--no-renames",
            "--ignore-submodules",
            "--src-prefix=a/",
            "--dst-prefix=b/",
            "--",
            ".",
        ],
    )?;
    if diff.is_empty() {
        return Ok(None);
    }
    let kept = patch.to_string_lossy().into_owned();
    let apply = |how: &[&str]| git::output(root, &[&APPLY[..], how, &[&kept]].concat());
    let written = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&patch)
        .and_then(|mut file| file.write_all(&diff));
    // Nothing is taken out that the patch would not put back: it is tried
    // against the working copy first, and only then applied in reverse.
    let taken = written
        .map_err(|e| format!("{}: {e}", patch.display()))
        .and_then(|()| apply(&["--check", "-R"]))
        .and_then(|_| apply(&["-R"]));
    if let Err(why) = taken {
        let _ = std::fs::remove_file(&patch);
        return Err(format!(
            "the unstaged changes could not be set aside for the checks ({why}). Stage or stash \
             them, then commit again"
        ));
    }
    let keeper = Command::new("sh")
        .args(["-c", &format!("{KEEP}{PUT_BACK}"), "sh", &kept])
        .current_dir(root)
        .stdin(Stdio::piped())
        .spawn();
    match keeper {
        Ok(keeper) => Ok(Some(Aside { patch, keeper })),
        Err(e) => {
            apply(&[])?;
            let _ = std::fs::remove_file(&patch);
            Err(format!("sh: {e}"))
        }
    }
}

impl Aside {
    /// Where the changes are kept meanwhile.
    pub fn patch(&self) -> &Path {
        &self.patch
    }

    /// Apply the changes to the working copy again.
    pub fn put_back(mut self) -> Result<(), String> {
        drop(self.keeper.stdin.take());
        match self.keeper.wait() {
            Ok(status) if status.success() => Ok(()),
            _ => Err(format!(
                "the unstaged changes could not be put back: they are in {}. `git apply` it \
                 once the files it names are as staged, and remove it",
                self.patch.display()
            )),
        }
    }
}
