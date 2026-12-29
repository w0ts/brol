//! One pair of goggles shows this screen: getting in, asking for the display, and the pictures until somebody has enough.

use std::io::{self, Write};
use std::net::{SocketAddrV4, TcpStream, UdpSocket};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant};

use rustix::net::sockopt;

use crate::client::{connect, Client};
use crate::clock::Clock;
use crate::fail::Fail;
use crate::find::Found;
use crate::keyring::{uuid, Keyring};
use crate::line::Line;
use crate::packet::{beat, Packer};
use crate::pair;
use crate::plist::{dict, int, text, Value};
use crate::random::random;
use crate::rtsp;
use crate::running::Running;
use crate::seal::picture_key;
use crate::source::{Next, Screen, Source};
use crate::stop::Stop;

/// Long enough to look at the goggles and type.
const TYPES_IN: Duration = Duration::from_secs(120);
const TURN: Duration = Duration::from_millis(200);
const STARTS_IN: Duration = Duration::from_secs(10);
const SAYS_EVERY: Duration = Duration::from_secs(2);
const BEATS_EVERY: Duration = Duration::from_secs(1);
/// Later it is no live picture any more.
const TAKES_IN: Duration = Duration::from_secs(4);
/// What waits in the system waits longer than what is with us, and cannot be thrown away.
const ON_ITS_WAY_MAX: usize = 192 << 10;
/// The kind of stream that the goggles take a screen in.
const SCREEN: i32 = 110;
/// In what the goggles say of themselves: a code is needed.
const SHOWS_CODE: i128 = 1 << 9;

pub enum Event {
    /// The goggles show a code, or it is over with that.
    Code(bool),
    Showing,
    /// With the reason when the user did not end it.
    Over(Option<Fail>),
}

/// Who gets the pictures.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum To {
    /// Nobody but the ones whose key we have. When we have none: the first ones that prove to know the code.
    TheKnown,
    /// More goggles, with a code.
    OneMore,
}

pub struct Job {
    pub goggles: Found,
    /// This computer's, for the goggles' display.
    pub name: String,
    pub ring: Arc<Keyring>,
    pub screen: Arc<dyn Screen>,
    pub to: To,
    pub tell: Sender<Event>,
}

/// Runs until this is dropped, or [`Event::Over`].
pub struct Cast {
    codes: Sender<String>,
    _running: Running,
}

impl Cast {
    pub fn start(job: Job) -> io::Result<Self> {
        let (codes, typed) = mpsc::channel();
        let stop = Stop::default();
        let run = Run {
            job,
            typed,
            stop: stop.clone(),
        };
        Ok(Cast {
            codes,
            _running: Running::start(stop, move || run.run())?,
        })
    }

    pub fn code(&self, code: &str) {
        // it may be over by now
        let _ = self.codes.send(code.into());
    }
}

struct Run {
    job: Job,
    typed: Receiver<String>,
    stop: Stop,
}

/// Goggles that let us in.
struct Inside {
    client: Client,
    shared: Vec<u8>,
}

/// Everything that runs beside the pictures. It ends from the top.
struct Session {
    /// Says goodbye when it ends.
    talk: Running,
    pictures: TcpStream,
    beside: Vec<Running>,
    /// The goggles have enough.
    left: Stop,
}

impl Run {
    fn run(&self) {
        let why = self.show().err().filter(|_| !self.stop.is_over());
        self.say(Event::Over(why));
    }

    /// Whoever listens may be gone already.
    fn say(&self, event: Event) {
        let _ = self.job.tell.send(event);
    }

    fn call(&self) -> Result<Client, Fail> {
        Client::connect(self.job.goggles.address, &self.job.name, &self.stop)
    }

    fn get_in(&self) -> Result<Inside, Fail> {
        let mut client = self.call()?;
        let info = client.get("/info")?.good()?.list();
        let flags = info.get("statusFlags").and_then(Value::int).unwrap_or(0);
        if self.job.ring.count() > 0 {
            match pair::again(&mut client, &self.job.ring) {
                Ok(shared) => return inside(client, shared),
                Err(Fail::NotPaired) if self.job.to == To::TheKnown => return Err(Fail::Stranger),
                Err(Fail::NotPaired | Fail::Forgotten) => {}
                Err(fail) => return Err(fail),
            }
        }
        drop(client);
        if flags & SHOWS_CODE == 0 {
            return Err(Fail::AsksNoCode);
        }
        let called = [self.job.goggles.id.as_str(), self.job.goggles.name.as_str()];
        let was_paired = self.job.ring.has_called(&called);
        let done = pair::with_code(&mut self.call()?, &self.job.ring, &called, || self.code());
        done.map_err(|fail| match fail {
            Fail::Refused if was_paired => Fail::NotPaired,
            other => other,
        })?;
        let mut client = self.call()?;
        let shared = pair::again(&mut client, &self.job.ring)?;
        inside(client, shared)
    }

    fn code(&self) -> Result<String, Fail> {
        // one from before is not for these goggles
        while self.typed.try_recv().is_ok() {}
        self.say(Event::Code(true));
        let end = Instant::now() + TYPES_IN;
        let code = loop {
            if self.stop.is_over() {
                break Err(Fail::Stopped);
            }
            if Instant::now() > end {
                break Err(Fail::NoCode);
            }
            match self.typed.recv_timeout(TURN) {
                Ok(code) => break Ok(code),
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => break Err(Fail::Stopped),
            }
        };
        self.say(Event::Code(false));
        code
    }

    fn show(&self) -> Result<(), Fail> {
        let Inside { mut client, shared } = self.get_in()?;
        let id = u64::from_be_bytes(random()?) >> 2 | 1;
        let clock = Clock::new();
        let uri = |id: u64| format!("rtsp://{}/{id}", self.job.goggles.address);
        let whole = uri(id >> 1 | 1);
        let asked = self.ask(&mut client, clock, &whole, &shared);
        let asked = asked.and_then(|beside| {
            let pictures = self.screen(&mut client, &uri(id), id)?;
            client.session("RECORD", &whole, None)?.good()?;
            Ok((beside, pictures))
        });
        let (beside, pictures) = match asked {
            Ok(asked) => asked,
            Err(fail) => {
                client.goodbye(&whole);
                return Err(fail);
            }
        };
        let left = Stop::default();
        let session = Session {
            talk: talk(client, whole, left.clone())?,
            pictures,
            beside,
            left,
        };
        let done = self.pictures(&session, Packer::new(&picture_key(&shared, id)), clock);
        drop(session.talk);
        drop(session.beside);
        done
    }

    /// For a session. Gives what has to run beside it.
    fn ask(
        &self,
        client: &mut Client,
        clock: Clock,
        uri: &str,
        shared: &[u8],
    ) -> Result<Vec<Running>, Fail> {
        let socket = UdpSocket::bind((client.address()?.ip(), 0))?;
        let wish = dict([
            ("deviceID", text(&self.job.ring.device)),
            ("sessionUUID", text(&uuid()?)),
            ("name", text(&self.job.name)),
            ("isScreenMirroringSession", Value::Bool(true)),
            ("timingProtocol", text("NTP")),
            ("timingPort", int(socket.local_addr()?.port())),
        ]);
        let mut beside = vec![tell_time(socket, clock, self.job.goggles.address)?];
        let answer = client.session("SETUP", uri, Some(&wish))?.good()?;
        if let Some(port) = port(&answer.list(), "eventPort") {
            beside.push(self.events(port, shared)?);
        }
        Ok(beside)
    }

    /// Asks for the display itself, and connects to it.
    fn screen(&self, client: &mut Client, uri: &str, id: u64) -> Result<TcpStream, Fail> {
        let screen = dict([("type", int(SCREEN)), ("streamConnectionID", int(id))]);
        let wish = dict([("streams", Value::List(vec![screen]))]);
        let answer = client.session("SETUP", uri, Some(&wish))?.good()?.list();
        let streams = answer.get("streams").and_then(Value::list);
        let mut streams = streams.unwrap_or_default().iter();
        let screen = streams.find(|s| s.get("type") == Some(&int(SCREEN)));
        let port = screen.and_then(|s| port(s, "dataPort"));
        let stream = self.connect(port.ok_or(Fail::Nonsense)?)?;
        stream.set_write_timeout(Some(TAKES_IN))?;
        sockopt::set_socket_send_buffer_size(&stream, ON_ITS_WAY_MAX).map_err(io::Error::from)?;
        self.stop.add(&stream)?;
        Ok(stream)
    }

    fn connect(&self, port: u16) -> Result<TcpStream, Fail> {
        let to = SocketAddrV4::new(*self.job.goggles.address.ip(), port);
        connect(to, &self.stop)
    }

    /// What the goggles want to tell. Each has to be answered.
    fn events(&self, port: u16, shared: &[u8]) -> Result<Running, Fail> {
        let (stream, stop) = (self.connect(port)?, Stop::default());
        stop.add(&stream)?;
        let mut line = Line::new(stream);
        line.encrypt_with(
            shared,
            b"Events-Salt",
            b"Events-Write-Encryption-Key",
            b"Events-Read-Encryption-Key",
        )?;
        let running = Running::start(stop, move || {
            while let Ok(Some(event)) = line.next() {
                if line.send(&rtsp::fine(&event)).is_err() {
                    return;
                }
            }
        })?;
        Ok(running)
    }

    fn pictures(&self, session: &Session, mut to: Packer, clock: Clock) -> Result<(), Fail> {
        let source = Arc::new(Source::default());
        let _screen = self.job.screen.start(source.clone()).map_err(|why| {
            eprintln!("{why}");
            Fail::NoPicture
        })?;
        let (begun, mut last) = (Instant::now(), None::<Instant>);
        let mut goggles = &session.pictures;
        while !self.stop.is_over() {
            if session.left.is_over() {
                return Err(Fail::Closed);
            }
            match source.next(TURN) {
                Next::Unit(unit) => {
                    let packets = to.pack(&unit, clock.stamp(unit.at))?;
                    goggles.write_all(&packets)?;
                    if last.is_none() && !packets.is_empty() {
                        self.say(Event::Showing);
                        last = Some(Instant::now());
                    }
                }
                Next::Ended => return Err(Fail::NoPicture),
                Next::Nothing if last.is_none() && begun.elapsed() > STARTS_IN => {
                    return Err(Fail::NoPicture);
                }
                Next::Nothing => {}
            }
            if last.is_some_and(|l| l.elapsed() >= BEATS_EVERY) {
                goggles.write_all(&beat())?;
                last = Some(Instant::now());
            }
        }
        Ok(())
    }
}

fn inside(mut client: Client, shared: Vec<u8>) -> Result<Inside, Fail> {
    client.encrypt(&shared)?;
    Ok(Inside { client, shared })
}

/// Tells the goggles every 2 s that we are there. At the end it says goodbye.
fn talk(mut client: Client, uri: String, left: Stop) -> io::Result<Running> {
    let stop = Stop::default();
    let until = stop.clone();
    Running::start(stop, move || {
        while !until.is_over() {
            match client.session("POST", "/feedback", None) {
                Ok(_) => {}
                // while they owe us an answer: goodbye all the same
                Err(Fail::Stopped) => break,
                Err(_) => return left.end(),
            };
            let next = Instant::now() + SAYS_EVERY;
            while !until.is_over() && Instant::now() < next {
                thread::sleep(TURN / 2);
            }
        }
        client.goodbye(&uri);
    })
}

fn tell_time(socket: UdpSocket, clock: Clock, goggles: SocketAddrV4) -> io::Result<Running> {
    let stop = Stop::default();
    let until = stop.clone();
    Running::start(stop, move || {
        if let Err(e) = clock.serve(&socket, (*goggles.ip()).into(), &until) {
            eprintln!("telling the goggles our time ended: {e}");
        }
    })
}

fn port(from: &Value, name: &str) -> Option<u16> {
    let port = u16::try_from(from.get(name)?.int()?).ok()?;
    (port > 0).then_some(port)
}

#[cfg(test)]
#[path = "cast_tests.rs"]
mod tests;
