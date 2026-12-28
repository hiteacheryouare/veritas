//! A card's encrypted number and PIN as storage sees them: bytes it can't
//! read. The encryption is veritas-vault's. These types are kept apart from
//! `Row` and `Change` on purpose, so nothing that walks a budget's changes
//! can reach one (docs/export-audit.md EXA-14, EXA-15).

use std::fmt;

use crate::CardId;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum CardField {
	Number,
	Pin,
}

impl CardField {
	pub const ALL: [CardField; 2] = [CardField::Number, CardField::Pin];

	pub fn stored(self) -> &'static str {
		match self {
			CardField::Number => "number",
			CardField::Pin => "pin",
		}
	}

	pub fn from_stored(text: &str) -> Option<Self> {
		CardField::ALL
			.into_iter()
			.find(|field| field.stored() == text)
	}
}

/// The one `card_vault` row, as veritas-vault's header is stored. None of it
/// opens anything without the password.
#[derive(Clone, PartialEq, Eq)]
pub struct CardVault {
	pub version: u32,
	pub salt: Vec<u8>,
	pub memory_kib: u32,
	pub passes: u32,
	pub lanes: u32,
	pub nonce: Vec<u8>,
	pub wrapped_key: Vec<u8>,
}

impl fmt::Debug for CardVault {
	fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
		f.write_str("CardVault")
	}
}

#[derive(Clone, PartialEq, Eq, Hash)]
pub struct SealedField {
	pub nonce: Vec<u8>,
	pub ciphertext: Vec<u8>,
}

impl fmt::Debug for SealedField {
	fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
		f.write_str("SealedField")
	}
}

/// One `card_secrets` row before and after a command. `None` is no row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SecretChange {
	pub card: CardId,
	pub field: CardField,
	pub before: Option<SealedField>,
	pub after: Option<SealedField>,
}

impl SecretChange {
	pub fn inverted(&self) -> Self {
		SecretChange {
			card: self.card.clone(),
			field: self.field,
			before: self.after.clone(),
			after: self.before.clone(),
		}
	}
}
