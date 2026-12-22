//! v68, docs/finance/bills.md BL-5: the cadence onboarding's paycheck answer
//! carries into `Command::CreatePaycheckBill`. v69: the next payday it may
//! carry too, and what the screen reads back for it.

use veritas_session::paycheck_bill as core;

use crate::FfiError;

/// How often the paycheck lands. `varies` is for pay that has no steady
/// rhythm, and makes no bill.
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

/// v69, BL-5 rules 16 and 17: what a picked next payday makes. `start` is the
/// picked date, `first` the first payday the repeat gives (the month's last
/// day when a 29th or 30th is picked), `shown` the date that payday falls due
/// after a weekend move, and `days` the days of the month it repeats on, -1
/// for the last day (none for a weekly cadence).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PaycheckDates {
	pub start: String,
	pub first: String,
	pub shown: String,
	pub days: Vec<i8>,
}

/// v69. Checks a picked next payday for onboarding's paycheck question, with
/// no budget open: `nil` when the cadence varies (no bill, so no date), else
/// the dates the bill would have. A date before `today`, one whose weekend
/// move lands before it, one past the cadence's longest gap, or a
/// twice-monthly 14th is `Invalid` with the message to show.
#[uniffi::export]
pub fn paycheck_dates(
	cadence: DepositCadence,
	next_payday: String,
	today: String,
) -> Result<Option<PaycheckDates>, FfiError> {
	crate::guard(|| {
		let picked = crate::budget::civil_date(&next_payday)?;
		let today = crate::budget::civil_date(&today)?;
		Ok(
			core::paycheck_dates(cadence.into(), picked, today)?.map(|dates| PaycheckDates {
				start: dates.start.to_string(),
				first: dates.first.to_string(),
				shown: dates.shown.to_string(),
				days: dates.days,
			}),
		)
	})
}
