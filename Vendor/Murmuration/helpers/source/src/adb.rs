//! `adb`, asked and never waited for too long. The app says with `TG_MIRROR_ADB` which one: its whole path, or nothing when there is none.

use std::env;
use std::error::Error;
use std::ffi::OsString;
use std::fmt;
use std::io::{self, Read};
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::{self, Receiver};
use std::thread;
use std::time::{Duration, Instant};

const CHOSEN: &str = "TG_MIRROR_ADB";
/// It starts its server first when none runs.
const ANSWERS_IN: Duration = Duration::from_secs(8);
const LOOKS_EVERY: Duration = Duration::from_millis(5);
/// Behind an answer from the goggles: without it that was `adb`'s own, or it broke off.
const END: &str = "tg-end";

/// The goggles are not ready for the cable. That can be over a moment later.
#[derive(Debug, PartialEq)]
pub enum Away {
    NoAdb,
    NoGoggles,
    Silent,
    NotRunning,
}

impl fmt::Display for Away {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        f.write_str(match self {
            Away::NoAdb => "adb not installed",
            Away::NoGoggles => "No goggles on USB",
            Away::Silent => "Goggles not responding",
            Away::NotRunning => "Software not running on goggles",
        })
    }
}

impl Error for Away {}

fn program(chosen: Option<OsString>) -> Option<OsString> {
    match chosen {
        Some(path) => (!path.is_empty()).then_some(path),
        None => Some("adb".into()),
    }
}

/// Whether it went well, and what was said.
pub fn adb(words: &[&str]) -> Result<(bool, String), Away> {
    let program = program(env::var_os(CHOSEN)).ok_or(Away::NoAdb)?;
    answer(Command::new(program).args(words), ANSWERS_IN).map_err(|e| match e.kind() {
        io::ErrorKind::NotFound => Away::NoAdb,
        _ => Away::Silent,
    })
}

/// What the goggles write to `command`, whatever its exit code.
pub fn ask(serial: &str, command: &str) -> Result<String, Away> {
    let (_, said) = adb(&["-s", serial, "shell", &format!("{command}; echo {END}")])?;
    let said = said.strip_suffix(END).ok_or(Away::Silent)?;
    Ok(said.trim().into())
}

/// `adb` could not reach them: these are not the goggles' words.
pub fn is_own_trouble(said: &str) -> bool {
    said.is_empty() || said.starts_with("error:") || said.starts_with("adb: ")
}

fn answer(command: &mut Command, within: Duration) -> io::Result<(bool, String)> {
    let end = Instant::now() + within;
    let mut child = command
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let said = [
        child.stdout.take().map(all_of),
        child.stderr.take().map(all_of),
    ];
    let is_good = finish(&mut child, end)?;
    let mut text = String::new();
    for part in said.into_iter().flatten() {
        let left = end.saturating_duration_since(Instant::now());
        let bytes = part
            .recv_timeout(left)
            .map_err(|_| io::ErrorKind::TimedOut)?;
        text.push_str(&String::from_utf8_lossy(&bytes));
    }
    Ok((is_good, text.trim().into()))
}

fn all_of(mut from: impl Read + Send + 'static) -> Receiver<Vec<u8>> {
    let (tell, said) = mpsc::channel();
    thread::spawn(move || {
        let mut all = Vec::new();
        // broken off: what came until then
        let _ = from.read_to_end(&mut all);
        let _ = tell.send(all);
    });
    said
}

fn finish(child: &mut Child, end: Instant) -> io::Result<bool> {
    loop {
        if let Some(status) = child.try_wait()? {
            return Ok(status.success());
        }
        if Instant::now() >= end {
            child.kill()?;
            child.wait()?;
            return Err(io::ErrorKind::TimedOut.into());
        }
        thread::sleep(LOOKS_EVERY);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn which_adb() {
        assert_eq!(program(None), Some("adb".into()));
        assert_eq!(program(Some("/x/adb".into())), Some("/x/adb".into()));
        assert_eq!(program(Some("".into())), None);
    }

    #[test]
    fn it_does_not_wait_for_ever() {
        let begun = Instant::now();
        let mut sleeps = Command::new("/bin/sleep");
        let why = answer(sleeps.arg("30"), Duration::from_millis(100)).unwrap_err();
        assert_eq!(why.kind(), io::ErrorKind::TimedOut);
        assert!(begun.elapsed() < Duration::from_secs(5));
        let mut fails = Command::new("/bin/sh");
        let said = answer(fails.args(["-c", "echo a; echo b >&2; exit 3"]), ANSWERS_IN);
        assert_eq!(said.unwrap(), (false, "a\nb".into()));
    }
}
