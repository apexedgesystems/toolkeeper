//! What a project calls for each tool of the catalogue, as the executable
//! states it. The README and the bindings are held to it by the tests here.

use std::fmt::Write as _;

use crate::manifest::Tool;

/* ----------------------------- Constants ----------------------------- */

/// The commands beside `run` that call a tool: the tool, and the command
/// with its options as the README writes them.
const COMMANDS: [(&str, &str); 9] = [
    (
        "upx",
        "upx --input <file> [--output <file>] [--unpack | --test | --allow-unpacked] [-- <args>]",
    ),
    (
        "doxygen",
        "doxygen --output <dir> [--input <path>]... [--per <name>]... [--warnings-as-errors] [--jobs <n>] [-- <KEY=value>...]",
    ),
    (
        "llvm-cov",
        "coverage --profiles <dir> --output <dir> [--ignore <regex>] \
         [--floor <metric=percent>]... [--group <dir>]... [--summary <file>] -- <object>...",
    ),
    (
        "llvm-cov",
        "coverage --input <file> [--floor <metric=percent>]... [--group <dir>]... \
         [--summary <file>]",
    ),
    ("llvm-cov", "coverage --clean --profiles <dir>"),
    (
        "clang-tidy",
        "clang-tidy [--cuda <dir> [--cuda-arch <n>]] [--allow-findings] -- <source>... \
         [-- <args>]",
    ),
    ("ccache", "ccache --stats | --zero | --clear"),
    ("trivy", "sbom --output <file> [-- <args>]"),
    ("sccache", "sccache --stats | --zero"),
];

/* ----------------------------- API ----------------------------- */

/// The commands a project calls for each of `tools`, one a line, as
/// `tool<TAB>command`: a run of the tool to check and to fix, the commands
/// of its own, and for a tool a build calls the command that prints its
/// command line. A tool with none has `-` in their place.
pub fn commands(tools: &[Tool]) -> String {
    let mut out = String::new();
    for tool in tools {
        let name = &tool.name;
        let mut calls = Vec::new();
        if tool.check.is_some() {
            calls.push(format!("toolkeeper run --tool {name}"));
        }
        if tool.fix.is_some() {
            calls.push(format!("toolkeeper run --tool {name} --fix"));
        }
        let own = COMMANDS.iter().filter(|(of, _)| of == name);
        calls.extend(own.map(|(_, command)| format!("toolkeeper {command}")));
        // What a build puts into a command of its own.
        if tool.build.is_some() {
            calls.push(format!("toolkeeper command {name}"));
        }
        if calls.is_empty() {
            calls.push("-".to_owned());
        }
        for call in calls {
            let _ = writeln!(out, "{name}\t{call}");
        }
    }
    out
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{COMMANDS, commands};
    use crate::manifest::Project;
    use std::collections::BTreeSet;

    /// The tools the executable has no command for: known gaps, one line
    /// each. The line goes when the tool has its command.
    const NO_COMMAND: [&str; 0] = [];

    /// The options of a tool or a compiler that the CMake module writes
    /// itself: known gaps, by file. A word goes when the function takes it
    /// from the executable.
    const IN_CMAKE: [(&str, &str); 5] = [
        ("ToolkeeperClangTidy.cmake", "--sysroot"),
        ("ToolkeeperClangTidy.cmake", "-D"),
        ("ToolkeeperClangTidy.cmake", "-I"),
        ("ToolkeeperClangTidy.cmake", "-isystem"),
        ("ToolkeeperClangTidy.cmake", "-std"),
    ];

    /// The options in the module that are no tool's: cargo's, which builds
    /// toolkeeper, the shell's and CMake's own.
    const NOT_A_TOOLS: [(&str, &str); 6] = [
        ("Toolkeeper.cmake", "--locked"),
        ("Toolkeeper.cmake", "--manifest-path"),
        ("Toolkeeper.cmake", "--release"),
        ("Toolkeeper.cmake", "--target-dir"),
        ("ToolkeeperClangTidy.cmake", "-c"),
        ("ToolkeeperDoxygen.cmake", "-E"),
    ];

    /// The options written in the CMake `text`, outside its comments: each
    /// word of one or two dashes and a letter, up to a character no option's
    /// name holds.
    fn options(text: &str) -> BTreeSet<&str> {
        let mut found = BTreeSet::new();
        for line in text.lines().filter(|l| !l.trim_start().starts_with('#')) {
            let name = |c: char| c.is_ascii_alphanumeric() || "-_".contains(c);
            let mut before = ' ';
            let mut rest = line;
            while let Some(c) = rest.chars().next() {
                let end = rest.find(|c| !name(c)).unwrap_or(rest.len());
                let word = &rest[..end];
                let letter = word.trim_start_matches('-');
                let dashes = word.len() - letter.len();
                // A dash after a name, a path or a variable is part of that.
                let begins = !(before.is_ascii_alphanumeric() || "}/.".contains(before));
                if begins
                    && matches!(dashes, 1 | 2)
                    && letter.starts_with(|c: char| c.is_ascii_alphabetic())
                {
                    found.insert(word);
                }
                let step = end.max(c.len_utf8());
                before = rest[..step].chars().next_back().unwrap_or(' ');
                rest = &rest[step..];
            }
        }
        found
    }

    /// Whether `option` is toolkeeper's own in the CMake `text`: one the
    /// usage lists, of every command or of one the text runs.
    fn own(option: &str, text: &str) -> bool {
        let listed = crate::USAGE
            .lines()
            .any(|l| l.split_whitespace().next() == Some(option));
        let of = crate::commands_of(option);
        // A command the text runs itself, or through the module's helper
        // that is named after it.
        let runs = |command: &&str| {
            text.contains(&format!("}}\" {command} "))
                || text.contains(&format!("_toolkeeper_{command}("))
        };
        listed && (of.is_empty() || of.iter().any(runs))
    }

    /// @test The README's catalogue table names for each tool the commands
    /// the executable lists for it: `check` and `fix` for a run of the
    /// tool, and each other by its first word. Each of those is a command
    /// of the executable, and the README gives it with the same options.
    #[test]
    fn the_readme_names_the_commands_the_executable_lists() {
        let readme = include_str!("../../../README.md");
        let table = readme.split("\n### Catalogue\n").nth(1).unwrap();
        let listing = commands(&Project::catalogue().unwrap().tools);
        let mut none = Vec::new();
        for tool in Project::catalogue().unwrap().tools {
            let name = &tool.name;
            let mut listed: Vec<String> = listing
                .lines()
                .filter_map(|l| l.strip_prefix(&format!("{name}\t")))
                .filter(|call| *call != "-")
                .map(|call| match call.strip_prefix("toolkeeper run --tool ") {
                    Some(run) if run.ends_with(" --fix") => "fix".to_owned(),
                    Some(_) => "check".to_owned(),
                    // A command by its name, and `command` with its tool.
                    None => {
                        let words = if call.starts_with("toolkeeper command ") {
                            3
                        } else {
                            2
                        };
                        call.split(' ').take(words).collect::<Vec<_>>().join(" ")
                    }
                })
                .collect();
            // A command with several forms is named once.
            listed.dedup();
            let row = format!("| `{name}` ");
            let row = table.lines().find(|l| l.starts_with(&row)).unwrap();
            let named: Vec<&str> = row.split('|').nth(2).unwrap().trim().split(", ").collect();
            let named: Vec<&str> = named
                .iter()
                .map(|call| call.trim_matches('`'))
                .filter(|call| !call.ends_with("()"))
                .collect();
            assert_eq!(named, listed, "{name}");
            if listed.is_empty() {
                none.push(name.clone());
            }
        }
        assert_eq!(none, NO_COMMAND);
        // A bar inside a cell of the table is written with a backslash.
        let cells = readme.replace("\\|", "|");
        for (tool, command) in COMMANDS {
            assert!(listing.contains(&format!("{tool}\ttoolkeeper {command}\n")));
            assert!(crate::COMMANDS.contains(&command.split(' ').next().unwrap()));
            assert!(
                cells.contains(&format!("| `toolkeeper {command}`")),
                "{command}"
            );
        }
    }

    /// @test The CMake module writes no option of a tool's or a compiler's
    /// but the known ones, and each of the known ones is still there.
    #[test]
    fn the_cmake_module_takes_a_tools_options_from_the_executable() {
        let mut found = Vec::new();
        for (file, text) in crate::emit::MODULE {
            for option in options(text) {
                if !own(option, text) && !NOT_A_TOOLS.contains(&(file, option)) {
                    found.push((file, option));
                }
            }
        }
        found.sort_unstable();
        assert_eq!(found, IN_CMAKE);
    }
}
