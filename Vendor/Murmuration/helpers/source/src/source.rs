//! The pictures between the capture and the network. When the network is behind, whoever brings one waits a little, so that the
//! capture can leave some out in time; and when that does not help, all that wait are thrown away until the next key picture.

use std::collections::VecDeque;
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use crate::running::Running;

/// Half a second.
const MOST: usize = 30;
/// More would only be older.
const WAITING: usize = 2;
const WAITS: Duration = Duration::from_millis(200);

/// One picture of an H.264 stream, with start codes.
pub struct Unit {
    /// A key picture has its parameters in front.
    pub data: Vec<u8>,
    pub at: Instant,
    /// The goggles can start with it.
    pub key: bool,
}

impl Unit {
    /// `parameters`: empty when it is no key picture.
    pub fn new(parameters: Vec<u8>, picture: &[u8]) -> Self {
        let key = !parameters.is_empty();
        let mut data = parameters;
        data.extend_from_slice(picture);
        Unit {
            data,
            at: Instant::now(),
            key,
        }
    }
}

/// Where the pictures come from.
pub trait Screen: Send + Sync {
    /// Brings them until what this gives is dropped, or until [`Source::end`]. `Err`: there will be none.
    fn start(&self, to: Arc<Source>) -> Result<Running, String>;
}

pub enum Next {
    Unit(Unit),
    Nothing,
    Ended,
}

#[derive(Default)]
struct State {
    queue: VecDeque<Unit>,
    /// The goggles have all pictures since the last key picture.
    follows: bool,
    ended: bool,
}

#[derive(Default)]
pub struct Source {
    state: Mutex<State>,
    changed: Condvar,
}

impl Source {
    pub fn came(&self, unit: Unit) {
        let mut state = self.state();
        if state.queue.len() == MOST {
            state.queue.clear();
            state.follows = false;
        }
        if unit.key || state.follows {
            state.follows = true;
            state.queue.push_back(unit);
        }
        self.changed.notify_all();
        let is_full = |state: &mut State| state.queue.len() >= WAITING;
        drop(self.changed.wait_timeout_while(state, WAITS, is_full));
    }

    /// No more will come.
    pub fn end(&self) {
        self.state().ended = true;
        self.changed.notify_all();
    }

    pub fn next(&self, longest: Duration) -> Next {
        let is_idle = |state: &mut State| state.queue.is_empty() && !state.ended;
        let waited = self
            .changed
            .wait_timeout_while(self.state(), longest, is_idle);
        let mut state = waited.unwrap_or_else(PoisonError::into_inner).0;
        match state.queue.pop_front() {
            Some(unit) => {
                self.changed.notify_all();
                Next::Unit(unit)
            }
            None if state.ended => Next::Ended,
            None => Next::Nothing,
        }
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn next(source: &Source) -> Option<Vec<u8>> {
        match source.next(Duration::ZERO) {
            Next::Unit(unit) => Some(unit.data),
            _ => None,
        }
    }

    fn key(picture: &[u8]) -> Unit {
        Unit::new(b"SP".to_vec(), picture)
    }

    fn other(picture: &[u8]) -> Unit {
        Unit::new(vec![], picture)
    }

    #[test]
    fn it_starts_with_a_key_picture_and_its_parameters() {
        let source = Source::default();
        source.came(other(b"early"));
        source.came(key(b"key"));
        assert_eq!(next(&source).unwrap(), b"SPkey");
        source.came(other(b"next"));
        assert_eq!(next(&source).unwrap(), b"next");
        assert!(next(&source).is_none());
    }

    #[test]
    fn a_network_that_is_behind_goes_on_at_the_next_key_picture() {
        let source = Source::default();
        source.came(key(b"key"));
        for _ in 0..MOST {
            source.came(other(b"next"));
        }
        assert!(next(&source).is_none());
        source.came(key(b"key 2"));
        assert!(next(&source).unwrap().ends_with(b"key 2"));
    }

    #[test]
    fn who_brings_pictures_waits_but_not_for_ever() {
        let (source, begun) = (Source::default(), Instant::now());
        source.came(key(b"key"));
        assert!(begun.elapsed() < WAITS);
        std::thread::scope(|scope| {
            scope.spawn(|| {
                std::thread::sleep(WAITS / 4);
                assert!(next(&source).is_some());
            });
            source.came(other(b"next"));
        });
        assert!((WAITS / 4..WAITS).contains(&begun.elapsed()));
        source.came(other(b"one more"));
        assert!(begun.elapsed() >= WAITS);
        assert!(next(&source).is_some() && next(&source).is_some());
    }

    #[test]
    fn the_last_ones_still_go_out() {
        let source = Source::default();
        source.came(key(b"key"));
        source.end();
        assert!(next(&source).is_some());
        assert!(matches!(source.next(Duration::from_secs(9)), Next::Ended));
    }
}
