//! The pictures in the packets that the goggles read: a head of 128 bytes, then the parameters open, or a picture encrypted. Nothing
//! is encoded again: only the marks between the parts change (ITU-T H.264, annex B, to lengths as in ISO 14496-15).

use std::io;

use crate::line::Sealer;
use crate::source::Unit;

pub const HEAD: usize = 128;
const TAG: usize = 16;
const PICTURE: u8 = 0;
const PARAMETERS: u8 = 1;
const BEAT: u8 = 2;

const SPS: u8 = 7;
const PPS: u8 = 8;
/// Marks where a picture begins. The packets do that already.
const BORDER: u8 = 9;

pub struct Packer {
    sealer: Sealer,
    /// The parameters, as the goggles have them. Empty: they have none.
    record: Vec<u8>,
}

/// The parts of a picture between start codes.
fn parts(all: &[u8]) -> Vec<&[u8]> {
    let mut starts: Vec<usize> = vec![];
    let mut at = 0;
    while let Some(found) = all
        .get(at..)
        .and_then(|r| r.windows(3).position(|w| w == [0, 0, 1]))
    {
        at += found + 3;
        starts.push(at);
    }
    let ends = starts.iter().skip(1).map(|s| s - 3).chain([all.len()]);
    let parts = starts.iter().zip(ends).map(|(start, end)| {
        let part = &all[*start..end];
        // a part never ends with a zero: these belong to the next mark
        let zeros = part.iter().rev().take_while(|b| **b == 0).count();
        &part[..part.len() - zeros]
    });
    parts.filter(|p| !p.is_empty()).collect()
}

fn kind(part: &[u8]) -> u8 {
    part.first().map_or(0, |b| b & 31)
}

/// The record of a decoder's configuration, ISO 14496-15: one of each, and lengths of 4 bytes in the pictures.
fn record(sps: &[u8], pps: &[u8]) -> Option<Vec<u8>> {
    let [_, profile, limits, level, ..] = sps else {
        return None;
    };
    let with_length = |part: &[u8]| {
        let long = u16::try_from(part.len()).ok()?;
        Some([&long.to_be_bytes(), part].concat())
    };
    let head = [1, *profile, *limits, *level, 0xff, 0xe1];
    let (sps, pps) = (with_length(sps)?, with_length(pps)?);
    Some([&head[..], &sps, &[1], &pps].concat())
}

fn head(kind: u8, body: usize, stamp: u64) -> [u8; HEAD] {
    let mut head = [0; HEAD];
    head[..4].copy_from_slice(&(body as u32).to_le_bytes());
    head[4] = kind;
    head[8..16].copy_from_slice(&stamp.to_le_bytes());
    head
}

/// Says that we are still there.
pub fn beat() -> [u8; HEAD] {
    head(BEAT, 0, 0)
}

impl Packer {
    pub fn new(key: &[u8; 32]) -> Self {
        Packer {
            sealer: Sealer::new(key),
            record: vec![],
        }
    }

    /// `stamp`: its time. Empty: nothing to see in it, or the goggles have no parameters yet.
    pub fn pack(&mut self, unit: &Unit, stamp: u64) -> io::Result<Vec<u8>> {
        let parts = parts(&unit.data);
        let mut out = self.parameters(&parts, stamp).unwrap_or_default();
        let shown = |p: &&&[u8]| ![SPS, PPS, BORDER].contains(&kind(p));
        let mut body: Vec<u8> = vec![];
        for part in parts.iter().filter(shown) {
            body.extend_from_slice(&(part.len() as u32).to_be_bytes());
            body.extend_from_slice(part);
        }
        if self.record.is_empty() || body.is_empty() {
            return Ok(out);
        }
        let head = head(PICTURE, body.len() + TAG, stamp);
        let tag = self.sealer.seal(&head, &mut body)?;
        out.extend_from_slice(&head);
        out.extend_from_slice(&body);
        out.extend_from_slice(&tag);
        Ok(out)
    }

    /// Only when they are new.
    fn parameters(&mut self, parts: &[&[u8]], stamp: u64) -> Option<Vec<u8>> {
        let first = |wanted| parts.iter().find(|p| kind(p) == wanted);
        let record = record(first(SPS)?, first(PPS)?)?;
        if record == self.record {
            return None;
        }
        let packet = [&head(PARAMETERS, record.len(), stamp), &record[..]].concat();
        self.record = record;
        Some(packet)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{damaged, marked, PARTS};

    fn unit(data: Vec<u8>) -> Unit {
        Unit::new(data, &[])
    }

    #[test]
    fn parts_are_found_with_long_and_short_marks() {
        let all = [
            0, 0, 0, 1, 0x67, 1, 0, 0, 1, 0x68, 2, 0, 0, 0, 1, 0x65, 3, 0, 0,
        ];
        assert_eq!(parts(&all), [&[0x67, 1][..], &[0x68, 2], &[0x65, 3]]);
        assert!(parts(&[1, 2, 3]).is_empty() && parts(&[]).is_empty());
    }

    #[test]
    fn a_key_picture_brings_its_parameters_once() {
        let mut packer = Packer::new(&[1; 32]);
        let late = unit(marked(&[&[0x61, 1]]));
        assert!(
            packer.pack(&late, 1).unwrap().is_empty(),
            "no parameters yet"
        );
        let [sps, pps, key, other] = PARTS;
        let all = unit(marked(&[&[9, 0x10], sps, pps, key, other]));
        let packets = packer.pack(&all, 0x1_0000_0002).unwrap();
        let long = u32::from_le_bytes(packets[..4].try_into().unwrap()) as usize;
        let (config, picture) = packets.split_at(HEAD + long);
        assert_eq!(config[4], PARAMETERS);
        let expected = [&[1, 66, 0, 40, 0xff, 0xe1, 0, 5][..], sps, &[1, 0, 3], pps].concat();
        assert_eq!(config[HEAD..], expected);
        assert_eq!(config[8..16], picture[8..16]);
        assert_eq!(picture[4], PICTURE);
        let mut body = picture[HEAD..].to_vec();
        let mut opener = Sealer::new(&[1; 32]);
        let inner = opener.open(&picture[..HEAD], &mut body).unwrap();
        let expected = [&[0, 0, 0, 3][..], key, &[0, 0, 0, 2], other].concat();
        assert_eq!(inner, expected);
        let again = packer.pack(&all, 3).unwrap();
        assert_eq!(again.len(), picture.len(), "the parameters are the same");
    }

    #[test]
    fn damaged_pictures_never_crash() {
        let good = marked(&PARTS);
        for bad in damaged(&good, 20_000) {
            assert!(Packer::new(&[1; 32]).pack(&unit(bad), 1).is_ok());
        }
    }
}
