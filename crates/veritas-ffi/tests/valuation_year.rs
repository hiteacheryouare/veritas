#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! A person's year with a brokerage and a house (docs/finance/valuations.md),
//! driven through the exported API the way Swift drives it. Every figure is
//! checked to the cent against numbers worked out by hand in the comments:
//! the balance sheet and its caption, month-end net worth, the owner's
//! equity statement, the forecast and Wrapped. Then every valuation command
//! is undone and redone, and OFX statements with awkward dates, currencies
//! and rounding are read.

use std::collections::BTreeMap;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	AccountValue, CancelToken, Change, Command, EntityKind, FfiError, Month, NewAccount,
	NewAccountKind, Session, TransactionDraft, ValueCadence, ValueSource,
};

const TODAY: &str = "2098-12-31";
/// Accounts made with a starting balance open before the year begins.
const YEARS_EVE: &str = "2097-12-31";

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(PathBuf);

impl Scratch {
	fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-valuation-year-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn perform(session: &Session, command: Command) -> Change {
	session.perform(command).unwrap()
}

fn refused(session: &Session, command: Command) -> String {
	match session.perform(command) {
		Err(FfiError::Invalid { message }) => message,
		other => panic!("expected a refusal, got {other:?}"),
	}
}

fn created(change: &Change, kind: EntityKind) -> String {
	change
		.entities
		.iter()
		.find(|e| e.kind == kind && e.id.is_some())
		.and_then(|e| e.id.clone())
		.unwrap()
}

fn new_account(session: &Session, name: &str, kind: NewAccountKind, opening: i64) -> String {
	let change = perform(
		session,
		Command::CreateAccount {
			account: NewAccount {
				name: name.to_owned(),
				kind,
				starting_balance: opening,
				loan: None,
				savings_rate: None,
			},
		},
	);
	created(&change, EntityKind::Account)
}

fn add(session: &Session, account: &str, date: &str, amount: i64, payee: Option<&str>) -> String {
	let change = perform(
		session,
		Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: account.to_owned(),
				date: date.to_owned(),
				amount,
				payee_id: payee.map(str::to_owned),
				payee_name: None,
				category_id: None,
				notes: None,
				cleared: true,
				splits: Vec::new(),
			},
		},
	);
	created(&change, EntityKind::Transaction)
}

fn set_value_command(account: &str, date: &str, value: i64) -> Command {
	Command::SetAssetValue {
		account_id: account.to_owned(),
		date: date.to_owned(),
		value,
		note: None,
		today: TODAY.to_owned(),
	}
}

fn set_value(session: &Session, account: &str, date: &str, value: i64) {
	perform(session, set_value_command(account, date, value));
}

/// `(date, value, change, opening)`, oldest first.
fn history(session: &Session, account: &str) -> Vec<(String, i64, i64, bool)> {
	session
		.asset_values(account.to_owned())
		.unwrap()
		.into_iter()
		.map(|value| (value.date, value.value, value.change, value.opening))
		.collect()
}

fn value_id(session: &Session, account: &str, date: &str) -> String {
	session
		.asset_values(account.to_owned())
		.unwrap()
		.into_iter()
		.find(|value| value.date == date)
		.unwrap()
		.id
}

fn transfer_payee(session: &Session, to: &str) -> String {
	session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(to))
		.unwrap()
		.id
}

fn import(scratch: &Scratch) -> Arc<Session> {
	let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
	block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.0.join("budget").display().to_string(),
		YEARS_EVE.to_owned(),
		CancelToken::new(),
	))
	.unwrap()
}

/// The account's line on the balance sheet at the end of `as_of`: its
/// amount and caption, `None` when the sheet leaves it out.
fn sheet_line(session: &Session, account: &str, as_of: &str) -> Option<(i64, Option<String>)> {
	let sheet = block_on(session.balance_sheet(as_of.to_owned(), CancelToken::new())).unwrap();
	sheet
		.assets
		.iter()
		.chain(sheet.liabilities.iter())
		.flat_map(|section| section.accounts.iter())
		.find(|line| line.account_id == account)
		.map(|line| (line.amount, line.updated_caption.clone()))
}

fn net_worth_by_month(session: &Session) -> BTreeMap<u32, i64> {
	block_on(session.net_worth(
		Month {
			year: 2098,
			month: 1,
		},
		Month {
			year: 2098,
			month: 12,
		},
		CancelToken::new(),
	))
	.unwrap()
	.into_iter()
	.map(|month| (month.month.month, month.net_worth))
	.collect()
}

struct Year {
	_scratch: Scratch,
	session: Arc<Session>,
	checking: String,
	brokerage: String,
	house: String,
	/// Month-end net worth of the imported budget alone, before any of
	/// this year's accounts existed.
	base: BTreeMap<u32, i64>,
}

/// The year, step by step, with the figures checked as they land.
///
/// Brokerage (monthly by its label), all amounts in cents:
/// - Jan 2 +1,000,000 from checking. Jan 31 valued 1,012,345: A = +12,345.
/// - Feb 28 valued 998,000, going down: A = -14,345.
/// - Mar 15 +50,000 from checking. Mar 31 valued 1,060,000 (A = +12,000),
///   then again the same day 1,055,555, which replaces it: A = +7,555.
/// - Apr 30 valued 1,070,000: A = +14,445.
/// - Jun 30 valued 1,100,000 (A = +30,000), then May 31 back-dated between
///   them at 1,050,000: May A = -20,000 and June A = +50,000, still 30,000.
/// - Jul 10 -200,000 to checking. Jul 31 valued 905,000: A = +5,000.
/// - Aug 31 910,000 (+5,000), Sep 30 900,000 (-10,000), Oct 31 925,000
///   (+25,000), Nov 30 930,000 (+5,000).
/// - Dec 15 -925,000 to checking, leaving 5,000. Closed Dec 20 at 0:
///   A = -5,000.
///
/// Its changes sum to 75,000 = 0 - (1,050,000 in - 1,125,000 out).
///
/// House (yearly): opened Jan 10 at 30,000,000 with no rows, so that is its
/// starting balance (E3), then Jun 30 31,000,000 (A = +1,000,000) and Dec 31
/// 30,500,000 (A = -500,000).
fn the_year(label: &str) -> Year {
	let scratch = Scratch::new(label);
	let session = import(&scratch);
	let base = net_worth_by_month(&session);
	let checking = new_account(&session, "Everyday", NewAccountKind::Checking, 2_000_000);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment, 0);
	let house = new_account(&session, "House", NewAccountKind::Property, 0);
	let to_checking = transfer_payee(&session, &checking);
	let to_checking = Some(to_checking.as_str());

	add(&session, &brokerage, "2098-01-02", 1_000_000, to_checking);
	set_value(&session, &brokerage, "2098-01-31", 1_012_345);
	set_value(&session, &house, "2098-01-10", 30_000_000);
	set_value(&session, &brokerage, "2098-02-28", 998_000);
	add(&session, &brokerage, "2098-03-15", 50_000, to_checking);
	set_value(&session, &brokerage, "2098-03-31", 1_060_000);
	assert_eq!(
		history(&session, &brokerage)[2],
		("2098-03-31".to_owned(), 1_060_000, 12_000, false)
	);
	set_value(&session, &brokerage, "2098-03-31", 1_055_555);
	set_value(&session, &brokerage, "2098-04-30", 1_070_000);
	set_value(&session, &brokerage, "2098-06-30", 1_100_000);
	set_value(&session, &house, "2098-06-30", 31_000_000);
	assert_eq!(
		history(&session, &brokerage)[4],
		("2098-06-30".to_owned(), 1_100_000, 30_000, false)
	);
	assert_eq!(
		sheet_line(&session, &brokerage, "2098-05-31"),
		Some((1_070_000, Some("Updated Apr 30".to_owned())))
	);
	set_value(&session, &brokerage, "2098-05-31", 1_050_000);
	assert_eq!(
		sheet_line(&session, &brokerage, "2098-05-31"),
		Some((1_050_000, Some("Updated May 31".to_owned()))),
		"the back-dated value restates May"
	);
	assert_eq!(
		sheet_line(&session, &brokerage, "2098-06-30").map(|line| line.0),
		Some(1_100_000),
		"and leaves June where it was stated"
	);
	add(&session, &brokerage, "2098-07-10", -200_000, to_checking);
	for (date, value) in [
		("2098-07-31", 905_000),
		("2098-08-31", 910_000),
		("2098-09-30", 900_000),
		("2098-10-31", 925_000),
		("2098-11-30", 930_000),
	] {
		set_value(&session, &brokerage, date, value);
	}
	add(&session, &brokerage, "2098-12-15", -925_000, to_checking);
	perform(
		&session,
		Command::CloseValuedAccount {
			account_id: brokerage.clone(),
			date: "2098-12-20".to_owned(),
			value: 0,
			today: TODAY.to_owned(),
		},
	);
	set_value(&session, &house, "2098-12-31", 30_500_000);
	Year {
		_scratch: scratch,
		session,
		checking,
		brokerage,
		house,
		base,
	}
}

#[test]
fn a_brokerage_and_a_house_through_a_year_keep_every_figure_to_the_cent() {
	let Year {
		session,
		checking,
		brokerage,
		house,
		base,
		..
	} = the_year("figures");

	assert_eq!(
		history(&session, &brokerage),
		[
			("2098-01-31".to_owned(), 1_012_345, 12_345, false),
			("2098-02-28".to_owned(), 998_000, -14_345, false),
			("2098-03-31".to_owned(), 1_055_555, 7_555, false),
			("2098-04-30".to_owned(), 1_070_000, 14_445, false),
			("2098-05-31".to_owned(), 1_050_000, -20_000, false),
			("2098-06-30".to_owned(), 1_100_000, 50_000, false),
			("2098-07-31".to_owned(), 905_000, 5_000, false),
			("2098-08-31".to_owned(), 910_000, 5_000, false),
			("2098-09-30".to_owned(), 900_000, -10_000, false),
			("2098-10-31".to_owned(), 925_000, 25_000, false),
			("2098-11-30".to_owned(), 930_000, 5_000, false),
			("2098-12-20".to_owned(), 0, -5_000, false),
		]
	);
	assert_eq!(
		history(&session, &house),
		[
			("2098-01-10".to_owned(), 30_000_000, 30_000_000, true),
			("2098-06-30".to_owned(), 31_000_000, 1_000_000, false),
			("2098-12-31".to_owned(), 30_500_000, -500_000, false),
		]
	);

	// Month-end balances: checking 2,000,000 less what went to the
	// brokerage plus what came back.
	let ends = [
		("2098-01-31", 1_000_000, 1_012_345, 30_000_000),
		("2098-02-28", 1_000_000, 998_000, 30_000_000),
		("2098-03-31", 950_000, 1_055_555, 30_000_000),
		("2098-04-30", 950_000, 1_070_000, 30_000_000),
		("2098-05-31", 950_000, 1_050_000, 30_000_000),
		("2098-06-30", 950_000, 1_100_000, 31_000_000),
		("2098-07-31", 1_150_000, 905_000, 31_000_000),
		("2098-08-31", 1_150_000, 910_000, 31_000_000),
		("2098-09-30", 1_150_000, 900_000, 31_000_000),
		("2098-10-31", 1_150_000, 925_000, 31_000_000),
		("2098-11-30", 1_150_000, 930_000, 31_000_000),
		("2098-12-31", 2_075_000, 0, 30_500_000),
	];
	let net_worth = net_worth_by_month(&session);
	for (month, (date, cash, invested, home)) in (1u32..).zip(ends) {
		assert_eq!(
			sheet_line(&session, &checking, date).map(|line| line.0),
			Some(cash),
			"checking on {date}"
		);
		if invested == 0 {
			assert_eq!(
				sheet_line(&session, &brokerage, date),
				None,
				"a closed account at 0 has no line on {date} (VAL-2.6)"
			);
		} else {
			assert_eq!(
				sheet_line(&session, &brokerage, date).map(|line| line.0),
				Some(invested),
				"brokerage on {date}"
			);
		}
		assert_eq!(
			sheet_line(&session, &house, date).map(|line| line.0),
			Some(home),
			"house on {date}"
		);
		assert_eq!(
			net_worth[&month] - base[&month],
			cash + invested + home,
			"net worth at the end of {date}"
		);
	}
	assert_eq!(
		sheet_line(&session, &house, "2098-11-30").and_then(|line| line.1),
		Some("Updated Jun 30".to_owned())
	);
	assert_eq!(
		sheet_line(&session, &house, "2099-03-01").and_then(|line| line.1),
		Some("Updated Dec 31, 2098".to_owned())
	);

	// The owner's equity statement for the year: the house's opening value
	// is a starting balance, every other step is a change in asset value.
	let year = block_on(session.owners_equity(
		"2098-01-01".to_owned(),
		"2098-12-31".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(year.starting_balances.total, 30_000_000);
	assert_eq!(year.revaluations.total, 75_000 + 500_000);
	assert_eq!(year.unexplained, 0, "{year:?}");
	assert_eq!(
		year.closing - year.opening,
		30_000_000 + 575_000,
		"transfers between my own accounts change nothing"
	);

	// Quarter by quarter, the changes land where they were stated.
	let quarter = |first: &str, last: &str| {
		block_on(session.owners_equity(first.to_owned(), last.to_owned(), CancelToken::new()))
			.unwrap()
			.revaluations
			.total
	};
	assert_eq!(quarter("2098-01-01", "2098-03-31"), 12_345 - 14_345 + 7_555);
	assert_eq!(
		quarter("2098-04-01", "2098-06-30"),
		14_445 - 20_000 + 50_000 + 1_000_000
	);
	assert_eq!(quarter("2098-07-01", "2098-09-30"), 5_000 + 5_000 - 10_000);
	assert_eq!(
		quarter("2098-10-01", "2098-12-31"),
		25_000 + 5_000 - 5_000 - 500_000
	);

	// VAL-5.1: none of it is income or spending.
	let wrapped = block_on(session.wrapped(2098, TODAY.to_owned(), CancelToken::new())).unwrap();
	assert_eq!(wrapped.changes_in_asset_value, 575_000);
	assert_eq!((wrapped.total_in, wrapped.total_out), (0, 0));
	assert_eq!(
		wrapped.net_worth_change, 30_575_000,
		"{} to {}",
		wrapped.net_worth_start, wrapped.net_worth_end
	);
	assert_eq!(
		wrapped.assets_past_update_at_end, 0,
		"the house was valued on the last day and the brokerage is closed"
	);
}

#[test]
fn the_forecast_holds_the_house_at_its_last_value() {
	let Year { session, house, .. } = the_year("forecast");
	let forecast =
		block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
	let today = forecast
		.accounts_today
		.iter()
		.find(|account| account.account_id == house)
		.unwrap();
	assert_eq!(today.balance, 30_500_000);
	let months: Vec<i64> = forecast
		.baseline
		.months
		.iter()
		.map(|month| month.net_worth)
		.collect();
	let flows: i64 = forecast
		.baseline
		.months
		.iter()
		.map(|month| month.net_income)
		.sum();
	assert_eq!(
		months.last().copied().unwrap() - forecast.net_worth_today,
		flows,
		"VAL-7.1: net worth moves only by projected flows, never by a change in value"
	);
	assert_eq!(
		session
			.asset_value_notes(TODAY.to_owned())
			.unwrap()
			.forecast_note
			.as_deref(),
		Some("The forecast assumes no gain or loss on accounts with a value history."),
		"VAL-7.2, with nothing overdue"
	);
}

#[test]
fn an_overdue_house_is_counted_at_year_end_and_in_the_forecast_note() {
	let Year { session, house, .. } = the_year("overdue");
	let undone = session.undo().unwrap().change;
	assert!(!undone.entities.is_empty());
	assert_eq!(
		history(&session, &house).last().unwrap().0,
		"2098-06-30",
		"the Dec 31 value is gone"
	);
	// Yearly from Jun 30, 2098 is due Jun 30, 2099.
	let wrapped =
		block_on(session.wrapped(2099, "2099-12-31".to_owned(), CancelToken::new())).unwrap();
	assert_eq!(wrapped.assets_past_update_at_end, 1);
	let notes = session.asset_value_notes("2099-07-01".to_owned()).unwrap();
	assert_eq!(
		notes.forecast_note.as_deref(),
		Some(
			"The forecast assumes no gain or loss on accounts with a value history. 1 is past its update date."
		)
	);
	let on_due_day = session.asset_value_notes("2099-06-30".to_owned()).unwrap();
	assert_eq!(on_due_day.net_worth_footnote, None);
}

#[test]
fn a_loan_label_and_a_negative_first_value_are_refused_and_write_nothing() {
	let Year {
		session,
		house,
		checking,
		..
	} = the_year("refusals");
	let before = session.state().unwrap().undo_name;
	for label in [
		"mortgage",
		"auto_loan",
		"student_loan",
		"personal_loan",
		"other_loan",
		"credit_card",
		"line_of_credit",
		"checking",
	] {
		let message = match session.perform(Command::SetAccountType {
			account_id: house.clone(),
			label: label.to_owned(),
		}) {
			Err(FfiError::Invalid { message }) => message,
			other => panic!("{label}: expected a refusal, got {other:?}"),
		};
		if label.ends_with("loan") || label == "mortgage" {
			assert_eq!(
				message,
				"This account has a value history, so it can't be a loan until you delete its values.",
				"{label}"
			);
		}
	}
	assert_eq!(session.state().unwrap().undo_name, before);
	assert_eq!(
		sheet_line(&session, &house, TODAY).map(|line| line.0),
		Some(30_500_000),
		"the house is still an asset"
	);

	// An off-budget account nothing has typed, whose balance is below 0
	// today: VAL-2.1 refuses its first value rather than erase a debt.
	let _ = checking;
	let small = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|row| !row.closed && row.name == "Savings")
		.unwrap()
		.id;
	perform(
		&session,
		Command::SetAccountOffBudget {
			account_id: small.clone(),
			off_budget: true,
			interest_category_id: None,
		},
	);
	let held = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|row| row.id == small)
		.unwrap()
		.total;
	add(&session, &small, "2098-06-01", held.abs() + 10_000, None);
	let kind_before = session
		.account_type(small.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(kind_before.label, None, "nothing typed it");
	assert_eq!(
		refused(&session, set_value_command(&small, "2098-06-30", -1)),
		"A value can't be below 0."
	);
	assert_eq!(
		session
			.account_type(small.clone(), TODAY.to_owned())
			.unwrap(),
		kind_before,
		"a refused first value pins no kind"
	);
	add(
		&session,
		&small,
		"2098-06-02",
		-(2 * held.abs() + 30_000),
		None,
	);
	assert_eq!(
		refused(&session, set_value_command(&small, "2098-06-30", 0)),
		"Set the account type first."
	);
	assert!(history(&session, &small).is_empty());
}

type ValueView = (String, i64, i64, bool, ValueSource);

/// Everything a valuation command can change, so undo and redo can be
/// compared with what was there.
#[derive(Debug, PartialEq)]
struct Picture {
	values: Vec<(String, Vec<ValueView>)>,
	accounts: Vec<(String, i64, bool)>,
	cadences: Vec<(String, ValueCadence)>,
	rows: usize,
}

fn picture(session: &Session, accounts: &[&str]) -> Picture {
	let listed = session.accounts().unwrap().accounts;
	Picture {
		values: accounts
			.iter()
			.map(|account| {
				(
					(*account).to_owned(),
					session
						.asset_values((*account).to_owned())
						.unwrap()
						.into_iter()
						.map(|v| (v.date, v.value, v.change, v.opening, v.source))
						.collect(),
				)
			})
			.collect(),
		accounts: listed
			.iter()
			.filter(|row| accounts.contains(&row.id.as_str()))
			.map(|row| (row.id.clone(), row.total, row.closed))
			.collect(),
		cadences: accounts
			.iter()
			.map(|account| {
				(
					(*account).to_owned(),
					session
						.asset_value_status((*account).to_owned(), TODAY.to_owned())
						.unwrap()
						.cadence,
				)
			})
			.collect(),
		rows: accounts
			.iter()
			.map(|account| {
				session
					.balance_history(
						(*account).to_owned(),
						"2090-01-01".to_owned(),
						TODAY.to_owned(),
					)
					.unwrap()
					.points
					.len()
			})
			.sum(),
	}
}

#[test]
fn every_valuation_command_undoes_and_redoes_exactly() {
	let Year {
		session,
		brokerage,
		house,
		..
	} = the_year("undo");
	perform(
		&session,
		Command::ReopenAccount {
			account_id: brokerage.clone(),
		},
	);
	let accounts = [brokerage.as_str(), house.as_str()];
	let middle = value_id(&session, &brokerage, "2098-05-31");
	let opening = value_id(&session, &house, "2098-01-10");
	let statement = {
		let file = investment_statement("20981231", &["1.23", "4.56"], "0.004", "USD", "OFXSGML");
		session
			.asset_statement_value(brokerage.clone(), file, TODAY.to_owned())
			.unwrap()
	};
	assert_eq!(statement.value, Some(579));
	let commands: Vec<(&str, Command)> = vec![
		(
			"a new value",
			set_value_command(&brokerage, "2098-12-25", 4_000),
		),
		(
			"a same-date replacement",
			set_value_command(&brokerage, "2098-05-31", 1_049_999),
		),
		(
			"an edit of value and date",
			Command::EditAssetValue {
				value_id: middle.clone(),
				date: "2098-05-30".to_owned(),
				value: 1_040_000,
				note: Some("checked the portal".to_owned()),
				today: TODAY.to_owned(),
			},
		),
		(
			"an edit onto another value's date",
			Command::EditAssetValue {
				value_id: middle.clone(),
				date: "2098-06-30".to_owned(),
				value: 1_111_111,
				note: None,
				today: TODAY.to_owned(),
			},
		),
		(
			"a middle delete",
			Command::DeleteAssetValue {
				value_id: middle.clone(),
			},
		),
		(
			"an opening delete that keeps a starting balance",
			Command::DeleteAssetValue {
				value_id: opening.clone(),
			},
		),
		(
			"a cadence",
			Command::SetAssetValueCadence {
				account_id: house.clone(),
				cadence: ValueCadence::Quarterly,
			},
		),
		(
			"update all",
			Command::UpdateAssetValues {
				values: vec![
					AccountValue {
						account_id: brokerage.clone(),
						value: 7_000,
					},
					AccountValue {
						account_id: house.clone(),
						value: 30_600_000,
					},
				],
				rates: Vec::new(),
				today: TODAY.to_owned(),
			},
		),
		(
			"a statement value",
			Command::SetStatementValue {
				account_id: brokerage.clone(),
				date: "2098-12-31".to_owned(),
				value: statement.value.unwrap(),
				today: TODAY.to_owned(),
			},
		),
		(
			"closing with a value",
			Command::CloseValuedAccount {
				account_id: brokerage.clone(),
				date: "2098-12-31".to_owned(),
				value: 2_500,
				today: TODAY.to_owned(),
			},
		),
	];
	for (what, command) in commands {
		let before = picture(&session, &accounts);
		let name_before = session.state().unwrap().undo_name;
		perform(&session, command);
		let after = picture(&session, &accounts);
		assert_ne!(before, after, "{what} changed nothing");
		session.undo().unwrap();
		assert_eq!(picture(&session, &accounts), before, "undoing {what}");
		assert_eq!(
			session.state().unwrap().undo_name,
			name_before,
			"{what} is one undo step"
		);
		session.redo().unwrap();
		assert_eq!(picture(&session, &accounts), after, "redoing {what}");
		session.undo().unwrap();
		assert_eq!(picture(&session, &accounts), before, "undoing {what} again");
	}
}

fn investment_statement(
	as_of: &str,
	positions: &[&str],
	cash: &str,
	currency: &str,
	header: &str,
) -> Vec<u8> {
	let positions: String = positions
		.iter()
		.map(|value| format!("<POSSTOCK><INVPOS><SECID><UNIQUEID>1<UNIQUEIDTYPE>CUSIP</SECID><HELDINACCT>CASH<POSTYPE>LONG<UNITS>1<UNITPRICE>{value}<MKTVAL>{value}<DTPRICEASOF>{as_of}</INVPOS></POSSTOCK>"))
		.collect();
	let dtasof = if as_of.is_empty() {
		String::new()
	} else {
		format!("<DTASOF>{as_of}")
	};
	format!(
		"OFXHEADER:100\nDATA:{header}\nVERSION:102\n\n<OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><TRNUID>1<INVSTMTRS>{dtasof}<CURDEF>{currency}<INVACCTFROM><BROKERID>broker<ACCTID>42</INVACCTFROM><INVPOSLIST>{positions}</INVPOSLIST><INVBAL><AVAILCASH>{cash}<MARGINBALANCE>0<SHORTBALANCE>0</INVBAL></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1></OFX>"
	)
	.into_bytes()
}

/// An OFX 2 (XML) QFX file as Quicken downloads write them: a processing
/// instruction header, closing tags, and DTASOF with a time and zone.
fn qfx(
	as_of: &str,
	end: Option<&str>,
	market_values: &[&str],
	cash: &str,
	currency: &str,
) -> Vec<u8> {
	let positions: String = market_values
		.iter()
		.map(|value| {
			format!(
				"<POSMF><INVPOS><SECID><UNIQUEID>922908769</UNIQUEID><UNIQUEIDTYPE>CUSIP</UNIQUEIDTYPE></SECID><HELDINACCT>CASH</HELDINACCT><POSTYPE>LONG</POSTYPE><UNITS>10.000</UNITS><UNITPRICE>1.0</UNITPRICE><MKTVAL>{value}</MKTVAL><DTPRICEASOF>{as_of}</DTPRICEASOF></INVPOS></POSMF>"
			)
		})
		.collect();
	let tran_list = end.map_or(String::new(), |end| {
		format!("<INVTRANLIST><DTSTART>20980101</DTSTART><DTEND>{end}</DTEND></INVTRANLIST>")
	});
	let dtasof = if as_of.is_empty() {
		String::new()
	} else {
		format!("<DTASOF>{as_of}</DTASOF>")
	};
	format!(
		"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\"?>\n<?OFX OFXHEADER=\"200\" VERSION=\"220\" SECURITY=\"NONE\" OLDFILEUID=\"NONE\" NEWFILEUID=\"NONE\"?>\n<OFX><SIGNONMSGSRSV1><SONRS><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS><DTSERVER>20981231120000.000[-5:EST]</DTSERVER><LANGUAGE>ENG</LANGUAGE></SONRS></SIGNONMSGSRSV1><INVSTMTMSGSRSV1><INVSTMTTRNRS><TRNUID>0</TRNUID><STATUS><CODE>0</CODE><SEVERITY>INFO</SEVERITY></STATUS><INVSTMTRS>{dtasof}<CURDEF>{currency}</CURDEF><INVACCTFROM><BROKERID>vanguard.com</BROKERID><ACCTID>88</ACCTID></INVACCTFROM>{tran_list}<INVPOSLIST>{positions}</INVPOSLIST><INVBAL><AVAILCASH>{cash}</AVAILCASH><MARGINBALANCE>0.00</MARGINBALANCE><SHORTBALANCE>0.00</SHORTBALANCE></INVBAL></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1></OFX>\n"
	)
	.into_bytes()
}

struct Statements {
	_scratch: Scratch,
	session: Arc<Session>,
	brokerage: String,
}

fn statements(label: &str) -> Statements {
	let scratch = Scratch::new(label);
	let session = import(&scratch);
	let checking = new_account(&session, "Everyday", NewAccountKind::Checking, 2_000_000);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment, 0);
	let to_checking = transfer_payee(&session, &checking);
	add(
		&session,
		&brokerage,
		"2098-01-02",
		1_000_000,
		Some(&to_checking),
	);
	Statements {
		_scratch: scratch,
		session,
		brokerage,
	}
}

#[test]
fn a_qfx_statement_with_a_time_and_zone_dates_the_value_on_the_banks_own_day() {
	let Statements {
		session, brokerage, ..
	} = statements("qfx-date");
	let late_evening = qfx(
		"20980331230000.000[-5:EST]",
		Some("20980331"),
		&["600000.00", "400000.0049"],
		"12345.675",
		"USD",
	);
	let read = session
		.asset_statement_value(brokerage.clone(), late_evening, TODAY.to_owned())
		.unwrap();
	assert_eq!(read.date.as_deref(), Some("2098-03-31"));
	// 600000.00 + 400000.0049 + 12345.675 = 1012345.6799, rounded once.
	assert_eq!(read.value, Some(101_234_568));

	let no_as_of = qfx("", Some("20980228120000"), &["10.00"], "0.00", "USD");
	assert_eq!(
		session
			.asset_statement_value(brokerage.clone(), no_as_of, TODAY.to_owned())
			.unwrap()
			.date
			.as_deref(),
		Some("2098-02-28"),
		"DTEND when there is no DTASOF"
	);
	let undated = qfx("", None, &["10.00"], "0.00", "USD");
	let read = session
		.asset_statement_value(brokerage, undated, TODAY.to_owned())
		.unwrap();
	assert_eq!(
		(read.date, read.value),
		(None, Some(1_000)),
		"the person types the date"
	);
}

#[test]
fn statement_rounding_is_once_and_half_away_from_zero() {
	let Statements {
		session, brokerage, ..
	} = statements("rounding");
	let value = |positions: &[&str], cash: &str| {
		session
			.asset_statement_value(
				brokerage.clone(),
				investment_statement("20980331", positions, cash, "USD", "OFXSGML"),
				TODAY.to_owned(),
			)
			.unwrap()
			.value
			.unwrap()
	};
	assert_eq!(
		value(&["0.004", "0.004"], "0.004"),
		1,
		"0.012, not 0 + 0 + 0"
	);
	assert_eq!(value(&["0.005"], "0"), 1, "a half cent rounds up");
	assert_eq!(
		value(&["1.00", "-0.005"], "0"),
		100,
		"0.995 rounds up to 1.00"
	);
	assert_eq!(value(&["1.0049"], "0"), 100);
	assert_eq!(value(&["+2.5"], "0"), 250);
	assert_eq!(value(&[], "0.10"), 10, "cash alone");
	assert_eq!(
		value(&["123456789012.345678901234"], "0"),
		12_345_678_901_235,
		"twelve places are summed exactly"
	);
}

#[test]
fn a_statement_currency_matches_the_budget_whatever_its_case() {
	let Statements {
		session, brokerage, ..
	} = statements("currency");
	let euros = investment_statement("20980331", &["10.00"], "0", "EUR", "OFXSGML");
	assert_eq!(
		session
			.asset_statement_value(brokerage.clone(), euros.clone(), TODAY.to_owned())
			.unwrap()
			.value,
		Some(1_000),
		"a budget with no currency set takes any statement (Fred, 2026-12-16)"
	);
	perform(
		&session,
		Command::SetCurrency {
			code: "EUR".to_owned(),
		},
	);
	let lower = investment_statement("20980331", &["10.00"], "0", "eur", "OFXSGML");
	assert_eq!(
		session
			.asset_statement_value(brokerage.clone(), lower, TODAY.to_owned())
			.unwrap()
			.value,
		Some(1_000)
	);
	let dollars = qfx("20980331", None, &["10.00"], "0", "USD");
	match session.asset_statement_value(brokerage, dollars, TODAY.to_owned()) {
		Err(FfiError::Invalid { message }) => assert_eq!(
			message,
			"We didn't import this statement because it's in USD and the budget is in EUR."
		),
		other => panic!("expected a refusal, got {other:?}"),
	}
}

#[test]
fn a_statement_dated_outside_the_accounts_life_is_refused_with_the_val_2_4_reason() {
	let Statements {
		session, brokerage, ..
	} = statements("statement-dates");
	let read = |as_of: &str| {
		session.asset_statement_value(
			brokerage.clone(),
			investment_statement(as_of, &["10.00"], "0", "USD", "OFXSGML"),
			"2098-06-30".to_owned(),
		)
	};
	match read("20980701") {
		Err(FfiError::Invalid { message }) => {
			assert_eq!(message, "A value can't be dated in the future.");
		}
		other => panic!("expected a refusal, got {other:?}"),
	}
	match read("20971231") {
		Err(FfiError::Invalid { message }) => {
			assert_eq!(message, "This account has no entries before Jan 2, 2098.");
		}
		other => panic!("expected a refusal, got {other:?}"),
	}
	assert!(history(&session, &brokerage).is_empty());
}

#[test]
fn the_same_statement_twice_is_a_no_op_even_after_other_edits() {
	let Statements {
		session, brokerage, ..
	} = statements("statement-twice");
	let file = qfx(
		"20980331160000.000[-5:EST]",
		None,
		&["1000000.004", "50000.00"],
		"0.001",
		"USD",
	);
	let save = |date: Option<String>, value: i64| Command::SetStatementValue {
		account_id: brokerage.clone(),
		date: date.unwrap(),
		value,
		today: TODAY.to_owned(),
	};
	let first = session
		.asset_statement_value(brokerage.clone(), file.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(first.value, Some(105_000_001));
	perform(&session, save(first.date.clone(), first.value.unwrap()));
	set_value(&session, &brokerage, "2098-04-30", 1_060_000);
	let saved = history(&session, &brokerage);
	let undo_name = session.state().unwrap().undo_name;

	let again = session
		.asset_statement_value(brokerage.clone(), file, TODAY.to_owned())
		.unwrap();
	assert!(again.unchanged);
	assert_eq!(again.replaces_line, None);
	perform(&session, save(again.date.clone(), again.value.unwrap()));
	assert_eq!(history(&session, &brokerage), saved);
	assert_eq!(
		session.state().unwrap().undo_name,
		undo_name,
		"no undo step for a save that changes nothing"
	);
	assert_eq!(
		session
			.asset_values(brokerage)
			.unwrap()
			.into_iter()
			.find(|v| v.date == "2098-03-31")
			.unwrap()
			.source,
		ValueSource::Statement
	);
}

/// V-7 and VT-24: a car sold for more than its last value, then valued at 0
/// the same day; a value back-dated before the opening one becomes the
/// opening; and an account brought to 0 closes without the prompt.
#[test]
fn a_same_day_sale_a_new_opening_value_and_a_zero_close() {
	let Statements {
		session, brokerage, ..
	} = statements("edges");
	let checking = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|row| row.name == "Everyday")
		.unwrap()
		.id;
	let to_checking = transfer_payee(&session, &checking);
	let car = new_account(&session, "Car", NewAccountKind::Vehicle, 0);
	add(&session, &car, "2098-01-20", 50_000, Some(&to_checking));
	set_value(&session, &car, "2098-01-31", 42_000);
	add(&session, &car, "2098-02-10", -45_000, Some(&to_checking));
	assert_eq!(
		sheet_line(&session, &car, "2098-02-10").map(|line| line.0),
		Some(3_000),
		"before an update the car owes 30.00, shown as a liability (VAL-8.4)"
	);
	set_value(&session, &car, "2098-02-10", 0);
	assert_eq!(
		history(&session, &car)[1],
		("2098-02-10".to_owned(), 0, 3_000, false)
	);
	assert_eq!(
		sheet_line(&session, &car, "2098-02-10").map(|line| line.0),
		Some(0)
	);
	let february = block_on(session.owners_equity(
		"2098-02-01".to_owned(),
		"2098-02-28".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(february.revaluations.total, 3_000);
	assert_eq!(february.unexplained, 0);
	perform(
		&session,
		Command::CloseAccount {
			account_id: car.clone(),
			transfer_to_account_id: None,
			category_id: None,
			final_interest: None,
		},
	);
	assert!(
		session
			.accounts()
			.unwrap()
			.accounts
			.into_iter()
			.find(|row| row.id == car)
			.unwrap()
			.closed
	);

	let house = new_account(&session, "House", NewAccountKind::Property, 0);
	set_value(&session, &house, "2098-03-10", 30_000_000);
	set_value(&session, &house, "2098-03-05", 29_000_000);
	assert_eq!(
		history(&session, &house),
		[
			("2098-03-05".to_owned(), 29_000_000, 29_000_000, true),
			("2098-03-10".to_owned(), 30_000_000, 1_000_000, false),
		],
		"the earlier value is the opening one now, and the later one a change"
	);
	let march = block_on(session.owners_equity(
		"2098-03-01".to_owned(),
		"2098-03-31".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(
		(march.starting_balances.total, march.revaluations.total),
		(29_000_000, 1_000_000)
	);
	let _ = brokerage;
}
