//! What a run produced, and the two files it can be written to: a JSON
//! report for a program to read and a Markdown summary for a person.

use std::fmt::Write as _;

/* ----------------------------- Constants ----------------------------- */

/// The most of one tool's output a report keeps, in bytes.
const OUTPUT_LIMIT: usize = 256 * 1024;

/// The lines of a failing tool's output the Markdown summary shows.
const SUMMARY_LINES: usize = 40;

/* ----------------------------- Types ----------------------------- */

/// One tool's part of a run.
pub struct Entry {
    pub name: String,
    /// `pass`, `findings`, `reported`, `unusable` or `skipped`.
    pub result: &'static str,
    /// Why a tool was unusable or skipped.
    pub reason: Option<String>,
    pub files: usize,
    pub secs: f64,
    /// What the tool printed, when it was captured.
    pub output: String,
}

/// A whole run.
pub struct Report {
    /// The process exit code: 0 clean, 1 findings, 2 a tool could not run,
    /// output could not be delivered or the run stopped.
    pub code: u8,
    pub secs: f64,
    pub entries: Vec<Entry>,
    /// Why the run's own output, on the terminal or in the summary file,
    /// could not be delivered, when it could not, or why the run stopped:
    /// the first reason. The tools' results stand as they were.
    pub lost: Option<String>,
}

/// What was asked for, recorded beside the results.
pub struct Request<'a> {
    pub manifest: &'a str,
    pub root: &'a str,
    pub tier: Option<&'a str>,
    pub staged: bool,
    pub fix: bool,
}

/* ----------------------------- Helpers ----------------------------- */

/// `text` as a JSON string, quotes included.
fn json_string(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 2);
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if u32::from(c) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", u32::from(c));
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// `text` cut to at most `limit` bytes at a character boundary, and whether
/// anything was cut.
fn limited(text: &str, limit: usize) -> (&str, bool) {
    if text.len() <= limit {
        return (text, false);
    }
    let mut end = limit;
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    (&text[..end], true)
}

/* ----------------------------- API ----------------------------- */

impl Report {
    /// The report as JSON. `schema` changes when a field's meaning does.
    pub fn json(&self, request: &Request) -> String {
        let tier = request.tier.map_or("null".to_owned(), json_string);
        let lost = self.lost.as_deref().map_or("null".to_owned(), json_string);
        let mut out = format!(
            "{{\n  \"schema\": 1,\n  \"toolkeeper\": {},\n  \"manifest\": {},\n  \"root\": {},\n  \
             \"tier\": {tier},\n  \"staged\": {},\n  \"fix\": {},\n  \"exit_code\": {},\n  \
             \"output_error\": {lost},\n  \"seconds\": {:.3},\n  \"tools\": [",
            json_string(env!("CARGO_PKG_VERSION")),
            json_string(request.manifest),
            json_string(request.root),
            request.staged,
            request.fix,
            self.code,
            self.secs
        );
        for (i, e) in self.entries.iter().enumerate() {
            let (output, cut) = limited(&e.output, OUTPUT_LIMIT);
            let reason = e.reason.as_deref().map_or("null".to_owned(), json_string);
            let _ = write!(
                out,
                "{}\n    {{\"name\": {}, \"result\": {}, \"reason\": {reason}, \"files\": {}, \
                 \"seconds\": {:.3}, \"output\": {}, \"output_truncated\": {cut}}}",
                if i == 0 { "" } else { "," },
                json_string(&e.name),
                json_string(e.result),
                e.files,
                e.secs,
                json_string(output)
            );
        }
        out.push_str("\n  ]\n}\n");
        out
    }

    /// A Markdown section: one table row per tool, then the output of each
    /// tool that failed the run.
    pub fn markdown(&self, request: &Request) -> String {
        let what = request
            .tier
            .map_or("selected tools".to_owned(), |t| format!("tier `{t}`"));
        let verdict = match (&self.lost, self.code) {
            (Some(why), _) => why,
            (None, 0) => "passed",
            (None, 1) => "findings",
            _ => "a tool could not run",
        };
        let mut out = format!(
            "### toolkeeper: {what}: {verdict}\n\n\
             | Tool | Result | Files | Seconds |\n\
             | --- | --- | --- | --- |\n"
        );
        for e in &self.entries {
            // A reason may name an executable or a path as the manifest or
            // the system gives it; a bar or a line break in it would end
            // the cell or the row.
            let result = match &e.reason {
                Some(why) => format!(
                    "{}: {}",
                    e.result,
                    why.replace('|', "\\|").replace(['\n', '\r'], " ")
                ),
                None => e.result.to_owned(),
            };
            let _ = writeln!(
                out,
                "| {} | {result} | {} | {:.2} |",
                e.name.replace('|', "\\|"),
                e.files,
                e.secs
            );
        }
        for e in self.entries.iter().filter(|e| e.result == "findings") {
            let lines: Vec<&str> = e.output.lines().collect();
            if lines.is_empty() {
                continue;
            }
            let shown = lines.len().min(SUMMARY_LINES);
            // The fence is longer than any run of backticks in what it
            // holds, so nothing a tool prints closes the block.
            let runs = lines[..shown].iter().flat_map(|l| l.split(|c| c != '`'));
            let fence = "`".repeat(runs.map(str::len).max().unwrap_or(0).max(3) + 1);
            let _ = write!(out, "\n**{}**\n\n{fence}text\n", e.name);
            for line in &lines[..shown] {
                out.push_str(limited(line, OUTPUT_LIMIT / SUMMARY_LINES).0);
                out.push('\n');
            }
            out.push_str(&fence);
            out.push('\n');
            if shown < lines.len() {
                let _ = writeln!(out, "\n{} more lines in the log.", lines.len() - shown);
            }
        }
        out.push('\n');
        out
    }
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{Entry, Report, Request, json_string, limited};

    /// @test A JSON string escapes quotes, backslashes and control characters.
    #[test]
    fn a_json_string_escapes_quotes_backslashes_and_control_characters() {
        assert_eq!(
            json_string("a\"b\\c\n\t\u{1}\u{e9}"),
            "\"a\\\"b\\\\c\\n\\t\\u0001\u{e9}\""
        );
    }

    /// @test Output over the limit is cut at a character boundary.
    #[test]
    fn output_is_cut_at_a_character_boundary() {
        assert_eq!(limited("abc", 10), ("abc", false));
        assert_eq!(limited("a\u{e9}", 2), ("a", true));
    }

    /// @test The Markdown summary carries the tier, each tool and its output.
    #[test]
    fn a_summary_names_the_tier_each_tool_and_its_output() {
        let report = Report {
            code: 1,
            secs: 1.5,
            entries: vec![Entry {
                name: "shfmt".to_owned(),
                result: "findings",
                reason: None,
                files: 2,
                secs: 0.25,
                output: "a.sh: bad\n".to_owned(),
            }],
            lost: None,
        };
        let request = Request {
            manifest: "toolkeeper.toml",
            root: "/p",
            tier: Some("gate"),
            staged: false,
            fix: false,
        };
        let md = report.markdown(&request);
        assert!(md.contains("tier `gate`: findings"));
        assert!(md.contains("| shfmt | findings | 2 | 0.25 |"));
        assert!(md.contains("\n````text\na.sh: bad\n````\n"));
    }

    /// @test Output that holds a code fence stays inside the summary's own.
    #[test]
    fn a_fence_in_a_tools_output_does_not_close_the_summarys() {
        let report = Report {
            code: 1,
            secs: 0.0,
            entries: vec![Entry {
                name: "lint".to_owned(),
                result: "findings",
                reason: None,
                files: 0,
                secs: 0.0,
                output: "a\r`````\n# no heading\n".to_owned(),
            }],
            lost: None,
        };
        let request = Request {
            manifest: "toolkeeper.toml",
            root: "/p",
            tier: None,
            staged: false,
            fix: false,
        };
        let md = report.markdown(&request);
        assert!(md.contains("\n``````text\na\r`````\n# no heading\n``````\n"));
    }
}
