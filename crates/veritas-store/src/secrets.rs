//! `card_vault` and `card_secrets` (docs/finance/wallet.md WAL-5.1a). Nothing
//! that reads a budget calls into here: only locking, unlocking and editing a
//! card's number or PIN do.

use std::collections::BTreeSet;

use rusqlite::{Connection, OptionalExtension, TransactionBehavior, params};
use veritas_domain::{CardField, CardId, CardVault, CoreError, SealedField, SecretChange};

use crate::storage;
use crate::working_copy::WorkingCopy;

impl WorkingCopy {
	pub fn card_vault(&self) -> Result<Option<CardVault>, CoreError> {
		read_vault(self.connection())
	}

	pub fn card_secret(
		&self,
		card: &CardId,
		field: CardField,
	) -> Result<Option<SealedField>, CoreError> {
		read_secret(self.connection(), card, field)
	}

	/// Which cards have a number or PIN saved, without reading either.
	pub fn saved_card_fields(&self) -> Result<BTreeSet<(CardId, CardField)>, CoreError> {
		let mut statement = self
			.connection()
			.prepare("SELECT card_id, field FROM card_secrets")
			.map_err(storage)?;
		let rows = statement
			.query_map([], |row| {
				Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
			})
			.map_err(storage)?;
		let mut saved = BTreeSet::new();
		for row in rows {
			let (card, field) = row.map_err(storage)?;
			if let Some(field) = CardField::from_stored(&field) {
				saved.insert((CardId::new(card), field));
			}
		}
		Ok(saved)
	}

	/// Puts `new` in place of `expected` and writes `resealed` with it, all or
	/// nothing. Refuses when the budget holds anything else, so a password
	/// worked out against an older vault can't replace a newer one.
	pub fn replace_card_vault(
		&mut self,
		expected: Option<&CardVault>,
		new: &CardVault,
		resealed: &[SecretChange],
	) -> Result<(), CoreError> {
		self.ensure_writable()?;
		let tx = self
			.connection_mut()
			.transaction_with_behavior(TransactionBehavior::Immediate)
			.map_err(storage)?;
		if read_vault(&tx)?.as_ref() != expected {
			return Err(CoreError::Storage("the card vault changed".to_owned()));
		}
		for change in resealed {
			apply(&tx, change)?;
		}
		tx.execute("DELETE FROM card_vault", []).map_err(storage)?;
		tx.execute(
			"INSERT INTO card_vault (id, version, salt, memory_kib, passes, lanes, nonce, wrapped_key) VALUES (1, ?1, ?2, ?3, ?4, ?5, ?6, ?7)",
			params![
				new.version,
				new.salt,
				new.memory_kib,
				new.passes,
				new.lanes,
				new.nonce,
				new.wrapped_key
			],
		)
		.map_err(storage)?;
		tx.commit().map_err(storage)
	}

	/// Deletes the password and every number and PIN it encrypted.
	pub fn erase_card_vault(&mut self) -> Result<(), CoreError> {
		self.ensure_writable()?;
		let tx = self
			.connection_mut()
			.transaction_with_behavior(TransactionBehavior::Immediate)
			.map_err(storage)?;
		tx.execute("DELETE FROM card_secrets", [])
			.map_err(storage)?;
		tx.execute("DELETE FROM card_vault", []).map_err(storage)?;
		tx.commit().map_err(storage)
	}

	/// Empties the write-ahead log into the database, so bytes `secure_delete`
	/// overwrote there aren't still in the log. `false` when something was
	/// reading and the log is still there.
	pub fn empty_log(&self) -> Result<bool, CoreError> {
		let busy: i64 = self
			.connection()
			.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |row| row.get(0))
			.map_err(storage)?;
		Ok(busy == 0)
	}
}

fn read_vault(conn: &Connection) -> Result<Option<CardVault>, CoreError> {
	conn.query_row(
		"SELECT version, salt, memory_kib, passes, lanes, nonce, wrapped_key FROM card_vault WHERE id = 1",
		[],
		|row| {
			Ok(CardVault {
				version: row.get(0)?,
				salt: row.get(1)?,
				memory_kib: row.get(2)?,
				passes: row.get(3)?,
				lanes: row.get(4)?,
				nonce: row.get(5)?,
				wrapped_key: row.get(6)?,
			})
		},
	)
	.optional()
	.map_err(storage)
}

fn read_secret(
	conn: &Connection,
	card: &CardId,
	field: CardField,
) -> Result<Option<SealedField>, CoreError> {
	conn.query_row(
		"SELECT nonce, ciphertext FROM card_secrets WHERE card_id = ?1 AND field = ?2",
		params![card.as_str(), field.stored()],
		|row| {
			Ok(SealedField {
				nonce: row.get(0)?,
				ciphertext: row.get(1)?,
			})
		},
	)
	.optional()
	.map_err(storage)
}

/// Writes `change.after`, and refuses when the row isn't `change.before`.
pub(crate) fn apply(conn: &Connection, change: &SecretChange) -> Result<(), CoreError> {
	if read_secret(conn, &change.card, change.field)? != change.before {
		return Err(CoreError::Storage(
			"a card's saved details changed".to_owned(),
		));
	}
	match &change.after {
		Some(sealed) => conn.execute(
			"INSERT INTO card_secrets (card_id, field, nonce, ciphertext) VALUES (?1, ?2, ?3, ?4)
			ON CONFLICT (card_id, field) DO UPDATE SET nonce = excluded.nonce, ciphertext = excluded.ciphertext",
			params![
				change.card.as_str(),
				change.field.stored(),
				sealed.nonce,
				sealed.ciphertext
			],
		),
		None => conn.execute(
			"DELETE FROM card_secrets WHERE card_id = ?1 AND field = ?2",
			params![change.card.as_str(), change.field.stored()],
		),
	}
	.map(drop)
	.map_err(storage)
}
