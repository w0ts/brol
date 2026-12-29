//! Made-up goggles: they pair with a code, take one screen at a time, and keep what they were shown.

use std::io::{self, Read};
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4, TcpListener, TcpStream, UdpSocket};
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use x25519_dalek::{PublicKey, StaticSecret};

use crate::keyring::{signed_by, Keyring};
use crate::line::{Line, Sealer};
use crate::plist::{self, dict, int, Value};
use crate::random::random;
use crate::rtsp::{answer, fine, Request, BYTES, LIST};
use crate::seal::{derive, open, picture_key, seal};
use crate::srp::other::Other;
use crate::tlv::{self, Tlv};

pub const CODE: &str = "0427";

pub struct Goggles {
    pub address: SocketAddrV4,
    pub ring: Arc<Keyring>,
    pub seen: Arc<Seen>,
}

#[derive(Default)]
pub struct Seen {
    /// How often a code was asked for.
    pub codes: AtomicUsize,
    /// Each packet: its kind, and what was inside.
    pub packets: Mutex<Vec<(u8, Vec<u8>)>>,
    /// Method and path of each request.
    pub asked: Mutex<Vec<String>>,
    /// Answers to "what time is it?".
    pub times: AtomicUsize,
    /// Answers to an event of ours.
    pub events: AtomicUsize,
}

/// What they do otherwise.
#[derive(Clone, Copy)]
pub struct Moods {
    pub asks_for_code: bool,
    /// To the first wish of a session.
    pub refuses: Option<u16>,
}

impl Goggles {
    pub fn start(folder: &Path, moods: Moods) -> Self {
        let ring = Arc::new(Keyring::open(folder).unwrap());
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let SocketAddr::V4(address) = listener.local_addr().unwrap() else {
            panic!("not an address of version 4");
        };
        let seen = Arc::new(Seen::default());
        let (keys, sees) = (ring.clone(), seen.clone());
        thread::spawn(move || {
            for stream in listener.incoming() {
                let side = Side {
                    line: Line::new(stream.unwrap()),
                    ring: keys.clone(),
                    seen: sees.clone(),
                    moods,
                    setup: None,
                    proven: None,
                    verify: None,
                    shared: None,
                };
                thread::spawn(move || side.run());
            }
        });
        Goggles {
            address,
            ring,
            seen,
        }
    }

    pub fn pictures(&self) -> usize {
        let packets = self.seen.packets.lock().unwrap();
        packets.iter().filter(|(kind, _)| *kind == 0).count()
    }

    pub fn was_asked(&self, what: &str) -> bool {
        let asked = self.seen.asked.lock().unwrap();
        asked.iter().any(|a| a.starts_with(what))
    }
}

struct Verify {
    key: [u8; 32],
    shared: [u8; 32],
    /// Ours and theirs.
    keys: [[u8; 32]; 2],
}

/// One connection.
struct Side {
    line: Line,
    ring: Arc<Keyring>,
    seen: Arc<Seen>,
    moods: Moods,
    setup: Option<Other>,
    proven: Option<[u8; 64]>,
    verify: Option<Verify>,
    shared: Option<Vec<u8>>,
}

fn no(state: u8) -> Vec<u8> {
    tlv::write(&[(tlv::STATE, &[state]), (tlv::ERROR, &[2])])
}

impl Side {
    fn run(mut self) {
        while let Ok(Some(request)) = self.line.next() {
            let what = format!("{} {}", request.method, request.path);
            self.seen.asked.lock().unwrap().push(what);
            if self.serve(&request).is_err() {
                return;
            }
        }
    }

    fn serve(&mut self, request: &Request) -> io::Result<()> {
        let mut shared = None;
        let said = match request.path.as_str() {
            "/info" => {
                let flags = if self.moods.asks_for_code { 1 << 9 } else { 0 };
                let info = dict([("statusFlags", int(4 | flags))]);
                answer(request, 200, LIST, &plist::write(&info))
            }
            "/pair-pin-start" => {
                self.seen.codes.fetch_add(1, Ordering::Relaxed);
                fine(request)
            }
            "/pair-setup" => {
                let body = self.pair(&Tlv::read(&request.body).unwrap());
                answer(request, 200, BYTES, &body)
            }
            "/pair-verify" => {
                let (body, new) = self.verify(&Tlv::read(&request.body).unwrap());
                shared = new;
                answer(request, 200, BYTES, &body)
            }
            _ if self.shared.is_none() => answer(request, 403, "", &[]),
            _ if request.method == "SETUP" => self.set_up(request),
            _ => fine(request),
        };
        self.line.send(&said)?;
        if let Some(shared) = shared {
            let (from, to) = (
                b"Control-Write-Encryption-Key",
                b"Control-Read-Encryption-Key",
            );
            self.line.encrypt_with(&shared, b"Control-Salt", from, to)?;
            self.shared = Some(shared);
        }
        Ok(())
    }

    fn pair(&mut self, message: &Tlv) -> Vec<u8> {
        let get = |kind| message.get(kind).unwrap_or_default();
        match message.byte(tlv::STATE).unwrap() {
            1 => {
                let srp = Other::new(CODE);
                let said = tlv::write(&[
                    (tlv::STATE, &[2]),
                    (tlv::SALT, &srp.salt),
                    (tlv::PUBLIC_KEY, &srp.public),
                ]);
                self.setup = Some(srp);
                said
            }
            3 => {
                let srp = self.setup.take().unwrap();
                let Some(proven) = srp.prove(get(tlv::PUBLIC_KEY), get(tlv::PROOF)) else {
                    return no(4);
                };
                self.proven = Some(proven.key);
                tlv::write(&[(tlv::STATE, &[4]), (tlv::PROOF, &proven.proof)])
            }
            5 => self.exchange(message),
            other => panic!("step {other}"),
        }
    }

    /// Each side gives the other its name and key.
    fn exchange(&mut self, message: &Tlv) -> Vec<u8> {
        let shared = self.proven.take().unwrap();
        let make = |salt: &[u8], info: &[u8]| derive(&shared, salt, info);
        let key = make(b"Pair-Setup-Encrypt-Salt", b"Pair-Setup-Encrypt-Info");
        let inner = open(&key, b"PS-Msg05", message).unwrap();
        let get = |kind| inner.get(kind).unwrap();
        let theirs = make(
            b"Pair-Setup-Controller-Sign-Salt",
            b"Pair-Setup-Controller-Sign-Info",
        );
        let (id, public) = (get(tlv::IDENTIFIER), get(tlv::PUBLIC_KEY));
        let public: [u8; 32] = public.try_into().unwrap();
        let signed = [&theirs, id, &public].concat();
        assert!(signed_by(&public, &signed, get(tlv::SIGNATURE)));
        self.ring.remember(id, public, &[]).unwrap();
        let ours = make(
            b"Pair-Setup-Accessory-Sign-Salt",
            b"Pair-Setup-Accessory-Sign-Info",
        );
        let (id, public) = (self.ring.id.as_bytes(), self.ring.public());
        let inner = tlv::write(&[
            (tlv::IDENTIFIER, id),
            (tlv::PUBLIC_KEY, &public),
            (
                tlv::SIGNATURE,
                &self.ring.sign(&[&ours, id, &public].concat()),
            ),
        ]);
        let sealed = seal(&key, b"PS-Msg06", &inner).unwrap();
        tlv::write(&[(tlv::STATE, &[6]), (tlv::ENCRYPTED, &sealed)])
    }

    fn verify(&mut self, message: &Tlv) -> (Vec<u8>, Option<Vec<u8>>) {
        if message.byte(tlv::STATE) == Some(3) {
            let verify = self.verify.take().unwrap();
            let inner = open(&verify.key, b"PV-Msg03", message).unwrap();
            let id = inner.get(tlv::IDENTIFIER).unwrap();
            let [ours, theirs] = verify.keys;
            let signed = [&theirs, id, &ours].concat();
            let signature = inner.get(tlv::SIGNATURE).unwrap();
            let is_known = self.ring.knows(id);
            return match is_known.is_some_and(|key| signed_by(&key, &signed, signature)) {
                true => (
                    tlv::write(&[(tlv::STATE, &[4])]),
                    Some(verify.shared.into()),
                ),
                false => (no(4), None),
            };
        }
        let theirs: [u8; 32] = message.get(tlv::PUBLIC_KEY).unwrap().try_into().unwrap();
        let secret = StaticSecret::from(random::<32>().unwrap());
        let shared = secret.diffie_hellman(&PublicKey::from(theirs)).to_bytes();
        let ours = PublicKey::from(&secret).to_bytes();
        let key = derive(
            &shared,
            b"Pair-Verify-Encrypt-Salt",
            b"Pair-Verify-Encrypt-Info",
        );
        let id = self.ring.id.as_bytes();
        let signature = self.ring.sign(&[&ours, id, &theirs].concat());
        let inner = tlv::write(&[(tlv::IDENTIFIER, id), (tlv::SIGNATURE, &signature)]);
        let sealed = seal(&key, b"PV-Msg02", &inner).unwrap();
        self.verify = Some(Verify {
            key,
            shared,
            keys: [ours, theirs],
        });
        let said = tlv::write(&[
            (tlv::STATE, &[2]),
            (tlv::PUBLIC_KEY, &ours),
            (tlv::ENCRYPTED, &sealed),
        ]);
        (said, None)
    }

    fn set_up(&mut self, request: &Request) -> Vec<u8> {
        let wish = plist::read(&request.body).unwrap();
        let shared = self.shared.clone().unwrap();
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let port = int(listener.local_addr().unwrap().port());
        let seen = self.seen.clone();
        let said = if let Some(streams) = wish.get("streams").and_then(Value::list) {
            let id = streams[0].get("streamConnectionID").and_then(Value::int);
            let key = picture_key(&shared, id.unwrap() as u64);
            thread::spawn(move || watch(listener.accept().unwrap().0, &key, &seen));
            let stream = dict([("type", int(110)), ("dataPort", port)]);
            dict([("streams", Value::List(vec![stream]))])
        } else if let Some(code) = self.moods.refuses {
            return answer(request, code, "", &[]);
        } else {
            let clock = wish.get("timingPort").and_then(Value::int).unwrap() as u16;
            let sees = seen.clone();
            thread::spawn(move || ask_time(clock, &sees));
            thread::spawn(move || tell_event(&listener, &shared, &seen));
            dict([("eventPort", port)])
        };
        answer(request, 200, LIST, &plist::write(&said))
    }
}

/// Reads the pictures until the other side closes.
fn watch(mut stream: TcpStream, key: &[u8; 32], seen: &Seen) {
    let mut opener = Sealer::new(key);
    let mut head = [0; 128];
    while stream.read_exact(&mut head).is_ok() {
        let long = u32::from_le_bytes(head[..4].try_into().unwrap());
        let mut body = vec![0; long as usize];
        if stream.read_exact(&mut body).is_err() {
            return;
        }
        if head[4] == 0 {
            body = opener.open(&head, &mut body).unwrap().to_vec();
        }
        seen.packets.lock().unwrap().push((head[4], body));
    }
}

fn ask_time(port: u16, seen: &Seen) {
    let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    socket
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    let mut question = [0; 32];
    question[..2].copy_from_slice(&[0x80, 0xd2]);
    socket
        .send_to(&question, (Ipv4Addr::LOCALHOST, port))
        .unwrap();
    if socket.recv_from(&mut question).is_ok_and(|got| got.0 == 32) && question[1] == 0xd3 {
        seen.times.fetch_add(1, Ordering::Relaxed);
    }
}

fn tell_event(listener: &TcpListener, shared: &[u8], seen: &Seen) {
    let stream = listener.accept().unwrap().0;
    let mut line = Line::new(stream);
    let (from, to) = (
        b"Events-Read-Encryption-Key",
        b"Events-Write-Encryption-Key",
    );
    line.encrypt_with(shared, b"Events-Salt", from, to).unwrap();
    line.send(b"POST /command RTSP/1.0\r\nCSeq: 1\r\nContent-Length: 0\r\n\r\n")
        .unwrap();
    let whole = |all: &[u8]| Ok(all.starts_with(b"RTSP/1.0 200 ").then_some(((), all.len())));
    while line.more().is_ok_and(|open| open) {
        if line.whole(whole).unwrap().is_some() {
            seen.events.fetch_add(1, Ordering::Relaxed);
        }
    }
}
