//! docs/finance/interest.md INT-14.24: random months in a household that
//! keeps track of interest. After every step no day is counted twice, no
//! period is lost and every statement still ties. Loans paid as we suggest
//! are held to sums worked out here, day by day and month by month.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

#[path = "support/book.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod book;
#[path = "support/random.rs"]
mod random;
mod support;

use std::collections::{BTreeMap, BTreeSet};

use book::{Book, Lent, add_loan, cents, day};
use chrono::Days;
use proptest::prelude::*;
use veritas_domain::{
	Account, AccountId, AccountInterest, AccountLabel, AccountMeta, BudgetData, CategoryId,
	CivilDate, CoreError, HeldDays, InterestPeriod, InterestSpan, LoanMethod, Money, PaidEvery,
	PeriodStatus, Posting, RateBasis, Row, SavingsCompounding, SpanReason, SplitRole, Transaction,
	TransactionId, UnpaidFigureId, days_between, interest_day_from, interest_day_until,
};
use veritas_reports::{
	Period, balance_sheet, cash_flow, classify, income_statement, net_profit, owners_equity,
};
use veritas_rules::{Answered, Entry, InterestBook, LinkedRows, RuleBook, Sides, TileState};
use veritas_session::import::{Source, TransactionImport, preview};
use veritas_session::interest::{self, Paying, RateEntry, SavingsSettings, SpanEntry};
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::{payees, transactions};

const SAVINGS: [&str; 2] = ["savings", "hys"];
/// Two that were being paid and two nobody has paid yet.
const LOANS: [&str; 4] = ["car", "home", "lent", "new"];

fn id(text: &str) -> AccountId {
	AccountId::new(text)
}

fn days_after(date: CivilDate, days: i64) -> CivilDate {
	let step = Days::new(days.unsigned_abs());
	let moved = if days < 0 {
		date.naive() - step
	} else {
		date.naive() + step
	};
	moved.into()
}

fn row(id: &str, account: &str, date: CivilDate, amount: i64) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new(account),
		date,
		amount: cents(amount),
		payee: None,
		category: None,
		notes: None,
		cleared: true,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: true,
		sort_order: 0.0,
		imported_payee: None,
		tombstone: false,
		split_error: None,
	}
}

fn label(label: AccountLabel) -> Lent {
	Lent::from(AccountMeta {
		label: Some(label.code().to_owned()),
		..AccountMeta::default()
	})
}

fn start_loan(book: &mut Book, loan: &str, rate_e8: i64, method: LoanMethod, last: &str) {
	let today = book.today;
	book.found(|data| {
		let mut details = interest::loan_form(data, &id(loan), today).unwrap().details;
		details.rate_e8 = Some(rate_e8);
		details.method = method;
		details.payment_day = Some(1);
		details.last_payment = Some(day(last));
		interest::save_loan(data, &id(loan), &details, today)
			.unwrap()
			.rows
	});
}

fn household() -> Book {
	household_in("USD")
}

fn household_in(currency: &str) -> Book {
	let mut book = Book::with("2027-01-01", |data| {
		data.format.currency_code = Some(currency.to_owned());
		let mut hys: Account = data.accounts[&id("savings")].clone();
		hys.id = id("hys");
		hys.name = "hys".to_owned();
		hys.off_budget = true;
		data.accounts.insert(hys.id.clone(), hys);
		for (account, amount) in [
			("checking", 9_000_000),
			("savings", 1_000_000),
			("hys", 500_000),
		] {
			let start = row(account, account, day("2026-01-01"), amount);
			data.transactions.insert(start.id.clone(), start);
		}
		add_loan(data, "car", 2_000_000, label(AccountLabel::AutoLoan));
		add_loan(data, "home", 30_000_000, label(AccountLabel::Mortgage));
		add_loan(data, "lent", 1_200_000, label(AccountLabel::StudentLoan));
		add_loan(data, "new", 24_000_000, label(AccountLabel::Mortgage));
		for row in data.transactions.values_mut() {
			if [id("lent"), id("new")].contains(&row.account) {
				row.date = day("2027-01-01");
			}
		}
	});
	for (account, posting) in [("savings", Posting::Ask), ("hys", Posting::Auto)] {
		let settings = SavingsSettings {
			active: true,
			posting,
			paid_every: PaidEvery::Month,
			compounding: SavingsCompounding::Daily,
			last_arrived: Some(day("2026-12-31")),
			category: (account == "savings").then(|| CategoryId::new("pay")),
			rate: Some((4_400_000, RateBasis::Apy)),
		};
		let today = book.today;
		book.found(|data| interest::save_savings(data, &id(account), &settings, today).unwrap());
	}
	start_loan(
		&mut book,
		"car",
		7_250_000,
		LoanMethod::Daily365,
		"2026-12-31",
	);
	start_loan(
		&mut book,
		"home",
		4_625_000,
		LoanMethod::Monthly,
		"2027-01-01",
	);
	for (loan, rate_e8, first_due) in [
		("lent", 6_800_000, None),
		("new", 5_125_000, Some(day("2027-02-01"))),
	] {
		let today = book.today;
		book.found(|data| {
			let mut details = interest::loan_form(data, &id(loan), today).unwrap().details;
			details.rate_e8 = Some(rate_e8);
			details.payment_day = first_due.map(|_| 1);
			details.first_due = first_due;
			interest::save_loan(data, &id(loan), &details, today)
				.unwrap()
				.rows
		});
	}
	book
}

/// Time passes and the app is opened.
fn wait(book: &mut Book, days: i64) {
	book.today = days_after(book.today, days);
	let daily = interest::daily(book.data(), book.today, 1.0).unwrap();
	book.found(|_| daily.held.clone());
	if !daily.added.is_empty() {
		book.act(|_, _, _| Ok(daily.booked.clone())).unwrap();
	}
	let again = interest::daily(book.data(), book.today, 1.0).unwrap();
	assert!(again.added.is_empty(), "running twice adds nothing");
}

#[derive(Clone, Copy, Debug)]
enum Interest {
	Suggested,
	/// This many percent of it.
	Lenders(i64),
	None,
}

fn draft(loan: &str, date: CivilDate, total: i64, interest: i64) -> PaymentDraft {
	PaymentDraft {
		id: None,
		from: id("checking"),
		loan: id(loan),
		date,
		parts: Parts {
			total: cents(total),
			interest: cents(interest),
			escrow: Money::ZERO,
			fees: Money::ZERO,
		},
		principal_category: CategoryId::new("principal"),
		interest_category: Some(CategoryId::new("interest")),
		escrow_category: None,
		fees_category: None,
		notes: None,
		cleared: true,
		fund_principal: false,
		sides: Sides::new(),
	}
}

fn suggested(book: &Book, loan: &str, date: CivilDate, total: i64) -> Result<i64, CoreError> {
	let draft = draft(loan, date, total, 0);
	let preview = loans::payment_preview(book.data(), &draft, book.today)?;
	let due = preview.due.and_then(|due| due.interest);
	Ok(due.map_or(0, Money::minor))
}

fn pay(
	book: &mut Book,
	loan: &str,
	date: CivilDate,
	total: i64,
	how: Interest,
) -> Result<i64, CoreError> {
	let interest = match how {
		Interest::Suggested => suggested(book, loan, date, total)?,
		Interest::Lenders(percent) => {
			(suggested(book, loan, date, total)? * percent / 100).min(total)
		}
		Interest::None => 0,
	};
	let draft = draft(loan, date, total, interest);
	book.act(|data, today, clock| {
		let rules = RuleBook::new(data);
		loans::record_payment(data, &draft, &rules, today, clock).map(|(rows, _)| rows)
	})
	.map(|()| interest)
}

/// Everything a person can do. An index picks among what there is, and what
/// can't be done right now is refused.
#[derive(Clone, Debug)]
enum Step {
	Wait(i64),
	Pay(usize, i64, i64, Interest),
	Whole(usize, i64),
	Stretch(usize, i64, Option<i64>, bool),
	DropStretch(usize, usize),
	MoveStretch(usize, usize, i64, Option<i64>),
	PaymentDay(usize, u8),
	Method(usize, bool),
	LastPayment(usize, i64),
	Unpaid(usize, i64),
	Includes(usize, bool),
	Split(usize),
	MoveRow(usize),
	Clear(usize),
	PayingAgain(usize, i64),
	NotPaying(usize, i64),
	JustOnce(usize),
	Rate(usize, i64, i64),
	/// On another day, or the same one.
	ReplaceRate(usize, usize, Option<i64>, i64),
	DropRate(usize, usize),
	Answer(usize, u8, i64),
	AddAll,
	Always(usize),
	InterestDay(usize, i64),
	Edit(usize, i64),
	Delete(usize),
	DeletePayment(usize),
	Keep(usize, bool),
	Deposit(usize, i64, i64),
	Reconcile(usize),
	Import(usize, i64),
	Undo,
}

fn steps() -> impl Strategy<Value = Step> {
	let how = prop_oneof![
		4 => Just(Interest::Suggested),
		2 => (50..150i64).prop_map(Interest::Lenders),
		1 => Just(Interest::None),
	];
	let one = 0..2usize;
	let owed = 0..4usize;
	let nth = 0..40usize;
	let back = 0..90i64;
	prop_oneof![
		8 => (1..45i64).prop_map(Step::Wait),
		8 => (owed.clone(), 0..20i64, 5_000..260_000i64, how)
			.prop_map(|(loan, back, total, how)| Step::Pay(loan, back, total, how)),
		1 => (owed.clone(), 20_000..90_000i64).prop_map(|(loan, total)| Step::Whole(loan, total)),
		2 => (owed.clone(), back.clone(), proptest::option::of(0..90i64), any::<bool>())
			.prop_map(|(loan, back, length, whole)| Step::Stretch(loan, back, length, whole)),
		1 => (owed.clone(), nth.clone()).prop_map(|(loan, nth)| Step::DropStretch(loan, nth)),
		2 => (owed.clone(), nth.clone(), back.clone(), proptest::option::of(0..90i64))
			.prop_map(|(loan, nth, back, length)| Step::MoveStretch(loan, nth, back, length)),
		1 => (owed.clone(), 1..32u8).prop_map(|(loan, day)| Step::PaymentDay(loan, day)),
		1 => (owed.clone(), any::<bool>()).prop_map(|(loan, monthly)| Step::Method(loan, monthly)),
		1 => (owed.clone(), 0..40i64).prop_map(|(loan, back)| Step::LastPayment(loan, back)),
		1 => (owed.clone(), 0..9_000i64).prop_map(|(loan, amount)| Step::Unpaid(loan, amount)),
		2 => (owed.clone(), any::<bool>()).prop_map(|(loan, has)| Step::Includes(loan, has)),
		1 => nth.clone().prop_map(Step::Split),
		1 => nth.clone().prop_map(Step::MoveRow),
		1 => nth.clone().prop_map(Step::Clear),
		2 => (owed.clone(), 0..40i64).prop_map(|(loan, back)| Step::PayingAgain(loan, back)),
		2 => (owed.clone(), 0..40i64).prop_map(|(loan, back)| Step::NotPaying(loan, back)),
		1 => owed.clone().prop_map(Step::JustOnce),
		2 => (0..6usize, -60..60i64, 0..12_000_000i64)
			.prop_map(|(account, from, rate)| Step::Rate(account, from, rate)),
		1 => (0..6usize, nth.clone(), proptest::option::of(-60..60i64), 0..12_000_000i64)
			.prop_map(|(account, nth, from, rate)| Step::ReplaceRate(account, nth, from, rate)),
		1 => (0..6usize, nth.clone()).prop_map(|(account, nth)| Step::DropRate(account, nth)),
		6 => (one.clone(), 0..3u8, 1..9_000i64)
			.prop_map(|(account, how, amount)| Step::Answer(account, how, amount)),
		1 => Just(Step::AddAll),
		1 => one.clone().prop_map(Step::Always),
		1 => (one.clone(), 1..35i64).prop_map(|(account, back)| Step::InterestDay(account, back)),
		2 => (nth.clone(), 1..9_000i64).prop_map(|(nth, amount)| Step::Edit(nth, amount)),
		2 => nth.clone().prop_map(Step::Delete),
		2 => nth.clone().prop_map(Step::DeletePayment),
		2 => (nth, any::<bool>()).prop_map(|(nth, keep)| Step::Keep(nth, keep)),
		2 => (one.clone(), back, -20_000..60_000i64)
			.prop_map(|(account, back, amount)| Step::Deposit(account, back, amount)),
		1 => (0..6usize).prop_map(Step::Reconcile),
		2 => (one, 1..5_000i64).prop_map(|(account, amount)| Step::Import(account, amount)),
		4 => Just(Step::Undo),
	]
}

fn account(index: usize) -> &'static str {
	[&SAVINGS[..], &LOANS[..]].concat()[index]
}

fn pick<T: Clone>(from: &[T], nth: usize) -> Option<T> {
	(!from.is_empty()).then(|| from[nth % from.len()].clone())
}

fn paid_on(book: &Book, loan: &str, on: CivilDate) -> bool {
	let mut paid = payments(book.data()).into_iter().map(|row| book.row(&row));
	paid.any(|row| row.account == id(loan) && row.date == on)
}

/// Whether the payment a loan counts from was deleted or moved, and the one it
/// was set up with wasn't.
fn counts_from_a_payment_gone(book: &Book, loan: &str) -> bool {
	let settings = &book.data().account_interest[&id(loan)];
	settings
		.last_paid
		.is_some_and(|on| !paid_on(book, loan, on))
		&& settings
			.set_up_paid
			.is_some_and(|on| paid_on(book, loan, on))
}

/// The rows we added or the person marked, on every account.
fn interest_rows(data: &BudgetData) -> Vec<TransactionId> {
	let periods = data.interest_periods.values();
	periods
		.filter_map(|period| data.interest_row(period))
		.map(|row| row.id.clone())
		.collect()
}

fn payments(data: &BudgetData) -> Vec<TransactionId> {
	let loans: BTreeSet<_> = LOANS.map(id).into();
	let sides = data
		.transactions
		.values()
		.filter(|row| !row.tombstone && loans.contains(&row.account) && row.transfer.is_some());
	let mut sides: Vec<_> = sides.collect();
	// Their ids are random, and a case has to come out the same each time.
	sides.sort_by_key(|row| (row.date, row.account.clone(), row.amount));
	sides.into_iter().map(|row| row.id.clone()).collect()
}

fn lead(book: &Book, account: &str) -> Option<CivilDate> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let waiting = interest.waiting(&id(account)).unwrap();
	waiting.first().map(|entry| entry.end)
}

/// Saves a change to an account's interest and what it makes due in one step,
/// as the app does, which leaves the next daily run nothing to add there.
fn save(
	book: &mut Book,
	account: &AccountId,
	change: impl Fn(&BudgetData, CivilDate) -> Result<Vec<Row>, CoreError>,
) -> Result<(), CoreError> {
	let before = book.data().clone();
	book.act(|data, today, clock| {
		interest::with_due(data, account, change(data, today)?, today, clock)
	})?;
	let left = interest::daily(book.data(), book.today, 1.0)?.booked;
	let left = left
		.iter()
		.find(|row| matches!(row, Row::Transaction(row) if row.account == *account));
	assert_eq!(left, None, "saving left the daily run something to add");
	let after = book.data().clone();
	if after != before {
		book.bus.undo().unwrap();
		assert_same(book.data(), &before, "undoing a save");
		book.bus.redo().unwrap();
		assert_same(book.data(), &after, "redoing a save");
	}
	Ok(())
}

fn details(
	book: &mut Book,
	loan: &str,
	change: impl Fn(&mut interest::LoanDetails),
) -> Result<(), CoreError> {
	let wanted = |data: &BudgetData, today| {
		let mut details = interest::loan_form(data, &id(loan), today)?.details;
		change(&mut details);
		interest::save_loan(data, &id(loan), &details, today)
	};
	let planned = wanted(book.data(), book.today)?;
	let answers = (planned.stays, planned.removed.payments);
	let rows = planned.rows.clone();
	let when = (book.today, 0.0);
	let (_, shown) = interest::with_changes(book.data(), &id(loan), rows, answers, when)?;
	assert_eq!(
		shown.changed, planned.reworked,
		"{loan}: what we said changes"
	);
	let gone: Vec<_> = shown.removed.iter().map(|one| one.on).collect();
	assert_eq!(
		gone, planned.removed.dates,
		"{loan}: what we said it takes out"
	);
	let on_loan = |book: &Book| -> BTreeMap<TransactionId, (CivilDate, i64)> {
		let rows = book.data().transactions.values();
		let rows = rows.filter(|row| {
			row.account == id(loan)
				&& !row.tombstone
				&& !matches!(row.split, SplitRole::Child { .. })
		});
		rows.map(|row| (row.id.clone(), (row.date, -row.amount.minor())))
			.collect()
	};
	let before = on_loan(book);
	save(book, &id(loan), |_, _| Ok(planned.rows.clone()))?;
	let after = on_loan(book);
	let owed = |rows: &BTreeMap<_, (CivilDate, i64)>| -> i64 {
		rows.values().map(|(_, amount)| amount).sum()
	};
	let more = owed(&after) - owed(&before);
	assert_eq!(shown.net.minor(), more, "{loan}: what we said it comes to");
	let new = after.iter().filter(|(id, _)| !before.contains_key(id));
	let mut new: Vec<_> = new.map(|(_, row)| *row).collect();
	new.sort_unstable();
	let mut said: Vec<_> = shown
		.added
		.iter()
		.map(|one| (one.on, one.amount.minor()))
		.collect();
	said.sort_unstable();
	assert_eq!(said, new, "{loan}: what we said it adds");
	Ok(())
}

/// Every row of interest has a record of its own, and no two records hold the
/// same day unless one is what the person answered inside a longer one.
fn assert_days_held_once(book: &Book, loan: &AccountId) {
	let data = book.data();
	let periods: Vec<_> = data.periods_of(loan).collect();
	for period in &periods {
		if period.status == PeriodStatus::Booked {
			assert!(data.interest_row(period).is_some(), "{period:?} has no row");
		}
	}
	let recorded: BTreeSet<_> = periods
		.iter()
		.filter_map(|one| one.transaction.clone())
		.collect();
	for row in data.transactions.values() {
		let interest = row.account == *loan && !row.tombstone && row.payee.is_some();
		if interest && row.transfer.is_none() && !row.starting_balance {
			assert!(recorded.contains(&row.id), "{row:?} has no record");
		}
	}
	for (nth, one) in periods.iter().enumerate() {
		let answered = one.status == PeriodStatus::Rejected || data.estimate_row(one).is_none();
		for later in &periods[nth + 1..] {
			let (days, after) = (one.days(), later.days());
			let inside = answered && after.from <= days.from && days.through <= after.through;
			assert!(
				inside || days.through < after.from || after.through < days.from,
				"{days:?} and {after:?} share days"
			);
		}
	}
}

fn assert_cut_to_their_share(was: &BudgetData, now: &BudgetData, loan: &AccountId) {
	let start = was.account_interest[loan].counts_from().unwrap();
	let unit = now.format.smallest_unit();
	for before in was
		.periods_of(loan)
		.filter(|period| period.is_settled(start))
	{
		let mut after = now
			.periods_of(loan)
			.filter(|one| one.transaction == before.transaction);
		let Some(after) = after.next().filter(|_| before.transaction.is_some()) else {
			continue;
		};
		let (Some(figure), Some(cut)) = (before.computed, after.computed) else {
			continue;
		};
		let settings = &now.account_interest[loan];
		if before.days() == after.days() || !after.is_settled(settings.counts_from().unwrap()) {
			continue;
		}
		let own = |days: HeldDays| {
			let mut all = BTreeSet::new();
			let mut on = days.from;
			while on <= days.through {
				all.insert(on);
				on = days_after(on, 1);
			}
			for other in was.periods_of(loan).filter(|other| other.end < before.end) {
				all.retain(|on| *on < other.days().from || *on > other.days().through);
			}
			i64::try_from(all.len()).unwrap()
		};
		let share = veritas_rules::day_share(figure, own(after.days()), own(before.days()), unit);
		assert_eq!(cut, share.unwrap(), "{before:?} was cut to {after:?}");
		let row = now.interest_row(after).unwrap();
		assert_eq!((row.date, row.amount), (now.last_day(after), cut));
	}
}

/// The first day since the loan's start that each period charges, by its end.
fn charges_from(book: &Book, loan: &str) -> BTreeMap<CivilDate, CivilDate> {
	let start = book.data().account_interest[&id(loan)].accrue_from;
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let from = interest.charged_from(&id(loan)).unwrap();
	from.into_iter()
		.map(|(end, from)| (end, from.max(start)))
		.collect()
}

/// How many of `days` the entries in `state` hold.
fn days_in(entries: &[Entry], state: TileState, days: HeldDays) -> i64 {
	let shared = entries.iter().filter(|entry| entry.state == state);
	let shared = shared.filter_map(|entry| entry.holds).map(|held| {
		let (from, through) = (held.from.max(days.from), held.through.min(days.through));
		(days_between(from, through) + 1).max(0)
	});
	shared.sum()
}

/// Changes how a loan's interest builds. What waited still waits, unless it
/// charges days before the new start or comes to nothing, or a new period holds
/// at least as many days that were added. Its days can be in another period now.
fn start_over(
	book: &mut Book,
	loan: &str,
	change: impl Fn(&mut interest::LoanDetails),
) -> Result<(), CoreError> {
	let entries = |book: &Book| {
		let linked = LinkedRows::new(book.data());
		let interest = InterestBook::new(&linked, book.today).unwrap();
		interest.entries(&id(loan)).unwrap()
	};
	let before = entries(book);
	let charges = charges_from(book, loan);
	details(book, loan, change)?;
	let from = book.data().account_interest[&id(loan)]
		.counts_from()
		.unwrap();
	// A month's days before a daily start aren't owed.
	let monthly =
		book.data().account_interest[&id(loan)].loan_method() == Some(LoanMethod::Monthly);
	let waited = |was: &&Entry| {
		was.unpaid.is_none() && was.state == TileState::Held && was.amount != Money::ZERO
	};
	for was in before.iter().filter(waited) {
		let days = was.holds.unwrap();
		let account = id(loan);
		let mut now = book.data().periods_of(&account).filter(|period| {
			let now = period.holds.unwrap();
			let shares = now.from <= days.through && now.through >= days.from;
			let added = || {
				let held = days_in(&before, TileState::Held, now);
				days_in(&before, TileState::Booked, now) >= held
			};
			shares && (period.status == PeriodStatus::Held || added())
		});
		// A month doesn't charge its own due date, so that day is owed with the next.
		let on_due_date = || {
			let day = book.data().account_interest[&id(loan)].interest_day;
			let due = interest_day_until(was.end, day).unwrap();
			let linked = LinkedRows::new(book.data());
			let interest = InterestBook::new(&linked, book.today).unwrap();
			let unpaid = interest.unpaid(&id(loan), book.today).unwrap().unwrap();
			monthly && days.from == due && due == days.through && unpaid.interest > Money::ZERO
		};
		if charges[&was.end] >= from && (monthly || days.through >= from) {
			assert!(now.next().is_some() || on_due_date(), "{loan}: {was:?}");
		}
	}
	Ok(())
}

/// Our figure for all interest added to the balance or waiting to be, and
/// interest no payment covered.
fn interest_so_far(book: &Book, loan: &str) -> i64 {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let entries = interest.entries(&id(loan)).unwrap();
	let added: i64 = entries.iter().map(|entry| -entry.amount.minor()).sum();
	let unpaid = interest.unpaid(&id(loan), book.today).unwrap().unwrap();
	added + unpaid.interest.minor()
}

/// The rows that come to something else now, which the person is asked about.
fn all_offered(book: &Book, account: &AccountId) -> BTreeSet<CivilDate> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let revised = interest.revised(account).unwrap();
	revised.iter().map(|found| found.end).collect()
}

fn offered(book: &Book, account: &AccountId) -> Option<(CivilDate, Option<UnpaidFigureId>)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let revised = interest.revised(account).unwrap().into_iter();
	let first = revised.min_by_key(|found| found.end)?;
	Some((first.end, first.unpaid().cloned()))
}

/// The interest on a loan, with its records.
fn recorded_rows(book: &Book, loan: &str) -> Vec<(InterestPeriod, Transaction)> {
	let periods = book.data().interest_periods.values();
	periods
		.filter(|period| period.account == id(loan))
		.filter_map(|period| Some((period.clone(), book.data().interest_row(period)?.clone())))
		.collect()
}

/// Answers Update for every row that comes to something else now. One answer
/// can settle the next.
fn update_all(book: &mut Book, account: &AccountId) {
	for _ in 0..200 {
		let Some((end, unpaid)) = offered(book, account) else {
			return;
		};
		let key = interest::EntryKey {
			end,
			unpaid: unpaid.as_ref(),
		};
		book.act(|data, today, _| interest::use_new(data, account, key, today))
			.unwrap();
	}
	panic!("{account}: 200 answers of Update, and a row is still offered");
}

fn import(book: &mut Book, account: &str, amount: i64) -> Result<(), CoreError> {
	let on = interest_day_until(book.today, 31)?;
	let posted = on.to_string().replace('-', "");
	let money = format!("{}.{:02}", amount / 100, amount % 100);
	let bytes = format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nSECURITY:NONE\nENCODING:USASCII\nCHARSET:1252\nCOMPRESSION:NONE\nOLDFILEUID:NONE\nNEWFILEUID:NONE\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>SAVINGS</BANKACCTFROM><BANKTRANLIST>\n<STMTTRN><TRNTYPE>INT<DTPOSTED>{posted}<TRNAMT>{money}<FITID>{posted}{amount}<NAME>INTEREST PAID</STMTTRN>\n</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n"
	)
	.into_bytes();
	let options = veritas_providers::ImportOptions::default();
	let source = Source {
		bytes: &bytes,
		file_name: "bank.ofx",
	};
	preview(book.data(), source, &id(account), 0, &options, book.today)?;
	book.import(&TransactionImport {
		bytes: bytes.clone(),
		file_name: "bank.ofx".to_owned(),
		account: id(account),
		statement: 0,
		options,
		choices: Vec::new(),
		mark_cleared: false,
		confirm_currency: true,
		today: book.today,
		now_ms: 5.0,
		batch: "b".to_owned(),
		value: None,
		cancel: veritas_session::CancelToken::default(),
	})
}

fn rate_entry(from: Option<CivilDate>, rate_e8: i64) -> RateEntry {
	RateEntry {
		from,
		rate_e8,
		basis: RateBasis::Apy,
		waives_unpaid: rate_e8 % 5 == 0,
	}
}

fn rate_days(book: &Book, account: &AccountId) -> Vec<Option<CivilDate>> {
	let rates = book.data().rates_of(account);
	rates.map(|rate| rate.from).collect()
}

fn take(book: &mut Book, step: &Step) -> Result<(), CoreError> {
	let today = book.today;
	match *step {
		Step::Wait(days) => wait(book, days),
		Step::Pay(loan, back, total, how) => {
			pay(book, LOANS[loan], days_after(today, -back), total, how)?;
		}
		Step::Whole(loan, total) => {
			pay(book, LOANS[loan], today, total, Interest::None)?;
		}
		Step::Stretch(loan, back, length, whole) => {
			let from = days_after(today, -back);
			let entry = SpanEntry {
				from,
				until: length.map(|days| days_after(from, days)),
				capitalizes_on: None,
				reason: if whole {
					SpanReason::WholeTransfers
				} else {
					SpanReason::NotPaying
				},
			};
			save(book, &id(LOANS[loan]), |data, today| {
				interest::set_span(data, &id(LOANS[loan]), None, Some(entry), today)
					.map(|change| change.rows)
			})?;
		}
		Step::DropStretch(loan, nth) => {
			let loan = id(LOANS[loan]);
			let spans: Vec<_> = book.data().spans_of(&loan).map(|span| span.from).collect();
			if let Some(from) = pick(&spans, nth) {
				save(book, &loan, |data, today| {
					interest::set_span(data, &loan, Some(from), None, today)
						.map(|change| change.rows)
				})?;
			}
		}
		Step::MoveStretch(loan, nth, back, length) => {
			let loan = id(LOANS[loan]);
			let spans: Vec<_> = book.data().spans_of(&loan).cloned().collect();
			if let Some(old) = pick(&spans, nth) {
				let from = days_after(today, -back);
				let entry = SpanEntry {
					from,
					until: length.map(|days| days_after(from, days)),
					capitalizes_on: None,
					reason: old.reason,
				};
				save(book, &loan, |data, today| {
					interest::set_span(data, &loan, Some(old.from), Some(entry), today)
						.map(|change| change.rows)
				})?;
			}
		}
		Step::PaymentDay(loan, day) => {
			start_over(book, LOANS[loan], |details| details.payment_day = Some(day))?;
		}
		Step::Method(loan, monthly) => start_over(book, LOANS[loan], |details| {
			details.method = if monthly {
				LoanMethod::Monthly
			} else {
				LoanMethod::Daily365
			};
		})?,
		Step::LastPayment(loan, back) => details(book, LOANS[loan], |details| {
			details.last_payment = Some(days_after(today, -back));
		})?,
		Step::Unpaid(loan, amount) => start_over(book, LOANS[loan], |details| {
			details.unpaid = Some(cents(amount));
		})?,
		Step::Includes(loan, has) => details(book, LOANS[loan], |details| {
			details.balance_includes = has;
		})?,
		Step::Split(nth) => {
			if let Some(row) = pick(&interest_rows(book.data()), nth) {
				let amount = book.data().transactions[&row].amount.minor();
				book.act(|data, _, clock| {
					let mut draft = transactions::draft_of(data, &row)?;
					let category = draft.category.clone();
					let line = |amount| transactions::Line {
						id: None,
						amount: cents(amount),
						payee: None,
						category: category.clone(),
						notes: None,
					};
					draft.splits = vec![line(amount / 2), line(amount - amount / 2)];
					transactions::edit(data, &row, &draft, None, clock)
				})?;
			}
		}
		Step::MoveRow(nth) => {
			if let Some(row) = pick(&interest_rows(book.data()), nth) {
				book.act(|data, _, clock| {
					let mut draft = transactions::draft_of(data, &row)?;
					draft.account = id("checking");
					transactions::edit(data, &row, &draft, None, clock)
				})?;
			}
		}
		Step::Clear(nth) => {
			if let Some(row) = pick(&interest_rows(book.data()), nth) {
				book.act(|data, _, _| {
					Ok(vec![Row::Transaction(Transaction {
						cleared: true,
						..data.transactions[&row].clone()
					})])
				})?;
			}
		}
		Step::PayingAgain(loan, back) => details(book, LOANS[loan], |details| {
			details.paying = Paying::Yes {
				first_payment: Some(days_after(today, -back)),
			};
		})?,
		Step::NotPaying(loan, back) => details(book, LOANS[loan], |details| {
			details.paying = Paying::No {
				since: days_after(today, -back),
				interest: interest::StillBuilding::Yes,
				added: interest::ChargedOnAdded::NotYet,
			};
		})?,
		Step::JustOnce(loan) => {
			save(book, &id(LOANS[loan]), |data, today| {
				interest::just_this_once(data, &id(LOANS[loan]), today)
			})?;
		}
		Step::Rate(index, from, rate_e8) => {
			let entry = rate_entry(Some(days_after(today, from)), rate_e8);
			save(book, &id(account(index)), |data, today| {
				interest::set_rate(data, &id(account(index)), &entry, today)
			})?;
		}
		Step::ReplaceRate(index, nth, from, rate_e8) => {
			let account = id(account(index));
			if let Some(old) = pick(&rate_days(book, &account), nth) {
				let from = from.map_or(old, |days| Some(days_after(today, days)));
				let entry = rate_entry(from, rate_e8);
				save(book, &account, |data, today| {
					interest::replace_rate(data, &account, old, &entry, today)
				})?;
			}
		}
		Step::DropRate(index, nth) => {
			let account = id(account(index));
			let days = rate_days(book, &account);
			// Without its only rate an account's interest turns off (INT-2.7).
			if let Some(from) = pick(&days, nth).filter(|_| days.len() > 1) {
				save(book, &account, |data, _| {
					interest::delete_rate(data, &account, from)
				})?;
			}
		}
		Step::Answer(index, how, amount) => {
			let account = id(SAVINGS[index]);
			let Some(end) = lead(book, SAVINGS[index]) else {
				return Ok(());
			};
			book.act(|data, today, clock| match how {
				0 => interest::skip(data, &account, end, today),
				1 => interest::add_own(data, &account, end, end, cents(amount), today, clock)
					.map(|answer| answer.rows),
				_ => interest::add(data, &account, end, today, clock).map(|answer| answer.rows),
			})?;
		}
		Step::AddAll => {
			book.act(|data, today, clock| {
				interest::add_all(data, None, today, clock).map(|all| all.rows)
			})?;
		}
		Step::Always(index) => {
			save(book, &id(SAVINGS[index]), |data, today| {
				interest::always_add(data, &id(SAVINGS[index]), today)
			})?;
		}
		Step::InterestDay(index, back) => {
			let account = id(SAVINGS[index]);
			save(book, &account, |data, today| {
				let settings = SavingsSettings {
					last_arrived: Some(days_after(today, -back)),
					..interest::savings_form(data, &account, today)?.settings
				};
				interest::save_savings(data, &account, &settings, today)
			})?;
		}
		Step::Edit(nth, amount) => {
			if let Some(row) = pick(&interest_rows(book.data()), nth) {
				let sign = book.data().transactions[&row].amount.minor().signum();
				book.act(|data, _, clock| {
					let mut draft = transactions::draft_of(data, &row)?;
					draft.amount = cents(amount * sign);
					transactions::edit(data, &row, &draft, None, clock)
				})?;
			}
		}
		Step::Delete(nth) => {
			if let Some(row) = pick(&interest_rows(book.data()), nth) {
				book.act(|data, _, _| transactions::delete(data, &row))?;
			}
		}
		Step::DeletePayment(nth) => {
			if let Some(row) = pick(&payments(book.data()), nth) {
				book.act(|data, _, _| transactions::delete(data, &row))?;
			}
		}
		Step::Keep(nth, keep) => {
			let changed: Vec<_> = {
				let linked = LinkedRows::new(book.data());
				let interest = InterestBook::new(&linked, today)?;
				let all = SAVINGS.iter().chain(&LOANS);
				let all = all.flat_map(|account| interest.revised(&id(account)).unwrap());
				all.map(|found| {
					let account = &book.data().transactions[&found.row].account;
					(account.clone(), found.end)
				})
				.collect()
			};
			if let Some((account, end)) = pick(&changed, nth) {
				book.act(|data, today, _| {
					if keep {
						interest::keep(data, &account, end, today)
					} else {
						interest::use_new(data, &account, end, today)
					}
				})?;
			}
		}
		Step::Deposit(index, back, amount) => {
			let count = book.data().transactions.len();
			let mut deposit = row(
				&format!("deposit-{count}"),
				SAVINGS[index],
				days_after(today, -back),
				amount,
			);
			deposit.starting_balance = false;
			book.act(|_, _, _| Ok(vec![Row::Transaction(deposit.clone())]))?;
		}
		Step::Reconcile(index) => {
			let account = id(account(index));
			let noon = today.naive().and_hms_opt(12, 0, 0).unwrap();
			#[allow(clippy::cast_precision_loss, reason = "a time in this century fits")]
			let now = noon.and_utc().timestamp_millis() as f64;
			book.act(|data, _, _| {
				let cleared = data.transactions.values().filter(|row| {
					!row.tombstone && row.cleared && row.account == account && row.date <= today
				});
				let statement = Money::checked_sum(cleared.map(|row| row.amount))?;
				payees::finish_reconcile(data, &account, statement, now).map(|(rows, _)| rows)
			})?;
		}
		Step::Import(index, amount) => import(book, SAVINGS[index], amount)?,
		Step::Undo => {
			book.bus.undo().unwrap();
		}
	}
	Ok(())
}

/// Undoing a new row leaves its tombstone, as deleting it would.
fn living(data: &BudgetData) -> BudgetData {
	let mut data = data.clone();
	data.transactions.retain(|_, row| !row.tombstone);
	data.payees.retain(|_, row| !row.tombstone);
	data.loan_payment_parts.retain(|_, row| !row.tombstone);
	let payees = data.payees.clone();
	data.payee_mapping
		.retain(|_, payee| payees.contains_key(payee));
	data
}

/// The whole budget is too long to read when one row differs.
fn assert_same(now: &BudgetData, then: &BudgetData, step: &str) {
	let (now, then) = (living(now), living(then));
	if now == then {
		return;
	}
	let (now, then) = (format!("{now:#?}"), format!("{then:#?}"));
	let differs = now.lines().zip(then.lines()).position(|(a, b)| a != b);
	let near = differs.unwrap_or(0).saturating_sub(4);
	let part = |text: &str| {
		text.lines()
			.skip(near)
			.take(14)
			.collect::<Vec<_>>()
			.join("\n")
	};
	panic!(
		"{step} came back as\n{}\ninstead of\n{}",
		part(&now),
		part(&then)
	);
}

/// ST-3's checks, for the whole time and for the month it is.
fn assert_statements_tie(book: &Book) {
	let data = book.data();
	let rows = classify(data);
	let year = book.today.year();
	let first = CivilDate::new(year, book.today.month(), 1).unwrap();
	for first in [day("2027-01-01"), first] {
		let dates = Period::new(first, book.today).unwrap();
		let sheet = balance_sheet(data, &rows, dates.last()).unwrap();
		let income = income_statement(data, &rows, dates).unwrap();
		let equity = owners_equity(data, &rows, dates).unwrap();
		let cash = cash_flow(data, &rows, dates).unwrap();
		let profit = net_profit(data, &rows, dates).unwrap();
		assert_eq!(equity.closing, sheet.net_worth);
		assert_eq!(equity.unexplained().unwrap(), Money::ZERO);
		assert_eq!(equity.net_income.total, income.net_income.total);
		assert_eq!(profit.net_profit.total, income.net_income.total);
		assert_eq!(cash.net_profit.total, income.net_income.total);
		assert_eq!(cash.unexplained().unwrap(), Money::ZERO);
		let groups = income.expenses.iter().map(|group| group.total);
		let named = Money::checked_sum(groups.chain([income.added_interest.total])).unwrap();
		assert_eq!(named, income.total_expenses.total);
	}
}

fn assert_no_day_is_counted_twice(book: &Book) {
	let data = book.data();
	let linked = LinkedRows::new(data);
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let mut rows = BTreeSet::new();
	for name in [&SAVINGS[..], &LOANS[..]].concat() {
		let account = id(name);
		let entries = interest.entries(&account).unwrap().into_iter();
		let entries: Vec<_> = entries.filter(|entry| entry.unpaid.is_none()).collect();
		// A row can be dated after the last day it holds, and hold interest left
		// unpaid from before its own days (INT-11).
		for pair in entries.windows(2) {
			let last = pair[0].holds.map_or(pair[0].end, |held| held.through);
			assert!(last < pair[1].start, "{name}: {pair:?}");
		}
		for entry in &entries {
			assert!(entry.start <= entry.end && entry.end < book.today);
		}
		let recorded: Vec<_> = data.periods_of(&account).collect();
		for period in &recorded {
			let kept = entries.iter().find(|entry| entry.end == period.end);
			let owed = period.end >= data.account_interest[&account].counts_from().unwrap()
				&& (SAVINGS.contains(&name)
					|| data.spans_of(&account).any(|span| span.covers(period.end)));
			let left_behind = period.status == PeriodStatus::Held && period.computed.is_none();
			let stranded = left_behind && !owed;
			let kept = kept.is_some() || stranded || period.end >= book.today;
			assert!(kept, "{name}: {period:?} is no longer listed");
			let row = data.interest_row(period);
			assert_eq!(period.status == PeriodStatus::Booked, row.is_some());
			if let Some(row) = row {
				assert!(rows.insert(row.id.clone()), "{} has two periods", row.id);
			}
		}
		if SAVINGS.contains(&name) {
			let gap = entries
				.windows(2)
				.find(|pair| days_after(pair[0].end, 1) != pair[1].start);
			assert_eq!(gap, None, "{name}: every past period is offered");
			let settings = &data.account_interest[&account];
			let today_or_later = recorded.iter().filter(|period| period.end >= book.today);
			let ends = entries.iter().map(|entry| entry.end);
			let last = ends.chain(today_or_later.map(|period| period.end)).max();
			let from = last.map_or(settings.periods_from, |end| days_after(end, 1));
			let next = interest_day_from(from, settings.interest_day).unwrap();
			assert!(next >= book.today, "{name}: {next} ended and isn't offered");
		} else {
			for entry in entries
				.iter()
				.filter(|entry| entry.state != TileState::Rejected)
			{
				let days = entry.holds.unwrap_or(HeldDays {
					from: entry.start,
					through: entry.end,
				});
				// One the person typed over stays whole while any of its days are.
				let shares = |span: &InterestSpan| {
					span.from <= days.through && span.until.is_none_or(|until| until >= days.from)
				};
				let inside = data
					.spans_of(&account)
					.any(|span| span.covers(entry.start) || span.covers(entry.end) || shares(span));
				assert!(inside, "{name}: {entry:?} is in no stretch");
			}
		}
	}
}

/// A loan as it stood the day it was added.
#[derive(Clone, Debug)]
struct AddedLoan {
	on: i64,
	monthly: bool,
	payment_day: u8,
	last_payment: Option<i64>,
	unpaid_since: Option<i64>,
}

#[derive(Clone, Debug)]
enum AfterAdding {
	Wait(i64),
	Pay(i64, i64, i64),
	Stretch(i64, Option<i64>),
	MoveStretch(usize, i64, Option<i64>),
	DropStretch(usize),
}

fn added_loans() -> impl Strategy<Value = AddedLoan> {
	let paid = proptest::option::of(0..90i64);
	let since = proptest::option::of(0..120i64);
	(0..31i64, any::<bool>(), 1..32u8, paid, since).prop_map(
		|(on, monthly, payment_day, last_payment, unpaid_since)| AddedLoan {
			on,
			monthly,
			payment_day,
			last_payment,
			unpaid_since: unpaid_since
				.map(|since| last_payment.map_or(since, |last| since.min(last))),
		},
	)
}

/// A loan with rows the person answered for in a stretch that then moves or
/// ends, which steps in any order seldom come to.
fn answered_in_a_moved_stretch() -> impl Strategy<Value = (Vec<Step>, usize)> {
	(0..4usize).prop_flat_map(|loan| {
		let begins = (1..30i64, 0..20i64, 20..70i64).prop_map(move |(first, back, then)| {
			vec![
				Step::Wait(first),
				Step::NotPaying(loan, back),
				Step::Wait(then),
			]
		});
		let answer = prop_oneof![
			(0..8usize, 1..9_000i64).prop_map(|(nth, amount)| Step::Edit(nth, amount)),
			(0..8usize).prop_map(Step::Split),
			(0..8usize).prop_map(Step::Clear),
		];
		let moves = prop_oneof![
			(0..90i64, proptest::option::of(0..60i64))
				.prop_map(move |(back, length)| Step::MoveStretch(loan, 0, back, length)),
			(0..40i64).prop_map(move |back| Step::PayingAgain(loan, back)),
		];
		let all = (
			begins,
			proptest::collection::vec(answer, 1..3),
			proptest::collection::vec(moves, 1..3),
			proptest::collection::vec(steps(), 0..4),
		);
		all.prop_map(move |(begins, answers, moves, then)| {
			([begins, answers, moves, then].concat(), loan)
		})
	})
}

fn after_adding() -> impl Strategy<Value = AfterAdding> {
	let interest = prop_oneof![Just(0), 1..9_000i64];
	prop_oneof![
		(1..50i64).prop_map(AfterAdding::Wait),
		(0..20i64, 10_000..60_000i64, interest)
			.prop_map(|(back, total, interest)| AfterAdding::Pay(back, total, interest)),
		(0..60i64, proptest::option::of(0..60i64))
			.prop_map(|(back, length)| AfterAdding::Stretch(back, length)),
		(0..3usize).prop_map(AfterAdding::DropStretch),
	]
}

fn stretches() -> impl Strategy<Value = AfterAdding> {
	let length = || proptest::option::of(0..60i64);
	prop_oneof![
		1 => (1..50i64).prop_map(AfterAdding::Wait),
		1 => (10_000..60_000i64).prop_map(|total| AfterAdding::Pay(0, total, 0)),
		3 => (0..90i64, length()).prop_map(|(back, length)| AfterAdding::Stretch(back, length)),
		2 => (0..3usize, 0..90i64, length())
			.prop_map(|(nth, back, length)| AfterAdding::MoveStretch(nth, back, length)),
		2 => (0..3usize).prop_map(AfterAdding::DropStretch),
	]
}

fn add(setup: &AddedLoan, includes: bool) -> Book {
	let today = days_after(day("2027-01-01"), setup.on);
	let mut book = Book::with(&today.to_string(), |data| {
		add_loan(data, "added", 1_200_000, label(AccountLabel::AutoLoan));
		for row in data.transactions.values_mut() {
			if row.account == id("added") {
				row.date = today;
			}
		}
	});
	let back = |days: i64| days_after(today, -days);
	details(&mut book, "added", |details| {
		details.rate_e8 = Some(6_800_000);
		details.method = if setup.monthly {
			LoanMethod::Monthly
		} else {
			LoanMethod::Daily365
		};
		details.payment_day = Some(setup.payment_day);
		details.last_payment = setup.last_payment.map(back);
		if let Some(since) = setup.unpaid_since {
			details.paying = Paying::No {
				since: back(since),
				interest: interest::StillBuilding::Yes,
				added: interest::ChargedOnAdded::NotYet,
			};
		}
		details.balance_includes = includes;
	})
	.unwrap();
	wait(&mut book, 0);
	book
}

fn go(book: &mut Book, step: &AfterAdding) -> Result<(), CoreError> {
	let (today, loan) = (book.today, id("added"));
	let set = |book: &mut Book, old, new| {
		save(book, &loan, |data, today| {
			interest::set_span(data, &loan, old, new, today).map(|change| change.rows)
		})
	};
	let entry = |back: i64, length: Option<i64>| {
		let from = days_after(today, -back);
		SpanEntry {
			from,
			until: length.map(|days| days_after(from, days)),
			capitalizes_on: None,
			reason: SpanReason::NotPaying,
		}
	};
	match *step {
		AfterAdding::Wait(days) => wait(book, days),
		AfterAdding::Pay(back, total, interest) => {
			let draft = draft("added", days_after(today, -back), total, interest);
			book.act(|data, today, clock| {
				let rules = RuleBook::new(data);
				loans::record_payment(data, &draft, &rules, today, clock).map(|(rows, _)| rows)
			})?;
		}
		AfterAdding::Stretch(back, length) => set(book, None, Some(entry(back, length)))?,
		AfterAdding::MoveStretch(nth, back, length) => {
			let spans: Vec<_> = book.data().spans_of(&loan).map(|span| span.from).collect();
			if let Some(from) = pick(&spans, nth) {
				set(book, Some(from), Some(entry(back, length)))?;
			}
		}
		AfterAdding::DropStretch(nth) => {
			let spans: Vec<_> = book.data().spans_of(&loan).map(|span| span.from).collect();
			if let Some(from) = pick(&spans, nth) {
				set(book, Some(from), None)?;
			}
		}
	}
	wait(book, 0);
	Ok(())
}

/// Whether a row we added came to something else since, which the person is
/// asked about.
fn changed(book: &Book) -> bool {
	offered(book, &id("added")).is_some()
}

fn periods(book: &Book, loan: &str) -> Vec<(CivilDate, CivilDate, i64)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let entries = interest.entries(&id(loan)).unwrap().into_iter();
	entries
		.filter(|entry| entry.unpaid.is_none())
		.map(|entry| (entry.start, entry.end, entry.amount.minor()))
		.collect()
}

fn copy(book: &Book) -> Book {
	Book::with(&book.today.to_string(), |data| data.clone_from(book.data()))
}

fn assert_same_interest_for_a_year(now: &Book, then: &Book, loan: &str) {
	assert_same_for_a_year(now, then, loan, |book| {
		(
			interest_so_far(book, loan),
			periods(book, loan),
			rows(book, loan),
		)
	});
}

fn rows(book: &Book, loan: &str) -> Vec<(CivilDate, Money)> {
	let rows = book.data().transactions.values();
	let mut rows: Vec<_> = rows
		.filter(|row| row.account == id(loan) && !row.tombstone)
		.map(|row| (row.date, row.amount))
		.collect();
	rows.sort();
	rows
}

fn assert_same_for_a_year<T: PartialEq + std::fmt::Debug>(
	now: &Book,
	then: &Book,
	loan: &str,
	interest: impl Fn(&Book) -> T,
) {
	assert_eq!(interest(now), interest(then), "{loan} at once");
	let (mut now, mut then) = (copy(now), copy(then));
	for days in [0, 1, 25, 60, 300] {
		wait(&mut now, days);
		wait(&mut then, days);
		assert_eq!(interest(&now), interest(&then), "{loan} on {}", now.today);
	}
}

/// INT-4.1a: a payment recorded before the stretch that set the start back
/// once left its days out until the method changed.
#[test]
fn a_payment_recorded_before_a_stretch_moves_its_start_at_once() {
	let mut book = household();
	for step in [
		Step::Pay(0, 1, 5_000, Interest::Suggested),
		Step::NotPaying(0, 2),
		Step::Pay(0, 3, 5_000, Interest::Suggested),
	] {
		take(&mut book, &step).unwrap();
	}
	let (start, _) = started_from(&book);
	let before = interest_so_far(&book, "car");
	assert_eq!((start, before), (day("2026-12-29"), 1_188));
	start_over(&mut book, "car", |details| {
		details.method = LoanMethod::Daily36525;
	})
	.unwrap();
	assert_eq!(started_from(&book).0, start);
	assert_eq!(interest_so_far(&book, "car"), 1_187);
}

type Builds = (LoanMethod, u8);

fn builds() -> impl Strategy<Value = Builds> {
	prop_oneof![
		(1..32u8).prop_map(|day| (LoanMethod::Daily365, day)),
		(1..32u8).prop_map(|day| (LoanMethod::Daily36525, day)),
		(1..32u8).prop_map(|day| (LoanMethod::Monthly, day)),
	]
}

/// A loan paid on `paid` that nobody has paid since `stopped`, except for a
/// little interest on `short`.
fn paid_once(
	(method, payment_day): Builds,
	paid: CivilDate,
	short: Option<CivilDate>,
	stopped: CivilDate,
) -> Book {
	let set_up = |now: &mut interest::LoanDetails| {
		now.rate_e8 = Some(6_800_000);
		now.method = method;
		now.payment_day = Some(payment_day);
	};
	let pay = |book: &mut Book, on: CivilDate, total: i64, interest: i64| {
		let payment = draft("car", on, total, interest);
		book.act(|data, today, clock| {
			let rules = RuleBook::new(data);
			loans::record_payment(data, &payment, &rules, today, clock).map(|(rows, _)| rows)
		})
		.unwrap();
	};
	let mut book = Book::with(&short.unwrap_or(stopped).to_string(), |data| {
		add_loan(data, "car", 1_200_000, label(AccountLabel::AutoLoan));
	});
	pay(&mut book, paid, 10_000, 0);
	if let Some(short) = short {
		details(&mut book, "car", set_up).unwrap();
		pay(&mut book, short, 100, 100);
		book.today = stopped;
	}
	details(&mut book, "car", |now| {
		set_up(now);
		now.paying = Paying::No {
			since: stopped,
			interest: interest::StillBuilding::Yes,
			added: interest::ChargedOnAdded::NotYet,
		};
	})
	.unwrap();
	book
}

fn started_from(book: &Book) -> (CivilDate, Option<CivilDate>) {
	let settings = &book.data().account_interest[&id("car")];
	(settings.accrue_from, settings.last_paid)
}

proptest! {
	#![proptest_config(ProptestConfig {
		failure_persistence: None,
		..random::same_cases()
	})]

	#[test]
	fn random_months_never_count_a_day_twice_or_lose_one(steps in proptest::collection::vec(steps(), 1..40)) {
		let mut book = household();
		for step in &steps {
			let before = book.data().clone();
			let done = take(&mut book, step);
			match done {
				Err(CoreError::Invalid(_)) => prop_assert_eq!(book.data(), &before, "a refusal writes nothing"),
				Err(other) => panic!("{step:?}: {other}"),
				Ok(()) if !matches!(step, Step::Undo | Step::Wait(_)) && *book.data() != before => {
					let after = book.data().clone();
					book.bus.undo().unwrap();
					assert_same(book.data(), &before, &format!("{step:?}"));
					book.bus.redo().unwrap();
					assert_same(book.data(), &after, &format!("{step:?}"));
				}
				Ok(()) => {}
			}
			assert_no_day_is_counted_twice(&book);
			assert_statements_tie(&book);
		}
	}

	/// INT-9.2: whatever a person types, every figure of ours is a whole yen.
	#[test]
	fn every_interest_figure_in_yen_is_whole(steps in proptest::collection::vec(steps(), 1..40)) {
		let mut book = household_in("JPY");
		for step in &steps {
			let _ = take(&mut book, step);
			let linked = LinkedRows::new(book.data());
			let interest = InterestBook::new(&linked, book.today).unwrap();
			let ours = book.data().interest_periods.values().filter_map(|period| period.computed);
			let unpaid = LOANS.iter().filter_map(|loan| interest.unpaid(&id(loan), book.today).unwrap());
			let waiting = interest.accounts().flat_map(|account| interest.waiting(account).unwrap());
			let figures = ours
				.chain(unpaid.map(|unpaid| unpaid.interest))
				.chain(waiting.map(|entry| entry.amount));
			for figure in figures {
				prop_assert_eq!(figure.minor() % 100, 0, "{:?}", step);
			}
		}
	}

	/// The two daily years are 0.07% apart, so changing one for the other
	/// leaves about as much on the loan and unpaid. Changing how interest
	/// builds and changing it back leaves everything as it was, but for what the
	/// last payment covers: one way may have an entry on a date where the other
	/// charges nothing.
	#[test]
	fn a_new_way_to_build_loses_no_interest(
		steps in proptest::collection::vec(steps(), 1..25),
		(payment_day, monthly) in (1..32u8, any::<bool>()),
	) {
		let mut book = household();
		for step in &steps {
			if !matches!(step, Step::Method(..)) {
				let _ = take(&mut book, step);
			}
		}
		let before = interest_so_far(&book, "car");
		// A row still waiting for its new figure takes it with the save, which
		// changes what later days are charged on.
		let up_to_date = all_offered(&book, &id("car")).is_empty();
		start_over(&mut book, "car", |details| details.method = LoanMethod::Daily36525).unwrap();
		let after = interest_so_far(&book, "car");
		let paid = book.data().transactions.values().filter(|row| {
			!row.tombstone && row.category == Some(CategoryId::new("interest"))
		});
		let ever = before + paid.map(|row| -row.amount.minor()).sum::<i64>();
		let near = (before - after).abs() <= 5 + ever.abs() / 1000;
		prop_assert!(near || !up_to_date, "{before} became {after}");

		for loan in LOANS {
			let was = book.data().account_interest[&id(loan)].clone();
			let before = interest_so_far(&book, loan);
			let records = |book: &Book| -> Vec<_> {
				book.data().periods_of(&id(loan)).cloned().collect()
			};
			let recorded = records(&book);
			let daily = was.loan_method() != Some(LoanMethod::Monthly);
			let since = |period: &InterestPeriod| {
				was.last_paid.is_none_or(|paid| {
					period.end > paid && (!daily || period.days().from >= paid)
				})
			};
			let from_before = recorded.iter().any(|period| !since(period));
			let figures = |book: &Book| -> BTreeMap<CivilDate, Money> {
				let rows = recorded_rows(book, loan).into_iter();
				let rows = rows.filter(|(period, _)| since(period));
				rows.map(|(period, row)| (period.end, row.amount)).collect()
			};
			let added = figures(&book);
			let answered = recorded_rows(&book, loan).iter().any(|(period, row)| {
				row.cleared || row.reconciled || period.computed != Some(row.amount)
			});
			// Days that waited still wait, and one reconciled past asks again.
			let asks = recorded.iter().any(|period| period.status == PeriodStatus::Held)
				|| book.data().accounts[&id(loan)].last_reconciled.is_some();
			let answered = answered || asks;
			let open = all_offered(&book, &id(loan));
			let details = interest::loan_form(book.data(), &id(loan), book.today).unwrap().details;
			let another = |details: &mut interest::LoanDetails| {
				details.payment_day = Some(payment_day);
				details.method = if monthly { LoanMethod::Monthly } else { LoanMethod::Daily365 };
			};
			let back = |now: &mut interest::LoanDetails| {
				now.payment_day = details.payment_day;
				now.method = details.method;
			};
			let held = counts_from_a_payment_gone(&book, loan).then(|| copy(&book));
			let there = start_over(&mut book, loan, another);
			// Refused while a row it takes out is cleared.
			let done = there.and_then(|()| start_over(&mut book, loan, back));
			if done.is_err() {
				let cleared = interest_rows(book.data()).iter().any(|row| book.row(row).cleared);
				prop_assert!(cleared, "{done:?}");
				return Ok(());
			}
			if let Some(held) = held {
				let now = &book.data().account_interest[&id(loan)];
				let but_its_start = AccountInterest {
					accrue_from: was.accrue_from,
					periods_from: was.periods_from,
					last_paid: was.last_paid,
					..now.clone()
				};
				prop_assert_eq!(&but_its_start, &was);
				if !from_before && !answered && open.is_empty() {
					assert_same_interest_for_a_year(&book, &held, loan);
				}
				continue;
			}
			let now = book.data().account_interest[&id(loan)].clone();
			// A payment the other way moved past is remembered, though it's the
			// last one again.
			let remembers = was.set_up_paid.is_none() && now.set_up_paid == now.last_paid;
			let now = &if remembers {
				AccountInterest { set_up_paid: None, ..now }
			} else {
				now
			};
			if !from_before && records(&book) == recorded && now == &was {
				prop_assert_eq!(interest_so_far(&book, loan), before);
			}
			if now == &was && !answered {
				let left = figures(&book);
				// Answering an offer can move the rows after it by a cent.
				let first = open.first();
				let settled = |end: &CivilDate| first.is_none_or(|first| end < first);
				let mut lost = added.iter().filter(|(end, _)| settled(end));
				let lost = lost.find(|(end, figure)| left.get(end) != Some(figure));
				prop_assert_eq!(lost, None, "{}: {:?}", loan, left);
			}
			prop_assert_eq!(now, &was);
		}
	}

	/// INT-6.15: a loan set up another way is as one set up that way from the
	/// start.
	#[test]
	fn a_new_setup_charges_from_its_own_start(
		(old, new) in (builds(), builds()),
		(paid, gap) in (0..45i64, 1..45i64),
		(ran, then) in (0..100i64, 0..100i64),
		short in proptest::option::of(1..45i64),
	) {
		let paid = days_after(day("2026-12-01"), paid);
		let short = short.filter(|short| *short < gap).map(|short| days_after(paid, short));
		let stopped = days_after(paid, gap);
		let mut book = paid_once(old, paid, short, stopped);
		let mut fresh = paid_once(new, paid, short, stopped);
		wait(&mut book, ran);
		wait(&mut fresh, ran);
		let (from, _) = started_from(&book);
		let before: Vec<_> = book.data().interest_periods.values().cloned().collect();
		let change = |now: &mut interest::LoanDetails| {
			now.method = new.0;
			now.payment_day = Some(new.1);
		};
		details(&mut book, "car", change).unwrap();
		let (start, last_paid) = started_from(&book);
		let kept = book.data().interest_periods.values();
		prop_assert!(kept.clone().all(|kept| kept.start < from || kept.start >= start));
		// No payment covered the days before the first row.
		let mut first = before.iter().take(1).filter(|_| start > from);
		prop_assert!(first.all(|was| kept.clone().all(|kept| kept != was)));
		wait(&mut book, then);
		wait(&mut fresh, then);
		prop_assert_eq!((start, last_paid), started_from(&fresh));
		prop_assert_eq!(rows(&book, "car"), rows(&fresh, "car"));
		prop_assert_eq!(periods(&book, "car"), periods(&fresh, "car"));
		prop_assert_eq!(interest_so_far(&book, "car"), interest_so_far(&fresh, "car"));
	}

	/// INT-4.1a: payments move a start as they are made, so saving the same
	/// setup again moves nothing.
	#[test]
	fn a_setup_worked_out_again_starts_where_it_did(steps in proptest::collection::vec(steps(), 1..40)) {
		let mut book = household();
		for step in &steps {
			let _ = take(&mut book, step);
		}
		let was = book.data().account_interest[&id("car")].clone();
		let method = match was.loan_method().unwrap() {
			LoanMethod::Daily365 => LoanMethod::Daily36525,
			LoanMethod::Daily36525 => LoanMethod::Daily365,
			LoanMethod::Monthly => return Ok(()),
		};
		let before = book.data().clone();
		let charges = charges_from(&book, "car");
		if details(&mut book, "car", |now| now.method = method).is_err() {
			return Ok(());
		}
		let (start, _) = started_from(&book);
		let waits = before.periods_of(&id("car")).any(|period| {
			period.status != PeriodStatus::Rejected
				&& period.start >= was.accrue_from
				&& charges.get(&period.end).is_some_and(|from| *from < start)
		});
		if !waits {
			prop_assert_eq!(started_from(&book), (was.accrue_from, was.last_paid));
		}
	}

	/// A stretch added by mistake and deleted leaves a loan never paid as it
	/// was at once, but for an offer to update a row that it answered.
	#[test]
	fn a_mistaken_stretch_leaves_nothing(
		steps in proptest::collection::vec(steps(), 1..25),
		loan in 0..4usize,
		(back, then) in (0..120i64, 0..120i64),
		length in proptest::option::of(0..60i64),
		moved: bool,
	) {
		let mut book = household();
		for step in &steps {
			let _ = take(&mut book, step);
		}
		let mut fresh = copy(&book);
		let name = id(LOANS[loan]);
		let was = book.data().account_interest[&name].clone();
		let first = book.data().spans_of(&name).map(|span| span.from).min();
		// A figure the person typed goes back to ours when its row is taken.
		let typed = book.data().periods_of(&name).any(|period| {
			let row = book.data().interest_row(period);
			row.is_some_and(|row| period.computed != Some(row.amount))
		});
		// The start of one set up as not being paid goes with its first stretch.
		let never_paid = was.last_paid.or(was.set_up_paid).is_none();
		if typed || never_paid && was.first_due.is_none() && first.is_some() {
			return Ok(());
		}
		let on = |back: i64| days_after(book.today, -back);
		let entry = |from: CivilDate| SpanEntry {
			from,
			until: length.map(|days| days_after(from, days)),
			capitalizes_on: None,
			reason: SpanReason::NotPaying,
		};
		let (from, to) = (on(back), on(then));
		let set = |book: &mut Book, old, new| save(book, &name, |data, today| {
			interest::set_span(data, &name, old, new, today).map(|change| change.rows)
		});
		if set(&mut book, None, Some(entry(from))).is_err() {
			return Ok(());
		}
		let at = if moved && set(&mut book, Some(from), Some(entry(to))).is_ok() { to } else { from };
		set(&mut book, Some(at), None).unwrap();
		let now = &book.data().account_interest[&name];
		prop_assert_eq!(now, &was);
		// A row the stretch changed takes today's figure, which answers an offer
		// that was open before.
		let [after, without] = [&mut book, &mut fresh].map(|book| {
			update_all(book, &name);
			interest_so_far(book, LOANS[loan])
		});
		// A row taken and added again can round the other way.
		prop_assert!((after - without).abs() <= 1, "{after} against {without}");
	}

	/// Once the person gives a last payment, moving a stretch's start earlier,
	/// or adding one before it, changes no row that begins before the new start,
	/// and no other figure is offered for one.
	#[test]
	fn an_earlier_stretch_changes_no_row_from_before_the_start(
		(steps, loan) in prop_oneof![
			(proptest::collection::vec(steps(), 1..25), 0..4usize),
			answered_in_a_moved_stretch(),
		],
		(paid, unpaid) in (0..90i64, proptest::option::of(1..5_000i64)),
		(nth, days) in (0..6usize, 1..60i64),
		before in proptest::option::of(0..20i64),
		together: bool,
	) {
		let mut book = household();
		for step in &steps {
			let _ = take(&mut book, step);
		}
		let loan = LOANS[loan];
		let name = id(loan);
		let spans: Vec<_> = book.data().spans_of(&name).cloned().collect();
		let Some(old) = pick(&spans, nth) else {
			return Ok(());
		};
		let rows = |book: &Book| -> BTreeMap<CivilDate, _> {
			let periods = book.data().periods_of(&name).filter(|period| {
				period.status != veritas_domain::PeriodStatus::Rejected
			});
			periods
				.map(|period| (period.end, (period.clone(), book.data().interest_row(period).cloned())))
				.collect()
		};
		let last = days_after(book.today, -paid);
		let earlier = days_after(old.from, -days);
		let says = |details: &mut interest::LoanDetails| {
			details.last_payment = Some(last);
			details.unpaid = unpaid.map(cents);
		};
		let open = old.until.is_none() && old.reason == SpanReason::NotPaying;
		// Giving a last payment keeps what waited at what it came to.
		let came_to = |book: &Book| -> BTreeMap<CivilDate, Money> {
			let linked = LinkedRows::new(book.data());
			let interest = InterestBook::new(&linked, book.today).unwrap();
			let waiting = interest.waiting(&name).unwrap().into_iter();
			let months = waiting.filter(|entry| entry.unpaid.is_none());
			months.map(|entry| (entry.end, entry.amount)).collect()
		};
		let waited = came_to(&book);
		if details(&mut book, loan, says).is_err() {
			return Ok(());
		}
		let settled = |book: &Book, end: &CivilDate| {
			let start = book.data().account_interest[&name].counts_from().unwrap();
			book.data().interest_periods[&(name.clone(), *end)].is_settled(start)
		};
		let offered = |book: &Book| -> Vec<CivilDate> {
			let linked = LinkedRows::new(book.data());
			let interest = InterestBook::new(&linked, book.today).unwrap();
			let revised = interest.revised(&name).unwrap().into_iter();
			let months = revised.filter(|one| matches!(one.of, Answered::Period(_)));
			months.map(|one| one.end).collect()
		};
		for end in offered(&book) {
			prop_assert!(!settled(&book, &end), "{end} can't be worked out again");
		}
		let now = came_to(&book);
		for (end, figure) in &waited {
			if now.contains_key(end) && settled(&book, end) {
				prop_assert_eq!(now.get(end), Some(figure), "{} waited", end);
			}
		}
		let was = rows(&book);
		let done = if together && open {
			book.undo();
			details(&mut book, loan, |details| {
				says(details);
				details.paying = Paying::No {
					since: earlier,
					interest: interest::StillBuilding::Yes,
					added: interest::ChargedOnAdded::NotYet,
				};
			})
		} else {
			let until = before.map(|gap| days_after(old.from, -1 - gap));
			let entry = SpanEntry {
				from: days_after(until.map_or(old.from, |until| days_after(until, 1)), -days),
				until: until.or(old.until),
				capitalizes_on: old.capitalizes_on,
				reason: old.reason,
			};
			let replaces = before.is_none().then_some(old.from);
			save(&mut book, &name, |data, today| {
				interest::set_span(data, &name, replaces, Some(entry), today).map(|change| change.rows)
			})
		};
		if done.is_err() {
			return Ok(());
		}
		let start = book.data().account_interest[&name].counts_from().unwrap();
		let now = rows(&book);
		// One that waited at nothing before the start isn't listed.
		let listed = |period: &InterestPeriod| {
			period.status != PeriodStatus::Held || period.computed.is_some()
		};
		let settled_rows = was.iter().filter(|(_, (period, _))| {
			period.is_settled(start) && listed(period)
		});
		for (end, was) in settled_rows {
			prop_assert_eq!(now.get(end), Some(was), "the start is {}", start);
		}
		for end in offered(&book) {
			prop_assert!(!settled(&book, &end), "{end} can't be worked out again");
		}
	}

	/// What the person says the last payment left unpaid is all that moves.
	#[test]
	fn correcting_what_is_unpaid_moves_nothing_else(
		steps in proptest::collection::vec(steps(), 1..25),
		loan in 0..4usize,
		more in 1..5_000i64,
	) {
		let mut book = household();
		for step in &steps {
			let _ = take(&mut book, step);
		}
		// A row dated today isn't worked out before tomorrow.
		book.today = days_after(book.today, 1);
		let loan = LOANS[loan];
		let before = interest_so_far(&book, loan);
		let settings = &book.data().account_interest[&id(loan)];
		let compounds = book.data().spans_of(&id(loan)).any(|span| span.capitalizes_on.is_some());
		let last = interest::loan_form(book.data(), &id(loan), book.today).unwrap().details.last_payment;
		// A balance that includes it has nothing else unpaid from then.
		let included = settings.included_through.is_some() && settings.included_through >= last;
		// Typing a figure answers what we offer for the one before.
		let offers = {
			let linked = LinkedRows::new(book.data());
			let interest = InterestBook::new(&linked, book.today).unwrap();
			let revised = interest.revised(&id(loan)).unwrap();
			revised.iter().any(|one| matches!(one.of, Answered::Unpaid(_)))
		};
		// A loan never paid can count from a day still ahead, and so does the figure.
		let ahead = settings.counts_from().unwrap() >= book.today;
		if !settings.active || compounds || included || ahead || offers {
			return Ok(());
		}
		let form = interest::loan_form(book.data(), &id(loan), book.today).unwrap();
		start_over(&mut book, loan, |details| {
			let unpaid = details.unpaid.unwrap_or(Money::ZERO);
			details.unpaid = Some(cents(unpaid.minor() + more));
		}).unwrap();
		let after = interest_so_far(&book, loan);
		let said = form.details.unpaid.unwrap_or(Money::ZERO).minor() + more;
		let shown = interest::loan_form(book.data(), &id(loan), book.today).unwrap().details.unpaid;
		prop_assert_eq!(shown, Some(cents(said)));
		// Its days are added up in two parts now.
		prop_assert!((after - before - more).abs() <= 1, "{before} became {after}, not {more} more");
	}

	/// INT-4.1a: a stretch that ends or starts on or beside a due date, once a
	/// last payment has made its rows history, leaves every row with a record
	/// and every day with one row, and a row cut to its days keeps their share.
	#[test]
	fn a_stretch_cut_at_a_due_date_keeps_each_day_in_one_record(
		(method, payment_day) in builds(),
		(back, months) in (0..31i64, 60..200i64),
		answers in proptest::collection::vec((0..8usize, 0..4u8), 0..4),
		skips in proptest::option::of((0..200i64, 0..20i64)),
		last in 0..25i64,
		edits in proptest::collection::vec((0..3usize, 0..5u8, 0..8usize, -2..3i64), 1..4),
	) {
		let name = id("car");
		let stopped = day("2026-06-02");
		let mut book = paid_once((method, payment_day), days_after(stopped, -back), None, stopped);
		wait(&mut book, months);
		for (nth, how) in answers {
			let Some(row) = pick(&interest_rows(book.data()), nth) else { continue };
			let row = book.data().transactions[&row].clone();
			let _ = book.act(|data, _, _| match how {
				0 => transactions::delete(data, &row.id),
				1 => Ok(vec![Row::Transaction(Transaction { cleared: true, ..row.clone() })]),
				_ => Ok(vec![Row::Transaction(Transaction { amount: cents(-5_000), ..row.clone() })]),
			});
		}
		let last = days_after(book.today, -last);
		if details(&mut book, "car", |details| details.last_payment = Some(last)).is_err() {
			return Ok(());
		}
		let start = book.data().account_interest[&name].counts_from().unwrap();
		// A skipped record can end on any day of a longer one that is settled.
		if let Some((after, days)) = skips {
			let end = days_after(stopped, after);
			let from = days_after(end, -days);
			let across = book.data().periods_of(&name).find(|period| {
				period.end > end && period.days().from <= from && period.status == PeriodStatus::Booked && period.is_settled(start)
			});
			let taken = book.data().interest_periods.contains_key(&(name.clone(), end));
			if let Some(across) = across.filter(|_| !taken).cloned() {
				let skipped = InterestPeriod {
					start: from,
					end,
					status: PeriodStatus::Rejected,
					transaction: None,
					computed: None,
					holds: Some(HeldDays { from, through: end }),
					..across
				};
				book.act(|_, _, _| Ok(vec![Row::InterestPeriod(skipped.clone().into())])).unwrap();
			}
		}
		assert_days_held_once(&book, &name);
		for (nth, how, month, beside) in edits {
			let spans: Vec<_> = book.data().spans_of(&name).cloned().collect();
			let Some(old) = pick(&spans, nth) else { continue };
			let interest_day = book.data().account_interest[&name].interest_day;
			let mut due = interest_day_from(old.from, interest_day).unwrap();
			for _ in 0..month {
				due = interest_day_from(days_after(due, 1), interest_day).unwrap();
			}
			let at = days_after(due, beside);
			let was = book.data().clone();
			let entry = |from, until| Some(SpanEntry {
				from,
				until,
				capitalizes_on: None,
				reason: old.reason,
			});
			let set = |book: &mut Book, new: Option<SpanEntry>| save(book, &name, |data, today| {
				interest::set_span(data, &name, Some(old.from), new, today).map(|change| change.rows)
			});
			let done = match how {
				0 | 1 => set(&mut book, entry(old.from, Some(at))),
				2 => set(&mut book, entry(at, old.until)),
				3 => details(&mut book, "car", |details| {
					details.paying = Paying::Yes { first_payment: Some(at) };
				}),
				_ => save(&mut book, &name, |data, today| {
					let next = SpanEntry {
						from: at,
						until: None,
						capitalizes_on: None,
						reason: SpanReason::NotPaying,
					};
					interest::set_span(data, &name, None, Some(next), today).map(|change| change.rows)
				}),
			};
			if done.is_ok() {
				assert_days_held_once(&book, &name);
				assert_cut_to_their_share(&was, book.data(), &name);
			}
		}
	}

	/// INT-11.1: whatever becomes of the rows after it, what the person says is
	/// unpaid beyond the loan is one entry, and no other row knows of it.
	#[test]
	fn a_typed_unpaid_figure_is_added_once(
		(method, payment_day) in builds(),
		(paid, amount) in (5..80i64, 1..5_000i64),
		events in proptest::collection::vec((0..6u8, 0..6usize, 0..25_000i64), 1..14),
	) {
		let name = id("car");
		let start = day("2026-06-02");
		let paid = days_after(start, paid);
		let mut book = paid_once((method, payment_day), days_after(start, -1), None, start);
		wait(&mut book, days_between(start, paid));
		let payment = draft("car", paid, amount, 0);
		book.act(|data, today, clock| {
			let rules = RuleBook::new(data);
			loans::record_payment(data, &payment, &rules, today, clock).map(|(rows, _)| rows)
		})
		.unwrap();
		wait(&mut book, 40);
		// The same loan with nothing typed.
		let mut plain = copy(&book);
		let shown = |book: &Book| {
			let form = interest::loan_form(book.data(), &name, book.today).unwrap();
			form.details.unpaid.unwrap_or(Money::ZERO).minor()
		};
		let entry = |book: &Book| {
			let figures = book.data().unpaid_of(&name).into_iter();
			let mut rows = figures.filter_map(|figure| book.data().unpaid_row(figure));
			rows.next().map(|row| (row.date, -row.amount.minor()))
		};
		let mut typed = 0;
		for (kind, nth, figure) in events {
			let after = |period: &&InterestPeriod| period.days().from >= paid;
			let ends: Vec<_> = book.data().periods_of(&name).filter(after).map(|one| one.end).collect();
			match (kind, pick(&ends, nth)) {
				(0, _) => {
					wait(&mut book, 31);
					wait(&mut plain, 31);
				}
				(1 | 2, _) if figure != shown(&book) => {
					details(&mut book, "car", |details| details.unpaid = Some(cents(figure))).unwrap();
					typed = (figure - shown(&plain)).max(0);
					prop_assert_eq!(shown(&book), figure.max(shown(&plain)));
				}
				(3.., Some(end)) => {
					for book in [&mut book, &mut plain] {
						let Some(period) = book.data().interest_periods.get(&(name.clone(), end)) else { continue };
						let Some(row) = book.data().interest_row(period).cloned() else { continue };
						let own = Transaction { amount: cents(-5_000), ..row.clone() };
						book.act(|data, _, _| match kind {
							3 => transactions::delete(data, &row.id),
							4 => Ok(vec![Row::Transaction(Transaction { cleared: true, ..row.clone() })]),
							_ => Ok(vec![Row::Transaction(own.clone())]),
						})
						.unwrap();
					}
				}
				_ => {}
			}
			prop_assert_eq!(entry(&book), (typed > 0).then_some((paid, typed)));
			prop_assert_eq!(all_offered(&book, &name), all_offered(&plain, &name));
			let figures = |book: &Book| -> Vec<_> {
				let rows = recorded_rows(book, "car").into_iter();
				rows.map(|(period, row)| (period.end, period.status, period.holds, row.amount)).collect()
			};
			prop_assert_eq!(figures(&book), figures(&plain));
			prop_assert_eq!(shown(&book), shown(&plain) + typed);
		}
	}

	/// A typed unpaid figure against a ledger of its own: the rows as they are
	/// in the register, and one figure worked out from what is left.
	#[test]
	fn a_typed_unpaid_figure_comes_to_its_own_ledger(
		monthly: bool,
		rate_e8 in 1..15_000_000i64,
		paid in proptest::collection::vec((0..120i64, 1_000..40_000i64), 0..4),
		(last, amount) in (0..120i64, 1_000..40_000i64),
		typed in 0..40_000i64,
		over in proptest::option::of(0..120i64),
		recorded: bool,
	) {
		const OWED: i64 = 1_200_000;
		let start = day("2026-06-02");
		let mut book = Book::with("2026-06-02", |data| {
			add_loan(data, "added", OWED, label(AccountLabel::AutoLoan));
		});
		details(&mut book, "added", |details| {
			details.rate_e8 = Some(rate_e8);
			details.payment_day = Some(1);
			details.method = if monthly { LoanMethod::Monthly } else { LoanMethod::Daily365 };
			details.paying = Paying::No {
				since: start,
				interest: interest::StillBuilding::Yes,
				added: interest::ChargedOnAdded::NotYet,
			};
		})
		.unwrap();
		wait(&mut book, 125);
		let until = over.filter(|over| !monthly && *over < last).map(|over| days_after(start, over));
		if until.is_some() {
			let ended = SpanEntry {
				from: start,
				until,
				capitalizes_on: None,
				reason: SpanReason::NotPaying,
			};
			save(&mut book, &id("added"), |data, today| {
				interest::set_span(data, &id("added"), Some(start), Some(ended), today)
					.map(|change| change.rows)
			})
			.unwrap();
			wait(&mut book, 0);
		}
		let mut paid: Vec<_> = paid.into_iter().filter(|(after, _)| *after < last).collect();
		paid.sort_unstable();
		if recorded {
			paid.push((last, amount));
		}
		for (after, amount) in &paid {
			let draft = draft("added", days_after(start, *after), *amount, 0);
			book.act(|data, today, clock| {
				let rules = RuleBook::new(data);
				loans::record_payment(data, &draft, &rules, today, clock).map(|(rows, _)| rows)
			})
			.unwrap();
		}
		let last = days_after(start, last);
		details(&mut book, "added", |details| {
			if !recorded {
				details.last_payment = Some(last);
			}
			details.unpaid = Some(cents(typed));
		})
		.unwrap();
		wait(&mut book, 0);

		let mut events: Vec<(CivilDate, bool, i64)> = paid
			.iter()
			.map(|(after, amount)| (days_after(start, *after), true, *amount))
			.collect();
		// A payment entered after a row leaves its amount alone (INT-6.6).
		let in_register = |end: CivilDate| {
			let period = book.data().interest_periods.get(&(id("added"), end))?;
			Some(book.data().interest_row(period)?.amount.minor())
		};
		let on_loan: Vec<_> = periods(&book, "added")
			.into_iter()
			.map(|(from, end, figure)| (from, end, in_register(end).unwrap_or(figure).abs()))
			.collect();
		// A month isn't owed before its due date.
		let across = |row: &(CivilDate, CivilDate, i64)| row.0 < last && (recorded && row.1 == last || !monthly && row.1 >= last);
		for row in on_loan.iter().filter(|row| row.0 < last && row.1 <= last) {
			events.push((row.1, false, row.2));
		}
		events.sort_unstable();
		let mut bases = vec![(start, OWED)];
		let (mut uncovered, mut base, mut due_from) = (0, OWED, OWED);
		let month = CivilDate::new(last.year(), last.month(), 1).unwrap();
		for (on, pays, amount) in events {
			if pays {
				let covers = uncovered.min(amount);
				uncovered -= covers;
				base -= amount - covers;
				bases.push((on, base));
			} else {
				uncovered += amount;
			}
			if on <= month {
				due_from = base;
			}
		}
		let rounded = |base: i64, days: i64, year: i128| -> i64 {
			let (top, under) = (i128::from(base) * i128::from(rate_e8) * i128::from(days), year * 100_000_000);
			i64::try_from((top * 2 + under) / (under * 2)).unwrap()
		};
		// What the days of a row before the figure come to.
		let running = |from: CivilDate| -> i64 {
			let owed_on = |on: CivilDate| bases.iter().rfind(|(since, _)| *since <= on).unwrap().1;
			if monthly {
				return rounded(owed_on(days_after(from, -1).max(start)), 1, 12);
			}
			let days = (0..days_between(from, last)).map(|nth| days_after(from, nth));
			let owed = days.map(owed_on);
			let (top, under) = (owed.map(i128::from).sum::<i128>() * i128::from(rate_e8), 36_500_000_000);
			i64::try_from((top * 2 + under) / (under * 2)).unwrap()
		};
		// A payment on a row's date covers all of it, and only its days before
		// then are in the figure.
		type Rows<'a> = Vec<&'a (CivilDate, CivilDate, i64)>;
		let (dated, later): (Rows, Rows) = on_loan.iter().filter(|row| across(row)).partition(|row| row.1 <= last);
		let beyond: i64 = dated.iter().map(|row| row.2 - running(row.0)).sum();
		let already = (uncovered - beyond).max(0) + later.iter().map(|row| running(row.0)).sum::<i64>();
		let owing = (typed - already).max(0);
		if until.is_some() {
			let days = days_between(last, book.today);
			let linked = LinkedRows::new(book.data());
			let interest = InterestBook::new(&linked, book.today).unwrap();
			let due = interest.unpaid(&id("added"), book.today).unwrap().unwrap().interest;
			prop_assert_eq!(due.minor(), owing + rounded(base, days, 365));
			return Ok(());
		}
		wait(&mut book, 62);
		let figures = book.data().unpaid_of(&id("added")).into_iter();
		let entry: Vec<_> = figures
			.filter_map(|figure| book.data().unpaid_row(figure))
			.map(|row| (row.date, -row.amount.minor()))
			.collect();
		let expected = (owing > 0).then_some((last, owing));
		prop_assert_eq!(entry, expected.into_iter().collect::<Vec<_>>());
		let after = |row: &(CivilDate, CivilDate, i64)| if monthly { row.1 > last } else { row.0 >= last };
		let (from, end, figure) = periods(&book, "added").into_iter().find(after).unwrap();
		let own = if monthly {
			rounded(due_from, 1, 12)
		} else {
			rounded(base, days_between(from, end) + 1, 365)
		};
		prop_assert_eq!(figure.abs(), own, "{} owing of {}, {} in it", owing, typed, already);
	}

	/// Moving a stretch adds what setting it there first would have.
	#[test]
	fn a_moved_stretch_comes_to_what_one_set_there_first_would(
		loan in 0..2usize,
		days in 1..200i64,
		(first, then) in (0..200i64, 0..200i64),
		lengths in proptest::option::of((0..150i64, 0..150i64)),
		from_details: bool,
	) {
		let name = LOANS[loan];
		let from = |back: i64| days_after(day("2027-01-02"), days - back % (days + 1));
		let entry = |from: CivilDate, length: Option<i64>| SpanEntry {
			from,
			until: length.map(|days| days_after(from, days)),
			capitalizes_on: None,
			reason: SpanReason::NotPaying,
		};
		let set = |book: &mut Book, old: Option<CivilDate>, new: SpanEntry| {
			if from_details && new.until.is_none() {
				return details(book, name, |details| {
					details.paying = Paying::No {
						since: new.from,
						interest: interest::StillBuilding::Yes,
						added: interest::ChargedOnAdded::NotYet,
					};
				});
			}
			save(book, &id(name), |data, today| {
				interest::set_span(data, &id(name), old, Some(new), today).map(|change| change.rows)
			})
		};
		let added = |book: &Book| -> Vec<(CivilDate, i64)> {
			let account = id(name);
			let periods = book.data().periods_of(&account);
			periods
				.filter_map(|period| book.data().interest_row(period))
				.map(|row| (row.date, row.amount.minor()))
				.collect()
		};
		let sum = |rows: &[(CivilDate, i64)]| rows.iter().map(|(_, amount)| amount).sum::<i64>();
		let (one, two) = (lengths.map(|of| of.0), lengths.map(|of| of.1));
		let mut moved = household();
		wait(&mut moved, days + 1);
		set(&mut moved, None, entry(from(first), one)).unwrap();
		wait(&mut moved, 0);
		set(&mut moved, Some(from(first)), entry(from(then), two)).unwrap();
		wait(&mut moved, 0);
		wait(&mut moved, 200);
		let mut fresh = household();
		wait(&mut fresh, days + 1);
		set(&mut fresh, None, entry(from(then), two)).unwrap();
		wait(&mut fresh, 0);
		wait(&mut fresh, 200);
		let (moved, fresh) = (added(&moved), added(&fresh));
		let off = (sum(&moved) - sum(&fresh)).abs();
		prop_assert!(off <= moved.len() as i64, "{moved:?} against {fresh:?}");
	}

	/// However stretches were added, moved and deleted, a loan comes to what one
	/// given only those that are left does.
	#[test]
	fn stretches_come_to_what_the_ones_left_would(
		(monthly, payment_day) in (any::<bool>(), 1..32u8),
		last in 0..30i64,
		steps in proptest::collection::vec(stretches(), 1..9),
	) {
		let imported = || {
			let mut book = Book::with("2027-01-01", |data| {
				add_loan(data, "added", 1_200_000, label(AccountLabel::AutoLoan));
			});
			for back in [last + 61, last + 30, last] {
				go(&mut book, &AfterAdding::Pay(back, 10_000, 0)).unwrap();
			}
			details(&mut book, "added", |details| {
				details.rate_e8 = Some(6_800_000);
				details.payment_day = Some(payment_day);
				details.method = if monthly { LoanMethod::Monthly } else { LoanMethod::Daily365 };
			})
			.unwrap();
			book
		};
		let (mut moved, mut fresh) = (imported(), imported());
		for step in &steps {
			match step {
				AfterAdding::Wait(_) | AfterAdding::Pay(..) => {
					if go(&mut moved, step).is_ok() {
						go(&mut fresh, step).unwrap();
					}
				}
				_ => {
					let _ = go(&mut moved, step);
				}
			}
		}
		for span in moved.data().spans_of(&id("added")) {
			let entry = SpanEntry {
				from: span.from,
				until: span.until,
				capitalizes_on: None,
				reason: SpanReason::NotPaying,
			};
			let set = save(&mut fresh, &id("added"), |data, today| {
				let change = interest::set_span(data, &id("added"), None, Some(entry), today);
				change.map(|change| change.rows)
			});
			prop_assert!(set.is_ok(), "{set:?}");
		}
		for days in [0, 45] {
			wait(&mut moved, days);
			wait(&mut fresh, days);
			let start = |book: &Book| {
				let settings = &book.data().account_interest[&id("added")];
				(settings.accrue_from, settings.last_paid, settings.set_up_paid)
			};
			prop_assert_eq!(start(&moved), start(&fresh));
			if changed(&moved) || changed(&fresh) {
				return Ok(());
			}
			let [now, then] = [&moved, &fresh].map(|book| interest_so_far(book, "added"));
			// A row for part of a month moves the balance after a payment a little,
			// and the month going on is counted by days. A tenth of a month's
			// interest is more than both.
			prop_assert!((now - then).abs() < 680, "{now} against {then}");
		}
	}

	/// Saying later what a balance includes comes to what saying it first would.
	#[test]
	fn what_a_balance_includes_can_be_said_later(
		setup in added_loans(),
		steps in proptest::collection::vec(after_adding(), 1..8),
		includes: bool,
	) {
		let answer = |details: &mut interest::LoanDetails| details.balance_includes = includes;
		let (mut first, mut later) = (add(&setup, includes), add(&setup, !includes));
		for step in &steps {
			let done = [&mut first, &mut later].map(|book| go(book, step).is_ok());
			if done[0] != done[1] || changed(&first) {
				return Ok(());
			}
		}
		// A stretch over before the last payment moves no start when it's added
		// to a balance that includes it, and can't be told from one that ended
		// with that payment.
		let paid = |book: &Book| book.data().account_interest[&id("added")].last_paid;
		let last = paid(&first).max(paid(&later));
		let over = |until: Option<CivilDate>| until.is_some() && until < last;
		let over = later.data().spans_of(&id("added")).any(|span| over(span.until));
		if over || details(&mut later, "added", answer).is_err() {
			return Ok(());
		}
		for days in [0, 45] {
			wait(&mut first, days);
			wait(&mut later, days);
			let [then, now] = [&first, &later].map(|book| &book.data().account_interest[&id("added")]);
			prop_assert_eq!(now.counts_from().unwrap(), then.counts_from().unwrap());
			if !includes {
				prop_assert_eq!(now, then);
			}
			let [then, now] = [&first, &later].map(|book| periods(book, "added"));
			let days = |rows: &[(CivilDate, CivilDate, i64)]| -> Vec<_> {
				rows.iter().map(|(start, end, _)| (*start, *end)).collect()
			};
			prop_assert_eq!(days(&now), days(&then));
			// A row taken and added again can round the other way.
			let close = now.iter().zip(&then).all(|(now, then)| (now.2 - then.2).abs() <= 1);
			prop_assert!(close, "{:?} against {:?}", now, then);
		}
	}

	/// The days are added up one by one here, so nothing is shared with how
	/// the core does it.
	#[test]
	fn a_daily_loans_payments_come_to_every_days_interest(
		payments in proptest::collection::vec((1..70i64, 2_000..90_000i64), 1..30),
		rates in proptest::collection::vec((0..50i64, 0..15_000_000i64), 0..4),
	) {
		let mut book = household();
		let mut rates = rates.into_iter();
		let (mut owed, mut rate) = (2_000_000_i128, 7_250_000_i128);
		// Hundred-millionths of a cent, 365 times over. The day of the last
		// payment, December 31, counts.
		let mut built = owed * rate;
		let mut booked = 0_i64;
		let year = 365 * 100_000_000_i128;
		let mut due_rate: Option<(CivilDate, i128)> = None;
		for (count, (days, total)) in (1i64..).zip(payments) {
			if let Some((ahead, new)) = rates.next() {
				let from = days_after(book.today, ahead % days);
				let entry = RateEntry {
					from: Some(from),
					rate_e8: new,
					basis: RateBasis::Nominal,
					waives_unpaid: false,
				};
				save(&mut book, &id("car"), |data, today| interest::set_rate(data, &id("car"), &entry, today)).unwrap();
				due_rate = Some((from, i128::from(new)));
			}
			for _ in 0..days {
				if let Some((from, new)) = due_rate && from <= book.today {
					rate = new;
					due_rate = None;
				}
				built += owed * rate;
				book.today = days_after(book.today, 1);
			}
			let today = book.today;
			let paid = pay(&mut book, "car", today, total, Interest::Suggested).unwrap();
			booked += paid;
			owed -= i128::from(total - paid);
			let linked = LinkedRows::new(book.data());
			let left = InterestBook::new(&linked, book.today).unwrap();
			let left = left.unpaid(&id("car"), book.today).unwrap().unwrap().interest.minor();
			let off = (i128::from(booked + left) * year - built).abs();
			prop_assert!(off <= year * i128::from(count + 1), "{booked} and {left} against {}", built / year);
			prop_assert_eq!(left == 0, paid < total || left == 0, "principal leaves nothing unpaid");
		}
	}

	/// Each month's figure comes from what was owed on the due date before,
	/// however many payments it takes.
	#[test]
	fn a_monthly_loans_payments_come_to_every_months_figure(
		payments in proptest::collection::vec((0..33i64, 10_000..400_000i64), 1..40),
	) {
		let mut book = household();
		let figure = |owed: i64| (i128::from(owed) * 4_625_000 + 600_000_000) / 1_200_000_000;
		let mut owed = 30_000_000_i64;
		let mut due = day("2027-01-01");
		let (mut month, mut ended, mut booked) = (0_i128, 0_i128, 0_i128);
		for (days, total) in payments {
			book.today = days_after(book.today, days);
			// A due date's own payments come before its balance is read.
			while due < book.today {
				ended += month;
				month = figure(owed);
				due = interest_day_from(days_after(due, 1), 1).unwrap();
			}
			let today = book.today;
			let paid = pay(&mut book, "home", today, total, Interest::Suggested).unwrap();
			booked += i128::from(paid);
			owed -= total - paid;
			let so_far = if due == book.today { ended + month } else { ended };
			prop_assert!(booked <= so_far + month, "{booked} is more than one month ahead of {so_far}");
			if paid < total {
				prop_assert!(booked >= so_far, "{booked} leaves some of {so_far} unpaid");
			}
			prop_assert!(booked == so_far || booked == so_far + month || paid == total, "{booked} is neither {so_far} nor a month more");
		}
	}
}

/// INT-4.1a: a last payment the person gave may have covered the days before it,
/// so a stretch that starts before it is refused and changes nothing.
#[test]
fn a_stretch_from_before_a_corrected_last_payment_is_refused() {
	let mut book = household();
	for step in [
		Step::NotPaying(2, 0),
		Step::Wait(40),
		Step::Pay(2, 7, 6_489, Interest::Suggested),
		Step::LastPayment(2, 0),
	] {
		take(&mut book, &step).unwrap();
	}
	let name = id("lent");
	let was = book.data().account_interest[&name].clone();
	let before = interest_so_far(&book, "lent");
	let from = days_after(book.today, -64);
	let entry = SpanEntry {
		from,
		until: Some(from),
		capitalizes_on: None,
		reason: SpanReason::NotPaying,
	};
	let refused = save(&mut book, &name, |data, today| {
		interest::set_span(data, &name, None, Some(entry), today).map(|change| change.rows)
	});
	assert!(refused.is_err());
	assert_eq!(interest_so_far(&book, "lent"), before);
	assert_eq!(book.data().account_interest[&name], was);
}

/// INT-6.15: a row that waits at nothing from before the last payment goes when
/// a stretch begins earlier, and nothing is added for its days.
#[test]
fn a_stretch_moved_earlier_leaves_no_empty_row_from_before_the_last_payment() {
	let mut book = household();
	for step in [
		Step::Stretch(3, 0, None, false),
		Step::Wait(1),
		Step::Undo,
		Step::ReplaceRate(5, 0, Some(0), 0),
	] {
		take(&mut book, &step).unwrap();
	}
	let name = id("new");
	let last = book.today;
	details(&mut book, "new", |details| {
		details.last_payment = Some(last);
		details.unpaid = Some(cents(1));
	})
	.unwrap();
	assert_eq!(book.data().periods_of(&name).count(), 1);
	let old = book.data().spans_of(&name).next().unwrap().clone();
	let entry = SpanEntry {
		from: days_after(old.from, -1),
		until: old.until,
		capitalizes_on: old.capitalizes_on,
		reason: old.reason,
	};
	save(&mut book, &name, |data, today| {
		interest::set_span(data, &name, Some(old.from), Some(entry), today)
			.map(|change| change.rows)
	})
	.unwrap();
	assert_eq!(book.data().periods_of(&name).count(), 0);
	assert_eq!(interest_so_far(&book, "new"), 1);
	assert_no_day_is_counted_twice(&book);
}

/// INT-6.15: a row that waits at nothing goes when its loan changes to monthly.
#[test]
fn a_loan_changed_to_monthly_keeps_no_empty_row() {
	let mut book = household();
	for step in [
		Step::Stretch(3, 0, None, false),
		Step::Wait(21),
		Step::Undo,
		Step::Wait(11),
		Step::ReplaceRate(5, 0, Some(-1), 25),
	] {
		take(&mut book, &step).unwrap();
	}
	let name = id("new");
	let empty = book
		.data()
		.periods_of(&name)
		.filter(|period| period.status == PeriodStatus::Held && period.computed.is_none());
	assert_eq!(empty.count(), 1);
	take(&mut book, &Step::PaymentDay(3, 17)).unwrap();
	assert_eq!(book.data().periods_of(&name).count(), 0);
	assert_no_day_is_counted_twice(&book);
	assert_statements_tie(&book);
}

/// INT-4.2: a stretch that ends inside the days an added row holds has nothing
/// of its own to add for them.
#[test]
fn a_loan_paid_again_inside_an_added_rows_days_lists_them_once() {
	let mut book = household();
	for step in [
		Step::Stretch(2, 62, None, false),
		Step::LastPayment(2, 9),
		Step::Wait(23),
		Step::Delete(0),
		Step::Edit(1, 1),
		Step::PayingAgain(2, 24),
	] {
		take(&mut book, &step).unwrap();
		assert_no_day_is_counted_twice(&book);
		assert_statements_tie(&book);
	}
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let entries = interest.entries(&id("lent")).unwrap();
	let ends: Vec<_> = entries.iter().map(|entry| entry.end.to_string()).collect();
	assert_eq!(ends, ["2026-10-31", "2026-11-30", "2026-12-31"]);
}

/// INT-6.15: a new due day that gives a row the same date and figure still
/// changes which days it holds.
#[test]
fn a_new_due_day_moves_the_days_of_a_row_it_leaves_alone() {
	let (paid, stopped) = (day("2026-12-30"), day("2027-01-30"));
	let mut book = paid_once((LoanMethod::Monthly, 28), paid, None, stopped);
	wait(&mut book, 30);
	details(&mut book, "car", |now| now.payment_day = Some(29)).unwrap();
	let mut fresh = paid_once((LoanMethod::Monthly, 29), paid, None, stopped);
	wait(&mut fresh, 30);
	let [now, then] = [&book, &fresh].map(|book| {
		let periods = book.data().interest_periods.values();
		periods
			.map(|one| (one.end, one.holds, one.computed))
			.collect::<Vec<_>>()
	});
	assert_eq!(now.len(), 1);
	assert_eq!(now, then);
}

/// A stretch set this loan's start back, and the payment it was set up with was
/// deleted since.
#[test]
fn a_loan_changed_to_monthly_and_back_starts_where_it_did() {
	let mut book = household();
	for step in [
		Step::Pay(0, 1, 5_000, Interest::Suggested),
		Step::Wait(22),
		Step::NotPaying(0, 37),
		Step::DeletePayment(0),
	] {
		take(&mut book, &step).unwrap();
	}
	let was = book.data().account_interest[&id("car")].clone();
	assert_eq!(interest_so_far(&book, "car"), 14_699);
	for (method, day) in [(LoanMethod::Monthly, 16), (LoanMethod::Daily365, 31)] {
		details(&mut book, "car", |details| {
			details.method = method;
			details.payment_day = Some(day);
		})
		.unwrap();
	}
	assert_eq!(interest_so_far(&book, "car"), 14_699);
	assert_eq!(book.data().account_interest[&id("car")], was);
}

fn to_daily_and_back(book: &mut Book, loan: &str) {
	for (method, day) in [(LoanMethod::Daily365, 2), (LoanMethod::Monthly, 1)] {
		details(book, loan, |details| {
			details.method = method;
			details.payment_day = Some(day);
		})
		.unwrap();
	}
}

#[test]
fn a_payment_before_a_loan_unpaid_since_its_last_one_leaves_its_start() {
	let mut book = household();
	for step in [
		Step::Pay(1, 0, 5_000, Interest::Suggested),
		Step::NotPaying(1, 0),
		Step::Wait(1),
		Step::Pay(1, 2, 5_000, Interest::Suggested),
	] {
		take(&mut book, &step).unwrap();
	}
	assert_eq!(periods(&book, "home"), []);
	let was = copy(&book);
	to_daily_and_back(&mut book, "home");
	let settings = |book: &Book| book.data().account_interest[&id("home")].clone();
	assert_eq!(settings(&book), settings(&was));
	assert_same_interest_for_a_year(&book, &was, "home");
}

#[test]
fn a_payment_recorded_the_day_a_stretch_begins_moves_its_start_at_once() {
	let mut book = household();
	for step in [
		Step::Stretch(3, 1, None, false),
		Step::LastPayment(3, 1),
		Step::Pay(3, 1, 5_000, Interest::Suggested),
		Step::Wait(1),
	] {
		take(&mut book, &step).unwrap();
	}
	let was = copy(&book);
	to_daily_and_back(&mut book, "new");
	assert_same_interest_for_a_year(&book, &was, "new");
	let settings = |book: &Book| book.data().account_interest[&id("new")].clone();
	assert_eq!(settings(&book), settings(&was));
}

#[test]
fn a_loan_changed_to_daily_and_back_after_its_earlier_payment_is_deleted_comes_to_the_same() {
	let mut book = household();
	for step in [
		Step::Wait(1),
		Step::Whole(1, 20_000),
		Step::Pay(1, 17, 5_000, Interest::Suggested),
		Step::Wait(10),
		Step::NotPaying(1, 10),
		Step::DeletePayment(20),
	] {
		take(&mut book, &step).unwrap();
	}
	let was = copy(&book);
	to_daily_and_back(&mut book, "home");
	assert_eq!(
		was.data().account_interest[&id("home")].accrue_from,
		day("2027-01-02")
	);
	assert_eq!(interest_so_far(&book, "home"), 41_790);
	assert_same_interest_for_a_year(&book, &was, "home");
}

/// INT-4.1g: saying later that a balance includes the interest puts back the
/// start a payment it includes had moved. Jan 25 is then for Jan 19 to 24, 6 of
/// 31 days, and the whole month otherwise, which neither payment paid.
#[test]
fn a_balance_said_later_to_include_a_payment_starts_where_saying_it_first_would() {
	let setup = AddedLoan {
		on: 17,
		monthly: true,
		payment_day: 25,
		last_payment: Some(6),
		unpaid_since: Some(6),
	};
	let january = ("2027-01-25", -1_316);
	let whole = ("2027-01-25", -6_800);
	let february = ("2027-02-25", -6_687);
	for (first, later, rows) in [
		(true, vec![], vec![january, february]),
		(false, vec![true], vec![january, february]),
		(true, vec![false, true], vec![january, february]),
		(false, vec![], vec![whole, february]),
		(true, vec![false], vec![whole, february]),
		(false, vec![true, false], vec![whole, february]),
	] {
		let mut book = add(&setup, first);
		for back in [7, 6] {
			go(&mut book, &AfterAdding::Pay(back, 10_000, 0)).unwrap();
		}
		for says in &later {
			details(&mut book, "added", |details| {
				details.balance_includes = *says
			})
			.unwrap();
		}
		wait(&mut book, 50);
		let listed = periods(&book, "added");
		let listed: Vec<_> = listed
			.iter()
			.map(|row| (row.1.to_string(), row.2))
			.collect();
		let rows: Vec<_> = rows.iter().map(|(on, is)| (on.to_string(), *is)).collect();
		assert_eq!(listed, rows, "{first} {later:?}");
	}
}

/// INT-11: a stretch's last row holds no day a retyped row after it does, so it
/// is dated after the last day it holds, and working it out again skips February.
#[test]
fn a_last_row_beside_a_retyped_one_holds_only_the_days_it_charges() {
	let (january, february) = (day("2027-02-27"), day("2027-02-28"));
	let daily = day("2026-12-31");
	for deletes in [false, true] {
		for (method, from, figure) in [
			(LoanMethod::Daily365, daily, 12_712),
			(LoanMethod::Daily36525, daily, 12_704),
			(LoanMethod::Monthly, day("2027-01-01"), 12_083),
		] {
			let mut book = household();
			for step in [Step::Wait(19), Step::NotPaying(0, 0), Step::Wait(67)] {
				take(&mut book, &step).unwrap();
			}
			let record = (id("car"), february);
			let row = book.data().interest_periods[&record]
				.transaction
				.clone()
				.unwrap();
			book.act(|data, _, clock| {
				let mut draft = transactions::draft_of(data, &row)?;
				draft.amount = cents(-5_000);
				transactions::edit(data, &row, &draft, None, clock)
			})
			.unwrap();
			for step in [Step::MoveStretch(0, 0, 39, None), Step::PayingAgain(0, 28)] {
				take(&mut book, &step).unwrap();
			}
			let holds = |book: &Book| -> Vec<_> {
				let car = id("car");
				let periods = book.data().periods_of(&car);
				let days = periods.map(|period| (period.end, period.days()));
				days.map(|(end, days)| (end, days.from, days.through))
					.collect()
			};
			let retyped = (february, day("2027-02-01"), february);
			let through = day("2027-01-31");
			assert_eq!(holds(&book), [(january, daily, through), retyped]);
			if deletes {
				book.act(|data, _, _| transactions::delete(data, &row))
					.unwrap();
			}
			details(&mut book, "car", |details| {
				details.method = method;
				details.payment_day = Some(1);
			})
			.unwrap();
			wait(&mut book, 0);
			assert_eq!(
				holds(&book),
				[(january, from, through), retyped],
				"{method:?}"
			);
			let added = book.data().added_interest_rows();
			let added = added.filter(|added| added.row.account == id("car"));
			let mut added: Vec<_> = added.map(|one| (one.row.date, one.row.amount)).collect();
			added.sort();
			let mut left = vec![(january, cents(-figure))];
			left.extend((!deletes).then_some((february, cents(-5_000))));
			assert_eq!(added, left, "{method:?} {deletes}");
		}
	}
}

/// INT-11.1: a retyped row across a new last payment stays whole, also when the
/// stretch starts on another day in the same save.
#[test]
fn a_retyped_row_across_a_new_last_payment_stays_when_the_stretch_moves_with_it() {
	for since in [2, 3] {
		let mut book = household();
		for step in [Step::Wait(16), Step::NotPaying(0, 0), Step::Wait(44)] {
			take(&mut book, &step).unwrap();
		}
		let february = day("2027-02-28");
		let of_car = |book: &Book| -> Vec<Transaction> {
			let rows =
				book.data().transactions.values().filter(|row| {
					row.account == id("car") && !row.tombstone && row.date >= february
				});
			rows.cloned().collect()
		};
		let row = of_car(&book).remove(0).id;
		book.act(|data, _, clock| {
			let mut draft = transactions::draft_of(data, &row)?;
			draft.amount = cents(-5_000);
			transactions::edit(data, &row, &draft, None, clock)
		})
		.unwrap();
		take(&mut book, &Step::MoveStretch(0, 0, 2, None)).unwrap();
		details(&mut book, "car", |details| {
			details.last_payment = Some(february);
			details.paying = Paying::No {
				since: days_after(day("2027-03-02"), -since),
				interest: interest::StillBuilding::Yes,
				added: interest::ChargedOnAdded::NotYet,
			};
		})
		.unwrap();
		let left = of_car(&book);
		let left: Vec<_> = left.iter().map(|row| (row.date, row.amount)).collect();
		assert_eq!(left, [(february, cents(-5_000))], "{since}");
	}
}

/// INT-6.15: a retyped row stays whole while its stretch still has any of its
/// days, and comes out with the last of them.
#[test]
fn a_retyped_row_past_the_end_of_its_stretch_goes_when_the_stretch_does() {
	let shorter = Step::MoveStretch(2, 0, 31, Some(9));
	let earlier = Step::MoveStretch(2, 0, 36, Some(34));
	for (then, left) in [
		(vec![], true),
		(vec![shorter.clone()], true),
		(vec![earlier], true),
		(vec![Step::DropStretch(2, 0)], false),
		(vec![shorter, Step::DropStretch(2, 0)], false),
	] {
		let mut book = household();
		for step in [Step::NotPaying(2, 0), Step::Wait(31)] {
			take(&mut book, &step).unwrap();
		}
		let lent = |book: &Book| {
			let mut rows = interest_rows(book.data());
			rows.retain(|row| book.data().transactions[row].account == id("lent"));
			rows
		};
		let row = lent(&book).remove(0);
		book.act(|data, _, clock| {
			let mut draft = transactions::draft_of(data, &row)?;
			draft.amount = cents(-5_000);
			transactions::edit(data, &row, &draft, None, clock)
		})
		.unwrap();
		take(&mut book, &Step::PayingAgain(2, 1)).unwrap();
		for step in &then {
			take(&mut book, step).unwrap();
		}
		assert_eq!(lent(&book).contains(&row), left, "{then:?}");
		assert_no_day_is_counted_twice(&book);
	}
}

/// A row from before the start the last payment gave holds the day before the
/// month that going to monthly charges.
#[test]
fn a_loan_changed_to_monthly_and_back_takes_out_the_month_beside_an_older_row() {
	let mut book = household();
	for step in [
		Step::Wait(17),
		Step::NotPaying(2, 18),
		Step::LastPayment(2, 0),
		Step::Wait(14),
	] {
		take(&mut book, &step).unwrap();
	}
	let figures = |book: &Book| (periods(book, "lent"), rows(book, "lent"));
	let was = figures(&book);
	assert_eq!(was.0.len(), 2);
	let first = interest::loan_form(book.data(), &id("lent"), book.today).unwrap();
	let first = (first.details.method, first.details.payment_day);
	for (method, day) in [(LoanMethod::Monthly, Some(19)), first] {
		details(&mut book, "lent", |details| {
			details.method = method;
			details.payment_day = day;
		})
		.unwrap();
	}
	assert_eq!(figures(&book), was);
}

/// The payment is recorded only after the stretch that begins the day after it.
#[test]
fn a_loan_changed_to_monthly_and_back_keeps_the_start_a_late_payment_gave_it() {
	let mut book = household();
	for step in [
		Step::NotPaying(2, 18),
		Step::Pay(0, 0, 5_000, Interest::Suggested),
		Step::LastPayment(2, 17),
		Step::Pay(2, 17, 5_000, Interest::Suggested),
	] {
		take(&mut book, &step).unwrap();
	}
	let was = copy(&book);
	let settings = |book: &Book| book.data().account_interest[&id("lent")].clone();
	let first = interest::loan_form(book.data(), &id("lent"), book.today).unwrap();
	let first = (first.details.method, first.details.payment_day);
	for (method, day) in [(LoanMethod::Monthly, Some(1)), first] {
		details(&mut book, "lent", |details| {
			details.method = method;
			details.payment_day = day;
		})
		.unwrap();
	}
	assert_eq!(settings(&book), settings(&was));
	// The row from before the payment still has its new figure to answer.
	assert_same_for_a_year(&book, &was, "lent", |book| {
		(interest_so_far(book, "lent"), periods(book, "lent"))
	});
}

/// A loan added, last paid and not being paid since the same day, with that
/// day's payment recorded, comes to the same whether the person says its
/// balance has no unpaid interest at once or later.
#[test]
fn a_loan_unpaid_since_the_day_it_was_paid_adds_a_month_once() {
	let setup = AddedLoan {
		on: 0,
		monthly: true,
		payment_day: 1,
		last_payment: Some(0),
		unpaid_since: Some(0),
	};
	let [at_once, later] = [false, true].map(|includes| {
		let mut book = add(&setup, includes);
		go(&mut book, &AfterAdding::Pay(0, 10_000, 0)).unwrap();
		if includes {
			details(&mut book, "added", |details| {
				details.balance_includes = false
			})
			.unwrap();
		}
		wait(&mut book, 0);
		wait(&mut book, 75);
		periods(&book, "added")
	});
	assert_eq!(later, at_once);
}

/// A payment on the day a row is dated covers that row. Working the row out
/// again once left it in the balance it is worked out from, so typing what is
/// unpaid moved 3 cents of the payment.
#[test]
fn a_row_is_never_part_of_the_balance_it_is_worked_out_from() {
	let steps = [
		Step::Wait(19),
		Step::Wait(11),
		Step::Whole(0, 20_000),
		Step::NotPaying(0, 0),
	];
	let set_up = || {
		let mut book = household();
		for step in &steps {
			take(&mut book, step).unwrap();
		}
		book
	};
	let mut typed = set_up();
	take(&mut typed, &Step::Unpaid(0, 0)).unwrap();
	typed.today = days_after(typed.today, 1);
	let before = interest_so_far(&typed, "car");
	start_over(&mut typed, "car", |details| {
		let unpaid = details.unpaid.unwrap_or(Money::ZERO);
		details.unpaid = Some(cents(unpaid.minor() + 1));
	})
	.unwrap();
	assert_eq!((before, interest_so_far(&typed, "car")), (12_708, 12_709));

	let mut untyped = set_up();
	wait(&mut untyped, 1);
	assert_eq!(
		rows(&untyped, "car")[1],
		(day("2027-01-31"), cents(-12_708))
	);
	assert_eq!(offered(&untyped, &id("car")), None);
}

/// INT-11.1: a figure of their own stays when the stretch it begins starts
/// earlier, in part of a yen too.
#[test]
fn a_changed_figure_stays_when_its_stretch_starts_earlier() {
	let mut book = household_in("JPY");
	for step in [
		Step::Wait(12),
		Step::Pay(2, 12, 212_207, Interest::Suggested),
		Step::Wait(31),
		Step::NotPaying(2, 13),
	] {
		take(&mut book, &step).unwrap();
	}
	let computed = |book: &Book| recorded_rows(book, "lent")[0].0.computed;
	assert_eq!(computed(&book), Some(cents(-5_700)));
	let row = Transaction {
		amount: cents(-5_650),
		..recorded_rows(&book, "lent")[0].1.clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
	assert_eq!(computed(&book), None);
	take(&mut book, &Step::MoveStretch(2, 0, 14, None)).unwrap();
	assert_eq!(computed(&book), None);
	assert_eq!(recorded_rows(&book, "lent")[0].1.amount, cents(-5_650));
}
/// INT-6.6: a month from before a new interest day that comes to nothing without
/// its rate is offered again once the rate is back.
#[test]
fn a_month_that_came_to_nothing_is_offered_once_it_has_a_rate_again() {
	let mut book = household();
	for step in [
		Step::Wait(55),
		Step::Wait(19),
		Step::InterestDay(1, 1),
		Step::ReplaceRate(1, 0, Some(0), 0),
	] {
		take(&mut book, &step).unwrap();
	}
	let hys = id("hys");
	let january = day("2027-01-31");
	let waiting = |book: &Book| -> Vec<CivilDate> {
		let linked = LinkedRows::new(book.data());
		let interest = InterestBook::new(&linked, book.today).unwrap();
		let waiting = interest.waiting(&hys).unwrap().into_iter();
		waiting.map(|entry| entry.end).collect()
	};
	book.act(|data, today, _| interest::use_new(data, &hys, january, today))
		.unwrap();
	assert_eq!(waiting(&book), []);
	take(&mut book, &Step::ReplaceRate(1, 0, None, 4_400_000)).unwrap();
	assert_eq!(rate_days(&book, &hys).len(), 1);
	take(&mut book, &Step::ReplaceRate(1, 0, Some(-74), 4_400_000)).unwrap();
	assert_eq!(waiting(&book), [january]);
}
