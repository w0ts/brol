//! The pairing's messages: a kind, a length, a value. Longer values come in pieces of 255.

pub const METHOD: u8 = 0;
pub const IDENTIFIER: u8 = 1;
pub const SALT: u8 = 2;
pub const PUBLIC_KEY: u8 = 3;
pub const PROOF: u8 = 4;
pub const ENCRYPTED: u8 = 5;
pub const STATE: u8 = 6;
pub const ERROR: u8 = 7;
pub const SIGNATURE: u8 = 10;

const PIECE: usize = 255;

pub struct Tlv(Vec<(u8, Vec<u8>)>);

impl Tlv {
    /// `None`: cut off. The caller limits its length.
    pub fn read(mut from: &[u8]) -> Option<Self> {
        let mut all: Vec<(u8, Vec<u8>)> = vec![];
        let mut goes_on = false;
        while let [kind, long, rest @ ..] = from {
            let value = rest.get(..usize::from(*long))?;
            match all.last_mut() {
                Some((last, so_far)) if goes_on && last == kind => so_far.extend_from_slice(value),
                _ => all.push((*kind, value.to_vec())),
            }
            goes_on = value.len() == PIECE;
            from = &rest[value.len()..];
        }
        from.is_empty().then_some(Tlv(all))
    }

    pub fn get(&self, kind: u8) -> Option<&[u8]> {
        self.0
            .iter()
            .find(|(k, _)| *k == kind)
            .map(|(_, v)| v.as_slice())
    }

    pub fn byte(&self, kind: u8) -> Option<u8> {
        match self.get(kind) {
            Some([one]) => Some(*one),
            _ => None,
        }
    }
}

pub fn write(all: &[(u8, &[u8])]) -> Vec<u8> {
    let mut out = vec![];
    for (kind, value) in all {
        if value.is_empty() {
            out.extend_from_slice(&[*kind, 0]);
        }
        for piece in value.chunks(PIECE) {
            out.extend_from_slice(&[*kind, piece.len() as u8]);
            out.extend_from_slice(piece);
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn long_values_come_in_pieces() {
        let long = [9; 600];
        let all = write(&[(STATE, &[1]), (PUBLIC_KEY, &long), (PROOF, &[])]);
        let read = Tlv::read(&all).unwrap();
        assert_eq!(read.byte(STATE), Some(1));
        assert_eq!(read.get(PUBLIC_KEY), Some(&long[..]));
        assert_eq!(read.get(PROOF), Some(&[][..]));
        assert_eq!(read.byte(SALT), None);
    }

    #[test]
    fn a_message_that_is_cut_off_is_none() {
        assert!(Tlv::read(&[6]).is_none());
        assert!(Tlv::read(&[6, 2, 1]).is_none());
        assert!(Tlv::read(&[]).unwrap().get(STATE).is_none());
    }
}
