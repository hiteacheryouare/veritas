//! docs/finance/loans.md LN-6: what Actual does with bills Veritas paid in
//! part, by lines or against a loan. Each budget is exported, opened in Actual
//! on several days, and brought back.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

mod support;

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Command;

use serde_json::{Value, json};
use support::TempDir;
use veritas_domain::{
	AccountId, BudgetData, CategoryId, CategoryKind, CivilDate, CoreError, LoanPart, LoanTerms,
	Money, NewAccount, NewAccountKind, Payee, PayeeId, PayeeMapping, Row, ScheduleId, Transaction,
	TransactionId,
};
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{
	Bill, BillAmount, BillDate, BillLine, DueDate, Frequency, LinkedRows, PaidLine, PayRequest,
	Repeat, RepeatEnd, Rest, bill_lines,
};
use veritas_session::{Session, SessionOptions, bills, categories, kinds, transactions};
use veritas_store::WorkingCopy;

const NOW: f64 = 1_800_000_000_000.0;
const SAVED_ON: &str = "2027-01-31";

fn day(text: &str) -> CivilDate {
	let parts: Vec<u32> = text.split('-').map(|part| part.parse().unwrap()).collect();
	CivilDate::new(i32::try_from(parts[0]).unwrap(), parts[1], parts[2]).unwrap()
}

fn cents(minor: i64) -> Money {
	Money::from_minor(minor)
}

fn every(start: &str, frequency: Frequency) -> BillDate {
	BillDate::Repeat(Repeat {
		start: day(start),
		interval: 1,
		frequency,
		patterns: Vec::new(),
		weekend: None,
		end: RepeatEnd::Never,
	})
}

struct Household {
	root: TempDir,
	session: Session<WorkingCopy>,
	checking: AccountId,
	mortgage: AccountId,
	envelopes: BTreeMap<&'static str, CategoryId>,
}

impl Household {
	fn new(label: &str) -> Self {
		let root = TempDir::new(label);
		let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
		let session = Session::import_actual_zip(
			&zip,
			&root.path().join("budget"),
			SessionOptions::default(),
		)
		.unwrap();
		let mut home = Household {
			root,
			session,
			checking: AccountId::new(""),
			mortgage: AccountId::new(""),
			envelopes: BTreeMap::new(),
		};
		home.checking = home.account("Everyday", NewAccountKind::Checking, 1_000_000, None);
		let terms = LoanTerms {
			rate_e8: Some(4_500_000),
			payment: None,
			payment_day: None,
			lender: None,
		};
		home.mortgage = home.account("Home loan", NewAccountKind::Loan, 20_000_000, Some(terms));
		let (rows, group) = categories::create_group(home.data(), "Household bills").unwrap();
		home.put(rows);
		for name in [
			"home",
			"phone",
			"internet",
			"interest",
			"escrow",
			"principal",
		] {
			let (rows, id) = categories::create_category(home.data(), &group, name).unwrap();
			home.put(rows);
			home.envelopes.insert(name, id);
		}
		let kind = kinds::set_kind(
			home.data(),
			&home.envelopes["principal"],
			CategoryKind::DebtPrincipal,
		)
		.unwrap();
		home.put(kind);
		let landlord = PayeeId::new("landlord");
		home.put(vec![
			Row::Payee(Payee {
				id: landlord.clone(),
				name: "Landlord".to_owned(),
				transfer_account: None,
				favorite: false,
				learn_categories: false,
				tombstone: false,
			}),
			Row::PayeeMapping(PayeeMapping {
				from: landlord.clone(),
				to: landlord,
			}),
		]);
		home
	}

	fn data(&self) -> &BudgetData {
		self.session.data().unwrap()
	}

	fn put(&mut self, rows: Vec<Row>) {
		self.session
			.perform(&move |_: &BudgetData| Ok(rows.clone()))
			.unwrap();
	}

	fn act(
		&mut self,
		plan: impl Fn(&BudgetData) -> Result<Vec<Row>, CoreError>,
	) -> Result<(), CoreError> {
		self.session.perform(&plan).map(|_| ())
	}

	fn account(
		&mut self,
		name: &str,
		kind: NewAccountKind,
		starting: i64,
		loan: Option<LoanTerms>,
	) -> AccountId {
		let account = NewAccount {
			name: name.to_owned(),
			kind,
			starting_balance: cents(starting),
			loan,
		};
		let rows = veritas_actual::plan_new_account(self.data(), &account, day("2026-11-01"), NOW)
			.unwrap();
		let id = rows
			.iter()
			.find_map(|row| match row {
				Row::Account(account) => Some(account.id.clone()),
				_ => None,
			})
			.unwrap();
		self.put(rows);
		id
	}

	fn bill(&self, amount: i64, date: BillDate, category: &str) -> Bill {
		Bill {
			name: None,
			payee: Some(PayeeId::new("landlord")),
			account: Some(self.checking.clone()),
			amount: BillAmount::Exact(cents(amount)),
			date,
			category: Some(self.envelopes[category].clone()),
			posts_transaction: true,
		}
	}

	fn add(&mut self, id: &str, bill: &Bill, lines: &[BillLine]) {
		let id = ScheduleId::new(id);
		self.act(|data| {
			let rows = bills::create_bill(data, &id, bill, day("2026-12-15"))?;
			if lines.is_empty() {
				return Ok(rows);
			}
			bills::with_lines(data, &id, rows, bill, lines)
		})
		.unwrap();
	}

	fn due(&self, id: &str, through: &str) -> Vec<DueDate> {
		veritas_rules::due_dates(
			self.data(),
			&LinkedRows::new(self.data()),
			&ScheduleId::new(id),
			day(through),
			day(SAVED_ON),
		)
		.unwrap()
		.into_iter()
		.filter(|due| due.date <= day(through))
		.collect()
	}

	fn pay(
		&mut self,
		id: &str,
		amount: i64,
		date: &str,
		rest: Rest,
		lines: Option<Vec<PaidLine>>,
	) -> Result<(), CoreError> {
		let first = self.due(id, SAVED_ON).remove(0);
		let request = PayRequest {
			occurrence: first.date,
			showed: first.left,
			amount: cents(amount),
			date: day(date),
			rest,
			lines,
			sides: veritas_rules::Sides::new(),
		};
		let id = ScheduleId::new(id);
		self.act(|data| bills::pay_bill(data, &id, &request, false, day(SAVED_ON), NOW))
	}

	/// The bill's own rows that are still in the budget, oldest first.
	fn paying(&self, id: &str) -> Vec<TransactionId> {
		let data = self.data();
		let mut rows: Vec<&Transaction> = data
			.bill_payments
			.values()
			.filter(|payment| payment.bill.as_str() == id)
			.filter_map(|payment| data.transactions.get(&payment.transaction))
			.filter(|row| !row.tombstone)
			.collect();
		rows.sort_by_key(|row| (row.date, &row.id));
		rows.into_iter().map(|row| row.id.clone()).collect()
	}

	/// A row that isn't linked yet, then its link.
	fn link(&mut self, id: &str, amount: i64, date: CivilDate) {
		self.session.set_today(day(SAVED_ON));
		let draft = transactions::Draft {
			id: None,
			account: self.checking.clone(),
			date,
			amount: cents(amount),
			payee: Some(PayeeId::new("landlord")),
			category: None,
			notes: None,
			cleared: true,
			splits: Vec::new(),
		};
		let planned = transactions::insert(self.data(), &draft, None, NOW).unwrap();
		self.put(planned.rows);
		let row = Transaction {
			schedule: Some(ScheduleId::new(id)),
			..self.data().transactions[&planned.id].clone()
		};
		self.put(vec![Row::Transaction(row)]);
	}

	fn redate(&mut self, row: &TransactionId, date: CivilDate) {
		self.act(|data| {
			let mut draft = transactions::draft_of(data, row)?;
			draft.date = date;
			transactions::edit(data, row, &draft, None, NOW)
		})
		.unwrap();
	}

	fn run(&mut self, today: &str) {
		self.act(|data| bills::advance(data, day(today), NOW).map(|planned| planned.rows))
			.unwrap();
	}

	fn left(&self, id: &str, through: &str) -> Vec<(String, i64)> {
		self.due(id, through)
			.iter()
			.map(|due| (due.date.to_string(), due.left.unwrap().low.minor()))
			.collect()
	}

	fn file(&self, name: &str) -> PathBuf {
		self.root.path().join(name)
	}

	fn export(&mut self, name: &str) -> PathBuf {
		let zip = self.file(name);
		self.session.export_actual_zip(&zip).unwrap();
		zip
	}

	/// Opens `zip` in Actual on `today`, then does `ops` there.
	fn in_actual(&self, oracle: &Path, zip: &Path, today: &str, ops: &[Value]) -> PathBuf {
		let mut all = vec![json!({"op": "openBudgetSchedules"})];
		all.extend_from_slice(ops);
		let list = self.file(&format!("{today}.json"));
		std::fs::write(&list, json!({"version": 1, "ops": all}).to_string()).unwrap();
		let out = self.file(&format!("{today}.zip"));
		let ran = Command::new("node")
			.current_dir(oracle)
			.args(["src/main.ts", "apply"])
			.args([zip, &list])
			.arg("--out")
			.arg(&out)
			.args(["--today", today, "--seed"])
			.arg(day(today).day().to_string())
			.output()
			.unwrap();
		assert!(
			ran.status.success(),
			"{}",
			String::from_utf8_lossy(&ran.stderr)
		);
		out
	}

	fn read(&self, zip: &Path) -> BudgetData {
		let folder = zip.with_extension("read");
		let session: Session<WorkingCopy> =
			Session::import_actual_zip(zip, &folder, SessionOptions::default()).unwrap();
		session.data().unwrap().clone()
	}
}

fn oracle() -> Option<PathBuf> {
	let oracle = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tools/actual-oracle");
	if oracle.join("node_modules").exists() {
		return Some(oracle);
	}
	assert!(
		std::env::var_os("VERITAS_REQUIRE_ORACLE").is_none(),
		"VERITAS_REQUIRE_ORACLE is set but tools/actual-oracle/node_modules is missing"
	);
	eprintln!("skipping the Actual side: run `cargo xtask oracle setup`");
	None
}

/// The top-level rows `after` has that `before` doesn't, by the bill that made them.
fn added<'a>(before: &BudgetData, after: &'a BudgetData) -> BTreeMap<String, Vec<&'a Transaction>> {
	let mut found: BTreeMap<String, Vec<&Transaction>> = BTreeMap::new();
	for row in after.transactions.values() {
		if row.tombstone
			|| before.transactions.contains_key(&row.id)
			|| matches!(row.split, veritas_domain::SplitRole::Child { .. })
		{
			continue;
		}
		if let Some(bill) = &row.schedule {
			found.entry(bill.to_string()).or_default().push(row);
		}
	}
	for rows in found.values_mut() {
		rows.sort_by_key(|row| row.date);
	}
	found
}

fn dated(rows: Option<&Vec<&Transaction>>, account: &AccountId) -> Vec<(String, i64)> {
	rows.into_iter()
		.flatten()
		.filter(|row| row.account == *account)
		.map(|row| (row.date.to_string(), row.amount.minor()))
		.collect()
}

fn shares(data: &BudgetData, parent: &TransactionId) -> Vec<(i64, Option<CategoryId>)> {
	transactions::children(data, parent)
		.iter()
		.map(|line| (line.amount.minor(), line.category.clone()))
		.collect()
}

fn on(date: &str, amount: i64) -> Vec<(String, i64)> {
	vec![(date.to_owned(), amount)]
}

#[test]
fn ln_6_actual_never_pays_again_for_a_date_veritas_paid() {
	let Some(oracle) = oracle() else { return };
	let mut home = Household::new("oracle-bill-tools");
	let rent =
		|home: &Household| home.bill(-150_000, every("2027-01-01", Frequency::Monthly), "home");
	for id in ["on-time", "early", "late-rest", "own-amount"] {
		let bill = rent(&home);
		home.add(id, &bill, &[]);
	}
	let mut loan = rent(&home);
	loan.amount = BillAmount::Exact(cents(-204_000));
	loan.payee = transactions::transfer_payee(home.data(), &home.mortgage);
	loan.category = Some(home.envelopes["principal"].clone());
	for id in ["loan-paid", "loan-unpaid"] {
		home.add(id, &loan, &[]);
	}
	let mut phone = home.bill(-14_000, every("2027-02-01", Frequency::Monthly), "internet");
	phone.category = None;
	let line = |amount: Option<i64>, envelope: &str| BillLine {
		amount: amount.map(cents),
		category: Some(home.envelopes[envelope].clone()),
		..BillLine::default()
	};
	let lines = [line(Some(6_000), "phone"), line(None, "internet")];
	home.add("lines", &phone, &lines);

	home.pay("on-time", -60_000, "2027-01-01", StillDue, None)
		.unwrap();
	home.pay("early", -60_000, "2026-12-30", StillDue, None)
		.unwrap();
	home.pay("late-rest", -90_000, "2027-01-01", StillDue, None)
		.unwrap();
	home.pay("late-rest", -60_000, "2027-01-31", StillDue, None)
		.unwrap();
	home.pay("own-amount", -150_000, "2027-01-01", ThatsAll, None)
		.unwrap();
	home.act(|data| {
		let id = ScheduleId::new("own-amount");
		bills::set_date_amount(
			data,
			&id,
			day("2027-02-01"),
			Some(cents(120_000)),
			day(SAVED_ON),
		)
	})
	.unwrap();
	let part = |amount: i64, envelope: &str, part: Option<LoanPart>| PaidLine {
		amount: cents(-amount),
		payee: part
			.is_none()
			.then(|| transactions::transfer_payee(home.data(), &home.mortgage))
			.flatten(),
		category: Some(home.envelopes[envelope].clone()),
		notes: None,
		loan: Some(home.mortgage.clone()),
		part,
		estimate: false,
	};
	let split = vec![
		part(84_000, "principal", None),
		part(75_000, "interest", Some(LoanPart::Interest)),
		part(45_000, "escrow", Some(LoanPart::Escrow)),
	];
	home.pay("loan-paid", -204_000, "2027-01-01", StillDue, Some(split))
		.unwrap();
	assert_eq!(home.left("on-time", SAVED_ON), on("2027-01-01", 90_000));
	assert_eq!(home.left("late-rest", SAVED_ON), []);

	let ours = home.export("ours.zip");
	let saved = home.read(&ours);
	assert_eq!(saved.bill_payments, home.data().bill_payments);
	assert_eq!(saved.bill_occurrences, home.data().bill_occurrences);

	let january = home.in_actual(&oracle, &ours, SAVED_ON, &[]);
	let after_january = home.read(&january);
	let posted = added(&saved, &after_january);
	assert_eq!(
		dated(posted.get("loan-unpaid"), &home.checking),
		on("2027-01-01", -204_000)
	);
	let whole = posted["loan-unpaid"]
		.iter()
		.find(|row| row.account == home.checking)
		.unwrap();
	assert!(whole.transfer.is_some());
	assert_eq!(shares(&after_january, &whole.id), []);
	for paid in [
		"on-time",
		"early",
		"late-rest",
		"own-amount",
		"loan-paid",
		"lines",
	] {
		assert_eq!(dated(posted.get(paid), &home.checking), [], "{paid}");
	}

	let february = home.in_actual(&oracle, &january, "2027-02-01", &[]);
	let after_february = home.read(&february);
	let posted = added(&after_january, &after_february);
	for (id, amount) in [
		("on-time", -150_000),
		("early", -150_000),
		("late-rest", -150_000),
		("own-amount", -150_000),
		("loan-paid", -204_000),
		("loan-unpaid", -204_000),
		("lines", -14_000),
	] {
		assert_eq!(
			dated(posted.get(id), &home.checking),
			on("2027-02-01", amount),
			"{id}"
		);
	}

	let of_ours = {
		home.act(|data| bills::advance(data, day("2027-02-01"), NOW).map(|planned| planned.rows))
			.unwrap();
		let posted = added(&saved, home.data());
		shares(home.data(), &posted["lines"][0].id)
	};
	assert_eq!(of_ours.len(), 2);
	assert_eq!(shares(&after_february, &posted["lines"][0].id), of_ours);

	let conditions = |data: &BudgetData, id: &str| -> Value {
		let rule = &data.schedules[&ScheduleId::new(id)].rule;
		let stored = &data.rules[rule].conditions_json;
		// The names Actual's editor uses for the fields it stores as these.
		let shown = stored
			.replace("\"description\"", "\"payee\"")
			.replace("\"acct\"", "\"account\"");
		serde_json::from_str(&shown).unwrap()
	};
	let edit = json!({"op": "updateSchedule", "id": "lines",
		"fields": {"name": "Phone and internet", "posts_transaction": true},
		"conditions": conditions(&after_february, "lines")});
	let again = home.in_actual(&oracle, &february, "2027-02-02", &[edit]);
	let last = home.read(&again);
	assert_eq!(added(&after_february, &last), BTreeMap::new());
	assert_eq!(
		bill_lines(&last, &ScheduleId::new("lines")).unwrap(),
		bill_lines(home.data(), &ScheduleId::new("lines")).unwrap()
	);
	assert_eq!(last.bill_payments, saved.bill_payments);
	assert_eq!(last.bill_occurrences, saved.bill_occurrences);
}

#[test]
fn a_bill_paid_ahead_then_resumed_or_given_new_dates_exports() {
	let mut home = Household::new("paid-ahead");
	for id in ["resumed", "new-dates"] {
		let bill = home.bill(-150_000, every("2027-01-31", Frequency::Monthly), "home");
		home.add(id, &bill, &[]);
		home.pay(id, -150_000, "2027-01-20", ThatsAll, None)
			.unwrap();
	}
	let id = ScheduleId::new("resumed");
	home.act(|data| bills::end_bill(data, &id, true)).unwrap();
	home.act(|data| bills::resume_bill(data, &id, day(SAVED_ON)))
		.unwrap();
	let id = ScheduleId::new("new-dates");
	let bill = home.bill(-150_000, every("2027-02-10", Frequency::Monthly), "home");
	home.act(|data| bills::edit_bill(data, &id, &bill, day(SAVED_ON)))
		.unwrap();
	let next = |data: &BudgetData, id: &str| data.schedules[&ScheduleId::new(id)].next_date;
	let ours = home.export("ours.zip");
	let saved = home.read(&ours);
	for id in ["resumed", "new-dates"] {
		assert_eq!(next(&saved, id), next(home.data(), id), "{id}");
	}
}

#[test]
fn ln_5_actual_never_pays_again_for_a_date_whose_payment_was_redated() {
	let Some(oracle) = oracle() else { return };
	let mut home = Household::new("oracle-redated");
	let monthly = |start: &str| every(start, Frequency::Monthly);
	let twice = |start: &str| match monthly(start) {
		BillDate::Repeat(repeat) => BillDate::Repeat(Repeat {
			end: RepeatEnd::AfterOccurrences(2),
			..repeat
		}),
		once => once,
	};
	for (id, amount, date) in [
		("next-stays", -150_000, monthly("2027-02-01")),
		("last-one", -150_000, twice("2026-12-20")),
		("closed-short", -99_500, monthly("2027-01-15")),
		("into-the-next", -150_000, monthly("2027-01-01")),
		("resumed", -150_000, monthly("2027-01-10")),
	] {
		let bill = home.bill(amount, date, "home");
		home.add(id, &bill, &[]);
	}
	home.pay("closed-short", -9_950, "2027-01-15", ThatsAll, None)
		.unwrap();
	for today in [
		"2026-12-20",
		"2027-01-01",
		"2027-01-10",
		"2027-01-20",
		"2027-02-01",
	] {
		home.run(today);
	}
	for (id, date) in [
		("next-stays", "2027-01-29"),
		("last-one", "2027-01-17"),
		("closed-short", "2027-01-12"),
		("into-the-next", "2027-01-31"),
		("resumed", "2027-01-07"),
	] {
		let row = home.paying(id).pop().unwrap();
		home.redate(&row, day(date));
	}
	let id = ScheduleId::new("resumed");
	home.act(|data| bills::end_bill(data, &id, true)).unwrap();
	home.act(|data| bills::resume_bill(data, &id, day("2027-02-01")))
		.unwrap();

	let ours = home.export("ours.zip");
	let saved = home.read(&ours);
	let day_of = home.in_actual(&oracle, &ours, "2027-02-01", &[]);
	let february = home.read(&day_of);
	let posted: Vec<String> = added(&saved, &february).into_keys().collect();
	assert_eq!(posted, Vec::<String>::new());

	let march = home.read(&home.in_actual(&oracle, &day_of, "2027-03-01", &[]));
	let posted = added(&february, &march);
	for (id, expected) in [
		("next-stays", on("2027-03-01", -150_000)),
		("last-one", Vec::new()),
		("into-the-next", on("2027-03-01", -150_000)),
	] {
		assert_eq!(dated(posted.get(id), &home.checking), expected, "{id}");
	}
}

#[test]
fn ln_6_actual_posts_each_date_a_linked_row_left_unpaid_once() {
	let Some(oracle) = oracle() else { return };
	let mut home = Household::new("oracle-linked");
	for (id, posts) in [("by-hand", false), ("on-its-own", true)] {
		let mut bill = home.bill(-150_000, every("2027-01-10", Frequency::Weekly), "home");
		bill.posts_transaction = posts;
		home.add(id, &bill, &[]);
		home.link(id, -150_000, day("2027-01-24"));
		assert_eq!(
			home.left(id, SAVED_ON),
			[
				("2027-01-17".to_owned(), 150_000),
				("2027-01-24".to_owned(), 150_000),
				("2027-01-31".to_owned(), 150_000)
			]
		);
	}
	let ours = home.export("ours.zip");
	let saved = home.read(&ours);
	let january = home.in_actual(&oracle, &ours, SAVED_ON, &[]);
	let after = home.read(&january);
	let posted = added(&saved, &after);
	assert_eq!(dated(posted.get("by-hand"), &home.checking), []);
	assert_eq!(
		after.schedules[&ScheduleId::new("by-hand")].next_date,
		Some(day("2027-01-17"))
	);
	let unpaid = ["2027-01-17", "2027-01-24", "2027-01-31"]
		.map(|date| (date.to_owned(), -150_000))
		.to_vec();
	assert_eq!(dated(posted.get("on-its-own"), &home.checking), unpaid);

	home.run(SAVED_ON);
	let ours = added(&saved, home.data());
	assert_eq!(dated(ours.get("on-its-own"), &home.checking), unpaid);

	let again = home.read(&home.in_actual(&oracle, &january, "2027-02-01", &[]));
	assert_eq!(added(&after, &again), BTreeMap::new());
}

struct Rng(u64);

impl Rng {
	fn below(&mut self, n: u64) -> u64 {
		self.0 = self
			.0
			.wrapping_mul(6_364_136_223_846_793_005)
			.wrapping_add(1_442_695_040_888_963_407);
		(self.0 >> 33) % n
	}

	fn within(&mut self, low: i64, high: i64) -> i64 {
		low + i64::try_from(self.below(u64::try_from(high - low + 1).unwrap())).unwrap()
	}
}

fn moved(from: &str, days: i64) -> CivilDate {
	CivilDate::from(day(from).naive() + chrono::Duration::days(days))
}

/// Up to five things a person does to a bill by the day it's saved.
fn live_with(home: &mut Household, rng: &mut Rng, id: &str, usual: i64) {
	for _ in 0..rng.below(6) {
		let Some(first) = home.due(id, SAVED_ON).first().cloned() else {
			return;
		};
		let left = first.left.map_or(usual, |range| range.high.minor());
		let outcome = match rng.below(12) {
			10 | 11 => {
				let date = moved("2026-12-15", rng.within(0, 47));
				let amount = match rng.below(3) {
					0 => usual,
					1 => usual * rng.within(2, 4),
					_ => usual * rng.within(5, 15) / 10,
				};
				home.link(id, -amount, date);
				Ok(())
			}
			8 | 9 => {
				let rows = home.paying(id);
				if !rows.is_empty() {
					let row = &rows[rng.within(0, rows.len() as i64 - 1) as usize];
					let date = moved("2026-12-15", rng.within(0, 47));
					home.redate(row, date);
				}
				Ok(())
			}
			0 => home.act(|data| bills::skip_bill(data, &ScheduleId::new(id), None)),
			1 => {
				let amount = cents(usual * rng.within(5, 15) / 10);
				let on = first.date;
				home.act(|data| {
					let id = ScheduleId::new(id);
					bills::set_date_amount(data, &id, on, Some(amount), day(SAVED_ON))
				})
			}
			choice => {
				let amount = match choice {
					2 | 3 => left,
					4 => left * 2,
					_ => (left * rng.within(1, 9) / 10).max(1),
				};
				let latest = day(SAVED_ON).naive() - first.date.naive();
				let after = rng.within(-3, latest.num_days().max(-3));
				let date = CivilDate::from(first.date.naive() + chrono::Duration::days(after));
				let rest = if rng.below(3) == 0 {
					ThatsAll
				} else {
					StillDue
				};
				home.pay(
					id,
					-amount,
					&date.min(day(SAVED_ON)).to_string(),
					rest,
					None,
				)
			}
		};
		if let Err(error) = outcome {
			assert!(matches!(error, CoreError::Invalid(_)), "{id}: {error}");
		}
	}
}

/// The dates Veritas has nothing on yet, from the bill's next date.
fn untouched(home: &Household, id: &str, through: &str) -> Vec<(String, i64)> {
	let next = home.data().schedules[&ScheduleId::new(id)]
		.next_date
		.unwrap();
	home.due(id, through)
		.iter()
		.filter(|due| due.date >= next && due.paid == cents(0))
		.map(|due| (due.date.to_string(), 0))
		.collect()
}

#[test]
fn ln_6_actual_posts_only_the_dates_veritas_put_nothing_on() {
	let Some(oracle) = oracle() else { return };
	let mut home = Household::new("oracle-random-bills");
	let mut rng = Rng(0x293);
	let mut usual = BTreeMap::new();
	for n in 0..90 {
		let id = format!("bill-{n}");
		let amount = rng.within(20, 2_000) * 100;
		let frequency = [Frequency::Monthly, Frequency::Weekly][n % 2];
		let start = moved("2026-12-18", rng.within(0, 50)).to_string();
		let bill = home.bill(-amount, every(&start, frequency), "home");
		home.add(&id, &bill, &[]);
		live_with(&mut home, &mut rng, &id, amount);
		usual.insert(id, amount);
	}
	assert!(home.data().bill_payments.len() > 60);
	assert!(home.data().bill_occurrences.len() > 20);

	let ours = home.export("ours.zip");
	let mut before = home.read(&ours);
	let mut zip = ours;
	let mut from: BTreeMap<String, Vec<(String, i64)>> = BTreeMap::new();
	for today in [SAVED_ON, "2027-02-12"] {
		zip = home.in_actual(&oracle, &zip, today, &[]);
		let after = home.read(&zip);
		let posted = added(&before, &after);
		for (id, amount) in &usual {
			let done = from.entry(id.clone()).or_default();
			let expected: Vec<(String, i64)> = untouched(&home, id, today)
				.into_iter()
				.map(|(date, _)| (date, -amount))
				.filter(|due| !done.contains(due))
				.collect();
			assert_eq!(
				dated(posted.get(id), &home.checking),
				expected,
				"{id} on {today}"
			);
			done.extend(expected);
		}
		assert_eq!(after.bill_payments, home.data().bill_payments);
		assert_eq!(after.bill_occurrences, home.data().bill_occurrences);
		before = after;
	}
	assert!(from.values().map(Vec::len).sum::<usize>() > 40);
}
