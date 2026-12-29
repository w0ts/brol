//! The program as the app asks it, with a made-up `adb`.

use std::fs;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};

struct Desk(PathBuf);

impl Drop for Desk {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

impl Desk {
    /// `shell`: what `adb shell` does. `$4` is the command.
    fn new(name: &str, list: &str, shell: &str) -> Self {
        let folder = std::env::temp_dir().join(format!("tg-look-{name}-{}", std::process::id()));
        fs::create_dir_all(&folder).unwrap();
        let adb = folder.join("adb");
        let text =
            format!("#!/bin/sh\ncase \"$1\" in devices) printf '{list}';; *) {shell};; esac\n");
        fs::write(&adb, text).unwrap();
        fs::set_permissions(&adb, fs::Permissions::from_mode(0o755)).unwrap();
        Desk(folder)
    }

    fn says(&self, words: &[&str], adb: &str) -> String {
        let done = Command::new(env!("CARGO_BIN_EXE_tg-mirror"))
            .args(words)
            .env("TG_MIRROR_ADB", adb)
            .env("HOME", &self.0)
            // with a closed one it ends as when the app is gone
            .stdin(Stdio::piped())
            .spawn_and_read();
        done.trim().into()
    }

    fn looks(&self) -> String {
        self.says(&["--app", "--look"], self.0.join("adb").to_str().unwrap())
    }
}

trait Reads {
    fn spawn_and_read(&mut self) -> String;
}

impl Reads for Command {
    fn spawn_and_read(&mut self) -> String {
        let mut child = self.stdout(Stdio::piped()).spawn().unwrap();
        let _open = child.stdin.take();
        String::from_utf8(child.wait_with_output().unwrap().stdout).unwrap()
    }
}

const LIST: &str = "List of devices attached\\nMADEUP device usb:1-1\\n";
const RUNS: &str = "case \"$4\" in test*) echo yes; echo tg-end;; *) echo /x/tinkerglass_plugins; echo tg-end;; esac";
const RUNS_NOT: &str = "case \"$4\" in test*) echo yes; echo tg-end;; *) echo tg-end;; esac";

#[test]
fn how_the_goggles_are_now() {
    for (name, list, shell, says) in [
        ("fine", LIST, RUNS, "ended"),
        (
            "old",
            LIST,
            RUNS_NOT,
            "away\tSoftware not running on goggles",
        ),
        (
            "gone",
            LIST,
            "echo 'error: device offline' >&2; exit 1",
            "away\tGoggles not responding",
        ),
        ("phone", LIST, "echo tg-end", "away\tNo goggles on USB"),
        (
            "none",
            "List of devices attached\\n",
            "exit 1",
            "away\tNo goggles on USB",
        ),
    ] {
        assert_eq!(Desk::new(name, list, shell).looks(), says, "{name}");
    }
}

#[test]
fn without_adb() {
    let desk = Desk::new("without", LIST, RUNS);
    for adb in ["", "/nowhere/adb"] {
        for words in [["--app", "--look"], ["--app", "--cable"]] {
            assert_eq!(desk.says(&words, adb), "away\tadb not installed");
        }
    }
}

#[test]
fn a_start_says_the_same() {
    let desk = Desk::new("start", LIST, RUNS_NOT);
    let adb = desk.0.join("adb");
    let said = desk.says(&["--app", "--cable"], adb.to_str().unwrap());
    assert_eq!(said, "away\tSoftware not running on goggles");
}
