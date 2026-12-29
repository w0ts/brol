//! Asks devices straight away, one by one. Some access points keep what goes to all from one half of the network: goggles on
//! 2.4 GHz then never hear a question from 5 GHz, but answer each one that goes to them alone.
//!
//! Asked are those that were found before, those that were heard, and slowly every address beside ours.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, SocketAddrV4, UdpSocket};
use std::path::PathBuf;
use std::time::{Duration, Instant};

const MOST: usize = 32;
const SHOWN_MOST: usize = 8;
/// With more of them than fit in there would be new ones all the time.
const KEEPS_EVERY: Duration = Duration::from_secs(300);
/// They do not all answer at once.
const COMES_IN: Duration = Duration::from_secs(10);
const QUIET: Duration = Duration::from_secs(300);

/// Its port is its own: answers to the one that all share would reach any program.
pub struct Direct {
    socket: UdpSocket,
    address: Ipv4Addr,
    port: u16,
    heard: BTreeMap<Ipv4Addr, Instant>,
    shown: BTreeSet<Ipv4Addr>,
    /// Where these are kept.
    file: PathBuf,
    kept_at: Option<Instant>,
    new_since: Option<Instant>,
    sweep: Sweep,
}

/// The usual home network: only the last number is another one.
fn is_beside(ours: Ipv4Addr, other: Ipv4Addr) -> bool {
    ours.octets()[..3] == other.octets()[..3]
}

impl Direct {
    /// `port`: where the others hear. `file`: keeps the addresses of those that were found.
    pub fn open(address: Ipv4Addr, port: u16, file: PathBuf) -> io::Result<Self> {
        let socket = UdpSocket::bind((address, 0))?;
        socket.set_nonblocking(true)?;
        let shown = fs::read_to_string(&file).unwrap_or_default();
        let shown = shown.lines().filter_map(|line| line.parse().ok());
        Ok(Direct {
            socket,
            address,
            port,
            heard: BTreeMap::new(),
            shown: shown.take(SHOWN_MOST).collect(),
            file,
            kept_at: None,
            new_since: None,
            sweep: Sweep::new(address),
        })
    }

    /// Somebody else has said something: from now on it is asked, too.
    pub fn heard(&mut self, from: IpAddr, now: Instant) {
        self.heard.retain(|_, at| now < *at + QUIET);
        if let IpAddr::V4(from) = from {
            let fits = self.heard.len() < MOST || self.heard.contains_key(&from);
            if fits && is_beside(self.address, from) {
                self.heard.insert(from, now);
            }
        }
    }

    /// Those that are found now. They are asked at once the next time, also after a restart.
    pub fn shows(&mut self, found: impl Iterator<Item = Ipv4Addr>, now: Instant) {
        if self.kept_at.is_some_and(|at| now < at + KEEPS_EVERY) {
            return;
        }
        let new: Vec<_> = found.filter(|a| !self.shown.contains(a)).collect();
        if new.is_empty() || now < *self.new_since.get_or_insert(now) + COMES_IN {
            return;
        }
        self.new_since = None;
        self.kept_at = Some(now);
        // the new ones have to fit in
        while !self.shown.is_empty() && self.shown.len() + new.len() > SHOWN_MOST {
            self.shown.pop_first();
        }
        self.shown.extend(new.into_iter().take(SHOWN_MOST));
        let text: String = self.shown.iter().map(|a| format!("{a}\n")).collect();
        if let Err(e) = fs::write(&self.file, text) {
            eprintln!("the goggles found are not kept: {e}");
        }
    }

    pub fn ask(&self, questions: &[Vec<u8>]) {
        let all: BTreeSet<_> = self.shown.iter().chain(self.heard.keys()).collect();
        for to in all {
            questions
                .iter()
                .for_each(|question| self.say(*to, question));
        }
    }

    /// The next few addresses beside ours. To be called every round.
    pub fn sweep(&mut self, question: &[u8], now: Instant) {
        for address in self.sweep.next(now) {
            self.say(address, question);
        }
    }

    /// One that cannot be reached is only not there.
    fn say(&self, to: Ipv4Addr, question: &[u8]) {
        if is_beside(self.address, to) {
            let _ = self
                .socket
                .send_to(question, SocketAddrV4::new(to, self.port));
        }
    }

    pub fn hear(&self, mut takes: impl FnMut(&[u8], SocketAddr)) {
        let mut message = [0; 9000];
        for _ in 0..4 * MOST {
            let Ok((long, from)) = self.socket.recv_from(&mut message) else {
                return;
            };
            takes(&message[..long], from);
        }
    }
}

/// All addresses beside ours, twice.
struct Sweep {
    ours: Ipv4Addr,
    since: Instant,
    /// How many addresses are done.
    done: u32,
    next: Instant,
}

impl Sweep {
    const EVERY: Duration = Duration::from_millis(50);
    const AGAIN: Duration = Duration::from_secs(30);
    const ALL: u32 = 254;
    /// After a pause it does not catch up.
    const AT_ONCE: usize = 5;

    fn new(ours: Ipv4Addr) -> Self {
        let now = Instant::now();
        Sweep {
            ours,
            since: now,
            done: 0,
            next: now,
        }
    }

    fn next(&mut self, now: Instant) -> Vec<Ipv4Addr> {
        let mut all = vec![];
        while now >= self.next && all.len() < Self::AT_ONCE && self.done < 2 * Self::ALL {
            if self.done == Self::ALL && now < self.since + Self::AGAIN {
                break;
            }
            let [a, b, c, _] = self.ours.octets();
            let last = u8::try_from(self.done % Self::ALL + 1).unwrap_or_default();
            all.push(Ipv4Addr::new(a, b, c, last));
            self.done += 1;
            self.next += Self::EVERY;
        }
        self.next = self.next.max(now);
        all.retain(|address| *address != self.ours);
        all
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Folder;

    const HOME: Ipv4Addr = Ipv4Addr::LOCALHOST;

    fn direct(folder: &Folder) -> Direct {
        Direct::open(HOME, 5353, folder.0.join("shown")).unwrap()
    }

    /// Nothing that goes to all arrives at them.
    #[test]
    fn those_from_before_are_asked_alone_and_heard() {
        let folder = Folder::new("near-alone");
        fs::write(folder.0.join("shown"), "127.0.0.1\n192.0.2.1\n").unwrap();
        let goggles = UdpSocket::bind((HOME, 0)).unwrap();
        goggles
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        let port = goggles.local_addr().unwrap().port();
        let direct = Direct::open(HOME, port, folder.0.join("shown")).unwrap();
        direct.ask(&[b"who?".to_vec()]);
        let mut question = [0; 9];
        let (long, from) = goggles.recv_from(&mut question).unwrap();
        assert_eq!(&question[..long], b"who?");
        goggles.send_to(b"me", from).unwrap();
        let (end, mut said) = (Instant::now() + Duration::from_secs(5), vec![]);
        while said.is_empty() && Instant::now() < end {
            direct.hear(|message, _| said = message.to_vec());
        }
        assert_eq!(said, b"me");
    }

    #[test]
    fn those_heard_are_of_our_network_and_have_an_end() {
        let folder = Folder::new("near-heard");
        let (mut direct, now) = (direct(&folder), Instant::now());
        direct.heard([10, 0, 0, 1].into(), now);
        assert!(direct.heard.is_empty());
        for n in 0..200 {
            direct.heard([127, 0, 0, n / 2].into(), now);
        }
        assert_eq!(direct.heard.len(), MOST);
        direct.heard([127, 0, 0, 200].into(), now + QUIET);
        assert_eq!(direct.heard.len(), 1);
    }

    #[test]
    fn those_found_are_known_the_next_time() {
        let folder = Folder::new("near-shown");
        let one = |n| Ipv4Addr::new(127, 0, 0, n);
        let now = Instant::now();
        let mut first = direct(&folder);
        first.shows((1..=1).map(one), now);
        assert!(!folder.0.join("shown").exists());
        // others come a moment later
        first.shows((1..=3).map(one), now + COMES_IN);
        let mut next = direct(&folder);
        assert_eq!(next.shown, (1..=3).map(one).collect());
        // too many of them: not written all the time
        let written = |direct: &mut Direct, at| {
            let _ = fs::remove_file(folder.0.join("shown"));
            direct.shows((4..=20).map(one), now + at);
            direct.shows((4..=20).map(one), now + at + COMES_IN);
            folder.0.join("shown").exists()
        };
        assert!(written(&mut next, Duration::ZERO) && next.shown.len() == SHOWN_MOST);
        assert!(!written(&mut next, KEEPS_EVERY / 2));
        assert!(written(&mut next, 2 * KEEPS_EVERY));
    }

    #[test]
    fn it_goes_through_the_network_slowly_and_twice() {
        let ours = Ipv4Addr::new(192, 168, 1, 7);
        let mut sweep = Sweep::new(ours);
        let began = sweep.since;
        let rounds = (0..100 * 5).map(|n| n * 200);
        let mut at = |ms: u64| {
            let now = began + Duration::from_millis(ms);
            sweep.next(now).into_iter().map(move |a| (ms, a))
        };
        let all: Vec<_> = rounds.flat_map(|ms| at(ms).collect::<Vec<_>>()).collect();
        let first = all.iter().filter(|(ms, _)| *ms < 30_000).count();
        assert_eq!((first, all.len()), (253, 2 * 253));
        assert!(all.iter().all(|(_, a)| *a != ours && is_beside(ours, *a)));
        let in_a_second = |s: u64| all.iter().filter(|(ms, _)| ms / 1000 == s).count();
        assert!((0..100).all(|s| in_a_second(s) <= 21));
    }
}
