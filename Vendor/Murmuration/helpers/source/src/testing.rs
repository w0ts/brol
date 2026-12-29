//! For the tests: folders, broken input, a service in the network, and made-up goggles.

pub mod goggles;

use std::net::{Ipv4Addr, SocketAddrV4, UdpSocket};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU16, Ordering};
use std::{env, fs, process};

use crate::mdns::{header, name, write, Name, A, INTERNET, PTR, SRV, TXT};

/// Gone with this.
pub struct Folder(pub PathBuf);

impl Folder {
    pub fn new(name: &str) -> Self {
        let folder = env::temp_dir().join(format!("tg-mirror-{}-{name}", process::id()));
        fs::create_dir_all(&folder).unwrap();
        Folder(folder)
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

/// An address on this computer where nobody listens. Not from the range that the system gives away: another test could get it.
pub fn nowhere() -> SocketAddrV4 {
    static NEXT: AtomicU16 = AtomicU16::new(0);
    let first = 33_000 + (process::id() % 100) as u16 * 100;
    loop {
        let port = first + NEXT.fetch_add(1, Ordering::Relaxed);
        let address = SocketAddrV4::new(Ipv4Addr::LOCALHOST, port);
        if UdpSocket::bind(address).is_ok() {
            return address;
        }
    }
}

/// `good`, each time broken in another way, and always in the same ways.
pub fn damaged(good: &[u8], times: u32) -> impl Iterator<Item = Vec<u8>> + '_ {
    let mut seed = 0x2545_f491_4f6c_dd1d_u64;
    let mut any = move |below: usize| {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        (seed % below.max(1) as u64) as usize
    };
    (0..times).map(move |_| {
        let mut bad = good.to_vec();
        for _ in 0..=any(3) {
            let at = any(bad.len());
            match any(4) {
                0 => bad.truncate(at),
                1 => bad.insert(at, any(256) as u8),
                2 if at < bad.len() => bad[at] = [0, 1, 0x7f, 0x80, 0xff][any(5)],
                _ if at < bad.len() => bad[at] ^= 1 << any(8),
                _ => {}
            }
        }
        bad
    })
}

pub fn unhex(text: &str) -> Vec<u8> {
    let byte = |at| u8::from_str_radix(&text[at..at + 2], 16).unwrap();
    (0..text.len()).step_by(2).map(byte).collect()
}

/// Both parameters (SPS, PPS), a key picture, and one that needs it. Only their first bytes mean something.
pub const PARTS: [&[u8]; 4] = [
    &[0x67, 66, 0, 40, 1],
    &[0x68, 1, 2],
    &[0x65, 1, 2],
    &[0x61, 3],
];

/// With start codes.
pub fn marked(parts: &[&[u8]]) -> Vec<u8> {
    let marked = parts.iter().flat_map(|p| [&[0, 0, 0, 1], *p].concat());
    marked.collect()
}

/// Something in the network that says what it is.
pub struct Service {
    pub name: String,
    /// Such as `_airplay._tcp`.
    pub kind: &'static str,
    /// Without `.local`.
    pub host: String,
    pub address: Ipv4Addr,
    pub port: u16,
    pub text: Vec<String>,
}

impl Service {
    /// `there`: or it goes.
    pub fn announcement(&self, there: bool) -> Vec<u8> {
        let kind = name(&format!("{}.local", self.kind));
        let full = [vec![self.name.clone().into_bytes()], kind.clone()].concat();
        let host = name(&format!("{}.local", self.host));
        let text = self.text.iter();
        let text = text.flat_map(|t| [&[t.len() as u8], t.as_bytes()].concat());
        let place = [&[0; 4][..], &self.port.to_be_bytes(), &write(&host)].concat();
        let seconds = if there { 120 } else { 0 };
        let record = |name: &Name, kind: u16, data: Vec<u8>| {
            let head = [kind, INTERNET, 0, seconds, data.len() as u16];
            [write(name), head.map(u16::to_be_bytes).concat(), data].concat()
        };
        [
            header(0, 0x8400, 0, 4),
            record(&kind, PTR, write(&full)),
            record(&full, SRV, place),
            record(&full, TXT, text.collect()),
            record(&host, A, self.address.octets().into()),
        ]
        .concat()
    }
}
