//! An Actual export's choices and review, and what Actual changed in a file
//! that came back (docs/export-audit.md 4, docs/finance/import-export.md EXP-6).

use veritas_domain::{AccountId, BudgetData};
use veritas_engine::Envelope;
use veritas_session::ActualExportChoices;
use veritas_session::wallet::{CardRowChange, CardRowEdit};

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
	/// EXP-6.4. A gift or transit card's row was deleted, or is on an account
	/// that isn't such a card, and the budget that moved with it stays in
	/// `to`. An envelope is `nil` for To Budget. `amount` is above 0.
	SetAsideStays {
		card: String,
		amount: i64,
		from: Option<String>,
		to: Option<String>,
		month: Month,
		/// It moves on what earlier edits for the same row bring into `to`, so
		/// it isn't all there until they are followed.
		follows_another: bool,
		/// Those of its envelopes that Move Budget lists only while Show
		/// Hidden is on.
		hidden: Vec<String>,
	},
	/// EXP-6.4. A row on `card` was split or written again, or moved to the
	/// card `moved_to`. Moving `amount` from `from` to `to` puts the envelopes
	/// right. A row can need more than one such move, each its own edit.
	CardRowChanged {
		card: String,
		moved_to: Option<String>,
		amount: i64,
		from: Option<String>,
		to: Option<String>,
		month: Month,
		follows_another: bool,
		hidden: Vec<String>,
	},
}

impl ActualEdit {
	pub(crate) fn card_row(data: &BudgetData, edit: &CardRowEdit) -> Self {
		let account = |id: &AccountId| {
			data.accounts
				.get(id)
				.map(|account| account.name.clone())
				.unwrap_or_default()
		};
		let envelope = |envelope: &Envelope| match envelope {
			Envelope::ToBudget => None,
			Envelope::Category(id) => data.categories.get(id).map(|row| row.name.clone()),
		};
		let card = account(&edit.account);
		let amount = edit.to_move.amount.minor();
		let (from, to) = (envelope(&edit.to_move.from), envelope(&edit.to_move.to));
		let month = edit.to_move.month.into();
		let follows_another = edit.follows_another;
		let hidden = edit
			.hidden
			.iter()
			.filter_map(|id| data.categories.get(id))
			.map(|row| row.name.clone())
			.collect();
		let moved_to = match &edit.change {
			CardRowChange::Gone => {
				return ActualEdit::SetAsideStays {
					card,
					amount,
					from: to,
					to: from,
					month,
					follows_another,
					hidden,
				};
			}
			CardRowChange::Changed => None,
			CardRowChange::MovedTo(other) => Some(account(other)),
		};
		ActualEdit::CardRowChanged {
			card,
			moved_to,
			amount,
			from,
			to,
			month,
			follows_another,
			hidden,
		}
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
