use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, AccountInterest, BudgetData, CivilDate, CoreError, InterestSpan, Money,
	PeriodStatus, Row, SplitRole, Transaction, UnpaidFigure, UnpaidFigureId, UnpaidFigureRow,
};
use veritas_rules::{LoanFacts, adds_interest};

use crate::transactions::children;

pub(super) fn put_unpaid(figure: UnpaidFigure) -> Row {
	Row::UnpaidFigure(UnpaidFigureRow::from(figure))
}

/// A figure whose entry isn't on the loan yet.
pub(super) fn without_entry(figure: &UnpaidFigure) -> UnpaidFigure {
	UnpaidFigure {
		status: PeriodStatus::Booked,
		transaction: None,
		computed: None,
		..figure.clone()
	}
}

/// A row and its lines, deleted.
pub(super) fn deleted(data: &BudgetData, row: &Transaction) -> Vec<Row> {
	let lines = children(data, &row.id).into_iter();
	let rows = std::iter::once(row).chain(lines);
	rows.map(|row| {
		Row::Transaction(Transaction {
			tombstone: true,
			..row.clone()
		})
	})
	.collect()
}

/// What the person typed as unpaid on a loan, while a save changes it
/// (INT-11.1).
pub(super) struct Figures<'a> {
	data: &'a BudgetData,
	account: &'a AccountId,
	now: Vec<UnpaidFigure>,
	rows: Vec<Row>,
	/// Those the save types again.
	pub(super) said: BTreeSet<UnpaidFigureId>,
}

impl<'a> Figures<'a> {
	pub(super) fn of(data: &'a BudgetData, account: &'a AccountId) -> Self {
		Figures {
			data,
			account,
			now: data.unpaid_of(account).into_iter().cloned().collect(),
			rows: Vec::new(),
			said: BTreeSet::new(),
		}
	}

	/// The last payment typed in Loan details takes the figure about it along,
	/// unless there is a payment that day it is about.
	pub(super) fn follow_payment(
		&mut self,
		facts: &LoanFacts,
		was: Option<CivilDate>,
		now: Option<CivilDate>,
	) {
		let (Some(was), Some(now)) = (was, now) else {
			return;
		};
		if facts.paid_by(was) == Some(was) {
			return;
		}
		for figure in &mut self.now {
			if !figure.never_paid && figure.day == was {
				figure.day = now;
			}
		}
	}

	/// The first day of a stretch takes the figure of a loan never paid along.
	pub(super) fn follow_stretch(
		&mut self,
		old: &InterestSpan,
		from: CivilDate,
	) -> Result<(), CoreError> {
		let about = |figure: &UnpaidFigure| figure.never_paid && figure.day == old.from;
		if self.now.iter().any(about) && adds_interest(self.data, old)? {
			for figure in self.now.iter_mut().filter(|figure| about(figure)) {
				figure.day = from;
			}
		}
		Ok(())
	}

	/// The day a figure typed now is about, and whether that is the start of a
	/// loan never paid.
	fn about(
		&self,
		last_payment: Option<CivilDate>,
		after: &AccountInterest,
	) -> Result<(CivilDate, bool), CoreError> {
		let live = self.now.iter().filter(|figure| {
			figure.status != PeriodStatus::Rejected && Some(figure.day) > after.included_through
		});
		let days = live.map(|figure| (figure.day, !figure.never_paid));
		let last = days.chain(last_payment.map(|day| (day, true))).max();
		Ok(match last {
			Some((day, paid)) => (day, !paid),
			None => (after.counts_from()?, true),
		})
	}

	/// The person typed all that was unpaid. One record is left for the day, but
	/// for entries they answered.
	pub(super) fn say(
		&mut self,
		all: Money,
		last_payment: Option<CivilDate>,
		after: &AccountInterest,
	) -> Result<(), CoreError> {
		let data = self.data;
		let (day, never_paid) = self.about(last_payment, after)?;
		let answered = |figure: &UnpaidFigure| {
			data.unpaid_row(figure).is_some() && data.unpaid_estimate(figure).is_none()
		};
		let (same, mut now): (Vec<_>, Vec<_>) = std::mem::take(&mut self.now)
			.into_iter()
			.partition(|figure| figure.day == day && figure.never_paid == never_paid);
		let first = same.iter().position(|figure| !answered(figure));
		let first = first.or((!same.is_empty()).then_some(0));
		let mut typed = UnpaidFigure {
			id: UnpaidFigureId::new(veritas_actual::new_id()),
			account: self.account.clone(),
			never_paid,
			day,
			figure: all,
			status: PeriodStatus::Booked,
			computed: None,
			transaction: None,
		};
		let mut is_new = true;
		for (at, figure) in same.into_iter().enumerate() {
			let row = data.unpaid_row(&figure);
			if Some(at) == first {
				typed.id = figure.id.clone();
				match row {
					Some(row) if row.cleared || row.reconciled => {
						is_new = figure.figure != all;
						typed = UnpaidFigure {
							figure: all,
							..figure
						};
					}
					Some(row) if row.split == SplitRole::None => {
						typed.computed = Some(row.amount);
						typed.transaction = Some(row.id.clone());
					}
					Some(row) => self.rows.extend(deleted(data, row)),
					None => {}
				}
			} else if answered(&figure) {
				now.push(figure);
			} else {
				self.rows
					.extend(row.into_iter().flat_map(|row| deleted(data, row)));
				self.rows.push(Row::UnpaidFigure(UnpaidFigureRow {
					account: figure.account,
					id: figure.id,
					value: None,
				}));
			}
		}
		if is_new {
			self.said.insert(typed.id.clone());
		}
		now.push(typed);
		self.now = now;
		Ok(())
	}

	/// An entry nobody answered from before a last payment typed later keeps
	/// waiting at what it came to. It is worked out again once that date goes.
	pub(super) fn keep_waiting(
		&mut self,
		waiting: &[(UnpaidFigureId, Money)],
		last_paid: Option<CivilDate>,
	) -> Result<(), CoreError> {
		for figure in &mut self.now {
			let is_open = figure.transaction.is_none() && figure.status != PeriodStatus::Rejected;
			if !is_open {
				continue;
			}
			let kept = waiting.iter().find(|(id, _)| *id == figure.id);
			if Some(figure.day) >= last_paid {
				figure.computed = None;
			} else if let Some((_, amount)) = kept {
				figure.status = PeriodStatus::Held;
				figure.computed = Some(amount.checked_neg()?);
			}
		}
		Ok(())
	}

	/// What the save writes for them.
	pub(super) fn rows(self) -> (Vec<Row>, BTreeSet<UnpaidFigureId>) {
		let mut rows = self.rows;
		let stored = |figure: &UnpaidFigure| {
			let key = (figure.account.clone(), figure.id.clone());
			self.data.unpaid_figures.get(&key) == Some(figure)
		};
		rows.extend(
			self.now
				.into_iter()
				.filter(|figure| !stored(figure))
				.map(put_unpaid),
		);
		(rows, self.said)
	}
}
