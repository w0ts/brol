//! The requests that come over a connection, and the short answer to them (RFC 2326).

const HEAD_MAX: usize = 8 << 10;
const BODY_MAX: usize = 256 << 10;

#[derive(Debug, PartialEq)]
pub struct Request {
    pub method: String,
    /// Without the host in front of it.
    pub path: String,
    protocol: String,
    sequence: Option<String>,
    pub body: Vec<u8>,
}

#[derive(Debug, PartialEq)]
pub struct Bad;

/// The first request and its length. `None`: more has to come.
pub fn parse(from: &[u8]) -> Result<Option<(Request, usize)>, Bad> {
    let window = &from[..from.len().min(HEAD_MAX)];
    let Some(end) = window.windows(4).position(|w| w == b"\r\n\r\n") else {
        return if from.len() < HEAD_MAX {
            Ok(None)
        } else {
            Err(Bad)
        };
    };
    let head = std::str::from_utf8(&from[..end]).map_err(|_| Bad)?;
    let mut lines = head.split("\r\n");
    let first: Vec<&str> = lines.next().unwrap_or_default().split(' ').collect();
    let [method, uri, protocol] = first[..] else {
        return Err(Bad);
    };
    if !["RTSP/1.0", "HTTP/1.1"].contains(&protocol) || method.is_empty() {
        return Err(Bad);
    }
    let (mut long, mut sequence) = (0, None);
    for line in lines {
        let (name, value) = line.split_once(':').ok_or(Bad)?;
        let value = value.trim();
        if name.eq_ignore_ascii_case("content-length") {
            long = value.parse().map_err(|_| Bad)?;
        } else if name.eq_ignore_ascii_case("cseq") && value.bytes().all(|b| b.is_ascii_digit()) {
            sequence = Some(value.to_string());
        }
    }
    if long > BODY_MAX {
        return Err(Bad);
    }
    let start = end + 4;
    let Some(body) = from.get(start..start + long) else {
        return Ok(None);
    };
    let request = Request {
        method: method.into(),
        path: path(uri).into(),
        protocol: protocol.into(),
        sequence,
        body: body.into(),
    };
    Ok(Some((request, start + long)))
}

fn path(uri: &str) -> &str {
    let whole = match uri.strip_prefix("rtsp://") {
        Some(rest) => rest.find('/').map_or("/", |at| &rest[at..]),
        None => uri,
    };
    whole.split('?').next().unwrap_or(whole)
}

pub const LIST: &str = "application/x-apple-binary-plist";
pub const BYTES: &str = "application/octet-stream";

/// "All right", and nothing else.
pub fn fine(to: &Request) -> Vec<u8> {
    answer(to, 200, "", &[])
}

/// `kind`: what the body is.
pub fn answer(to: &Request, code: u16, kind: &str, body: &[u8]) -> Vec<u8> {
    let words = if code == 200 { "OK" } else { "Refused" };
    let mut head = format!("{} {code} {words}\r\n", to.protocol);
    if let Some(sequence) = &to.sequence {
        head += &format!("CSeq: {sequence}\r\n");
    }
    if !kind.is_empty() {
        head += &format!("Content-Type: {kind}\r\n");
    }
    head += &format!("Content-Length: {}\r\n\r\n", body.len());
    [head.as_bytes(), body].concat()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::damaged;

    const GOOD: &[u8] = b"POST rtsp://10.0.0.1/7/feedback?x=1 RTSP/1.0\r\nCSeq: 4\r\ncontent-length: 3\r\n\r\nabcGET";

    #[test]
    fn a_request_is_read_when_it_is_whole() {
        let (request, used) = parse(GOOD).unwrap().unwrap();
        assert_eq!(
            (request.method.as_str(), request.path.as_str()),
            ("POST", "/7/feedback")
        );
        assert_eq!((&request.body[..], used), (&b"abc"[..], GOOD.len() - 3));
        let fine = String::from_utf8(fine(&request)).unwrap();
        assert_eq!(
            fine,
            "RTSP/1.0 200 OK\r\nCSeq: 4\r\nContent-Length: 0\r\n\r\n"
        );
        let answer = String::from_utf8(answer(&request, 403, "text/plain", b"x")).unwrap();
        assert!(answer.starts_with("RTSP/1.0 403 ") && answer.ends_with("\r\n\r\nx"));
        for end in 0..used {
            assert_eq!(parse(&GOOD[..end]), Ok(None));
        }
    }

    #[test]
    fn nonsense_and_too_much_are_refused() {
        for bad in [
            "GET /info\r\n\r\n",
            "GET /info RTSP/2.0\r\n\r\n",
            "GET /info RTSP/1.0\r\nno colon\r\n\r\n",
            "GET /info RTSP/1.0\r\nContent-Length: -1\r\n\r\n",
            "GET /info RTSP/1.0\r\nContent-Length: 99999999999999999999999\r\n\r\n",
            "GET /info RTSP/1.0\r\nContent-Length: 300000\r\n\r\n",
        ] {
            assert_eq!(parse(bad.as_bytes()), Err(Bad), "{bad}");
        }
        assert_eq!(parse(&vec![b'a'; HEAD_MAX]), Err(Bad));
        for bad in damaged(GOOD, 20_000) {
            let _ = parse(&bad);
        }
    }
}
