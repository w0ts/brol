//! Our time: with each picture, and for the goggles when they ask for it (the 32 bytes of RTP's timing packets, with NTP's numbers,
//! RFC 5905).

use std::io;
use std::net::{IpAddr, UdpSocket};
use std::time::{Duration, Instant};

use crate::stop::Stop;

/// From 1900 to 1970, in seconds. Only in the answers, never with a picture.
const EPOCH: u64 = 2_208_988_800;
const LOOK: Duration = Duration::from_millis(200);
const PACKET: usize = 32;
const QUESTION: [u8; 2] = [0x80, 0xd2];
const ANSWER: u8 = 0xd3;

#[derive(Clone, Copy)]
pub struct Clock(Instant);

/// Seconds, and their parts, in 32 bits each.
fn fixed(time: Duration) -> u64 {
    (time.as_secs() << 32) + (u64::from(time.subsec_nanos()) << 32) / 1_000_000_000
}

impl Clock {
    pub fn new() -> Self {
        Clock(Instant::now())
    }

    pub fn stamp(&self, at: Instant) -> u64 {
        fixed(at.saturating_duration_since(self.0))
    }

    /// `None`: not a question.
    fn answer(&self, question: &[u8]) -> Option<[u8; PACKET]> {
        let mut all: [u8; PACKET] = question.get(..PACKET)?.try_into().ok()?;
        // an answer is not answered: two such clocks would never stop
        if all[..2] != QUESTION {
            return None;
        }
        all[1] = ANSWER;
        // when it was asked, by their clock
        all.copy_within(24..32, 8);
        let now = (fixed(self.0.elapsed()).wrapping_add(EPOCH << 32)).to_be_bytes();
        all[16..24].copy_from_slice(&now);
        all[24..].copy_from_slice(&now);
        Some(all)
    }

    /// Tells our time whenever they ask.
    pub fn serve(&self, socket: &UdpSocket, goggles: IpAddr, stop: &Stop) -> io::Result<()> {
        socket.set_read_timeout(Some(LOOK))?;
        let mut buffer = [0; 256];
        while !stop.is_over() {
            let (long, from) = match socket.recv_from(&mut buffer) {
                Ok(got) => got,
                Err(e) => match e.kind() {
                    io::ErrorKind::WouldBlock
                    | io::ErrorKind::TimedOut
                    | io::ErrorKind::Interrupted
                    | io::ErrorKind::ConnectionRefused => continue,
                    _ => return Err(e),
                },
            };
            let answer = self.answer(&buffer[..long]);
            if let Some(answer) = answer.filter(|_| from.ip() == goggles) {
                // one that is lost is asked for again
                let _ = socket.send_to(&answer, from);
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_time_has_whole_seconds_and_parts() {
        assert_eq!(fixed(Duration::from_millis(1500)), 0x1_8000_0000);
        assert_eq!(fixed(Duration::from_millis(3250)), 0x3_4000_0000);
        let clock = Clock::new();
        assert_eq!(clock.stamp(clock.0), 0);
        assert_eq!(clock.stamp(clock.0 + Duration::from_secs(7)), 7 << 32);
    }

    #[test]
    fn who_asks_for_our_time_gets_it() {
        let clock = Clock::new();
        let mut question = [0; PACKET];
        question[..4].copy_from_slice(&[0x80, 0xd2, 0, 7]);
        question[24..].copy_from_slice(&[1, 2, 3, 4, 5, 6, 7, 8]);
        let answer = clock.answer(&question).unwrap();
        assert_eq!(answer[..4], [0x80, 0xd3, 0, 7]);
        assert_eq!(answer[8..16], question[24..]);
        let seconds = u32::from_be_bytes(answer[24..28].try_into().unwrap());
        assert!(u64::from(seconds) - EPOCH < 5);
        assert!(clock.answer(&answer).is_none());
        assert!(clock.answer(&question[..31]).is_none());
    }
}
