#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! docs/finance/interest.md over a household's year, through the exported API
//! the way the app drives it. The test keeps its own books: each figure is
//! worked out here, from the bank's side, and every screen has to agree with
//! them after every month, after undo and redo, after the budget is saved,
//! closed and reopened partway, and after a trip through Actual.

#[path = "support/children.rs"]
mod children;

use std::collections::BTreeMap;
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::Value;
use veritas_ffi::{
	ActualExportOptions, BillAmount, BillDate, BillDraft, BillFrequency, BillPayment, BillRepeat,
	BillRepeatEnd, BillRest, BudgetMonth, BudgetPlace, CancelToken, CategoryKind, Change, Command,
	CsvImportRequest, CsvMapperRequest, EntityKind, GoalState, GoalSummary, ImportChoice,
	ImportInterestFigure, ImportRequest, ImportRowAction, ImportRowStatus, InterestArrives,
	InterestBasis, InterestCommand, InterestCompounds, InterestPosting, InterestRateDraft,
	KindTarget, LoanBillSwitch, LoanChargedOnAdded, LoanDetails, LoanInterestMethod, LoanPaying,
	LoanPaymentDraft, LoanStretch, Month, NewAccount, NewAccountKind, NewBudgetOptions,
	NumberFormat, NumberStyle, RegisterFilter, RegisterRow, RegisterScope, RegisterSort,
	RegisterSortKey, SavingsInterest, Session, SplitRow, TaxBucket, TransactionDraft,
};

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
	fn new() -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-interest-year-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn join(&self, name: &str) -> String {
		self.0.join(name).display().to_string()
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn created(change: &Change, kind: EntityKind) -> String {
	let mut made = change.entities.iter().filter(|entity| entity.kind == kind);
	made.find_map(|entity| entity.id.clone()).unwrap()
}

fn month_of(date: &str) -> Month {
	Month {
		year: date[..4].parse().unwrap(),
		month: date[5..7].parse().unwrap(),
	}
}

const DAYS_IN: [u32; 12] = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

fn day(month: u32, day: u32) -> String {
	format!("2027-{month:02}-{day:02}")
}

fn last_day(month: u32) -> String {
	day(month, DAYS_IN[month as usize - 1])
}

fn days(from: &str, to: &str) -> Vec<String> {
	let all = (1..=12).flat_map(|month| {
		let days = 1..=DAYS_IN[month as usize - 1];
		days.map(move |on| day(month, on))
	});
	all.filter(|on| on.as_str() >= from && on.as_str() <= to)
		.collect()
}

/// What one entry in the test's own books is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum What {
	Opening,
	Pay,
	Groceries,
	Escrow,
	LoanInterestPaid,
	/// Added to a loan nobody pays: an expense, and no cash.
	LoanInterestAdded,
	SavingsInterest,
	OffBudgetInterest,
	Principal,
}

#[derive(Debug, Clone)]
struct Entry {
	date: String,
	account: &'static str,
	amount: i64,
	what: What,
}

const CHECKING: &str = "Everyday";
const SAVINGS: &str = "Rainy day";
const OUTSIDE: &str = "Nest egg";
const HOME: &str = "Home";
const STUDY: &str = "Study";
const ACCOUNTS: [&str; 5] = [CHECKING, SAVINGS, OUTSIDE, HOME, STUDY];
const ON_BUDGET: [&str; 2] = [CHECKING, SAVINGS];

/// The household's money as the bank and the lenders would work it out.
#[derive(Debug, Clone, Default)]
struct Ledger {
	entries: Vec<Entry>,
	/// What a figure of ours is rounded to: 1 for a cent, 100 for a yen.
	unit: i64,
}

impl Ledger {
	fn put(&mut self, date: &str, account: &'static str, amount: i64, what: What) {
		self.entries.push(Entry {
			date: date.to_owned(),
			account,
			amount,
			what,
		});
	}

	fn balance(&self, account: &str, on: &str) -> i64 {
		let rows = self.entries.iter();
		rows.filter(|row| row.account == account && row.date.as_str() <= on)
			.map(|row| row.amount)
			.sum()
	}

	fn sum(&self, what: &[What], from: &str, to: &str) -> i64 {
		let rows = self.entries.iter().filter(|row| what.contains(&row.what));
		rows.filter(|row| (from..=to).contains(&row.date.as_str()))
			.map(|row| row.amount)
			.sum()
	}

	/// A month at an APY, a day at a time on each day's closing balance.
	fn earns(&self, account: &str, from: &str, to: &str, apy: impl Fn(&str) -> f64) -> i64 {
		let mut built = 0.0_f64;
		for on in days(from, to) {
			let day_factor = (1.0 + apy(&on)).powf(1.0 / 365.0) - 1.0;
			built += (self.balance(account, &on) as f64 + built) * day_factor;
		}
		self.rounded(built)
	}

	fn rounded(&self, built: f64) -> i64 {
		(built / self.unit as f64).round() as i64 * self.unit
	}

	/// A mortgage's month, on what it owed on the due date before.
	fn mortgage_month(&self, due_before: &str) -> i64 {
		self.rounded(-self.balance(HOME, due_before) as f64 * 0.04625 / 12.0)
	}

	/// The student loan's days from `from` through `to`.
	fn study_days(&self, from: &str, to: &str) -> i64 {
		let mut built = 0.0_f64;
		for on in days(from, to) {
			let rows = self.entries.iter().filter(|row| row.account == STUDY);
			let charged = charged(
				rows.filter(|row| row.date <= on)
					.map(|row| (row.amount, row.what == What::Principal)),
			);
			built += charged as f64 * 0.068 / 365.25;
		}
		self.rounded(built)
	}
}

/// What a student loan's interest is charged on, from its rows in order and
/// whether each is a payment. Interest added while nobody paid isn't charged
/// interest, and a payment covers what was added before it first.
fn charged(rows: impl Iterator<Item = (i64, bool)>) -> i64 {
	let (mut owed, mut added) = (0, 0);
	for (at, (amount, is_payment)) in rows.enumerate() {
		owed -= amount;
		if is_payment {
			added = (added - amount).max(0);
		} else if at > 0 {
			added -= amount;
		}
	}
	(owed - added).max(0)
}

struct Categories {
	pay: String,
	savings_interest: String,
	groceries: String,
	loan_interest: String,
	escrow: String,
	principal: String,
}

struct Household {
	session: Arc<Session>,
	ids: BTreeMap<&'static str, String>,
	categories: Categories,
	bill: String,
	today: String,
	ledger: Ledger,
	scratch: Scratch,
}

fn new_account(session: &Session, name: &str, kind: NewAccountKind, starting: i64) -> String {
	let change = session.perform(Command::CreateAccount {
		account: NewAccount {
			name: name.to_owned(),
			kind,
			starting_balance: starting,
			loan: None,
			savings_rate: None,
		},
	});
	created(&change.unwrap(), EntityKind::Account)
}

fn new_category(session: &Session, name: &str, income: bool) -> String {
	let month = session.budget_month(month_of("2026-12-31"), "2026-12-31".to_owned());
	let mut groups = month.unwrap().groups.into_iter();
	let group = groups.find(|group| group.is_income == income).unwrap();
	let change = session.perform(Command::CreateCategory {
		group_id: group.id,
		name: name.to_owned(),
	});
	created(&change.unwrap(), EntityKind::Category)
}

impl Household {
	/// December 31, 2026: everything is set up and nothing has happened yet.
	fn new() -> Self {
		Self::in_currency("USD")
	}

	fn in_currency(code: &str) -> Self {
		let scratch = Scratch::new();
		let today = "2026-12-31".to_owned();
		let session = block_on(Session::create_budget(
			"Household".to_owned(),
			scratch.join("budget"),
			NumberFormat {
				currency: Some(code.to_owned()),
				style: NumberStyle::CommaDot,
				hide_decimals: code != "USD",
				symbol_first: None,
				symbol_space: None,
			},
			NewBudgetOptions {
				retirement_401k: false,
				hsa: false,
				accounts: Vec::new(),
			},
			today.clone(),
			CancelToken::new(),
		))
		.unwrap();
		let mut ids = BTreeMap::new();
		let mut ledger = Ledger {
			unit: if code == "USD" { 1 } else { 100 },
			..Ledger::default()
		};
		for (name, kind, starting) in [
			(CHECKING, NewAccountKind::Checking, 2_500_000),
			(SAVINGS, NewAccountKind::Savings, 1_000_000),
			(OUTSIDE, NewAccountKind::Investment, 500_000),
			(HOME, NewAccountKind::Mortgage, 30_000_000),
			(STUDY, NewAccountKind::StudentLoan, 1_200_000),
		] {
			ids.insert(name, new_account(&session, name, kind, starting));
			let owed = [HOME, STUDY].contains(&name);
			let signed = if owed { -starting } else { starting };
			ledger.put(&today, name, signed, What::Opening);
		}
		let categories = Categories {
			pay: new_category(&session, "Pay", true),
			savings_interest: new_category(&session, "Savings interest", true),
			groceries: new_category(&session, "Food at home", false),
			loan_interest: new_category(&session, "Interest on loans", false),
			escrow: new_category(&session, "Property tax and insurance", false),
			principal: match session.kind_target(CategoryKind::DebtPrincipal).unwrap() {
				KindTarget::One { category_id } => category_id,
				other => panic!("{other:?}"),
			},
		};
		session
			.perform(Command::SetCategoryTaxBucket {
				category_id: categories.savings_interest.clone(),
				bucket: Some(TaxBucket::InterestIncome),
			})
			.unwrap();
		let mut home = Household {
			session,
			ids,
			categories,
			bill: String::new(),
			today,
			ledger,
			scratch,
		};
		home.track();
		home
	}

	fn track(&mut self) {
		let last_arrived = Some("2026-12-31".to_owned());
		for (account, posting) in [
			(SAVINGS, InterestPosting::AskMe),
			(OUTSIDE, InterestPosting::AddIt),
		] {
			let on_budget = account == SAVINGS;
			let category = self.categories.savings_interest.clone();
			self.tell(InterestCommand::SaveSavings {
				account_id: self.id(account),
				interest: SavingsInterest {
					is_on: true,
					posting,
					arrives: InterestArrives::EveryMonth,
					compounds: InterestCompounds::EveryDay,
					last_arrived: last_arrived.clone(),
					category_id: on_budget.then_some(category),
					rate: Some(apy(None, 4_400_000)),
				},
			});
		}
		let mortgage = self.loan_details(HOME);
		self.tell(InterestCommand::SaveLoanDetails {
			account_id: self.id(HOME),
			details: LoanDetails {
				rate_e8: Some(4_625_000),
				payment: Some(204_000),
				payment_day: Some(1),
				method: LoanInterestMethod::Monthly,
				last_payment: Some("2026-12-01".to_owned()),
				..mortgage
			},
		});
		let bill = self.act(Command::CreateBill {
			bill_id: None,
			bill: BillDraft {
				name: Some("Mortgage".to_owned()),
				payee_id: Some(self.transfer_payee(HOME)),
				account_id: Some(self.id(CHECKING)),
				amount: BillAmount::Exact { amount: -204_000 },
				date: BillDate::Repeat {
					repeat: BillRepeat {
						start: "2027-02-01".to_owned(),
						interval: 1,
						frequency: BillFrequency::Monthly,
						patterns: Vec::new(),
						weekend: None,
						end: BillRepeatEnd::Never,
					},
				},
				category_id: Some(self.categories.principal.clone()),
				auto_post: false,
				extras: None,
				filed_as: None,
				icon: None,
				lines: None,
				parties: None,
			},
		});
		self.bill = created(&bill, EntityKind::Schedule);
	}

	/// Nobody pays the student loan from January 1.
	fn defer_study(&self) {
		let study = self.loan_details(STUDY);
		self.tell(InterestCommand::SaveLoanDetails {
			account_id: self.id(STUDY),
			details: LoanDetails {
				rate_e8: Some(6_800_000),
				method: LoanInterestMethod::DailyOverAYearOf36525,
				paying: LoanPaying::No {
					since: "2027-01-01".to_owned(),
					is_building: true,
					starts_again: None,
					charged_on_added: LoanChargedOnAdded::NotYet,
				},
				..study
			},
		});
	}

	fn id(&self, account: &str) -> String {
		self.ids[account].clone()
	}

	fn act(&self, command: Command) -> Change {
		self.session.perform(command).unwrap()
	}

	fn tell(&self, command: InterestCommand) {
		self.act(self.agreed(command));
	}

	/// The command once the person agreed to what it changes.
	fn agreed(&self, command: InterestCommand) -> Command {
		let today = self.today.clone();
		let shown = self
			.session
			.interest_changes(command.clone(), today.clone());
		Command::Interest {
			command,
			today,
			shown: shown.ok().flatten(),
			previewed: None,
		}
	}

	fn loan_details(&self, loan: &str) -> LoanDetails {
		let form = self.session.loan_details(self.id(loan), self.today.clone());
		form.unwrap().details
	}

	fn transfer_payee(&self, account: &str) -> String {
		let id = Some(self.id(account));
		let mut payees = self.session.payees().unwrap().into_iter();
		payees
			.find(|payee| payee.transfer_account_id == id)
			.unwrap()
			.id
	}

	/// Opens the budget on a later day, which runs what's due.
	fn on(&mut self, today: &str) {
		self.today = today.to_owned();
		self.session.maintain(today.to_owned()).unwrap();
	}

	/// The month's pay on the 5th and food on the 20th.
	fn live(&mut self, month: u32) {
		for (date, amount, category, what) in [
			(day(month, 5), 700_000, &self.categories.pay, What::Pay),
			(
				day(month, 20),
				-61_300 - i64::from(month) * 417,
				&self.categories.groceries,
				What::Groceries,
			),
		] {
			self.session
				.perform(Command::AddTransaction {
					transaction: TransactionDraft {
						id: None,
						account_id: self.ids[CHECKING].clone(),
						date: date.clone(),
						amount,
						payee_id: None,
						payee_name: Some(format!("{what:?}")),
						category_id: Some(category.clone()),
						notes: None,
						cleared: true,
						splits: Vec::new(),
					},
				})
				.unwrap();
			self.ledger.put(&date, CHECKING, amount, what);
		}
	}

	fn paid(&mut self, date: &str, loan: &'static str, [interest, escrow, principal]: [i64; 3]) {
		let ledger = &mut self.ledger;
		ledger.put(date, CHECKING, -interest, What::LoanInterestPaid);
		ledger.put(date, CHECKING, -escrow, What::Escrow);
		ledger.put(date, CHECKING, -principal, What::Principal);
		ledger.put(date, loan, principal, What::Principal);
	}

	/// Record payment with what it opens with. Gives the interest it filled in.
	fn record_payment(&self, loan: &str, date: &str, total: i64, escrow: i64) -> i64 {
		let mut draft = LoanPaymentDraft {
			id: None,
			from_account_id: self.id(CHECKING),
			loan_account_id: self.id(loan),
			date: date.to_owned(),
			total,
			interest: 0,
			escrow,
			fees: 0,
			principal_category_id: self.categories.principal.clone(),
			interest_category_id: Some(self.categories.loan_interest.clone()),
			escrow_category_id: Some(self.categories.escrow.clone()),
			fees_category_id: None,
			notes: Some(self.id(loan)),
			cleared: false,
			fund_principal: false,
			sides: Vec::new(),
		};
		let due = self.session.loan_payment_preview(draft.clone()).unwrap();
		draft.interest = due.due.unwrap().interest.unwrap_or(0);
		let interest = draft.interest;
		self.act(Command::RecordLoanPayment { payment: draft });
		interest
	}

	/// Mark Paid on the mortgage's card, with the lines it shows.
	fn mark_mortgage_paid(&self, amount: i64) -> Vec<i64> {
		let page = self.session.bills_overview(self.today.clone()).unwrap();
		let mut cards = page.needs_you.into_iter().chain(page.coming_up);
		let card = cards.find(|card| card.bill_id == self.bill).unwrap();
		assert_eq!(card.wait, None);
		let payment = BillPayment {
			bill_id: self.bill.clone(),
			occurrence: card.date,
			showed: card.date_left,
			amount: -amount,
			date: self.today.clone(),
			rest: BillRest::StillDue,
			lines: None,
			sides: Vec::new(),
			budget_principal: false,
		};
		let shown = self
			.session
			.bill_payment_preview(payment.clone(), self.today.clone())
			.unwrap();
		assert_eq!(shown.problem, None);
		self.act(Command::PayBill { payment });
		let mut parts = shown.lines;
		parts.sort_by_key(|line| line.loan_account_id.is_some() && line.part.is_none());
		parts.into_iter().map(|line| -line.amount).collect()
	}

	fn waiting(&self) -> Vec<(String, i64)> {
		let shows = self
			.session
			.account_interest(self.id(SAVINGS), self.today.clone())
			.unwrap();
		let waiting = shows.waiting.into_iter();
		waiting.map(|entry| (entry.end, entry.amount)).collect()
	}

	fn register(&self, account: &str) -> Vec<RegisterRow> {
		let scope = RegisterScope::Account {
			account_id: self.id(account),
		};
		let sort = RegisterSort {
			key: RegisterSortKey::Date,
			ascending: true,
		};
		self.session
			.register(scope, RegisterFilter::default(), sort, 0, 500)
			.unwrap()
			.rows
	}

	/// Every place a figure appears, against the test's own books.
	fn agrees(&self, when: &str) {
		let today = self.today.as_str();
		let session = &self.session;
		let cancel = CancelToken::new;
		let ledger = &self.ledger;
		let owns = |account: &str| ledger.balance(account, today);
		let net_worth: i64 = ACCOUNTS.iter().map(|account| owns(account)).sum();
		let cash: i64 = ON_BUDGET.iter().map(|account| owns(account)).sum();

		let sidebar: BTreeMap<String, i64> = session
			.accounts()
			.unwrap()
			.accounts
			.into_iter()
			.map(|account| (account.name, account.total))
			.collect();
		let expected: BTreeMap<String, i64> = ACCOUNTS
			.iter()
			.map(|account| ((*account).to_owned(), owns(account)))
			.collect();
		assert_eq!(sidebar, expected, "{when}: the sidebar");
		for account in ACCOUNTS {
			let rows = self.register(account);
			let running = rows.last().and_then(|row| row.running_balance);
			assert_eq!(running, Some(owns(account)), "{when}: {account}'s register");
		}
		for loan in [HOME, STUDY] {
			let shows = session
				.account_interest(self.id(loan), self.today.clone())
				.unwrap();
			assert_eq!(shows.loan.unwrap().owed, -owns(loan), "{when}: {loan} owed");
		}

		let waiting = session.interest_overview(self.today.clone()).unwrap();
		let waiting = usize::try_from(waiting.waiting).unwrap();
		assert_eq!(waiting, self.waiting().len(), "{when}: the sidebar's count");
		let totals = block_on(session.account_totals(self.today.clone(), cancel())).unwrap();
		assert_eq!(
			(totals.on_budget, totals.net_worth, totals.gap),
			(cash, net_worth, None),
			"{when}: the totals over the accounts"
		);
		let sheet = block_on(session.balance_sheet(self.today.clone(), cancel())).unwrap();
		assert_eq!(sheet.net_worth, net_worth, "{when}: the balance sheet");
		assert_eq!(
			sheet.total_liabilities,
			-owns(HOME) - owns(STUDY),
			"{when}: what is owed"
		);
		let forecast =
			block_on(session.forecast(self.today.clone(), Vec::new(), cancel())).unwrap();
		assert_eq!(forecast.net_worth_today, net_worth, "{when}: the forecast");
		let starts: BTreeMap<String, i64> = forecast
			.accounts_today
			.into_iter()
			.map(|account| (account.name, account.balance))
			.collect();
		assert_eq!(starts, expected, "{when}: where the forecast starts");

		if today >= "2027-01-01" {
			self.statements_agree(when);
		}
	}

	fn statements_agree(&self, when: &str) {
		let session = &self.session;
		let cancel = CancelToken::new;
		let ledger = &self.ledger;
		let this = month_of(&self.today).month;
		let months = |of| Month {
			year: 2027,
			month: of,
		};
		let worth = block_on(session.net_worth(months(1), months(this), cancel())).unwrap();
		let profit = block_on(session.net_profit(months(1), months(this), cancel())).unwrap();
		let flows = block_on(session.cash_flow(months(1), months(this), cancel())).unwrap();
		for month in 1..=this {
			let (first, last) = (day(month, 1), last_day(month));
			let of = |what: &[What]| ledger.sum(what, &first, &last);
			let at = |on: &str| -> i64 { ACCOUNTS.iter().map(|a| ledger.balance(a, on)).sum() };
			let before = if month == 1 {
				"2026-12-31".to_owned()
			} else {
				last_day(month - 1)
			};
			let income = of(&[What::Pay, What::SavingsInterest]);
			let paid_out = of(&[What::Groceries, What::Escrow, What::LoanInterestPaid]);
			let added = of(&[What::LoanInterestAdded]);
			let expenses = -paid_out - added;
			let principal: i64 = [HOME, STUDY]
				.iter()
				.flat_map(|loan| {
					ledger
						.entries
						.iter()
						.filter(move |row| row.account == *loan)
				})
				.filter(|row| row.what == What::Principal)
				.filter(|row| (first.as_str()..=last.as_str()).contains(&row.date.as_str()))
				.map(|row| row.amount)
				.sum();
			let index = month as usize - 1;
			let label = format!("{when}, month {month}");
			assert_eq!(worth[index].net_worth, at(&last), "{label}: Net worth");

			let column = &profit.months[index];
			assert_eq!(
				[
					column.income.total,
					column.expenses.total,
					column.added_interest.total,
					column.net_profit.total,
					column.debt_paydown.total,
				],
				[income, expenses, -added, income - expenses, principal],
				"{label}: Net Profit"
			);
			let statement =
				block_on(session.income_statement(first.clone(), last.clone(), cancel())).unwrap();
			assert_eq!(
				[
					statement.total_revenue.total,
					statement.total_expenses.total,
					statement.added_interest.total,
					statement.net_income.total,
				],
				[income, expenses, -added, income - expenses],
				"{label}: Income statement"
			);
			let equity =
				block_on(session.owners_equity(first.clone(), last.clone(), cancel())).unwrap();
			assert_eq!(
				[
					equity.opening,
					equity.net_income.total,
					equity.off_budget_interest.total,
					equity.revaluations.total,
					equity.loan_entries.total,
					equity.closing,
				],
				[
					at(&before),
					income - expenses,
					of(&[What::OffBudgetInterest]),
					0,
					0,
					at(&last),
				],
				"{label}: Owner's equity"
			);
			let cash = |on: &str| -> i64 { ON_BUDGET.iter().map(|a| ledger.balance(a, on)).sum() };
			let flow = &flows[index];
			assert_eq!(
				[
					flow.opening,
					flow.added_interest.total,
					flow.debt_paydown.total.abs(),
					flow.closing
				],
				[cash(&before), -added, principal, cash(&last)],
				"{label}: Cash flow"
			);
		}

		let tax = block_on(session.tax_summary(2027, cancel())).unwrap();
		let counted: i64 = tax
			.buckets
			.iter()
			.filter(|bucket| bucket.bucket == TaxBucket::InterestIncome)
			.map(|bucket| bucket.total)
			.sum();
		let year = |what: &[What]| ledger.sum(what, "2027-01-01", "2027-12-31");
		assert_eq!(
			counted,
			year(&[What::SavingsInterest]),
			"{when}: Tax summary"
		);
		let outside: i64 = tax.off_budget_interest.iter().map(|one| one.total).sum();
		assert_eq!(
			outside,
			year(&[What::OffBudgetInterest]),
			"{when}: interest listed outside the total"
		);
		let waits: Vec<_> = tax.waiting_interest.into_iter().map(|w| w.date).collect();
		let waiting: Vec<_> = self.waiting().into_iter().map(|(end, _)| end).collect();
		assert_eq!(waits, waiting, "{when}: what the tax summary says waits");
	}

	/// Each month's automatic rows: the savings outside the budget, and the
	/// student loan while nobody pays it.
	fn added_by_itself(&mut self, month: u32) {
		let (first, last) = (day(month, 1), last_day(month));
		let earned = self.ledger.earns(OUTSIDE, &first, &last, |_| 0.044);
		self.ledger
			.put(&last, OUTSIDE, earned, What::OffBudgetInterest);
		if month <= 6 {
			let built = self.ledger.study_days(&first, &last);
			self.ledger
				.put(&last, STUDY, -built, What::LoanInterestAdded);
		}
	}

	/// Saves the document, quits, and opens it again on the same day.
	fn quit_and_reopen(&mut self, into: &str) {
		let document = self.scratch.join("Household.veritas");
		let temp = self.scratch.join("Household.saving");
		let header = self
			.session
			.write_document(temp.clone(), "Test Mac".to_owned())
			.unwrap();
		std::fs::rename(&temp, &document).unwrap();
		self.session.record_saved(header).unwrap();
		self.session.close().unwrap();
		self.session = children::while_no_child_starts(|| {
			block_on(Session::load_document(
				document,
				self.scratch.join(into),
				"Household".to_owned(),
				CancelToken::new(),
			))
		})
		.unwrap();
		let today = self.today.clone();
		self.on(&today);
	}
}

impl Household {
	fn export_to_actual(&self, name: &str) -> String {
		let zip = self.scratch.join(name);
		block_on(self.session.export_actual_zip(
			zip.clone(),
			ActualExportOptions::default(),
			CancelToken::new(),
		))
		.unwrap();
		zip
	}

	/// Exports to Actual and goes on in what comes back.
	fn go_through_actual(&mut self, name: &str) {
		let zip = self.export_to_actual(&format!("{name}.zip"));
		self.session.close().unwrap();
		self.session = block_on(Session::import_actual_zip(
			zip,
			self.scratch.join(name),
			self.today.clone(),
			CancelToken::new(),
		))
		.unwrap();
		let today = self.today.clone();
		self.on(&today);
	}

	fn forecast_of(&self, loan: &str) -> i64 {
		let forecast = block_on(self.session.forecast(
			self.today.clone(),
			Vec::new(),
			CancelToken::new(),
		))
		.unwrap();
		let horizon = &forecast.baseline.horizons[0];
		let on = month_of(&self.today).month + 3;
		assert_eq!((horizon.months, horizon.month.month), (3, on));
		let mut accounts = horizon.accounts.iter();
		accounts
			.find(|account| account.name == loan)
			.unwrap()
			.balance
	}

	fn undo_everything(&self) -> usize {
		let mut steps = 0;
		while self.session.state().unwrap().can_undo {
			self.session.undo().unwrap();
			steps += 1;
		}
		steps
	}

	fn redo_everything(&self) -> usize {
		let mut steps = 0;
		while self.session.state().unwrap().can_redo {
			self.session.redo().unwrap();
			steps += 1;
		}
		steps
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

/// Each account's balance as Actual sums it, from its own import of the file.
fn balances_in_actual(oracle: &Path, zip: &str) -> BTreeMap<String, i64> {
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.args(["src/main.ts", "dump", zip, "--today", "2027-12-31"]),
	)
	.expect("node runs");
	assert!(
		output.status.success(),
		"Actual couldn't import {zip}: {}",
		String::from_utf8_lossy(&output.stderr)
	);
	let dump: Value = serde_json::from_slice(&output.stdout).unwrap();
	let rows = |table: &str| dump["tables"][table]["rows"].as_array().unwrap();
	let names: BTreeMap<&str, &str> = rows("accounts")
		.iter()
		.map(|row| (row["id"].as_str().unwrap(), row["name"].as_str().unwrap()))
		.collect();
	let mut balances = BTreeMap::new();
	for row in rows("transactions") {
		if row["tombstone"] == 1 || row["isParent"] == 1 {
			continue;
		}
		let name = names[row["acct"].as_str().unwrap()].to_owned();
		*balances.entry(name).or_insert(0) += row["amount"].as_i64().unwrap();
	}
	balances
}

fn apy(from: Option<&str>, rate_e8: i64) -> InterestRateDraft {
	InterestRateDraft {
		from: from.map(str::to_owned),
		rate_e8,
		basis: InterestBasis::Apy,
		forgives_unpaid: false,
	}
}

/// A bank's OFX file: each line's date, amount and name.
fn bank_file(lines: &[(&str, i64, &str)]) -> Vec<u8> {
	let mut body = String::new();
	for (date, cents, name) in lines {
		let posted = date.replace('-', "");
		let kind = if name.contains("INTEREST") {
			"INT"
		} else {
			"CREDIT"
		};
		body += &format!(
			"<STMTTRN><TRNTYPE>{kind}<DTPOSTED>{posted}<TRNAMT>{}<FITID>{posted}-{name}<NAME>{name}</STMTTRN>\n",
			dollars(*cents)
		);
	}
	format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nSECURITY:NONE\nENCODING:USASCII\nCHARSET:1252\nCOMPRESSION:NONE\nOLDFILEUID:NONE\nNEWFILEUID:NONE\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>SAVINGS</BANKACCTFROM><BANKTRANLIST>\n{body}</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n"
	)
	.into_bytes()
}

fn dollars(cents: i64) -> String {
	format!("{}.{:02}", cents / 100, cents % 100)
}

const BANKS_NAME: &str = "INTEREST PAID";

impl Household {
	/// Imports the bank's interest line with what the review picks by itself.
	fn import_interest(&mut self, date: &str, cents: i64) -> ImportInterestFigure {
		let request = ImportRequest {
			file: bank_file(&[(date, cents, BANKS_NAME)]),
			file_name: "savings.ofx".to_owned(),
			account_id: self.id(SAVINGS),
			statement: 0,
			date_order: None,
			today: self.today.clone(),
		};
		let shown = block_on(
			self.session
				.import_preview(request.clone(), CancelToken::new()),
		)
		.unwrap();
		let row = &shown.rows[0];
		let ImportRowStatus::Interest { interest } = &row.status else {
			panic!("{:?}", row.status);
		};
		self.act(Command::ImportTransactions {
			request: request.clone(),
			choices: vec![ImportChoice {
				row: row.index,
				action: row.default_action,
				existing: None,
				toward: None,
			}],
			mark_cleared: true,
			confirm_currency: true,
			value: None,
		});
		let again = block_on(self.session.import_preview(request, CancelToken::new())).unwrap();
		assert_eq!(again.rows[0].default_action, ImportRowAction::Skip);
		interest.figure
	}

	fn answer(&mut self, end: &str, figure: i64) {
		self.tell(InterestCommand::Add {
			account_id: self.id(SAVINGS),
			end: end.to_owned(),
			unpaid_id: None,
		});
		self.ledger.put(end, SAVINGS, figure, What::SavingsInterest);
	}
}

/// January through December 2027. `partway` runs at each month's start, before
/// anything is answered or paid.
fn a_year(home: &mut Household, mut partway: impl FnMut(&mut Household, u32)) {
	let rate = |on: &str| if on < "2027-05-16" { 0.044 } else { 0.04 };
	let earned =
		|ledger: &Ledger, month: u32| ledger.earns(SAVINGS, &day(month, 1), &last_day(month), rate);

	home.on("2027-01-01");
	home.defer_study();
	let interest = home.record_payment(HOME, "2027-01-01", 204_000, 45_000);
	assert_eq!(interest, home.ledger.rounded(115_625.0));
	home.paid("2027-01-01", HOME, [interest, 45_000, 159_000 - interest]);
	home.live(1);
	home.on("2027-01-31");
	assert!(home.waiting().is_empty(), "the day isn't over");
	home.agrees("before the first interest");

	for month in 2..=12 {
		home.added_by_itself(month - 1);
		home.on(&day(month, 1));
		partway(home, month);
		match month {
			3 => {}
			4 => {
				let [feb, mar] = [2, 3].map(|due| home.ledger.mortgage_month(&day(due, 1)));
				let parts = [feb + mar, 90_000, 408_000 - 90_000 - feb - mar];
				assert_eq!(home.mark_mortgage_paid(408_000), parts, "March and April");
				home.paid("2027-04-01", HOME, parts);
			}
			_ => {
				let due = home.ledger.mortgage_month(&day(month - 1, 1));
				let parts = [due, 45_000, 204_000 - 45_000 - due];
				assert_eq!(home.mark_mortgage_paid(204_000), parts, "month {month}");
				home.paid(&day(month, 1), HOME, parts);
			}
		}
		let end = last_day(month - 1);
		let figure = earned(&home.ledger, month - 1);
		match month {
			// The person's own figure for February, from the bank's site.
			3 => {
				assert_eq!(home.waiting(), [(end.clone(), figure)]);
				home.agrees("while February waits");
				home.tell(InterestCommand::AddOwn {
					account_id: home.id(SAVINGS),
					end,
					date: "2027-03-01".to_owned(),
					amount: 3_330,
					unpaid_id: None,
				});
				home.ledger
					.put("2027-03-01", SAVINGS, 3_330, What::SavingsInterest);
			}
			// The bank's file arrives while March still waits.
			4 => {
				assert_eq!(home.waiting(), [(end.clone(), figure)]);
				let found = home.import_interest(&end, figure + 7);
				assert_eq!(found, ImportInterestFigure::Missing);
				home.ledger
					.put(&end, SAVINGS, figure + 7, What::SavingsInterest);
				assert!(home.waiting().is_empty(), "the bank answered it");
			}
			// The bank paid nothing for April.
			5 => {
				home.tell(InterestCommand::Skip {
					account_id: home.id(SAVINGS),
					end,
					unpaid_id: None,
				});
				assert!(home.waiting().is_empty());
			}
			// May was added at the old rate before anyone heard of the new one.
			6 => {
				let old = home.ledger.earns(SAVINGS, &day(5, 1), &end, |_| 0.044);
				assert_eq!(home.waiting(), [(end.clone(), old)]);
				home.answer(&end, old);
				home.agrees("May at the old rate");
				home.tell(InterestCommand::SetRate {
					account_id: home.id(SAVINGS),
					rate: apy(Some("2027-05-16"), 4_000_000),
				});
				home.agrees("a new rate changes no figure by itself");
				home.tell(InterestCommand::UseNew {
					account_id: home.id(SAVINGS),
					end: end.clone(),
					unpaid_id: None,
				});
				home.ledger.entries.pop();
				assert_ne!(figure, old);
				home.ledger
					.put(&end, SAVINGS, figure, What::SavingsInterest);
			}
			// Nobody looks at savings until October.
			7..=9 => {}
			10 => {
				let mut later = home.ledger.clone();
				let months: Vec<_> = (6..=9)
					.map(|waits| {
						let figure = earned(&later, waits);
						later.put(&last_day(waits), SAVINGS, figure, What::SavingsInterest);
						(last_day(waits), figure)
					})
					.collect();
				assert_eq!(home.waiting(), months, "each on top of the one before");
				home.agrees("four months waiting");
				home.tell(InterestCommand::AddAll { account_id: None });
				home.ledger = later;
			}
			// Added, and then the bank's own figure takes its place.
			11 => {
				home.answer(&end, figure);
				home.agrees("October as an estimate");
				let found = home.import_interest("2027-11-01", figure - 5);
				assert_eq!(found, ImportInterestFigure::Estimate);
				home.ledger.entries.pop();
				home.ledger
					.put("2027-11-01", SAVINGS, figure - 5, What::SavingsInterest);
			}
			_ => {
				assert_eq!(home.waiting(), [(end.clone(), figure)]);
				home.answer(&end, figure);
			}
		}
		home.agrees(&format!("the 1st of month {month}"));

		home.live(month);
		if month == 5 {
			home.on("2027-05-15");
			let extra = home.record_payment(HOME, "2027-05-15", 100_000, 0);
			assert_eq!(extra, 0, "nothing is due between two due dates");
			home.paid("2027-05-15", HOME, [0, 0, 100_000]);
		}
		if month == 6 {
			let details = home.loan_details(STUDY);
			home.tell(InterestCommand::SaveLoanDetails {
				account_id: home.id(STUDY),
				details: LoanDetails {
					paying: LoanPaying::Yes {
						first_payment: Some("2027-07-10".to_owned()),
					},
					bill: LoanBillSwitch::Leave,
					..details
				},
			});
		}
		if month >= 7 {
			let on = day(month, 10);
			home.on(&on);
			let from = if month == 7 {
				day(7, 1)
			} else {
				day(month - 1, 10)
			};
			let due = home.ledger.study_days(&from, &day(month, 9));
			let interest = home.record_payment(STUDY, &on, 30_000, 0);
			assert_eq!(interest, due, "the student loan's payment in month {month}");
			home.paid(&on, STUDY, [due, 0, 30_000 - due]);
		}
		home.on(&last_day(month));
		home.agrees(&format!("the last day of month {month}"));
	}
}

#[test]
fn a_households_year_of_interest_agrees_everywhere() {
	let mut home = Household::new();
	home.agrees("before anything happens");
	let mut foreseen = Vec::new();
	a_year(&mut home, |home, month| {
		// Nothing out of the ordinary is paid in the three months after these.
		match month {
			2..=3 => foreseen.push((STUDY, month + 3, home.forecast_of(STUDY))),
			8..=9 => foreseen.push((HOME, month + 3, home.forecast_of(HOME))),
			_ => {}
		}
	});
	for (loan, month, balance) in foreseen {
		let came = home.ledger.balance(loan, &last_day(month));
		assert_eq!(balance, came, "{loan} in month {month}, three months ahead");
	}
	let added = [What::LoanInterestAdded];
	let added = home.ledger.sum(&added, "2027-01-01", "2027-12-31");
	assert_eq!(added, -40_437, "INT-4.6");

	let first = home.ledger.clone();
	let steps = home.undo_everything();
	assert!(steps > 70, "{steps}");
	assert!(home.session.accounts().unwrap().accounts.is_empty());
	assert_eq!(home.redo_everything(), steps);
	home.agrees("everything undone and done again");
	assert_eq!(home.ledger.entries.len(), first.entries.len());
}

#[test]
fn a_year_of_interest_survives_quitting_and_reopening_partway() {
	let mut home = Household::new();
	a_year(&mut home, |home, month| {
		if [3, 6, 8, 11].contains(&month) {
			let waiting = home.waiting();
			home.quit_and_reopen(&format!("reopened-{month}"));
			assert_eq!(home.waiting(), waiting);
		}
	});
}

#[test]
fn a_year_of_interest_survives_trips_through_actual_partway() {
	let mut home = Household::new();
	a_year(&mut home, |home, month| {
		if [2, 5, 9, 12].contains(&month) {
			let waiting = home.waiting();
			home.go_through_actual(&format!("back-{month}"));
			assert_eq!(home.waiting(), waiting);
		}
	});
	let zip = home.export_to_actual("year.zip");
	let Some(oracle) = oracle() else {
		return;
	};
	let expected: BTreeMap<String, i64> = ACCOUNTS
		.iter()
		.map(|account| {
			let balance = home.ledger.balance(account, "2027-12-31");
			((*account).to_owned(), balance)
		})
		.collect();
	assert_eq!(balances_in_actual(&oracle, &zip), expected);
}

impl Household {
	fn budget_of(&self, month: u32) -> BudgetMonth {
		let month = Month { year: 2027, month };
		self.session
			.budget_month(month, self.today.clone())
			.unwrap()
	}

	/// Every envelope and To Budget hold exactly what the accounts do.
	fn budget_holds_the_cash(&self, month: u32, when: &str) {
		let sheet = self.budget_of(month);
		let spending = sheet.groups.iter().filter(|group| !group.is_income);
		let held: i64 = spending
			.flat_map(|group| &group.envelopes)
			.map(|envelope| envelope.available)
			.sum();
		let accounts = self.session.accounts().unwrap().accounts.into_iter();
		let cash = accounts.filter(|account| !account.off_budget);
		let cash: i64 = cash.map(|account| account.total).sum();
		assert_eq!(held + sheet.to_budget, cash, "{when}");
	}

	fn goal(&self) -> GoalSummary {
		let goals = self.session.goals(self.today.clone()).unwrap().goals;
		goals
			.into_iter()
			.find(|goal| goal.name == "New roof")
			.unwrap()
	}

	fn goal_is(&self, state: GoalState, available: i64, spent: i64, when: &str) {
		let goal = self.goal();
		assert_eq!(
			(goal.state, goal.available, goal.spent),
			(state, available, spent),
			"{when}"
		);
	}

	/// Income, expenses and Net profit for one month.
	fn profit(&self, month: u32) -> [i64; 3] {
		let month = Month { year: 2027, month };
		let report = block_on(self.session.net_profit(month, month, CancelToken::new()));
		let total = report.unwrap().total;
		[
			total.income.total,
			total.expenses.total,
			total.net_profit.total,
		]
	}

	fn file(&self, row: &RegisterRow, category: &str) {
		self.act(Command::EditTransaction {
			transaction_id: row.id.clone(),
			transaction: TransactionDraft {
				id: None,
				account_id: row.account_id.clone(),
				date: row.date.clone(),
				amount: row.amount,
				payee_id: row.payee_id.clone(),
				payee_name: None,
				category_id: Some(category.to_owned()),
				notes: row.notes.clone(),
				cleared: row.cleared,
				splits: Vec::new(),
			},
		});
	}
}

fn split(rows: &[(Option<&str>, i64)]) -> Vec<SplitRow> {
	let rows = rows.iter().map(|(category, amount)| SplitRow {
		place: BudgetPlace {
			category_id: category.map(str::to_owned),
		},
		amount: *amount,
	});
	rows.collect()
}

/// A goal through interest coming in, going out and paying a loan's interest,
/// then closing with money left.
#[test]
fn a_goals_envelope_follows_every_way_interest_reaches_it() {
	let mut home = Household::new();
	home.on("2027-01-01");
	home.live(1);
	home.act(Command::CreateGoal {
		name: "New roof".to_owned(),
		target: 50_000,
		target_date: None,
		icon: None,
		color: None,
	});
	let envelope = home.goal().category_id;
	let budget = |home: &Household, month, amount| {
		home.act(Command::SetBudget {
			month: Month { year: 2027, month },
			category_id: envelope.clone(),
			amount,
		});
	};
	budget(&home, 1, 46_500);
	home.goal_is(GoalState::Active, 46_500, 0, "set aside");

	// A goal isn't somewhere interest can be sent.
	let shows = home
		.session
		.account_interest(home.id(SAVINGS), home.today.clone());
	let mut interest = shows.unwrap().savings.unwrap().interest;
	interest.category_id = Some(envelope.clone());
	let refused = home.session.perform(Command::Interest {
		command: InterestCommand::SaveSavings {
			account_id: home.id(SAVINGS),
			interest,
		},
		today: home.today.clone(),
		shown: None,
		previewed: None,
	});
	assert!(refused.is_err(), "{refused:?}");

	// January's interest arrives. It's money to budget, and the goal is untouched.
	home.on("2027-02-02");
	let (end, earned) = home.waiting()[0].clone();
	assert_eq!(
		earned,
		home.ledger
			.earns(SAVINGS, "2027-01-01", "2027-01-31", |_| 0.044)
	);
	let to_budget = home.budget_of(1).to_budget;
	home.tell(InterestCommand::Add {
		account_id: home.id(SAVINGS),
		end: end.clone(),
		unpaid_id: None,
	});
	assert_eq!(home.budget_of(1).to_budget, to_budget + earned);
	home.goal_is(GoalState::Active, 46_500, 0, "interest is to budget");
	home.budget_holds_the_cash(1, "January's interest");
	let food = 61_717;
	assert_eq!(
		home.profit(1),
		[700_000 + earned, food, 700_000 + earned - food]
	);

	// They file it in the goal's envelope by hand, which reaches the target.
	let row = home.register(SAVINGS).pop().unwrap();
	assert_eq!((row.date.as_str(), row.amount), (end.as_str(), earned));
	home.file(&row, &envelope);
	home.goal_is(
		GoalState::Reached,
		46_500 + earned,
		-earned,
		"filed in the goal",
	);
	assert_eq!(home.budget_of(1).to_budget, to_budget);
	home.budget_holds_the_cash(1, "filed in the goal");
	assert_eq!(
		home.profit(1),
		[700_000, food - earned, 700_000 + earned - food]
	);
	assert!(home.waiting().is_empty(), "January isn't asked about again");

	// A lower rate from January 11 offers less, and Update takes it from the goal.
	// A goal once reached stays so (DEBT-8.2).
	home.tell(InterestCommand::SetRate {
		account_id: home.id(SAVINGS),
		rate: apy(Some("2027-01-11"), 2_000_000),
	});
	let rate = |on: &str| if on < "2027-01-11" { 0.044 } else { 0.02 };
	let less = home.ledger.earns(SAVINGS, "2027-01-01", "2027-01-31", rate);
	let revised = home
		.session
		.account_interest(home.id(SAVINGS), home.today.clone())
		.unwrap()
		.revised;
	assert_eq!((revised[0].recorded, revised[0].now), (earned, less));
	home.tell(InterestCommand::UseNew {
		account_id: home.id(SAVINGS),
		end,
		unpaid_id: None,
	});
	home.goal_is(
		GoalState::ReachedSpent,
		46_500 + less,
		-less,
		"Update took it below the target",
	);
	home.budget_holds_the_cash(1, "after Update");
	home.session.undo().unwrap();
	home.goal_is(
		GoalState::Reached,
		46_500 + earned,
		-earned,
		"Update undone",
	);
	home.session.redo().unwrap();

	// The mortgage's interest is paid from the goal.
	let mut draft = LoanPaymentDraft {
		id: None,
		from_account_id: home.id(CHECKING),
		loan_account_id: home.id(HOME),
		date: "2027-02-01".to_owned(),
		total: 408_000,
		interest: 0,
		escrow: 0,
		fees: 0,
		principal_category_id: home.categories.principal.clone(),
		interest_category_id: Some(envelope.clone()),
		escrow_category_id: None,
		fees_category_id: None,
		notes: None,
		cleared: false,
		fund_principal: false,
		sides: Vec::new(),
	};
	let due = home.session.loan_payment_preview(draft.clone()).unwrap();
	draft.interest = due.due.unwrap().interest.unwrap();
	let paid = draft.interest;
	assert_eq!(paid, 2 * 115_625, "January and February");
	budget(&home, 2, paid + 10_000);
	home.goal_is(
		GoalState::Reached,
		56_500 + less + paid,
		-less,
		"budgeted for the interest",
	);
	home.act(Command::RecordLoanPayment {
		payment: draft.clone(),
	});
	let left = 56_500 + less;
	home.goal_is(
		GoalState::Reached,
		left,
		paid - less,
		"the loan's interest is spending",
	);
	home.budget_holds_the_cash(2, "the loan's interest");
	assert_eq!(home.profit(2), [0, paid, -paid]);

	// Interest added to a loan nobody pays is an expense in no envelope.
	home.defer_study();
	home.on("2027-03-01");
	let study = home.register(STUDY).into_iter();
	let added: i64 = study
		.filter(|row| row.date == "2027-02-28")
		.map(|row| -row.amount)
		.sum();
	assert_eq!(added, 6_255);
	home.goal_is(
		GoalState::Reached,
		left,
		paid - less,
		"added to the student loan",
	);
	home.budget_holds_the_cash(3, "added to the student loan");

	// It closes, and what's left is given out.
	let before = home.budget_of(3);
	home.act(Command::CloseGoal {
		goal_id: home.goal().id,
		balance: left,
		rows: split(&[
			(Some(&home.categories.groceries), 20_000),
			(None, left - 20_000),
		]),
		move_later_to: None,
	});
	home.goal_is(GoalState::Closed, 0, paid - less, "closed");
	let after = home.budget_of(3);
	assert_eq!(after.to_budget, before.to_budget + left - 20_000);
	home.budget_holds_the_cash(3, "closed");
	assert_eq!(home.profit(2), [0, paid + added, -paid - added]);

	assert!(!home.goal().new_activity);

	// The next payment opens with no envelope for its interest, and one
	// recorded in the closed goal's all the same says it was spent from.
	let next = home
		.session
		.loan_payment_defaults(home.id(HOME), home.today.clone())
		.unwrap();
	assert_eq!(next.interest_category_id, None);
	assert_eq!(
		next.principal_category_id,
		Some(home.categories.principal.clone())
	);
	draft.date = "2027-03-01".to_owned();
	draft.interest = next.interest.unwrap();
	home.ledger
		.put("2027-02-01", HOME, 408_000 - paid, What::Principal);
	assert_eq!(draft.interest, home.ledger.mortgage_month("2027-02-01"));
	home.act(Command::RecordLoanPayment {
		payment: draft.clone(),
	});
	let goal = home.goal();
	assert!(goal.new_activity);
	assert_eq!(
		(goal.state, goal.available),
		(GoalState::Closed, -draft.interest)
	);
	home.budget_holds_the_cash(3, "a payment from the closed goal");
	home.session.undo().unwrap();
	assert!(!home.goal().new_activity);

	let sheets = [1, 2, 3].map(|month| home.budget_of(month));
	let goal = home.goal();
	home.quit_and_reopen("reopened");
	assert_eq!([1, 2, 3].map(|month| home.budget_of(month)), sheets);
	assert_eq!(home.goal(), goal);
	home.go_through_actual("back");
	let money = |sheets: &[BudgetMonth; 3]| {
		sheets
			.each_ref()
			.map(|sheet| (sheet.to_budget, sheet.available, sheet.spent, sheet.income))
	};
	let back = [1, 2, 3].map(|month| home.budget_of(month));
	assert_eq!(money(&back), money(&sheets));
}

/// INT-9.2: a yen is stored as hundredths like a dollar, and every figure of
/// ours is a whole one.
#[test]
fn a_year_of_interest_agrees_everywhere_without_decimal_places() {
	for code in ["JPY", "KRW"] {
		let mut home = Household::in_currency(code);
		a_year(&mut home, |home, month| match month {
			4 | 10 => home.quit_and_reopen(&format!("reopened-{month}")),
			2 | 7 => home.go_through_actual(&format!("back-{month}")),
			_ => {}
		});
		let format = home.session.overview(home.today.clone()).unwrap();
		assert_eq!(
			format.number_format.unwrap().currency,
			Some(code.to_owned())
		);
		let ours = [What::OffBudgetInterest, What::LoanInterestAdded];
		let mut ours = home
			.ledger
			.entries
			.iter()
			.filter(|row| ours.contains(&row.what));
		assert!(ours.all(|row| row.amount % 100 == 0), "{code}");
		let zip = home.export_to_actual("year.zip");
		let Some(oracle) = oracle() else {
			continue;
		};
		let expected = ACCOUNTS.iter().map(|account| {
			let balance = home.ledger.balance(account, "2027-12-31");
			((*account).to_owned(), balance)
		});
		assert_eq!(
			balances_in_actual(&oracle, &zip),
			expected.collect::<BTreeMap<_, _>>(),
			"{code}"
		);
	}
}

/// Savings with January an estimate, February the person's own figure and
/// March and April waiting, then the bank's lines for all four in one file.
fn four_months_and_the_banks_file() -> (Household, Vec<(&'static str, i64, &'static str)>) {
	let mut home = Household::new();
	home.on("2027-03-01");
	home.answer("2027-01-31", 3_664);
	home.tell(InterestCommand::AddOwn {
		account_id: home.id(SAVINGS),
		end: "2027-02-28".to_owned(),
		date: "2027-03-01".to_owned(),
		amount: 3_330,
		unpaid_id: None,
	});
	home.on("2027-05-02");
	assert_eq!(home.waiting().len(), 2);
	let lines = vec![
		("2027-01-31", 3_660, BANKS_NAME),
		("2027-02-28", 3_325, BANKS_NAME),
		("2027-03-15", 25_000, "MOBILE DEPOSIT"),
		("2027-03-31", 3_741, BANKS_NAME),
		("2027-04-30", 3_702, BANKS_NAME),
	];
	(home, lines)
}

/// Every month once: January at the bank's figure, February at the person's.
fn has_every_month_once(home: &Household) {
	let rows: Vec<_> = home
		.register(SAVINGS)
		.into_iter()
		.filter(|row| !row.starting_balance)
		.map(|row| (row.date, row.amount, row.cleared))
		.collect();
	let expected = [
		("2027-01-31", 3_660),
		("2027-03-01", 3_330),
		("2027-03-15", 25_000),
		("2027-03-31", 3_741),
		("2027-04-30", 3_702),
	];
	let expected = expected.map(|(date, amount)| (date.to_owned(), amount, true));
	assert_eq!(rows, expected);
	assert!(home.waiting().is_empty());
	let year = home.session.income_statement(
		"2027-01-01".to_owned(),
		"2027-05-02".to_owned(),
		CancelToken::new(),
	);
	let interest = 3_660 + 3_330 + 3_741 + 3_702;
	let income = block_on(year).unwrap();
	let mut named = income.revenue.iter().flat_map(|group| &group.categories);
	let named = named.find(|category| category.name == "Savings interest");
	assert_eq!(named.unwrap().total, interest);
	let tax = block_on(home.session.tax_summary(2027, CancelToken::new())).unwrap();
	assert_eq!(tax.buckets[0].total, interest);
}

#[test]
fn a_banks_file_for_four_months_leaves_each_month_once() {
	let (home, lines) = four_months_and_the_banks_file();
	let request = ImportRequest {
		file: bank_file(&lines),
		file_name: "savings.ofx".to_owned(),
		account_id: home.id(SAVINGS),
		statement: 0,
		date_order: None,
		today: home.today.clone(),
	};
	let look = || {
		let look = home
			.session
			.import_preview(request.clone(), CancelToken::new());
		block_on(look).unwrap().rows
	};
	let choices = look().into_iter().map(|row| ImportChoice {
		row: row.index,
		action: row.default_action,
		existing: match row.status {
			ImportRowStatus::Interest { interest } => {
				interest.existing.map(|row| row.transaction_id)
			}
			_ => None,
		},
		toward: None,
	});
	home.act(Command::ImportTransactions {
		request: request.clone(),
		choices: choices.collect(),
		mark_cleared: true,
		confirm_currency: true,
		value: None,
	});
	has_every_month_once(&home);
	let again = look();
	assert!(
		again
			.iter()
			.all(|row| row.default_action == ImportRowAction::Skip),
		"{again:?}"
	);
}

#[test]
fn a_banks_csv_for_four_months_leaves_each_month_once() {
	let (home, lines) = four_months_and_the_banks_file();
	let mut file = "Date,Description,Amount\n".to_owned();
	for (date, cents, name) in lines {
		file += &format!("{date},{name},{}\n", dollars(cents));
	}
	let file = file.into_bytes();
	let savings = home.id(SAVINGS);
	let mapped = block_on(home.session.csv_mapper(
		CsvMapperRequest {
			file: file.clone(),
			mapping: None,
			start_from_saved_id: None,
			expected_preset: None,
			target_account_id: Some(savings.clone()),
			tag_excluded: true,
			today: home.today.clone(),
		},
		CancelToken::new(),
	))
	.unwrap();
	assert!(mapped.ready, "{:?}", mapped.problems);
	let request = CsvImportRequest {
		file,
		file_name: "savings.csv".to_owned(),
		mapping: mapped.mapping,
		tag_excluded: true,
		target_account_id: Some(savings),
		accounts: Vec::new(),
		categories: Vec::new(),
		today: home.today.clone(),
	};
	let look = || {
		let look = home
			.session
			.csv_import_preview(request.clone(), Vec::new(), CancelToken::new());
		block_on(look).unwrap()
	};
	home.act(Command::ImportCsv {
		request: request.clone(),
		choices: Vec::new(),
		mark_cleared: true,
		batch: "batch".to_owned(),
		value: None,
	});
	has_every_month_once(&home);
	assert_eq!(look().summary.added, 0, "the same file again adds nothing");
}

/// Two transfers post themselves on the 10th while nobody opens the app until
/// May, and each month's interest is on the balance they left.
#[test]
fn months_away_earn_interest_on_the_transfers_that_posted_meanwhile() {
	let mut home = Household::new();
	home.on("2027-01-01");
	for account in [SAVINGS, OUTSIDE] {
		home.act(Command::CreateBill {
			bill_id: None,
			bill: BillDraft {
				name: Some(format!("Into {account}")),
				payee_id: Some(home.transfer_payee(account)),
				account_id: Some(home.id(CHECKING)),
				amount: BillAmount::Exact { amount: -20_000 },
				date: BillDate::Repeat {
					repeat: BillRepeat {
						start: "2027-01-10".to_owned(),
						interval: 1,
						frequency: BillFrequency::Monthly,
						patterns: Vec::new(),
						weekend: None,
						end: BillRepeatEnd::Never,
					},
				},
				category_id: (account == OUTSIDE).then(|| home.categories.groceries.clone()),
				auto_post: true,
				extras: None,
				filed_as: None,
				icon: None,
				lines: None,
				parties: None,
			},
		});
	}
	home.on("2027-05-05");

	for month in 1..=4 {
		for account in [SAVINGS, OUTSIDE] {
			home.ledger
				.put(&day(month, 10), account, 20_000, What::Principal);
		}
	}
	let transfers = |account| {
		let rows = home.register(account).into_iter();
		let rows = rows.filter(|row| row.amount == 20_000).map(|row| row.date);
		rows.collect::<Vec<_>>()
	};
	let tenths: Vec<_> = (1..=4).map(|month| day(month, 10)).collect();
	assert_eq!(transfers(SAVINGS), tenths);
	assert_eq!(transfers(OUTSIDE), tenths);

	let mut expected = BTreeMap::new();
	for account in [SAVINGS, OUTSIDE] {
		for month in 1..=4 {
			let (first, last) = (day(month, 1), last_day(month));
			let earned = home.ledger.earns(account, &first, &last, |_| 0.044);
			home.ledger
				.put(&last, account, earned, What::SavingsInterest);
			expected
				.entry(account)
				.or_insert_with(Vec::new)
				.push((last, earned));
		}
	}
	assert_eq!(
		home.waiting(),
		expected[SAVINGS],
		"what waits for an answer"
	);
	let added = home.register(OUTSIDE).into_iter();
	let added = added.filter(|row| !row.starting_balance && row.amount != 20_000);
	let added: Vec<_> = added.map(|row| (row.date, row.amount)).collect();
	assert_eq!(added, expected[OUTSIDE], "what was added");
}

/// Days since 1970-01-01, for walking a calendar the core has no part in.
fn number(date: &str) -> i64 {
	let part = |at: std::ops::Range<usize>| date[at].parse::<i64>().unwrap();
	let (mut year, month, day) = (part(0..4), part(5..7), part(8..10));
	if month <= 2 {
		year -= 1;
	}
	let shifted = (month + 9) % 12;
	let leap_days = year / 4 - year / 100 + year / 400;
	365 * year + leap_days + (shifted * 306 + 5) / 10 + day - 719_469
}

fn date_of(number: i64) -> String {
	let mut year = 1970 + number / 366;
	while number_of_year(year + 1) <= number {
		year += 1;
	}
	let month = (1..=12)
		.rev()
		.find(|month| self::number(&format!("{year}-{month:02}-01")) <= number)
		.unwrap();
	let first = self::number(&format!("{year}-{month:02}-01"));
	format!("{year}-{month:02}-{:02}", number - first + 1)
}

fn number_of_year(year: i64) -> i64 {
	number(&format!("{year}-01-01"))
}

/// One period's interest, a day at a time on each day's closing balance.
fn period(rows: &[(i64, i64)], rates: &[(i64, f64)], start: i64, end: i64) -> i64 {
	let mut built = 0.0_f64;
	for on in start..=end {
		let held = rows.iter().filter(|(date, _)| *date <= on);
		let held: i64 = held.map(|(_, amount)| amount).sum();
		let rate = rates.iter().rev().find(|(from, _)| *from <= on);
		if held > 0 {
			built += (held as f64 + built) * rate.map_or(0.0, |(_, rate)| rate / 365.0);
		}
	}
	built.round() as i64
}

struct Dice(u64);

impl Dice {
	fn roll(&mut self, sides: i64) -> i64 {
		self.0 = self
			.0
			.wrapping_mul(6_364_136_223_846_793_005)
			.wrapping_add(1_442_695_040_888_963_407);
		i64::try_from((self.0 >> 33) % u64::try_from(sides).unwrap()).unwrap()
	}
}

/// A household somebody uses in any order at all.
struct Storm {
	home: Household,
	dice: Dice,
	study_rows: u32,
	log: Vec<String>,
	trips: u32,
	/// Off once a loan's rate or stretch was changed after the fact, which
	/// leaves payments already split as they are.
	study_adds_up: bool,
	/// Months no longer all run from the 1st to the last day.
	setup_changed: bool,
}

impl Storm {
	fn new(seed: u64) -> Self {
		let mut home = Household::new();
		home.on("2027-01-01");
		home.defer_study();
		Storm {
			home,
			dice: Dice(seed),
			study_rows: 0,
			log: vec![format!("seed {seed}")],
			trips: 0,
			study_adds_up: true,
			setup_changed: false,
		}
	}

	/// What every screen shows, to compare before and after.
	fn screens(&self) -> String {
		let home = &self.home;
		let session = &home.session;
		let today = home.today.clone();
		let mut shown = String::new();
		for account in session.accounts().unwrap().accounts {
			shown += &format!("{} {} {}\n", account.name, account.total, account.cleared);
		}
		for account in [SAVINGS, OUTSIDE, STUDY, HOME] {
			let id = home.id(account);
			let shows = session.account_interest(id.clone(), today.clone());
			shown += &format!("{:?}\n", shows.unwrap());
			shown += &format!("{:?}\n", session.interest_rates(id).unwrap());
		}
		for loan in [HOME, STUDY] {
			shown += &format!("{:?}\n", home.loan_details(loan));
		}
		let year = month_of(&today).year;
		for year in 2027..=year {
			let tax = block_on(session.tax_summary(year, CancelToken::new())).unwrap();
			shown += &format!("{:?} {:?}\n", tax.buckets, tax.off_budget_interest);
		}
		shown + &self.statements()
	}

	/// The year so far, with the statements tied to each other and to the rows.
	fn statements(&self) -> String {
		let home = &self.home;
		let session = &home.session;
		let (first, last) = ("2027-01-01".to_owned(), home.today.clone());
		let token = CancelToken::new;
		let sheet = block_on(session.balance_sheet(last.clone(), token())).unwrap();
		let income = block_on(session.income_statement(first.clone(), last.clone(), token()));
		let income = income.unwrap();
		let equity = block_on(session.owners_equity(first.clone(), last.clone(), token())).unwrap();
		let flow = block_on(session.cash_flow_statement(first, last.clone(), token())).unwrap();
		let forecast = block_on(session.forecast(last.clone(), Vec::new(), token())).unwrap();
		let accounts = session.accounts().unwrap().accounts;
		let total: i64 = accounts.iter().map(|account| account.total).sum();
		let on_budget = accounts.iter().filter(|account| !account.off_budget);
		let cash: i64 = on_budget.map(|account| account.total).sum();
		let story = self.log.join("; ");
		assert_eq!(sheet.net_worth, total, "{story}");
		assert_eq!(equity.closing, total, "{story}");
		assert_eq!(forecast.net_worth_today, total, "{story}");
		assert_eq!(flow.closing, cash, "{story}");
		assert_eq!(equity.net_income, income.net_income, "{story}");
		assert_eq!(flow.net_profit.total, income.net_income.total, "{story}");
		let explained = equity.opening
			+ equity.net_income.total
			+ equity.off_budget_interest.total
			+ equity.revaluations.total
			+ equity.loan_entries.total
			+ equity.starting_balances.total;
		assert_eq!(explained, total, "{story}");
		let added: i64 = home
			.register(STUDY)
			.iter()
			.filter(|row| row.transfer_account_id.is_none() && !row.starting_balance)
			.map(|row| -row.amount)
			.sum();
		assert_eq!(income.added_interest.total, added, "{story}");
		format!("{sheet:?}\n{income:?}\n{equity:?}\n{flow:?}\n")
	}

	/// An account's rates by the first day of each, a year's nominal rate.
	fn rates(&self, account: &str) -> Vec<(i64, f64)> {
		let rates = self.home.session.interest_rates(self.home.id(account));
		let mut rates: Vec<(i64, f64)> = rates
			.unwrap()
			.rates
			.into_iter()
			.map(|rate| {
				assert_eq!(rate.basis, InterestBasis::Apy);
				let yearly = rate.rate_e8 as f64 / 1e8;
				let nominal = 365.0 * ((1.0 + yearly).powf(1.0 / 365.0) - 1.0);
				let from = rate.from.as_deref().map_or(0, number);
				(from, (nominal * 1e8).round() / 1e8)
			})
			.collect();
		rates.sort_by_key(|(from, _)| *from);
		rates
	}

	/// Each month that waits, worked out again from the register and the rates.
	fn waiting_is_right(&self, account: &str) {
		let home = &self.home;
		let shows = home
			.session
			.account_interest(home.id(account), home.today.clone())
			.unwrap();
		let mut rows: Vec<(i64, i64)> = home
			.register(account)
			.into_iter()
			.map(|row| (number(&row.date), row.amount))
			.collect();
		let rates = self.rates(account);
		for entry in shows.waiting {
			let end = number(&entry.end);
			let figure = period(&rows, &rates, number(&entry.start), end);
			assert_eq!(entry.amount, figure, "{entry:?} {}", self.log.join("; "));
			rows.push((end, figure));
		}
	}

	/// Each month we added, worked out again: one that would come to something
	/// else now is offered, at that figure, and no other is.
	fn offers_are_right(&self, account: &str) {
		if self.setup_changed {
			return;
		}
		let home = &self.home;
		let shows = home
			.session
			.account_interest(home.id(account), home.today.clone())
			.unwrap();
		let rates = self.rates(account);
		let rows = home.register(account);
		let mut expected = Vec::new();
		for row in rows.iter().filter(|row| row.is_unconfirmed_estimate) {
			let others: Vec<_> = rows
				.iter()
				.filter(|other| other.id != row.id)
				.map(|other| (number(&other.date), other.amount))
				.collect();
			let mut first = row.date.clone();
			first.replace_range(8.., "01");
			let now = period(&others, &rates, number(&first), number(&row.date));
			if now != row.amount {
				expected.push((row.date.clone(), row.amount, now));
			}
		}
		let offered: Vec<_> = shows
			.revised
			.into_iter()
			.map(|one| (one.end, one.recorded, one.now))
			.collect();
		assert_eq!(offered, expected, "{account}: {}", self.log.join("; "));
	}

	/// Every day of the student loan's interest is counted once: added, paid,
	/// or still unpaid. Each figure is rounded, so they may differ by a cent each.
	fn study_counts_each_day_once(&self) {
		if !self.study_adds_up {
			return;
		}
		let home = &self.home;
		// A payment on the day interest is added covers it.
		let mut rows = home.register(STUDY);
		rows.sort_by_key(|row| {
			let is_payment = row.transfer_account_id.is_some();
			(row.date.clone(), !row.starting_balance, is_payment)
		});
		let shows = home
			.session
			.account_interest(home.id(STUDY), home.today.clone())
			.unwrap()
			.loan
			.unwrap();
		let (start, today) = (number("2027-01-01"), number(&home.today));
		let mut built = 0.0_f64;
		for on in start..today {
			let base = charged(
				rows.iter()
					.filter(|row| number(&row.date) <= on)
					.map(|row| (row.amount, row.transfer_account_id.is_some())),
			);
			built += base as f64 * 0.068 / 365.25;
		}
		let added: i64 = rows
			.iter()
			.filter(|row| row.transfer_account_id.is_none() && !row.starting_balance)
			.map(|row| -row.amount)
			.sum();
		let paid = self.interest_paid(STUDY);
		let unpaid = shows.with_interest.map_or(0, |all| all - shows.owed);
		let counted = (added + paid + unpaid) as f64;
		let slack = f64::from(self.study_rows) * 0.5 + rows.len() as f64 * 0.5 + 1.0;
		assert!(
			(counted - built).abs() <= slack,
			"added {added}, paid {paid}, unpaid {unpaid}, built {built:.2}: {}",
			self.log.join("; ")
		);
	}

	/// The interest in the payments to one loan.
	fn interest_paid(&self, loan: &str) -> i64 {
		let home = &self.home;
		let (loan, interest) = (Some(home.id(loan)), &home.categories.loan_interest);
		let rows = home.register(CHECKING).into_iter();
		rows.filter(|row| {
			let notes = row.notes.as_deref();
			notes == loan.as_deref()
		})
		.flat_map(|row| row.lines)
		.filter(|line| line.category_id.as_ref() == Some(interest))
		.map(|line| -line.amount)
		.sum()
	}

	/// On a due date, each month of the mortgage so far is paid or still due.
	/// A payment in the last days before a due date may have paid that one too.
	fn home_counts_each_month_once(&self) {
		let home = &self.home;
		if !home.today.ends_with("-01") {
			return;
		}
		let rows = home.register(HOME);
		let owed_on = |date: &str| -> i64 {
			let rows = rows.iter().filter(|row| row.date.as_str() <= date);
			-rows.map(|row| row.amount).sum::<i64>()
		};
		let mut due_before = "2026-12-31".to_owned();
		let mut months = 0;
		let mut on = "2027-01-01".to_owned();
		while on <= home.today {
			months += (owed_on(&due_before) as f64 * 0.04625 / 12.0).round() as i64;
			due_before.clone_from(&on);
			on = date_of(number(&on) + 31);
			on.replace_range(8.., "01");
		}
		let next = (owed_on(&due_before) as f64 * 0.04625 / 12.0).round() as i64;
		let shows = home
			.session
			.account_interest(home.id(HOME), home.today.clone())
			.unwrap()
			.loan
			.unwrap();
		let unpaid = shows.with_interest.map_or(0, |all| all - shows.owed);
		let counted = self.interest_paid(HOME) + unpaid;
		assert!(
			(counted - months).abs() <= 60 || (counted - months - next).abs() <= 60,
			"counted {counted}, months {months}, next {next}, unpaid {unpaid}: {}",
			self.log.join("; ")
		);
	}

	fn tell(&mut self, what: &str, command: InterestCommand) -> bool {
		let said = self.home.session.perform(self.home.agreed(command));
		let result = said
			.as_ref()
			.map_or_else(ToString::to_string, |_| "ok".to_owned());
		self.log
			.push(format!("{}: {what} {result}", self.home.today));
		said.is_ok()
	}

	fn put(&mut self, account: &str, date: String, amount: i64) {
		self.log.push(format!(
			"{}: {amount} in {account} on {date}",
			self.home.today
		));
		let category = &self.home.categories;
		let category = if amount > 0 {
			&category.pay
		} else {
			&category.groceries
		};
		let on_budget = self.is_on_budget(account);
		self.home.act(Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: self.home.id(account),
				date,
				amount,
				payee_id: None,
				payee_name: Some("Somebody".to_owned()),
				category_id: on_budget.then(|| category.clone()),
				notes: None,
				cleared: false,
				splits: Vec::new(),
			},
		});
	}

	fn is_on_budget(&self, account: &str) -> bool {
		let mut accounts = self.home.session.accounts().unwrap().accounts.into_iter();
		!accounts.find(|a| a.name == account).unwrap().off_budget
	}

	fn try_act(&mut self, what: &str, command: Command) {
		let said = self.home.session.perform(command);
		let result = said
			.as_ref()
			.map_or_else(ToString::to_string, |_| "ok".to_owned());
		self.log
			.push(format!("{}: {what} {result}", self.home.today));
	}

	/// The bank's file has its line for the last month that ended.
	fn bank_sends_interest(&mut self) {
		let account = [SAVINGS, OUTSIDE][self.dice.roll(2) as usize];
		let id = self.home.id(account);
		let today = self.home.today.clone();
		let mut end = today.clone();
		end.replace_range(8.., "01");
		let end = date_of(number(&end) - 1);
		let date = date_of((number(&end) + self.dice.roll(6) - 2).min(number(&today)));
		let shows = self
			.home
			.session
			.account_interest(id.clone(), today.clone());
		let waiting = shows.unwrap().waiting;
		let ours = waiting.iter().find(|entry| entry.end == end);
		let ours = ours.map_or(3_000, |entry| entry.amount);
		let request = ImportRequest {
			file: bank_file(&[(&date, (ours + self.dice.roll(80) - 40).max(1), BANKS_NAME)]),
			file_name: "bank.ofx".to_owned(),
			account_id: id.clone(),
			statement: 0,
			date_order: None,
			today: today.clone(),
		};
		let shown = block_on(
			self.home
				.session
				.import_preview(request.clone(), CancelToken::new()),
		)
		.unwrap();
		let row = &shown.rows[0];
		let ImportRowStatus::Interest { interest } = row.status.clone() else {
			self.log.push(format!(
				"{today}: {account}'s file on {date} is {:?}",
				row.status
			));
			return;
		};
		let action = if interest.asks {
			ImportRowAction::AsInterest
		} else {
			row.default_action
		};
		let before = self.home.register(account).len();
		let what = format!(
			"{account}'s file on {date}, {:?}, {action:?}",
			interest.figure
		);
		self.try_act(
			&what,
			Command::ImportTransactions {
				request,
				choices: vec![ImportChoice {
					row: row.index,
					action,
					existing: interest.existing.map(|row| row.transaction_id),
					toward: None,
				}],
				mark_cleared: true,
				confirm_currency: true,
				value: None,
			},
		);
		let story = self.log.join("; ");
		assert!(story.ends_with("ok"), "{story}");
		let shows = self.home.session.account_interest(id, today).unwrap();
		let still = shows.waiting.iter().any(|entry| entry.end == interest.end);
		assert!(!still, "answered by the bank and still waiting: {story}");
		let more = self.home.register(account).len() - before;
		let expected = usize::from(matches!(
			(interest.figure, action),
			(ImportInterestFigure::Missing, _) | (_, ImportRowAction::Add)
		));
		assert_eq!(more, expected, "one row for one month: {story}");
	}

	fn reconcile(&mut self) {
		// Two steps, so it isn't undone here.
		self.trips += 1;
		let account = [SAVINGS, OUTSIDE][self.dice.roll(2) as usize];
		let id = self.home.id(account);
		let rows = self.home.register(account);
		let transaction_ids = rows.iter().map(|row| row.id.clone()).collect();
		self.try_act(
			&format!("cleared {account}"),
			Command::SetCleared {
				transaction_ids,
				cleared: true,
			},
		);
		let accounts = self.home.session.accounts().unwrap().accounts;
		let cleared = accounts.iter().find(|a| a.id == id).unwrap().cleared;
		self.try_act(
			&format!("reconciled {account}"),
			Command::FinishReconcile {
				account_id: id,
				statement_balance: cleared,
			},
		);
	}

	fn change_savings_setup(&mut self) {
		self.setup_changed = true;
		let account = [SAVINGS, OUTSIDE][self.dice.roll(2) as usize];
		let account_id = self.home.id(account);
		let today = self.home.today.clone();
		let shows = self
			.home
			.session
			.account_interest(account_id.clone(), today);
		let mut interest = shows.unwrap().savings.unwrap().interest;
		match self.dice.roll(4) {
			0 => interest.is_on = !interest.is_on,
			1 => {
				interest.posting = match interest.posting {
					InterestPosting::AskMe => InterestPosting::AddIt,
					InterestPosting::AddIt => InterestPosting::AskMe,
				};
			}
			2 => interest.last_arrived = Some(self.recent_day(40)),
			_ => {
				interest.arrives = match interest.arrives {
					InterestArrives::EveryMonth => InterestArrives::EveryThreeMonths,
					InterestArrives::EveryThreeMonths => InterestArrives::EveryMonth,
				};
			}
		}
		let what = format!("{account}: {interest:?}");
		self.tell(
			&what,
			InterestCommand::SaveSavings {
				account_id,
				interest,
			},
		);
	}

	fn move_account(&mut self) {
		let account = [SAVINGS, OUTSIDE][self.dice.roll(2) as usize];
		let off_budget = self.is_on_budget(account);
		let category = self.home.categories.savings_interest.clone();
		self.try_act(
			&format!("moved {account}, off budget {off_budget}"),
			Command::SetAccountOffBudget {
				account_id: self.home.id(account),
				off_budget,
				interest_category_id: (!off_budget).then_some(category),
			},
		);
	}

	fn pay_home(&mut self) {
		let (total, escrow) = [
			(204_000, 45_000),
			(204_000, 45_000),
			(408_000, 90_000),
			(60_000, 0),
		][self.dice.roll(4) as usize];
		let today = self.home.today.clone();
		let interest = self.home.record_payment(HOME, &today, total, escrow);
		self.log.push(format!(
			"{today}: paid {total} on Home, {interest} interest"
		));
	}

	fn delete_the_last_mortgage_payment(&mut self) {
		let home = Some(self.home.id(HOME));
		let rows = self.home.register(CHECKING);
		let Some(row) = rows.iter().rfind(|row| row.notes == home) else {
			return;
		};
		self.try_act(
			&format!("deleted the mortgage payment of {}", row.date),
			Command::DeleteTransaction {
				transaction_id: row.id.clone(),
			},
		);
	}

	fn change_study_after_the_fact(&mut self) {
		self.study_adds_up = false;
		let account_id = self.home.id(STUDY);
		if self.dice.roll(2) == 0 {
			let from = self.recent_day(60);
			let rate = InterestRateDraft {
				basis: InterestBasis::InterestRate,
				..apy(Some(&from), 2_000_000 + 125_000 * self.dice.roll(60))
			};
			let what = format!("Study at {} from {from}", rate.rate_e8);
			self.tell(&what, InterestCommand::SetRate { account_id, rate });
			return;
		}
		let rates = self
			.home
			.session
			.interest_rates(account_id.clone())
			.unwrap();
		let Some(old) = rates.stretches.last() else {
			return;
		};
		let stretch = (self.dice.roll(2) == 0).then(|| LoanStretch {
			from: old.from.clone(),
			until: Some(self.recent_day(60)),
			..old.clone()
		});
		let what = format!("Study's stretch from {} becomes {stretch:?}", old.from);
		self.tell(
			&what,
			InterestCommand::SetStretch {
				account_id,
				old: Some(old.from.clone()),
				stretch,
				to_principal: None,
			},
		);
	}

	fn recent_day(&mut self, back: i64) -> String {
		let today = number(&self.home.today);
		date_of((today - self.dice.roll(back)).max(number("2027-01-01")))
	}

	fn pay_study(&mut self) {
		let total = [2_000, 9_000, 30_000, 75_000][self.dice.roll(4) as usize];
		let today = self.home.today.clone();
		let interest = self.home.record_payment(STUDY, &today, total, 0);
		self.study_rows += 1;
		self.log.push(format!(
			"{today}: paid {total} on Study, {interest} interest"
		));
	}

	fn study_switches(&mut self) {
		// With no day unpaid yet, it goes back to counting from the day it was added.
		if self.home.today == "2027-01-01" {
			return;
		}
		let details = self.home.loan_details(STUDY);
		let paying = if matches!(details.paying, LoanPaying::No { .. }) {
			LoanPaying::Yes {
				first_payment: Some(self.home.today.clone()),
			}
		} else {
			LoanPaying::No {
				since: self.recent_day(20),
				is_building: true,
				starts_again: None,
				charged_on_added: LoanChargedOnAdded::NotYet,
			}
		};
		let what = format!("{paying:?}");
		self.study_rows += 1;
		self.tell(
			&what,
			InterestCommand::SaveLoanDetails {
				account_id: self.home.id(STUDY),
				details: LoanDetails { paying, ..details },
			},
		);
	}

	fn answer_savings(&mut self) {
		let id = self.home.id(SAVINGS);
		let waiting = self.home.waiting();
		let Some((end, figure)) = waiting.first().cloned() else {
			return;
		};
		let command = match self.dice.roll(5) {
			0 | 1 => InterestCommand::Add {
				account_id: id,
				end,
				unpaid_id: None,
			},
			2 => InterestCommand::Skip {
				account_id: id,
				end,
				unpaid_id: None,
			},
			3 => InterestCommand::AddOwn {
				account_id: id,
				end,
				date: self.home.today.clone(),
				amount: figure + 1 + self.dice.roll(40),
				unpaid_id: None,
			},
			_ => InterestCommand::AddAll { account_id: None },
		};
		self.tell(&format!("{command:?}"), command.clone());
	}

	fn all_waiting(&self) -> Vec<(String, String)> {
		let accounts = [SAVINGS, OUTSIDE].map(|account| self.home.id(account));
		let shown = accounts.map(|account| {
			self.home
				.session
				.account_interest(account, self.home.today.clone())
				.unwrap()
				.waiting
		});
		let entries = shown.into_iter().flatten();
		entries.map(|entry| (entry.account_id, entry.end)).collect()
	}

	fn change_interest_row(&mut self) {
		let account = [SAVINGS, OUTSIDE][self.dice.roll(2) as usize];
		let rows = self.home.register(account);
		let mut estimates = rows.iter().rev().filter(|row| row.is_unconfirmed_estimate);
		let Some(row) = estimates.next() else {
			return;
		};
		self.log.push(format!(
			"{}: changed {} in {account}",
			self.home.today, row.date
		));
		let (id, row) = (row.id.clone(), row.clone());
		if self.dice.roll(2) == 0 {
			let waited = self.all_waiting();
			self.try_act(
				"deleted it",
				Command::DeleteTransaction { transaction_id: id },
			);
			assert_eq!(
				self.all_waiting(),
				waited,
				"a deleted month doesn't wait again: {}",
				self.log.join("; ")
			);
			return;
		}
		self.try_act(
			"changed it",
			Command::EditTransaction {
				transaction_id: id.clone(),
				transaction: TransactionDraft {
					id: None,
					account_id: row.account_id.clone(),
					date: row.date.clone(),
					amount: row.amount + 13,
					payee_id: row.payee_id.clone(),
					payee_name: None,
					category_id: row.category_id.clone(),
					notes: row.notes.clone(),
					cleared: row.cleared,
					splits: Vec::new(),
				},
			},
		);
	}

	fn revise(&mut self) {
		let account = [SAVINGS, OUTSIDE][self.dice.roll(2) as usize];
		let account_id = self.home.id(account);
		let today = self.home.today.clone();
		let shows = self
			.home
			.session
			.account_interest(account_id.clone(), today)
			.unwrap();
		let Some(first) = shows.revised.first() else {
			return;
		};
		let end = first.end.clone();
		if self.dice.roll(3) == 0 {
			self.tell(
				"Keep",
				InterestCommand::Keep {
					account_id,
					end,
					unpaid_id: None,
				},
			);
		} else {
			self.tell(
				"Update",
				InterestCommand::UseNew {
					account_id,
					end,
					unpaid_id: None,
				},
			);
		}
	}

	fn change_rate(&mut self) {
		let account = [SAVINGS, OUTSIDE][self.dice.roll(2) as usize];
		let account_id = self.home.id(account);
		let from = self.recent_day(80);
		let rate = apy(Some(&from), 1_000_000 + 25_000 * self.dice.roll(200));
		let what = format!("{account} at {} from {from}", rate.rate_e8);
		self.tell(&what, InterestCommand::SetRate { account_id, rate });
	}

	fn step(&mut self) {
		match self.dice.roll(36) {
			0..=4 => {
				let later = number(&self.home.today) + 1 + self.dice.roll(45);
				let later = date_of(later);
				self.log.push(format!("opened on {later}"));
				self.home.on(&later);
				self.study_rows += 2;
			}
			5..=7 => {
				let account = [CHECKING, SAVINGS, OUTSIDE][self.dice.roll(3) as usize];
				let on = self.recent_day(70);
				let amount = self.dice.roll(400_000) - 150_000;
				self.put(account, on, amount);
			}
			8..=10 => self.answer_savings(),
			11 => self.change_interest_row(),
			12 => self.change_rate(),
			13 => self.revise(),
			14..=15 => self.pay_study(),
			16 => self.study_switches(),
			17 => {
				self.log.push("quit and reopened".to_owned());
				self.trips += 1;
				let before = self.screens();
				self.home
					.quit_and_reopen(&format!("reopened-{}", self.trips));
				assert_eq!(self.screens(), before, "{}", self.log.join("; "));
			}
			18 => {
				self.log.push("went through Actual".to_owned());
				self.trips += 1;
				let before = self.screens();
				self.home.go_through_actual(&format!("back-{}", self.trips));
				assert_eq!(self.screens(), before, "{}", self.log.join("; "));
			}
			19..=21 => self.bank_sends_interest(),
			22 => self.reconcile(),
			23 => self.change_savings_setup(),
			24 => self.move_account(),
			25..=28 => self.pay_home(),
			29 => self.delete_the_last_mortgage_payment(),
			30 => self.change_study_after_the_fact(),
			31..=33 => {
				let mut next = date_of(number(&self.home.today) + 31);
				next.replace_range(8.., "01");
				self.log.push(format!("opened on {next}"));
				self.home.on(&next);
				self.study_rows += 2;
			}
			34 => {
				let today = self.home.today.clone();
				self.log.push("flew west and back".to_owned());
				let before = self.screens();
				self.home.on(&date_of(number(&today) - 1));
				self.home.on(&today);
				assert_eq!(self.screens(), before, "{}", self.log.join("; "));
			}
			_ => {
				self.log.push("tidied nothing".to_owned());
				let today = self.home.today.clone();
				let before = self.screens();
				self.home.on(&today);
				assert_eq!(self.screens(), before, "{}", self.log.join("; "));
			}
		}
	}

	/// One step, taken back and done again, with every figure checked.
	fn checked_step(&mut self) {
		let before = self.screens();
		let name = self.home.session.state().unwrap().undo_name;
		let day = self.home.today.clone();
		let trips = self.trips;
		self.step();
		let after = self.screens();
		self.waiting_is_right(SAVINGS);
		self.waiting_is_right(OUTSIDE);
		self.offers_are_right(SAVINGS);
		self.offers_are_right(OUTSIDE);
		let state = self.home.session.state().unwrap();
		let one_step = self.home.today == day && self.trips == trips && after != before;
		if one_step && state.can_undo {
			self.home.session.undo().unwrap();
			let story = self.log.join("; ");
			assert_eq!(self.screens(), before, "undone: {story}");
			assert_eq!(self.home.session.state().unwrap().undo_name, name);
			self.home.session.redo().unwrap();
			assert_eq!(self.screens(), after, "done again: {story}");
		}
		// The app runs what's due again within minutes of any change.
		self.home.on(&self.home.today.clone());
		self.study_counts_each_day_once();
		self.home_counts_each_month_once();
	}
}

/// `VERITAS_INTEREST_STORM` runs one household by its seed instead.
#[test]
fn interest_answered_in_any_order_never_loses_a_cent() {
	let asked = std::env::var("VERITAS_INTEREST_STORM").ok();
	let seeds = asked.map_or_else(|| vec![1, 2, 10, 12], |seed| vec![seed.parse().unwrap()]);
	for seed in seeds {
		let mut storm = Storm::new(seed);
		for _ in 0..40 {
			storm.checked_step();
		}
	}
}
