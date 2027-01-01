//! The coverage maps of many programs and libraries as one object.
//!
//! Every program that includes an inline function without calling it holds
//! an empty map of it. Within one object llvm-cov lets the map of a program
//! that does call it take that one's place. Over several objects the first
//! it reads stands, so code that ran is reported as never run, and the
//! figures change with the order the objects are named in.

/* ----------------------------- Constants ----------------------------- */

/// The sections Clang keeps the maps and the names of their functions in.
/// Each is a row of records that begin at a multiple of eight bytes, so the
/// sections of two files one after the other, padded to it, are one section.
const SECTIONS: [&str; 3] = ["__llvm_covmap", "__llvm_covfun", "__llvm_prf_names"];

/// The sizes of a 64-bit ELF file's header and of one section header.
const HEADER: usize = 64;
const ENTRY: usize = 64;

/* ----------------------------- Types ----------------------------- */

/// The maps taken out of the objects so far.
#[derive(Default)]
pub struct Maps {
    /// The processor, as the first object's header gives it.
    machine: [u8; 2],
    sections: [Vec<u8>; SECTIONS.len()],
}

/* ----------------------------- Helpers ----------------------------- */

/// The number of `N` bytes, the least first, that `at` holds.
fn number<const N: usize>(file: &[u8], at: usize) -> Option<usize> {
    let bytes = file.get(at..at.checked_add(N)?)?;
    let number = bytes.iter().rev().fold(0, |n, b| (n << 8) | u64::from(*b));
    usize::try_from(number).ok()
}

/// The name and the bytes of each section of a 64-bit little-endian ELF
/// file, or `None` for a file of another kind.
fn sections(file: &[u8]) -> Option<Vec<(&[u8], &[u8])>> {
    if !file.starts_with(b"\x7fELF\x02\x01") {
        return None;
    }
    let table = number::<8>(file, 40)?;
    let count = number::<2>(file, 60)?;
    let content = |index: usize| {
        let at = table.checked_add(index.checked_mul(ENTRY)?)?;
        let entry = file.get(at..at.checked_add(ENTRY)?)?;
        let (start, size) = (number::<8>(entry, 24)?, number::<8>(entry, 32)?);
        // A section of this type takes up no bytes of the file.
        let bytes: &[u8] = match number::<4>(entry, 4)? {
            8 => &[],
            _ => file.get(start..start.checked_add(size)?)?,
        };
        Some((number::<4>(entry, 0)?, bytes))
    };
    let (_, names) = content(number::<2>(file, 62)?)?;
    (0..count)
        .map(|index| {
            let (name, bytes) = content(index)?;
            let name = names.get(name..)?.split(|b| *b == 0).next()?;
            Some((name, bytes))
        })
        .collect()
}

/* ----------------------------- API ----------------------------- */

impl Maps {
    /// Take the maps out of an object's bytes. `false` where there are none
    /// this reads: llvm-cov is then given the object itself.
    pub fn take(&mut self, file: &[u8]) -> bool {
        let found = sections(file).unwrap_or_default();
        let holds = |name: &str| found.iter().any(|(n, _)| *n == name.as_bytes());
        if !SECTIONS.iter().all(|name| holds(name)) {
            return false;
        }
        if self.is_empty() {
            self.machine.copy_from_slice(&file[18..20]);
        }
        for (name, all) in SECTIONS.iter().zip(&mut self.sections) {
            for (_, bytes) in found.iter().filter(|(n, _)| *n == name.as_bytes()) {
                all.extend_from_slice(bytes);
                all.resize(all.len().next_multiple_of(8), 0);
            }
        }
        true
    }

    /// Whether no object held a map.
    pub fn is_empty(&self) -> bool {
        self.sections.iter().all(Vec::is_empty)
    }

    /// The maps as an ELF object of these sections and nothing else.
    pub fn object(&self) -> Vec<u8> {
        let long = |n: usize| (n as u64).to_le_bytes();
        // The names: an empty one, the sections' own, and the one of the
        // section that holds them.
        let mut names = vec![0];
        let mut body = Vec::new();
        let mut entries = vec![0; ENTRY];
        let mut add = |names: &mut Vec<u8>, name: &str, kind: u8, bytes: Option<&[u8]>| {
            let at = u32::try_from(names.len()).unwrap_or_default();
            names.extend_from_slice(name.as_bytes());
            names.push(0);
            let bytes = bytes.unwrap_or(names);
            entries.extend_from_slice(&at.to_le_bytes());
            entries.extend_from_slice(&[kind, 0, 0, 0]);
            // No flags and no address; where the bytes are and how many;
            // no link; the alignment; no entries of one size.
            for n in [0, 0, HEADER + body.len(), bytes.len(), 0, 8, 0] {
                entries.extend_from_slice(&long(n));
            }
            body.extend_from_slice(bytes);
            body.resize(body.len().next_multiple_of(8), 0);
        };
        for (name, bytes) in SECTIONS.iter().zip(&self.sections) {
            add(&mut names, name, 1, Some(bytes));
        }
        add(&mut names, ".shstrtab", 3, None);
        // 64-bit, little-endian, version 1; a relocatable file.
        let mut file = b"\x7fELF\x02\x01\x01\0\0\0\0\0\0\0\0\0\x01\0".to_vec();
        file.extend_from_slice(&self.machine);
        file.extend_from_slice(&[1, 0, 0, 0]);
        for n in [0, 0, HEADER + body.len()] {
            file.extend_from_slice(&long(n));
        }
        // No flags; the header's size; no program headers; the size of a
        // section header, how many there are, and which holds the names.
        file.extend_from_slice(&[0, 0, 0, 0, 64, 0, 0, 0, 0, 0, 64, 0, 5, 0, 4, 0]);
        file.extend_from_slice(&body);
        file.extend_from_slice(&entries);
        file
    }
}

/* ----------------------------- Tests ----------------------------- */

#[cfg(test)]
mod tests {
    use super::{Maps, SECTIONS, sections};

    /// @test The maps of two objects become one object of the same kind,
    /// each section theirs in order and padded to a multiple of eight. A
    /// file that is no object, or is cut short, has none to take.
    #[test]
    fn the_maps_of_two_objects_are_one_object() {
        let object = |text: &str| {
            let mut maps = Maps {
                machine: [62, 0],
                ..Maps::default()
            };
            maps.sections = SECTIONS.map(|_| text.as_bytes().to_vec());
            maps.object()
        };
        let mut maps = Maps::default();
        assert!(maps.take(&object("first")));
        assert!(maps.take(&object("the second")));
        let whole = object("one");
        for end in 0..whole.len() {
            assert!(!maps.take(&whole[..end]), "{end}");
        }
        let file = maps.object();
        assert_eq!(file[18..20], [62, 0]);
        let found = sections(&file).unwrap();
        let names: Vec<&[u8]> = found.iter().map(|(name, _)| *name).collect();
        let [map, function, name] = SECTIONS.map(str::as_bytes);
        assert_eq!(names, [b"", map, function, name, b".shstrtab"]);
        for (_, bytes) in &found[1..4] {
            assert_eq!(*bytes, b"first\0\0\0the second\0\0\0\0\0\0");
        }
    }
}
