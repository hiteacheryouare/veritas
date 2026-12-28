//! `card_vault` and `card_secrets` (docs/finance/wallet.md WAL-5.1a). Nothing
//! that reads a budget calls into here: only locking, unlocking and editing a
//! card's number or PIN do.

use std::collections::BTreeSet;
use std::time::Duration;

use rusqlite::types::ValueRef;
use rusqlite::{Connection, OptionalExtension, Row, TransactionBehavior, params};
use veritas_domain::{CardField, CardId, CardVault, CoreError, SealedField, SecretChange};

use crate::storage;
use crate::working_copy::{BUSY_TIMEOUT, WorkingCopy};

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
			.prepare("SELECT card_id, field FROM card_secrets WHERE typeof(card_id) = 'text' AND typeof(field) = 'text'")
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
	/// reading and the log is still there. It never waits for that reader.
	pub fn empty_log(&self) -> Result<bool, CoreError> {
		let conn = self.connection();
		conn.busy_timeout(Duration::ZERO).map_err(storage)?;
		let busy = conn.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |row| {
			row.get::<_, i64>(0)
		});
		conn.busy_timeout(BUSY_TIMEOUT).map_err(storage)?;
		Ok(busy.map_err(storage)? == 0)
	}
}

/// A column that was altered reads as 0 or as nothing, which no password and no
/// key opens. An error here would read as a failure to read the budget.
fn number(row: &Row<'_>, column: usize) -> rusqlite::Result<u32> {
	Ok(match row.get_ref(column)? {
		ValueRef::Integer(number) => u32::try_from(number).unwrap_or(0),
		_ => 0,
	})
}

fn bytes(row: &Row<'_>, column: usize) -> rusqlite::Result<Vec<u8>> {
	Ok(match row.get_ref(column)? {
		ValueRef::Blob(bytes) => bytes.to_vec(),
		_ => Vec::new(),
	})
}

fn read_vault(conn: &Connection) -> Result<Option<CardVault>, CoreError> {
	conn.query_row(
		"SELECT version, salt, memory_kib, passes, lanes, nonce, wrapped_key FROM card_vault WHERE id = 1",
		[],
		|row| {
			Ok(CardVault {
				version: number(row, 0)?,
				salt: bytes(row, 1)?,
				memory_kib: number(row, 2)?,
				passes: number(row, 3)?,
				lanes: number(row, 4)?,
				nonce: bytes(row, 5)?,
				wrapped_key: bytes(row, 6)?,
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
				nonce: bytes(row, 0)?,
				ciphertext: bytes(row, 1)?,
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
