//! Over the Wi-Fi, to the goggles' own receiver for screens: encrypted, and only for those that typed the
//! goggles' code once.

use std::io;
use std::net::{Ipv4Addr, SocketAddrV4, UdpSocket};
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

use crate::capture::{Capture, Wish};
use crate::cast::{Cast, Event, Job, To};
use crate::fail::Fail;
use crate::find::{Finder, Found, AIRPLAY, GOGGLES};
use crate::keyring::Keyring;
use crate::running::Running;
use crate::sockets::GROUP;
use crate::source::{Screen, Source, Unit};
use crate::stop::Stop;
use crate::tell::{Tell, Way};
use crate::Done;

const FOUND_IN: Duration = Duration::from_secs(40);
/// For more goggles than one, when no name was given.
const OTHERS_IN: Duration = Duration::from_secs(1);
const TURN: Duration = Duration::from_millis(100);
/// Goggles that just came into the Wi-Fi are found before they take a connection. Each time takes a few seconds.
const TRIES: usize = 4;

/// More goggles than one, by name.
#[derive(Debug)]
pub struct Several(pub Vec<String>);

impl std::fmt::Display for Several {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}", self.0.join(", "))
    }
}

impl std::error::Error for Several {}
/// Nothing is sent there. It only tells which of this Mac's addresses is the one to the network.
const SOMEWHERE: (Ipv4Addr, u16) = (Ipv4Addr::new(192, 0, 2, 1), 9);

pub fn show(
    name: Option<&str>,
    to: Option<SocketAddrV4>,
    whom: To,
    wish: Wish,
    kept: &Path,
    tell: &Tell,
) -> Done {
    let ring = Arc::new(Keyring::open(kept)?);
    for tries_left in (0..TRIES).rev() {
        let goggles = match to {
            Some(address) => Found::goggles(address),
            None => find(name, kept, &ring, whom, tell)?,
        };
        match play(goggles, &ring, whom, wish.clone(), tell)? {
            Some(Fail::NotReached) if tries_left > 0 => {}
            Some(why) => return Err(why.to_string().into()),
            None => break,
        }
    }
    tell.ended();
    Ok(())
}

/// `Some`: why it was over.
fn play(
    goggles: Found,
    ring: &Arc<Keyring>,
    whom: To,
    wish: Wish,
    tell: &Tell,
) -> Result<Option<Fail>, Box<dyn std::error::Error>> {
    let (called, pictures) = (goggles.name.clone(), Arc::new(AtomicUsize::new(0)));
    let (events_to, events) = mpsc::channel();
    let cast = Cast::start(Job {
        goggles,
        name: "Mac".into(),
        ring: ring.clone(),
        screen: Arc::new(OurScreen(wish, pictures.clone())),
        to: whom,
        tell: events_to,
    })?;
    let mut since = None;
    loop {
        match events.recv_timeout(tell.every()) {
            Ok(Event::Code(true)) => cast.code(&tell.code(&called)?),
            Ok(Event::Showing) => {
                tell.shows(Way::Wifi);
                pictures.store(0, Ordering::Relaxed);
                since = Some(Instant::now());
            }
            Ok(Event::Over(Some(Fail::Closed) | None)) | Err(RecvTimeoutError::Disconnected) => {
                return Ok(None)
            }
            Ok(Event::Over(why)) => return Ok(why),
            Ok(Event::Code(false)) => {}
            Err(RecvTimeoutError::Timeout) => {
                if let Some(since) = since.as_mut().filter(|_| tell.numbers) {
                    let time = std::mem::replace(since, Instant::now()).elapsed();
                    tell.rate(pictures.swap(0, Ordering::Relaxed), time, "");
                }
            }
        }
    }
}

pub fn forget(kept: &Path) -> Done {
    Keyring::open(kept)?.forget_all()?;
    println!("All pairings removed");
    Ok(())
}

fn own_address() -> io::Result<Ipv4Addr> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0))?;
    socket.connect(SOMEWHERE)?;
    match socket.local_addr()?.ip() {
        std::net::IpAddr::V4(address) => Ok(address),
        std::net::IpAddr::V6(_) => Err(io::ErrorKind::AddrNotAvailable.into()),
    }
}

/// Asks every address of this Mac's network too: what goes to all does not always arrive.
fn find(
    name: Option<&str>,
    kept: &Path,
    ring: &Keyring,
    whom: To,
    tell: &Tell,
) -> Result<Found, Box<dyn std::error::Error>> {
    let address = own_address().map_err(|_| "No network connection")?;
    let shown = kept.join("shown");
    tell.looks();
    let finder = Finder::start(GOGGLES, address, GROUP, shown.clone())?;
    // with a version before 28 December 2026
    let older = Finder::start(AIRPLAY, address, GROUP, shown)?;
    let (begun, mut first) = (Instant::now(), None);
    while begun.elapsed() < FOUND_IN {
        thread::sleep(TURN);
        let mut all = finder.found();
        if all.is_empty() {
            all = older.found();
            all.retain(Found::is_goggles);
        }
        if all.is_empty() {
            continue;
        }
        if whom == To::TheKnown {
            all = known_first(all, |one| ring.has_called(&[&one.id, &one.name]));
        }
        let since = *first.get_or_insert_with(Instant::now);
        if let Some(one) = choose(&all, name, since.elapsed() > OTHERS_IN)? {
            return Ok(one);
        }
    }
    Err("Goggles not found. Required: same Wi-Fi, \"Screen mirroring from Mac\" on".into())
}

/// Those with the name of known ones, if there are any. The name proves nothing: that is up to the key.
fn known_first(all: Vec<Found>, is_known: impl Fn(&Found) -> bool) -> Vec<Found> {
    let known: Vec<_> = all.iter().filter(|one| is_known(one)).cloned().collect();
    match known.is_empty() {
        true => all,
        false => known,
    }
}

/// `all_in`: no others are to be expected.
fn choose(all: &[Found], name: Option<&str>, all_in: bool) -> Result<Option<Found>, Several> {
    if let Some(name) = name {
        return Ok(all
            .iter()
            .find(|one| one.name.eq_ignore_ascii_case(name))
            .cloned());
    }
    match all {
        [one] if all_in => Ok(Some(one.clone())),
        [_, _, ..] => Err(Several(all.iter().map(|one| one.name.clone()).collect())),
        _ => Ok(None),
    }
}

/// This Mac's screen. The pictures are counted.
struct OurScreen(Wish, Arc<AtomicUsize>);

impl Screen for OurScreen {
    fn start(&self, to: Arc<Source>) -> Result<Running, String> {
        let mut capture = Capture::start(&self.0).map_err(|e| e.to_string())?;
        let stop = Stop::default();
        let (until, pictures) = (stop.clone(), self.1.clone());
        // a picture comes at least every 0.2 s, then it looks
        let run = move || {
            while !until.is_over() {
                match capture.next() {
                    Ok(Some(picture)) => {
                        to.came(Unit::new(picture.parameters, &picture.data));
                        pictures.fetch_add(1, Ordering::Relaxed);
                    }
                    Ok(None) => return to.end(),
                    Err(e) => {
                        eprintln!("Video stream error: {e}");
                        return to.end();
                    }
                }
            }
        };
        Running::start(stop, run).map_err(|e| e.to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn goggles(name: &str) -> Found {
        Found {
            name: name.into(),
            ..Found::goggles("192.168.1.7:7000".parse().unwrap())
        }
    }

    #[test]
    fn the_only_ones_or_the_ones_with_the_name() {
        let both = [goggles("Attic"), goggles("Barn")];
        let name = |one: Option<Found>| one.map(|one| one.name);
        assert_eq!(
            name(choose(&both, Some("barn"), false).unwrap()).unwrap(),
            "Barn"
        );
        assert_eq!(name(choose(&both, Some("Den"), true).unwrap()), None);
        let several = choose(&both, None, true).unwrap_err();
        assert_eq!(several.0, ["Attic", "Barn"]);
        assert_eq!(name(choose(&both[..1], None, false).unwrap()), None);
        assert_eq!(
            name(choose(&both[..1], None, true).unwrap()).unwrap(),
            "Attic"
        );
    }

    #[test]
    fn known_ones_come_before_others_with_goggles() {
        let both = || vec![goggles("Attic"), goggles("Barn")];
        assert_eq!(
            known_first(both(), |one| one.name == "Barn"),
            [goggles("Barn")]
        );
        assert_eq!(known_first(both(), |_| false).len(), 2);
    }

    #[test]
    fn others_are_not_goggles() {
        assert!(goggles("Attic").is_goggles());
        let other = Found {
            features: 1 << 7,
            ..goggles("Den")
        };
        assert!(!other.is_goggles());
    }
}
