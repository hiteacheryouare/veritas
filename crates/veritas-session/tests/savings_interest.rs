//! docs/finance/interest.md INT-3, INT-5 and INT-6: a savings account's
//! interest from its setup to the row in the register.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

#[path = "support/book.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod book;
mod support;

use book::{Book, cents, day};
use veritas_domain::{
	Account, AccountId, AccountInterest, AccountRate, AccountRateRow, BudgetData, CategoryId,
	CoreError, InterestKind, LocalTime, Money, PaidEvery, PeriodStatus, Posting, RateBasis, Row,
	SavingsCompounding, SplitRole, Transaction, TransactionId, ValuationCadence, ValuationSource,
	ZoneOffset,
};
use veritas_rules::{Entry, InterestBook, LinkedRows, TileState};
use veritas_session::interest::{self, InterestHome, RateEntry, SavingsSettings};
use veritas_session::transactions;
use veritas_session::valuations::{self, ValueEntry};

fn savings() -> AccountId {
	AccountId::new("savings")
}

fn row(id: &str, account: &str, date: &str, amount: i64) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new(account),
		date: day(date),
		amount: cents(amount),
		payee: None,
		category: None,
		notes: None,
		cleared: true,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 0.0,
		imported_payee: None,
		tombstone: false,
		split_error: None,
	}
}

fn in_yen(book: &mut Book) {
	book.act(|data, _, _| veritas_session::settings::set_currency(data, "JPY"))
		.unwrap();
}

/// INT-9.2: 36.64 yen is 37.
#[test]
fn savings_in_yen_earn_whole_yen() {
	let mut book = bank(Posting::Ask);
	in_yen(&mut book);
	book.today = day("2027-02-01");
	assert_eq!(waiting(&book), [("2027-01-31".to_owned(), 3_700)]);
	add(&mut book, "2027-01-31").unwrap();
	assert_eq!(interest_rows(&book), [("2027-01-31".to_owned(), 3_700)]);
}

#[test]
fn interest_from_before_whole_yen_is_never_offered_a_change() {
	let mut book = bank(Posting::Auto);
	run(&mut book, "2027-02-01");
	in_yen(&mut book);
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	assert_eq!(interest.revised(&savings()).unwrap(), []);
	assert_eq!(interest_rows(&book), [("2027-01-31".to_owned(), 3_664)]);

	set_rate(&mut book, "2027-01-01", 5_000_000);
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let revised = interest.revised(&savings()).unwrap();
	let figures: Vec<_> = revised.iter().map(|one| (one.recorded, one.now)).collect();
	assert_eq!(figures, [(cents(3_664), cents(4_200))]);
}

type Changed = fn(&mut Transaction);

fn put(data: &mut BudgetData, row: Transaction) {
	data.transactions.insert(row.id.clone(), row);
}

fn settings(posting: Posting) -> SavingsSettings {
	SavingsSettings {
		active: true,
		posting,
		paid_every: PaidEvery::Month,
		compounding: SavingsCompounding::Daily,
		last_arrived: Some(day("2026-12-31")),
		category: Some(CategoryId::new("pay")),
		rate: Some((4_400_000, RateBasis::Apy)),
	}
}

/// 1000000 in a savings account at 4.40% APY, tracked from January 1.
fn bank(posting: Posting) -> Book {
	let mut book = Book::with("2027-01-01", |data| {
		put(data, row("start", "savings", "2026-01-01", 1_000_000));
	});
	save(&mut book, &settings(posting)).unwrap();
	book
}

fn save(book: &mut Book, settings: &SavingsSettings) -> Result<(), CoreError> {
	book.act(|data, today, _| interest::save_savings(data, &savings(), settings, today))
}

fn entries(book: &Book) -> Vec<Entry> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	interest.entries(&savings()).unwrap()
}

fn waiting(book: &Book) -> Vec<(String, i64)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let waiting = interest.waiting(&savings()).unwrap();
	waiting
		.iter()
		.map(|entry| (entry.end.to_string(), entry.amount.minor()))
		.collect()
}

fn add(book: &mut Book, end: &str) -> Result<(), CoreError> {
	book.act(|data, today, clock| {
		interest::add(data, &savings(), day(end), today, clock).map(|answer| answer.rows)
	})
}

fn skip(book: &mut Book, end: &str) {
	book.act(|data, today, _| interest::skip(data, &savings(), day(end), today))
		.unwrap();
}

/// The daily run, as the session writes it.
fn run(book: &mut Book, today: &str) -> usize {
	book.today = day(today);
	let daily = interest::daily(book.data(), book.today, 1.0).unwrap();
	book.found(|_| daily.held.clone());
	if !daily.added.is_empty() {
		book.act(|_, _, _| Ok(daily.booked.clone())).unwrap();
	}
	daily.added.len()
}

fn interest_rows(book: &Book) -> Vec<(String, i64)> {
	let mut rows: Vec<_> = book
		.data()
		.interest_periods
		.values()
		.filter_map(|period| book.data().interest_row(period))
		.map(|row| (row.date.to_string(), row.amount.minor()))
		.collect();
	rows.sort();
	rows
}

fn estimates(book: &Book) -> usize {
	book.data().estimated_interest().len()
}

fn set_rate(book: &mut Book, from: &str, rate_e8: i64) {
	let entry = RateEntry {
		from: Some(day(from)),
		rate_e8,
		basis: RateBasis::Apy,
		waives_unpaid: false,
	};
	book.act(|data, today, _| interest::set_rate(data, &savings(), &entry, today))
		.unwrap();
}

fn january(book: &Book) -> TransactionId {
	let period = &book.data().interest_periods[&(savings(), day("2027-01-31"))];
	period.transaction.clone().unwrap()
}

#[test]
fn a_month_waits_until_it_is_answered() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-01-31");
	assert_eq!(waiting(&book), []);
	book.today = day("2027-02-01");
	assert_eq!(waiting(&book), [("2027-01-31".to_owned(), 3_664)]);
	assert_eq!(run(&mut book, "2027-02-01"), 0, "it asks");
	add(&mut book, "2027-01-31").unwrap();
	assert_eq!(waiting(&book), []);
	let row = book.row(&january(&book));
	assert_eq!((row.amount, row.date), (cents(3_664), day("2027-01-31")));
	assert_eq!(row.category, Some(CategoryId::new("pay")));
	assert!(!row.cleared);
	assert_eq!(estimates(&book), 1);
	book.today = day("2027-03-01");
	assert_eq!(waiting(&book), [("2027-02-28".to_owned(), 3_321)]);
	book.undo();
	assert_eq!(
		waiting(&book).len(),
		2,
		"the row and its record go together"
	);
}

#[test]
fn a_skipped_month_never_comes_back() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-03-01");
	assert!(add(&mut book, "2027-02-28").is_err(), "the oldest is first");
	skip(&mut book, "2027-01-31");
	assert_eq!(waiting(&book), [("2027-02-28".to_owned(), 3_309)]);
}

#[test]
fn twelve_months_at_once_are_one_step() {
	let mut book = bank(Posting::Ask);
	book.today = day("2028-01-01");
	let expected = waiting(&book);
	assert_eq!(expected.len(), 12);
	book.act(|data, today, clock| {
		let all = interest::add_all(data, None, today, clock)?;
		assert_eq!(all.added, 12);
		Ok(all.rows)
	})
	.unwrap();
	assert_eq!(interest_rows(&book), expected);
	let payees = book.data().payees.values();
	assert_eq!(payees.filter(|payee| payee.name == "Interest").count(), 1);
	book.undo();
	assert_eq!(waiting(&book), expected);

	let mut automatic = bank(Posting::Auto);
	assert_eq!(run(&mut automatic, "2028-01-01"), 12);
	assert_eq!(interest_rows(&automatic), expected);
	assert_eq!(run(&mut automatic, "2028-01-01"), 0, "run twice");
	automatic.undo();
	assert_eq!(waiting(&automatic), expected);
	assert_eq!(run(&mut automatic, "2028-01-01"), 0, "undone, so it waits");
}

/// INT-14.18.
#[test]
fn a_month_waiting_when_it_turns_automatic_holds_the_later_ones() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-02-01");
	save(&mut book, &settings(Posting::Auto)).unwrap();
	assert_eq!(run(&mut book, "2027-03-01"), 0);
	assert_eq!(waiting(&book).len(), 2);
	add(&mut book, "2027-01-31").unwrap();
	assert_eq!(run(&mut book, "2027-03-01"), 1);
	assert_eq!(
		interest_rows(&book),
		[
			("2027-01-31".to_owned(), 3_664),
			("2027-02-28".to_owned(), 3_321)
		]
	);
}

#[test]
fn a_month_that_comes_to_nothing_is_noticed_after_a_later_deposit() {
	let mut book = bank(Posting::Auto);
	let start = TransactionId::new("start");
	book.set_amount(&start, 0);
	assert_eq!(run(&mut book, "2027-02-01"), 0);
	assert!(book.data().interest_periods.is_empty());
	book.set_amount(&start, 1_000_000);
	assert_eq!(run(&mut book, "2027-02-02"), 1);
}

/// INT-3.6 and INT-14.22a.
#[test]
fn a_figure_the_person_enters_is_theirs() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-02-02");
	let own = |book: &mut Book, date: &str, amount: i64| {
		book.act(|data, today, clock| {
			let end = day("2027-01-31");
			let amount = Money::from_minor(amount);
			interest::add_own(data, &savings(), end, day(date), amount, today, clock)
				.map(|answer| answer.rows)
		})
	};
	assert!(own(&mut book, "2027-02-01", 0).is_err());
	assert!(own(&mut book, "2026-12-31", 3_671).is_err());
	assert!(own(&mut book, "2027-02-03", 3_671).is_err());
	own(&mut book, "2027-02-01", 3_671).unwrap();
	assert_eq!(estimates(&book), 0);
	book.today = day("2027-03-01");
	assert_eq!(waiting(&book), [("2027-02-28".to_owned(), 3_321)]);
	set_rate(&mut book, "2027-01-16", 4_000_000);
	assert_eq!(revised(&book), []);
}

type Hidden = Option<(Vec<String>, i64, Vec<i64>)>;

/// INT-6.14: what a shortened list leaves out, its total and its rates.
fn hidden(book: &Book) -> Hidden {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let waiting = interest.waiting(&savings()).unwrap();
	interest::hidden_entries(&waiting).unwrap().map(|rest| {
		(
			rest.ends.iter().map(ToString::to_string).collect(),
			rest.total.minor(),
			rest.rates.iter().map(|(rate, _)| *rate).collect(),
		)
	})
}

#[test]
fn a_long_list_leaves_out_all_but_the_first_months_and_those_that_ask() {
	let ends = |from: usize| {
		let all = ["2027-04-30", "2027-05-31", "2027-06-30", "2027-07-31"];
		all[from..]
			.iter()
			.map(ToString::to_string)
			.collect::<Vec<_>>()
	};
	let total = |book: &Book, from: usize| {
		let waiting = waiting(book);
		waiting[from..]
			.iter()
			.map(|(_, amount)| amount)
			.sum::<i64>()
	};
	let mut book = bank(Posting::Ask);
	run(&mut book, "2027-05-01");
	assert_eq!(waiting(&book).len(), 4);
	assert_eq!(hidden(&book), None, "four fit");
	run(&mut book, "2027-08-01");
	assert_eq!(hidden(&book), Some((ends(0), total(&book, 3), vec![])));

	set_rate(&mut book, "2027-02-10", 4_000_000);
	assert_eq!(
		hidden(&book),
		Some((ends(0), total(&book, 3), vec![])),
		"February names it already"
	);
	set_rate(&mut book, "2027-06-10", 3_000_000);
	assert_eq!(
		hidden(&book),
		Some((ends(0), total(&book, 3), vec![4_000_000, 3_000_000]))
	);

	let mut reconciled = book.data().accounts[&savings()].clone();
	let on = chrono::NaiveDate::from_ymd_opt(2027, 5, 3).unwrap();
	let at = on
		.and_hms_opt(12, 0, 0)
		.unwrap()
		.and_utc()
		.timestamp_millis();
	reconciled.last_reconciled = Some(at.to_string());
	book.act(|_, _, _| Ok(vec![Row::Account(reconciled.clone())]))
		.unwrap();
	assert_eq!(hidden(&book).unwrap().0, ends(1), "April asks");

	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let mut entries = interest.waiting(&savings()).unwrap();
	entries[5].unrated = Some((day("2027-06-01"), day("2027-06-09")));
	let rest = interest::hidden_entries(&entries).unwrap().unwrap();
	assert_eq!(rest.ends, [day("2027-05-31"), day("2027-07-31")]);
}

#[test]
fn a_long_list_of_changed_months_is_shortened_too() {
	let mut book = bank(Posting::Auto);
	for on in [
		"2027-02-01",
		"2027-03-01",
		"2027-04-01",
		"2027-05-01",
		"2027-06-01",
	] {
		run(&mut book, on);
	}
	set_rate(&mut book, "2027-01-16", 4_000_000);
	let changed = revised(&book);
	assert_eq!(changed.len(), 5);
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let all = interest.revised(&savings()).unwrap();
	let rest = interest::hidden_revisions(&all).unwrap().unwrap();
	assert_eq!(rest.ends, [day("2027-04-30"), day("2027-05-31")]);
	assert_eq!(rest.recorded.minor(), changed[3].0 + changed[4].0);
	assert_eq!(rest.now.minor(), changed[3].1 + changed[4].1);
	assert_eq!(interest::hidden_revisions(&all[..4]).unwrap(), None);
}

fn revised(book: &Book) -> Vec<(i64, i64)> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let revised = interest.revised(&savings()).unwrap().into_iter();
	revised
		.map(|one| (one.recorded.minor(), one.now.minor()))
		.collect()
}

#[test]
fn an_edited_row_loses_its_tag_and_a_deleted_one_is_skipped() {
	let mut book = bank(Posting::Auto);
	run(&mut book, "2027-02-01");
	let id = january(&book);
	book.set_amount(&id, 3_671);
	assert_eq!(estimates(&book), 0);
	book.set_amount(&id, 3_664);
	assert_eq!(
		estimates(&book),
		0,
		"changing it back doesn't bring it back"
	);
	book.undo();
	book.undo();
	assert_eq!(estimates(&book), 1, "undo does");

	book.act(|data, _, clock| {
		let mut draft = transactions::draft_of(data, &id)?;
		draft.date = day("2027-02-01");
		transactions::edit(data, &id, &draft, None, clock)
	})
	.unwrap();
	assert_eq!(estimates(&book), 0);
	assert_eq!(january(&book), id, "a moved row is still January's");

	book.delete(&id);
	let period = &book.data().interest_periods[&(savings(), day("2027-01-31"))];
	assert_eq!(period.status, PeriodStatus::Rejected);
	assert_eq!(run(&mut book, "2027-02-02"), 0);
	book.undo();
	assert_eq!(january(&book), id);
}

/// INT-6.6.
#[test]
fn a_later_change_offers_what_the_month_comes_to_now() {
	let mut book = bank(Posting::Auto);
	run(&mut book, "2027-02-01");
	assert_eq!(revised(&book), []);
	set_rate(&mut book, "2027-01-16", 4_000_000);
	assert_eq!(revised(&book), [(3_664, 3_495)]);
	let end = day("2027-01-31");
	book.act(|data, today, _| interest::use_new(data, &savings(), end, today))
		.unwrap();
	assert_eq!(interest_rows(&book), [("2027-01-31".to_owned(), 3_495)]);
	assert_eq!(estimates(&book), 1);
	book.undo();
	book.act(|data, today, _| interest::keep(data, &savings(), end, today))
		.unwrap();
	assert_eq!(estimates(&book), 0);
	book.act(|_, _, _| {
		Ok(vec![Row::Transaction(row(
			"late",
			"savings",
			"2027-01-10",
			90_000,
		))])
	})
	.unwrap();
	assert_eq!(revised(&book), [], "a kept figure asks nothing");
}

/// INT-6.5.
#[test]
fn a_month_the_account_was_reconciled_past_asks() {
	let mut book = bank(Posting::Auto);
	let at = 1_801_785_600_000_i64;
	book.found(|data| {
		vec![Row::Account(Account {
			last_reconciled: Some(at.to_string()),
			..data.accounts[&savings()].clone()
		})]
	});
	assert_eq!(run(&mut book, "2027-02-06"), 0);
	let first = entries(&book).remove(0);
	assert_eq!(first.state, TileState::Held);
	assert_eq!(first.reconciled, Some(day("2027-02-05")));
	let all = interest::add_all(book.data(), None, book.today, 1.0).unwrap();
	assert_eq!(all.added, 0, "Add All never answers it");
	add(&mut book, "2027-01-31").unwrap();
	assert_eq!(waiting(&book), []);
}

/// The evening of Jan 30 in New York is already Jan 31 in UTC.
#[test]
fn the_day_an_account_was_reconciled_is_the_persons_own() {
	let added = |time: LocalTime| {
		let mut book = bank(Posting::Auto);
		book.bus.set_local_time(time);
		book.found(|data| {
			vec![Row::Account(Account {
				last_reconciled: Some("1801357200000".to_owned()),
				..data.accounts[&savings()].clone()
			})]
		});
		run(&mut book, "2027-02-06")
	};
	let new_york = ZoneOffset {
		from_ms: 0,
		seconds: -5 * 60 * 60,
	};
	assert_eq!(added(LocalTime::new(vec![new_york]).unwrap()), 1);
	assert_eq!(added(LocalTime::default()), 0);
}

/// INT-6.8 and INT-14.19.
#[test]
fn a_row_that_looks_like_the_interest_is_asked_about() {
	let found = |changed: fn(&mut Transaction)| {
		let mut book = bank(Posting::Auto);
		let mut like = row("like", "savings", "2027-02-02", 3_600);
		changed(&mut like);
		book.found(|_| vec![Row::Transaction(like.clone())]);
		let added = run(&mut book, "2027-02-03");
		(book, added)
	};
	let asks: [(&str, Changed); 5] = [
		("the first day of its window", |row| {
			row.date = day("2027-01-28")
		}),
		("a close amount", |_| {}),
		("its category", |row| {
			row.amount = cents(9_000);
			row.category = Some(CategoryId::new("pay"));
		}),
		("its words", |row| {
			row.amount = cents(9_000);
			row.imported_payee = Some("INTEREST PAID".to_owned());
		}),
		("the last day of its window", |row| {
			row.date = day("2027-02-07");
		}),
	];
	for (name, changed) in asks {
		let (book, added) = found(changed);
		assert_eq!(added, 0, "{name}");
		assert!(entries(&book)[0].maybe.is_some(), "{name}");
	}
	let books: [(&str, Changed); 7] = [
		("too long before", |row| row.date = day("2027-01-27")),
		("an amount that is far off", |row| row.amount = cents(9_000)),
		("money out", |row| row.amount = cents(-3_664)),
		("a transfer", |row| {
			row.payee = Some(veritas_domain::PayeeId::new("to-checking"));
		}),
		("a starting balance", |row| row.starting_balance = true),
		("a reconcile's adjustment", |row| {
			row.notes = Some("Reconciliation balance adjustment".to_owned());
		}),
		("too long after", |row| row.date = day("2027-02-08")),
	];
	for (name, changed) in books {
		let (_, added) = found(changed);
		assert_eq!(added, 1, "{name}");
	}

	let (mut book, _) = found(|_| {});
	let like = TransactionId::new("like");
	book.act(|data, today, _| interest::confirm(data, &savings(), day("2027-01-31"), &like, today))
		.unwrap();
	assert_eq!(january(&book), like);
	assert_eq!(book.row(&like).category, Some(CategoryId::new("pay")));
	assert_eq!(estimates(&book), 0);
}

/// INT-5.7: a January still waiting keeps its days.
#[test]
fn a_changed_interest_day_leaves_what_waits_and_undoes_in_one_step() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-02-10");
	let before = book.data().account_interest.clone();
	let moved = SavingsSettings {
		last_arrived: Some(day("2027-01-15")),
		rate: None,
		..settings(Posting::Ask)
	};
	save(&mut book, &moved).unwrap();
	book.today = day("2027-03-16");
	assert_eq!(
		days(&book),
		[("2027-01-16", "2027-02-15"), ("2027-02-16", "2027-03-15")]
			.map(|(start, end)| (start.to_owned(), end.to_owned()))
	);
	book.undo();
	assert_eq!(book.data().account_interest, before);

	let mut book = bank(Posting::Ask);
	book.today = day("2027-02-10");
	skip(&mut book, "2027-01-31");
	save(&mut book, &moved).unwrap();
	book.today = day("2027-03-16");
	assert_eq!(
		days(&book)[1..],
		[("2027-02-01", "2027-02-15"), ("2027-02-16", "2027-03-15")]
			.map(|(start, end)| (start.to_owned(), end.to_owned()))
	);
}

fn days(book: &Book) -> Vec<(String, String)> {
	entries(book)
		.iter()
		.map(|entry| (entry.start.to_string(), entry.end.to_string()))
		.collect()
}

/// INT-5.7, once January was added.
#[test]
fn a_new_interest_day_leaves_a_waiting_month_as_it_is() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-03-10");
	add(&mut book, "2027-01-31").unwrap();
	let moved = SavingsSettings {
		last_arrived: Some(day("2027-02-15")),
		rate: None,
		..settings(Posting::Ask)
	};
	save(&mut book, &moved).unwrap();
	assert_eq!(waiting(&book), [("2027-02-28".to_owned(), 3_321)]);
	book.today = day("2027-03-16");
	assert_eq!(waiting(&book)[1].0, "2027-03-15");
	assert_eq!(
		days(&book)[1..],
		[("2027-02-01", "2027-02-28"), ("2027-03-01", "2027-03-15")]
			.map(|(start, end)| (start.to_owned(), end.to_owned()))
	);
}

#[test]
fn an_earlier_start_counts_while_a_month_only_waits() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-02-10");
	save(&mut book, &settings(Posting::Auto)).unwrap();
	assert_eq!(waiting(&book).len(), 1);
	let earlier = SavingsSettings {
		last_arrived: Some(day("2026-11-10")),
		rate: None,
		..settings(Posting::Auto)
	};
	save(&mut book, &earlier).unwrap();
	assert_eq!(days(&book)[0].0, "2026-11-11");
	assert_eq!(run(&mut book, "2027-02-10"), 2);
}

#[test]
fn a_new_start_and_adding_by_itself_in_one_step_leave_nothing_waiting() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-02-10");
	let later = SavingsSettings {
		last_arrived: Some(day("2027-01-15")),
		rate: None,
		..settings(Posting::Auto)
	};
	save(&mut book, &later).unwrap();
	assert_eq!(run(&mut book, "2027-02-16"), 1);
	assert_eq!(
		days(&book),
		[("2027-01-16".to_owned(), "2027-02-15".to_owned())]
	);
}

#[test]
fn a_form_saved_as_it_opened_changes_nothing() {
	let mut book = bank(Posting::Ask);
	let on_the_28th = SavingsSettings {
		last_arrived: Some(day("2026-12-28")),
		..settings(Posting::Ask)
	};
	save(&mut book, &on_the_28th).unwrap();
	book.today = day("2027-04-10");
	add(&mut book, "2027-01-28").unwrap();
	add(&mut book, "2027-02-28").unwrap();
	let before = book.data().clone();
	let form = interest::savings_form(book.data(), &savings(), book.today).unwrap();
	assert_eq!(form.settings.last_arrived, Some(day("2027-02-28")));
	save(&mut book, &form.settings).unwrap();
	assert_eq!(*book.data(), before);
}

fn edit(book: &mut Book, row: &TransactionId, change: impl Fn(&mut transactions::Draft)) {
	book.act(|data, _, clock| {
		let mut draft = transactions::draft_of(data, row)?;
		change(&mut draft);
		transactions::edit(data, row, &draft, None, clock)
	})
	.unwrap();
}

fn split_in_two(draft: &mut transactions::Draft) {
	draft.splits = [3_000, 664]
		.map(|amount| transactions::Line {
			id: None,
			amount: cents(amount),
			payee: None,
			category: Some(CategoryId::new("pay")),
			notes: None,
		})
		.to_vec();
}

/// A month that came to nothing can still earn once a deposit is backdated.
#[test]
fn a_new_interest_day_keeps_a_month_that_came_to_nothing() {
	let mut book = Book::with("2027-01-01", |data| {
		put(data, row("start", "savings", "2027-02-01", 1_000_000));
	});
	save(&mut book, &settings(Posting::Ask)).unwrap();
	book.today = day("2027-03-10");
	add(&mut book, "2027-02-28").unwrap();
	let moved = SavingsSettings {
		last_arrived: Some(day("2027-03-05")),
		rate: None,
		..settings(Posting::Ask)
	};
	save(&mut book, &moved).unwrap();
	assert_eq!(waiting(&book)[0].0, "2027-03-05");
	book.found(|_| {
		vec![Row::Transaction(row(
			"late",
			"savings",
			"2027-01-10",
			500_000,
		))]
	});
	assert_eq!(waiting(&book)[0].0, "2027-01-31");
}

/// The bank can pay a month before it ends (INT-7.5).
#[test]
fn closing_never_counts_a_month_the_bank_already_paid() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-01-30");
	book.act(|_, _, _| {
		let paid = row("paid", "savings", "2027-01-29", 3_600);
		let period = veritas_domain::InterestPeriod {
			account: savings(),
			start: day("2027-01-01"),
			end: day("2027-01-31"),
			status: PeriodStatus::Booked,
			transaction: Some(paid.id.clone()),
			computed: None,
			holds: None,
			took_unpaid: None,
		};
		Ok(vec![
			Row::Transaction(paid),
			Row::InterestPeriod(period.into()),
		])
	})
	.unwrap();
	let last = interest::final_interest(book.data(), &savings(), cents(3_600), book.today, 1.0);
	assert!(last.is_err());
}

#[test]
fn a_split_row_is_the_persons_own() {
	let mut book = bank(Posting::Auto);
	run(&mut book, "2027-02-01");
	let row = january(&book);
	edit(&mut book, &row, split_in_two);
	assert_eq!(estimates(&book), 0);
	set_rate(&mut book, "2027-01-16", 4_000_000);
	assert_eq!(revised(&book), []);
	assert_eq!(waiting(&book), []);
}

#[test]
fn a_row_moved_to_another_account_is_skipped() {
	let mut book = bank(Posting::Auto);
	run(&mut book, "2027-02-01");
	let row = january(&book);
	let record = (savings(), day("2027-01-31"));
	let to = AccountId::new("checking");
	edit(&mut book, &row, |draft| draft.account = to.clone());
	let period = &book.data().interest_periods[&record];
	assert_eq!(period.status, PeriodStatus::Rejected);
	assert_eq!(waiting(&book), []);
	assert_eq!(run(&mut book, "2027-02-02"), 0);
}

#[test]
fn interest_is_never_filed_in_a_deleted_envelope() {
	let mut book = bank(Posting::Auto);
	book.act(|data, _, _| {
		let mut other = data.categories[&CategoryId::new("pay")].clone();
		other.id = CategoryId::new("other");
		other.name = "Interest".to_owned();
		let mapping = veritas_domain::CategoryMapping {
			from: other.id.clone(),
			to: other.id.clone(),
		};
		let mut gone = data.categories[&CategoryId::new("pay")].clone();
		gone.tombstone = true;
		Ok(vec![
			Row::Category(other),
			Row::CategoryMapping(mapping),
			Row::Category(gone),
		])
	})
	.unwrap();
	assert_eq!(run(&mut book, "2027-02-01"), 1);
	let filed = &book.data().transactions[&january(&book)].category;
	assert_eq!(*filed, Some(CategoryId::new("other")));

	book.act(|data, _, _| {
		let gone = data.categories.values().filter(|of| of.is_income).cloned();
		Ok(gone
			.map(|of| {
				Row::Category(veritas_domain::Category {
					tombstone: true,
					..of
				})
			})
			.collect())
	})
	.unwrap();
	assert_eq!(run(&mut book, "2027-03-01"), 0);
	assert_eq!(waiting(&book).len(), 1, "it waits for an envelope");
	assert!(add(&mut book, "2027-02-28").is_err());
}

/// The daily run's records outlive the undo of an earlier start (INT-6.9).
#[test]
fn an_earlier_start_undone_and_set_again_never_waits() {
	let mut book = bank(Posting::Auto);
	let earlier = SavingsSettings {
		last_arrived: Some(day("2026-11-10")),
		..settings(Posting::Auto)
	};
	save(&mut book, &earlier).unwrap();
	assert_eq!(run(&mut book, "2027-01-05"), 1);
	let booked = interest_rows(&book);
	assert_eq!(booked[0].0, "2026-12-10");
	book.undo();
	assert_eq!(waiting(&book).len(), 1, "only the interest is undone");
	book.undo();
	assert_eq!(waiting(&book), [], "nothing before January 1 is owed");
	save(&mut book, &earlier).unwrap();
	assert_eq!(run(&mut book, "2027-01-05"), 1);
	assert_eq!(interest_rows(&book), booked);
}

#[test]
fn off_keeps_every_row_and_on_again_leaves_the_gap() {
	let mut book = bank(Posting::Auto);
	run(&mut book, "2027-02-01");
	let off = SavingsSettings {
		active: false,
		..settings(Posting::Auto)
	};
	save(&mut book, &off).unwrap();
	assert_eq!(run(&mut book, "2027-05-01"), 0);
	assert_eq!(interest_rows(&book).len(), 1);
	book.today = day("2027-05-10");
	let again = SavingsSettings {
		last_arrived: None,
		rate: None,
		..settings(Posting::Auto)
	};
	save(&mut book, &again).unwrap();
	assert_eq!(run(&mut book, "2027-06-01"), 1);
	assert_eq!(interest_rows(&book).last().unwrap().0, "2027-05-31");
}

/// A month already added keeps its own days when interest is turned on again
/// with a date inside it, so no smaller figure is offered for it.
#[test]
fn on_again_inside_an_added_month_offers_nothing_for_it() {
	let mut book = bank(Posting::Auto);
	run(&mut book, "2027-02-01");
	let added = interest_rows(&book);
	let off = SavingsSettings {
		active: false,
		..settings(Posting::Auto)
	};
	save(&mut book, &off).unwrap();
	let again = SavingsSettings {
		last_arrived: Some(day("2027-01-15")),
		rate: None,
		..settings(Posting::Auto)
	};
	save(&mut book, &again).unwrap();
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	assert_eq!(interest.revised(&savings()).unwrap(), []);
	assert_eq!(interest_rows(&book), added);
}

/// INT-2.1.
#[test]
fn savings_earn_no_more_than_100_percent() {
	let mut book = bank(Posting::Ask);
	set_rate(&mut book, "2027-02-01", 100_000_000);
	let entry = |rate_e8| RateEntry {
		from: Some(day("2027-02-01")),
		rate_e8,
		basis: RateBasis::Nominal,
		waives_unpaid: false,
	};
	let refused = "Enter a rate from 0% to 100%.";
	let set = interest::set_rate(book.data(), &savings(), &entry(101_000_000), book.today);
	assert_eq!(set.unwrap_err().to_string(), refused);
	let from = Some(day("2027-02-01"));
	let edited = interest::replace_rate(
		book.data(),
		&savings(),
		from,
		&entry(101_000_000),
		book.today,
	);
	assert_eq!(edited.unwrap_err().to_string(), refused);
	let typed = SavingsSettings {
		rate: Some((101_000_000, RateBasis::Apy)),
		..settings(Posting::Ask)
	};
	assert_eq!(save(&mut book, &typed).unwrap_err().to_string(), refused);
}

#[test]
fn the_only_rate_deleted_turns_it_off() {
	let mut book = bank(Posting::Ask);
	set_rate(&mut book, "2027-02-01", 5_000_000);
	let delete = |book: &mut Book, from| {
		book.act(move |data, _, _| interest::delete_rate(data, &savings(), from))
			.unwrap();
	};
	delete(&mut book, None);
	assert!(book.data().tracked_interest(&savings()).is_some());
	delete(&mut book, Some(day("2027-02-01")));
	assert!(book.data().tracked_interest(&savings()).is_none());
	assert_eq!(book.data().account_rates.len(), 0);
	book.undo();
	assert!(book.data().tracked_interest(&savings()).is_some());
}

#[test]
fn what_setup_works_out_from_the_day_interest_last_arrived() {
	for (arrived, today, interest_day, from) in [
		(Some("2027-01-15"), "2027-02-10", 15, "2027-01-16"),
		(Some("2027-01-31"), "2027-02-10", 31, "2027-02-01"),
		(Some("2027-01-29"), "2027-02-10", 31, "2027-01-30"),
		(Some("2027-02-28"), "2027-03-10", 31, "2027-03-01"),
		(None, "2027-02-10", 31, "2027-02-01"),
		(None, "2027-02-01", 31, "2027-02-01"),
	] {
		let mut book = Book::with(today, |data| {
			put(data, row("start", "savings", "2026-01-01", 1_000_000));
		});
		let wanted = SavingsSettings {
			last_arrived: arrived.map(day),
			..settings(Posting::Ask)
		};
		save(&mut book, &wanted).unwrap();
		let found = &book.data().account_interest[&savings()];
		assert_eq!(found.interest_day, interest_day, "{arrived:?}");
		assert_eq!(found.accrue_from, day(from), "{arrived:?}");
	}
}

#[test]
fn setup_refuses_what_cant_earn_interest() {
	let mut book = bank(Posting::Ask);
	let mut spending = settings(Posting::Ask);
	spending.category = Some(CategoryId::new("bills"));
	assert!(save(&mut book, &spending).is_err());
	let loan = AccountId::new("loan");
	book.found(|_| vec![Row::Transaction(row("lent", "loan", "2026-01-01", -500))]);
	let refused = book
		.act(|data, today, _| interest::save_savings(data, &loan, &settings(Posting::Ask), today));
	assert!(refused.is_err());
	let owing = AccountId::new("untyped");
	book.found(|data| {
		let mut account = data.accounts[&AccountId::new("checking")].clone();
		account.id = owing.clone();
		let owes = |id: &str, amount| row(id, "untyped", "2026-12-01", amount);
		vec![
			Row::Account(account),
			Row::Transaction(owes("spent", -50_000)),
		]
	});
	let home = |book: &Book| interest::interest_home(book.data(), &owing, book.today).unwrap();
	assert_eq!(home(&book), InterestHome::None, "it's listed under Credit");
	let refused = book
		.act(|data, today, _| interest::save_savings(data, &owing, &settings(Posting::Ask), today));
	assert!(refused.unwrap_err().to_string().contains("under Credit"));
	let ahead = SavingsSettings {
		last_arrived: Some(day("2027-01-02")),
		..settings(Posting::Ask)
	};
	assert!(save(&mut book, &ahead).is_err());
	assert!(matches!(
		book.data().account_interest[&savings()].kind,
		InterestKind::Savings { .. }
	));
}

#[test]
fn savings_are_the_rated_accounts_that_owe_nothing_today() {
	let mut book = bank(Posting::Auto);
	book.found(|data| {
		let checking = &data.accounts[&AccountId::new("checking")];
		let mut rows = Vec::new();
		for (id, today, tomorrow) in [("holds", 50_000, -90_000), ("owes", -50_000, 90_000)] {
			let account = AccountId::new(id);
			rows.push(Row::Account(Account {
				id: account.clone(),
				name: id.to_owned(),
				..checking.clone()
			}));
			rows.push(Row::AccountRate(AccountRateRow {
				account: account.clone(),
				from: None,
				value: Some(AccountRate {
					account: account.clone(),
					from: None,
					rate_e8: 4_000_000,
					basis: RateBasis::Apy,
					waives_unpaid: false,
				}),
			}));
			let turned_off = AccountInterest {
				account,
				active: false,
				..data.account_interest[&savings()].clone()
			};
			rows.push(Row::AccountInterest(turned_off.into()));
			rows.push(Row::Transaction(row(
				&format!("{id} 1"),
				id,
				"2027-01-01",
				today,
			)));
			rows.push(Row::Transaction(row(
				&format!("{id} 2"),
				id,
				"2027-03-02",
				tomorrow,
			)));
		}
		rows
	});
	book.today = day("2027-03-01");
	let listed = interest::savings_postings(book.data(), book.today).unwrap();
	assert_eq!(
		listed,
		[
			(AccountId::new("holds"), Posting::Auto),
			(savings(), Posting::Auto)
		]
	);
}

#[test]
fn a_row_typed_by_hand_can_be_marked() {
	let mut book = bank(Posting::Ask);
	book.found(|_| {
		vec![
			Row::Transaction(row("old", "savings", "2026-11-30", 3_500)),
			Row::Transaction(row("january", "savings", "2027-02-01", 3_671)),
			Row::Transaction(row("odd", "savings", "2027-02-15", 3_671)),
		]
	});
	book.today = day("2027-02-20");
	let mark = |book: &mut Book, id: &str| {
		let id = TransactionId::new(id);
		book.act(|data, today, _| interest::mark(data, &id, today))
	};
	mark(&mut book, "old").unwrap();
	mark(&mut book, "january").unwrap();
	assert_eq!(waiting(&book), []);
	assert!(mark(&mut book, "january").is_err(), "it already is");
	assert!(mark(&mut book, "odd").is_err());
	let old = &book.data().interest_periods[&(savings(), day("2026-11-30"))];
	assert_eq!(old.start, day("2026-11-01"));
}

/// INT-5.7: a record from before tracking began never moves its start back.
#[test]
fn a_new_frequency_offers_nothing_from_before_tracking() {
	let mut book = bank(Posting::Ask);
	book.act(|_, _, _| {
		let old = row("old", "savings", "2026-11-30", 900);
		Ok(vec![Row::Transaction(old)])
	})
	.unwrap();
	book.act(|data, today, _| interest::mark(data, &TransactionId::new("old"), today))
		.unwrap();
	let quarterly = SavingsSettings {
		last_arrived: None,
		paid_every: PaidEvery::Quarter,
		..settings(Posting::Ask)
	};
	save(&mut book, &quarterly).unwrap();
	book.today = day("2027-04-01");
	let days: Vec<_> = entries(&book)
		.iter()
		.map(|entry| (entry.start, entry.end))
		.collect();
	assert_eq!(
		days,
		[
			(day("2026-11-01"), day("2026-11-30")),
			(day("2027-01-01"), day("2027-03-31")),
		]
	);
}

#[test]
fn the_banks_last_interest_has_a_record_too() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-02-10");
	let last = |book: &mut Book| {
		book.act(|data, today, clock| {
			interest::final_interest(data, &savings(), cents(1_200), today, clock)
		})
	};
	assert!(last(&mut book).is_err(), "January is answered first");
	add(&mut book, "2027-01-31").unwrap();
	last(&mut book).unwrap();
	let end = &book.data().interest_periods[&(savings(), day("2027-02-10"))];
	assert_eq!(end.start, day("2027-02-01"));
}

/// INT-6.11.
#[test]
fn an_account_with_interest_takes_no_value() {
	let mut book = bank(Posting::Ask);
	book.today = day("2027-01-20");
	book.act(|data, _, _| {
		let mut account = data.accounts[&savings()].clone();
		account.off_budget = true;
		Ok(vec![Row::Account(account)])
	})
	.unwrap();
	let entry = ValueEntry {
		account: savings(),
		date: day("2027-01-20"),
		value: cents(1_000_500),
		note: None,
		source: ValuationSource::Manual,
	};
	let refused = |book: &Book| {
		let value = valuations::set_value(book.data(), &entry, book.today, 1);
		let cadence = valuations::set_cadence(book.data(), &savings(), ValuationCadence::Quarterly);
		(value.err(), cadence.err())
	};
	let words = CoreError::Invalid(interest::words::TRACKED.to_owned()).to_string();
	let (value, cadence) = refused(&book);
	assert_eq!(value.unwrap().to_string(), words);
	assert_eq!(cadence.unwrap().to_string(), words);
	assert!(!veritas_domain::eligible(book.data(), &savings(), book.today).unwrap());

	save(
		&mut book,
		&SavingsSettings {
			active: false,
			..settings(Posting::Ask)
		},
	)
	.unwrap();
	assert!(matches!(refused(&book), (None, None)));
	book.act(|data, today, _| valuations::set_value(data, &entry, today, 1))
		.unwrap();
	let again = save(&mut book, &settings(Posting::Ask)).unwrap_err();
	assert_eq!(
		again.to_string(),
		CoreError::Invalid(interest::words::VALUED.to_owned()).to_string()
	);
}
