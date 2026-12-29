//! A thread that ends with its handle.

use std::io;
use std::thread::{self, JoinHandle};

use crate::stop::Stop;

pub struct Running {
    stop: Stop,
    thread: Option<JoinHandle<()>>,
}

impl Running {
    /// `run` ends soon after `stop` is over.
    pub fn start(stop: Stop, run: impl FnOnce() + Send + 'static) -> io::Result<Self> {
        let thread = Some(thread::Builder::new().spawn(run)?);
        Ok(Running { stop, thread })
    }
}

impl Drop for Running {
    fn drop(&mut self) {
        self.stop.end();
        if self.thread.take().is_some_and(|t| t.join().is_err()) {
            eprintln!("a thread crashed");
        }
    }
}
