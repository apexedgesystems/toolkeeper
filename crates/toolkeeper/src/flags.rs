//! The flags a build asks for: what `toolkeeper flags <subject>` prints, one
//! function for each subject. The compiler is the project's and so is its
//! version: this reads no manifest and runs nothing, and every kind of build
//! is given the same flags.

use std::path::{Path, PathBuf};

/* ----------------------------- Constants ----------------------------- */

/// The names sanitizers go by, and the compiler's name for each.
const SHORT: [(&str, &str); 6] = [
    ("asan", "address"),
    ("tsan", "thread"),
    ("ubsan", "undefined"),
    ("msan", "memory"),
    ("lsan", "leak"),
    ("rtsan", "realtime"),
];

/* ----------------------------- Helpers ----------------------------- */

/// The flags for the sanitizers `words` name, each word one name or several
/// between commas: those GCC and Clang take, or with `rust` those of rustc.
/// None when no sanitizer is named, so a build can ask whether it has one or
/// not. The link takes the compile's flags: it adds the runtimes by them.
///
/// A name that is not a short one is the compiler's own, and the compiler
/// says which it has and which combine. The flags end the process at a
/// finding: `-fno-sanitize-recover` does it for undefined behaviour, the one
/// kind that is otherwise printed and passed over. Frame pointers keep the
/// stack in a report whole.
///
/// # Errors
/// A name that holds more than letters, digits, `-` and `_`: the flags are
/// read by a shell, which would take it for more than one word.
fn sanitizers(words: &[String], rust: bool) -> Result<Vec<String>, String> {
    let mut names = Vec::new();
    for name in words.iter().flat_map(|w| w.split(',')) {
        if name.is_empty() {
            continue;
        }
        if !name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        {
            return Err(format!("{name:?} is not the name of a sanitizer"));
        }
        let long = SHORT.iter().find(|(short, _)| *short == name);
        names.push(long.map_or(name, |(_, long)| long));
    }
    if names.is_empty() {
        return Ok(Vec::new());
    }
    let names = names.join(",");
    Ok(if rust {
        vec![
            format!("-Zsanitizer={names}"),
            "-Cforce-frame-pointers=yes".to_owned(),
        ]
    } else {
        vec![
            format!("-fsanitize={names}"),
            "-fno-sanitize-recover=all".to_owned(),
            "-fno-omit-frame-pointer".to_owned(),
        ]
    })
}

/// The flags that have Clang record which code ran, for its coverage tools:
/// the compile's, or with `link` the link's, which adds only the runtime
/// that writes the profile. Threads that count at once lose counts unless
/// each is atomic, and a lost one can make code that ran read as never run.
/// `mcdc` records modified condition/decision coverage as well.
///
/// With `profiles` a program compiled so writes its profile into that
/// directory, unless `LLVM_PROFILE_FILE` says where: one file for each
/// program, which runs of it at once and one after another add to, by the
/// runtime's `%m`. Without it each run writes `default.profraw` where it is
/// started, over the last one's.
fn coverage(link: bool, mcdc: bool, profiles: Option<&Path>) -> Result<Vec<String>, String> {
    if link {
        return Ok(vec!["-fprofile-instr-generate".to_owned()]);
    }
    let mut record = "-fprofile-instr-generate".to_owned();
    if let Some(dir) = profiles {
        let dir = std::path::absolute(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
        let dir = dir.to_str().filter(|d| !d.contains(['%', '\n']));
        let dir = dir.ok_or("--profiles: a path the runtime reads as written, so no % in it")?;
        record = format!("{record}={dir}/%m.profraw");
    }
    let more = ["-fcoverage-mapping", "-fprofile-update=atomic"];
    let flags = std::iter::once(record).chain(more.map(str::to_owned));
    Ok(flags
        .chain(mcdc.then(|| "-fcoverage-mcdc".to_owned()))
        .collect())
}

/* ----------------------------- API ----------------------------- */

/// What narrows the flags asked for: the link's in place of the compile's,
/// rustc's in place of a C or C++ compiler's, MC/DC recorded as well, the
/// directory the programs write their profiles into.
#[derive(Clone, Default)]
pub struct Kind {
    pub link: bool,
    pub rust: bool,
    pub mcdc: bool,
    pub profiles: Option<PathBuf>,
}

/// The flags `words` ask for, the first the subject and the rest its own.
///
/// # Errors
/// No subject, one there is not, or words or a kind the subject does not
/// take.
pub fn of(words: &[String], kind: &Kind) -> Result<Vec<String>, String> {
    let (subject, names) = words
        .split_first()
        .ok_or("flags needs a subject: sanitizers or coverage")?;
    match subject.as_str() {
        "sanitizers" if kind.mcdc || kind.profiles.is_some() => {
            Err("--mcdc and --profiles are for flags coverage".to_owned())
        }
        "sanitizers" => sanitizers(names, kind.rust),
        "coverage" if kind.rust => {
            Err("flags coverage gives Clang's; cargo-llvm-cov sets rustc's".to_owned())
        }
        "coverage" if !names.is_empty() => Err("flags coverage takes no name".to_owned()),
        "coverage" => coverage(kind.link, kind.mcdc, kind.profiles.as_deref()),
        other => Err(format!(
            "flags has no subject `{other}`; it has sanitizers and coverage"
        )),
    }
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{Kind, of};

    fn sanitizers(names: &[&str], rust: bool) -> Result<String, String> {
        let words = std::iter::once(&"sanitizers").chain(names);
        let words: Vec<String> = words.map(|&w| w.to_owned()).collect();
        let kind = Kind {
            rust,
            ..Kind::default()
        };
        of(&words, &kind).map(|flags| flags.join(" "))
    }

    /// @test Each short name is the sanitizer so called, another name goes
    /// on as written, and names stand in the order given whether between
    /// commas or as words.
    #[test]
    fn names_are_the_compilers_own_or_short() {
        let all = "-fsanitize=address,thread,undefined,memory,leak,realtime,vptr \
                   -fno-sanitize-recover=all -fno-omit-frame-pointer";
        let words = ["asan,tsan", "ubsan", "msan,lsan,rtsan", "vptr"];
        assert_eq!(sanitizers(&words, false).unwrap(), all);
        assert_eq!(
            sanitizers(&["asan"], true).unwrap(),
            "-Zsanitizer=address -Cforce-frame-pointers=yes"
        );
    }

    /// @test With no sanitizer named there are no flags, for either compiler.
    #[test]
    fn no_name_gives_no_flags() {
        for words in [&[][..], &[""], &[","]] {
            assert_eq!(sanitizers(words, false).unwrap(), "");
            assert_eq!(sanitizers(words, true).unwrap(), "");
        }
    }

    /// @test A name a shell would read as more than a word is refused.
    #[test]
    fn a_name_a_shell_reads_as_more_is_refused() {
        for name in ["address undefined", "address;ls", "$(ls)", "a\nb"] {
            assert!(sanitizers(&[name], false).is_err(), "{name:?}");
        }
    }

    /// @test No subject, and one there is not, are refused.
    #[test]
    fn a_subject_is_one_there_is() {
        assert!(of(&[], &Kind::default()).is_err());
        assert!(of(&["nosuch".to_owned()], &Kind::default()).is_err());
    }

    /// @test Coverage's flags are the compile's, with MC/DC when asked, and
    /// the link takes the one that adds the runtime. It takes no name and
    /// has none for rustc, and the sanitizers take no MC/DC. A directory
    /// for the profiles is the compile's to say, a file there for each
    /// program, and one the runtime would read a pattern in is refused.
    #[test]
    fn coverage_is_the_compiles_or_the_links() {
        let coverage =
            |kind: Kind| of(&["coverage".to_owned()], &kind).map(|flags| flags.join(" "));
        let compile = "-fprofile-instr-generate -fcoverage-mapping -fprofile-update=atomic";
        assert_eq!(coverage(Kind::default()).unwrap(), compile);
        let mcdc = Kind {
            mcdc: true,
            ..Kind::default()
        };
        assert_eq!(
            coverage(mcdc.clone()).unwrap(),
            format!("{compile} -fcoverage-mcdc")
        );
        let into = |dir: &str, link| Kind {
            link,
            profiles: Some(dir.into()),
            ..Kind::default()
        };
        assert_eq!(
            coverage(into("/b/profiles", false)).unwrap(),
            compile.replacen(' ', "=/b/profiles/%m.profraw ", 1)
        );
        assert_eq!(
            coverage(into("/b/profiles", true)).unwrap(),
            "-fprofile-instr-generate"
        );
        assert!(coverage(into("/b/100%", false)).is_err());
        assert!(of(&["sanitizers".to_owned()], &into("/b", false)).is_err());
        let link = Kind {
            link: true,
            mcdc: true,
            ..Kind::default()
        };
        assert_eq!(coverage(link).unwrap(), "-fprofile-instr-generate");
        let rust = Kind {
            rust: true,
            ..Kind::default()
        };
        assert!(coverage(rust).is_err());
        let named = ["coverage".to_owned(), "lines".to_owned()];
        assert!(of(&named, &Kind::default()).is_err());
        assert!(of(&["sanitizers".to_owned()], &mcdc).is_err());
    }
}
