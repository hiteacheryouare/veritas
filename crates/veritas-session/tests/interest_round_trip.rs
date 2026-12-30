//! What a loan's added interest says about its days outlives a trip through
//! Actual's format and through JSON, so a later change to its setup does the
//! same to it (docs/finance/interest.md INT-6.15 and INT-13).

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

use book::{Book, bill, cents, day, exact, monthly};
use support::TempDir;
use veritas_domain::{
	AccountId, BudgetData, CategoryId, CategoryKind, CategoryMeta, CategoryMetaRow, CivilDate,
	CoreError, HeldDays, InterestPeriod, LoanMethod, NewAccount, NewAccountKind, NewBudget,
	NumberFormat, NumberStyle, RateBasis, Row, ScheduleId, SpanReason, SplitRole, Transaction,
	TransactionId,
};
use veritas_providers::{
	ExportOptions, ExportProvider, ExportScope, ImportInput, ImportOptions, ImportProvider,
	JsonExport, JsonImport, PlanContent,
};
use veritas_rules::{Bill, RuleBook, Sides};
use veritas_session::interest::{
	self, ChargedOnAdded, InterestChanges, LoanDetails, Paying, RateEntry, SpanEntry, StillBuilding,
};
use veritas_session::loans::{self, Parts, PaymentDraft};
use veritas_session::{Session, SessionOptions, bills, transactions};
use veritas_store::WorkingCopy;

type NativeSession = Session<WorkingCopy>;
type Planned = Result<(Vec<Row>, InterestChanges), CoreError>;
type Change = Box<dyn Fn(&BudgetData) -> Planned>;

fn loan(data: &BudgetData) -> AccountId {
	let mut loans = data.accounts.values().filter(|row| row.name == "Car Loan");
	loans.next().unwrap().id.clone()
}

fn with_details(data: &BudgetData, today: CivilDate, change: impl Fn(&mut LoanDetails)) -> Planned {
	let loan = loan(data);
	let mut details = interest::loan_form(data, &loan, today)?.details;
	change(&mut details);
	let planned = interest::save_loan(data, &loan, &details, today)?;
	let answers = (planned.stays, planned.removed.payments);
	interest::with_changes(data, &loan, planned.rows, answers, (today, 0.0))
}

fn with_span(
	data: &BudgetData,
	today: CivilDate,
	old: Option<&str>,
	new: Option<SpanEntry>,
) -> Planned {
	let loan = loan(data);
	let planned = interest::set_span(data, &loan, old.map(day), new, today)?;
	let answers = (planned.stays, planned.removed.payments);
	interest::with_changes(data, &loan, planned.rows, answers, (today, 0.0))
}

fn stretch(from: &str, until: Option<&str>) -> SpanEntry {
	SpanEntry {
		from: day(from),
		until: until.map(day),
		capitalizes_on: None,
		reason: SpanReason::NotPaying,
	}
}

fn put(session: &mut NativeSession, plan: impl Fn(&BudgetData, CivilDate) -> Planned) {
	let today = session.today();
	session
		.perform(&move |data: &BudgetData| plan(data, today).map(|(rows, _)| rows))
		.unwrap();
}

fn run(session: &mut NativeSession, today: &str) {
	session.set_today(day(today));
	session.run_interest(day(today)).unwrap();
}

fn period<'a>(data: &'a BudgetData, end: &str) -> &'a InterestPeriod {
	&data.interest_periods[&(loan(data), day(end))]
}

fn envelope(data: &BudgetData) -> CategoryId {
	let mut envelopes = data.categories.values().filter(|row| !row.is_income);
	envelopes.next().unwrap().id.clone()
}

/// A payment the register has as all principal.
fn payment(data: &BudgetData, on: &str, total: i64) -> PaymentDraft {
	let checking = data.accounts.values().find(|row| row.name == "Checking");
	PaymentDraft {
		id: None,
		from: checking.unwrap().id.clone(),
		loan: loan(data),
		date: day(on),
		parts: Parts {
			total: cents(total),
			interest: cents(0),
			escrow: cents(0),
			fees: cents(0),
		},
		principal_category: envelope(data),
		interest_category: None,
		escrow_category: None,
		fees_category: None,
		notes: None,
		cleared: true,
		fund_principal: false,
		sides: Sides::new(),
	}
}

/// Each entry's last day, the days it holds, our figure and its amount.
fn entries(data: &BudgetData) -> Vec<(String, String, Option<i64>, i64)> {
	let loan = loan(data);
	let periods = data.periods_of(&loan);
	periods
		.map(|period| {
			let HeldDays { from, through } = period.holds.unwrap();
			(
				period.end.to_string(),
				format!("{from} to {through}"),
				period.computed.map(|figure| figure.minor()),
				data.interest_row(period).unwrap().amount.minor(),
			)
		})
		.collect()
}

/// 1200000 at 6.8% last paid on December 16 with a typed 9000 unpaid.
/// December's entry is cut to the days from December 11, January's has a figure
/// of the person's own, and February's took over the days of the one before it.
fn started(root: &TempDir, today: &str, owed: i64) -> NativeSession {
	let budget = NewBudget {
		name: "Household".to_owned(),
		format: NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: true,
			symbol_space: false,
		},
		retirement_401k: false,
		hsa: false,
		accounts: [
			("Checking", NewAccountKind::Checking, 500_000),
			("Car Loan", NewAccountKind::Loan, owed),
		]
		.map(|(name, kind, balance)| NewAccount {
			name: name.to_owned(),
			kind,
			starting_balance: cents(balance),
			loan: None,
		})
		.to_vec(),
	};
	let options = SessionOptions {
		today: Some(day(today)),
		..SessionOptions::default()
	};
	NativeSession::create_budget(&root.path().join("made"), &budget, options).unwrap()
}

fn pay_debt_from_envelope(session: &mut NativeSession) {
	put(session, |data, _| {
		let paydown = CategoryMetaRow {
			category: envelope(data),
			meta: CategoryMeta {
				kind: Some(CategoryKind::DebtPrincipal),
				tax_bucket: None,
				archived_on: None,
			},
		};
		let rows = vec![Row::CategoryMeta(paydown)];
		Ok((rows, InterestChanges::default()))
	});
}

fn deferred(root: &TempDir) -> NativeSession {
	let mut session = started(root, "2026-11-01", 1_200_000);
	put(&mut session, |data, today| {
		with_details(data, today, |details| {
			details.rate_e8 = Some(6_800_000);
			details.paying = Paying::No {
				since: day("2026-11-01"),
				interest: StillBuilding::Yes,
				added: ChargedOnAdded::NotYet,
			};
		})
	});
	run(&mut session, "2027-01-05");
	pay_debt_from_envelope(&mut session);
	put(&mut session, |data, today| {
		let rules = RuleBook::new(data);
		let paid = payment(data, "2026-12-16", 2_000);
		let (rows, _) = loans::record_payment(data, &paid, &rules, today, 1.0)?;
		Ok((rows, InterestChanges::default()))
	});
	put(&mut session, |data, today| {
		with_details(data, today, |details| {
			details.last_payment = Some(day("2026-12-16"));
		})
	});
	put(&mut session, |data, today| {
		with_details(data, today, |details| details.unpaid = Some(cents(9_000)))
	});
	let set = |session: &mut NativeSession, old: Option<&'static str>, new: Option<SpanEntry>| {
		put(session, move |data, today| with_span(data, today, old, new));
	};
	let first = session.data().unwrap().interest_spans.values().next();
	assert_eq!(first.unwrap().from, day("2026-11-01"));
	let ended = stretch("2026-12-11", Some("2027-01-31"));
	set(&mut session, Some("2026-11-01"), Some(ended));
	run(&mut session, "2027-02-20");
	put(&mut session, |data, _| {
		let row = period(data, "2027-01-31").transaction.clone().unwrap();
		let mut draft = transactions::draft_of(data, &row)?;
		draft.amount = cents(-7_000);
		let rows = transactions::edit(data, &row, &draft, None, 1.0)?;
		Ok((rows, InterestChanges::default()))
	});
	let short = stretch("2027-02-01", Some("2027-02-14"));
	set(&mut session, None, Some(short));
	set(&mut session, None, Some(stretch("2027-02-15", None)));
	run(&mut session, "2027-03-20");
	set(&mut session, Some("2027-02-01"), None);
	let data = session.data().unwrap();
	let entry = |end: &str, holds: &str, ours: Option<i64>, amount: i64| {
		(end.to_owned(), holds.to_owned(), ours, amount)
	};
	assert_eq!(
		entries(data),
		[
			entry(
				"2026-12-31",
				"2026-12-11 to 2026-12-31",
				Some(-4_689),
				-4_689
			),
			entry("2027-01-31", "2027-01-01 to 2027-01-31", None, -7_000),
			entry(
				"2027-02-28",
				"2027-02-01 to 2027-02-28",
				Some(-6_249),
				-6_249
			),
		]
	);
	assert_eq!(period(data, "2027-02-28").start, day("2027-02-15"));
	let figures = data.unpaid_of(&loan(data)).into_iter();
	let figures: Vec<_> = figures
		.map(|figure| (figure.day, figure.figure, figure.computed))
		.collect();
	// Five days of it, 1118, are in December's entry.
	assert_eq!(
		figures,
		[(day("2026-12-16"), cents(9_000), Some(cents(-7_882)))]
	);
	session
}

fn from_json(bytes: &[u8]) -> BudgetData {
	let input = ImportInput {
		bytes,
		file_name: "veritas-export.json",
	};
	let plan = JsonImport.parse(&input, &ImportOptions::default()).unwrap();
	match plan.content {
		PlanContent::Budget { data, .. } => *data,
		PlanContent::Transactions(_) => panic!("a budget was expected"),
	}
}

type Entry = (InterestPeriod, Option<Transaction>);

/// The loan's entries once `rows` are saved. A new transaction has an id of its
/// own each time.
fn saved(data: &BudgetData, rows: &[Row]) -> Vec<Entry> {
	let mut book = Book::with("2027-03-20", |empty| *empty = data.clone());
	book.act(|_, _, _| Ok(rows.to_vec())).unwrap();
	let after = book.data();
	let known = |id: &TransactionId| data.transactions.contains_key(id);
	let loan = loan(after);
	let periods = after.periods_of(&loan);
	periods
		.map(|period| {
			let (mut period, mut row) = (period.clone(), after.interest_row(period).cloned());
			if let Some(row) = row.as_mut().filter(|row| !known(&row.id)) {
				row.id = TransactionId::new("new");
				period.transaction = Some(row.id.clone());
			}
			(period, row)
		})
		.collect()
}

fn assert_changes_alike(original: &BudgetData, back: &BudgetData) {
	let today = day("2027-03-20");
	let monthly = |payment_day: u8| {
		move |data: &BudgetData| {
			with_details(data, today, |details| {
				details.method = LoanMethod::Monthly;
				details.payment_day = Some(payment_day);
			})
		}
	};
	let last_paid = |on: &'static str| {
		move |data: &BudgetData| {
			with_details(data, today, |details| details.last_payment = Some(day(on)))
		}
	};
	let changes: [(&str, Change); 7] = [
		("due on the 10th", Box::new(monthly(10))),
		("due on the 31st", Box::new(monthly(31))),
		("paid January 10", Box::new(last_paid("2027-01-10"))),
		("paid February 20", Box::new(last_paid("2027-02-20"))),
		(
			"first stretch later",
			Box::new(move |data| {
				let later = stretch("2026-12-14", Some("2027-01-31"));
				with_span(data, today, Some("2026-12-11"), Some(later))
			}),
		),
		(
			"second stretch ended",
			Box::new(move |data| {
				let ended = stretch("2027-02-15", Some("2027-02-20"));
				with_span(data, today, Some("2027-02-15"), Some(ended))
			}),
		),
		(
			"second stretch deleted",
			Box::new(move |data| with_span(data, today, Some("2027-02-15"), None)),
		),
	];
	for (name, plan) in changes {
		let ((rows, shown), (back_rows, back_shown)) =
			(plan(original).unwrap(), plan(back).unwrap());
		assert_ne!(shown, InterestChanges::default(), "{name}");
		assert_eq!(back_shown, shown, "{name}");
		assert_eq!(saved(back, &back_rows), saved(original, &rows), "{name}");
	}
}

/// INT-11.1: a typed unpaid figure is in no month's entry under any setup.
#[test]
fn a_typed_figure_is_in_no_months_entry() {
	let root = TempDir::new("interest-typed-days");
	let session = deferred(&root);
	let original = session.data().unwrap();
	let today = day("2027-03-20");
	let entry = |rows: &[Row], end: &str| {
		let mut entries = saved(original, rows).into_iter();
		let (_, row) = entries.find(|(period, _)| period.end == day(end)).unwrap();
		row.unwrap().amount
	};
	let later = stretch("2026-12-14", Some("2027-01-31"));
	let (rows, _) = with_span(original, today, Some("2026-12-11"), Some(later)).unwrap();
	assert_eq!(entry(&rows, "2026-12-31"), cents(-4_018));
	assert_eq!(entry(&rows, "2027-01-31"), cents(-7_000));
	let (rows, _) = with_details(original, today, |details| {
		details.method = LoanMethod::Monthly;
		details.payment_day = Some(10);
	})
	.unwrap();
	assert_eq!(entry(&rows, "2026-12-31"), cents(-4_826));
	assert_eq!(entry(&rows, "2027-01-31"), cents(-7_000));
}

/// INT-2.1.
#[test]
fn a_rate_of_400_percent_comes_back_from_every_format() {
	let root = TempDir::new("interest-high-rate");
	let mut session = deferred(&root);
	put(&mut session, |data, today| {
		let entry = RateEntry {
			from: Some(today),
			rate_e8: 400_000_000,
			basis: RateBasis::Nominal,
			waives_unpaid: false,
		};
		let rows = interest::set_rate(data, &loan(data), &entry, today)?;
		Ok((rows, InterestChanges::default()))
	});
	let original = session.data().unwrap().clone();
	let of = |data: &BudgetData| data.rate_on(&loan(data), day("2027-03-20"));
	assert_eq!(of(&original), Some(400_000_000));
	let zip = root.path().join("out.zip");
	session.export_actual_zip(&zip).unwrap();
	let options = SessionOptions::default();
	let back = NativeSession::import_actual_zip(&zip, &root.path().join("back"), options).unwrap();
	assert_eq!(back.data().unwrap().account_rates, original.account_rates);
	let (scope, options) = (ExportScope::default(), ExportOptions::default());
	let json = JsonExport
		.export(&original, &scope, &options)
		.unwrap()
		.bytes;
	assert_eq!(from_json(&json).account_rates, original.account_rates);
	drop(session);
	let made = root.path().join("made");
	let again = NativeSession::open(&made, SessionOptions::default()).unwrap();
	assert_eq!(again.data().unwrap().account_rates, original.account_rates);
}

#[test]
fn a_setup_change_does_the_same_after_a_trip_through_actual() {
	let root = TempDir::new("interest-through-actual");
	let mut session = deferred(&root);
	let original = session.data().unwrap().clone();
	let zip = root.path().join("out.zip");
	let findings = session.export_actual_zip(&zip).unwrap();
	assert!(findings.is_clean(), "{findings:?}");
	let options = SessionOptions::default();
	let back = NativeSession::import_actual_zip(&zip, &root.path().join("back"), options).unwrap();
	let back = back.data().unwrap();
	assert_eq!(back.interest_periods, original.interest_periods);
	assert_eq!(back.account_interest, original.account_interest);
	assert!(!original.unpaid_figures.is_empty());
	assert_eq!(back.unpaid_figures, original.unpaid_figures);
	assert_eq!(back.interest_spans, original.interest_spans);
	assert_changes_alike(&original, back);
}

#[test]
fn a_setup_change_does_the_same_after_a_trip_through_json() {
	let root = TempDir::new("interest-through-json");
	let session = deferred(&root);
	let original = session.data().unwrap();
	let (scope, options) = (ExportScope::default(), ExportOptions::default());
	let json = JsonExport.export(original, &scope, &options).unwrap().bytes;
	let back = from_json(&json);
	assert_eq!(back, *original);
	assert_changes_alike(original, &back);
}

/// The interest recorded on `on`, by the size of the payment it is in.
fn posted(data: &BudgetData, on: &str) -> Vec<(i64, i64)> {
	let of_day = data.bill_payments.keys().map(|id| &data.transactions[id]);
	let of_day = of_day.filter(|row| row.date == day(on));
	let interest = |row: &Transaction| {
		let lines = data.transactions.values().filter(|line| {
			let of_row = matches!(&line.split, SplitRole::Child { parent } if *parent == row.id);
			of_row && line.transfer.is_none()
		});
		lines.map(|line| -line.amount.minor()).sum()
	};
	let mut found: Vec<_> = of_day
		.map(|row| (-row.amount.minor(), interest(row)))
		.collect();
	found.sort_unstable();
	found
}

/// INT-4.2: payments posted together keep their order through Actual's format
/// and JSON, so the next month's come to the same.
#[test]
fn payments_posted_together_keep_their_order_through_every_format() {
	let first = "2027-01-01";
	for time in 0..6 {
		let root = TempDir::new("interest-posted-together");
		let mut session = started(&root, "2026-12-02", 30_046_500);
		pay_debt_from_envelope(&mut session);
		put(&mut session, |data, today| {
			let mut paid = payment(data, "2026-12-01", 159_000);
			paid.parts.interest = cents(112_500);
			let mut others = data.categories.keys();
			let spending = |id: &&CategoryId| data.category_kind(id) == CategoryKind::Expense;
			paid.interest_category = others.find(spending).cloned();
			let (rows, _) = loans::record_payment(data, &paid, &RuleBook::new(data), today, 1.0)?;
			Ok((rows, InterestChanges::default()))
		});
		put(&mut session, |data, today| {
			with_details(data, today, |details| {
				details.rate_e8 = Some(4_500_000);
				details.method = LoanMethod::Monthly;
				details.payment_day = Some(1);
				details.last_payment = Some(day("2026-12-01"));
			})
		});
		put(&mut session, |data, today| {
			let to_loan = data
				.payees
				.values()
				.find(|payee| payee.transfer_account == Some(loan(data)));
			let of = |name: &str, amount: i64| Bill {
				name: Some(name.to_owned()),
				payee: to_loan.map(|payee| payee.id.clone()),
				account: data
					.accounts
					.values()
					.find(|row| row.name == "Checking")
					.map(|row| row.id.clone()),
				category: Some(envelope(data)),
				posts_transaction: true,
				..bill(exact(-amount), monthly(first))
			};
			let mut rows =
				bills::create_bill(data, &ScheduleId::new("a"), &of("Smaller", 60_000), today)?;
			rows.extend(bills::create_bill(
				data,
				&ScheduleId::new("b"),
				&of("Bigger", 80_000),
				today,
			)?);
			Ok((rows, InterestChanges::default()))
		});
		session.run_schedules(day(first)).unwrap();
		assert_eq!(
			posted(session.data().unwrap(), first),
			[(60_000, 32_500), (80_000, 80_000)]
		);
		let zip = root.path().join("out.zip");
		session.export_actual_zip(&zip).unwrap();
		let options = SessionOptions::default();
		let back =
			NativeSession::import_actual_zip(&zip, &root.path().join("back"), options).unwrap();
		let original = session.data().unwrap();
		let (scope, options) = (ExportScope::default(), ExportOptions::default());
		let json = JsonExport.export(original, &scope, &options).unwrap().bytes;
		for (format, data) in [
			("none", original.clone()),
			("Actual", back.data().unwrap().clone()),
			("JSON", from_json(&json)),
		] {
			let mut book = Book::with(first, |empty| *empty = data);
			book.run("2027-02-01");
			let found = posted(book.data(), "2027-02-01");
			assert_eq!(
				found,
				[(60_000, 32_397), (80_000, 80_000)],
				"{format}, {time}"
			);
		}
	}
}
