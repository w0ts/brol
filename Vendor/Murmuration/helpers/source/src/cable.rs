//! Over the USB cable, to PC display on the goggles. `adb` carries it.

use std::collections::VecDeque;
use std::error::Error;
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, TcpStream};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError};
use std::thread;
use std::time::{Duration, Instant};

use crate::adb::{adb, ask, is_own_trouble, Away};
use crate::capture::{Capture, Wish, NO_SCREEN};
use crate::tell::{Count, Tell, Way};
use crate::wire::{self, Said, Shown};
use crate::Done;

const SOCKET: &str = "localfilesystem:/data/tinkerglass/run/pcdisplay/stream.sock";
/// Also before our services run.
const OURS: &str = "test -d /data/tinkerglass && echo yes";
const YES: &str = "yes";
/// The services' program that runs now: there can be more than one version on the goggles.
const PROGRAM: &str =
    "ls -l /proc/[0-9]*/exe 2>/dev/null | grep -m1 -o '/[^ ]*/tinkerglass_plugins$'";
/// Which PC display this is made for.
const PAIR: &str = "tg-pcdisplay-pair=1";
const ANSWERS_IN: Duration = Duration::from_secs(8);
/// On their way and not shown yet. With more this Mac takes no new ones, so that the picture stays young.
const AHEAD_MAX: usize = 4;
/// Not every picture is reported.
const CATCHES_UP_IN: Duration = Duration::from_millis(100);
const KEPT_MAX: usize = 1000;
const MESSAGE_MAX: usize = 1 << 20;

pub struct Goggles {
    serial: String,
}

/// Those that let us in, over USB: `adb` can have goggles in the Wi-Fi too.
fn listed(all: &str) -> impl Iterator<Item = &str> {
    all.lines().filter_map(|line| {
        let mut words = line.split_whitespace();
        let serial = words.next()?;
        let is_open = words.next() == Some("device");
        (is_open && words.any(|word| word.starts_with("usb:"))).then_some(serial)
    })
}

impl Goggles {
    /// The first ones that are ours: a phone may be there too.
    pub fn find() -> Result<Self, Away> {
        let (is_good, all) = adb(&["devices", "-l"])?;
        if !is_good {
            return Err(Away::Silent);
        }
        let mut why = Away::NoGoggles;
        for serial in listed(&all) {
            match ask(serial, OURS) {
                Ok(said) if said == YES => {
                    return Ok(Goggles {
                        serial: serial.into(),
                    })
                }
                Ok(_) => {}
                Err(e) => why = e,
            }
        }
        Err(why)
    }

    /// The services' program, when they run.
    pub fn program(&self) -> Result<String, Away> {
        let program = ask(&self.serial, PROGRAM)?;
        match program.starts_with('/') {
            true => Ok(program),
            false => Err(Away::NotRunning),
        }
    }

    fn adb(&self, words: &[&str]) -> Result<String, Box<dyn Error>> {
        match adb(&[&["-s", &self.serial], words].concat())? {
            (true, said) => Ok(said),
            (false, said) if is_own_trouble(&said) => Err(Away::Silent.into()),
            (false, said) => Err(said.into()),
        }
    }

    /// PC display's own service decides whether it may.
    fn connect(&self) -> Result<TcpStream, Box<dyn Error>> {
        let program = self.program()?;
        let asks = format!("TG_PAIR={PAIR} {program} pcdisplay --ask -1 -H");
        self.adb(&["shell", &asks])?;
        let port = self.adb(&["forward", "tcp:0", SOCKET])?.parse()?;
        let stream = TcpStream::connect((Ipv4Addr::LOCALHOST, port));
        // the connection stays without it
        self.adb(&["forward", "--remove", &format!("tcp:{port}")])?;
        let stream = stream?;
        stream.set_nodelay(true)?;
        stream.set_write_timeout(Some(ANSWERS_IN))?;
        Ok(stream)
    }

    pub fn show(&self, wish: &Wish, tell: &Tell) -> Done {
        let mut stream = self.connect()?;
        let said = listen(stream.try_clone()?);
        let begun = Instant::now();
        stream.write_all(&wire::ping(1))?;
        stream.write_all(&wire::configure())?;
        configured(&said)?;
        let mut capture = Capture::start(wish)?;
        tell.shows(Way::Cable);
        let mut flow = Flow::default();
        let mut count = Count::new();
        loop {
            let picture = capture.next()?.ok_or(NO_SCREEN)?;
            let taken = begun.elapsed().saturating_sub(picture.age);
            let time = (taken.as_micros() as u64).max(flow.last + 1);
            if !flow.make_room(&said, begun) {
                break;
            }
            flow.sent(time);
            count.one();
            if let Some((pictures, time)) = count.due(tell.every()).filter(|_| tell.numbers) {
                tell.rate(pictures, time, &flow.numbers());
            }
            let message = wire::video(time, &picture.parameters, &picture.data);
            if let Err(e) = stream.write_all(&message) {
                return match e.kind() {
                    io::ErrorKind::BrokenPipe | io::ErrorKind::ConnectionReset => {
                        tell.ended();
                        Ok(())
                    }
                    _ => Err(e.into()),
                };
            }
        }
        tell.ended();
        Ok(())
    }
}

fn configured(said: &Receiver<Heard>) -> Done {
    let end = Instant::now() + ANSWERS_IN;
    loop {
        match said.recv_timeout(end.saturating_duration_since(Instant::now())) {
            Ok((_, Said::Configured(0))) => return Ok(()),
            Ok((_, Said::Configured(n))) => {
                return Err(format!("Display error on the goggles (code {n})").into())
            }
            Ok(_) => {}
            Err(_) => return Err("PC display not responding".into()),
        }
    }
}

/// When, and what.
type Heard = (Instant, Said);

/// Everything that the goggles say. The channel closes with the connection.
fn listen(mut stream: TcpStream) -> Receiver<Heard> {
    let (tell, said) = mpsc::channel();
    thread::spawn(move || {
        while let Ok(message) = next(&mut stream) {
            if tell.send((Instant::now(), wire::read(&message))).is_err() {
                return;
            }
        }
    });
    said
}

fn next(stream: &mut impl Read) -> io::Result<Vec<u8>> {
    let mut head = [0; 4];
    stream.read_exact(&mut head)?;
    let long = u32::from_be_bytes(head) as usize;
    if long > MESSAGE_MAX {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let mut message = vec![0; long];
    stream.read_exact(&mut message)?;
    Ok(message)
}

/// The pictures between here and the panel.
#[derive(Default)]
struct Flow {
    ahead: VecDeque<u64>,
    last: u64,
    delays: Vec<u64>,
    decodes: Vec<u64>,
    dropped: u64,
}

impl Flow {
    fn sent(&mut self, time: u64) {
        self.last = time;
        self.ahead.push_back(time);
    }

    /// `false`: the goggles have ended it.
    fn make_room(&mut self, said: &Receiver<Heard>, begun: Instant) -> bool {
        let end = Instant::now() + CATCHES_UP_IN;
        loop {
            let wait = match self.ahead.len() < AHEAD_MAX {
                true => Duration::ZERO,
                false => end.saturating_duration_since(Instant::now()),
            };
            match said.recv_timeout(wait) {
                Ok((at, Said::Shown(shown))) => {
                    self.shown(&shown, at.duration_since(begun).as_micros() as u64);
                }
                Ok(_) => {}
                Err(RecvTimeoutError::Disconnected) => return false,
                Err(RecvTimeoutError::Timeout) => break,
            }
        }
        if self.ahead.len() >= AHEAD_MAX {
            self.ahead.clear();
        }
        true
    }

    fn shown(&mut self, shown: &Shown, now: u64) {
        self.ahead.retain(|time| *time > shown.time);
        self.dropped = shown.dropped;
        self.delays.push(now.saturating_sub(shown.time));
        self.decodes.push(shown.decode_us);
        // nobody asks for the numbers
        if self.delays.len() > KEPT_MAX {
            self.delays.clear();
            self.decodes.clear();
        }
    }

    /// Since the last time. The way back of the report is in the delay.
    fn numbers(&mut self) -> String {
        let (middle, worst) = spread(&mut self.delays);
        let (decode, _) = spread(&mut self.decodes);
        self.delays.clear();
        self.decodes.clear();
        format!(", latency {middle:.0} ms (95 %: {worst:.0} ms), decoding {decode:.1} ms, dropped frames {}", self.dropped)
    }
}

/// The middle one, and the one that 19 of 20 are below. In milliseconds.
fn spread(all: &mut [u64]) -> (f64, f64) {
    all.sort_unstable();
    let at = |part: usize| {
        all.get(all.len() * part / 20)
            .map_or(0.0, |us| *us as f64 / 1000.0)
    };
    (at(10), at(19))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(time: u64) -> Heard {
        let shown = Shown {
            time,
            ..Shown::default()
        };
        (Instant::now(), Said::Shown(shown))
    }

    #[test]
    fn only_devices_that_let_us_in() {
        let all = "List of devices attached\n\
                   ATTIC          device usb:1048576X product:a transport_id:1\n\
                   BARN           unauthorized usb:2097152X transport_id:2\n\
                   192.168.1.7:5555 device product:a transport_id:3\n\
                   CELLAR         device usb:3145728X transport_id:4\n";
        assert_eq!(listed(all).collect::<Vec<_>>(), ["ATTIC", "CELLAR"]);
    }

    #[test]
    fn it_waits_until_the_goggles_have_caught_up_but_not_for_ever() {
        let (tell, said) = mpsc::channel();
        let (mut flow, begun) = (Flow::default(), Instant::now());
        (1..=AHEAD_MAX as u64).for_each(|time| flow.sent(time));
        tell.send(shown(2)).unwrap();
        assert!(flow.make_room(&said, begun) && flow.ahead == [3, 4]);
        assert!(begun.elapsed() < CATCHES_UP_IN);
        (5..=6).for_each(|time| flow.sent(time));
        assert!(flow.make_room(&said, begun) && flow.ahead.is_empty());
        assert!(begun.elapsed() >= CATCHES_UP_IN);
        drop(tell);
        assert!(!flow.make_room(&said, begun));
    }

    #[test]
    fn the_middle_and_the_slow_ones() {
        let mut all: Vec<u64> = (0..100).rev().map(|n| n * 1000).collect();
        assert_eq!(spread(&mut all), (50.0, 95.0));
        assert_eq!(spread(&mut []), (0.0, 0.0));
    }
}
