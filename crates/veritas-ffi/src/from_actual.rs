//! An Actual export's choices and review, and what Actual changed in a file
//! that came back (docs/export-audit.md 4, docs/finance/import-export.md EXP-6).

use veritas_domain::{BudgetData, CardMove, CoreError};
use veritas_engine::Envelope;
use veritas_session::ActualExportChoices;
use veritas_session::wallet::budget_moved;

use crate::Month;
use crate::bills::BillFiling;
use crate::money::CategoryKind;

/// v83.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct ActualExportOptions {
	/// Add the `Veritas:` line to the notes `ActualExportReview` names.
	pub note_lines: bool,
	/// Actual's `dateFormat`, such as `dd/MM/yyyy`, written only when the
	/// budget has none.
	#[uniffi(default = None)]
	pub date_format: Option<String>,
	/// Actual's `firstDayOfWeekIdx`, `0` for Sunday to `6`, the same way.
	#[uniffi(default = None)]
	pub first_day_of_week: Option<String>,
}

impl From<ActualExportOptions> for ActualExportChoices {
	fn from(options: ActualExportOptions) -> Self {
		ActualExportChoices {
			note_lines: options.note_lines,
			date_format: options.date_format,
			first_day_of_week: options.first_day_of_week,
		}
	}
}

/// v83. What to show before the save panel of an Actual export, one paragraph
/// to a line. The same twice when the budget has nothing for a note line.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ActualExportReview {
	pub with_note_lines: Vec<String>,
	pub without_note_lines: Vec<String>,
	/// Whether any note gets a line, so there's something to switch off.
	pub has_note_lines: bool,
}

/// v83, EXP-6. Something changed in Actual, by the name it goes by, and what
/// importing the file did about it. Amounts are in cents. A tax bucket is a
/// TAX-2 id or `none`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum ActualEdit {
	TargetChanged {
		goal: String,
		from: i64,
		to: i64,
	},
	GoalReopened {
		goal: String,
	},
	/// Shown again in Actual, but its envelope isn't for spending any more.
	GoalStaysClosed {
		goal: String,
		kind: CategoryKind,
	},
	GoalLineUnreadable {
		goal: String,
		target: i64,
	},
	SeveralGoalLines {
		goal: String,
		target: i64,
	},
	GoalLineNotPositive {
		goal: String,
		target: i64,
	},
	EnvelopeUnarchived {
		envelope: String,
	},
	/// `bill` is `nil` when it has neither a name nor a payee, and it goes by
	/// where it's filed and its account.
	BillRestarted {
		bill: Option<String>,
		filing: BillFiling,
		account: Option<String>,
	},
	BillRenamed {
		from: String,
		to: String,
	},
	TagRenamed {
		from: String,
		to: String,
		bucket: String,
	},
	/// `to` had a bucket of its own already, which stays.
	TagKeepsItsBucket {
		from: String,
		to: String,
		stays: String,
		dropped: String,
	},
	/// EXP-6.4. A gift or transit card's row was deleted, split or moved off
	/// its card, and the budget that moved with it stays in `to`. An envelope
	/// is `nil` for To Budget. `amount` is above 0.
	SetAsideStays {
		card: String,
		amount: i64,
		from: Option<String>,
		to: Option<String>,
		month: Month,
	},
}

impl ActualEdit {
	/// `None` when there is nothing to move back.
	pub(crate) fn set_aside_stays(
		data: &BudgetData,
		record: &CardMove,
	) -> Result<Option<Self>, CoreError> {
		let name = |envelope: Envelope| match envelope {
			Envelope::ToBudget => None,
			Envelope::Category(id) => data.categories.get(&id).map(|row| row.name.clone()),
		};
		Ok(
			budget_moved(data, record)?.map(|moved| ActualEdit::SetAsideStays {
				card: data
					.accounts
					.get(&record.account)
					.map(|account| account.name.clone())
					.unwrap_or_default(),
				amount: moved.amount.minor(),
				from: name(moved.from),
				to: name(moved.to),
				month: moved.month.into(),
			}),
		)
	}
}

impl From<&veritas_session::ActualEdit> for ActualEdit {
	fn from(edit: &veritas_session::ActualEdit) -> Self {
		use veritas_session::ActualEdit as Edit;
		match edit.clone() {
			Edit::TargetChanged { goal, from, to } => ActualEdit::TargetChanged {
				goal,
				from: from.minor(),
				to: to.minor(),
			},
			Edit::GoalReopened { goal } => ActualEdit::GoalReopened { goal },
			Edit::GoalStaysClosed { goal, kind } => ActualEdit::GoalStaysClosed {
				goal,
				kind: kind.into(),
			},
			Edit::GoalLineUnreadable { goal, target } => ActualEdit::GoalLineUnreadable {
				goal,
				target: target.minor(),
			},
			Edit::SeveralGoalLines { goal, target } => ActualEdit::SeveralGoalLines {
				goal,
				target: target.minor(),
			},
			Edit::GoalLineNotPositive { goal, target } => ActualEdit::GoalLineNotPositive {
				goal,
				target: target.minor(),
			},
			Edit::EnvelopeUnarchived { envelope } => ActualEdit::EnvelopeUnarchived { envelope },
			Edit::BillRestarted {
				bill,
				filing,
				account,
			} => ActualEdit::BillRestarted {
				bill,
				filing: filing.into(),
				account,
			},
			Edit::BillRenamed { from, to } => ActualEdit::BillRenamed { from, to },
			Edit::TagRenamed { from, to, bucket } => ActualEdit::TagRenamed { from, to, bucket },
			Edit::TagKeepsItsBucket {
				from,
				to,
				stays,
				dropped,
			} => ActualEdit::TagKeepsItsBucket {
				from,
				to,
				stays,
				dropped,
			},
		}
	}
}

#[cfg(test)]
mod tests {
	#![allow(clippy::unwrap_used, reason = "tests fail by panicking")]

	use veritas_domain::{
		AccountId, BudgetType, Category, CategoryGroupId, CategoryId, Money, TransactionId,
		YearMonth,
	};

	use super::*;

	fn envelope(id: &str, name: &str) -> (CategoryId, Category) {
		let id = CategoryId::new(id);
		let row = Category {
			id: id.clone(),
			name: name.to_owned(),
			group: CategoryGroupId::new("group"),
			is_income: false,
			hidden: false,
			sort_order: 0.0,
			tombstone: false,
		};
		(id, row)
	}

	#[test]
	fn a_dropped_set_aside_names_both_envelopes_and_says_nothing_when_nothing_moved() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.categories.extend([
			envelope("gift", "Gift cards"),
			envelope("food", "Groceries"),
		]);
		let edit = |amount: i64, other: Option<&str>| {
			let record = CardMove {
				transaction: TransactionId::new("t"),
				account: AccountId::new("card"),
				other_account: None,
				envelope: CategoryId::new("gift"),
				other: other.map(CategoryId::new),
				month: YearMonth::parse("2027-03").unwrap(),
				amount: Money::from_minor(amount),
				owed: Money::ZERO,
			};
			ActualEdit::set_aside_stays(&data, &record).unwrap()
		};
		let stays = |from: Option<&str>, to: Option<&str>| {
			Some(ActualEdit::SetAsideStays {
				card: String::new(),
				amount: 4_000,
				from: from.map(str::to_owned),
				to: to.map(str::to_owned),
				month: YearMonth::parse("2027-03").unwrap().into(),
			})
		};
		assert_eq!(
			edit(-4_000, Some("food")),
			stays(Some("Gift cards"), Some("Groceries"))
		);
		assert_eq!(edit(4_000, None), stays(None, Some("Gift cards")));
		assert_eq!(edit(0, Some("food")), None);
		assert_eq!(edit(4_000, Some("gift")), None);
	}
}
