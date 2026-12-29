//! Ends threads that wait for the goggles.

use std::io;
use std::net::{Shutdown, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

#[derive(Clone, Default)]
pub struct Stop(Arc<Inner>);

#[derive(Default)]
struct Inner {
    over: AtomicBool,
    streams: Mutex<Vec<TcpStream>>,
}

impl Stop {
    /// Closes every connection that was added: whoever waits for one of them goes on at once.
    pub fn end(&self) {
        let streams = self.streams();
        self.0.over.store(true, Ordering::Release);
        for stream in streams.iter() {
            // one that is closed already is what we want
            let _ = stream.shutdown(Shutdown::Both);
        }
    }

    pub fn is_over(&self) -> bool {
        self.0.over.load(Ordering::Acquire)
    }

    pub fn add(&self, stream: &TcpStream) -> io::Result<()> {
        let mut streams = self.streams();
        if self.is_over() {
            return Err(io::ErrorKind::Interrupted.into());
        }
        streams.push(stream.try_clone()?);
        Ok(())
    }

    fn streams(&self) -> MutexGuard<'_, Vec<TcpStream>> {
        self.0
            .streams
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
    }
}
