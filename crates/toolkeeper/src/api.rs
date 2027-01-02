//! What a project calls for each tool of the catalogue, as the executable
//! states it. The README and the bindings are held to it by the tests here.

use std::fmt::Write as _;

use crate::manifest::Tool;

/* ----------------------------- Constants ----------------------------- */

/// The name the flags a build asks for are listed under: they are the
/// project's own compiler's, which is no tool of a manifest.
const COMPILER: &str = "compiler";

/// The commands beside `run` and `command` that serve a tool: the tool, and
/// the command with its options as the README writes them.
const COMMANDS: [(&str, &str); 11] = [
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
        "clang-tidy [--cuda <dir> [--cuda-arch <n>]] [--on-finding <policy>] -- <source>... \
         [-- <args>]",
    ),
    ("ccache", "ccache --stats | --zero | --clear"),
    ("trivy", "sbom --output <file> [-- <args>]"),
    ("sccache", "sccache --stats | --zero"),
    (COMPILER, "flags sanitizers [<name>...] [--link] [--rust]"),
    (
        COMPILER,
        "flags coverage [--mcdc] [--link] [--profiles <dir>]",
    ),
];

/* ----------------------------- API ----------------------------- */

/// The commands a project calls for `name`, one of `tools` or the compiler:
/// a run of the tool to check and to fix, the commands of its own, and for a
/// tool a build calls the command that prints its command line. None for
/// another name.
pub fn calls(tools: &[Tool], name: &str) -> Vec<String> {
    let tool = tools.iter().find(|t| t.name == name);
    let mut calls = Vec::new();
    if tool.is_some_and(|t| t.check.is_some()) {
        calls.push(format!("toolkeeper run --tool {name}"));
    }
    if tool.is_some_and(|t| t.fix.is_some()) {
        calls.push(format!("toolkeeper run --tool {name} --fix"));
    }
    let own = COMMANDS.iter().filter(|(of, _)| *of == name);
    calls.extend(own.map(|(_, command)| format!("toolkeeper {command}")));
    // What a build puts into a command of its own.
    if tool.is_some_and(|t| t.build.is_some()) {
        calls.push(format!("toolkeeper command {name}"));
    }
    calls
}

/// The `calls` of each of `tools`, and then of the compiler, one a line, as
/// `tool<TAB>command`.
pub fn commands(tools: &[Tool]) -> String {
    let mut out = String::new();
    for name in tools.iter().map(|t| t.name.as_str()).chain([COMPILER]) {
        for call in calls(tools, name) {
            let _ = writeln!(out, "{name}\t{call}");
        }
    }
    out
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{COMMANDS, COMPILER, calls};
    use crate::manifest::Project;
    use std::collections::BTreeSet;

    /// The options of a compiler that the CMake module writes itself, by
    /// file: how the include directories, definitions, language standard and
    /// sysroot CMake holds for a target stand on a command line. CMake
    /// writes them for a compile of its own and has no form of them to hand
    /// on, and a Makefile has them in its flags already. None is a tool's.
    const IN_CMAKE: [(&str, &str); 4] = [
        ("ToolkeeperClangTidy.cmake", "--sysroot"),
        ("ToolkeeperClangTidy.cmake", "-D"),
        ("ToolkeeperClangTidy.cmake", "-I"),
        ("ToolkeeperClangTidy.cmake", "-std"),
    ];

    /// The options in the module that are no tool's: cargo's, which builds
    /// toolkeeper.
    const NOT_A_TOOLS: [(&str, &str); 4] = [
        ("Toolkeeper.cmake", "--locked"),
        ("Toolkeeper.cmake", "--manifest-path"),
        ("Toolkeeper.cmake", "--release"),
        ("Toolkeeper.cmake", "--target-dir"),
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
        // A command the text runs itself, or through one of the module's
        // helpers: the one that is given it, or the one named after it.
        let runs = |command: &&str| {
            ["}\" ", "_toolkeeper_call("]
                .iter()
                .any(|lead| text.contains(&format!("{lead}{command} ")))
                || text.contains(&format!("_toolkeeper_{command}("))
        };
        listed && (of.is_empty() || of.iter().any(runs))
    }

    /// @test The README's catalogue table names for each tool the commands
    /// the executable lists for it: `check` and `fix` for a run of the
    /// tool, and each other by its first word. Every tool has one. Each of
    /// those is a command of the executable that takes the options it is
    /// listed with, and the README gives it with the same ones.
    #[test]
    fn the_readme_names_the_commands_the_executable_lists() {
        let readme = include_str!("../../../README.md");
        let table = readme.split("\n### Catalogue\n").nth(1).unwrap();
        let tools = Project::catalogue().unwrap().tools;
        for name in tools.iter().map(|t| t.name.as_str()).chain([COMPILER]) {
            let mut listed: Vec<String> = calls(&tools, name)
                .iter()
                .map(|call| match call.strip_prefix("toolkeeper run --tool ") {
                    Some(run) if run.ends_with(" --fix") => "fix".to_owned(),
                    Some(_) => "check".to_owned(),
                    // A command by its name, with the word it takes first.
                    None => {
                        let words: Vec<&str> = call.split(' ').collect();
                        let named = ["command", "flags"].contains(&words[1]);
                        words[..if named { 3 } else { 2 }].join(" ")
                    }
                })
                .collect();
            // A command with several forms is named once.
            listed.dedup();
            let row = format!("| `{name}` ");
            let row = table.lines().find(|l| l.starts_with(&row));
            let row = row.unwrap_or_else(|| panic!("the README's Catalogue has no row for {name}"));
            let named: Vec<&str> = row.split('|').nth(2).unwrap().trim().split(", ").collect();
            let named: Vec<&str> = named
                .iter()
                .map(|call| call.trim_matches('`'))
                .filter(|call| !call.ends_with("()"))
                .collect();
            assert_eq!(
                named, listed,
                "{name}: the README's Catalogue row (left) is not what `list --catalogue` \
                 prints (right)"
            );
            assert!(!listed.is_empty(), "no command calls {name}");
        }
        // A bar inside a cell of the table is written with a backslash.
        let cells = readme.replace("\\|", "|");
        for (tool, command) in COMMANDS {
            assert!(
                calls(&tools, tool).contains(&format!("toolkeeper {command}")),
                "the catalogue has no tool {tool}, which `{command}` is listed for"
            );
            let name = command.split(' ').next().unwrap();
            assert!(
                crate::COMMANDS.contains(&name),
                "the executable has no command {name}"
            );
            for option in options(command) {
                let of = crate::commands_of(option);
                assert!(
                    of.contains(&name),
                    "{name} is listed with {option}, which it does not take"
                );
            }
            assert!(
                cells.contains(&format!("| `toolkeeper {command}`")),
                "no table of the README has a row for `toolkeeper {command}`"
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
        assert_eq!(
            found, IN_CMAKE,
            "the options the CMake files write (left) are not the known ones (right): have a \
             new one come from the executable, and take one that is gone off the list"
        );
    }
}
