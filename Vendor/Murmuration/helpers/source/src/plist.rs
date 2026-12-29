//! Apple's binary property lists, as far as the pairing and the setup use them. What comes from outside may refer to itself
//! or to one long text many times: what a list may grow to is limited.

const MAGIC: &[u8] = b"bplist00";
const TRAILER: usize = 32;
const DEPTH_MAX: u32 = 16;
/// Bytes and values of a list that was read, all copies counted.
const GROWS_TO: usize = 1 << 20;
const COST_OF_VALUE: usize = 64;

#[derive(Clone, Debug, PartialEq)]
pub enum Value {
    Bool(bool),
    /// 64 bits, with or without a sign.
    Int(i128),
    Real(f64),
    Text(String),
    Data(Vec<u8>),
    List(Vec<Value>),
    Dict(Vec<(String, Value)>),
    /// A date, or something else that nobody here asks for.
    Other,
}

impl Value {
    pub fn get(&self, key: &str) -> Option<&Value> {
        match self {
            Value::Dict(all) => all.iter().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }
    pub fn int(&self) -> Option<i128> {
        match self {
            Value::Int(n) => Some(*n),
            _ => None,
        }
    }
    pub fn list(&self) -> Option<&[Value]> {
        match self {
            Value::List(all) => Some(all),
            _ => None,
        }
    }
}

pub fn dict<const N: usize>(all: [(&str, Value); N]) -> Value {
    Value::Dict(all.into_iter().map(|(k, v)| (k.into(), v)).collect())
}

pub fn text(t: &str) -> Value {
    Value::Text(t.into())
}

pub fn int(n: impl Into<i128>) -> Value {
    Value::Int(n.into())
}

/// `None`: not a whole and sensible list.
pub fn read(all: &[u8]) -> Option<Value> {
    let body = all.len().checked_sub(TRAILER)?;
    if !all.starts_with(MAGIC) || body < MAGIC.len() {
        return None;
    }
    let trailer = &all[body..];
    let count = usize::try_from(number(&trailer[8..16])?).ok()?;
    let top = usize::try_from(number(&trailer[16..24])?).ok()?;
    let table = usize::try_from(number(&trailer[24..32])?).ok()?;
    let offset_size = usize::from(trailer[6]);
    let ref_size = usize::from(trailer[7]);
    if !(1..=8).contains(&offset_size) || !(1..=8).contains(&ref_size) {
        return None;
    }
    let end = table.checked_add(count.checked_mul(offset_size)?)?;
    let mut reader = Reader {
        body: &all[..body],
        offsets: all[..body].get(table..end)?,
        offset_size,
        ref_size,
        left: GROWS_TO,
    };
    reader.value(top, 0)
}

struct Reader<'a> {
    body: &'a [u8],
    offsets: &'a [u8],
    offset_size: usize,
    ref_size: usize,
    left: usize,
}

impl<'a> Reader<'a> {
    fn value(&mut self, index: usize, depth: u32) -> Option<Value> {
        if depth > DEPTH_MAX {
            return None;
        }
        self.pay(COST_OF_VALUE)?;
        let at = index.checked_mul(self.offset_size)?;
        let offset = self.offsets.get(at..at.checked_add(self.offset_size)?)?;
        let at = usize::try_from(number(offset)?).ok()?;
        let head = *self.body.get(at)?;
        let (kind, low) = (head >> 4, head & 15);
        let at = at + 1;
        Some(match kind {
            0 if low == 8 || low == 9 => Value::Bool(low == 9),
            1 if low <= 4 => Value::Int(integer(self.bytes(at, 1 << low)?)?),
            2 if low == 2 => {
                Value::Real(f32::from_be_bytes(self.bytes(at, 4)?.try_into().ok()?).into())
            }
            2 if low == 3 => Value::Real(f64::from_be_bytes(self.bytes(at, 8)?.try_into().ok()?)),
            4 => {
                let (long, at) = self.length(low, at)?;
                self.pay(long)?;
                Value::Data(self.bytes(at, long)?.to_vec())
            }
            5 => {
                let (long, at) = self.length(low, at)?;
                self.pay(long)?;
                Value::Text(String::from_utf8_lossy(self.bytes(at, long)?).into_owned())
            }
            6 => {
                let (long, at) = self.length(low, at)?;
                let bytes = self.bytes(at, long.checked_mul(2)?)?;
                self.pay(bytes.len())?;
                let units: Vec<u16> = bytes
                    .as_chunks()
                    .0
                    .iter()
                    .map(|b| u16::from_be_bytes(*b))
                    .collect();
                Value::Text(String::from_utf16_lossy(&units))
            }
            10 | 12 => {
                let (long, at) = self.length(low, at)?;
                Value::List(self.values(at, long, depth)?)
            }
            13 => {
                let (long, at) = self.length(low, at)?;
                let keys = self.values(at, long, depth)?;
                let values = self.values(at + long * self.ref_size, long, depth)?;
                let named = keys.into_iter().zip(values).map(|(key, value)| match key {
                    Value::Text(key) => Some((key, value)),
                    _ => None,
                });
                Value::Dict(named.collect::<Option<_>>()?)
            }
            _ => Value::Other,
        })
    }

    fn values(&mut self, at: usize, count: usize, depth: u32) -> Option<Vec<Value>> {
        let refs = self.bytes(at, count.checked_mul(self.ref_size)?)?;
        refs.chunks_exact(self.ref_size)
            .map(|r| self.value(usize::try_from(number(r)?).ok()?, depth + 1))
            .collect()
    }

    /// A length of 15 says that a number with the real one follows.
    fn length(&self, low: u8, at: usize) -> Option<(usize, usize)> {
        if low < 15 {
            return Some((low.into(), at));
        }
        let head = *self.body.get(at)?;
        let size = 1usize << (head & 15);
        if head >> 4 != 1 || size > 8 {
            return None;
        }
        let long = number(self.bytes(at + 1, size)?)?;
        Some((usize::try_from(long).ok()?, at + 1 + size))
    }

    fn bytes(&self, at: usize, long: usize) -> Option<&'a [u8]> {
        self.body.get(at..at.checked_add(long)?)
    }

    fn pay(&mut self, bytes: usize) -> Option<()> {
        self.left = self.left.checked_sub(bytes)?;
        Some(())
    }
}

fn number(bytes: &[u8]) -> Option<u64> {
    (bytes.len() <= 8).then(|| bytes.iter().fold(0, |n, b| n << 8 | u64::from(*b)))
}

/// Eight bytes have a sign, fewer have none, sixteen carry a large one without.
fn integer(bytes: &[u8]) -> Option<i128> {
    match bytes.len() {
        8 => Some(i64::from_be_bytes(bytes.try_into().ok()?).into()),
        16 => Some(i128::from_be_bytes(bytes.try_into().ok()?)),
        _ => number(bytes).map(i128::from),
    }
}

const REF: usize = 2;

pub fn write(value: &Value) -> Vec<u8> {
    let mut objects = Vec::new();
    add(value, &mut objects);
    let mut out = MAGIC.to_vec();
    let mut offsets = Vec::new();
    for object in &objects {
        offsets.extend_from_slice(&(out.len() as u32).to_be_bytes());
        out.extend_from_slice(object);
    }
    let table = out.len() as u64;
    out.extend_from_slice(&offsets);
    out.extend_from_slice(&[0, 0, 0, 0, 0, 0, 4, REF as u8]);
    for n in [objects.len() as u64, 0, table] {
        out.extend_from_slice(&n.to_be_bytes());
    }
    out
}

/// Where it lies among the objects. The values are ours: there are never many.
fn add(value: &Value, objects: &mut Vec<Vec<u8>>) -> [u8; REF] {
    let index = objects.len();
    objects.push(vec![]);
    objects[index] = match value {
        Value::Bool(yes) => vec![8 | u8::from(*yes)],
        Value::Int(n) => match i64::try_from(*n) {
            Ok(n) => [&[0x13][..], &n.to_be_bytes()].concat(),
            Err(_) => [&[0x14][..], &n.to_be_bytes()].concat(),
        },
        Value::Real(n) => [&[0x23][..], &n.to_be_bytes()].concat(),
        Value::Data(bytes) => [head(4, bytes.len()), bytes.clone()].concat(),
        Value::Text(t) if t.is_ascii() => [head(5, t.len()), t.clone().into_bytes()].concat(),
        Value::Text(t) => {
            let units: Vec<u16> = t.encode_utf16().collect();
            let bytes = units.iter().flat_map(|u| u.to_be_bytes()).collect();
            [head(6, units.len()), bytes].concat()
        }
        Value::List(all) => {
            let mut out = head(10, all.len());
            all.iter().for_each(|v| out.extend(add(v, objects)));
            out
        }
        Value::Dict(all) => {
            let mut out = head(13, all.len());
            all.iter()
                .for_each(|(k, _)| out.extend(add(&text(k), objects)));
            all.iter().for_each(|(_, v)| out.extend(add(v, objects)));
            out
        }
        Value::Other => vec![0],
    };
    (index as u16).to_be_bytes()
}

fn head(kind: u8, long: usize) -> Vec<u8> {
    match u8::try_from(long) {
        Ok(long) if long < 15 => vec![kind << 4 | long],
        _ => [&[kind << 4 | 15, 0x12][..], &(long as u32).to_be_bytes()].concat(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{damaged, unhex};

    fn sample() -> Value {
        dict([
            ("name", text("Zo\u{eb} \u{1f3a5}")),
            ("long", text("a text that is longer than fourteen")),
            ("id", int(u64::MAX)),
            ("minus", int(-5)),
            ("yes", Value::Bool(true)),
            ("rate", Value::Real(1.5)),
            ("key", Value::Data(vec![7; 300])),
            ("streams", Value::List(vec![dict([("type", int(110))])])),
        ])
    }

    #[test]
    fn what_is_written_can_be_read() {
        assert_eq!(read(&write(&sample())), Some(sample()));
    }

    /// Made with Python's `plistlib`.
    #[test]
    fn it_reads_what_others_write() {
        let theirs = concat!(
            "62706c6973743030d70102030405060708090a0b0c0e0f5362696754656b6579546e616d655f101273747265",
            "616d436f6e6e656374696f6e49445773747265616d7354747970655379657314000000000000000080000000",
            "000000054301020363005a006f00eb13fffffffffffffff9a10dd1060e106e0908171b20253a42474b5c6067",
            "707275770000000000000101000000000000001000000000000000000000000000000078",
        );
        let expected = dict([
            ("name", text("Zo\u{eb}")),
            ("streamConnectionID", int(-7)),
            ("big", int((1u64 << 63) + 5)),
            ("type", int(110)),
            ("yes", Value::Bool(true)),
            ("ekey", Value::Data(vec![1, 2, 3])),
            ("streams", Value::List(vec![dict([("type", int(110))])])),
        ]);
        let read = read(&unhex(theirs)).unwrap();
        for key in [
            "name",
            "streamConnectionID",
            "big",
            "type",
            "yes",
            "ekey",
            "streams",
        ] {
            assert_eq!(read.get(key), expected.get(key));
        }
    }

    #[test]
    fn broken_ones_are_refused_and_never_crash() {
        let good = write(&sample());
        for end in 0..good.len() {
            assert_eq!(read(&good[..end]), None);
        }
        for bad in damaged(&good, 20_000) {
            let _ = read(&bad);
        }
    }

    #[test]
    fn one_that_contains_itself_or_grows_ends() {
        let list = |object: &[u8]| {
            let table = 8 + object.len() as u64;
            let mut all = [MAGIC, object, &[8], &[0, 0, 0, 0, 0, 0, 1, 1]].concat();
            for n in [1, 0, table] {
                all.extend_from_slice(&u64::to_be_bytes(n));
            }
            all
        };
        assert_eq!(read(&list(&[0xa1, 0])), None);
        assert_eq!(read(&list(&[0xa4, 0, 0, 0, 0])), None);
        // more than a list may grow to
        let mut objects = Value::List(vec![]);
        if let Value::List(all) = &mut objects {
            all.extend((0..20).map(|_| Value::Data(vec![0; 60_000])));
        }
        assert_eq!(read(&write(&objects)), None);
    }
}
