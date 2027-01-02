//! A household's bills in memory, driven through the command bus.

use veritas_domain::AccountRate;
use veritas_domain::{
	Account, AccountId, AccountMeta, BudgetData, BudgetType, Category, CategoryGroup,
	CategoryGroupId, CategoryId, CategoryKind, CategoryMeta, Change, CivilDate, CoreError, Money,
	Payee, PayeeId, Row, ScheduleId, SplitRole, Store, StoreTransaction, Transaction,
	TransactionId,
};
use veritas_providers::ImportOptions;
use veritas_providers::csv_import::{DateFormat, Delimiter, Mapping, Role};
use veritas_rules::{
	Bill, BillAmount, BillDate, BillLine, DueDate, Frequency, LinkedRows, PayRequest, PostRequest,
	Repeat, RepeatEnd, Rest, RuleBook, Wait,
};
use veritas_session::bill_offers::BillOffer;
use veritas_session::csv_import::{self, AccountChoice, CsvImport, Spec};
use veritas_session::import::{self, Source, TransactionImport};
use veritas_session::{Access, Command, CommandBus, Permit, acquire, bills, transactions};

use crate::support::TempDir;

pub struct InMemory(BudgetData);

pub struct Pending<'a>(&'a mut InMemory, BudgetData);

impl Store for InMemory {
	type Transaction<'a> = Pending<'a>;

	fn begin(&mut self) -> Result<Pending<'_>, CoreError> {
		let pending = self.0.clone();
		Ok(Pending(self, pending))
	}
}

impl StoreTransaction for Pending<'_> {
	fn apply(&mut self, change: &Change) -> Result<(), CoreError> {
		assert!(change.starts_from(&self.1), "stale before: {change:?}");
		change.apply(&mut self.1);
		Ok(())
	}

	fn commit(self) -> Result<(), CoreError> {
		self.0.0 = self.1;
		Ok(())
	}

	fn rollback(self) -> Result<(), CoreError> {
		Ok(())
	}
}

pub struct Book {
	pub bus: CommandBus<InMemory>,
	pub today: CivilDate,
	pub clock: f64,
}

pub fn day(text: &str) -> CivilDate {
	let parts: Vec<u32> = text.split('-').map(|part| part.parse().unwrap()).collect();
	CivilDate::new(i32::try_from(parts[0]).unwrap(), parts[1], parts[2]).unwrap()
}

pub fn cents(minor: i64) -> Money {
	Money::from_minor(minor)
}

pub fn repeating(start: &str, frequency: Frequency) -> BillDate {
	BillDate::Repeat(Repeat {
		start: day(start),
		interval: 1,
		frequency,
		patterns: Vec::new(),
		weekend: None,
		end: RepeatEnd::Never,
	})
}

pub fn monthly(start: &str) -> BillDate {
	repeating(start, Frequency::Monthly)
}

pub fn weekly(start: &str) -> BillDate {
	repeating(start, Frequency::Weekly)
}

fn seed() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	for (id, off_budget) in [("checking", false), ("savings", false), ("loan", true)] {
		data.accounts.insert(
			AccountId::new(id),
			Account {
				id: AccountId::new(id),
				name: id.to_owned(),
				off_budget,
				closed: false,
				group: None,
				sort_order: 0.0,
				tombstone: false,
				last_reconciled: None,
			},
		);
	}
	for (id, transfer) in [
		("payee", None),
		("to-checking", Some("checking")),
		("to-savings", Some("savings")),
		("to-loan", Some("loan")),
	] {
		let id = PayeeId::new(id);
		data.payee_mapping.insert(id.clone(), id.clone());
		data.payees.insert(
			id.clone(),
			Payee {
				name: id.to_string(),
				id,
				transfer_account: transfer.map(AccountId::new),
				favorite: false,
				learn_categories: false,
				tombstone: false,
			},
		);
	}
	for (id, is_income) in [
		("bills", false),
		("dues", false),
		("interest", false),
		("escrow", false),
		("principal", false),
		("pay", true),
	] {
		let group = CategoryGroupId::new(if is_income { "income" } else { "spending" });
		data.category_groups
			.entry(group.clone())
			.or_insert_with(|| CategoryGroup {
				name: group.to_string(),
				id: group.clone(),
				is_income,
				hidden: false,
				sort_order: 0.0,
				tombstone: false,
			});
		data.category_mapping
			.insert(CategoryId::new(id), CategoryId::new(id));
		data.categories.insert(
			CategoryId::new(id),
			Category {
				id: CategoryId::new(id),
				name: id.to_owned(),
				group,
				is_income,
				hidden: false,
				sort_order: 0.0,
				tombstone: false,
			},
		);
	}
	data.category_meta.insert(
		CategoryId::new("principal"),
		CategoryMeta {
			kind: Some(CategoryKind::DebtPrincipal),
			tax_bucket: None,
			archived_on: None,
		},
	);
	data
}

pub fn bill(amount: BillAmount, date: BillDate) -> Bill {
	Bill {
		name: None,
		payee: Some(PayeeId::new("payee")),
		account: Some(AccountId::new("checking")),
		amount,
		date,
		category: Some(CategoryId::new(if amount.posted() > Money::ZERO {
			"pay"
		} else {
			"bills"
		})),
		posts_transaction: false,
	}
}

/// A line of `amount` into `category`, or of the rest.
pub fn line(amount: Option<i64>, category: &str) -> BillLine {
	BillLine {
		amount: amount.map(cents),
		category: Some(CategoryId::new(category)),
		..BillLine::default()
	}
}

/// Adds a loan account with its transfer payee and a balance from 2026.
/// A loan's details, and its rate in basis points.
#[derive(Clone, Default)]
pub struct Lent {
	pub meta: AccountMeta,
	pub rate_bps: Option<i64>,
}

impl From<AccountMeta> for Lent {
	fn from(meta: AccountMeta) -> Self {
		Lent {
			meta,
			rate_bps: None,
		}
	}
}

pub fn add_loan(data: &mut BudgetData, id: &str, owed: i64, lent: impl Into<Lent>) {
	let account = AccountId::new(id);
	let Lent { meta, rate_bps } = lent.into();
	if let Some(bps) = rate_bps {
		let rate = AccountRate::first(account.clone(), bps * 10_000);
		data.account_rates.insert(rate.key(), rate);
	}
	data.accounts.insert(
		account.clone(),
		Account {
			id: account.clone(),
			name: id.to_owned(),
			off_budget: true,
			closed: false,
			group: None,
			sort_order: 0.0,
			tombstone: false,
			last_reconciled: None,
		},
	);
	let payee = PayeeId::new(format!("to-{id}"));
	data.payee_mapping.insert(payee.clone(), payee.clone());
	data.payees.insert(
		payee.clone(),
		Payee {
			name: String::new(),
			id: payee,
			transfer_account: Some(account.clone()),
			favorite: false,
			learn_categories: false,
			tombstone: false,
		},
	);
	data.account_meta.insert(account.clone(), meta);
	let row = TransactionId::new(format!("{id}-start"));
	data.transactions.insert(
		row.clone(),
		Transaction {
			id: row,
			account,
			date: day("2026-01-01"),
			amount: cents(-owed),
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
		},
	);
}

pub fn exact(minor: i64) -> BillAmount {
	BillAmount::Exact(cents(minor))
}

pub fn about(minor: i64) -> BillAmount {
	BillAmount::About(cents(minor))
}

impl Book {
	pub fn new(today: &str) -> Self {
		Self::with(today, |_| {})
	}

	pub fn with(today: &str, change: impl FnOnce(&mut BudgetData)) -> Self {
		let mut data = seed();
		change(&mut data);
		let dir = TempDir::new("book");
		let Access::Writer(lock) = acquire(dir.path()).unwrap() else {
			panic!("a fresh folder is always free to lock");
		};
		Book {
			bus: CommandBus::new(data.clone(), InMemory(data), Permit::Write(&lock)),
			today: day(today),
			clock: 1.0,
		}
	}

	pub fn data(&self) -> &BudgetData {
		self.bus.data()
	}

	pub fn act(
		&mut self,
		plan: impl Fn(&BudgetData, CivilDate, f64) -> Result<Vec<Row>, CoreError>,
	) -> Result<(), CoreError> {
		self.clock += 1.0;
		let (today, clock) = (self.today, self.clock);
		self.bus.set_today(today);
		self.bus
			.perform(&move |data: &BudgetData| plan(data, today, clock))
			.map(|_| ())
	}

	/// Rows that were in the budget file when it was opened.
	pub fn found(&mut self, rows: impl Fn(&BudgetData) -> Vec<Row>) {
		let rows = rows(self.data());
		self.bus.perform_rows_outside_undo(rows).unwrap();
	}

	pub fn import(&mut self, command: &impl Command) -> Result<(), CoreError> {
		self.bus.set_today(self.today);
		self.bus.perform(command).map(|_| ())
	}

	pub fn add(&mut self, id: &str, bill: &Bill) {
		let id = ScheduleId::new(id);
		self.act(|data, today, _| bills::create_bill(data, &id, bill, today))
			.unwrap();
	}

	/// Adds a bill as of an earlier day, so its dates since then are waiting.
	pub fn add_since(&mut self, since: &str, id: &str, bill: &Bill) {
		let today = std::mem::replace(&mut self.today, day(since));
		self.add(id, bill);
		self.today = today;
	}

	pub fn add_lines(&mut self, id: &str, bill: &Bill, lines: &[BillLine]) {
		let id = ScheduleId::new(id);
		self.act(|data, today, _| {
			let rows = bills::create_bill(data, &id, bill, today)?;
			bills::with_lines(data, &id, rows, bill, lines)
		})
		.unwrap();
	}

	/// The row's lines as `(category, magnitude)`, in order.
	pub fn lines(&self, id: &TransactionId) -> Vec<(String, i64)> {
		transactions::children(self.data(), id)
			.iter()
			.map(|line| {
				let category = line.category.as_ref().map_or("none", |id| id.as_str());
				(category.to_owned(), line.amount.minor().abs())
			})
			.collect()
	}

	/// The row the daily run added to the bill for `date`.
	pub fn posted(&self, id: &str, date: &str) -> Option<TransactionId> {
		self.data()
			.bill_payments
			.values()
			.find(|payment| payment.bill.as_str() == id && payment.date == day(date))
			.map(|payment| payment.transaction.clone())
	}

	pub fn wait(&self, id: &str) -> Option<Wait> {
		veritas_rules::waits_for(
			&RuleBook::new(self.data()),
			self.data(),
			&LinkedRows::new(self.data()),
			&ScheduleId::new(id),
			self.today,
		)
		.unwrap()
	}

	pub fn opening(&self, id: &str, date: &str) -> i64 {
		let id = ScheduleId::new(id);
		veritas_rules::opening_amount(
			self.data(),
			&veritas_rules::LinkedRows::new(self.data()),
			&id,
			day(date),
			self.today,
		)
		.unwrap()
		.minor()
	}

	pub fn due(&self, id: &str, through: &str) -> Vec<DueDate> {
		veritas_rules::due_dates(
			self.data(),
			&LinkedRows::new(self.data()),
			&ScheduleId::new(id),
			day(through),
			self.today,
		)
		.unwrap()
	}

	/// Each waiting date through `through` with what it still needs.
	pub fn waiting(&self, id: &str, through: &str) -> Vec<(String, i64)> {
		self.due(id, through)
			.iter()
			.filter(|due| due.date <= day(through))
			.map(|due| (due.date.to_string(), due.left.unwrap().low.minor()))
			.collect()
	}

	pub fn left(&self, id: &str, through: &str) -> i64 {
		self.waiting(id, through).iter().map(|(_, left)| left).sum()
	}

	pub fn next(&self, id: &str) -> String {
		self.data().schedules[&ScheduleId::new(id)]
			.next_date
			.unwrap()
			.to_string()
	}

	pub fn completed(&self, id: &str) -> bool {
		self.data().schedules[&ScheduleId::new(id)].completed
	}

	/// Mark Paid on the first waiting date. `amount` is signed as the bill's.
	pub fn pay(&mut self, id: &str, amount: i64, date: &str, rest: Rest) -> TransactionId {
		self.try_pay(id, amount, date, rest).unwrap()
	}

	pub fn try_pay(
		&mut self,
		id: &str,
		amount: i64,
		date: &str,
		rest: Rest,
	) -> Result<TransactionId, CoreError> {
		let today = self.today.to_string();
		let first = self.due(id, &today)[0];
		let request = PayRequest {
			occurrence: first.date,
			showed: first.left,
			amount: cents(amount),
			date: day(date),
			rest,
			lines: None,
			sides: veritas_rules::Sides::new(),
		};
		self.send(id, &request)
	}

	pub fn send(&mut self, id: &str, request: &PayRequest) -> Result<TransactionId, CoreError> {
		let id = ScheduleId::new(id);
		self.newest(|book| {
			book.act(|data, today, clock| bills::pay_bill(data, &id, request, false, today, clock))
		})
	}

	pub fn post(&mut self, id: &str, dated_today: bool) -> Result<TransactionId, CoreError> {
		let today = self.today.to_string();
		let first = self.due(id, &today)[0];
		let request = PostRequest {
			occurrence: first.date,
			showed: first.left,
			dated_today,
		};
		let id = ScheduleId::new(id);
		self.newest(|book| {
			book.act(|data, today, clock| bills::post_bill_now(data, &id, &request, today, clock))
		})
	}

	/// The top-level row `write` adds on the bill's side.
	fn newest(
		&mut self,
		write: impl FnOnce(&mut Self) -> Result<(), CoreError>,
	) -> Result<TransactionId, CoreError> {
		let before: Vec<TransactionId> = self.data().bill_payments.keys().cloned().collect();
		write(self)?;
		Ok(self
			.data()
			.bill_payments
			.keys()
			.find(|id| !before.contains(id))
			.unwrap()
			.clone())
	}

	/// The daily run on `today`.
	pub fn run(&mut self, today: &str) {
		self.today = day(today);
		self.act(|data, today, clock| {
			bills::advance(data, today, clock).map(|planned| planned.rows)
		})
		.unwrap();
	}

	pub fn skip(&mut self, id: &str) -> Result<(), CoreError> {
		let id = ScheduleId::new(id);
		self.act(|data, _, _| bills::skip_bill(data, &id, None))
	}

	pub fn give(&mut self, id: &str, date: &str, amount: Option<i64>) -> Result<(), CoreError> {
		let id = ScheduleId::new(id);
		self.act(|data, today, _| {
			bills::set_date_amount(data, &id, day(date), amount.map(cents), today)
		})
	}

	pub fn row(&self, id: &TransactionId) -> &Transaction {
		&self.data().transactions[id]
	}

	pub fn set_amount(&mut self, id: &TransactionId, amount: i64) {
		self.act(|data, _, clock| {
			let mut draft = transactions::draft_of(data, id)?;
			draft.amount = cents(amount);
			transactions::edit(data, id, &draft, None, clock)
		})
		.unwrap();
	}

	pub fn delete(&mut self, id: &TransactionId) {
		self.act(|data, _, _| transactions::delete(data, id))
			.unwrap();
	}

	pub fn undo(&mut self) {
		self.bus.undo().unwrap();
	}

	/// What each month's payments of the bill come to.
	pub fn paid_in(&self, month: &str) -> i64 {
		veritas_rules::month_payments(
			self.data(),
			&LinkedRows::new(self.data()),
			veritas_domain::YearMonth::parse(month).unwrap(),
		)
		.iter()
		.map(|payment| payment.amount.minor())
		.sum()
	}

	/// A bank file of `(date, amount, payee)` rows into checking.
	pub fn bank_file(&self, rows: &[(&str, i64, &str)]) -> TransactionImport {
		let body: String = rows
			.iter()
			.enumerate()
			.map(|(at, (date, amount, payee))| {
				let date = date.replace('-', "");
				let sign = if *amount < 0 { "-" } else { "" };
				let (units, cents) = (amount.abs() / 100, amount.abs() % 100);
				let name = if payee.is_empty() {
					String::new()
				} else {
					format!("<NAME>{payee}")
				};
				format!(
					"<STMTTRN><TRNTYPE>OTHER<DTPOSTED>{date}<TRNAMT>{sign}{units}.{cents:02}<FITID>{date}-{at}{name}</STMTTRN>\n"
				)
			})
			.collect();
		TransactionImport {
			bytes: format!(
				"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>CHECKING</BANKACCTFROM><BANKTRANLIST>\n{body}</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n"
			)
			.into_bytes(),
			file_name: "bank.ofx".to_owned(),
			account: AccountId::new("checking"),
			statement: 0,
			options: ImportOptions::default(),
			choices: Vec::new(),
			mark_cleared: true,
			confirm_currency: false,
			today: self.today,
			now_ms: self.clock,
			batch: "batch".to_owned(),
			value: None,
			cancel: veritas_session::CancelToken::default(),
		}
	}

	/// A file with Date, Payee, Amount and Account columns, and what its
	/// review offers. `accounts` are in the order the file names them.
	pub fn csv_file(&self, file: &str, accounts: &[&str]) -> (CsvImport, Vec<BillOffer>) {
		let import = CsvImport {
			bytes: file.as_bytes().to_vec(),
			file_name: "all.csv".to_owned(),
			spec: Spec {
				mapping: Mapping {
					delimiter: Some(Delimiter::Comma),
					roles: [Role::Date, Role::Payee, Role::Amount, Role::Account]
						.map(Some)
						.to_vec(),
					date_format: Some(DateFormat::YearMonthDay),
					..Mapping::default()
				},
				tag_excluded: true,
				target: None,
				accounts: accounts
					.iter()
					.map(|id| AccountChoice::Existing(AccountId::new(*id)))
					.collect(),
				categories: Vec::new(),
			},
			choices: Vec::new(),
			mark_cleared: true,
			today: self.today,
			now_ms: self.clock,
			batch: "all".to_owned(),
			value: None,
			cancel: veritas_session::CancelToken::default(),
		};
		let shown = csv_import::prepare(
			self.data(),
			&import.bytes,
			&import.file_name,
			&import.spec,
			import.today,
			import.now_ms,
		)
		.unwrap();
		(import, shown.offers)
	}

	pub fn offers(&self, import: &TransactionImport) -> Vec<BillOffer> {
		import::preview(
			self.data(),
			Source {
				bytes: &import.bytes,
				file_name: &import.file_name,
			},
			&import.account,
			import.statement,
			&import.options,
			import.today,
		)
		.unwrap()
		.offers
	}
}
