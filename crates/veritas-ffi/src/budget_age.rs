//! v68, docs/finance/celebrations.md CEL-2: the budget's age on its birthday.

use veritas_session::Backend;

use crate::FfiError;
use crate::session::{Core, Session};

impl<B: Backend> Core<B> {
	pub(crate) fn budget_age(&self, today: &str) -> Result<Option<u32>, FfiError> {
		let today = crate::budget::civil_date(today)?;
		self.call(|session| {
			Ok(veritas_session::budget_age::budget_age(
				session.data()?,
				today,
			))
		})
	}
}

#[uniffi::export]
impl Session {
	/// v68, docs/finance/celebrations.md CEL-2: `n` when `today` is the
	/// budget's `n`th birthday, counted from its first transaction that isn't
	/// a starting balance, else `nil`. Read, never stored.
	pub fn budget_age(&self, today: String) -> Result<Option<u32>, FfiError> {
		self.core.budget_age(&today)
	}
}
