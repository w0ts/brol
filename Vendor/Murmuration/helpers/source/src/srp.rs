//! SRP-6a (RFC 5054, 3072 bits, with SHA-512): both sides prove that they know the code, and nobody who listens learns it. This is
//! the side of the one that types it.

use std::io;

use crypto_bigint::modular::runtime_mod::{DynResidue, DynResidueParams};
use crypto_bigint::{Encoding, NonZero, U3072};
use sha2::{Digest, Sha512};

use crate::random::random;

type Number = DynResidue<{ U3072::LIMBS }>;

pub const LONG: usize = 384;
const USER: &[u8] = b"Pair-Setup";
const G: u8 = 5;
/// RFC 3526, group 15.
const N: &str = concat!(
    "FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD",
    "EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED",
    "EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F",
    "83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B",
    "E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE515D2261898FA0510",
    "15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7",
    "ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864D87602733EC86A64521F2B18177B200C",
    "BBE117577A615D6C770988C0BAD946E208E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF",
);
const HASH_BITS: usize = 512;
const SECRET_BITS: usize = 256;

pub struct Srp {
    secret: U3072,
    pub public: [u8; LONG],
}

/// What both sides know afterwards.
pub struct Proven {
    pub key: [u8; 64],
    /// For the other side: we know the code too.
    pub proof: [u8; 64],
}

impl Srp {
    pub fn new() -> io::Result<Self> {
        let secret = small(&random::<32>()?);
        let public = g().pow_bounded_exp(&secret, SECRET_BITS).retrieve();
        Ok(Srp {
            secret,
            public: public.to_be_bytes(),
        })
    }

    /// The key and the proof. `None`: not a sensible number.
    pub fn answer(&self, code: &str, salt: &[u8], theirs: &[u8]) -> Option<Proven> {
        let number = (theirs.len() <= LONG).then(|| residue(&small(theirs)))?;
        // the result would be known to everyone
        if number.retrieve() == U3072::ZERO {
            return None;
        }
        let x = password(code, salt);
        let u = small(&hash(&[&self.public, theirs]));
        let base = number - multiplier() * g().pow_bounded_exp(&x, HASH_BITS);
        let exponent = self.secret.wrapping_add(&u.wrapping_mul(&x));
        let shared = base.pow(&exponent).retrieve().to_be_bytes();
        let key = hash(&[without_zeros(&shared)]);
        let proof = first_proof(salt, &self.public, theirs, &key);
        Some(Proven { key, proof })
    }

    /// Whether the other side knows the code too.
    pub fn is_proven(&self, ours: &Proven, theirs: &[u8]) -> bool {
        same(&second_proof(&self.public, ours), theirs)
    }
}

fn first_proof(salt: &[u8], a: &[u8], b: &[u8], key: &[u8; 64]) -> [u8; 64] {
    let both = hash(&[&prime().to_be_bytes()])
        .into_iter()
        .zip(hash(&[&[G]]));
    let group: Vec<u8> = both.map(|(n, g)| n ^ g).collect();
    let (a, b) = (without_zeros(a), without_zeros(b));
    hash(&[&group, &hash(&[USER]), salt, a, b, key])
}

fn second_proof(a: &[u8], first: &Proven) -> [u8; 64] {
    hash(&[without_zeros(a), &first.proof, &first.key])
}

fn password(code: &str, salt: &[u8]) -> U3072 {
    small(&hash(&[salt, &hash(&[USER, b":", code.as_bytes()])]))
}

fn multiplier() -> Number {
    let g = U3072::from_u8(G).to_be_bytes();
    residue(&small(&hash(&[&prime().to_be_bytes(), &g])))
}

/// In the same time wherever they differ.
fn same(a: &[u8; 64], b: &[u8]) -> bool {
    b.len() == a.len() && a.iter().zip(b).fold(0, |d, (a, b)| d | (a ^ b)) == 0
}

fn hash(parts: &[&[u8]]) -> [u8; 64] {
    let mut hash = Sha512::new();
    parts.iter().for_each(|p| hash.update(p));
    hash.finalize().into()
}

fn prime() -> U3072 {
    U3072::from_be_hex(N)
}

fn residue(n: &U3072) -> Number {
    let reduced = n.rem(&NonZero::new(prime()).unwrap_or(NonZero::ONE));
    DynResidue::new(&reduced, DynResidueParams::new(&prime()))
}

fn g() -> Number {
    residue(&U3072::from_u8(G))
}

/// At most [`LONG`] bytes.
fn small(bytes: &[u8]) -> U3072 {
    let mut all = [0; LONG];
    all[LONG - bytes.len()..].copy_from_slice(bytes);
    U3072::from_be_bytes(all)
}

fn without_zeros(bytes: &[u8]) -> &[u8] {
    &bytes[bytes.iter().take_while(|b| **b == 0).count()..]
}

/// The goggles' side, for the tests.
#[cfg(test)]
pub mod other {
    use super::*;

    pub struct Other {
        pub salt: [u8; 16],
        pub public: [u8; LONG],
        secret: U3072,
        verifier: Number,
    }

    impl Other {
        pub fn new(code: &str) -> Self {
            let (salt, secret) = (random().unwrap(), small(&random::<32>().unwrap()));
            let verifier = g().pow_bounded_exp(&password(code, &salt), HASH_BITS);
            let public = multiplier() * verifier + g().pow_bounded_exp(&secret, SECRET_BITS);
            Other {
                salt,
                public: public.retrieve().to_be_bytes(),
                secret,
                verifier,
            }
        }

        /// The key and our proof. `None`: a wrong code.
        pub fn prove(&self, theirs: &[u8], proof: &[u8]) -> Option<Proven> {
            let mix = small(&hash(&[theirs, &self.public]));
            let base = residue(&small(theirs)) * self.verifier.pow_bounded_exp(&mix, HASH_BITS);
            let shared = base.pow_bounded_exp(&self.secret, SECRET_BITS);
            let key = hash(&[without_zeros(&shared.retrieve().to_be_bytes())]);
            let expected = first_proof(&self.salt, theirs, &self.public, &key);
            let first = Proven {
                key,
                proof: expected,
            };
            same(&expected, proof).then(|| Proven {
                key,
                proof: second_proof(theirs, &first),
            })
        }
    }
}

#[cfg(test)]
mod tests {
    use super::other::Other;
    use super::*;

    #[test]
    fn the_right_code_gives_both_the_same_key() {
        let (goggles, mac) = (Other::new("0427"), Srp::new().unwrap());
        let ours = mac.answer("0427", &goggles.salt, &goggles.public).unwrap();
        let proven = goggles.prove(&mac.public, &ours.proof).unwrap();
        assert_eq!(proven.key, ours.key);
        assert!(mac.is_proven(&ours, &proven.proof));
        assert!(!mac.is_proven(&ours, &[0; 64]) && !mac.is_proven(&ours, &[]));
    }

    #[test]
    fn a_wrong_code_does_not() {
        let (goggles, mac) = (Other::new("0427"), Srp::new().unwrap());
        let ours = mac.answer("0428", &goggles.salt, &goggles.public).unwrap();
        assert!(goggles.prove(&mac.public, &ours.proof).is_none());
    }

    #[test]
    fn numbers_that_give_a_known_key_are_refused() {
        let mac = Srp::new().unwrap();
        assert!(mac.answer("0427", &[], &[0; LONG]).is_none());
        assert!(mac.answer("0427", &[], &prime().to_be_bytes()).is_none());
        assert!(mac.answer("0427", &[], &[1; LONG + 1]).is_none());
    }
}
