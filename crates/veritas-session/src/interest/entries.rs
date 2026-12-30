use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, InterestKind, InterestPeriod, Money, PeriodStatus,
	Row, SplitRole, Transaction, TransactionId, UnpaidFigure, UnpaidFigureId, interest_day_from,
	interest_day_until,
};
use veritas_rules::Answered as Record;
use veritas_rules::{
	Entry, InterestBook, LinkedRows, Revised, TileState, can_be_interest, in_window,
};

use super::savings::filed;
use super::unpaid::{put_unpaid, without_entry};
use super::{invalid, put_period, remove_period, settings_of, words};
use crate::accounts::live_account;
use crate::transactions::{payee_named, storable};

/// Rows that answer waiting interest, and how many periods they add.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Answered {
	pub rows: Vec<Row>,
	pub added: usize,
}

/// What names an entry: the last day it covers, and which figure it is when the
/// person typed it as unpaid, since two can share a date.
#[derive(Clone, Copy, Debug)]
pub struct EntryKey<'a> {
	pub end: CivilDate,
	pub unpaid: Option<&'a UnpaidFigureId>,
}

impl From<CivilDate> for EntryKey<'_> {
	fn from(end: CivilDate) -> Self {
		EntryKey { end, unpaid: None }
	}
}

fn oldest<'k>(
	data: &BudgetData,
	account: &AccountId,
	key: impl Into<EntryKey<'k>>,
	today: CivilDate,
) -> Result<Entry, CoreError> {
	let key = key.into();
	let is_it = |entry: &Entry| entry.is_of(key.unpaid, key.end);
	settings_of(data, account)?;
	let linked = LinkedRows::new(data);
	let waiting = InterestBook::of_account(&linked, today, account)?.waiting(account)?;
	match waiting.first() {
		Some(first) if is_it(first) => Ok(first.clone()),
		Some(_) if waiting.iter().any(is_it) => Err(invalid(words::OLDEST_FIRST)),
		_ => Err(invalid(words::NOT_WAITING)),
	}
}

/// The record of what became of an entry: its period's, or that of the figure
/// the person typed.
pub(super) fn recorded(
	data: &BudgetData,
	entry: &Entry,
	status: PeriodStatus,
	transaction: Option<TransactionId>,
	computed: Option<Money>,
) -> Result<Row, CoreError> {
	let Some(id) = &entry.unpaid else {
		return Ok(put_period(entry.record(status, transaction, computed)));
	};
	let figure = data
		.unpaid_figures
		.get(&(entry.account.clone(), id.clone()))
		.ok_or_else(|| invalid(words::NOT_WAITING))?;
	Ok(put_unpaid(UnpaidFigure {
		status,
		transaction,
		computed,
		..figure.clone()
	}))
}

/// How one entry's row is written.
#[derive(Clone, Copy, Debug)]
pub(super) struct Booking {
	pub(super) date: CivilDate,
	/// Signed as its row is.
	pub(super) amount: Money,
	/// `None` when the figure is the person's own (INT-3.6).
	pub(super) computed: Option<Money>,
}

/// A row for an entry's interest, and the record that it holds it.
pub(super) fn booked(
	data: &BudgetData,
	entry: &Entry,
	booking: Booking,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let account = live_account(data, &entry.account)?;
	let category = match &settings_of(data, &entry.account)?.kind {
		InterestKind::Savings { category, .. } if !account.off_budget => {
			let filed = filed(data, category.as_ref());
			Some(filed.ok_or_else(|| invalid(words::INCOME_ENVELOPE))?)
		}
		_ => None,
	};
	let (mut rows, payee) = payee_named(data, words::PAYEE)?;
	let id = TransactionId::new(veritas_actual::new_id());
	rows.push(Row::Transaction(Transaction {
		id: id.clone(),
		account: entry.account.clone(),
		date: booking.date,
		amount: storable(booking.amount)?,
		payee: Some(payee),
		category,
		notes: entry.unpaid.as_ref().map(|_| words::UNPAID_NOTE.to_owned()),
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: now_ms,
		imported_payee: None,
		tombstone: false,
		split_error: None,
	}));
	rows.push(recorded(
		data,
		entry,
		PeriodStatus::Booked,
		Some(id),
		booking.computed,
	)?);
	Ok(rows)
}

pub(super) fn ours(entry: &Entry) -> Booking {
	Booking {
		date: entry.end,
		amount: entry.amount,
		computed: Some(entry.amount),
	}
}

/// Add: the figure we worked out, on the interest day.
pub fn add<'k>(
	data: &BudgetData,
	account: &AccountId,
	key: impl Into<EntryKey<'k>>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Answered, CoreError> {
	let entry = oldest(data, account, key, today)?;
	Ok(Answered {
		rows: booked(data, &entry, ours(&entry), now_ms)?,
		added: 1,
	})
}

/// Edit: the person's own amount, above 0, on a day from the first the
/// interest covers through today (INT-3.6).
pub fn add_own<'k>(
	data: &BudgetData,
	account: &AccountId,
	key: impl Into<EntryKey<'k>>,
	date: CivilDate,
	amount: Money,
	today: CivilDate,
	now_ms: f64,
) -> Result<Answered, CoreError> {
	let entry = oldest(data, account, key, today)?;
	if amount <= Money::ZERO {
		return Err(invalid(words::NOT_ABOVE_ZERO));
	}
	if date < entry.start || date > today {
		return Err(invalid(words::DATE_OUTSIDE));
	}
	let booking = Booking {
		date,
		amount: if entry.loan {
			amount.checked_neg()?
		} else {
			amount
		},
		computed: None,
	};
	Ok(Answered {
		rows: booked(data, &entry, booking, now_ms)?,
		added: 1,
	})
}

/// Add All: every account's waiting interest, or one account's, oldest first.
/// In each it stops at the first the person has to answer by itself.
pub fn add_all(
	data: &BudgetData,
	account: Option<&AccountId>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Answered, CoreError> {
	let linked = LinkedRows::new(data);
	let book = InterestBook::new(&linked, today)?;
	let mut answered = Answered::default();
	let mut payee_made = false;
	for id in book.accounts() {
		if account.is_some_and(|account| account != id) {
			continue;
		}
		for entry in book.waiting(id)? {
			if entry.is_answered_alone() {
				break;
			}
			let rows = booked(data, &entry, ours(&entry), now_ms)?;
			push_once(&mut answered.rows, rows, &mut payee_made);
			answered.added += 1;
		}
	}
	Ok(answered)
}

/// Rows planned one period at a time each make the payee when it is missing,
/// so only the first is kept.
pub(super) fn push_once(rows: &mut Vec<Row>, more: Vec<Row>, made: &mut bool) {
	let made_before = rows.iter().find_map(|row| match row {
		Row::Payee(payee) => Some(payee.id.clone()),
		_ => None,
	});
	for mut row in more {
		if matches!(row, Row::Payee(_) | Row::PayeeMapping(_)) && *made {
			continue;
		}
		if let (Row::Transaction(row), Some(payee)) = (&mut row, &made_before) {
			row.payee = Some(payee.clone());
		}
		rows.push(row);
	}
	*made = rows.iter().any(|row| matches!(row, Row::Payee(_)));
}

/// Skip: no row, and it isn't offered again (INT-3.4).
pub fn skip<'k>(
	data: &BudgetData,
	account: &AccountId,
	key: impl Into<EntryKey<'k>>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let entry = oldest(data, account, key, today)?;
	Ok(vec![recorded(
		data,
		&entry,
		PeriodStatus::Rejected,
		None,
		None,
	)?])
}

/// "Yes, That's It": a row already in the register is the period's interest
/// (INT-6.8).
pub fn confirm<'k>(
	data: &BudgetData,
	account: &AccountId,
	key: impl Into<EntryKey<'k>>,
	row: &TransactionId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let entry = oldest(data, account, key, today)?;
	let row = interest_like(data, account, row, entry.loan)?;
	let held = Some(row.id.clone());
	let record = recorded(data, &entry, PeriodStatus::Booked, held, None)?;
	Ok(held_by(data, account, record, row))
}

fn interest_like<'a>(
	data: &'a BudgetData,
	account: &AccountId,
	row: &TransactionId,
	loan: bool,
) -> Result<&'a Transaction, CoreError> {
	data.transactions
		.get(row)
		.filter(|row| crate::transactions::alive(data, row))
		.filter(|row| row.account == *account && row.split != SplitRole::Parent)
		.filter(|row| can_be_interest(data, row) && !data.is_added_interest(&row.id))
		.filter(|row| row.amount != Money::ZERO && row.amount.is_negative() == loan)
		.ok_or_else(|| invalid(words::NOT_INTEREST))
}

/// `record`, which says `row` is an entry's interest. On budget it is filed with
/// the rest of the account's (INT-7.5).
pub(crate) fn held_by(
	data: &BudgetData,
	account: &AccountId,
	record: Row,
	row: &Transaction,
) -> Vec<Row> {
	let category = data
		.account_interest
		.get(account)
		.and_then(|settings| match &settings.kind {
			InterestKind::Savings { category, .. } => filed(data, category.as_ref()),
			InterestKind::Loan { .. } => None,
		})
		.filter(|_| !crate::transactions::off_budget(data, account));
	let mut rows = vec![record];
	if category.is_some() && row.category != category {
		rows.push(Row::Transaction(Transaction {
			category,
			..row.clone()
		}));
	}
	rows
}

/// Mark as Interest, on a row the person typed or added in Actual (INT-7).
pub fn mark(
	data: &BudgetData,
	row: &TransactionId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let account = data
		.transactions
		.get(row)
		.map(|row| row.account.clone())
		.ok_or_else(|| invalid(words::NOT_INTEREST))?;
	let settings = settings_of(data, &account)?;
	let loan = settings.is_loan();
	let row = interest_like(data, &account, row, loan)?;
	if loan && !data.spans_of(&account).any(|span| span.covers(row.date)) {
		return Err(invalid(words::NOT_IN_STRETCH));
	}
	let period = period_for(data, &account, row, today)?;
	let period = period.ok_or_else(|| invalid(words::NOT_INTEREST))?;
	Ok(held_by(data, &account, put_period(period), row))
}

/// The record of the open period a row is for, or of one from before interest
/// was tracked.
fn period_for(
	data: &BudgetData,
	account: &AccountId,
	row: &Transaction,
	today: CivilDate,
) -> Result<Option<InterestPeriod>, CoreError> {
	let on = row.date;
	let held = || Some(row.id.clone());
	let settings = settings_of(data, account)?;
	let linked = LinkedRows::new(data);
	let book = InterestBook::of_account(&linked, today, account)?;
	let apart = |end: CivilDate| (end.naive() - on.naive()).num_days().abs();
	let open = book
		.entries(account)?
		.into_iter()
		.filter(|entry| entry.unpaid.is_none())
		.filter(|entry| entry.state != TileState::Booked && in_window(on, entry.end))
		.min_by_key(|entry| apart(entry.end))
		.map(|entry| entry.record(PeriodStatus::Booked, held(), None));
	if open.is_some() || settings.is_loan() {
		return Ok(open);
	}
	let near = [
		interest_day_until(on, settings.interest_day)?,
		interest_day_from(on, settings.interest_day)?,
	];
	let end = near
		.into_iter()
		.filter(|end| in_window(on, *end) && *end < settings.periods_from)
		.filter(|end| !data.periods_of(account).any(|period| period.end == *end))
		.min_by_key(|end| apart(*end));
	end.map(|end| {
		let before = interest_day_until(veritas_domain::day_before(end)?, settings.interest_day)?;
		Ok(InterestPeriod {
			account: account.clone(),
			start: veritas_domain::day_after(before)?,
			end,
			status: PeriodStatus::Booked,
			transaction: held(),
			computed: None,
			holds: None,
		})
	})
	.transpose()
}

fn revised<'a, 'k>(
	data: &'a BudgetData,
	account: &AccountId,
	key: impl Into<EntryKey<'k>>,
	today: CivilDate,
) -> Result<(Revised, &'a Transaction), CoreError> {
	let key = key.into();
	let linked = LinkedRows::new(data);
	let found = InterestBook::of_account(&linked, today, account)?
		.revised(account)?
		.into_iter()
		.find(|revised| revised.unpaid() == key.unpaid && revised.end == key.end)
		.ok_or_else(|| invalid(words::NO_CHANGE))?;
	let row = data.transactions.get(&found.row);
	let row = row.ok_or_else(|| invalid(words::NO_CHANGE))?;
	Ok((found, row))
}

/// Keep: the recorded figure is the person's own from now on (INT-6.6).
pub fn keep<'k>(
	data: &BudgetData,
	account: &AccountId,
	key: impl Into<EntryKey<'k>>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let (found, _) = revised(data, account, key, today)?;
	Ok(vec![match found.of {
		Record::Period(period) => put_period(InterestPeriod {
			computed: None,
			..period
		}),
		Record::Unpaid(figure) => put_unpaid(UnpaidFigure {
			computed: None,
			..figure
		}),
	}])
}

/// Use: what the entry comes to now. One that comes to nothing loses its row.
pub fn use_new<'k>(
	data: &BudgetData,
	account: &AccountId,
	key: impl Into<EntryKey<'k>>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let (found, row) = revised(data, account, key, today)?;
	let gone = found.now == Money::ZERO;
	let row = Row::Transaction(Transaction {
		amount: if gone { row.amount } else { found.now },
		tombstone: gone,
		..row.clone()
	});
	// Nothing works out a period from before the first one we count again, so it
	// waits to come to something.
	let before = settings_of(data, account)?.periods_from;
	let record = match found.of {
		Record::Period(period) if gone && period.end < before => put_period(InterestPeriod {
			status: PeriodStatus::Held,
			transaction: None,
			computed: None,
			..period
		}),
		Record::Period(period) if gone => remove_period(&period),
		Record::Period(period) => put_period(InterestPeriod {
			computed: Some(found.now),
			holds: found.holds,
			..period
		}),
		Record::Unpaid(figure) if gone => put_unpaid(UnpaidFigure {
			computed: Some(Money::ZERO),
			..without_entry(&figure)
		}),
		Record::Unpaid(figure) => put_unpaid(UnpaidFigure {
			computed: Some(found.now),
			..figure
		}),
	};
	Ok(vec![row, record])
}

/// An account closes or moves on or off budget only once every waiting entry
/// is answered (INT-6.7).
pub(crate) fn refuse_waiting(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<(), CoreError> {
	if data.tracked_interest(account).is_none() {
		return Ok(());
	}
	let linked = LinkedRows::new(data);
	let waiting = InterestBook::of_account(&linked, today, account)?.waiting(account)?;
	if waiting.is_empty() {
		Ok(())
	} else {
		Err(invalid(words::OLDEST_FIRST))
	}
}

/// The bank's last interest when an account closes, with a record for the
/// part of the period it covers (INT-6.7).
pub fn final_interest(
	data: &BudgetData,
	account: &AccountId,
	amount: Money,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	settings_of(data, account)?;
	if amount <= Money::ZERO {
		return Err(invalid(words::NOT_ABOVE_ZERO));
	}
	refuse_waiting(data, account, today)?;
	let linked = LinkedRows::new(data);
	let book = InterestBook::of_account(&linked, today, account)?;
	let entry = book
		.closing(account, today)?
		.ok_or_else(|| invalid(words::NOT_WAITING))?;
	let booking = Booking {
		date: today,
		amount,
		computed: None,
	};
	booked(data, &entry, booking, now_ms)
}
