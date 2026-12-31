//! One loan, set up and answered as its Loan details and register do.

use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, CategoryId, CoreError, LoanMethod, Money, Row,
	SpanReason, SplitRole, Transaction, TransactionId,
};
use veritas_rules::{InterestBook, LinkedRows, RuleBook, Sides};
use veritas_session::interest::{
	self, ChargedOnAdded, LoanChange, LoanDetails, LoanForm, Paying, SpanEntry, StillBuilding,
};
use veritas_session::loans::{self, Parts, PaymentDraft};

use crate::book::{Book, Lent, add_loan, cents, day};

pub const RATE: i64 = 6_800_000;

pub fn loan() -> AccountId {
	AccountId::new("debt")
}

pub fn owing(today: &str, label: AccountLabel, owed: i64) -> Book {
	Book::with(today, |data| {
		let meta = AccountMeta {
			label: Some(label.code().to_owned()),
			..AccountMeta::default()
		};
		add_loan(data, "debt", owed, Lent::from(meta));
	})
}

pub fn form(book: &Book) -> LoanForm {
	interest::loan_form(book.data(), &loan(), book.today).unwrap()
}

pub fn plan(book: &Book, change: impl Fn(&mut LoanDetails)) -> Result<LoanChange, CoreError> {
	let mut wanted = form(book).details;
	change(&mut wanted);
	interest::save_loan(book.data(), &loan(), &wanted, book.today)
}

pub fn save(book: &mut Book, change: impl Fn(&mut LoanDetails)) -> LoanChange {
	let planned = plan(book, change).unwrap();
	let rows = planned.rows.clone();
	book.act(|_, _, _| Ok(rows.clone())).unwrap();
	planned
}

pub fn not_since(since: &str) -> Paying {
	Paying::No {
		since: day(since),
		interest: StillBuilding::Yes,
		added: ChargedOnAdded::NotYet,
	}
}

pub fn run(book: &mut Book, today: &str) -> usize {
	book.today = day(today);
	let daily = interest::daily(book.data(), book.today, 1.0).unwrap();
	book.found(|_| daily.held.clone());
	if !daily.added.is_empty() {
		book.act(|_, _, _| Ok(daily.booked.clone())).unwrap();
	}
	daily.added.entries()
}

/// The interest added to the loan. An entry for what was typed as unpaid comes
/// after a period's on its date.
pub fn added(book: &Book) -> Vec<(String, i64)> {
	let rows = book.data().interest_periods.values();
	let rows = rows.filter_map(|period| book.data().interest_row(period));
	let mut added: Vec<_> = rows
		.map(|row| (row.date.to_string(), row.amount.minor()))
		.collect();
	added.extend(typed(book));
	added.sort_by(|one, other| one.0.cmp(&other.0));
	added
}

/// The entries for what was typed as unpaid.
pub fn typed(book: &Book) -> Vec<(String, i64)> {
	let figures = book.data().unpaid_of(&loan()).into_iter();
	let rows = figures.filter_map(|figure| book.data().unpaid_row(figure));
	rows.map(|row| (row.date.to_string(), row.amount.minor()))
		.collect()
}

pub fn waiting(book: &Book) -> Vec<(String, i64)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let entries = interest.waiting(&loan()).unwrap().into_iter();
	entries
		.map(|entry| (entry.end.to_string(), entry.amount.minor()))
		.collect()
}

pub fn rows(expected: &[(&str, i64)]) -> Vec<(String, i64)> {
	let rows = expected.iter();
	rows.map(|(date, amount)| ((*date).to_owned(), *amount))
		.collect()
}

pub fn owed(book: &Book) -> i64 {
	-loans::balance_on(book.data(), &loan(), book.today)
		.unwrap()
		.minor()
}

pub fn unpaid(book: &Book) -> i64 {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let unpaid = interest.unpaid(&loan(), book.today).unwrap().unwrap();
	unpaid.interest.minor()
}

pub fn draft(date: &str, total: i64, interest: i64) -> PaymentDraft {
	PaymentDraft {
		id: None,
		from: AccountId::new("checking"),
		loan: loan(),
		date: day(date),
		parts: Parts {
			total: cents(total),
			interest: cents(interest),
			escrow: cents(0),
			fees: cents(0),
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

pub fn pay(book: &mut Book, date: &str, total: i64, interest: i64) {
	let draft = draft(date, total, interest);
	book.act(|data, today, clock| {
		let rules = RuleBook::new(data);
		loans::record_payment(data, &draft, &rules, today, clock).map(|(rows, _)| rows)
	})
	.unwrap();
}

pub fn stretch(from: &str, until: Option<&str>) -> SpanEntry {
	SpanEntry {
		from: day(from),
		until: until.map(day),
		capitalizes_on: None,
		reason: SpanReason::NotPaying,
	}
}

/// What it takes out or changes comes to, as a magnitude.
pub fn set_span(
	book: &mut Book,
	old: Option<&str>,
	new: Option<SpanEntry>,
) -> Result<i64, CoreError> {
	let old = old.map(day);
	let change = interest::set_span(book.data(), &loan(), old, new, book.today)?;
	book.act(|_, _, _| Ok(change.rows.clone()))?;
	let was = change.reworked.iter().map(|one| one.was.amount.minor());
	Ok(change.removed.total.minor() + was.sum::<i64>())
}

pub fn added_on(today: &str, label: AccountLabel, owed: i64) -> Book {
	Book::with(today, |data| {
		let meta = AccountMeta {
			label: Some(label.code().to_owned()),
			..AccountMeta::default()
		};
		add_loan(data, "debt", owed, Lent::from(meta));
		for row in data.transactions.values_mut() {
			if row.account == loan() {
				row.date = day(today);
			}
		}
	})
}

/// A loan nobody has paid yet, with everything but how it builds left alone.
pub fn unpaid_mortgage(
	owed: i64,
	rate_e8: i64,
	(payment_day, since, today): (u8, &str, &str),
) -> Book {
	let mut book = added_on(since, AccountLabel::Mortgage, owed);
	save(&mut book, |details| {
		details.rate_e8 = Some(rate_e8);
		details.payment_day = Some(payment_day);
		details.paying = not_since(since);
	});
	run(&mut book, today);
	book
}

pub fn clear(book: &mut Book, end: &str) {
	let period = &book.data().interest_periods[&(loan(), day(end))];
	let row = Transaction {
		cleared: true,
		..book.data().interest_row(period).unwrap().clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
}

pub fn clear_typed(book: &mut Book) {
	let figure = book.data().unpaid_of(&loan())[0].clone();
	let row = Transaction {
		cleared: true,
		..book.data().unpaid_row(&figure).unwrap().clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
}

/// Saves, with what that makes due in the same step.
pub fn save_with_due(book: &mut Book, change: impl Fn(&mut LoanDetails)) -> LoanChange {
	let planned = plan(book, change).unwrap();
	let (rows, shown) = with_changes(book, &planned);
	assert_eq!(shown.changed, planned.reworked);
	let dates: Vec<_> = shown.removed.iter().map(|one| one.on).collect();
	assert_eq!(dates, planned.removed.dates);
	let before = owed(book);
	book.act(|_, _, _| Ok(rows.clone())).unwrap();
	assert_eq!(owed(book) - before, shown.net.minor());
	planned
}

pub fn with_changes(book: &Book, planned: &LoanChange) -> (Vec<Row>, interest::InterestChanges) {
	let answers = (planned.stays.clone(), planned.removed.payments.clone());
	let when = (book.today, 0.0);
	interest::with_changes(book.data(), &loan(), planned.rows.clone(), answers, when).unwrap()
}

pub fn daily(details: &mut LoanDetails) {
	details.method = LoanMethod::Daily365;
}

pub fn by_month(details: &mut LoanDetails) {
	details.method = LoanMethod::Monthly;
}

/// 1200000 at 6.8% nobody pays from November 1, opened on `today`.
pub fn unpaid_since_november(today: &str) -> Book {
	let mut book = owing("2026-11-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since("2026-11-01");
	});
	run(&mut book, today);
	book
}

pub fn says_unpaid(book: &mut Book, amount: i64) {
	save_with_due(book, |details| details.unpaid = Some(cents(amount)));
}

pub fn in_balance(book: &Book) -> i64 {
	form(book).in_balance.interest.minor()
}

/// 1200000 at 6.8% nobody pays from `since`, with one payment before that is
/// known, when there is one.
pub fn unpaid_from(since: &str, monthly: bool, paid: &[(&str, i64)]) -> Book {
	let mut book = owing("2027-01-02", AccountLabel::AutoLoan, 1_200_000);
	for (on, amount) in paid {
		pay(&mut book, on, *amount, 0);
	}
	save(&mut book, |details| {
		details.rate_e8 = Some(RATE);
		details.paying = not_since(since);
		if monthly {
			by_month(details);
			details.payment_day = Some(1);
		}
	});
	run(&mut book, "2027-01-02");
	book
}

/// 1200000 at 6.8% daily, not paid since November 1, with November added and
/// 2000 of principal paid on December 16.
pub fn partly_paid(today: &str) -> Book {
	let mut book = unpaid_since_november("2026-12-16");
	pay(&mut book, "2026-12-16", 2_000, 0);
	run(&mut book, today);
	assert_eq!(
		owed(&book),
		1_204_707 + added(&book).iter().skip(1).map(|row| -row.1).sum::<i64>()
	);
	book
}

/// Unpaid interest as Loan details shows it.
pub fn says(book: &Book) -> i64 {
	form(book).details.unpaid.unwrap_or(Money::ZERO).minor()
}

/// The loan's side of the transfer made on a day.
pub fn transferred(book: &Book, date: &str) -> TransactionId {
	let rows = book.data().transactions.values();
	let mut on = rows.filter(|row| row.account == loan() && row.date == day(date));
	on.find(|row| row.transfer.is_some()).unwrap().id.clone()
}

/// The payment made on a day, one of interest alone too.
pub fn paid_on(book: &Book, date: &str) -> TransactionId {
	let from = AccountId::new("checking");
	let rows = book.data().transactions.values();
	let mut paid = rows.filter(|row| row.account == from && row.date == day(date));
	let is_line = |row: &Transaction| matches!(row.split, SplitRole::Child { .. });
	let paid = paid.find(|row| !row.tombstone && !is_line(row));
	paid.unwrap().id.clone()
}

pub fn drop_payment(book: &mut Book, date: &str) {
	let paid = paid_on(book, date);
	book.act(|data, _, _| veritas_session::transactions::delete(data, &paid))
		.unwrap();
}

pub fn borrow(book: &mut Book, date: &str, amount: i64) {
	let opened = book.data().transactions.values();
	let opened = opened.filter(|row| row.account == loan() && row.amount.is_negative());
	let row = Transaction {
		id: TransactionId::new(format!("borrowed-{date}")),
		date: day(date),
		amount: cents(-amount),
		transfer: None,
		starting_balance: false,
		..opened.min_by_key(|row| row.date).unwrap().clone()
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
}

pub fn preview(book: &Book, date: &str, total: i64, interest: i64) -> loans::InterestDue {
	let draft = draft(date, total, interest);
	let preview = loans::payment_preview(book.data(), &draft, book.today).unwrap();
	assert_eq!(preview.estimate, None, "one figure for interest, not two");
	preview.due.unwrap()
}

/// Interest typed on a payment, what of it was counted twice and what to use
/// instead.
pub fn twice(book: &Book, date: &str, principal: i64, interest: i64) -> Option<(i64, i64)> {
	let found = preview(book, date, principal + interest, interest).counted_twice?;
	Some((found.amount.minor(), found.new.minor()))
}

/// What the entries that wait may have had paid, by their dates.
pub fn may_be_paid(book: &Book) -> Vec<(String, i64, Option<i64>)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let waiting = interest.waiting(&loan()).unwrap().into_iter();
	waiting
		.map(|entry| {
			let paid = entry.may_be_paid.map(Money::minor);
			(entry.end.to_string(), -entry.amount.minor(), paid)
		})
		.collect()
}

/// 1200000 due on the 1st, last paid on December 1, at 6800 a month.
pub fn unpaid_monthly(today: &str) -> Book {
	let mut book = owing("2026-12-01", AccountLabel::AutoLoan, 1_200_000);
	save(&mut book, |details| {
		by_month(details);
		details.payment_day = Some(1);
		details.rate_e8 = Some(RATE);
		details.last_payment = Some(day("2026-12-01"));
	});
	book.today = day(today);
	set_span(&mut book, None, Some(stretch("2026-12-02", None))).unwrap();
	run(&mut book, today);
	book
}

pub fn offers(book: &Book) -> Vec<(String, i64)> {
	let linked = LinkedRows::new(book.data());
	let interest = veritas_rules::InterestBook::new(&linked, book.today).unwrap();
	let revised = interest.revised(&loan()).unwrap().into_iter();
	revised
		.map(|found| (found.end.to_string(), found.now.minor()))
		.collect()
}

pub fn uses(book: &mut Book, end: &str) {
	book.act(|data, today, _| interest::use_new(data, &loan(), day(end), today))
		.unwrap();
}

pub fn keeps(book: &mut Book, end: &str) {
	book.act(|data, today, _| interest::keep(data, &loan(), day(end), today))
		.unwrap();
}

pub fn retype(book: &mut Book, date: &str, amount: i64) {
	let mut added = book.data().added_interest_rows();
	let is_it = |row: &Transaction| row.account == loan() && row.date == day(date);
	let row = added.find(|added| is_it(added.row)).unwrap().row.clone();
	drop(added);
	let row = Transaction {
		amount: cents(-amount),
		..row
	};
	book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
		.unwrap();
}

pub fn paying_from(first: &str) -> Paying {
	Paying::Yes {
		first_payment: Some(day(first)),
	}
}
