//! Coverage figures, whichever tool measured them: the totals of an LCOV
//! file, which the coverage tools of most languages write, or of the JSON
//! summary llvm-cov writes, and the floors a project holds them to.

use std::fmt::Write as _;
use std::path::{Path, PathBuf};

use crate::build::{absolute, at};

/* ----------------------------- Constants ----------------------------- */

/// What is counted, under the names a floor gives it, which are those of
/// llvm-cov's summary; and the LCOV records that hold how many were found
/// and how many were hit, for what LCOV counts.
const METRICS: [(&str, Option<[&str; 2]>); 5] = [
    ("lines", Some(["LF", "LH"])),
    ("functions", Some(["FNF", "FNH"])),
    ("branches", Some(["BRF", "BRH"])),
    ("regions", None),
    ("mcdc", None),
];

/* ----------------------------- Types ----------------------------- */

/// The figures of each source file.
#[derive(Debug, Default)]
pub struct Figures(Vec<(PathBuf, Counts)>);

/// One count for each metric, in the order of `METRICS`.
type Counts = [Count; METRICS.len()];

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Count {
    found: u64,
    covered: u64,
}

/* ----------------------------- Helpers ----------------------------- */

impl Count {
    /// The share covered, cut to two decimals and never rounded up: what is
    /// under a floor does not read as the floor. A dash where nothing was
    /// counted.
    fn percent(self) -> String {
        if self.found == 0 {
            return "-".to_owned();
        }
        let hundredths = u128::from(self.covered) * 10_000 / u128::from(self.found);
        format!("{}.{:02}%", hundredths / 100, hundredths % 100)
    }
}

/// The sum of `files`.
fn sum<'a>(files: impl Iterator<Item = &'a Counts>) -> Counts {
    let mut total = Counts::default();
    for (all, one) in files.flat_map(|counts| counts.iter().enumerate()) {
        total[all].found += one.found;
        total[all].covered += one.covered;
    }
    total
}

/// The metric and the percentage of a floor written `<metric>=<percent>`.
fn floor(text: &str) -> Result<(usize, f64), String> {
    let parts = text.split_once('=').and_then(|(name, percent)| {
        let metric = METRICS.iter().position(|(known, _)| *known == name)?;
        let percent = percent.parse().ok()?;
        (0.0..=100.0)
            .contains(&percent)
            .then_some((metric, percent))
    });
    parts.ok_or_else(|| {
        let known: Vec<&str> = METRICS.iter().map(|(name, _)| *name).collect();
        format!(
            "--floor {text}: a floor is <metric>=<percent>, the metric one of {}",
            known.join(", ")
        )
    })
}

/* ----------------------------- API ----------------------------- */

impl Figures {
    /// The figures the file at `path` holds.
    pub fn read(path: &Path) -> Result<Self, String> {
        let text = std::fs::read_to_string(path).map_err(at(path))?;
        let figures = if text.trim_start().starts_with('{') {
            Self::of_json(&text)
        } else {
            Self::of_lcov(&text)
        };
        figures
            .filter(|figures| figures.total().iter().any(|count| count.found > 0))
            .ok_or_else(|| {
                format!(
                    "{}: no coverage figures; an LCOV file or llvm-cov's JSON summary holds them",
                    path.display()
                )
            })
    }

    fn of_json(text: &str) -> Option<Self> {
        let json: serde_json::Value = serde_json::from_str(text).ok()?;
        let files = json["data"][0]["files"].as_array()?.iter().map(|file| {
            let counts = METRICS.map(|(name, _)| {
                let number = |key: &str| file["summary"][name][key].as_u64().unwrap_or_default();
                Count {
                    found: number("count"),
                    covered: number("covered"),
                }
            });
            Some((file["filename"].as_str()?.into(), counts))
        });
        files.collect::<Option<_>>().map(Self)
    }

    /// `None` where a record that counts holds no number, or comes ahead of
    /// the source it is of.
    fn of_lcov(text: &str) -> Option<Self> {
        let mut files: Vec<(PathBuf, Counts)> = Vec::new();
        for (key, value) in text.lines().filter_map(|line| line.split_once(':')) {
            if key == "SF" {
                files.push((value.into(), Counts::default()));
            }
            for (metric, (_, records)) in METRICS.iter().enumerate() {
                let Some(at) = records.and_then(|r| r.iter().position(|record| *record == key))
                else {
                    continue;
                };
                let count = &mut files.last_mut()?.1[metric];
                *[&mut count.found, &mut count.covered][at] += value.trim().parse::<u64>().ok()?;
            }
        }
        Some(Self(files))
    }

    fn total(&self) -> Counts {
        sum(self.0.iter().map(|(_, counts)| counts))
    }

    /// Whether modified conditions were recorded.
    pub fn mcdc(&self) -> bool {
        self.total()[METRICS.len() - 1].found > 0
    }

    /// The figures of the file `name` as a Markdown section, each beside
    /// the floor `floors` gives it, and every floor that is not met. A floor
    /// under a metric the file counts nothing of is an error: a gate that
    /// checked nothing does not pass.
    pub fn check(&self, name: &str, floors: &[String]) -> Result<(String, Vec<String>), String> {
        let total = self.total();
        let mut floor_of = [None; METRICS.len()];
        for text in floors {
            let (metric, percent) = floor(text)?;
            let name = METRICS[metric].0;
            if floor_of[metric].replace(percent).is_some() {
                return Err(format!("--floor {text}: {name} has a floor already"));
            }
            if total[metric].found == 0 {
                return Err(format!(
                    "--floor {text}: the figures count no {name}, so there is nothing to check"
                ));
            }
        }
        let mut under = Vec::new();
        let mut rows = String::new();
        for (((metric, _), count), floor) in METRICS.iter().zip(total).zip(floor_of) {
            if count.found == 0 {
                continue;
            }
            let percent = count.percent();
            // Both sides are far below the 2^53 a float counts exactly to.
            #[allow(clippy::cast_precision_loss)]
            if let Some(floor) = floor
                && (count.covered as f64) * 100.0 < floor * (count.found as f64)
            {
                under.push(format!("{metric} {percent} is under the floor of {floor}%"));
            }
            let floor = floor.map_or("none".to_owned(), |floor| format!("{floor}%"));
            let Count { found, covered } = count;
            let _ = writeln!(
                rows,
                "| {metric} | {percent} | {covered} of {found} | {floor} |"
            );
        }
        let verdict = match (floors.is_empty(), under.is_empty()) {
            (true, _) => "no floor",
            (_, true) => "passed",
            _ => "under a floor",
        };
        let text = format!(
            "### toolkeeper: coverage of `{name}`: {verdict}\n\n\
             | Metric | Covered | Count | Floor |\n\
             | --- | --- | --- | --- |\n{rows}\n"
        );
        Ok((text, under))
    }

    /// The figures of each of `dirs` as a Markdown table, in the order of
    /// their names, which are taken from `root`. A file counts for the
    /// innermost directory that holds it, and one in none of them in a last
    /// row, so that the rows add up to the whole.
    pub fn by_directory(&self, dirs: &[PathBuf], root: &Path) -> Result<String, String> {
        let mut dirs = dirs
            .iter()
            .map(|dir| absolute(dir))
            .collect::<Result<Vec<_>, _>>()?;
        dirs.sort();
        dirs.dedup();
        // The rows are in the order of the names they show, wherever the
        // root is among the directories.
        let name = |dir: &PathBuf| match dir.strip_prefix(root).unwrap_or(dir).to_string_lossy() {
            name if name.is_empty() => ".".to_owned(),
            name => name.into_owned(),
        };
        dirs.sort_by_cached_key(&name);
        let mut rows = vec![Counts::default(); dirs.len() + 1];
        for (file, counts) in &self.0 {
            let file = absolute(file)?;
            let holds = dirs.iter().enumerate().filter(|(_, d)| file.starts_with(d));
            let inner = holds.max_by_key(|(_, d)| d.components().count());
            let row = &mut rows[inner.map_or(dirs.len(), |(at, _)| at)];
            *row = sum([&*row, counts].into_iter());
        }
        let mut text = "| Directory |".to_owned();
        for (metric, _) in METRICS {
            let _ = write!(text, " {metric} |");
        }
        text.push_str("\n| --- | --- | --- | --- | --- | --- |\n");
        let named = dirs.iter().map(|dir| format!("`{}`", name(dir)));
        for (name, counts) in named.chain(["other files".to_owned()]).zip(rows) {
            if name == "other files" && counts == Counts::default() {
                continue;
            }
            let _ = write!(text, "| {name} |");
            for count in counts {
                let _ = write!(text, " {} |", count.percent());
            }
            text.push('\n');
        }
        text.push('\n');
        Ok(text)
    }
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{Count, Counts, Figures};
    use std::path::{Path, PathBuf};

    /// @test A share just under a whole number is not rounded up to it, and
    /// does not meet it as a floor; the share itself does.
    #[test]
    fn a_share_under_a_floor_neither_reads_nor_passes_as_it() {
        let mut counts = Counts::default();
        counts[0] = Count {
            found: 100_000,
            covered: 57_999,
        };
        let figures = Figures(vec![("a".into(), counts)]);
        let text = figures.check("f", &[]).unwrap().0;
        assert!(text.contains("| lines | 57.99% |"), "{text}");
        let under = |floor: &str| figures.check("f", &[floor.to_owned()]).unwrap().1;
        assert_eq!(
            under("lines=58"),
            ["lines 57.99% is under the floor of 58%"]
        );
        assert!(under("lines=57.999").is_empty());
    }

    /// @test The sources of an LCOV file are summed, and a count that is no
    /// number is refused rather than read as none.
    #[test]
    fn an_lcov_file_is_summed_over_its_sources() {
        let text = "TN:\nSF:a\nLF:4\nLH:1\nend_of_record\nSF:b\nBRF:2\nBRH:1\nLF:6\nLH:6\n";
        let [lines, functions, branches, ..] = Figures::of_lcov(text).unwrap().total();
        assert_eq!((lines.covered, lines.found), (7, 10));
        assert_eq!((branches.covered, branches.found), (1, 2));
        assert_eq!(functions, Count::default());
        assert!(Figures::of_lcov("SF:a\nLF:many\n").is_none());
    }

    /// @test A file counts for the innermost directory that holds it, by
    /// whole names and not by how they begin, and one in none of them in
    /// the last row. A directory without a file has a row too.
    #[test]
    fn a_file_counts_for_the_innermost_directory() {
        let text = "SF:/p/a/x\nLF:4\nLH:1\nSF:/p/a/b/y\nLF:2\nLH:2\nSF:/p/ab/z\nLF:1\nLH:0\n";
        let figures = Figures::of_lcov(text).unwrap();
        let dirs = ["/p/a/b", "/p/a", "/p/none"].map(PathBuf::from);
        let table = figures.by_directory(&dirs, Path::new("/p")).unwrap();
        let rows: Vec<&str> = table.lines().skip(2).collect();
        assert_eq!(
            rows,
            [
                "| `a` | 25.00% | - | - | - | - |",
                "| `a/b` | 100.00% | - | - | - | - |",
                "| `none` | - | - | - | - | - |",
                "| other files | 0.00% | - | - | - | - |",
                ""
            ]
        );
    }
}
