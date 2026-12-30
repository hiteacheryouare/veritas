use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, InterestKind, InterestPeriod, Money, PeriodStatus,
	Row, SplitRole, Transaction, TransactionId, interest_day_from, interest_day_until,
};
use veritas_rules::{Entry, InterestBook, LinkedRows, TileState, can_be_interest, in_window};

use super::savings::filed;
use super::{invalid, put_period, remove_period, settings_of, words};
use crate::accounts::live_account;
use crate::transactions::{payee_named, storable};

/// Rows that answer waiting interest, and how many periods they add.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Answered {
	pub rows: Vec<Row>,
	pub added: usize,
}

fn oldest(
	data: &BudgetData,
	account: &AccountId,
	end: CivilDate,
	today: CivilDate,
) -> Result<Entry, CoreError> {
	settings_of(data, account)?;
	let linked = LinkedRows::new(data);
	let waiting = InterestBook::of_account(&linked, today, account)?.waiting(account)?;
	match waiting.first() {
		Some(first) if first.end == end => Ok(first.clone()),
		Some(_) if waiting.iter().any(|entry| entry.end == end) => {
			Err(invalid(words::OLDEST_FIRST))
		}
		_ => Err(invalid(words::NOT_WAITING)),
	}
}

/// How one period's row is written.
#[derive(Clone, Copy, Debug)]
pub(super) struct Booking {
	pub(super) date: CivilDate,
	/// Signed as its row is.
	pub(super) amount: Money,
	/// `None` when the figure is the person's own (INT-3.6).
	pub(super) computed: Option<Money>,
}

/// A row for a period's interest, and the record that it holds it.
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
		notes: None,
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
	rows.push(put_period(entry.record(
		PeriodStatus::Booked,
		Some(id),
		booking.computed,
	)));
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
pub fn add(
	data: &BudgetData,
	account: &AccountId,
	end: CivilDate,
	today: CivilDate,
	now_ms: f64,
) -> Result<Answered, CoreError> {
	let entry = oldest(data, account, end, today)?;
	Ok(Answered {
		rows: booked(data, &entry, ours(&entry), now_ms)?,
		added: 1,
	})
}

/// Edit: the person's own amount, above 0, on a day from the first the
/// interest covers through today (INT-3.6).
pub fn add_own(
	data: &BudgetData,
	account: &AccountId,
	end: CivilDate,
	date: CivilDate,
	amount: Money,
	today: CivilDate,
	now_ms: f64,
) -> Result<Answered, CoreError> {
	let entry = oldest(data, account, end, today)?;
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
pub fn skip(
	data: &BudgetData,
	account: &AccountId,
	end: CivilDate,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let entry = oldest(data, account, end, today)?;
	Ok(vec![put_period(entry.record(
		PeriodStatus::Rejected,
		None,
		None,
	))])
}

/// "Yes, That's It": a row already in the register is the period's interest
/// (INT-6.8).
pub fn confirm(
	data: &BudgetData,
	account: &AccountId,
	end: CivilDate,
	row: &TransactionId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let entry = oldest(data, account, end, today)?;
	let row = interest_like(data, account, row, entry.loan)?;
	let period = entry.record(PeriodStatus::Booked, Some(row.id.clone()), None);
	Ok(held_by(data, period, row))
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
		.filter(|row| can_be_interest(data, row) && data.interest_period_of(&row.id).is_none())
		.filter(|row| row.amount != Money::ZERO && row.amount.is_negative() == loan)
		.ok_or_else(|| invalid(words::NOT_INTEREST))
}

/// The record that `row` is a period's interest. On budget it is filed with
/// the rest of the account's (INT-7.5).
pub(crate) fn held_by(data: &BudgetData, period: InterestPeriod, row: &Transaction) -> Vec<Row> {
	let account = &period.account;
	let category = data
		.account_interest
		.get(account)
		.and_then(|settings| match &settings.kind {
			InterestKind::Savings { category, .. } => filed(data, category.as_ref()),
			InterestKind::Loan { .. } => None,
		})
		.filter(|_| !crate::transactions::off_budget(data, account));
	let mut rows = vec![put_period(period)];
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
	Ok(held_by(data, period, row))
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
			took_unpaid: None,
		})
	})
	.transpose()
}

fn revised<'a>(
	data: &'a BudgetData,
	account: &AccountId,
	end: CivilDate,
	today: CivilDate,
) -> Result<(veritas_rules::Revised, &'a Transaction), CoreError> {
	let linked = LinkedRows::new(data);
	let found = InterestBook::of_account(&linked, today, account)?
		.revised(account)?
		.into_iter()
		.find(|revised| revised.period.end == end)
		.ok_or_else(|| invalid(words::NO_CHANGE))?;
	let row = data
		.interest_row(&found.period)
		.ok_or_else(|| invalid(words::NO_CHANGE))?;
	Ok((found, row))
}

/// Keep: the recorded figure is the person's own from now on (INT-6.6).
pub fn keep(
	data: &BudgetData,
	account: &AccountId,
	end: CivilDate,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let (found, _) = revised(data, account, end, today)?;
	// What they were offered of an unpaid figure and left out isn't owed later.
	Ok(vec![put_period(InterestPeriod {
		computed: None,
		took_unpaid: found.period.took_unpaid.max(found.took_unpaid),
		..found.period
	})])
}

/// Use: what the period comes to now. One that comes to nothing loses its row.
pub fn use_new(
	data: &BudgetData,
	account: &AccountId,
	end: CivilDate,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let (found, row) = revised(data, account, end, today)?;
	let gone = found.now == Money::ZERO;
	let row = Row::Transaction(Transaction {
		amount: if gone { row.amount } else { found.now },
		tombstone: gone,
		..row.clone()
	});
	let record = if gone {
		remove_period(&found.period)
	} else {
		put_period(InterestPeriod {
			computed: Some(found.now),
			holds: found.holds,
			took_unpaid: found.took_unpaid,
			..found.period
		})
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
