//! Which goggles are in this network. They answer to a question that goes to all (see [`crate::mdns`]).

use std::collections::BTreeMap;
use std::io;
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use crate::mdns::{
    header, name, same, write, Name, Reader, A, ANY, INTERNET, PTR, QUESTIONS_MAX, RECORDS_MAX,
    SRV, TXT,
};
use crate::near::Direct;
use crate::running::Running;
use crate::sockets::Sockets;
use crate::stop::Stop;

/// Where goggles with a version before 28 December 2026 are.
pub const AIRPLAY: &str = "_airplay._tcp.local";
/// Our own, for goggles that show a Mac's screen.
pub const GOGGLES: &str = "_tg-screen._tcp.local";
/// Every device with any service answers to this one.
const ANYBODY: &str = "_services._dns-sd._udp.local";
const WAIT: Duration = Duration::from_millis(200);
/// Often at first: the user waits.
const ASKS_FIRST: Duration = Duration::from_secs(1);
const ASKS_LATER: Duration = Duration::from_secs(15);
const FIRST_ONES: u32 = 3;
/// It did not answer for a few times: it is gone.
const FORGOTTEN: Duration = Duration::from_secs(50);
const FOUND_MAX: usize = 16;
/// More than goggles: the ones of before go with the next question.
const HOSTS_MAX: usize = 32;
const NAME_MAX: usize = 40;

#[derive(Clone, Debug, PartialEq)]
pub struct Found {
    /// Its own, and always the same.
    pub id: String,
    pub name: String,
    pub address: SocketAddrV4,
    pub features: u64,
}

/// What goggles say that they can, in the network. `asks`: for a code.
fn features_of_ours(asks: bool) -> u64 {
    const ALWAYS: [u32; 9] = [7, 9, 18, 19, 20, 30, 38, 46, 48];
    const WITHOUT_CODE: u32 = 47;
    let all = ALWAYS.iter().fold(0, |all, bit| all | 1 << bit);
    all | if asks { 0 } else { 1 << WITHOUT_CODE }
}

impl Found {
    /// Goggles that did not have to be found.
    pub fn goggles(address: SocketAddrV4) -> Self {
        Found {
            id: address.to_string(),
            name: "the goggles".into(),
            address,
            features: features_of_ours(true),
        }
    }

    /// Whether it offers just what goggles do. An older version of ours was among Apple's.
    pub fn is_goggles(&self) -> bool {
        [true, false].map(features_of_ours).contains(&self.features)
    }
}

pub struct Finder {
    known: Arc<Mutex<Known>>,
    _running: Running,
}

impl Finder {
    /// `kind`: of service, as [`AIRPLAY`]. `address`: ours, in the network to look in. `group`: as in [`Sockets::open`].
    /// `kept`: a file for the addresses of those that were found.
    pub fn start(
        kind: &str,
        address: Ipv4Addr,
        group: SocketAddrV4,
        kept: PathBuf,
    ) -> io::Result<Self> {
        let sockets = Sockets::open(address, group)?;
        let direct = Direct::open(address, group.port(), kept)?;
        let known = Arc::new(Mutex::new(Known::of(kind)));
        let (stop, fills) = (Stop::default(), known.clone());
        let until = stop.clone();
        let running = Running::start(stop, move || {
            if let Err(e) = look(&sockets, direct, address, &fills, &until) {
                eprintln!("looking for goggles ended: {e}");
            }
        })?;
        Ok(Finder {
            known,
            _running: running,
        })
    }

    pub fn found(&self) -> Vec<Found> {
        let known = self.known.lock();
        known.unwrap_or_else(PoisonError::into_inner).found()
    }
}

fn look(
    sockets: &Sockets,
    mut direct: Direct,
    address: Ipv4Addr,
    known: &Mutex<Known>,
    stop: &Stop,
) -> io::Result<()> {
    let known = || known.lock().unwrap_or_else(PoisonError::into_inner);
    let (mut asked, mut next) = (0, Instant::now());
    while !stop.is_over() {
        let now = Instant::now();
        if now >= next {
            known().forget(now);
            let mut questions = vec![known().question()];
            if !known().has_heard {
                questions.push([header(0, 0, 1, 0), ask(&name(ANYBODY), PTR)].concat());
            }
            questions.iter().for_each(|q| sockets.say(q));
            direct.ask(&questions);
            asked += 1;
            next = now
                + if asked <= FIRST_ONES {
                    ASKS_FIRST
                } else {
                    ASKS_LATER
                };
        }
        direct.sweep(&known().question(), now);
        let mut others = vec![];
        let mut takes = |message: &[u8], from: SocketAddr| {
            // our own questions come back to us
            let is_other = from.ip() != address;
            let now = Instant::now();
            let mut known = known();
            if is_other {
                known.has_heard = true;
                others.push(from.ip());
            }
            known.learn(message, now);
        };
        sockets.hear(WAIT, &mut takes)?;
        direct.hear(&mut takes);
        others.into_iter().for_each(|from| direct.heard(from, now));
        direct.shows(known().found().iter().map(|one| *one.address.ip()), now);
    }
    Ok(())
}

/// What the network said so far. The keys are names in small letters.
struct Known {
    kind: Name,
    services: BTreeMap<Name, Service>,
    /// Only those that a service names: a network can have many more.
    hosts: BTreeMap<Name, Ipv4Addr>,
    /// Somebody else said something, about anything.
    has_heard: bool,
}

impl Known {
    fn of(kind: &str) -> Self {
        Known {
            kind: name(kind),
            services: BTreeMap::new(),
            hosts: BTreeMap::new(),
            has_heard: false,
        }
    }
}

struct Service {
    full: Name,
    seen: Instant,
    place: Option<(Name, u16)>,
    text: Option<BTreeMap<String, String>>,
}

struct Record {
    name: Name,
    /// It says goodbye.
    ends: bool,
    data: Data,
}

enum Data {
    Service(Name),
    Place(Name, u16),
    Text(BTreeMap<String, String>),
    Address(Ipv4Addr),
    Other,
}

fn ask(name: &Name, kind: u16) -> Vec<u8> {
    [write(name), [kind, INTERNET].map(u16::to_be_bytes).concat()].concat()
}

fn small(name: &Name) -> Name {
    name.iter().map(|l| l.to_ascii_lowercase()).collect()
}

impl Known {
    fn question(&self) -> Vec<u8> {
        let unknown = self.services.values();
        let unknown = unknown.filter(|s| s.place.is_none() || s.text.is_none());
        let mut asks: Vec<(Name, u16)> = vec![(self.kind.clone(), PTR)];
        asks.extend(unknown.map(|s| (s.full.clone(), ANY)));
        let unknown = self.named().filter(|host| !self.hosts.contains_key(*host));
        asks.extend(unknown.map(|host| (host.clone(), A)));
        let mut out = header(0, 0, asks.len() as u16, 0);
        for (name, kind) in &asks {
            out.extend(ask(name, *kind));
        }
        out
    }

    fn named(&self) -> impl Iterator<Item = &Name> {
        let places = self.services.values().filter_map(|s| s.place.as_ref());
        places.map(|(host, _)| host)
    }

    fn forget(&mut self, now: Instant) {
        self.services.retain(|_, s| now < s.seen + FORGOTTEN);
        let mut hosts = std::mem::take(&mut self.hosts);
        hosts.retain(|host, _| self.named().any(|named| named == host));
        self.hosts = hosts;
    }

    fn learn(&mut self, message: &[u8], now: Instant) {
        // an address may stand before the service that it is for
        let mut addresses = vec![];
        for record in records(message).unwrap_or_default() {
            match record.data {
                Data::Service(full) if same(&record.name, &self.kind) => {
                    self.service(full, record.ends, now, |_| {});
                }
                Data::Place(host, port) => {
                    let place = Some((small(&host), port));
                    self.service(record.name, record.ends, now, |s| s.place = place);
                }
                Data::Text(text) => {
                    self.service(record.name, record.ends, now, |s| s.text = Some(text));
                }
                Data::Address(address) => {
                    addresses.push((small(&record.name), address));
                }
                _ => {}
            }
        }
        for (host, address) in addresses {
            let fits = self.hosts.len() < HOSTS_MAX || self.hosts.contains_key(&host);
            if fits && self.named().any(|named| *named == host) {
                self.hosts.insert(host, address);
            }
        }
    }

    fn service(&mut self, full: Name, ends: bool, now: Instant, set: impl FnOnce(&mut Service)) {
        // its own name, then the kind
        if full.len() != 4 || !same(&full[1..].to_vec(), &self.kind) {
            return;
        }
        let key = small(&full);
        if ends {
            self.services.remove(&key);
        } else if self.services.len() < FOUND_MAX || self.services.contains_key(&key) {
            let service = self.services.entry(key).or_insert(Service {
                full,
                seen: now,
                place: None,
                text: None,
            });
            service.seen = now;
            set(service);
        }
    }

    /// Those that we know enough of.
    fn found(&self) -> Vec<Found> {
        let one = |s: &Service| {
            let (host, port) = s.place.as_ref()?;
            let address = *self.hosts.get(host)?;
            // a home network, and nobody who sends us out of it
            let near = address.is_private() || address.is_link_local() || address.is_loopback();
            let text = s.text.as_ref().filter(|_| near && *port > 0)?;
            let shown = String::from_utf8_lossy(&s.full[0]);
            let shown = shown.chars().filter(|c| !c.is_control()).take(NAME_MAX);
            Some(Found {
                id: text.get("deviceid")?.chars().take(NAME_MAX).collect(),
                name: shown.collect(),
                address: SocketAddrV4::new(address, *port),
                features: features(text.get("features")?)?,
            })
        };
        self.services.values().filter_map(one).collect()
    }
}

/// `0x<low>,0x<high>`
fn features(text: &str) -> Option<u64> {
    let part = |t: &str| u32::from_str_radix(t.trim().strip_prefix("0x")?, 16).ok();
    let (low, high) = text.split_once(',').unwrap_or((text, "0x0"));
    Some(u64::from(part(high)?) << 32 | u64::from(part(low)?))
}

/// Of an answer. `None`: it is broken, or a question.
fn records(message: &[u8]) -> Option<Vec<Record>> {
    let mut reader = Reader {
        all: message,
        at: 2,
    };
    let is_answer = reader.short()? & 0x8000 != 0;
    let questions = reader.short()?;
    let count = [reader.short()?, reader.short()?, reader.short()?];
    let count: u32 = count.map(u32::from).iter().sum();
    if !is_answer || questions > QUESTIONS_MAX || count > RECORDS_MAX.into() {
        return None;
    }
    for _ in 0..questions {
        reader.name()?;
        reader.at += 4;
    }
    (0..count).map(|_| record(&mut reader)).collect()
}

fn record(reader: &mut Reader) -> Option<Record> {
    let (name, kind) = (reader.name()?, reader.short()?);
    reader.short()?;
    let ends = (reader.short()?, reader.short()?) == (0, 0);
    let long = usize::from(reader.short()?);
    let start = reader.at;
    let bytes = reader.all.get(start..start + long)?;
    let data = match kind {
        PTR => Data::Service(reader.name()?),
        SRV => {
            reader.at += 4;
            let port = reader.short()?;
            Data::Place(reader.name()?, port)
        }
        TXT => Data::Text(text(bytes)),
        A => Data::Address(Ipv4Addr::from(<[u8; 4]>::try_from(bytes).ok()?)),
        _ => Data::Other,
    };
    reader.at = start + long;
    Some(Record { name, ends, data })
}

/// Pieces of `name=value`, each with its length in front.
fn text(mut from: &[u8]) -> BTreeMap<String, String> {
    let mut all = BTreeMap::new();
    while let [long, rest @ ..] = from {
        let Some((piece, rest)) = rest.split_at_checked((*long).into()) else {
            break;
        };
        let piece = String::from_utf8_lossy(piece);
        if let Some((name, value)) = piece.split_once('=') {
            all.insert(name.to_ascii_lowercase(), value.to_string());
        }
        from = rest;
    }
    all
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::{damaged, nowhere, Folder, Service as Said};

    fn goggles(name: &str, address: [u8; 4]) -> Said {
        Said {
            name: name.into(),
            kind: "_airplay._tcp",
            host: format!("host-{}", address[3]),
            address: address.into(),
            port: 7000,
            text: [
                "deviceid=AA:01",
                "features=0x4A7FDFD5,0x3C177FDE",
                "flags=0x244",
            ]
            .map(String::from)
            .into(),
        }
    }

    #[test]
    fn goggles_come_and_go() {
        let (mut known, now) = (Known::of(AIRPLAY), Instant::now());
        let living = goggles("Living. Room\n", [192, 168, 1, 20]);
        known.learn(&living.announcement(true), now);
        let found = known.found();
        assert_eq!(found.len(), 1);
        assert_eq!(
            (found[0].name.as_str(), found[0].id.as_str()),
            ("Living. Room", "AA:01")
        );
        assert_eq!(found[0].address, "192.168.1.20:7000".parse().unwrap());
        assert_eq!(found[0].features, 0x3c17_7fde_4a7f_dfd5);
        known.learn(&living.announcement(false), now);
        assert!(known.found().is_empty());
        known.learn(&living.announcement(true), now);
        known.forget(now + FORGOTTEN);
        assert!(known.found().is_empty());
    }

    #[test]
    fn addresses_outside_are_not_taken_and_the_list_has_an_end() {
        let (mut known, now) = (Known::of(AIRPLAY), Instant::now());
        known.learn(&goggles("Far", [8, 8, 8, 8]).announcement(true), now);
        assert!(known.found().is_empty());
        for n in 0..100 {
            let one = goggles(&format!("Attic {n}"), [10, 0, 0, n]);
            known.learn(&one.announcement(true), now);
        }
        assert!(known.services.len() == FOUND_MAX && known.hosts.len() <= FOUND_MAX);
    }

    #[test]
    fn others_take_no_place_and_a_missing_address_is_asked_for() {
        let (mut known, now) = (Known::of(AIRPLAY), Instant::now());
        for n in 0..100 {
            let mut other = goggles(&format!("Printer {n}"), [10, 0, 0, n]);
            other.kind = "_printer._tcp";
            known.learn(&other.announcement(true), now);
        }
        assert!(known.hosts.is_empty());
        known.learn(&goggles("Attic", [10, 0, 0, 200]).announcement(true), now);
        assert_eq!(known.found().len(), 1);
        known.hosts.clear();
        assert_eq!((known.question()[5], known.found().len()), (2, 0));
    }

    #[test]
    fn what_is_missing_is_asked_for() {
        let (mut known, now) = (Known::of(AIRPLAY), Instant::now());
        assert_eq!(known.question()[5], 1);
        let full = [vec![b"Attic".to_vec()], name(AIRPLAY)].concat();
        known.service(full, false, now, |_| {});
        assert_eq!(known.question()[5], 2);
        assert!(known.found().is_empty());
        known.learn(&goggles("Attic", [10, 0, 0, 2]).announcement(true), now);
        assert_eq!((known.question()[5], known.found().len()), (1, 1));
    }

    #[test]
    fn damaged_answers_never_crash() {
        let good = goggles("Attic", [10, 0, 0, 2]).announcement(true);
        let mut known = Known::of(AIRPLAY);
        for bad in damaged(&good, 20_000) {
            known.learn(&bad, Instant::now());
        }
        assert!(known.services.len() <= FOUND_MAX);
        let _ = known.found();
    }

    #[test]
    fn it_finds_them_in_the_network() {
        let (folder, group) = (Folder::new("find-network"), nowhere());
        let home = Ipv4Addr::LOCALHOST;
        let finder = Finder::start(GOGGLES, home, group, folder.0.join("shown")).unwrap();
        let mut attic = goggles("Attic", home.octets());
        attic.kind = "_tg-screen._tcp";
        let socket = std::net::UdpSocket::bind((home, 0)).unwrap();
        let end = Instant::now() + Duration::from_secs(20);
        while finder.found().is_empty() {
            assert!(Instant::now() < end, "not found");
            socket.send_to(&attic.announcement(true), group).unwrap();
            std::thread::sleep(Duration::from_millis(5));
        }
        assert_eq!(finder.found()[0].name, "Attic");
    }

    #[test]
    fn ours_are_told_from_others() {
        let ours = Found::goggles("192.168.1.7:7000".parse().unwrap());
        assert!(ours.is_goggles());
        for features in [0, 1 << 7, ours.features | 1 << 14] {
            assert!(!Found {
                features,
                ..ours.clone()
            }
            .is_goggles());
        }
    }
}
