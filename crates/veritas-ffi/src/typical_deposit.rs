//! v46, docs/finance/forecasting.md FC-2: the typical deposit, net take-home
//! pay as the bank shows it, never gross. A Veritas-only setting that nothing
//! reads yet.

use veritas_domain::{AccountId, CoreError, Money};
use veritas_session::Backend;
use veritas_session::typical_deposit::{self as core, TypicalDeposit as Stored};

use crate::FfiError;
use crate::session::{Core, Session};

/// How often the typical deposit lands. `varies` is for pay that has no
/// steady rhythm.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum DepositCadence {
	Weekly,
	EveryTwoWeeks,
	TwiceMonthly,
	Monthly,
	Varies,
}

impl From<core::DepositCadence> for DepositCadence {
	fn from(value: core::DepositCadence) -> Self {
		match value {
			core::DepositCadence::Weekly => DepositCadence::Weekly,
			core::DepositCadence::EveryTwoWeeks => DepositCadence::EveryTwoWeeks,
			core::DepositCadence::TwiceMonthly => DepositCadence::TwiceMonthly,
			core::DepositCadence::Monthly => DepositCadence::Monthly,
			core::DepositCadence::Varies => DepositCadence::Varies,
		}
	}
}

impl From<DepositCadence> for core::DepositCadence {
	fn from(value: DepositCadence) -> Self {
		match value {
			DepositCadence::Weekly => core::DepositCadence::Weekly,
			DepositCadence::EveryTwoWeeks => core::DepositCadence::EveryTwoWeeks,
			DepositCadence::TwiceMonthly => core::DepositCadence::TwiceMonthly,
			DepositCadence::Monthly => core::DepositCadence::Monthly,
			DepositCadence::Varies => core::DepositCadence::Varies,
		}
	}
}

/// What `Command::SetTypicalDeposit` takes.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TypicalDepositInput {
	/// Net take-home pay in minor units, above 0.
	pub amount: i64,
	pub cadence: DepositCadence,
	/// The account the deposit lands in: a live, open one, or `nil`.
	pub account_id: Option<String>,
}

/// The stored typical deposit.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TypicalDeposit {
	/// Net take-home pay in minor units: the deposit the bank shows.
	pub amount: i64,
	pub cadence: DepositCadence,
	/// The account it was set to land in. It can have been closed or deleted
	/// since.
	pub account_id: Option<String>,
}

impl TypicalDepositInput {
	pub(crate) fn into_core(self) -> Result<Stored, CoreError> {
		Stored::new(
			Money::from_minor(self.amount),
			self.cadence.into(),
			self.account_id.map(AccountId::new),
		)
	}
}

impl From<Stored> for TypicalDeposit {
	fn from(value: Stored) -> Self {
		TypicalDeposit {
			amount: value.amount().minor(),
			cadence: value.cadence().into(),
			account_id: value.account().map(ToString::to_string),
		}
	}
}

impl<B: Backend> Core<B> {
	pub(crate) fn typical_deposit(&self) -> Result<Option<TypicalDeposit>, FfiError> {
		self.call(|session| Ok(core::typical_deposit(session.data()?).map(Into::into)))
	}
}

#[uniffi::export]
impl Session {
	/// v46. The typical deposit, or `nil` when none is set or the stored one
	/// can't be read. Nothing in Veritas reads it yet.
	pub fn typical_deposit(&self) -> Result<Option<TypicalDeposit>, FfiError> {
		self.core.typical_deposit()
	}
}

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
