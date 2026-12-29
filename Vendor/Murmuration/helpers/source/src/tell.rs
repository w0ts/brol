//! What this program says while it runs: sentences for somebody at a terminal, or lines for the app that started it.

use std::io::{self, BufRead};
use std::process;
use std::sync::mpsc::{self, Receiver};
use std::thread;
use std::time::{Duration, Instant};

use crate::adb::Away;

pub const EVERY: Duration = Duration::from_secs(5);
const FOR_APP_EVERY: Duration = Duration::from_secs(1);

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Way {
    Cable,
    Wifi,
}

pub struct Tell {
    /// What the app types. When the app is gone, so is this.
    app: Option<Receiver<String>>,
    pub numbers: bool,
}

impl Tell {
    pub fn new(for_app: bool, numbers: bool) -> Self {
        Tell {
            app: for_app.then(typed_by_app),
            numbers: numbers || for_app,
        }
    }

    pub fn every(&self) -> Duration {
        match self.app {
            Some(_) => FOR_APP_EVERY,
            None => EVERY,
        }
    }

    fn say(&self, line: &str, sentence: &str) {
        match self.app {
            Some(_) => println!("{line}"),
            None => println!("{sentence}"),
        }
    }

    pub fn looks(&self) {
        self.say("looking", "Searching over Wi-Fi...");
    }

    pub fn shows(&self, way: Way) {
        let (word, how) = match way {
            Way::Cable => ("cable", "USB"),
            Way::Wifi => ("wifi", "Wi-Fi"),
        };
        let sentence = format!("Screen mirroring: {how}. Stop: Ctrl-C, or Back on the goggles");
        self.say(&format!("showing\t{word}"), &sentence);
    }

    /// `more`: only for a terminal.
    pub fn rate(&self, count: usize, time: Duration, more: &str) {
        let rate = count as f64 / time.as_secs_f64();
        self.say(&format!("rate\t{rate:.0}"), &format!("{rate:.0} fps{more}"));
    }

    pub fn ended(&self) {
        self.say("ended", "Stopped");
    }

    pub fn failed(&self, why: &str) {
        match self.app {
            Some(_) => println!("failed\t{why}"),
            None => eprintln!("{why}"),
        }
    }

    /// As `failed`, but it may be over soon: the app looks again.
    pub fn away(&self, why: &Away) {
        match self.app {
            Some(_) => println!("away\t{why}"),
            None => eprintln!("{why}"),
        }
    }

    /// More than one pair of goggles: the user has to choose.
    pub fn several(&self, names: &[String]) {
        // names come from the network
        let names: Vec<_> = names
            .iter()
            .map(|name| name.replace(char::is_control, " "))
            .collect();
        match self.app {
            Some(_) => println!("several\t{}", names.join("\t")),
            None => eprintln!(
                "Multiple goggles found. Name required: {}",
                names.join(", ")
            ),
        }
    }

    /// Asks for the code that the goggles show.
    pub fn code(&self, name: &str) -> io::Result<String> {
        // a name comes from the network
        let name = name.replace(char::is_control, " ");
        self.say(
            &format!("code\t{name}"),
            &format!(
                "Pairing code required. Goggles: \"{name}\". No code visible: wrong device. Stop: Ctrl-C"
            ),
        );
        let line = match &self.app {
            Some(typed) => typed.recv().map_err(|_| io::ErrorKind::BrokenPipe)?,
            None => {
                let mut line = String::new();
                io::stdin().lock().read_line(&mut line)?;
                line
            }
        };
        Ok(line.trim().into())
    }
}

fn typed_by_app() -> Receiver<String> {
    let (tell, typed) = mpsc::channel();
    thread::spawn(move || {
        for line in io::stdin().lock().lines().map_while(Result::ok) {
            if tell.send(line).is_err() {
                break;
            }
        }
        process::exit(0);
    });
    typed
}

/// How many pictures went out lately.
pub struct Count {
    pictures: usize,
    since: Instant,
}

impl Count {
    pub fn new() -> Self {
        Count {
            pictures: 0,
            since: Instant::now(),
        }
    }

    pub fn one(&mut self) {
        self.pictures += 1;
    }

    /// Now and then: the number since the last time, and that time.
    pub fn due(&mut self, every: Duration) -> Option<(usize, Duration)> {
        let time = self.since.elapsed();
        (time >= every).then(|| {
            let pictures = self.pictures;
            *self = Count::new();
            (pictures, time)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_between_two_times() {
        let mut count = Count::new();
        (0..3).for_each(|_| count.one());
        assert!(count.due(Duration::from_secs(60)).is_none());
        assert_eq!(count.due(Duration::ZERO).unwrap().0, 3);
        assert_eq!(count.due(Duration::ZERO).unwrap().0, 0);
    }
}
