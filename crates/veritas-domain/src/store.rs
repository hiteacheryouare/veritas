use crate::{Change, CoreError, SecretChange};

/// Durable storage for the loaded budget. One command is one transaction.
pub trait Store {
	type Transaction<'a>: StoreTransaction
	where
		Self: 'a;

	fn begin(&mut self) -> Result<Self::Transaction<'_>, CoreError>;
}

/// If `apply` or `commit` fails, nothing from this transaction may persist.
/// Dropping a transaction without committing it rolls it back.
pub trait StoreTransaction {
	fn apply(&mut self, change: &Change) -> Result<(), CoreError>;
	/// Writes one card's encrypted number or PIN. Only the native store has
	/// somewhere to keep it; an Actual file never holds one.
	fn apply_secret(&mut self, _change: &SecretChange) -> Result<(), CoreError> {
		Err(CoreError::Internal(
			"this store keeps no card numbers".to_owned(),
		))
	}
	fn commit(self) -> Result<(), CoreError>;
	fn rollback(self) -> Result<(), CoreError>;
}
