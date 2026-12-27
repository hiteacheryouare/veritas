use argon2::{Algorithm, Argon2, Block, Params, Version};
use chacha20poly1305::aead::{Aead, Generate, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};

use crate::VaultError;
use crate::secret::{Secret, wipe};

const VERSION: u32 = 1;
const KEY_LEN: usize = 32;
const NONCE_LEN: usize = 24;
const SALT_LEN: usize = 16;
const TAG_LEN: usize = 16;

const KEY_LABEL: &[u8] = b"veritas card vault: data key";
const FIELD_LABEL: &[u8] = b"veritas card vault: field";

/// Plaintext is padded to a multiple of this, so the ciphertext doesn't say
/// how many digits a PIN has.
const PADDED_TO: usize = 64;
const MAX_TEXT_LEN: usize = 1024;

/// What one guess at the password costs. It is stored with the budget, so
/// raising [`Cost::STANDARD`] later still opens what was made before.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Cost {
	pub memory_kib: u32,
	pub passes: u32,
	pub lanes: u32,
}

impl Cost {
	pub const STANDARD: Cost = Cost {
		memory_kib: 256 * 1024,
		passes: 3,
		lanes: 1,
	};

	/// The most a file may ask for. A crafted one could otherwise make
	/// checking a password take all the memory or never finish.
	const MOST: Cost = Cost {
		memory_kib: 1024 * 1024,
		passes: 16,
		lanes: 4,
	};

	fn is_allowed(self) -> bool {
		self.memory_kib <= Cost::MOST.memory_kib
			&& self.passes <= Cost::MOST.passes
			&& self.lanes <= Cost::MOST.lanes
	}
}

/// What a budget stores to check its password. None of it is secret, but
/// guessing the password against it is possible for whoever holds the file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Header {
	pub version: u32,
	pub salt: Vec<u8>,
	pub cost: Cost,
	pub nonce: Vec<u8>,
	pub wrapped_key: Vec<u8>,
}

/// One encrypted field.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Sealed {
	pub nonce: Vec<u8>,
	pub ciphertext: Vec<u8>,
}

/// The key that encrypts a budget's numbers and PINs, held while they are
/// unlocked.
pub struct DataKey(Secret);

/// argon2's working memory holds what the password is derived from, and the
/// crate doesn't wipe it.
struct WorkingMemory(Vec<Block>);

impl Drop for WorkingMemory {
	fn drop(&mut self) {
		wipe(&mut self.0);
	}
}

/// A new vault with no fields in it yet.
///
/// The password's bytes are used as given. The same typed password can reach
/// here as different Unicode on another system, so the caller passes it in
/// normalization form C.
pub fn create(password: &Secret, cost: Cost) -> Result<(Header, DataKey), VaultError> {
	let mut fresh: [u8; KEY_LEN] = random()?;
	let key = DataKey(Secret::from_bytes(fresh.to_vec()));
	wipe(&mut fresh);
	let header = wrap(&key, password, cost)?;
	Ok((header, key))
}

/// The header for `new` in place of `old`. Every field stays as it is.
pub fn change_password(
	header: &Header,
	old: &Secret,
	new: &Secret,
	cost: Cost,
) -> Result<Header, VaultError> {
	wrap(&header.open(old)?, new, cost)
}

fn wrap(key: &DataKey, password: &Secret, cost: Cost) -> Result<Header, VaultError> {
	let salt: [u8; SALT_LEN] = random()?;
	let mut header = Header {
		version: VERSION,
		salt: salt.to_vec(),
		cost,
		nonce: Vec::new(),
		wrapped_key: Vec::new(),
	};
	let password_key = header.password_key(password)?;
	let sealed = encrypt(&password_key, &header.associated_data(), key.0.bytes())?;
	header.nonce = sealed.nonce;
	header.wrapped_key = sealed.ciphertext;
	Ok(header)
}

impl Header {
	/// The data key, if `password` is the one it was made with. This takes as
	/// long as [`Cost`] says, so it never runs where a person's typing waits.
	pub fn open(&self, password: &Secret) -> Result<DataKey, VaultError> {
		if self.version != VERSION {
			return Err(VaultError::Unsupported);
		}
		if self.nonce.len() != NONCE_LEN || self.wrapped_key.len() != KEY_LEN + TAG_LEN {
			return Err(VaultError::Damaged);
		}
		let password_key = self.password_key(password)?;
		decrypt(
			&password_key,
			&self.associated_data(),
			&self.nonce,
			&self.wrapped_key,
		)
		.map(DataKey)
		.map_err(|_| VaultError::WrongPassword)
	}

	fn password_key(&self, password: &Secret) -> Result<Secret, VaultError> {
		if password.is_empty() {
			return Err(VaultError::EmptyPassword);
		}
		if !self.cost.is_allowed() || self.salt.len() != SALT_LEN {
			return Err(VaultError::Damaged);
		}
		let params = Params::new(
			self.cost.memory_kib,
			self.cost.passes,
			self.cost.lanes,
			Some(KEY_LEN),
		)
		.map_err(|_| VaultError::Damaged)?;
		let mut memory = WorkingMemory(Vec::new());
		memory
			.0
			.try_reserve_exact(params.block_count())
			.map_err(|_| VaultError::OutOfMemory)?;
		memory.0.resize(params.block_count(), Block::new());
		let mut key = Secret::from_bytes(vec![0; KEY_LEN]);
		Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
			.hash_password_into_with_memory(
				password.bytes(),
				&self.salt,
				key.bytes_mut(),
				&mut memory.0,
			)
			.map_err(|_| VaultError::Damaged)?;
		Ok(key)
	}

	fn associated_data(&self) -> Vec<u8> {
		let mut data = KEY_LABEL.to_vec();
		for number in [
			self.version,
			self.cost.memory_kib,
			self.cost.passes,
			self.cost.lanes,
		] {
			data.extend(number.to_le_bytes());
		}
		data.extend(&self.salt);
		data
	}
}

impl DataKey {
	/// Encrypts one field of one card. The result opens only as that field of
	/// that card, so moving it to another row in the file is noticed.
	pub fn seal(&self, card: &str, field: &str, text: &Secret) -> Result<Sealed, VaultError> {
		if text.bytes().len() > MAX_TEXT_LEN {
			return Err(VaultError::TooLong);
		}
		encrypt(&self.0, &field_data(card, field), padded(text).bytes())
	}

	pub fn open(&self, card: &str, field: &str, sealed: &Sealed) -> Result<Secret, VaultError> {
		let padded = decrypt(
			&self.0,
			&field_data(card, field),
			&sealed.nonce,
			&sealed.ciphertext,
		)?;
		unpadded(&padded).ok_or(VaultError::Damaged)
	}
}

fn field_data(card: &str, field: &str) -> Vec<u8> {
	let mut data = FIELD_LABEL.to_vec();
	data.extend(VERSION.to_le_bytes());
	for part in [card, field] {
		data.extend((part.len() as u64).to_le_bytes());
		data.extend(part.as_bytes());
	}
	data
}

fn padded(text: &Secret) -> Secret {
	let length = text.bytes().len();
	let whole = (length + 4).next_multiple_of(PADDED_TO);
	let mut bytes = Vec::with_capacity(whole);
	bytes.extend((length as u32).to_le_bytes());
	bytes.extend(text.bytes());
	bytes.resize(whole, 0);
	Secret::from_bytes(bytes)
}

fn unpadded(padded: &Secret) -> Option<Secret> {
	let (length, rest) = padded.bytes().split_first_chunk::<4>()?;
	let text = rest.get(..usize::try_from(u32::from_le_bytes(*length)).ok()?)?;
	std::str::from_utf8(text).ok()?;
	Some(Secret::from_bytes(text.to_vec()))
}

fn cipher(key: &Secret) -> Result<XChaCha20Poly1305, VaultError> {
	XChaCha20Poly1305::new_from_slice(key.bytes()).map_err(|_| VaultError::Damaged)
}

fn encrypt(key: &Secret, associated_data: &[u8], text: &[u8]) -> Result<Sealed, VaultError> {
	let nonce: [u8; NONCE_LEN] = random()?;
	let ciphertext = cipher(key)?
		.encrypt(
			&XNonce::from(nonce),
			Payload {
				msg: text,
				aad: associated_data,
			},
		)
		.map_err(|_| VaultError::TooLong)?;
	Ok(Sealed {
		nonce: nonce.to_vec(),
		ciphertext,
	})
}

fn decrypt(
	key: &Secret,
	associated_data: &[u8],
	nonce: &[u8],
	ciphertext: &[u8],
) -> Result<Secret, VaultError> {
	let nonce: [u8; NONCE_LEN] = nonce.try_into().map_err(|_| VaultError::Damaged)?;
	cipher(key)?
		.decrypt(
			&XNonce::from(nonce),
			Payload {
				msg: ciphertext,
				aad: associated_data,
			},
		)
		.map(Secret::from_bytes)
		.map_err(|_| VaultError::Damaged)
}

fn random<const N: usize>() -> Result<[u8; N], VaultError> {
	<[u8; N]>::try_generate().map_err(|_| VaultError::NoRandomness)
}
