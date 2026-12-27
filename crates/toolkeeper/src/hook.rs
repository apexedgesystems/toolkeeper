//! Git hooks that run a tier. `[hooks]` in the manifest names the tier each
//! hook runs; `install-hooks` writes a script per entry into git's hooks
//! directory and `remove-hooks` takes them out again.

use std::fmt::Write as _;
use std::os::unix::fs::PermissionsExt as _;
use std::path::{Path, PathBuf};

use crate::emit::{self, shell_word};
use crate::git;
use crate::manifest::{HOOKS, Project};

/* ----------------------------- Constants ----------------------------- */

/// The start of a hook script's second line when toolkeeper wrote it. Any
/// other file, or a symlink, is someone else's and is never overwritten or
/// removed.
const MARK: &str = "# Installed by toolkeeper.";

/* ----------------------------- Helpers ----------------------------- */

/// Git's hooks directory for the repository at `root`. Asked of git, so a
/// worktree and a configured `core.hooksPath` are both honoured.
fn hooks_dir(root: &Path) -> Result<PathBuf, String> {
    Ok(root.join(git::line(root, &["rev-parse", "--git-path", "hooks"])?))
}

/// Whether the file at `path` is a hook script toolkeeper wrote.
fn ours(path: &Path) -> bool {
    path.symlink_metadata().is_ok_and(|m| m.is_file())
        && std::fs::read_to_string(path)
            .is_ok_and(|text| text.lines().nth(1).is_some_and(|l| l.starts_with(MARK)))
}

/// The body of a hook script, up to the hook's name: where the tier runs
/// and the command that runs it.
///
/// Git starts a hook at the top of the working tree, and every worktree of
/// a repository shares one hooks directory, so the script names the
/// manifest and the project root relative to that top: each worktree then
/// checks its own files against its own manifest.
///
/// With `image` the tier runs in the tools image, for a host that has
/// docker and not the tools. The image is given the project root and
/// nothing above it, so the root must be the top of the tree and hold the
/// git directory itself. A commit of named paths or with `-a` stages into
/// a temporary index; git names it in `GIT_INDEX_FILE`, and the script
/// passes that on as a path inside the tree.
fn body(project: &Project, manifest: &Path, root: &Path, image: bool) -> Result<String, String> {
    let top = PathBuf::from(git::line(root, &["rev-parse", "--show-toplevel"])?);
    let below_top = |path: &Path| {
        path.strip_prefix(&top)
            .map(|p| match p.to_string_lossy() {
                p if p.is_empty() => ".".to_owned(),
                p => p.into_owned(),
            })
            .map_err(|_| format!("{} is outside the repository", path.display()))
    };
    let target = format!(
        "--manifest {} --root {}",
        shell_word(&below_top(manifest)?),
        shell_word(&below_top(root)?)
    );
    if !image {
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        return Ok(format!(
            "tk={}\n\
             if [ ! -x \"$tk\" ]; then\n  \
               echo \"toolkeeper: $tk is missing; \
               run install-hooks again or remove this hook\" >&2\n  \
               exit 1\n\
             fi\n\
             exec \"$tk\" run {target}",
            shell_word(&exe.to_string_lossy())
        ));
    }
    if top != root {
        return Err(
            "--image needs the project root at the top of the repository: the image is given \
             that tree only"
                .to_owned(),
        );
    }
    let compose = emit::image_dir(project)?.join(emit::COMPOSE);
    if !root.join(&compose).is_file() {
        return Err(format!(
            "{} is missing; run `toolkeeper image` first",
            compose.display()
        ));
    }
    Ok(format!(
        "if [ ! -d .git ]; then\n  \
           echo \"toolkeeper: the tools image is given this tree only, and its git directory is \
           elsewhere; commit from the main working tree\" >&2\n  \
           exit 1\n\
         fi\n\
         index=${{GIT_INDEX_FILE:-.git/index}}\n\
         TOOLKEEPER_UID=$(id -u) || exit 1\n\
         TOOLKEEPER_GID=$(id -g) || exit 1\n\
         export TOOLKEEPER_UID TOOLKEEPER_GID\n\
         exec docker compose --progress quiet -f {} run --rm -T \\\n  \
           -e GIT_INDEX_FILE=\"${{index#\"$PWD\"/}}\" toolkeeper run {target}",
        shell_word(&compose.to_string_lossy())
    ))
}

/* ----------------------------- API ----------------------------- */

/// Write one script per `[hooks]` entry. Returns what was written.
pub fn install(
    project: &Project,
    manifest: &Path,
    root: &Path,
    image: bool,
) -> Result<String, String> {
    if project.hooks.is_empty() {
        return Err("the manifest has no [hooks]".to_owned());
    }
    let dir = hooks_dir(root)?;
    let body = body(project, manifest, root, image)?;
    let place = if image { " in the tools image" } else { "" };
    std::fs::create_dir_all(&dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    let mut report = String::new();
    for (name, tier) in &project.hooks {
        let path = dir.join(name);
        if path.symlink_metadata().is_ok() && !ours(&path) {
            return Err(format!(
                "{} exists and was not written by toolkeeper; remove it first",
                path.display()
            ));
        }
        let script =
            format!("#!/bin/sh\n{MARK} Runs the `{tier}` tier{place}.\n{body} --hook {name}\n");
        // The script is written beside its place and moved there whole: a
        // commit or another install that comes meanwhile reads the script
        // that was there or this one, and never a part of either.
        let new = dir.join(format!("{name}.{}", std::process::id()));
        std::fs::write(&new, script)
            .and_then(|()| std::fs::set_permissions(&new, std::fs::Permissions::from_mode(0o755)))
            .and_then(|()| std::fs::rename(&new, &path))
            .map_err(|e| format!("{}: {e}", path.display()))?;
        let _ = writeln!(report, "wrote {} (tier `{tier}`{place})", path.display());
    }
    Ok(report)
}

/// Remove the scripts `install` wrote, for every hook toolkeeper can write,
/// whatever the manifest's `[hooks]` holds now. Returns what was removed.
pub fn remove(root: &Path) -> Result<String, String> {
    let dir = hooks_dir(root)?;
    let mut report = String::new();
    for name in HOOKS {
        let path = dir.join(name);
        if ours(&path) {
            std::fs::remove_file(&path).map_err(|e| format!("{}: {e}", path.display()))?;
            let _ = writeln!(report, "removed {}", path.display());
        }
    }
    Ok(report)
}
