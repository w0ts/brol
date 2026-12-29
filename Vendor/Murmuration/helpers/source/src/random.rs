//! The system's random numbers.

use std::fs::File;
use std::io::{self, Read};

pub fn random<const N: usize>() -> io::Result<[u8; N]> {
    let mut all = [0; N];
    File::open("/dev/urandom")?.read_exact(&mut all)?;
    Ok(all)
}
