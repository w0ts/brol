//! The other half of this program, `tg-mirror-capture` beside it (`capture/main.swift`): macOS gives the screen to Apple's
//! languages only. When this end goes, it goes too.

use std::io::{self, BufReader, Read};
use std::process::{Child, ChildStdout, Command, Stdio};
use std::time::Duration;

/// The other half has said why, if it knows.
pub const NO_SCREEN: &str = "No screen capture from macOS";
const PROGRAM: &str = "tg-mirror-capture";
/// Longer than a key picture ever is.
const PICTURE_MAX: u32 = 4 << 20;

#[derive(Clone)]
pub struct Wish {
    rate: u32,
    megabits: u32,
    test: bool,
    /// macOS' number. `None`: the main one.
    screen: Option<u32>,
}

impl Wish {
    pub fn cable(test: bool, screen: Option<u32>) -> Self {
        Wish {
            rate: 60,
            megabits: 30,
            test,
            screen,
        }
    }

    pub fn wifi(test: bool, screen: Option<u32>) -> Self {
        Wish {
            rate: 60,
            megabits: 8,
            test,
            screen,
        }
    }
}

pub struct Picture {
    pub data: Vec<u8>,
    /// Only of a key picture.
    pub parameters: Vec<u8>,
    /// Since the screen looked like this.
    pub age: Duration,
}

pub struct Capture {
    child: Child,
    pictures: BufReader<ChildStdout>,
}

impl Capture {
    /// The size is the goggles' panel.
    pub fn start(wish: &Wish) -> io::Result<Self> {
        let program = std::env::current_exe()?.with_file_name(PROGRAM);
        let mut command = Command::new(program);
        command.args(["1920", "1080"]);
        command.args([wish.rate, wish.megabits].map(|n| n.to_string()));
        if wish.test {
            command.arg("--test");
        }
        if let Some(screen) = wish.screen {
            command.arg(format!("--screen={screen}"));
        }
        let started = command.stdin(Stdio::piped()).stdout(Stdio::piped()).spawn();
        let mut child =
            started.map_err(|e| io::Error::new(e.kind(), format!("{PROGRAM} not started: {e}")))?;
        let pictures = child.stdout.take().ok_or(io::ErrorKind::BrokenPipe)?;
        Ok(Capture {
            child,
            pictures: BufReader::new(pictures),
        })
    }

    /// `None`: it ended, and has said why.
    pub fn next(&mut self) -> io::Result<Option<Picture>> {
        read(&mut self.pictures)
    }
}

impl Drop for Capture {
    fn drop(&mut self) {
        // it may have ended by itself
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn read(from: &mut impl Read) -> io::Result<Option<Picture>> {
    let mut head = [0; 16];
    match from.read_exact(&mut head) {
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
        done => done?,
    }
    let [a, b, c, d, e, f, g, h, age @ ..] = head;
    let sizes = [[a, b, c, d], [e, f, g, h]].map(u32::from_be_bytes);
    if sizes.iter().any(|size| *size > PICTURE_MAX) {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let [mut data, mut parameters] = sizes.map(|size| vec![0; size as usize]);
    from.read_exact(&mut data)?;
    from.read_exact(&mut parameters)?;
    Ok(Some(Picture {
        data,
        parameters,
        age: Duration::from_micros(u64::from_be_bytes(age)),
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pictures_come_one_after_the_other() {
        let one = b"\0\0\0\x03\0\0\0\x02\0\0\0\0\0\0\x03\xe8picSP";
        let two = b"\0\0\0\x01\0\0\0\0\0\0\0\0\0\0\0\0x";
        let mut all = &[&one[..], two].concat()[..];
        let first = read(&mut all).unwrap().unwrap();
        assert_eq!(
            (&first.data[..], &first.parameters[..]),
            (&b"pic"[..], &b"SP"[..])
        );
        assert_eq!(first.age, Duration::from_millis(1));
        assert!(read(&mut all).unwrap().unwrap().parameters.is_empty());
        assert!(read(&mut all).unwrap().is_none());
    }

    #[test]
    fn half_a_picture_and_nonsense_are_errors() {
        assert!(read(&mut &b"\0\0\0\x03\0\0\0\0\0\0\0\0\0\0\0\0x"[..]).is_err());
        assert!(read(&mut &[255; 16][..]).is_err());
    }
}
