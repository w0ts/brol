//! The pairing with goggles: once with the code that they show, then each time with the keys from then.

use x25519_dalek::{PublicKey, StaticSecret};

use crate::client::Client;
use crate::fail::Fail;
use crate::keyring::{signed_by, Keyring};
use crate::random::random;
use crate::seal::{derive, open, seal};
use crate::srp::Srp;
use crate::tlv::{self, Tlv};

const SETUP: &str = "/pair-setup";
const VERIFY: &str = "/pair-verify";
/// The kind of pairing: one that stays.
const STAYS: &str = "3";
/// Why the goggles refuse.
const WRONG: u8 = 2;
const WAIT: u8 = 3;

fn say(client: &mut Client, to: (&str, &str), all: &[(u8, &[u8])]) -> Result<Tlv, Fail> {
    let answer = client.pair(to.0, to.1, &tlv::write(all))?.good()?;
    let answer = Tlv::read(&answer.body).ok_or(Fail::Nonsense)?;
    match answer.byte(tlv::ERROR) {
        None => Ok(answer),
        Some(WRONG) => Err(Fail::Wrong),
        Some(WAIT) => Err(Fail::Wait),
        Some(_) => Err(Fail::NotPaired),
    }
}

/// Both prove that they know the code.
fn prove(
    client: &mut Client,
    code: impl FnOnce() -> Result<String, Fail>,
) -> Result<[u8; 64], Fail> {
    let first = [(tlv::METHOD, &[0][..]), (tlv::STATE, &[1])];
    let asked = say(client, (SETUP, STAYS), &first)?;
    let salt = asked.get(tlv::SALT).ok_or(Fail::Nonsense)?;
    let theirs = asked.get(tlv::PUBLIC_KEY).ok_or(Fail::Nonsense)?;
    let side = Srp::new()?;
    let ours = side.answer(&code()?, salt, theirs).ok_or(Fail::Nonsense)?;
    let answer = say(
        client,
        (SETUP, STAYS),
        &[
            (tlv::STATE, &[3]),
            (tlv::PUBLIC_KEY, &side.public),
            (tlv::PROOF, &ours.proof),
        ],
    )?;
    let proof = answer.get(tlv::PROOF).unwrap_or_default();
    if !side.is_proven(&ours, proof) {
        return Err(Fail::Nonsense);
    }
    Ok(ours.key)
}

/// `called`: what the network calls it. `code`: asks the user for what the goggles show. Afterwards both know each other's keys.
pub fn with_code(
    client: &mut Client,
    ring: &Keyring,
    called: &[&str],
    code: impl FnOnce() -> Result<String, Fail>,
) -> Result<(), Fail> {
    client.pair("/pair-pin-start", STAYS, &[])?.good()?;
    let shared = prove(client, code)?;
    let key = derive(
        &shared,
        b"Pair-Setup-Encrypt-Salt",
        b"Pair-Setup-Encrypt-Info",
    );
    let ours = derive(
        &shared,
        b"Pair-Setup-Controller-Sign-Salt",
        b"Pair-Setup-Controller-Sign-Info",
    );
    let (id, public) = (ring.id.as_bytes(), ring.public());
    let signature = ring.sign(&[&ours, id, &public].concat());
    let inner = tlv::write(&[
        (tlv::IDENTIFIER, id),
        (tlv::PUBLIC_KEY, &public),
        (tlv::SIGNATURE, &signature),
    ]);
    let sealed = seal(&key, b"PS-Msg05", &inner).ok_or(Fail::Nonsense)?;
    let last = [(tlv::STATE, &[5][..]), (tlv::ENCRYPTED, &sealed)];
    let answer = say(client, (SETUP, STAYS), &last)?;
    let inner = open(&key, b"PS-Msg06", &answer).ok_or(Fail::Nonsense)?;
    let get = |kind| inner.get(kind).unwrap_or_default();
    let theirs = derive(
        &shared,
        b"Pair-Setup-Accessory-Sign-Salt",
        b"Pair-Setup-Accessory-Sign-Info",
    );
    let id = get(tlv::IDENTIFIER);
    let public = <[u8; 32]>::try_from(get(tlv::PUBLIC_KEY)).map_err(|_| Fail::Nonsense)?;
    let signed = [&theirs, id, &public].concat();
    if id.is_empty() || !signed_by(&public, &signed, get(tlv::SIGNATURE)) {
        return Err(Fail::Nonsense);
    }
    ring.remember(id, public, called)?;
    Ok(())
}

/// Each proves to be the one from then. Gives what both share. [`Fail::NotPaired`]: they are none that we know.
/// [`Fail::Forgotten`]: they are, but forgot us.
pub fn again(client: &mut Client, ring: &Keyring) -> Result<Vec<u8>, Fail> {
    let secret = StaticSecret::from(random::<32>()?);
    let ours = PublicKey::from(&secret).to_bytes();
    let first = [(tlv::STATE, &[1][..]), (tlv::PUBLIC_KEY, &ours)];
    let answer = say(client, (VERIFY, STAYS), &first).map_err(forgotten)?;
    let theirs = answer.get(tlv::PUBLIC_KEY).unwrap_or_default();
    let theirs = <[u8; 32]>::try_from(theirs).map_err(|_| Fail::Nonsense)?;
    let shared = secret.diffie_hellman(&PublicKey::from(theirs));
    if !shared.was_contributory() {
        return Err(Fail::Nonsense);
    }
    let key = derive(
        shared.as_bytes(),
        b"Pair-Verify-Encrypt-Salt",
        b"Pair-Verify-Encrypt-Info",
    );
    let inner = open(&key, b"PV-Msg02", &answer).ok_or(Fail::Nonsense)?;
    let id = inner.get(tlv::IDENTIFIER).unwrap_or_default();
    let known = ring.knows(id).ok_or(Fail::NotPaired)?;
    let signature = inner.get(tlv::SIGNATURE).unwrap_or_default();
    if !signed_by(&known, &[&theirs, id, &ours].concat(), signature) {
        return Err(Fail::NotPaired);
    }
    let id = ring.id.as_bytes();
    let signature = ring.sign(&[&ours, id, &theirs].concat());
    let inner = tlv::write(&[(tlv::IDENTIFIER, id), (tlv::SIGNATURE, &signature)]);
    let sealed = seal(&key, b"PV-Msg03", &inner).ok_or(Fail::Nonsense)?;
    let last = [(tlv::STATE, &[3][..]), (tlv::ENCRYPTED, &sealed)];
    say(client, (VERIFY, STAYS), &last).map_err(|fail| match forgotten(fail) {
        Fail::NotPaired => Fail::Forgotten,
        other => other,
    })?;
    Ok(shared.to_bytes().to_vec())
}

fn forgotten(fail: Fail) -> Fail {
    match fail {
        Fail::Wrong | Fail::Refused => Fail::NotPaired,
        other => other,
    }
}
