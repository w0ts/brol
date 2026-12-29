//! Our requests to the goggles, one after the other, and their answers.

use std::io;
use std::net::{SocketAddr, SocketAddrV4, TcpStream};
use std::time::{Duration, Instant};

use rustix::event::{poll, PollFd, PollFlags, Timespec};
use rustix::io::{fcntl_setfd, Errno, FdFlags};
use rustix::net::{self, AddressFamily, SocketType};

use crate::fail::Fail;
use crate::line::Line;
use crate::plist::{self, Value};
use crate::rtsp::{Bad, BYTES, LIST};
use crate::stop::Stop;

const CONNECTS_IN: Duration = Duration::from_secs(5);
const ANSWERS_IN: Duration = Duration::from_secs(30);
const GOODBYE_IN: Duration = Duration::from_secs(2);
/// From the first byte of an answer to the last.
const REST_IN: Duration = Duration::from_secs(5);
const TURN: Timespec = Timespec {
    tv_sec: 0,
    tv_nsec: 200_000_000,
};
const HEAD_MAX: usize = 8 << 10;
const BODY_MAX: usize = 256 << 10;
const AGENT: &str = concat!("tg-mirror/", env!("CARGO_PKG_VERSION"));

#[derive(Debug, PartialEq)]
pub struct Response {
    pub code: u16,
    heads: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Response {
    pub fn head(&self, name: &str) -> Option<&str> {
        let found = self
            .heads
            .iter()
            .find(|(n, _)| n.eq_ignore_ascii_case(name));
        found.map(|(_, value)| value.as_str())
    }

    /// Without the ones that are refused.
    pub fn good(self) -> Result<Self, Fail> {
        match self.code {
            200..=299 => Ok(self),
            _ => Err(Fail::Refused),
        }
    }

    /// Empty when there is none.
    pub fn list(&self) -> Value {
        plist::read(&self.body).unwrap_or(Value::Dict(vec![]))
    }
}

/// The first answer and its length. `None`: more has to come.
fn parse(from: &[u8]) -> Result<Option<(Response, usize)>, Bad> {
    let window = &from[..from.len().min(HEAD_MAX)];
    let Some(end) = window.windows(4).position(|w| w == b"\r\n\r\n") else {
        return if from.len() < HEAD_MAX {
            Ok(None)
        } else {
            Err(Bad)
        };
    };
    let head = std::str::from_utf8(&from[..end]).map_err(|_| Bad)?;
    let mut lines = head.split("\r\n");
    let mut first = lines.next().unwrap_or_default().splitn(3, ' ');
    let (protocol, code) = (first.next().unwrap_or_default(), first.next().ok_or(Bad)?);
    if !["RTSP/1.0", "HTTP/1.1"].contains(&protocol) {
        return Err(Bad);
    }
    let code = code.parse().map_err(|_| Bad)?;
    let mut heads = vec![];
    for line in lines {
        let (name, value) = line.split_once(':').ok_or(Bad)?;
        heads.push((name.to_string(), value.trim().to_string()));
    }
    let mut response = Response {
        code,
        heads,
        body: vec![],
    };
    let long = match response.head("content-length") {
        Some(long) => long.parse::<usize>().map_err(|_| Bad)?,
        None => 0,
    };
    if long > BODY_MAX {
        return Err(Bad);
    }
    let start = end + 4;
    let Some(body) = from.get(start..start + long) else {
        return Ok(None);
    };
    response.body = body.into();
    Ok(Some((response, start + long)))
}

pub struct Client {
    line: Line,
    stream: TcpStream,
    sequence: u32,
    /// This computer's.
    name: String,
    /// Ends every wait.
    stop: Stop,
    patience: Duration,
}

impl Client {
    pub fn connect(to: SocketAddrV4, name: &str, stop: &Stop) -> Result<Self, Fail> {
        let stream = connect(to, stop)?;
        stream.set_read_timeout(Some(REST_IN))?;
        stream.set_write_timeout(Some(REST_IN))?;
        Ok(Client {
            line: Line::new(stream.try_clone()?),
            stream,
            sequence: 0,
            name: name.into(),
            stop: stop.clone(),
            patience: ANSWERS_IN,
        })
    }

    /// Our own address on the way there.
    pub fn address(&self) -> io::Result<SocketAddr> {
        self.stream.local_addr()
    }

    pub fn encrypt(&mut self, shared: &[u8]) -> io::Result<()> {
        self.line.encrypt_with(
            shared,
            b"Control-Salt",
            b"Control-Read-Encryption-Key",
            b"Control-Write-Encryption-Key",
        )
    }

    pub fn get(&mut self, path: &str) -> Result<Response, Fail> {
        self.ask(&format!("GET {path} RTSP/1.0"), &[], "", &[])
    }

    /// A message of the pairing. `kind`: of the pairing.
    pub fn pair(&mut self, path: &str, kind: &str, body: &[u8]) -> Result<Response, Fail> {
        let name = self.name.clone();
        let more = [
            ("X-Apple-HKP", kind),
            ("X-Apple-Client-Name", name.as_str()),
        ];
        self.ask(&format!("POST {path} HTTP/1.1"), &more, BYTES, body)
    }

    pub fn session(
        &mut self,
        method: &str,
        uri: &str,
        body: Option<&Value>,
    ) -> Result<Response, Fail> {
        let first = format!("{method} {uri} RTSP/1.0");
        let body = body.map(plist::write).unwrap_or_default();
        self.ask(&first, &[], LIST, &body)
    }

    /// Ends the session. Also when we are told to stop: else the goggles go on waiting for pictures.
    pub fn goodbye(mut self, uri: &str) {
        self.stop = Stop::default();
        self.patience = GOODBYE_IN;
        // they may have closed the connection already
        let _ = self.session("TEARDOWN", uri, Some(&Value::Dict(vec![])));
    }

    fn ask(
        &mut self,
        first: &str,
        more: &[(&str, &str)],
        kind: &str,
        body: &[u8],
    ) -> Result<Response, Fail> {
        self.sequence += 1;
        let mut head = format!(
            "{first}\r\nCSeq: {}\r\nUser-Agent: {AGENT}\r\n",
            self.sequence
        );
        for (name, value) in more {
            head += &format!("{name}: {value}\r\n");
        }
        if !body.is_empty() {
            head += &format!("Content-Type: {kind}\r\n");
        }
        head += &format!("Content-Length: {}\r\n\r\n", body.len());
        self.line.send(&[head.as_bytes(), body].concat())?;
        self.answer()
    }

    /// It has to begin in time, and then to be whole in time: one that only trickles does not hold us either.
    fn answer(&mut self) -> Result<Response, Fail> {
        let (mut end, mut begun) = (Instant::now() + self.patience, false);
        loop {
            if let Some(answer) = self.line.whole(parse)? {
                return Ok(answer);
            }
            ready(&self.stream, PollFlags::IN, end, &self.stop)?;
            if !self.line.more()? {
                return Err(Fail::Closed);
            }
            if !begun && self.patience > REST_IN {
                end = Instant::now() + REST_IN;
            }
            begun = true;
        }
    }
}

/// Waits for the stream, until `end` at most.
fn ready(stream: &TcpStream, what: PollFlags, end: Instant, stop: &Stop) -> Result<(), Fail> {
    while Instant::now() < end {
        if stop.is_over() {
            return Err(Fail::Stopped);
        }
        match poll(&mut [PollFd::new(stream, what)], Some(&TURN)) {
            Ok(0) | Err(Errno::INTR) => {}
            Ok(_) => return Ok(()),
            Err(e) => return Err(io::Error::from(e).into()),
        }
    }
    Err(Fail::Silent)
}

/// As the one of the standard library, but it ends when we are told to stop.
pub fn connect(to: SocketAddrV4, stop: &Stop) -> Result<TcpStream, Fail> {
    let system = |e: Errno| Fail::from(io::Error::from(e));
    let socket = net::socket(AddressFamily::INET, SocketType::STREAM, None).map_err(system)?;
    fcntl_setfd(&socket, FdFlags::CLOEXEC).map_err(system)?;
    let stream = TcpStream::from(socket);
    stream.set_nonblocking(true)?;
    match net::connect(&stream, &to) {
        Ok(()) => {}
        Err(Errno::INPROGRESS) => {
            ready(&stream, PollFlags::OUT, Instant::now() + CONNECTS_IN, stop).map_err(|fail| {
                match fail {
                    Fail::Silent => Fail::NotReached,
                    other => other,
                }
            })?;
            if let Some(e) = stream.take_error()? {
                return Err(e.into());
            }
        }
        Err(e) => return Err(system(e)),
    }
    stream.set_nonblocking(false)?;
    stream.set_nodelay(true)?;
    Ok(stream)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::damaged;

    const GOOD: &[u8] = b"RTSP/1.0 200 OK\r\nX-Took: 2\r\ncontent-length: 3\r\n\r\nabcRTSP";

    #[test]
    fn an_answer_is_read_when_it_is_whole() {
        let (response, used) = parse(GOOD).unwrap().unwrap();
        assert_eq!((response.code, &response.body[..]), (200, &b"abc"[..]));
        assert_eq!(response.head("x-took"), Some("2"));
        assert_eq!(used, GOOD.len() - 4);
        for end in 0..used {
            assert_eq!(parse(&GOOD[..end]), Ok(None));
        }
        let empty = b"HTTP/1.1 470 Connection Authorization Required\r\n\r\n";
        assert_eq!(parse(empty).unwrap().unwrap().0.code, 470);
    }

    #[test]
    fn it_says_why_nobody_is_reached() {
        let nobody = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let SocketAddr::V4(to) = nobody.local_addr().unwrap() else {
            panic!("an address of version 4");
        };
        drop(nobody);
        let fail = connect(to, &Stop::default()).unwrap_err();
        assert!(matches!(fail, Fail::NoReceiver), "{fail:?}");
        for code in [Errno::HOSTUNREACH, Errno::NETUNREACH] {
            assert!(matches!(
                Fail::from(io::Error::from(code)),
                Fail::NotReached
            ));
        }
    }

    #[test]
    fn nonsense_and_too_much_are_refused() {
        for bad in [
            "SSH-2.0-x\r\n\r\n",
            "RTSP/1.0\r\n\r\n",
            "RTSP/1.0 many\r\n\r\n",
            "RTSP/1.0 200 OK\r\nContent-Length: -1\r\n\r\n",
            "RTSP/1.0 200 OK\r\nContent-Length: 999999\r\n\r\n",
        ] {
            assert_eq!(parse(bad.as_bytes()), Err(Bad), "{bad}");
        }
        assert_eq!(parse(&vec![b'a'; HEAD_MAX]), Err(Bad));
        for bad in damaged(GOOD, 20_000) {
            let _ = parse(&bad);
        }
    }
}
