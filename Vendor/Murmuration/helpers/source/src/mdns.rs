//! The messages by which devices in a network find each other without a server (RFC 6762, 6763). Only what a question needs, and
//! reading the answers.

pub const PTR: u16 = 12;
pub const TXT: u16 = 16;
pub const A: u16 = 1;
pub const SRV: u16 = 33;
pub const ANY: u16 = 255;
pub const INTERNET: u16 = 1;
const LABEL_MAX: usize = 63;
pub const QUESTIONS_MAX: u16 = 32;
pub const RECORDS_MAX: u16 = 64;
const LABELS_MAX: usize = 32;

pub type Name = Vec<Vec<u8>>;

pub fn name(dotted: &str) -> Name {
    dotted.split('.').map(|l| l.as_bytes().to_vec()).collect()
}

pub fn same(a: &Name, b: &Name) -> bool {
    a.len() == b.len() && a.iter().zip(b).all(|(a, b)| a.eq_ignore_ascii_case(b))
}

pub fn write(name: &Name) -> Vec<u8> {
    let labels = name
        .iter()
        .flat_map(|l| [&[l.len() as u8], &l[..]].concat());
    labels.chain([0]).collect()
}

pub fn header(id: u16, flags: u16, questions: u16, answers: u16) -> Vec<u8> {
    [id, flags, questions, answers, 0, 0]
        .map(u16::to_be_bytes)
        .concat()
}

pub struct Reader<'a> {
    pub all: &'a [u8],
    pub at: usize,
}

impl Reader<'_> {
    fn byte(&mut self) -> Option<u8> {
        let byte = *self.all.get(self.at)?;
        self.at += 1;
        Some(byte)
    }

    pub fn short(&mut self) -> Option<u16> {
        Some(u16::from_be_bytes([self.byte()?, self.byte()?]))
    }

    /// The rest of a name may lie further in front. Only there: so it always ends.
    pub fn name(&mut self) -> Option<Name> {
        let mut labels = vec![];
        let mut back = None;
        let mut limit = self.at;
        loop {
            let long = usize::from(self.byte()?);
            match long {
                0 => break,
                1..=LABEL_MAX => {
                    labels.push(self.all.get(self.at..self.at + long)?.to_vec());
                    self.at += long;
                }
                0xc0.. => {
                    let to = (long & 0x3f) << 8 | usize::from(self.byte()?);
                    back = back.or(Some(self.at));
                    if to >= limit {
                        return None;
                    }
                    limit = to;
                    self.at = to;
                }
                _ => return None,
            }
            if labels.len() > LABELS_MAX {
                return None;
            }
        }
        self.at = back.unwrap_or(self.at);
        Some(labels)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(all: &[u8], at: usize) -> Option<(Name, usize)> {
        let mut reader = Reader { all, at };
        Some((reader.name()?, reader.at))
    }

    #[test]
    fn a_name_may_go_on_further_in_front() {
        let whole = write(&name("_kind.local"));
        assert_eq!(read(&whole, 0), Some((name("_kind.local"), whole.len())));
        let all = [&whole[..], b"\x03one\xc0\x00", &[0xc0, 6]].concat();
        let end = whole.len() + 6;
        assert_eq!(
            read(&all, whole.len()),
            Some((name("one._kind.local"), end))
        );
        assert_eq!(read(&all, end), Some((name("local"), end + 2)));
        assert!(same(&name("One.LOCAL"), &name("one.local")));
        assert!(!same(&name("one"), &name("one.local")));
    }

    #[test]
    fn one_that_never_ends_or_is_cut_off_is_none() {
        for bad in [
            &[0xc0, 0][..],
            &[1, b'a', 0xc0, 0],
            &[3, b'a'],
            &[0x40],
            &[],
        ] {
            assert_eq!(read(bad, 0), None, "{bad:?}");
        }
        let many = [&b"\x01a".repeat(LABELS_MAX + 1)[..], &[0]].concat();
        assert_eq!(read(&many, 0), None);
    }
}
