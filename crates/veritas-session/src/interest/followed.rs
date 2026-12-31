use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, InterestPeriod, PeriodStatus, Row, Transaction,
	TransactionId, UnpaidFigure,
};
use veritas_rules::{InterestBook, LinkedRows, LoanFacts};

use super::daily::with_unpaid_due;
use super::spans::{start_by_payments, start_can_move};
use super::unpaid::{deleted, put_unpaid, without_entry};
use super::{put_period, put_settings, with_due};

/// Adds to a command's `rows` what they mean for the interest kept track of.
pub(crate) fn add_followed(
	data: &BudgetData,
	rows: &mut Vec<Row>,
	today: Option<CivilDate>,
) -> Result<(), CoreError> {
	add_answers(data, rows);
	let Some(today) = today else {
		return Ok(());
	};
	let figures = Followed::by(data, rows);
	figures.move_days(rows, today)?;
	let now_ms = crate::wallet::now_ms();
	for (loan, settings) in moved_starts(data, rows, today)? {
		rows.push(settings);
		*rows = with_due(data, &loan, std::mem::take(rows), today, now_ms)?;
	}
	figures.move_entries(rows, today)?;
	for loan in figures.loans {
		*rows = with_unpaid_due(data, loan, std::mem::take(rows), today, now_ms)?;
	}
	Ok(())
}

/// What a person typed as unpaid on the loans a command's payments may change
/// (INT-11.1).
struct Followed<'a> {
	data: &'a BudgetData,
	loans: BTreeSet<&'a AccountId>,
}

impl<'a> Followed<'a> {
	/// A command that writes a loan's settings has said what its figures are.
	fn by(data: &'a BudgetData, rows: &[Row]) -> Self {
		let mut loans = BTreeSet::new();
		if rows.iter().any(|row| matches!(row, Row::Transaction(_))) {
			let figures = data.unpaid_figures.values();
			loans.extend(figures.map(|figure| &figure.account));
			loans.retain(|loan| data.tracked_interest(loan).is_some() && !sets_up(rows, loan));
		}
		Followed { data, loans }
	}

	/// A figure's day moves with the only payment made on it, but never from on
	/// or after the last payment date in Loan details to before it.
	fn move_days(&self, rows: &mut Vec<Row>, today: CivilDate) -> Result<(), CoreError> {
		if self.loans.is_empty() {
			return Ok(());
		}
		let changed = crate::writes::applied(self.data, rows);
		let (was, now) = (LinkedRows::new(self.data), LinkedRows::new(&changed));
		for loan in &self.loans {
			let settings = self.data.tracked_interest(loan);
			let given = settings.and_then(|settings| settings.set_up_paid.or(settings.last_paid));
			let was = LoanFacts::new(&was, loan, today)?;
			let now = LoanFacts::new(&now, loan, today)?;
			for figure in changed.unpaid_of(loan) {
				if figure.never_paid {
					continue;
				}
				let mut on_it = was.payments().filter(|(_, on)| *on == figure.day);
				let (Some((Some(paid), _)), None) = (on_it.next(), on_it.next()) else {
					continue;
				};
				let moved = now.payments().find(|(row, _)| *row == Some(paid));
				let Some((_, on)) = moved else {
					continue;
				};
				let stop = given.filter(|given| *given <= figure.day);
				let day = stop.map_or(on, |stop| on.max(stop));
				if day != figure.day {
					rows.push(put_unpaid(UnpaidFigure {
						day,
						..figure.clone()
					}));
				}
			}
		}
		Ok(())
	}

	/// Our entries are dated by their figure's day at once, and keep their
	/// amount. One moved into days that are reconciled waits (INT-6.5).
	fn move_entries(&self, rows: &mut Vec<Row>, today: CivilDate) -> Result<(), CoreError> {
		if self.loans.is_empty() {
			return Ok(());
		}
		let changed = crate::writes::applied(self.data, rows);
		let linked = LinkedRows::new(&changed);
		for loan in &self.loans {
			let book = InterestBook::of_account(&linked, today, loan)?;
			for entry in book.entries(loan)? {
				let typed = changed.unpaid_of(loan).into_iter();
				let mut typed = typed.filter(|figure| entry.unpaid.as_ref() == Some(&figure.id));
				let figure = typed.next();
				let found =
					figure.and_then(|figure| Some((figure, changed.unpaid_estimate(figure)?)));
				let Some((figure, row)) = found.filter(|(_, row)| row.date != entry.end) else {
					continue;
				};
				if entry.reconciled.is_some() {
					rows.extend(deleted(&changed, row));
					rows.push(put_unpaid(UnpaidFigure {
						status: PeriodStatus::Held,
						..without_entry(figure)
					}));
				} else {
					rows.push(Row::Transaction(Transaction {
						date: entry.end,
						..row.clone()
					}));
				}
			}
		}
		Ok(())
	}
}

fn sets_up(rows: &[Row], loan: &AccountId) -> bool {
	let mut rows = rows.iter();
	rows.any(|row| matches!(row, Row::AccountInterest(settings) if &settings.account == loan))
}

/// The loans whose start these payments move (INT-4.1a), with their new
/// settings. A command that writes a loan's settings has said where it starts.
fn moved_starts(
	data: &BudgetData,
	rows: &[Row],
	today: CivilDate,
) -> Result<Vec<(AccountId, Row)>, CoreError> {
	let loans: Vec<_> = data
		.account_interest
		.values()
		.filter(|settings| settings.active && start_can_move(data, settings))
		.filter(|settings| !sets_up(rows, &settings.account))
		.collect();
	if loans.is_empty() || !rows.iter().any(|row| matches!(row, Row::Transaction(_))) {
		return Ok(Vec::new());
	}
	let changed = crate::writes::applied(data, rows);
	let mut moved = Vec::new();
	for settings in loans {
		let start = start_by_payments(&changed, settings, today)?;
		moved.extend(start.map(|start| (settings.account.clone(), put_settings(start))));
	}
	Ok(moved)
}

/// [`add_answers`] for the entries of unpaid figures.
fn answer_unpaid(data: &BudgetData, rows: &mut Vec<Row>) {
	let said = |figure: &UnpaidFigure| {
		let mut rows = rows.iter();
		rows.any(|row| matches!(row, Row::UnpaidFigure(change) if change.id == figure.id))
	};
	let figures = data.unpaid_figures.values();
	let figures: BTreeMap<&TransactionId, &UnpaidFigure> = figures
		.filter(|figure| !said(figure))
		.filter_map(|figure| Some((figure.transaction.as_ref()?, figure)))
		.collect();
	if figures.is_empty() {
		return;
	}
	let changed = rows.iter().filter_map(|row| {
		let Row::Transaction(after) = row else {
			return None;
		};
		let (figure, before) = figures
			.get(&after.id)
			.zip(data.transactions.get(&after.id))?;
		let answer = answered(before, after)?;
		(answer == PeriodStatus::Rejected || figure.computed.is_some()).then(|| {
			let mut figure = UnpaidFigure {
				status: answer,
				computed: None,
				..(*figure).clone()
			};
			if answer == PeriodStatus::Rejected {
				figure.transaction = None;
			}
			Row::UnpaidFigure(figure.into())
		})
	});
	let changed: Vec<Row> = changed.collect();
	rows.extend(changed);
}

/// What an edit to an entry means for its record. `None` leaves it ours.
fn answered(before: &Transaction, after: &Transaction) -> Option<PeriodStatus> {
	let gone = (after.tombstone && !before.tombstone) || after.account != before.account;
	let edited =
		(after.amount, after.date, &after.split) != (before.amount, before.date, &before.split);
	match (gone, edited) {
		(true, _) => Some(PeriodStatus::Rejected),
		(false, true) => Some(PeriodStatus::Booked),
		(false, false) => None,
	}
}

/// Adds to a command's `rows` what an edit to an interest row means for its
/// period: a row split or with a changed amount or date is the person's own
/// figure (INT-3.6), and one deleted or moved to another account is a skipped
/// period (INT-6.9). A command that writes the period itself has said what it
/// means.
fn add_answers(data: &BudgetData, rows: &mut Vec<Row>) {
	answer_unpaid(data, rows);
	if data.interest_periods.is_empty() {
		return;
	}
	let said: BTreeSet<(&AccountId, CivilDate)> = rows
		.iter()
		.filter_map(|row| match row {
			Row::InterestPeriod(period) => Some((&period.account, period.end)),
			_ => None,
		})
		.collect();
	let periods: BTreeMap<&TransactionId, &InterestPeriod> = data
		.interest_periods
		.values()
		.filter(|period| period.status == PeriodStatus::Booked)
		.filter(|period| !said.contains(&(&period.account, period.end)))
		.filter_map(|period| Some((period.transaction.as_ref()?, period)))
		.collect();
	let mut added = Vec::new();
	for row in rows.iter() {
		let Row::Transaction(after) = row else {
			continue;
		};
		let Some((period, before)) = periods.get(&after.id).zip(data.transactions.get(&after.id))
		else {
			continue;
		};
		match answered(before, after) {
			Some(PeriodStatus::Rejected) => added.push(put_period(InterestPeriod {
				status: PeriodStatus::Rejected,
				transaction: None,
				computed: None,
				..(*period).clone()
			})),
			Some(_) if period.computed.is_some() => added.push(put_period(InterestPeriod {
				computed: None,
				..(*period).clone()
			})),
			_ => {}
		}
	}
	rows.extend(added);
}
