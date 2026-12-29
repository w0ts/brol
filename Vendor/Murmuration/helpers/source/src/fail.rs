//! Why the goggles do not show the screen (any more).

use std::fmt::{self, Display};
use std::io::{self, ErrorKind};

use crate::capture::NO_SCREEN;

#[derive(Debug)]
pub enum Fail {
    Io(io::Error),
    Closed,
    Silent,
    Stopped,
    /// No way there, or nobody takes the call.
    NotReached,
    /// They are there, but nobody waits for a screen.
    NoReceiver,
    Nonsense,
    Refused,
    /// The code.
    Wrong,
    Wait,
    NotPaired,
    /// They have proven to be the ones that we paired with, but do not know us any more.
    Forgotten,
    /// Not the ones that we paired with.
    Stranger,
    /// Everybody could be behind them.
    AsksNoCode,
    NoCode,
    NoPicture,
}

impl From<io::Error> for Fail {
    fn from(e: io::Error) -> Self {
        match e.kind() {
            ErrorKind::BrokenPipe | ErrorKind::ConnectionReset | ErrorKind::UnexpectedEof => {
                Fail::Closed
            }
            ErrorKind::HostUnreachable | ErrorKind::NetworkUnreachable => Fail::NotReached,
            ErrorKind::ConnectionRefused => Fail::NoReceiver,
            _ => Fail::Io(e),
        }
    }
}

impl Display for Fail {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Fail::Io(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {
                "Network too slow or device offline"
            }
            Fail::Io(e) => return write!(f, "Connection lost: {e}"),
            Fail::Closed => "Disconnected by device",
            Fail::Stopped => "Ended",
            Fail::NotReached | Fail::Silent => "Goggles not responding. Check Wi-Fi",
            Fail::NoReceiver => "\"Screen mirroring from Mac\" off, or goggles in use",
            Fail::Nonsense => "Version mismatch. App or goggles update required",
            Fail::Refused => "Not available: drone connected or receiver active",
            Fail::Stranger => {
                "Unknown goggles. Nothing sent. After a goggles reset: Forget Paired Goggles"
            }
            Fail::Wrong => "Wrong code. New code: restart screen mirroring",
            Fail::Wait => "Too many wrong codes. Next attempt in 1 minute",
            Fail::AsksNoCode => {
                "Device without pairing code. Nothing sent. Goggles: turn on \"Pairing code\""
            }
            Fail::NotPaired | Fail::Forgotten => "Pairing failed",
            Fail::NoCode => "Code entry timed out",
            Fail::NoPicture => NO_SCREEN,
        })
    }
}
