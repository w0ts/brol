//! The few messages of PC display that are needed here: protocol buffers with the length in front. Which number means what is the
//! interface of the program on the goggles (tinkerglass, `eyepiece-rpc.proto`, version 4). Only these numbers come from there.

const ID: u32 = 1;
const VIDEO: u32 = 50;
const PING: u32 = 51;
const FRAME: u32 = 58;
const CONFIGURE: u32 = 65;
const CONFIGURED: u32 = 66;

#[derive(Debug, PartialEq)]
pub enum Said {
    /// 0: ready.
    Configured(u64),
    /// This picture is on the panel.
    Shown(Shown),
    Other,
}

#[derive(Debug, Default, PartialEq)]
pub struct Shown {
    pub time: u64,
    pub decode_us: u64,
    /// Since the beginning.
    pub dropped: u64,
}

pub fn ping(time: u64) -> Vec<u8> {
    message(PING, &number(1, time))
}

/// H.264, one picture for both eyes, on the whole panel.
pub fn configure() -> Vec<u8> {
    message(CONFIGURE, &[])
}

pub fn video(time: u64, parameters: &[u8], picture: &[u8]) -> Vec<u8> {
    let key = !parameters.is_empty();
    let head = [number(1, time), number(3, key.into())].concat();
    message(
        VIDEO,
        &[head, bytes(4, &[parameters, picture].concat())].concat(),
    )
}

pub fn read(message: &[u8]) -> Said {
    let said = Fields(message).find_map(|field| match field {
        (CONFIGURED, Field::Bytes(inner)) => Some(Said::Configured(value(inner, 1))),
        (FRAME, Field::Bytes(inner)) => Some(Said::Shown(Shown {
            time: value(inner, 1),
            decode_us: value(inner, 4),
            dropped: value(inner, 7),
        })),
        _ => None,
    });
    said.unwrap_or(Said::Other)
}

/// Zero is left out, as everywhere in this format.
fn value(inner: &[u8], wanted: u32) -> u64 {
    let found = Fields(inner).find_map(|field| match field {
        (number, Field::Number(n)) if number == wanted => Some(n),
        _ => None,
    });
    found.unwrap_or(0)
}

fn message(kind: u32, inner: &[u8]) -> Vec<u8> {
    let all = [bytes(ID, b"1"), bytes(kind, inner)].concat();
    [&(all.len() as u32).to_be_bytes()[..], &all].concat()
}

fn varint(mut n: u64) -> Vec<u8> {
    let mut out = vec![];
    while n > 127 {
        out.push(n as u8 | 128);
        n >>= 7;
    }
    out.push(n as u8);
    out
}

fn number(field: u32, n: u64) -> Vec<u8> {
    match n {
        0 => vec![],
        _ => [varint(u64::from(field) << 3), varint(n)].concat(),
    }
}

fn bytes(field: u32, inner: &[u8]) -> Vec<u8> {
    let head = [
        varint(u64::from(field) << 3 | 2),
        varint(inner.len() as u64),
    ];
    [&head.concat(), inner].concat()
}

enum Field<'a> {
    Number(u64),
    Bytes(&'a [u8]),
}

/// Ends at the first one that is broken or of another kind.
struct Fields<'a>(&'a [u8]);

impl Fields<'_> {
    fn varint(&mut self) -> Option<u64> {
        let mut n = 0;
        for shift in (0..64).step_by(7) {
            let (first, rest) = self.0.split_first()?;
            self.0 = rest;
            n |= u64::from(first & 127) << shift;
            if *first < 128 {
                return Some(n);
            }
        }
        None
    }
}

impl<'a> Iterator for Fields<'a> {
    type Item = (u32, Field<'a>);

    fn next(&mut self) -> Option<Self::Item> {
        let head = self.varint()?;
        let field = u32::try_from(head >> 3).ok()?;
        match head & 7 {
            0 => Some((field, Field::Number(self.varint()?))),
            2 => {
                let long = usize::try_from(self.varint()?).ok()?;
                let inner = self.0.get(..long)?;
                self.0 = &self.0[long..];
                Some((field, Field::Bytes(inner)))
            }
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn as_the_goggles_program_reads_it() {
        // field 1 "1", then field 65 with nothing in it
        assert_eq!(configure(), b"\0\0\0\x06\x0a\x011\x8a\x04\0");
        let video = video(300, b"SP", b"pic");
        assert_eq!(
            video[4..],
            *b"\x0a\x011\x92\x03\x0c\x08\xac\x02\x18\x01\x22\x05SPpic"
        );
        assert!(!super::video(1, b"", b"pic")
            .windows(2)
            .any(|w| w == b"\x18\x01"));
    }

    #[test]
    fn what_the_goggles_say() {
        let of = |kind, inner: &[u8]| read(&message(kind, inner)[4..]);
        assert_eq!(of(CONFIGURED, &[]), Said::Configured(0));
        assert_eq!(of(CONFIGURED, &number(1, 3)), Said::Configured(3));
        let shown = [number(1, 9000), number(2, 5), number(4, 2700), number(7, 1)].concat();
        let wanted = Shown {
            time: 9000,
            decode_us: 2700,
            dropped: 1,
        };
        assert_eq!(of(FRAME, &shown), Said::Shown(wanted));
        assert_eq!(of(59, b"\x08\x04"), Said::Other);
        assert_eq!(read(b"\xff\xff"), Said::Other);
    }
}
