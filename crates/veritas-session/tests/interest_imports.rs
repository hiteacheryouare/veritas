//! docs/finance/interest.md INT-7: the bank's own interest line meets ours,
//! and one period never has both.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

#[path = "support/book.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod book;
#[path = "support/debt.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod debt;
mod support;

use book::{Book, add_loan, cents, day};
use veritas_domain::{
	AccountId, AccountInterest, AccountLabel, AccountMeta, AccountRate, AddedInterest, BudgetData,
	CategoryId, CoreError, InterestKind, InterestSpan, LoanMethod, PaidEvery, PeriodStatus,
	Posting, RateBasis, Row, SavingsCompounding, SpanReason, SplitRole, Transaction, TransactionId,
	UnpaidFigure,
};
use veritas_providers::{ImportOptions, InterestFigure, MatchedFrom, RowAction, RowStatus};
use veritas_rules::{InterestBook, LinkedRows};
use veritas_session::import::{Choice, Preview, Source, TransactionImport, preview};
use veritas_session::interest::{self, SavingsSettings};
use veritas_session::transactions;

const SAVINGS: &str = "savings";

fn id(text: &str) -> AccountId {
	AccountId::new(text)
}

fn bank(posting: Posting) -> Book {
	let mut book = Book::with("2027-01-01", |data| {
		let start = TransactionId::new("start");
		let row = Transaction {
			id: start.clone(),
			account: id(SAVINGS),
			date: day("2026-01-01"),
			amount: cents(1_000_000),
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
		};
		data.transactions.insert(start, row);
	});
	let settings = SavingsSettings {
		active: true,
		posting,
		paid_every: PaidEvery::Month,
		compounding: SavingsCompounding::Daily,
		last_arrived: Some(day("2026-12-31")),
		category: Some(CategoryId::new("pay")),
		rate: Some((4_400_000, RateBasis::Apy)),
	};
	book.act(|data, today, _| interest::save_savings(data, &id(SAVINGS), &settings, today))
		.unwrap();
	run(&mut book, "2027-02-01");
	book
}

fn run(book: &mut Book, today: &str) {
	book.today = day(today);
	let daily = interest::daily(book.data(), book.today, 1.0).unwrap();
	book.found(|_| daily.held.clone());
	if !daily.added.is_empty() {
		book.act(|_, _, _| Ok(daily.booked.clone())).unwrap();
	}
}

/// `kind`, date, amount and name of each row.
fn file(rows: &[(&str, &str, &str, &str)]) -> Vec<u8> {
	let body: String = rows
		.iter()
		.map(|(kind, date, amount, name)| {
			let posted = date.replace('-', "");
			format!(
				"<STMTTRN><TRNTYPE>{kind}<DTPOSTED>{posted}<TRNAMT>{amount}<FITID>{posted}{amount}{name}<NAME>{name}</STMTTRN>\n"
			)
		})
		.collect();
	format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nSECURITY:NONE\nENCODING:USASCII\nCHARSET:1252\nCOMPRESSION:NONE\nOLDFILEUID:NONE\nNEWFILEUID:NONE\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>SAVINGS</BANKACCTFROM><BANKTRANLIST>\n{body}</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n"
	)
	.into_bytes()
}

fn look(book: &Book, account: &str, bytes: &[u8]) -> Preview {
	let source = Source {
		bytes,
		file_name: "bank.ofx",
	};
	preview(
		book.data(),
		source,
		&id(account),
		0,
		&ImportOptions::default(),
		book.today,
	)
	.unwrap()
}

fn status(book: &Book, account: &str, bytes: &[u8]) -> RowStatus {
	look(book, account, bytes).review.rows[0].status.clone()
}

fn bring(
	book: &mut Book,
	account: &str,
	bytes: &[u8],
	choices: &[(usize, RowAction)],
) -> Result<(), CoreError> {
	let choices = choices.iter().map(|(row, action)| Choice {
		row: *row,
		action: *action,
		existing: None,
		toward: None,
	});
	book.import(&TransactionImport {
		bytes: bytes.to_vec(),
		file_name: "bank.ofx".to_owned(),
		account: id(account),
		statement: 0,
		options: ImportOptions::default(),
		choices: choices.collect(),
		mark_cleared: false,
		confirm_currency: true,
		today: book.today,
		now_ms: 5.0,
		batch: "b".to_owned(),
		value: None,
		cancel: veritas_session::CancelToken::default(),
	})
}

/// Every live row after the starting balance: date, amount, category, cleared.
fn rows(book: &Book, account: &str) -> Vec<(String, i64, Option<String>, bool)> {
	let mut found: Vec<_> = book
		.data()
		.transactions
		.values()
		.filter(|row| !row.tombstone && row.account == id(account) && row.id.as_str() != "start")
		.map(|row| {
			(
				row.date.to_string(),
				row.amount.minor(),
				row.category.as_ref().map(ToString::to_string),
				row.cleared,
			)
		})
		.collect();
	found.sort();
	found
}

fn income(date: &str, amount: i64, cleared: bool) -> (String, i64, Option<String>, bool) {
	(date.to_owned(), amount, Some("pay".to_owned()), cleared)
}

fn waiting(book: &Book) -> Vec<i64> {
	let linked = LinkedRows::new(book.data());
	let interest = InterestBook::new(&linked, book.today).unwrap();
	let waiting = interest.waiting(&id(SAVINGS)).unwrap();
	waiting.iter().map(|entry| entry.amount.minor()).collect()
}

fn booked(book: &Book) -> TransactionId {
	let period = book.data().interest_periods.values().next().unwrap();
	book.data().interest_row(period).unwrap().id.clone()
}

#[test]
fn the_banks_figure_takes_the_place_of_our_estimate() {
	let mut book = bank(Posting::Auto);
	assert_eq!(rows(&book, SAVINGS), [income("2027-01-31", 3664, false)]);
	let file = file(&[("INT", "2027-02-01", "36.71", "FIRST BANK")]);
	assert!(matches!(
		status(&book, SAVINGS, &file),
		RowStatus::Interest(row) if !row.asks && matches!(row.now, InterestFigure::Estimate(_))
	));
	bring(&mut book, SAVINGS, &file, &[]).unwrap();
	assert_eq!(rows(&book, SAVINGS), [income("2027-02-01", 3671, true)]);
	assert_eq!(book.data().estimated_interest().len(), 0);
	let period = book.data().interest_periods.values().next().unwrap();
	assert_eq!(period.computed, Some(cents(3664)));
	assert!(look(&book, SAVINGS, &file).already_imported().is_some());

	book.undo();
	assert_eq!(rows(&book, SAVINGS), [income("2027-01-31", 3664, false)]);
}

#[test]
fn our_figure_can_be_kept_or_both_added() {
	let file = file(&[("INT", "2027-01-31", "36.71", "Interest paid")]);
	let mut kept = bank(Posting::Auto);
	bring(&mut kept, SAVINGS, &file, &[(0, RowAction::Attach)]).unwrap();
	assert_eq!(rows(&kept, SAVINGS), [income("2027-01-31", 3664, true)]);
	let period = kept.data().interest_periods.values().next().unwrap();
	assert_eq!(period.computed, None);

	let mut both = bank(Posting::Auto);
	bring(&mut both, SAVINGS, &file, &[(0, RowAction::Add)]).unwrap();
	assert_eq!(rows(&both, SAVINGS).len(), 2);
}

#[test]
fn a_figure_the_person_entered_stays_unless_they_take_the_banks() {
	let entered = |date: &str| {
		let mut book = bank(Posting::Ask);
		let date = day(date);
		book.act(|data, today, clock| {
			let end = day("2027-01-31");
			interest::add_own(data, &id(SAVINGS), end, date, cents(3671), today, clock)
				.map(|answer| answer.rows)
		})
		.unwrap();
		book
	};
	let same = file(&[("INT", "2027-01-31", "36.71", "FIRST BANK")]);
	let other = file(&[("INT", "2027-01-31", "36.64", "FIRST BANK")]);
	for file in [&same, &other] {
		let mut book = entered("2027-01-31");
		bring(&mut book, SAVINGS, file, &[]).unwrap();
		assert_eq!(rows(&book, SAVINGS), [income("2027-01-31", 3671, true)]);
	}
	let mut book = entered("2027-01-31");
	bring(&mut book, SAVINGS, &other, &[(0, RowAction::AsInterest)]).unwrap();
	assert_eq!(rows(&book, SAVINGS), [income("2027-01-31", 3664, true)]);

	let mut moved = entered("2027-01-10");
	let early = file(&[("INT", "2027-01-12", "36.64", "FIRST BANK")]);
	bring(&mut moved, SAVINGS, &early, &[]).unwrap();
	assert_eq!(rows(&moved, SAVINGS), [income("2027-01-10", 3671, true)]);
}

#[test]
fn a_reconciled_figure_is_only_linked() {
	let mut book = bank(Posting::Auto);
	let row = booked(&book);
	book.act(|data, _, _| {
		let row = Transaction {
			cleared: true,
			reconciled: true,
			..data.transactions[&row].clone()
		};
		Ok(vec![veritas_domain::Row::Transaction(row)])
	})
	.unwrap();
	let file = file(&[("INT", "2027-01-31", "36.71", "FIRST BANK")]);
	assert!(bring(&mut book, SAVINGS, &file, &[(0, RowAction::AsInterest)]).is_err());
	bring(&mut book, SAVINGS, &file, &[]).unwrap();
	assert_eq!(rows(&book, SAVINGS), [income("2027-01-31", 3664, true)]);
}

#[test]
fn a_split_figure_is_only_linked() {
	let mut book = bank(Posting::Auto);
	let row = booked(&book);
	book.act(|data, _, clock| {
		let mut draft = transactions::draft_of(data, &row)?;
		draft.splits = [3_000, 664]
			.map(|amount| transactions::Line {
				id: None,
				amount: cents(amount),
				payee: None,
				category: Some(CategoryId::new("pay")),
				notes: None,
			})
			.to_vec();
		transactions::edit(data, &row, &draft, None, clock)
	})
	.unwrap();
	let file = file(&[("INT", "2027-02-01", "36.71", "FIRST BANK")]);
	assert!(bring(&mut book, SAVINGS, &file, &[(0, RowAction::AsInterest)]).is_err());
	bring(&mut book, SAVINGS, &file, &[]).unwrap();
	let kept = &book.data().transactions[&row];
	assert_eq!((kept.amount, kept.date), (cents(3_664), day("2027-01-31")));
}

#[test]
fn a_month_still_waiting_skipped_or_not_over_takes_the_banks_row() {
	let line = file(&[("INT", "2027-01-31", "36.71", "FIRST BANK")]);
	let mut book = bank(Posting::Ask);
	assert_eq!(waiting(&book), [3664]);
	bring(&mut book, SAVINGS, &line, &[]).unwrap();
	assert_eq!(rows(&book, SAVINGS), [income("2027-01-31", 3671, false)]);
	assert_eq!(waiting(&book), [0i64; 0]);

	let mut skipped = bank(Posting::Ask);
	skipped
		.act(|data, today, _| interest::skip(data, &id(SAVINGS), day("2027-01-31"), today))
		.unwrap();
	bring(&mut skipped, SAVINGS, &line, &[]).unwrap();
	let period = skipped.data().interest_periods.values().next().unwrap();
	assert_eq!(period.status, PeriodStatus::Booked);

	let mut early = bank(Posting::Auto);
	early.today = day("2027-02-26");
	let february = file(&[("INT", "2027-02-26", "33.21", "FIRST BANK")]);
	bring(&mut early, SAVINGS, &february, &[]).unwrap();
	run(&mut early, "2027-03-02");
	assert_eq!(
		rows(&early, SAVINGS),
		[
			income("2027-01-31", 3664, false),
			income("2027-02-26", 3321, false)
		]
	);
}

#[test]
fn a_row_with_only_a_close_amount_waits_for_an_answer() {
	let file = file(&[("CREDIT", "2027-01-31", "36.90", "Refund")]);
	let mut book = bank(Posting::Auto);
	assert!(status(&book, SAVINGS, &file).asks());
	let refused = bring(&mut book, SAVINGS, &file, &[]).unwrap_err();
	assert_eq!(refused.to_string(), interest::words::ANSWER_FIRST);
	bring(&mut book, SAVINGS, &file, &[(0, RowAction::AsInterest)]).unwrap();
	assert_eq!(rows(&book, SAVINGS), [income("2027-01-31", 3690, true)]);

	let mut book = bank(Posting::Auto);
	let deposit = self::file(&[("CREDIT", "2027-01-31", "250.00", "Refund")]);
	assert_eq!(status(&book, SAVINGS, &deposit), RowStatus::New);
	bring(&mut book, SAVINGS, &deposit, &[]).unwrap();
	assert_eq!(rows(&book, SAVINGS).len(), 2);
}

#[test]
fn a_second_interest_line_is_added_beside_the_first() {
	let mut book = bank(Posting::Auto);
	let file = file(&[
		("INT", "2027-01-31", "36.71", "FIRST BANK"),
		("INT", "2027-02-02", "5.00", "Bonus interest"),
	]);
	let shown = look(&book, SAVINGS, &file);
	assert!(matches!(
		&shown.review.rows[1].status,
		RowStatus::Interest(row) if row.now == InterestFigure::Banks(None)
	));
	bring(&mut book, SAVINGS, &file, &[]).unwrap();
	let amounts: Vec<i64> = rows(&book, SAVINGS).iter().map(|row| row.1).collect();
	assert_eq!(amounts, [3671, 500]);

	let later = self::file(&[("INT", "2027-02-03", "1.00", "Interest correction")]);
	assert!(matches!(
		status(&book, SAVINGS, &later),
		RowStatus::Interest(row) if matches!(row.now, InterestFigure::Banks(Some(_)))
	));
}

/// The -99.00 on the 25th puts January 31 inside the second file's dates.
#[test]
fn imp_e23_interest_another_file_brought_is_matched_and_counted_once() {
	let mut book = bank(Posting::Auto);
	let first = "!Type:Bank\nD01/31/2027\nT36.71\nPInterest paid\n^\n";
	let command = TransactionImport {
		bytes: first.as_bytes().to_vec(),
		file_name: "bank.qif".to_owned(),
		account: id(SAVINGS),
		statement: 0,
		options: ImportOptions::default(),
		choices: Vec::new(),
		mark_cleared: false,
		confirm_currency: true,
		today: book.today,
		now_ms: 5.0,
		batch: "qif".to_owned(),
		value: None,
		cancel: veritas_session::CancelToken::default(),
	};
	book.import(&command).unwrap();
	assert_eq!(rows(&book, SAVINGS), [income("2027-01-31", 3671, true)]);

	let second = file(&[
		("DEBIT", "2027-01-25", "-99.00", "Shop"),
		("INT", "2027-01-31", "36.71", "FIRST BANK"),
		("CREDIT", "2027-02-01", "50.00", "Refund"),
	]);
	let shown = look(&book, SAVINGS, &second);
	assert!(
		matches!(
			shown.review.rows[1].status,
			RowStatus::Matched {
				from: MatchedFrom::Imported {
					in_file_dates: true
				},
				..
			}
		),
		"{:?}",
		shown.review.rows[1].status
	);
	bring(&mut book, SAVINGS, &second, &[]).unwrap();
	let amounts: Vec<i64> = rows(&book, SAVINGS).iter().map(|row| row.1).collect();
	assert_eq!(amounts, [-9_900, 3_671, 5_000]);
}

#[test]
fn a_name_matched_before_is_known_the_next_month() {
	let mut book = bank(Posting::Auto);
	let first = file(&[("CREDIT", "2027-01-31", "36.80", "FB CREDIT 01")]);
	bring(&mut book, SAVINGS, &first, &[(0, RowAction::AsInterest)]).unwrap();
	run(&mut book, "2027-03-01");
	let next = file(&[("CREDIT", "2027-02-28", "33.00", "FB CREDIT 01")]);
	assert!(!status(&book, SAVINGS, &next).asks());
	bring(&mut book, SAVINGS, &next, &[]).unwrap();
	assert_eq!(rows(&book, SAVINGS).len(), 2);
}

fn loan(spans: &[(&str, Option<&str>)]) -> Book {
	Book::with("2027-04-01", |data: &mut BudgetData| {
		let meta = AccountMeta {
			label: Some(AccountLabel::StudentLoan.code().to_owned()),
			..AccountMeta::default()
		};
		add_loan(
			data,
			"loan",
			1_200_000,
			book::Lent {
				meta,
				rate_bps: None,
			},
		);
		let rate = AccountRate::first(id("loan"), 6_800_000);
		data.account_rates.insert(rate.key(), rate);
		data.account_interest.insert(
			id("loan"),
			AccountInterest {
				account: id("loan"),
				active: true,
				kind: InterestKind::Loan {
					method: LoanMethod::Daily36525,
					added: AddedInterest::Simple,
				},
				interest_day: 31,
				accrue_from: day("2027-01-01"),
				periods_from: day("2027-01-01"),
				unpaid_asked_on: None,
				rate_check_months: None,
				rate_confirmed_on: None,
				remind_on: None,
				known_balance: None,
				earlier_balance: None,
				last_paid: None,
				first_due: None,
				included_through: None,
				set_up_paid: None,
			},
		);
		for (from, until) in spans {
			let span = InterestSpan {
				account: id("loan"),
				from: day(from),
				until: until.map(day),
				capitalizes_on: None,
				reason: SpanReason::NotPaying,
				asked_paying: false,
			};
			data.interest_spans
				.insert((span.account.clone(), span.from), span);
		}
	})
}

#[test]
fn a_loan_being_paid_leaves_the_lenders_interest_out() {
	let mut book = loan(&[]);
	let file = file(&[
		("INT", "2027-01-31", "-69.26", "Interest charged"),
		("DEBIT", "2027-02-02", "-20.00", "Letter fee"),
	]);
	assert_eq!(status(&book, "loan", &file), RowStatus::InterestInPayments);
	let before = rows(&book, "loan").len();
	bring(&mut book, "loan", &file, &[]).unwrap();
	assert_eq!(rows(&book, "loan").len(), before + 1);
}

#[test]
fn a_loan_nobody_pays_takes_the_lenders_interest_once() {
	let mut book = loan(&[("2027-01-01", None)]);
	let file = file(&[
		("INT", "2027-01-31", "-69.30", "Interest charged"),
		("INT", "2027-02-28", "-62.60", "Interest charged"),
	]);
	bring(&mut book, "loan", &file, &[]).unwrap();
	run(&mut book, "2027-04-01");
	let amounts: Vec<i64> = book
		.data()
		.interest_periods
		.values()
		.filter_map(|period| book.data().interest_row(period))
		.map(|row| row.amount.minor())
		.collect();
	assert_eq!(amounts, [-6930, -6260, -6926]);
}

#[test]
fn a_typed_row_nobody_marked_is_matched_as_before() {
	let mut book = bank(Posting::Ask);
	book.act(|data, _, clock| {
		let draft = transactions::Draft {
			id: None,
			account: id(SAVINGS),
			date: day("2027-01-31"),
			amount: cents(3671),
			payee: None,
			category: Some(CategoryId::new("pay")),
			notes: None,
			cleared: false,
			splits: Vec::new(),
		};
		let rules = veritas_rules::RuleBook::new(data);
		transactions::add(data, &draft, &rules, clock).map(|planned| planned.rows)
	})
	.unwrap();
	let file = file(&[("INT", "2027-01-31", "36.71", "FIRST BANK")]);
	assert!(matches!(
		status(&book, SAVINGS, &file),
		RowStatus::Matched { .. }
	));
}

/// INT-7 for unpaid interest the person typed: a file's line can be its entry.
mod typed_unpaid {
	use super::*;

	const DEBT: &str = "debt";
	const LINE: (&str, &str, &str, &str) = ("INT", "2026-12-17", "-9.45", "FIRST BANK");

	/// 940 of the 9000 typed for December 16 is an entry of its own.
	fn base() -> Book {
		let mut book = debt::partly_paid("2027-01-05");
		debt::says_unpaid(&mut book, 9_000);
		assert_eq!(debt::typed(&book), [("2026-12-16".to_owned(), -940)]);
		book
	}

	/// The same with that entry waiting.
	fn waits() -> Book {
		let mut book = base();
		let stored = figure(&book);
		let row = book.data().unpaid_row(&stored).unwrap().clone();
		let held = UnpaidFigure {
			status: PeriodStatus::Held,
			transaction: None,
			computed: None,
			..stored
		};
		book.act(|_, _, _| {
			Ok(vec![
				Row::Transaction(Transaction {
					tombstone: true,
					..row.clone()
				}),
				Row::UnpaidFigure(held.clone().into()),
			])
		})
		.unwrap();
		assert_eq!(debt::waiting(&book), [("2026-12-16".to_owned(), -940)]);
		book
	}

	fn figure(book: &Book) -> UnpaidFigure {
		book.data().unpaid_of(&debt::loan())[0].clone()
	}

	fn change_row(book: &mut Book, change: impl Fn(&mut Transaction)) {
		let mut row = book.data().unpaid_row(&figure(book)).unwrap().clone();
		change(&mut row);
		book.act(|_, _, _| Ok(vec![Row::Transaction(row.clone())]))
			.unwrap();
	}

	fn found(book: &Book, bytes: &[u8]) -> InterestFigure {
		match status(book, DEBT, bytes) {
			RowStatus::Interest(row) => {
				assert_eq!(row.unpaid, Some(figure(book).id));
				assert_eq!((row.start, row.end), (day("2026-12-16"), day("2026-12-16")));
				row.now
			}
			other => panic!("{other:?}"),
		}
	}

	#[test]
	fn the_lenders_line_takes_the_place_of_our_estimate() {
		let file = file(&[LINE]);
		let mut book = base();
		let before = debt::added(&book);
		assert!(matches!(found(&book, &file), InterestFigure::Estimate(_)));
		bring(&mut book, DEBT, &file, &[]).unwrap();
		assert_eq!(debt::typed(&book), [("2026-12-17".to_owned(), -945)]);
		assert_eq!(debt::added(&book).len(), before.len());
		assert_eq!(debt::offers(&book), []);
		assert!(look(&book, DEBT, &file).already_imported().is_some());
		book.undo();
		assert_eq!(debt::added(&book), before);
	}

	#[test]
	fn our_entry_can_be_kept_or_both_added() {
		let file = file(&[LINE]);
		let mut kept = base();
		bring(&mut kept, DEBT, &file, &[(0, RowAction::Attach)]).unwrap();
		assert_eq!(debt::typed(&kept), [("2026-12-16".to_owned(), -940)]);
		assert_eq!(figure(&kept).computed, None);

		let mut both = base();
		let owed = debt::owed(&both);
		bring(&mut both, DEBT, &file, &[(0, RowAction::Add)]).unwrap();
		assert_eq!(debt::typed(&both), [("2026-12-16".to_owned(), -940)]);
		assert_eq!(debt::owed(&both), owed + 945);
	}

	#[test]
	fn an_entry_the_person_answered_is_only_linked() {
		let file = file(&[LINE]);
		let mut own = base();
		change_row(&mut own, |row| row.amount = cents(-900));
		assert!(matches!(
			found(&own, &file),
			InterestFigure::Own { same: false, .. }
		));
		bring(&mut own, DEBT, &file, &[]).unwrap();
		assert_eq!(debt::typed(&own), [("2026-12-16".to_owned(), -900)]);

		let mut locked = base();
		change_row(&mut locked, |row| {
			(row.cleared, row.reconciled) = (true, true);
		});
		assert!(matches!(found(&locked, &file), InterestFigure::Locked(_)));
		assert!(bring(&mut locked, DEBT, &file, &[(0, RowAction::AsInterest)]).is_err());
		bring(&mut locked, DEBT, &file, &[]).unwrap();
		assert_eq!(debt::typed(&locked), [("2026-12-16".to_owned(), -940)]);
	}

	#[test]
	fn an_entry_that_waits_takes_the_lenders_line() {
		let file = file(&[LINE]);
		let mut book = waits();
		let owed = debt::owed(&book);
		assert_eq!(found(&book, &file), InterestFigure::Missing);
		bring(&mut book, DEBT, &file, &[]).unwrap();
		assert_eq!(debt::typed(&book), [("2026-12-17".to_owned(), -945)]);
		assert_eq!(
			(debt::owed(&book), debt::waiting(&book)),
			(owed + 945, vec![])
		);
		let now = figure(&book);
		assert_eq!((now.status, now.computed), (PeriodStatus::Booked, None));
	}

	/// Two lines, one for each of the entries near them.
	#[test]
	fn a_line_goes_to_the_entry_it_fits() {
		let file = file(&[LINE, ("INT", "2026-12-31", "-69.31", "FIRST BANK")]);
		let mut book = base();
		bring(&mut book, DEBT, &file, &[]).unwrap();
		let rows: Vec<_> = debt::added(&book).into_iter().map(|row| row.1).collect();
		assert_eq!(rows, [-6_707, -945, -6_931]);
	}
}
