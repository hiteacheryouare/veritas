//! A budget's card numbers and PINs, encrypted under its one password
//! (docs/finance/wallet.md WAL-6). It takes and returns bytes, keeps nothing,
//! and uses no platform's own key store or cryptography, so a budget opens
//! the same way on every system.
//!
//! argon2id turns the password into a key that encrypts a random data key,
//! and the data key encrypts each field with XChaCha20-Poly1305. A new
//! password gets a new data key, so an older copy of the budget and its
//! password open nothing saved later. Nothing can recover a forgotten one.

mod key;
mod secret;

pub use key::{Cost, DataKey, Header, Sealed, create};
pub use secret::Secret;

#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
pub enum VaultError {
	/// The password is wrong, or the stored key was altered: the two can't be
	/// told apart.
	#[error("the password doesn't open these cards")]
	WrongPassword,
	#[error("the encrypted details are damaged")]
	Damaged,
	#[error("a newer Veritas encrypted these cards")]
	Unsupported,
	#[error("the password is empty")]
	EmptyPassword,
	#[error("the text is too long to encrypt")]
	TooLong,
	#[error("there isn't enough free memory to check the password")]
	OutOfMemory,
	#[error("the system gave no random numbers")]
	NoRandomness,
}
