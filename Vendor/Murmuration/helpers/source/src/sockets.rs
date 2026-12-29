//! The two sockets for questions that go to everybody in the network (RFC 6762).

use std::cell::Cell;
use std::io;
use std::net::{Ipv4Addr, SocketAddr, SocketAddrV4, UdpSocket};
use std::time::{Duration, Instant};

use rustix::event::{poll, PollFd, PollFlags, Timespec};
use rustix::io::Errno;
use rustix::net::{bind, socket, sockopt, AddressFamily, SocketType};

/// Where all devices listen for it.
pub const GROUP: SocketAddrV4 = SocketAddrV4::new(Ipv4Addr::new(224, 0, 0, 251), 5353);
const LONGEST: usize = 9000;
/// One that cannot be sent is told only so often.
const COMPLAINS_AGAIN: Duration = Duration::from_secs(60);

pub struct Sockets {
    /// Hears what goes to all.
    all: UdpSocket,
    /// Speaks, and hears what goes to us alone.
    own: UdpSocket,
    group: SocketAddrV4,
    complained: Cell<Option<Instant>>,
}

/// Other programs may use the same port. A Mac wants both options for that.
fn shared(address: SocketAddrV4) -> io::Result<UdpSocket> {
    let socket = socket(AddressFamily::INET, SocketType::DGRAM, None)?;
    sockopt::set_socket_reuseaddr(&socket, true)?;
    sockopt::set_socket_reuseport(&socket, true)?;
    bind(&socket, &address)?;
    let socket = UdpSocket::from(socket);
    socket.set_nonblocking(true)?;
    Ok(socket)
}

impl Sockets {
    /// `address`: ours. `group`: [`GROUP`]; the tests have an address on this computer instead.
    pub fn open(address: Ipv4Addr, group: SocketAddrV4) -> io::Result<Self> {
        let all = shared(group)?;
        let mut port = group.port();
        if group.ip().is_multicast() {
            all.join_multicast_v4(group.ip(), &address)?;
        } else {
            port = 0;
        }
        let own = shared(SocketAddrV4::new(address, port))?;
        sockopt::set_ip_multicast_if(&own, &address)?;
        // as the standard wants it: receivers may check that it did not come from far away
        sockopt::set_ip_multicast_ttl(&own, 255)?;
        own.set_ttl(255)?;
        Ok(Sockets {
            all,
            own,
            group,
            complained: Cell::new(None),
        })
    }

    /// `longest`: below a second.
    pub fn hear(
        &self,
        longest: Duration,
        mut each: impl FnMut(&[u8], SocketAddr),
    ) -> io::Result<()> {
        let wait = Timespec {
            tv_sec: 0,
            tv_nsec: longest.subsec_nanos().into(),
        };
        let mut both = [&self.all, &self.own].map(|s| PollFd::new(s, PollFlags::IN));
        match poll(&mut both, Some(&wait)) {
            Err(Errno::INTR) => return Ok(()),
            done => done?,
        };
        let mut buffer = [0; LONGEST];
        for socket in [&self.all, &self.own] {
            match socket.recv_from(&mut buffer) {
                Ok((long, from)) => each(&buffer[..long], from),
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => {}
                // the answer to a message that did not arrive
                Err(e) if e.kind() == io::ErrorKind::ConnectionRefused => {}
                Err(e) => return Err(e),
            }
        }
        Ok(())
    }

    /// One that is lost is asked for again.
    pub fn say(&self, message: &[u8]) {
        let Err(e) = self.own.send_to(message, self.group) else {
            return;
        };
        let last = self.complained.get();
        if last.is_none_or(|at| at.elapsed() > COMPLAINS_AGAIN) {
            self.complained.set(Some(Instant::now()));
            eprintln!("asking the network: {e}. This is not said again for a minute");
        }
    }
}
