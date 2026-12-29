use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, InterestPeriod, PeriodStatus, Row, Transaction,
	TransactionId, UnpaidFigure,
};

use super::spans::{start_by_payments, start_can_move};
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
	for (loan, settings) in moved_starts(data, rows, today)? {
		rows.push(settings);
		let now_ms = crate::wallet::now_ms();
		*rows = with_due(data, &loan, std::mem::take(rows), today, now_ms)?;
	}
	Ok(())
}

/// The loans whose start these payments move (INT-4.1a), with their new
/// settings. A command that writes a loan's settings has said where it starts.
fn moved_starts(
	data: &BudgetData,
	rows: &[Row],
	today: CivilDate,
) -> Result<Vec<(AccountId, Row)>, CoreError> {
	let said = |loan: &AccountId| {
		let mut rows = rows.iter();
		rows.any(|row| matches!(row, Row::AccountInterest(settings) if &settings.account == loan))
	};
	let loans: Vec<_> = data
		.account_interest
		.values()
		.filter(|settings| settings.active && start_can_move(data, settings))
		.filter(|settings| !said(&settings.account))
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
