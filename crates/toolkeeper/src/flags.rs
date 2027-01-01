//! The flags a build asks for: what `toolkeeper flags <subject>` prints, one
//! function for each subject. The compiler is the project's and so is its
//! version: this reads no manifest and runs nothing, and every kind of build
//! is given the same flags.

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

/* ----------------------------- API ----------------------------- */

/// The flags `words` ask for, the first the subject and the rest its own.
///
/// # Errors
/// No subject, one there is not, or words the subject does not take.
pub fn of(words: &[String], rust: bool) -> Result<Vec<String>, String> {
    let (subject, names) = words
        .split_first()
        .ok_or("flags needs a subject: sanitizers")?;
    match subject.as_str() {
        "sanitizers" => sanitizers(names, rust),
        other => Err(format!("flags has no subject `{other}`; it has sanitizers")),
    }
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::of;

    fn sanitizers(names: &[&str], rust: bool) -> Result<String, String> {
        let words = std::iter::once(&"sanitizers").chain(names);
        let words: Vec<String> = words.map(|&w| w.to_owned()).collect();
        of(&words, rust).map(|flags| flags.join(" "))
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
        assert!(of(&[], false).is_err());
        assert!(of(&["nosuch".to_owned()], false).is_err());
    }
}
