//! Screens for made-up goggles, all on this computer.

use std::io::Write;
use std::net::{SocketAddr, SocketAddrV4, TcpListener};
use std::sync::atomic::Ordering;
use std::sync::mpsc::{self, Receiver};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

use super::{Cast, Event, Job, To};
use crate::find::Found;
use crate::keyring::Keyring;
use crate::running::Running;
use crate::source::{Screen, Source, Unit};
use crate::stop::Stop;
use crate::testing::goggles::{Goggles, Moods, CODE};
use crate::testing::{marked, Folder, PARTS};

const SOON: Duration = Duration::from_secs(20);
const ASKS: Moods = Moods {
    asks_for_code: true,
    refuses: None,
};

/// A key picture and nine others, again and again.
struct Video {
    /// It ends at once.
    fails: bool,
}

impl Screen for Video {
    fn start(&self, to: Arc<Source>) -> Result<Running, String> {
        let stop = Stop::default();
        let (until, fails) = (stop.clone(), self.fails);
        let [sps, pps, key, other] = PARTS;
        let play = move || {
            if fails {
                return to.end();
            }
            for n in (0..10).cycle() {
                if until.is_over() {
                    return;
                }
                to.came(match n {
                    0 => Unit::new(marked(&[sps, pps]), &marked(&[key])),
                    _ => Unit::new(vec![], &marked(&[other])),
                });
                thread::sleep(Duration::from_millis(5));
            }
        };
        Running::start(stop, play).map_err(|e| e.to_string())
    }
}

fn ring(folder: &Folder) -> Arc<Keyring> {
    Arc::new(Keyring::open(&folder.0.join("mac")).unwrap())
}

fn goggles(folder: &Folder, moods: Moods) -> Goggles {
    Goggles::start(&folder.0.join("goggles"), moods)
}

fn cast(to: To, address: SocketAddrV4, ring: &Arc<Keyring>) -> (Cast, Receiver<Event>) {
    cast_of(Video { fails: false }, to, address, ring)
}

fn cast_of(
    video: Video,
    to: To,
    address: SocketAddrV4,
    ring: &Arc<Keyring>,
) -> (Cast, Receiver<Event>) {
    let (tell, events) = mpsc::channel();
    let job = Job {
        goggles: Found {
            id: "AA:01".into(),
            name: "Attic".into(),
            ..Found::goggles(address)
        },
        name: "Mac".into(),
        ring: ring.clone(),
        screen: Arc::new(video),
        to,
        tell,
    };
    (Cast::start(job).unwrap(), events)
}

fn waits_for_code(events: &Receiver<Event>) {
    match events.recv_timeout(SOON).unwrap() {
        Event::Code(true) => {}
        Event::Over(why) => panic!("over: {why:?}"),
        _ => panic!("no code asked for"),
    }
}

/// `Err`: why it ended.
fn shows(events: &Receiver<Event>) -> Result<(), String> {
    loop {
        match events.recv_timeout(SOON).unwrap() {
            Event::Showing => return Ok(()),
            Event::Over(why) => return Err(why.map(|why| why.to_string()).unwrap_or_default()),
            Event::Code(_) => {}
        }
    }
}

fn until(what: &str, done: impl Fn() -> bool) {
    let end = Instant::now() + SOON;
    while !done() {
        assert!(Instant::now() < end, "not {what}");
        thread::sleep(Duration::from_millis(5));
    }
}

/// Paired once, with the code.
fn paired(goggles: &Goggles, mac: &Arc<Keyring>) {
    let (one, events) = cast(To::TheKnown, goggles.address, mac);
    waits_for_code(&events);
    one.code(CODE);
    shows(&events).unwrap();
}

#[test]
fn nothing_is_shown_to_goggles_that_ask_for_no_code() {
    let folder = Folder::new("cast-open");
    let moods = Moods {
        asks_for_code: false,
        ..ASKS
    };
    let (open, mac) = (goggles(&folder, moods), ring(&folder));
    for to in [To::TheKnown, To::OneMore] {
        let (_cast, events) = cast(to, open.address, &mac);
        assert!(shows(&events).unwrap_err().contains("without pairing code"));
    }
    assert!(open.pictures() == 0 && mac.count() == 0);
}

#[test]
fn everything_arrives_and_it_says_goodbye() {
    let folder = Folder::new("cast-all");
    let (goggles, mac) = (goggles(&folder, ASKS), ring(&folder));
    let (one, events) = cast(To::TheKnown, goggles.address, &mac);
    waits_for_code(&events);
    one.code(CODE);
    shows(&events).unwrap();
    until("shown", || goggles.pictures() > 12);
    let count = |of: &std::sync::atomic::AtomicUsize| of.load(Ordering::Relaxed);
    until("told the time", || count(&goggles.seen.times) == 1);
    until("answered", || count(&goggles.seen.events) == 1);
    until("still there", || goggles.was_asked("POST /feedback"));
    let packets = goggles.seen.packets.lock().unwrap().clone();
    let [sps, pps, key, other] = PARTS;
    let has = |all: &[u8], part: &[u8]| all.windows(part.len()).any(|w| w == part);
    assert!(packets[0].0 == 1 && has(&packets[0].1, sps) && has(&packets[0].1, pps));
    assert_eq!(packets[1], (0, [&[0, 0, 0, 3], key].concat()));
    assert_eq!(packets[2], (0, [&[0, 0, 0, 2], other].concat()));
    assert!(!goggles.was_asked("TEARDOWN"));
    drop(one);
    assert!(goggles.was_asked("RECORD") && goggles.was_asked("TEARDOWN"));
}

#[test]
fn only_the_goggles_whose_key_it_has_get_the_screen() {
    let (folder, other) = (Folder::new("cast-known"), Folder::new("cast-other"));
    let (goggles_known, mac) = (goggles(&folder, ASKS), ring(&folder));
    paired(&goggles_known, &mac);
    // the next time without a code
    let (one, events) = cast(To::TheKnown, goggles_known.address, &mac);
    shows(&events).unwrap();
    assert_eq!(goggles_known.seen.codes.load(Ordering::Relaxed), 1);
    drop(one);

    // the same name and number, but another key, with and without a code
    for asks_for_code in [true, false] {
        let moods = Moods {
            asks_for_code,
            ..ASKS
        };
        let stranger = goggles(&other, moods);
        let (_cast, events) = cast(To::TheKnown, stranger.address, &mac);
        assert!(shows(&events).unwrap_err().contains("Unknown goggles"));
        assert_eq!(stranger.seen.codes.load(Ordering::Relaxed), 0);
        assert_eq!(stranger.pictures(), 0);
    }
    assert_eq!(mac.count(), 1);

    // its own ones may forget the Mac: they have proven who they are, and ask again
    goggles_known.ring.forget_all().unwrap();
    paired(&goggles_known, &mac);
}

#[test]
fn a_wrong_code_shows_nothing_and_more_goggles_need_theirs() {
    let (folder, other) = (Folder::new("cast-wrong"), Folder::new("cast-more"));
    let (first, mac) = (goggles(&folder, ASKS), ring(&folder));
    let (one, events) = cast(To::TheKnown, first.address, &mac);
    waits_for_code(&events);
    one.code("0428");
    assert!(shows(&events).unwrap_err().contains("Wrong code"));
    assert!(first.pictures() == 0 && mac.count() == 0);

    mac.remember(b"others", [7; 32], &[]).unwrap();
    let more = goggles(&other, ASKS);
    let (two, events) = cast(To::OneMore, more.address, &mac);
    waits_for_code(&events);
    two.code(CODE);
    assert!(shows(&events).is_ok() && mac.count() == 2);
}

#[test]
fn what_goes_wrong_is_told() {
    let folder = Folder::new("cast-told");
    let mac = ring(&folder);
    let moods = Moods {
        refuses: Some(403),
        ..ASKS
    };
    let busy = goggles(&folder, moods);
    let (one, events) = cast(To::TheKnown, busy.address, &mac);
    waits_for_code(&events);
    one.code(CODE);
    assert!(shows(&events).unwrap_err().contains("drone connected"));
    let fine = goggles(&folder, ASKS);
    let (_two, events) = cast_of(Video { fails: true }, To::TheKnown, fine.address, &mac);
    assert_eq!(shows(&events).unwrap_err(), crate::capture::NO_SCREEN);
}

/// A byte now and then.
#[test]
fn goggles_that_only_trickle_hold_nobody() {
    let folder = Folder::new("cast-trickles");
    let slow = TcpListener::bind("127.0.0.1:0").unwrap();
    let SocketAddr::V4(address) = slow.local_addr().unwrap() else {
        panic!("not an address of version 4");
    };
    thread::spawn(move || {
        for stream in slow.incoming() {
            let mut stream = stream.unwrap();
            thread::spawn(move || {
                while stream.write_all(b"R").is_ok() {
                    thread::sleep(Duration::from_millis(100));
                }
            });
        }
    });
    let mac = ring(&folder);
    let (one, _events) = cast(To::TheKnown, address, &mac);
    thread::sleep(Duration::from_millis(500));
    let begun = Instant::now();
    drop(one);
    assert!(begun.elapsed() < Duration::from_secs(1));
    let (_two, events) = cast(To::TheKnown, address, &mac);
    assert!(shows(&events).unwrap_err().contains("not responding"));
}

#[test]
fn it_can_be_ended_while_it_waits() {
    let folder = Folder::new("cast-waits");
    let theirs = goggles(&folder, ASKS);
    let (one, events) = cast(To::TheKnown, theirs.address, &ring(&folder));
    waits_for_code(&events);
    let begun = Instant::now();
    drop(one);
    assert!(begun.elapsed() < Duration::from_secs(1));
    assert_eq!(shows(&events), Err(String::new()));
}
