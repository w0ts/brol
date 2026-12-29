//! Keys made from what both sides share (HKDF, RFC 5869), and messages closed with them (ChaCha20-Poly1305, RFC 8439).

use chacha20poly1305::aead::{Aead, KeyInit};
use chacha20poly1305::{ChaCha20Poly1305, Key, Nonce};
use hkdf::Hkdf;
use sha2::Sha512;

use crate::tlv::{self, Tlv};

pub fn derive(from: &[u8], salt: &[u8], info: &[u8]) -> [u8; 32] {
    let mut key = [0; 32];
    // fails only for keys of more than 16 KB
    let made = Hkdf::<Sha512>::new(Some(salt), from).expand(info, &mut key);
    debug_assert!(made.is_ok());
    key
}

/// Of the pictures. `id`: the number of their stream.
pub fn picture_key(shared: &[u8], id: u64) -> [u8; 32] {
    let salt = format!("DataStream-Salt{id}");
    derive(shared, salt.as_bytes(), b"DataStream-Output-Encryption-Key")
}

fn nonce(name: &[u8; 8]) -> Nonce {
    let mut all = Nonce::default();
    all[4..].copy_from_slice(name);
    all
}

/// `None`: too long.
pub fn seal(key: &[u8; 32], name: &[u8; 8], inner: &[u8]) -> Option<Vec<u8>> {
    let cipher = ChaCha20Poly1305::new(Key::from_slice(key));
    cipher.encrypt(&nonce(name), inner).ok()
}

pub fn open(key: &[u8; 32], name: &[u8; 8], message: &Tlv) -> Option<Tlv> {
    let cipher = ChaCha20Poly1305::new(Key::from_slice(key));
    let sealed = message.get(tlv::ENCRYPTED)?;
    Tlv::read(&cipher.decrypt(&nonce(name), sealed).ok()?)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::unhex;

    /// Fixed values: made for this test with Python's `hmac` and `hashlib`, straight from RFC 5869.
    #[test]
    fn a_key_is_the_one_of_the_standard() {
        let shared: Vec<u8> = (100..140).collect();
        assert_eq!(
            picture_key(&shared, 42)[..],
            unhex("877acbce21209e1b6cd6bb818ad863ce30db79df86238aa75d6585d072422506")
        );
    }

    #[test]
    fn only_the_same_key_and_name_open_it() {
        let inner = tlv::write(&[(tlv::IDENTIFIER, b"me")]);
        let sealed = seal(&[1; 32], b"PV-Msg02", &inner).unwrap();
        let message = Tlv::read(&tlv::write(&[(tlv::ENCRYPTED, &sealed)])).unwrap();
        let opened = open(&[1; 32], b"PV-Msg02", &message).unwrap();
        assert_eq!(opened.get(tlv::IDENTIFIER), Some(&b"me"[..]));
        assert!(open(&[2; 32], b"PV-Msg02", &message).is_none());
        assert!(open(&[1; 32], b"PV-Msg03", &message).is_none());
    }
}
