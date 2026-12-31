#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! docs/finance/valuations.md through the exported API, the way Swift drives
//! it: VAL-15's Master BRK (dated 2098 so the session's own clock is always
//! earlier), the update sheet's figures and lines, the refusals, closing,
//! the balance sheet caption, the cadence badge and Wrapped.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	AccountValue, CancelToken, CategoryKind, Change, Command, EntityKind, FfiError,
	LoanPaymentDraft, Month, NewAccount, NewAccountKind, Session, SplitLineDraft, TransactionDraft,
	ValueCadence,
};

const TODAY: &str = "2098-06-30";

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
			"ffi-valuations-{label}-{}-{}",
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

fn new_account(session: &Session, name: &str, kind: NewAccountKind) -> String {
	let change = perform(
		session,
		Command::CreateAccount {
			account: NewAccount {
				name: name.to_owned(),
				kind,
				starting_balance: 0,
				loan: None,
				savings_rate: None,
			},
		},
	);
	created(&change, EntityKind::Account)
}

fn add(session: &Session, account: &str, date: &str, amount: i64, payee: Option<String>) -> String {
	let change = perform(
		session,
		Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: account.to_owned(),
				date: date.to_owned(),
				amount,
				payee_id: payee,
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

fn set_value(session: &Session, account: &str, date: &str, value: i64) -> Change {
	perform(
		session,
		Command::SetAssetValue {
			account_id: account.to_owned(),
			date: date.to_owned(),
			value,
			note: None,
			today: TODAY.to_owned(),
		},
	)
}

fn changes(session: &Session, account: &str) -> Vec<(String, i64, i64, bool)> {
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

struct Master {
	_scratch: Scratch,
	session: Arc<Session>,
	checking: String,
	brokerage: String,
}

/// BRK opens at 1000000 on 2097-12-31, takes 20000 from checking on
/// 2098-01-12, and is valued 1050000 on 2098-01-31 and 1000000 on
/// 2098-02-28 after 40000 went back to checking on 2098-02-15.
fn master(label: &str) -> Master {
	let scratch = Scratch::new(label);
	let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
	let session = block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.0.join("budget").display().to_string(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let checking = new_account(&session, "Everyday", NewAccountKind::Checking);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment);
	let to_checking = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(checking.as_str()))
		.unwrap()
		.id;
	add(&session, &brokerage, "2097-12-31", 1_000_000, None);
	add(
		&session,
		&brokerage,
		"2098-01-12",
		20_000,
		Some(to_checking.clone()),
	);
	set_value(&session, &brokerage, "2098-01-31", 1_050_000);
	add(
		&session,
		&brokerage,
		"2098-02-15",
		-40_000,
		Some(to_checking),
	);
	set_value(&session, &brokerage, "2098-02-28", 1_000_000);
	Master {
		_scratch: scratch,
		session,
		checking,
		brokerage,
	}
}

/// VT-1 and VT-3: the Master's adjustments, then V-3's edit and V-4's
/// delete change only the two adjacent adjustments.
#[test]
fn the_master_example_and_its_edit_and_delete_vt1_vt3() {
	let Master {
		session, brokerage, ..
	} = master("master");
	assert_eq!(
		changes(&session, &brokerage),
		[
			("2098-01-31".to_owned(), 1_050_000, 30_000, false),
			("2098-02-28".to_owned(), 1_000_000, -10_000, false),
		]
	);
	let v1 = value_id(&session, &brokerage, "2098-01-31");
	perform(
		&session,
		Command::EditAssetValue {
			value_id: v1.clone(),
			date: "2098-01-31".to_owned(),
			value: 1_040_000,
			note: None,
			today: TODAY.to_owned(),
		},
	);
	assert_eq!(
		changes(&session, &brokerage),
		[
			("2098-01-31".to_owned(), 1_040_000, 20_000, false),
			("2098-02-28".to_owned(), 1_000_000, 0, false),
		]
	);
	session.undo().unwrap();
	perform(&session, Command::DeleteAssetValue { value_id: v1 });
	assert_eq!(
		changes(&session, &brokerage),
		[("2098-02-28".to_owned(), 1_000_000, 20_000, false)]
	);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Delete Value")
	);
}

/// VT-35 and VAL-8.3: the update sheet's figures, and VAL-2.7's lines.
#[test]
fn the_preview_shows_the_pieces_and_the_effect_line_vt35() {
	let Master {
		session, brokerage, ..
	} = master("preview");
	let v1 = value_id(&session, &brokerage, "2098-01-31");
	let preview = session
		.asset_value_preview(
			brokerage.clone(),
			"2098-01-31".to_owned(),
			1_040_000,
			Some(v1.clone()),
			TODAY.to_owned(),
		)
		.unwrap();
	assert_eq!(
		(
			preview.balance_before,
			preview.value,
			preview.change,
			preview.moved,
			preview.other
		),
		(1_020_000, 1_040_000, 20_000, 20_000, 1_000_000)
	);
	assert_eq!(
		preview.effect.as_deref(),
		Some("This moves 100.00 of change in value from January 2098 to February 2098.")
	);
	let deleting = session
		.asset_value_delete_preview(v1, TODAY.to_owned())
		.unwrap();
	assert_eq!(deleting.prompt, None);
	assert_eq!(
		deleting.effect.as_deref(),
		Some("This moves 300.00 of change in value from January 2098 to February 2098.")
	);
	let v2 = value_id(&session, &brokerage, "2098-02-28");
	assert_eq!(
		session
			.asset_value_delete_preview(v2, TODAY.to_owned())
			.unwrap()
			.effect
			.as_deref(),
		Some("This removes 100.00 of change in value from February 2098.")
	);
	let replacing = session
		.asset_value_preview(
			brokerage,
			"2098-02-28".to_owned(),
			990_000,
			None,
			TODAY.to_owned(),
		)
		.unwrap();
	assert_eq!(replacing.replaces, Some(1_000_000));
}

/// VT-27: a same-date value replaces the first in one undo step, and one
/// undo puts the first back.
#[test]
fn a_same_date_value_replaces_and_undoes_in_one_step_vt27() {
	let Master {
		session, brokerage, ..
	} = master("replace");
	set_value(&session, &brokerage, "2098-02-28", 990_000);
	assert_eq!(session.asset_values(brokerage.clone()).unwrap().len(), 2);
	assert_eq!(
		changes(&session, &brokerage)[1],
		("2098-02-28".to_owned(), 990_000, -20_000, false)
	);
	session.undo().unwrap();
	assert_eq!(
		changes(&session, &brokerage)[1],
		("2098-02-28".to_owned(), 1_000_000, -10_000, false)
	);
}

/// VT-8 and V-12: each refusal with its own text, and nothing written.
#[test]
fn values_are_refused_with_the_spec_text_vt8() {
	let Master {
		session,
		checking,
		brokerage,
		..
	} = master("refusals");
	let value = |account: &str, date: &str, value: i64| Command::SetAssetValue {
		account_id: account.to_owned(),
		date: date.to_owned(),
		value,
		note: None,
		today: TODAY.to_owned(),
	};
	assert_eq!(
		refused(&session, value(&brokerage, "2098-07-01", 1)),
		"A value can't be dated in the future."
	);
	assert_eq!(
		refused(&session, value(&brokerage, "2098-03-01", -1)),
		"A value can't be below 0."
	);
	assert_eq!(
		refused(&session, value(&brokerage, "2097-12-30", 1)),
		"This account has no entries before Dec 31, 2097."
	);
	assert_eq!(
		refused(&session, value(&checking, "2098-03-01", 1)),
		"A budget account's balance comes from its transactions, so use Reconcile to match a statement."
	);
	assert_eq!(session.asset_values(brokerage).unwrap().len(), 2);
}

/// VT-26 and VT-36: a valued account can't move on budget or take a loan
/// label, nothing is written, and only the asset labels are offered.
#[test]
fn a_valued_account_keeps_off_budget_and_an_asset_label_vt26_vt36() {
	let Master {
		session, brokerage, ..
	} = master("labels");
	let before = session.state().unwrap().undo_name;
	assert_eq!(
		refused(
			&session,
			Command::SetAccountOffBudget {
				account_id: brokerage.clone(),
				off_budget: false,
				interest_category_id: None,
			}
		),
		"This account has a value history, so it can't move on budget until you delete its values."
	);
	assert_eq!(
		refused(
			&session,
			Command::SetAccountType {
				account_id: brokerage.clone(),
				label: "mortgage".to_owned(),
			}
		),
		"This account has a value history, so it can't be a loan until you delete its values."
	);
	assert_eq!(session.state().unwrap().undo_name, before);
	let offered: Vec<String> = session
		.account_type(brokerage, TODAY.to_owned())
		.unwrap()
		.choices
		.into_iter()
		.map(|choice| choice.code)
		.collect();
	assert_eq!(
		offered,
		["brokerage", "retirement", "house", "vehicle", "other_asset"]
	);
}

/// VT-33 and V-13: a valued account with a balance closes only with its
/// closing value, in one step, and keeps the value as its balance.
#[test]
fn closing_a_valued_account_asks_for_its_value_vt33() {
	let Master {
		session, brokerage, ..
	} = master("closing");
	assert_eq!(
		refused(
			&session,
			Command::CloseAccount {
				account_id: brokerage.clone(),
				transfer_to_account_id: None,
				category_id: None,
				final_interest: None,
			}
		),
		"Enter what it was worth on the closing date, or 0 if it's gone."
	);
	let close = |date: &str, value: i64| Command::CloseValuedAccount {
		account_id: brokerage.clone(),
		date: date.to_owned(),
		value,
		today: TODAY.to_owned(),
	};
	assert_eq!(
		refused(&session, close("2098-02-20", 1)),
		"The closing value can't be dated before Feb 28, 2098, the latest value on this account."
	);
	perform(&session, close("2098-03-10", 990_000));
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Close Account")
	);
	let status = session
		.asset_value_status(brokerage.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(status.latest_value, Some(990_000));
	assert!(!status.overdue, "a closed account is never overdue");
	session.undo().unwrap();
	assert_eq!(session.asset_values(brokerage).unwrap().len(), 2);
}

/// VAL-3.9: the register marks value updates, and a write to one is refused.
#[test]
fn a_value_update_row_is_read_only_in_the_register() {
	let Master {
		session, brokerage, ..
	} = master("register");
	let v1 = value_id(&session, &brokerage, "2098-01-31");
	let row = session.register_row(v1.clone()).unwrap();
	assert!(row.value_update);
	assert_eq!(row.asset_value_id.as_deref(), Some(v1.as_str()));
	assert_eq!(
		refused(
			&session,
			Command::DeleteTransactions {
				transaction_ids: vec![v1],
			}
		),
		"This row is a value update. Change the account's value instead."
	);
}

/// VT-11 and VAL-5.3: the caption is the latest value on or before the date.
#[test]
fn the_balance_sheet_caption_names_the_latest_value_vt11() {
	let Master {
		session, brokerage, ..
	} = master("caption");
	let caption = |as_of: &str| {
		block_on(session.balance_sheet(as_of.to_owned(), CancelToken::new()))
			.unwrap()
			.assets
			.into_iter()
			.flat_map(|section| section.accounts)
			.find(|line| line.account_id == brokerage)
			.and_then(|line| line.updated_caption)
	};
	assert_eq!(caption("2098-01-20"), None);
	assert_eq!(caption("2098-02-15").as_deref(), Some("Updated Jan 31"));
	assert_eq!(
		caption("2099-01-05").as_deref(),
		Some("Updated Feb 28, 2098")
	);
}

/// VT-14, VT-30 and VAL-12.4: monthly from Feb 28 is due Mar 28; the badge,
/// the update-all sheet, the footnote and the forecast line.
#[test]
fn an_overdue_value_is_badged_and_updated_from_one_sheet_vt14_vt30() {
	let Master {
		session, brokerage, ..
	} = master("cadence");
	let status = session
		.asset_value_status(brokerage.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(status.cadence, ValueCadence::Monthly);
	assert_eq!(status.due_date.as_deref(), Some("2098-03-28"));
	assert_eq!(status.badge.as_deref(), Some("Last updated Feb 28"));
	let on_due_day = session
		.asset_value_status(brokerage.clone(), "2098-03-28".to_owned())
		.unwrap();
	assert!(!on_due_day.overdue);
	let notes = session.asset_value_notes(TODAY.to_owned()).unwrap();
	assert_eq!(
		notes.net_worth_footnote.as_deref(),
		Some("1 asset value is past its update date.")
	);
	assert_eq!(
		notes.forecast_note.as_deref(),
		Some(
			"The forecast assumes no gain or loss on accounts with a value history. 1 is past its update date."
		)
	);
	let overdue = session.overdue_asset_values(TODAY.to_owned()).unwrap();
	assert_eq!(overdue.len(), 1);
	perform(
		&session,
		Command::UpdateAssetValues {
			values: vec![AccountValue {
				account_id: brokerage.clone(),
				value: 1_010_000,
			}],
			rates: Vec::new(),
			today: TODAY.to_owned(),
		},
	);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Update Values")
	);
	assert!(
		session
			.overdue_asset_values(TODAY.to_owned())
			.unwrap()
			.is_empty()
	);
	perform(
		&session,
		Command::SetAssetValueCadence {
			account_id: brokerage.clone(),
			cadence: ValueCadence::Off,
		},
	);
	assert!(
		!session
			.asset_value_status(brokerage, "2099-12-31".to_owned())
			.unwrap()
			.overdue
	);
}

/// VT-22 and VAL-13.1: Wrapped carries E5 and the count of values past
/// their update date at the end of the period.
#[test]
fn wrapped_carries_changes_in_asset_value_vt22() {
	let Master { session, .. } = master("wrapped");
	let wrapped = block_on(session.wrapped(2098, TODAY.to_owned(), CancelToken::new())).unwrap();
	assert_eq!(wrapped.changes_in_asset_value, 20_000);
	assert_eq!(wrapped.assets_past_update_at_end, 1);
}

/// VAL-9.3: no change figure for a valued account.
#[test]
fn a_valued_account_has_no_change_figure() {
	let Master {
		session,
		brokerage,
		checking,
		..
	} = master("change-figure");
	let history = session
		.balance_history(brokerage, "2098-01-01".to_owned(), TODAY.to_owned())
		.unwrap();
	assert_eq!(history.change, None);
	assert!(
		history
			.points
			.iter()
			.any(|point| point.date == "2098-01-31" && point.balance == 1_050_000)
	);
	let _ = checking;
}

fn investment_statement(as_of: &str, positions: &[&str], cash: &str, currency: &str) -> Vec<u8> {
	let positions: String = positions
		.iter()
		.map(|value| format!("<POSMF><INVPOS><SECID><UNIQUEID>1<UNIQUEIDTYPE>CUSIP</SECID><HELDINACCT>CASH<POSTYPE>LONG<UNITS>1<UNITPRICE>{value}<MKTVAL>{value}<DTPRICEASOF>{as_of}</INVPOS></POSMF>"))
		.collect();
	format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\n\n<OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><TRNUID>1<INVSTMTRS><DTASOF>{as_of}<CURDEF>{currency}<INVACCTFROM><BROKERID>broker<ACCTID>42</INVACCTFROM><INVPOSLIST>{positions}</INVPOSLIST><INVBAL><AVAILCASH>{cash}<MARGINBALANCE>5000.00<SHORTBALANCE>0</INVBAL></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1></OFX>"
	)
	.into_bytes()
}

/// VAL-10.1 to VAL-10.3: an OFX investment statement sets the value once.
#[test]
fn a_statement_sets_the_value_and_the_same_file_twice_changes_nothing() {
	let Master {
		session, brokerage, ..
	} = master("statement");
	let file = investment_statement("20980331", &["10000.0050", "500.00"], "250.004", "USD");
	let read = session
		.asset_statement_value(brokerage.clone(), file.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(read.date.as_deref(), Some("2098-03-31"));
	assert_eq!(
		read.value,
		Some(1_075_001),
		"summed exactly, rounded once; margin isn't cash"
	);
	assert_eq!((read.replaces_line, read.unchanged), (None, false));
	perform(
		&session,
		Command::SetStatementValue {
			account_id: brokerage.clone(),
			date: read.date.clone().unwrap(),
			value: read.value.unwrap(),
			today: TODAY.to_owned(),
		},
	);
	let saved = session.asset_values(brokerage.clone()).unwrap();
	let value = saved
		.iter()
		.find(|value| value.date == "2098-03-31")
		.unwrap();
	assert_eq!(
		(value.value, value.source),
		(1_075_001, veritas_ffi::ValueSource::Statement)
	);

	let again = session
		.asset_statement_value(brokerage.clone(), file, TODAY.to_owned())
		.unwrap();
	assert!(
		again.unchanged,
		"VAL-10.3: the same file twice changes nothing"
	);
	session
		.perform(Command::SetStatementValue {
			account_id: brokerage.clone(),
			date: "2098-03-31".to_owned(),
			value: 1_075_001,
			today: TODAY.to_owned(),
		})
		.unwrap();
	assert_eq!(session.asset_values(brokerage.clone()).unwrap(), saved);

	let newer = investment_statement("20980331", &["11000.00"], "0", "USD");
	let read = session
		.asset_statement_value(brokerage.clone(), newer, TODAY.to_owned())
		.unwrap();
	assert_eq!(
		read.replaces_line.as_deref(),
		Some("Value on Mar 31, 2098 changes from 10,750.01 to 11,000.00.")
	);
	session.undo().unwrap();
	assert!(
		session
			.asset_values(brokerage.clone())
			.unwrap()
			.iter()
			.all(|value| value.date != "2098-03-31"),
		"the second save added no undo step, so one undo removes the statement's value"
	);
}

/// VAL-10.2: another currency is refused. VAL-10.1: a value below 0 is not
/// recorded, and the file isn't refused.
#[test]
fn a_statement_in_another_currency_is_refused_and_one_below_zero_has_no_value() {
	let Master {
		session, brokerage, ..
	} = master("statement-refused");
	perform(
		&session,
		Command::SetCurrency {
			code: "USD".to_owned(),
		},
	);
	let euros = investment_statement("20980331", &["10.00"], "0", "EUR");
	match session.asset_statement_value(brokerage.clone(), euros, TODAY.to_owned()) {
		Err(FfiError::Invalid { message }) => assert_eq!(
			message,
			"We didn't import this statement because it's in EUR and the budget is in USD."
		),
		other => panic!("expected a refusal, got {other:?}"),
	}
	let short = investment_statement("20980331", &["300.00", "-500.00"], "0", "USD");
	let read = session
		.asset_statement_value(brokerage, short, TODAY.to_owned())
		.unwrap();
	assert_eq!(read.value, None);
	assert_eq!(
		read.below_zero_line.as_deref(),
		Some(
			"This statement's value is -$200.00, which is below 0, so we won't record it. You can still import its deposits and withdrawals."
		)
	);
}

fn statement_with_cash(legs: &str) -> Vec<u8> {
	format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\n\n<OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><TRNUID>1<INVSTMTRS><DTASOF>20980331<CURDEF>USD<INVACCTFROM><BROKERID>broker<ACCTID>42</INVACCTFROM><INVTRANLIST><DTSTART>20980301<DTEND>20980331{legs}</INVTRANLIST><INVPOSLIST><POSMF><INVPOS><SECID><UNIQUEID>1<UNIQUEIDTYPE>CUSIP</SECID><HELDINACCT>CASH<POSTYPE>LONG<UNITS>1<UNITPRICE>11000.00<MKTVAL>11000.00<DTPRICEASOF>20980331</INVPOS></POSMF></INVPOSLIST><INVBAL><AVAILCASH>0<MARGINBALANCE>0<SHORTBALANCE>0</INVBAL></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1></OFX>"
	)
	.into_bytes()
}

fn cash_leg(kind: &str, posted: &str, amount: &str, id: &str) -> String {
	format!(
		"<INVBANKTRAN><STMTTRN><TRNTYPE>{kind}<DTPOSTED>{posted}<TRNAMT>{amount}<FITID>{id}<NAME>Transfer</STMTTRN><SUBACCTFUND>CASH</INVBANKTRAN>"
	)
}

/// VAL-10.4 and VAL-10.5 (VT-20): an investment statement imported into a
/// valued account brings its deposits and withdrawals through the D86
/// review, leaves dividends inside the account out, shows the net-cash
/// line, and writes the legs and the value in one undo step.
#[test]
fn a_statement_import_brings_cash_legs_and_the_value_in_one_step_vt20() {
	let Master {
		_scratch,
		session,
		checking,
		brokerage,
	} = master("statement-import");
	let from_checking = session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(checking.as_str()))
		.unwrap()
		.id;
	add(
		&session,
		&brokerage,
		"2098-03-20",
		5_000,
		Some(from_checking),
	);
	let file = statement_with_cash(&format!(
		"{}{}{}",
		cash_leg("DEP", "20980318", "50.00", "d1"),
		cash_leg("DEP", "20980310", "100.00", "d2"),
		cash_leg("DIV", "20980325", "12.00", "v1"),
	));
	let request = veritas_ffi::ImportRequest {
		file: file.clone(),
		file_name: "broker.qfx".to_owned(),
		account_id: brokerage.clone(),
		statement: 0,
		date_order: None,
		today: TODAY.to_owned(),
	};
	let preview = block_on(session.import_preview(request.clone(), CancelToken::new())).unwrap();
	let statuses: Vec<(i64, bool)> = preview
		.rows
		.iter()
		.map(|row| {
			(
				row.amount,
				matches!(row.status, veritas_ffi::ImportRowStatus::New),
			)
		})
		.collect();
	assert_eq!(
		statuses,
		vec![(5_000, false), (10_000, true)],
		"the 50.00 leg is offered as a match for the typed transfer; the dividend isn't staged"
	);
	assert!(
		preview
			.losses
			.contains(&"1 entry inside the account was not imported.".to_owned())
	);
	let value = preview.statement_value.clone().unwrap();
	assert_eq!(value.date.as_deref(), Some("2098-03-31"));
	assert_eq!(value.value, Some(1_100_000));
	assert_eq!(preview.already_imported, None);
	assert_eq!(
		value.moved_line.as_deref(),
		Some(
			"Money in minus money out is 150.00 on the statement, and 50.00 for the transfers already recorded in this account on those dates."
		)
	);

	let link = preview
		.rows
		.iter()
		.find_map(|row| match &row.status {
			veritas_ffi::ImportRowStatus::Matched { existing, .. } => {
				Some(veritas_ffi::ImportChoice {
					row: row.index,
					action: veritas_ffi::ImportRowAction::Attach,
					existing: Some(existing.transaction_id.clone()),
					toward: None,
				})
			}
			_ => None,
		})
		.unwrap();
	let before = (balance(&session, &brokerage), balance(&session, &checking));
	perform(
		&session,
		Command::ImportTransactions {
			request: request.clone(),
			choices: vec![link],
			mark_cleared: false,
			confirm_currency: false,
			value: Some(veritas_ffi::ImportValue {
				date: "2098-03-31".to_owned(),
				value: 1_100_000,
			}),
		},
	);
	let saved = session.asset_values(brokerage.clone()).unwrap();
	let stated = saved
		.iter()
		.find(|value| value.date == "2098-03-31")
		.unwrap();
	assert_eq!(
		(stated.value, stated.source),
		(1_100_000, veritas_ffi::ValueSource::Statement)
	);
	let march = changes(&session, &brokerage)
		.into_iter()
		.find(|(date, ..)| date == "2098-03-31")
		.unwrap();
	assert_eq!(
		march.2,
		1_100_000 - 1_000_000 - 5_000 - 10_000,
		"the value always wins; the added deposit only moves M_i"
	);

	let again = block_on(session.import_preview(request.clone(), CancelToken::new())).unwrap();
	assert!(
		again
			.rows
			.iter()
			.all(|row| !matches!(row.status, veritas_ffi::ImportRowStatus::New)),
		"the same file twice adds no row"
	);
	assert!(again.statement_value.unwrap().unchanged);
	assert_eq!(
		again.already_imported.as_deref(),
		Some("This file is already imported. Its rows and its value are in the budget.")
	);

	session.undo().unwrap();
	assert_eq!(
		(balance(&session, &brokerage), balance(&session, &checking)),
		before
	);
	assert!(
		session
			.asset_values(brokerage.clone())
			.unwrap()
			.iter()
			.all(|value| value.date != "2098-03-31"),
		"one undo takes back the legs and the value together"
	);
}

/// VAL-10: a statement that states a value goes only into an account that
/// takes one.
#[test]
fn a_statement_import_into_a_budget_account_is_refused() {
	let Master {
		session, checking, ..
	} = master("statement-import-budget");
	let request = veritas_ffi::ImportRequest {
		file: statement_with_cash(""),
		file_name: "broker.qfx".to_owned(),
		account_id: checking,
		statement: 0,
		date_order: None,
		today: TODAY.to_owned(),
	};
	match block_on(session.import_preview(request, CancelToken::new())) {
		Err(FfiError::Invalid { message }) => assert_eq!(
			message,
			"A budget account's balance comes from its transactions, so use Reconcile to match a statement."
		),
		other => panic!("expected a refusal, got {other:?}"),
	}
}

fn csv_request(
	account: &str,
	file: &str,
	roles: Vec<Option<veritas_ffi::CsvRole>>,
) -> veritas_ffi::CsvImportRequest {
	veritas_ffi::CsvImportRequest {
		file: file.as_bytes().to_vec(),
		file_name: "holdings.csv".to_owned(),
		mapping: veritas_ffi::CsvMapping {
			delimiter: Some(veritas_ffi::CsvDelimiter::Comma),
			has_header: true,
			skip_first: 0,
			skip_last: 0,
			roles,
			date_format: Some(veritas_ffi::CsvDateFormat::YearMonthDay),
			decimal_mark: veritas_ffi::CsvDecimalMark::Point,
			reverse_signs: false,
			tag_separator: veritas_ffi::CsvTagSeparator::Comma,
			preset: None,
		},
		tag_excluded: false,
		target_account_id: Some(account.to_owned()),
		accounts: Vec::new(),
		categories: Vec::new(),
		today: TODAY.to_owned(),
	}
}

fn csv_preview(
	session: &Session,
	request: &veritas_ffi::CsvImportRequest,
) -> Result<veritas_ffi::CsvImportPreview, FfiError> {
	block_on(session.csv_import_preview(request.clone(), Vec::new(), CancelToken::new()))
}

/// CSV-4.12: a brokerage CSV sets the value through the D86 mapper. A
/// holdings file sums its positions on the latest date and needs no amount
/// column; an account value column must agree on that date.
#[test]
fn a_csv_value_column_sets_the_value_with_the_rows() {
	use veritas_ffi::CsvRole::{AccountValue, Amount, Date, Payee, PositionValue};
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("csv-value");
	let holdings =
		"Date,Symbol,Value\n2098-03-31,AAA,6000.00\n2098-03-31,BBB,5000.50\n2098-02-28,AAA,1.00\n";
	let request = csv_request(
		&brokerage,
		holdings,
		vec![Some(Date), None, Some(PositionValue)],
	);
	let preview = csv_preview(&session, &request).unwrap();
	assert_eq!(
		preview.summary.rows_in_file, 0,
		"no amount column stages no rows"
	);
	let value = preview.statement_value.unwrap();
	assert_eq!(
		(value.date.as_deref(), value.value, value.summed_rows),
		(Some("2098-03-31"), Some(1_100_050), Some(2))
	);
	perform(
		&session,
		Command::ImportCsv {
			request,
			choices: Vec::new(),
			mark_cleared: false,
			batch: "holdings".to_owned(),
			value: Some(veritas_ffi::ImportValue {
				date: "2098-03-31".to_owned(),
				value: 1_100_050,
			}),
		},
	);
	let stated = session
		.asset_values(brokerage.clone())
		.unwrap()
		.into_iter()
		.find(|value| value.date == "2098-03-31")
		.unwrap();
	assert_eq!(
		(stated.value, stated.source),
		(1_100_050, veritas_ffi::ValueSource::Statement)
	);

	let history = "Date,Description,Amount,Account value\n2098-04-10,Deposit,250.00,11250.00\n2098-04-30,Fee,-1.00,11300.00\n2098-04-30,Dividend,3.00,11300.00\n";
	let request = csv_request(
		&brokerage,
		history,
		vec![Some(Date), Some(Payee), Some(Amount), Some(AccountValue)],
	);
	let preview = csv_preview(&session, &request).unwrap();
	assert_eq!(preview.summary.rows_in_file, 3);
	let value = preview.statement_value.unwrap();
	assert_eq!(
		(value.date.as_deref(), value.value, value.summed_rows),
		(Some("2098-04-30"), Some(1_130_000), None)
	);

	let disagreeing = "Date,Account value\n2098-04-30,11300.00\n2098-04-30,11000.00\n";
	let request = csv_request(
		&brokerage,
		disagreeing,
		vec![Some(Date), Some(AccountValue)],
	);
	match csv_preview(&session, &request) {
		Err(FfiError::Invalid { message }) => {
			assert_eq!(
				message,
				"The value column has different values on Apr 30, 2098."
			);
		}
		other => panic!("expected a refusal, got {other:?}"),
	}
}

/// VAL-12.6: reconcile on a valued account counts derived rows in the
/// cleared balance, finishes without locking them, and offers no adjustment.
#[test]
fn a_valued_account_reconciles_without_locking_its_value_updates() {
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("reconcile");
	let state = session.reconciliation(brokerage.clone(), 0).unwrap();
	assert!(
		!state.offers_adjustment,
		"Update Value fixes a difference, so no adjustment is offered"
	);
	let cleared = state.cleared;
	assert_eq!(
		cleared, 1_000_000,
		"the derived rows bring the cleared balance to the value"
	);
	perform(
		&session,
		Command::FinishReconcile {
			account_id: brokerage.clone(),
			statement_balance: cleared,
		},
	);
	assert_eq!(
		refused(
			&session,
			Command::AddReconcileAdjustment {
				account_id: brokerage.clone(),
				statement_balance: cleared + 100,
			},
		),
		"This account's balance is its value, so use Update Value to fix a difference."
	);
	assert_eq!(
		changes(&session, &brokerage)
			.into_iter()
			.map(|(_, _, change, _)| change)
			.collect::<Vec<_>>(),
		vec![30_000, -10_000],
		"the value updates are still derived from the values"
	);
}

fn transfer_payee(session: &Session, account: &str) -> String {
	session
		.payees()
		.unwrap()
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_deref() == Some(account))
		.unwrap()
		.id
}

/// VT-24 (V-6 and V-7) and VAL-8.4: a sale and a value on the same date.
/// A sale above the last value leaves the car below 0 and asks for its
/// value; a value of 0 that day corrects it. A sale-price value on the
/// sale date is the wrong entry the spec warns about.
#[test]
fn a_sale_and_a_value_on_the_same_day_vt24() {
	let Master {
		_scratch,
		session,
		checking,
		..
	} = master("sale");
	let to_checking = transfer_payee(&session, &checking);
	let car = new_account(&session, "Car", NewAccountKind::Vehicle);
	add(
		&session,
		&car,
		"2097-01-20",
		50_000,
		Some(to_checking.clone()),
	);
	set_value(&session, &car, "2097-12-31", 42_000);
	let sale = add(
		&session,
		&car,
		"2098-02-10",
		-40_000,
		Some(to_checking.clone()),
	);
	assert!(
		session.value_below_zero(sale).unwrap().is_empty(),
		"V-6: 2,000 is left, so nothing asks"
	);
	set_value(&session, &car, "2098-02-10", 0);
	assert_eq!(
		changes(&session, &car)
			.into_iter()
			.map(|(date, _, change, _)| (date, change))
			.collect::<Vec<_>>(),
		[
			("2097-12-31".to_owned(), -8_000),
			("2098-02-10".to_owned(), -2_000)
		]
	);
	set_value(&session, &car, "2098-02-10", 40_000);
	assert_eq!(
		changes(&session, &car)[1].2,
		38_000,
		"a sale-price value on the sale date is A = 38,000"
	);
	assert_eq!(
		balance(&session, &car),
		40_000,
		"and CAR ends the day at 40,000"
	);

	let second = new_account(&session, "Second car", NewAccountKind::Vehicle);
	add(
		&session,
		&second,
		"2097-01-20",
		50_000,
		Some(to_checking.clone()),
	);
	set_value(&session, &second, "2097-12-31", 42_000);
	let from_checking = add(
		&session,
		&checking,
		"2098-02-10",
		45_000,
		Some(transfer_payee(&session, &second)),
	);
	let prompts = session.value_below_zero(from_checking).unwrap();
	assert_eq!(prompts.len(), 1, "only the valued leg asks");
	assert_eq!(
		(prompts[0].account_id.as_str(), prompts[0].date.as_str()),
		(second.as_str(), "2098-02-10")
	);
	assert_eq!(
		prompts[0].message,
		"This leaves Second car below 0. What is it worth after this move? Enter 0 if it's gone."
	);
	assert_eq!(balance(&session, &second), -3_000, "V-7 before an update");
	set_value(&session, &second, "2098-02-10", 0);
	assert_eq!(changes(&session, &second)[1].2, 3_000, "V-7: A = +3,000");
}

/// VAL-8.4 for a sale split between a valued account and something else.
#[test]
fn a_split_sale_asks_once_for_each_valued_account() {
	let Master {
		_scratch,
		session,
		checking,
		..
	} = master("split-sale");
	let to_checking = transfer_payee(&session, &checking);
	let valued = |name: &str| {
		let account = new_account(&session, name, NewAccountKind::Vehicle);
		let paid = Some(to_checking.clone());
		add(&session, &account, "2097-01-20", 50_000, paid);
		set_value(&session, &account, "2097-12-31", 42_000);
		account
	};
	let sale = "7c1f7a52-1f0e-4b55-9a44-0c5a2f6d1e90".to_owned();
	let (car, boat) = (valued("Car"), valued("Boat"));
	let line = |account: Option<&str>, amount: i64| SplitLineDraft {
		id: None,
		amount,
		payee_id: account.map(|account| transfer_payee(&session, account)),
		payee_name: None,
		category_id: None,
		notes: None,
	};
	let deposit = |splits: Vec<SplitLineDraft>| TransactionDraft {
		id: Some(sale.clone()),
		account_id: checking.clone(),
		date: "2098-02-10".to_owned(),
		amount: splits.iter().map(|line| line.amount).sum(),
		payee_id: None,
		payee_name: None,
		category_id: None,
		notes: None,
		cleared: true,
		splits,
	};
	let asked = |sale: &str| {
		let prompts = session.value_below_zero(sale.to_owned()).unwrap();
		let prompts = prompts
			.into_iter()
			.map(|below| (below.account_id, below.date));
		prompts.collect::<Vec<_>>()
	};
	let on = |account: &str| (account.to_owned(), "2098-02-10".to_owned());

	let transaction = deposit(vec![line(Some(&car), 40_000), line(None, 1_500)]);
	perform(&session, Command::AddTransaction { transaction });
	assert_eq!(asked(&sale), [], "2,000 is left");

	let edit = |splits| {
		perform(
			&session,
			Command::EditTransaction {
				transaction_id: sale.clone(),
				transaction: deposit(splits),
			},
		);
	};
	edit(vec![line(Some(&car), 45_000), line(None, 1_500)]);
	assert_eq!(asked(&sale), [on(&car)]);
	edit(vec![
		line(Some(&car), 21_500),
		line(Some(&car), 21_500),
		line(Some(&boat), 43_000),
		line(None, 1_500),
	]);
	assert_eq!(asked(&sale), [on(&car), on(&boat)], "two lines ask once");
	edit(vec![line(Some(&boat), 43_000), line(None, 1_500)]);
	assert_eq!(asked(&sale), [on(&boat)]);
}

/// VAL-5.4: "Changes in asset value" drills to its rows by account, each
/// derived row reading "Value update".
#[test]
fn the_equity_drilldown_lists_value_updates_by_name() {
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("equity-drill");
	let rows = block_on(session.report_transactions(
		veritas_ffi::ReportDrill::OwnersEquity {
			first: "2098-01-01".to_owned(),
			last: "2098-12-31".to_owned(),
			line: veritas_ffi::EquityLine::Revaluations,
		},
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(rows.len(), 2);
	for (row, amount) in rows.iter().zip([30_000, -10_000]) {
		assert_eq!(row.account_id, brokerage);
		assert_eq!(row.payee.as_deref(), Some("Value update"));
		assert_eq!(row.notes, None);
		assert_eq!(row.amount, amount);
		assert!(row.value_update);
	}
}

fn balance(session: &Session, account: &str) -> i64 {
	session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|row| row.id == account)
		.unwrap()
		.total
}

/// An account from the Actual file, which nothing has typed (a new account
/// always gets its kind), moved off budget. `index` picks among them.
fn kind_unset(session: &Session, index: usize) -> String {
	let account = session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.filter(|row| !row.closed && !["Everyday", "Brokerage"].contains(&row.name.as_str()))
		.nth(index)
		.unwrap()
		.id;
	perform(
		session,
		Command::SetAccountOffBudget {
			account_id: account.clone(),
			off_budget: true,
			interest_category_id: None,
		},
	);
	account
}

/// VAL-8.4: a duplicated row asks as a typed row does. A loan payment never
/// asks: it must come from an on-budget account, and a loan is never valued.
#[test]
fn a_duplicate_that_leaves_a_value_below_zero_asks_and_a_loan_payment_never_can() {
	let Master {
		_scratch,
		session,
		checking,
		..
	} = master("below-zero-paths");
	let to_checking = transfer_payee(&session, &checking);
	let car = new_account(&session, "Car", NewAccountKind::Vehicle);
	add(
		&session,
		&car,
		"2097-01-20",
		50_000,
		Some(to_checking.clone()),
	);
	set_value(&session, &car, "2097-12-31", 42_000);
	let sale = add(&session, &car, "2098-02-10", -30_000, Some(to_checking));
	assert!(session.value_below_zero(sale.clone()).unwrap().is_empty());

	let copy = "5d0c7b3a-2f4e-4a61-9c8b-7e1f0a3d6b25".to_owned();
	perform(
		&session,
		Command::DuplicateTransaction {
			transaction_id: sale,
			new_id: Some(copy.clone()),
		},
	);
	let prompts = session.value_below_zero(copy).unwrap();
	assert_eq!(prompts.len(), 1);
	assert_eq!(
		(prompts[0].account_id.as_str(), prompts[0].date.as_str()),
		(car.as_str(), "2098-02-10")
	);
	session.undo().unwrap();

	let loan = new_account(&session, "Car loan", NewAccountKind::AutoLoan);
	let principal = created(
		&perform(
			&session,
			Command::CreateKindCategory {
				kind: CategoryKind::DebtPrincipal,
				name: "Car loan principal".to_owned(),
				unhide_group: false,
			},
		),
		EntityKind::Category,
	);
	let message = refused(
		&session,
		Command::RecordLoanPayment {
			payment: LoanPaymentDraft {
				id: Some("8a4e2d1f-6b3c-4e7a-b9d0-2c5f1e8a7b43".to_owned()),
				from_account_id: car.clone(),
				loan_account_id: loan,
				date: "2098-02-20".to_owned(),
				total: 15_000,
				interest: 0,
				escrow: 0,
				fees: 0,
				principal_category_id: principal,
				interest_category_id: None,
				escrow_category_id: None,
				fees_category_id: None,
				notes: None,
				cleared: true,
				fund_principal: false,
				sides: Vec::new(),
			},
		},
	);
	assert_eq!(message, "Pay the loan from an on-budget account.");
	assert_eq!(balance(&session, &car), 12_000, "nothing was written");
}

/// VT-32: the first value on a kind-unset account sets kind Asset in the
/// same step, and one undo reverts both; one with a negative balance is refused.
#[test]
fn a_first_value_on_a_kind_unset_account_is_one_step_vt32() {
	let Master { session, .. } = master("kind-unset");
	let account = kind_unset(&session, 0);
	let held = balance(&session, &account);
	add(&session, &account, "2098-01-05", held.abs() + 50_000, None);
	let worth = balance(&session, &account);
	let before = session
		.account_type(account.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!(before.label, None, "nothing typed it");
	assert!(
		session
			.asset_value_status(account.clone(), TODAY.to_owned())
			.unwrap()
			.eligible
	);
	set_value(&session, &account, "2098-03-31", worth + 10_000);
	assert_eq!(
		changes(&session, &account),
		[("2098-03-31".to_owned(), worth + 10_000, 10_000, false)]
	);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Set Account Type"),
		"VAL-2.1 points at the Set account type step"
	);
	session.undo().unwrap();
	assert!(changes(&session, &account).is_empty());
	assert_eq!(
		session
			.account_type(account.clone(), TODAY.to_owned())
			.unwrap(),
		before,
		"one undo reverts the value and the kind together"
	);

	let owed = kind_unset(&session, 1);
	let held = balance(&session, &owed);
	add(&session, &owed, "2098-01-05", -(held.abs() + 50_000), None);
	assert_eq!(
		refused(
			&session,
			Command::SetAssetValue {
				account_id: owed.clone(),
				date: "2098-03-31".to_owned(),
				value: 0,
				note: None,
				today: TODAY.to_owned(),
			}
		),
		"Set the account type first."
	);
	assert!(changes(&session, &owed).is_empty());
}

/// VT-34 and V-14: deleting the opening value keeps it as a real starting
/// balance when anything else is on the account, so no later change moves.
#[test]
fn deleting_the_opening_value_keeps_a_starting_balance_vt34() {
	let Master { session, .. } = master("opening");
	let house = new_account(&session, "House", NewAccountKind::Property);
	set_value(&session, &house, "2098-01-10", 30_000_000);
	assert_eq!(
		changes(&session, &house),
		[("2098-01-10".to_owned(), 30_000_000, 30_000_000, true)]
	);
	add(&session, &house, "2098-02-01", 500_000, None);
	set_value(&session, &house, "2098-03-31", 31_000_000);
	let later = changes(&session, &house)[1].clone();
	let opening = value_id(&session, &house, "2098-01-10");
	assert_eq!(
		session
			.asset_value_delete_preview(opening.clone(), TODAY.to_owned())
			.unwrap()
			.prompt
			.as_deref(),
		Some(
			"Deleting the opening value keeps it as the account's starting balance of 300,000.00."
		)
	);
	let held = balance(&session, &house);
	perform(&session, Command::DeleteAssetValue { value_id: opening });
	assert_eq!(
		balance(&session, &house),
		held,
		"the balance on and after D1 is unchanged"
	);
	assert_eq!(
		changes(&session, &house),
		[later],
		"no later change in value moves"
	);
}

fn sheet_place(session: &Session, account: &str, as_of: &str) -> Option<(&'static str, i64)> {
	let sheet = block_on(session.balance_sheet(as_of.to_owned(), CancelToken::new())).unwrap();
	let find = |sections: &[veritas_ffi::SheetSection]| {
		sections
			.iter()
			.flat_map(|section| section.accounts.iter())
			.find(|line| line.account_id == account)
			.map(|line| line.amount)
	};
	find(&sheet.assets)
		.map(|amount| ("assets", amount))
		.or_else(|| find(&sheet.liabilities).map(|amount| ("liabilities", amount)))
}

fn equity(session: &Session, first: &str, last: &str) -> veritas_ffi::OwnersEquity {
	block_on(session.owners_equity(first.to_owned(), last.to_owned(), CancelToken::new())).unwrap()
}

fn sidebar_group(session: &Session, account: &str) -> Option<(veritas_ffi::AccountGroup, bool)> {
	session
		.overview(TODAY.to_owned())
		.unwrap()
		.groups
		.into_iter()
		.find_map(|group| {
			group
				.accounts
				.iter()
				.find(|row| row.id == account)
				.map(|row| (group.group, row.placed_by_balance))
		})
}

/// VT-9 and V-7: a valued account has kind = Asset, so a sale above the last
/// value leaves it below 0 and its ST-9 sidebar group does not change and is
/// not placed by its balance. ST-2 still sorts the dated balance sheet by sign.
#[test]
fn a_valued_asset_below_zero_stays_an_asset_vt9() {
	let Master {
		_scratch,
		session,
		checking,
		..
	} = master("negative-asset");
	let to_checking = transfer_payee(&session, &checking);
	let car = new_account(&session, "Car", NewAccountKind::Vehicle);
	add(
		&session,
		&car,
		"2097-01-20",
		50_000,
		Some(to_checking.clone()),
	);
	set_value(&session, &car, "2097-12-31", 42_000);
	let investments = Some((veritas_ffi::AccountGroup::Investments, false));
	assert_eq!(sidebar_group(&session, &car), investments);

	add(&session, &car, "2098-02-10", -45_000, Some(to_checking));
	assert_eq!(balance(&session, &car), -3_000);
	assert_eq!(
		sidebar_group(&session, &car),
		investments,
		"ST-9.3: kind = Asset never moves group when the balance crosses zero"
	);
	assert_eq!(
		sheet_place(&session, &car, "2098-02-10"),
		Some(("liabilities", 3_000)),
		"ST-2 decides the balance sheet side by the sign on the date"
	);
	assert_eq!(
		sheet_place(&session, &car, "2098-02-09"),
		Some(("assets", 42_000))
	);
	assert!(
		session
			.asset_value_status(car.clone(), TODAY.to_owned())
			.unwrap()
			.eligible,
		"VAL-2.1: briefly negative, still eligible"
	);
	set_value(&session, &car, "2098-02-10", 0);
	assert_eq!(changes(&session, &car)[1].2, 3_000);
	assert_eq!(sidebar_group(&session, &car), investments);
}

fn import_small(scratch: &Scratch) -> Arc<Session> {
	let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
	block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.0.join("budget").display().to_string(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap()
}

fn envelope(session: &Session, income: bool) -> String {
	session
		.budget_month(
			Month {
				year: 2026,
				month: 11,
			},
			"2026-11-15".to_owned(),
		)
		.unwrap()
		.groups
		.into_iter()
		.filter(|group| group.is_income == income)
		.flat_map(|group| group.envelopes)
		.next()
		.unwrap()
		.id
}

#[derive(Debug, PartialEq)]
struct FlowFigures {
	months: veritas_ffi::NetProfitReport,
	period: String,
	cash_flow: Vec<veritas_ffi::CashFlowColumn>,
	cash_flow_range: veritas_ffi::CashFlowColumn,
	sankey: veritas_ffi::SankeyReport,
	tax: veritas_ffi::TaxSummary,
	wrapped: (i64, i64, i64, i64, i64, i64, i64),
}

fn flow_figures(session: &Session) -> FlowFigures {
	let (first, last) = (
		Month {
			year: 2098,
			month: 1,
		},
		Month {
			year: 2098,
			month: 6,
		},
	);
	let (from, to) = ("2098-01-01".to_owned(), "2098-06-30".to_owned());
	let wrapped = block_on(session.wrapped(2098, TODAY.to_owned(), CancelToken::new())).unwrap();
	FlowFigures {
		months: block_on(session.net_profit(first, last, CancelToken::new())).unwrap(),
		period: format!(
			"{:?}",
			block_on(session.net_profit_period(from.clone(), to.clone(), CancelToken::new()))
				.unwrap()
		),
		cash_flow: block_on(session.cash_flow(first, last, CancelToken::new())).unwrap(),
		cash_flow_range: block_on(session.cash_flow_statement(
			from.clone(),
			to.clone(),
			CancelToken::new(),
		))
		.unwrap(),
		sankey: block_on(session.sankey(from, to, CancelToken::new())).unwrap(),
		tax: block_on(session.tax_summary(2098, CancelToken::new())).unwrap(),
		wrapped: (
			wrapped.total_in,
			wrapped.total_out,
			wrapped.net,
			wrapped.debt_paydown,
			wrapped.savings,
			wrapped.other_categories,
			wrapped
				.top_categories
				.iter()
				.map(|category| category.total)
				.sum(),
		),
	}
}

/// VT-10, VAL-5.1 and VAL-14: every flow figure, Income and expenses,
/// Wrapped's Total in and Total out and the tax summary
/// are the same with and without the valuations, while the equity statement
/// moves by exactly the derived rows.
#[test]
fn no_valuation_figure_reaches_a_flow_report_vt10() {
	let scratch = Scratch::new("flows");
	let session = import_small(&scratch);
	let checking = new_account(&session, "Everyday", NewAccountKind::Checking);
	let brokerage = new_account(&session, "Brokerage", NewAccountKind::Investment);
	let to_checking = transfer_payee(&session, &checking);
	let (pay, groceries) = (envelope(&session, true), envelope(&session, false));
	for (account, date, amount, category) in [
		(&checking, "2098-01-05", 300_000, Some(&pay)),
		(&checking, "2098-01-10", -45_000, Some(&groceries)),
		(&checking, "2098-02-10", -12_500, Some(&groceries)),
	] {
		let draft = TransactionDraft {
			id: None,
			account_id: account.clone(),
			date: date.to_owned(),
			amount,
			payee_id: None,
			payee_name: None,
			category_id: category.cloned(),
			notes: None,
			cleared: true,
			splits: Vec::new(),
		};
		perform(&session, Command::AddTransaction { transaction: draft });
	}
	add(&session, &brokerage, "2097-12-31", 1_000_000, None);
	add(
		&session,
		&brokerage,
		"2098-01-12",
		20_000,
		Some(to_checking.clone()),
	);
	add(
		&session,
		&brokerage,
		"2098-02-15",
		-40_000,
		Some(to_checking),
	);
	let without = flow_figures(&session);
	assert_eq!(
		without.months.total.income.total, 300_000,
		"the fixture has income"
	);
	assert_eq!(without.months.total.expenses.total, 57_500, "and spending");
	let revalued = equity(&session, "2098-01-01", "2098-02-28")
		.revaluations
		.total;

	set_value(&session, &brokerage, "2098-01-31", 1_050_000);
	set_value(&session, &brokerage, "2098-02-28", 1_000_000);
	assert_eq!(
		equity(&session, "2098-01-01", "2098-02-28")
			.revaluations
			.total - revalued,
		20_000,
		"the valuations are in Changes in asset value: +30,000 and -10,000"
	);
	assert_eq!(flow_figures(&session), without);
	set_value(&session, &brokerage, "2098-03-31", 9_000_000);
	assert_eq!(flow_figures(&session), without);
}

fn house_net_worth(session: &Session, first: u32, last: u32) -> Vec<i64> {
	block_on(session.net_worth(
		Month {
			year: 2098,
			month: first,
		},
		Month {
			year: 2098,
			month: last,
		},
		CancelToken::new(),
	))
	.unwrap()
	.into_iter()
	.map(|month| month.net_worth)
	.collect()
}

/// VT-12 and VAL-6.1: between two stated values the balance graph and the
/// month-end net worth hold the last balance and step only where a record
/// is. Nothing in between is a trend.
#[test]
fn a_chart_never_draws_a_value_nobody_stated_vt12() {
	let Master {
		_scratch, session, ..
	} = master("steps");
	let before = house_net_worth(&session, 1, 12);
	let house = new_account(&session, "House", NewAccountKind::Property);
	set_value(&session, &house, "2098-01-10", 30_000_000);
	set_value(&session, &house, "2098-05-20", 31_500_000);

	let after = house_net_worth(&session, 1, 12);
	let house_share: Vec<i64> = after
		.iter()
		.zip(&before)
		.map(|(after, before)| after - before)
		.collect();
	assert_eq!(
		house_share,
		[
			30_000_000, 30_000_000, 30_000_000, 30_000_000, 31_500_000, 31_500_000, 31_500_000,
			31_500_000, 31_500_000, 31_500_000, 31_500_000, 31_500_000
		],
		"January through April stay at the first value, May holds the second"
	);

	let history = session
		.balance_history(house, "2098-01-01".to_owned(), "2098-06-30".to_owned())
		.unwrap();
	let stated = [30_000_000, 31_500_000];
	for point in &history.points {
		let expected = if point.date.as_str() < "2098-01-10" {
			0
		} else if point.date.as_str() < "2098-05-20" {
			30_000_000
		} else {
			31_500_000
		};
		assert_eq!(point.balance, expected, "{}", point.date);
		assert!(
			point.balance == 0 || stated.contains(&point.balance),
			"{} is a balance somebody stated",
			point.date
		);
	}
	assert!(
		history
			.points
			.iter()
			.any(|point| point.date == "2098-05-20" && point.balance == 31_500_000)
	);
}

/// VT-13, VAL-7.1 and VAL-7.2: the projection moves net worth only by its
/// flows, the valued account stays at its balance, and the one line under it
/// counts the overdue values with the singular and plural forms.
#[test]
fn the_forecast_holds_valued_accounts_flat_and_says_so_vt13() {
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("forecast");
	let forecast =
		block_on(session.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new())).unwrap();
	let held = forecast
		.accounts_today
		.iter()
		.find(|account| account.account_id == brokerage)
		.unwrap();
	assert_eq!(held.balance, 1_000_000);
	let mut previous = forecast.net_worth_today;
	for month in &forecast.baseline.months {
		assert_eq!(
			month.net_worth - previous,
			month.net_income,
			"{:?}: only flows move net worth, no change in value is assumed",
			month.month
		);
		previous = month.net_worth;
	}

	let held_line = "The forecast assumes no gain or loss on accounts with a value history.";
	let note = |today: &str| {
		session
			.asset_value_notes(today.to_owned())
			.unwrap()
			.forecast_note
	};
	assert_eq!(
		note(TODAY).as_deref(),
		Some(format!("{held_line} 1 is past its update date.").as_str())
	);
	assert_eq!(
		note("2098-03-28").as_deref(),
		Some(held_line),
		"due today is not overdue"
	);

	let house = new_account(&session, "House", NewAccountKind::Property);
	set_value(&session, &house, "2098-01-10", 30_000_000);
	perform(
		&session,
		Command::SetAssetValueCadence {
			account_id: house,
			cadence: ValueCadence::Monthly,
		},
	);
	assert_eq!(
		note(TODAY).as_deref(),
		Some(format!("{held_line} 2 are past their update date.").as_str())
	);
}

/// VAL-7.2: with no valued account the line is not shown.
#[test]
fn a_budget_without_values_has_no_asset_value_line_vt13() {
	let scratch = Scratch::new("no-values");
	let session = import_small(&scratch);
	let notes = session.asset_value_notes(TODAY.to_owned()).unwrap();
	assert_eq!(notes.forecast_note, None);
	assert_eq!(notes.net_worth_footnote, None);
}

/// VT-25 and VAL-4.2: a real row dated on or before the first value turns
/// the opening value into a change in value, deleting it turns it back, and
/// the balance on that date is the value both times.
#[test]
fn the_opening_value_flips_with_a_real_row_before_it_vt25() {
	let Master {
		_scratch, session, ..
	} = master("flip");
	let house = new_account(&session, "House", NewAccountKind::Property);
	set_value(&session, &house, "2098-03-01", 30_000_000);
	let on_first_day = |session: &Session| sheet_place(session, &house, "2098-03-01");
	let year = |session: &Session| {
		let statement = equity(session, "2098-03-01", "2098-12-31");
		(
			statement.starting_balances.total,
			statement.revaluations.total,
		)
	};
	let before = year(&session);
	assert_eq!(
		changes(&session, &house),
		[("2098-03-01".to_owned(), 30_000_000, 30_000_000, true)]
	);
	assert_eq!(on_first_day(&session), Some(("assets", 30_000_000)));

	let row = "0b6f2c1e-7a54-4d1b-9e0a-5c3d2f1a8b77".to_owned();
	perform(
		&session,
		Command::AddTransaction {
			transaction: TransactionDraft {
				id: Some(row.clone()),
				account_id: house.clone(),
				date: "2098-02-01".to_owned(),
				amount: 500_000,
				payee_id: None,
				payee_name: None,
				category_id: None,
				notes: None,
				cleared: true,
				splits: Vec::new(),
			},
		},
	);
	assert_eq!(
		changes(&session, &house),
		[("2098-03-01".to_owned(), 30_000_000, 29_500_000, false)],
		"A1 = V1 - B1, now an adjustment"
	);
	assert_eq!(on_first_day(&session), Some(("assets", 30_000_000)));
	let flipped = year(&session);
	assert_eq!(
		flipped.0 - before.0,
		-30_000_000,
		"E3 loses the opening value"
	);
	assert_eq!(flipped.1 - before.1, 29_500_000, "E5 gains A1");

	perform(
		&session,
		Command::DeleteTransactions {
			transaction_ids: vec![row],
		},
	);
	assert_eq!(
		changes(&session, &house),
		[("2098-03-01".to_owned(), 30_000_000, 30_000_000, true)]
	);
	assert_eq!(on_first_day(&session), Some(("assets", 30_000_000)));
	assert_eq!(year(&session), before);
}

/// VT-29 and VAL-2.6: closing BRK (V-13) leaves its values and derived rows
/// in the sheet and in Changes in asset value, labeled closed.
#[test]
fn a_closed_accounts_values_stay_in_historical_reports_vt29() {
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("closed-history");
	let line = |as_of: &str| {
		block_on(session.balance_sheet(as_of.to_owned(), CancelToken::new()))
			.unwrap()
			.assets
			.into_iter()
			.flat_map(|section| section.accounts)
			.find(|line| line.account_id == brokerage)
			.map(|line| (line.amount, line.closed, line.updated_caption))
	};
	let open = line("2098-02-28");
	assert_eq!(
		open,
		Some((1_000_000, false, Some("Updated Feb 28".to_owned())))
	);
	perform(
		&session,
		Command::CloseValuedAccount {
			account_id: brokerage.clone(),
			date: "2098-03-10".to_owned(),
			value: 990_000,
			today: TODAY.to_owned(),
		},
	);
	assert_eq!(
		line("2098-02-28"),
		Some((1_000_000, true, Some("Updated Feb 28".to_owned()))),
		"a past date still shows the value, now labeled closed"
	);
	assert_eq!(
		line("2098-03-31"),
		Some((990_000, true, Some("Updated Mar 10".to_owned())))
	);
	let statement = equity(&session, "2098-01-01", "2098-03-31");
	assert_eq!(
		statement.revaluations.total, 10_000,
		"+30,000, -10,000 and the closing -10,000"
	);
	let rows = block_on(session.report_transactions(
		veritas_ffi::ReportDrill::OwnersEquity {
			first: "2098-01-01".to_owned(),
			last: "2098-03-31".to_owned(),
			line: veritas_ffi::EquityLine::Revaluations,
		},
		CancelToken::new(),
	))
	.unwrap();
	let amounts: Vec<(i64, bool)> = rows
		.iter()
		.map(|row| (row.amount, row.value_update))
		.collect();
	assert_eq!(amounts, [(30_000, true), (-10_000, true), (-10_000, true)]);
}

fn statement_below_zero(value: &str) -> Vec<u8> {
	format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\n\n<OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><TRNUID>1<INVSTMTRS><DTASOF>20980331<CURDEF>USD<INVACCTFROM><BROKERID>broker<ACCTID>42</INVACCTFROM><INVTRANLIST><DTSTART>20980301<DTEND>20980331{}</INVTRANLIST><INVPOSLIST><POSSTOCK><INVPOS><SECID><UNIQUEID>1<UNIQUEIDTYPE>CUSIP</SECID><HELDINACCT>CASH<POSTYPE>LONG<UNITS>1<UNITPRICE>400.00<MKTVAL>400.00<DTPRICEASOF>20980331</INVPOS></POSSTOCK><POSSTOCK><INVPOS><SECID><UNIQUEID>2<UNIQUEIDTYPE>CUSIP</SECID><HELDINACCT>CASH<POSTYPE>SHORT<UNITS>1<UNITPRICE>{value}<MKTVAL>{value}<DTPRICEASOF>20980331</INVPOS></POSSTOCK></INVPOSLIST><INVBAL><AVAILCASH>100.00<MARGINBALANCE>0<SHORTBALANCE>0</INVBAL></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1></OFX>",
		cash_leg("DEP", "20980315", "500.00", "d1"),
	)
	.into_bytes()
}

/// What says whether an account's kind is set: its label and the reason its
/// type reads as it does.
fn kind_line(session: &Session, account: &str) -> (Option<String>, String) {
	let shown = session
		.account_type(account.to_owned(), TODAY.to_owned())
		.unwrap();
	(shown.label, shown.reason)
}

/// V-16 and VT-38: a statement whose shorts put its value below 0 still
/// imports its cash legs. No value is saved and no kind is set, the field
/// starts empty, a typed value is saved with the legs in one undo step, and
/// a typed value below 0 is refused.
#[test]
fn a_statement_below_zero_imports_its_legs_without_a_value_vt38() {
	let Master {
		_scratch, session, ..
	} = master("statement-below-zero");
	let brk = kind_unset(&session, 0);
	let held = balance(&session, &brk);
	add(&session, &brk, "2098-01-05", 30_000 - held, None);
	let kind_before = kind_line(&session, &brk);
	assert_eq!(kind_before.0, None);
	let request = veritas_ffi::ImportRequest {
		file: statement_below_zero("700.00"),
		file_name: "broker.qfx".to_owned(),
		account_id: brk.clone(),
		statement: 0,
		date_order: None,
		today: TODAY.to_owned(),
	};
	let preview = block_on(session.import_preview(request.clone(), CancelToken::new())).unwrap();
	let value = preview.statement_value.clone().unwrap();
	assert_eq!(value.date.as_deref(), Some("2098-03-31"));
	assert_eq!(
		value.value, None,
		"the field starts empty, never at the sum or 0"
	);
	assert_eq!(
		value.below_zero_line.as_deref(),
		Some(
			"This statement's value is -200.00, which is below 0, so we won't record it. You can still import its deposits and withdrawals."
		)
	);
	assert_eq!((value.replaces_line, value.unchanged), (None, false));
	assert_eq!(
		value.moved_line.as_deref(),
		Some(
			"Money in minus money out is 500.00 on the statement, and 0.00 for the transfers already recorded in this account on those dates."
		)
	);
	assert!(
		preview
			.losses
			.contains(&"1 short position counts against the value.".to_owned()),
		"VAL-10.8's line still prints: {:?}",
		preview.losses
	);
	assert_eq!(preview.rows.len(), 1);

	let import = |value: Option<i64>| Command::ImportTransactions {
		request: request.clone(),
		choices: Vec::new(),
		mark_cleared: false,
		confirm_currency: false,
		value: value.map(|value| veritas_ffi::ImportValue {
			date: "2098-03-31".to_owned(),
			value,
		}),
	};
	perform(&session, import(None));
	assert_eq!(balance(&session, &brk), 80_000, "30000 + the 50000 leg");
	assert!(changes(&session, &brk).is_empty(), "no valuation is saved");
	assert_eq!(
		kind_line(&session, &brk),
		kind_before,
		"no value, so the kind stays unset"
	);
	assert_eq!(
		session.state().unwrap().undo_name.as_deref(),
		Some("Import Transactions")
	);
	let again = block_on(session.import_preview(request.clone(), CancelToken::new())).unwrap();
	assert_eq!(
		again.already_imported.as_deref(),
		Some("This file is already imported. Every row in it is in the budget.")
	);
	session.undo().unwrap();
	assert_eq!(balance(&session, &brk), 30_000);

	assert_eq!(
		refused(&session, import(Some(-1))),
		"A value can't be below 0."
	);
	assert_eq!(
		balance(&session, &brk),
		30_000,
		"a refused value imports nothing"
	);

	perform(&session, import(Some(25_000)));
	let saved = session.asset_values(brk.clone()).unwrap();
	let stated = saved
		.iter()
		.find(|value| value.date == "2098-03-31")
		.unwrap();
	assert_eq!(
		(stated.value, stated.change, stated.source),
		(25_000, 25_000 - 80_000, veritas_ffi::ValueSource::Statement),
		"A = 25000 - (30000 + 50000)"
	);
	assert_ne!(
		kind_line(&session, &brk),
		kind_before,
		"a saved value pins the kind"
	);
	session.undo().unwrap();
	assert_eq!(balance(&session, &brk), 30_000);
	assert!(
		changes(&session, &brk).is_empty(),
		"one undo takes back the legs and the value"
	);
	assert_eq!(kind_line(&session, &brk), kind_before);
}

/// VT-38's CSV half: an account value column below 0 imports the rows and
/// leaves the value field empty with the same line.
#[test]
fn a_csv_value_column_below_zero_imports_the_rows_without_a_value_vt38() {
	use veritas_ffi::CsvRole::{AccountValue, Amount, Date, Payee};
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("csv-below-zero");
	let before = balance(&session, &brokerage);
	let history = "Date,Description,Amount,Account value\n2098-04-10,Deposit,250.00,-75.00\n";
	let request = csv_request(
		&brokerage,
		history,
		vec![Some(Date), Some(Payee), Some(Amount), Some(AccountValue)],
	);
	let preview = csv_preview(&session, &request).unwrap();
	let value = preview.statement_value.unwrap();
	assert_eq!(
		(value.date.as_deref(), value.value),
		(Some("2098-04-10"), None)
	);
	assert_eq!(
		value.below_zero_line.as_deref(),
		Some(
			"This statement's value is -75.00, which is below 0, so we won't record it. You can still import its deposits and withdrawals."
		)
	);
	let values_before = session.asset_values(brokerage.clone()).unwrap();
	perform(
		&session,
		Command::ImportCsv {
			request,
			choices: Vec::new(),
			mark_cleared: false,
			batch: "below-zero".to_owned(),
			value: None,
		},
	);
	assert_eq!(balance(&session, &brokerage), before + 25_000);
	assert_eq!(
		session.asset_values(brokerage.clone()).unwrap(),
		values_before,
		"no value is saved"
	);
}

fn bank_ofx(rows: &[(&str, &str, &str)]) -> Vec<u8> {
	let body: String = rows
		.iter()
		.map(|(id, posted, amount)| {
			format!(
				"<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>{posted}<TRNAMT>{amount}<FITID>{id}<NAME>{id}</STMTTRN>\n"
			)
		})
		.collect();
	format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>CHECKING</BANKACCTFROM><BANKTRANLIST>\n{body}</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n"
	)
	.into_bytes()
}

fn import_command(account: &str, file: Vec<u8>, value: Option<(&str, i64)>) -> Command {
	Command::ImportTransactions {
		request: veritas_ffi::ImportRequest {
			file,
			file_name: "march.qfx".to_owned(),
			account_id: account.to_owned(),
			statement: 0,
			date_order: None,
			today: TODAY.to_owned(),
		},
		choices: Vec::new(),
		mark_cleared: false,
		confirm_currency: false,
		value: value.map(|(date, value)| veritas_ffi::ImportValue {
			date: date.to_owned(),
			value,
		}),
	}
}

fn prompts_for(session: &Session, command: &Command) -> Vec<(String, String, String)> {
	session
		.value_below_zero_for_import(command.clone())
		.unwrap()
		.into_iter()
		.map(|prompt| (prompt.account_id, prompt.date, prompt.message))
		.collect()
}

/// V-17 and VT-39: an import that overdraws a valued account asks once,
/// dated the first day below 0, with "without" meaning without every row the
/// import added there. A value the same import saves on or after a row
/// keeps that row from being tested; one dated before it does not.
#[test]
fn an_import_that_overdraws_a_valued_account_asks_once_vt39() {
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("import-below-zero");
	assert_eq!(balance(&session, &brokerage), 1_000_000);
	let file = || {
		statement_with_cash(&format!(
			"{}{}",
			cash_leg("XFER", "20980303", "-6000.00", "w1"),
			cash_leg("XFER", "20980310", "-7000.00", "w2"),
		))
	};
	let message =
		"This leaves Brokerage below 0. What is it worth after this move? Enter 0 if it's gone."
			.to_owned();

	let rows_only = import_command(&brokerage, file(), None);
	assert_eq!(
		prompts_for(&session, &rows_only),
		vec![(brokerage.clone(), "2098-03-10".to_owned(), message.clone())],
		"one prompt, dated the first day below 0, not the first row's day"
	);
	perform(&session, rows_only.clone());
	assert_eq!(balance(&session, &brokerage), 1_000_000 - 1_300_000);
	session.undo().unwrap();

	let value_after = import_command(&brokerage, file(), Some(("2098-03-31", 20_000)));
	assert!(
		prompts_for(&session, &value_after).is_empty(),
		"(a) a value on or after both rows skips them"
	);

	let value_between = import_command(&brokerage, file(), Some(("2098-03-05", 30_000)));
	assert_eq!(
		prompts_for(&session, &value_between),
		vec![(brokerage.clone(), "2098-03-10".to_owned(), message.clone())],
		"(b) the 03-03 row is skipped; 30000 - 70000 on 03-10 is below 0 and lower"
	);

	let small = import_command(
		&brokerage,
		bank_ofx(&[("Shop", "20980303", "-10.00")]),
		None,
	);
	assert!(prompts_for(&session, &small).is_empty(), "still above 0");
	let rename = Command::RenameAccount {
		account_id: brokerage.clone(),
		name: "Broker".to_owned(),
	};
	match session.value_below_zero_for_import(rename) {
		Err(FfiError::Invalid { message }) => {
			assert_eq!(message, "Only an import is checked this way.");
		}
		other => panic!("expected a refusal, got {other:?}"),
	}
}

fn prompt_days(session: &Session, command: &Command) -> Vec<(String, String)> {
	prompts_for(session, command)
		.into_iter()
		.map(|(account, date, _)| (account, date))
		.collect()
}

/// V-17 (d): BRK is valued 1000000 on 2098-02-28. One import adds a deposit
/// before that value, which absorbs it, and a withdrawal after it. Without
/// the import BRK holds 1000000 on 03-05; with it, -50000. So one prompt,
/// whatever the deposit's size.
#[test]
fn a_deposit_before_a_stated_value_does_not_hide_an_overdraw_after_it() {
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("deposit-then-overdraw");
	let expected = vec![(brokerage.clone(), "2098-03-05".to_owned())];
	let only_withdrawal = import_command(
		&brokerage,
		bank_ofx(&[("W1", "20980305", "-10500.00")]),
		None,
	);
	assert_eq!(prompt_days(&session, &only_withdrawal), expected);
	for deposit in ["6000.00", "10499.99", "10500.00", "12000.00"] {
		let both = import_command(
			&brokerage,
			bank_ofx(&[("D1", "20980210", deposit), ("W1", "20980305", "-10500.00")]),
			None,
		);
		assert_eq!(prompt_days(&session, &both), expected, "deposit {deposit}");
	}

	let both = import_command(
		&brokerage,
		bank_ofx(&[
			("D1", "20980210", "12000.00"),
			("W1", "20980305", "-10500.00"),
		]),
		None,
	);
	perform(&session, both);
	let values: Vec<(String, i64)> = session
		.asset_values(brokerage.clone())
		.unwrap()
		.into_iter()
		.map(|value| (value.date, value.value))
		.collect();
	assert!(
		values.contains(&("2098-02-28".to_owned(), 1_000_000)),
		"{values:?}"
	);
	assert_eq!(
		balance(&session, &brokerage),
		-50_000,
		"BRK really is below 0"
	);
}

/// VT-39: one CSV with an account column overdraws two valued accounts. The
/// prompts come by date, then by name case-insensitively, so "art" comes
/// before "House".
#[test]
fn one_csv_overdrawing_two_valued_accounts_prompts_by_date_then_name() {
	use veritas_ffi::CsvRole::{Account, Amount, Date, Payee};
	let Master {
		_scratch, session, ..
	} = master("two-accounts");
	let house = new_account(&session, "House", NewAccountKind::Investment);
	let art = new_account(&session, "art", NewAccountKind::Investment);
	for account in [&house, &art] {
		add(&session, account, "2098-01-02", 100_000, None);
		set_value(&session, account, "2098-01-31", 100_000);
	}
	let accounts = session.accounts().unwrap().accounts;
	let command_for = |file: &str| {
		let mut request = csv_request(
			&house,
			file,
			vec![Some(Date), Some(Payee), Some(Amount), Some(Account)],
		);
		request.target_account_id = None;
		request.accounts = csv_preview(&session, &request)
			.unwrap()
			.accounts
			.iter()
			.map(|line| veritas_ffi::CsvAccountChoice::Existing {
				account_id: accounts
					.iter()
					.find(|a| a.name == line.name)
					.unwrap()
					.id
					.clone(),
			})
			.collect();
		Command::ImportCsv {
			request,
			choices: Vec::new(),
			mark_cleared: false,
			batch: format!("two-{}", file.len()),
			value: None,
		}
	};
	let sales = |house_day: &str, art_day: &str| {
		command_for(&format!(
			"Date,Description,Amount,Account\n{house_day},Sale,-1500.00,House\n{art_day},Sale,-1500.00,art\n"
		))
	};

	assert_eq!(
		prompt_days(&session, &sales("2098-03-10", "2098-03-05")),
		vec![
			(art.clone(), "2098-03-05".to_owned()),
			(house.clone(), "2098-03-10".to_owned())
		]
	);
	assert_eq!(
		prompt_days(&session, &sales("2098-03-03", "2098-03-09")),
		vec![
			(house.clone(), "2098-03-03".to_owned()),
			(art.clone(), "2098-03-09".to_owned())
		],
		"date comes before name"
	);
	let same_day = sales("2098-03-07", "2098-03-07");
	assert_eq!(
		prompt_days(&session, &same_day),
		vec![
			(art.clone(), "2098-03-07".to_owned()),
			(house.clone(), "2098-03-07".to_owned())
		],
		"same day: by name, case-insensitively"
	);
	perform(&session, same_day);
	assert!(balance(&session, &house) < 0 && balance(&session, &art) < 0);
}

/// Re-importing a statement whose rows and value are in the budget says so,
/// and importing it anyway changes nothing. Once the person changes that
/// value by hand, the file's value differs, so it is no longer "already
/// imported".
#[test]
fn a_reimported_statement_is_already_imported_until_its_value_is_changed() {
	let Master {
		_scratch,
		session,
		brokerage,
		..
	} = master("reimport-statement");
	let request = veritas_ffi::ImportRequest {
		file: statement_with_cash(&cash_leg("XFER", "20980310", "-100.00", "w1")),
		file_name: "broker.qfx".to_owned(),
		account_id: brokerage.clone(),
		statement: 0,
		date_order: None,
		today: TODAY.to_owned(),
	};
	let import = || Command::ImportTransactions {
		request: request.clone(),
		choices: Vec::new(),
		mark_cleared: false,
		confirm_currency: false,
		value: Some(veritas_ffi::ImportValue {
			date: "2098-03-31".to_owned(),
			value: 1_100_000,
		}),
	};
	let preview = || block_on(session.import_preview(request.clone(), CancelToken::new())).unwrap();
	let first = preview();
	assert_eq!(first.already_imported, None);
	assert_eq!(first.statement_value.unwrap().value, Some(1_100_000));
	perform(&session, import());

	assert_eq!(
		preview().already_imported.as_deref(),
		Some("This file is already imported. Its rows and its value are in the budget.")
	);
	let before = balance(&session, &brokerage);
	let values = session.asset_values(brokerage.clone()).unwrap();
	let undo_name = session.state().unwrap().undo_name;
	assert_eq!(
		refused(&session, import()),
		"Nothing is selected to import."
	);
	assert_eq!(balance(&session, &brokerage), before, "nothing doubled");
	assert_eq!(session.asset_values(brokerage.clone()).unwrap(), values);
	assert_eq!(session.state().unwrap().undo_name, undo_name);

	set_value(&session, &brokerage, "2098-03-31", 1_090_000);
	let edited = preview();
	assert_eq!(edited.already_imported, None);
	assert!(edited.statement_value.unwrap().replaces_line.is_some());
}
