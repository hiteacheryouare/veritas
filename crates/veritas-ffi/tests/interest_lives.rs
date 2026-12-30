#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! docs/finance/interest.md through six lives with a loan, each in dollars and
//! in yen. The lender's figures are worked out here from days, balances and
//! rates, and the register, Loan details and every report have to agree.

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
	AccountInterest, ActualExportOptions, CancelToken, CategoryKind, Change, Command, EntityKind,
	InterestArrives, InterestBasis, InterestChanges, InterestCommand, InterestCompounds,
	InterestPosting, InterestRateDraft, KindTarget, LoanChargedOnAdded, LoanDetails,
	LoanInterestMethod, LoanPaying, LoanPaymentDraft, LoanStretch, LoanStretchReason, Month,
	NewAccount, NewAccountKind, NewBudgetOptions, NumberFormat, NumberStyle, RegisterFilter,
	RegisterRow, RegisterScope, RegisterSort, RegisterSortKey, SavingsInterest, Session, TaxBucket,
	TransactionDraft,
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
			"ffi-interest-lives-{}-{}",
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

fn next(month: Month) -> Month {
	match month.month {
		12 => Month {
			year: month.year + 1,
			month: 1,
		},
		_ => Month {
			month: month.month + 1,
			..month
		},
	}
}

fn first_day(month: Month) -> String {
	format!("{}-{:02}-01", month.year, month.month)
}

fn last_day(month: Month) -> String {
	let days = match month.month {
		2 if month.year % 4 == 0 => 29,
		2 => 28,
		4 | 6 | 9 | 11 => 30,
		_ => 31,
	};
	format!("{}-{:02}-{days}", month.year, month.month)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum What {
	Opening,
	Escrow,
	LoanInterestPaid,
	/// Added to a loan's balance: an expense, and no cash.
	LoanInterestAdded,
	SavingsInterest,
	Principal,
	/// From one loan to another.
	Refinance,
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
const APY: f64 = 0.04;

struct Home {
	session: Arc<Session>,
	ids: BTreeMap<&'static str, String>,
	loans: Vec<&'static str>,
	loan_interest: String,
	escrow: String,
	principal: String,
	savings_interest: String,
	today: String,
	/// The month after the accounts were added.
	since: Month,
	entries: Vec<Entry>,
	/// What a figure of ours is rounded to: 1 for a cent, 100 for a yen.
	unit: i64,
	scratch: Scratch,
}

impl Home {
	fn new(code: &str, today: &str) -> Self {
		let scratch = Scratch::new();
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
			today.to_owned(),
			CancelToken::new(),
		))
		.unwrap();
		let category = |name: &str, income: bool, bucket: Option<TaxBucket>| {
			let month = session.budget_month(month_of(today), today.to_owned());
			let mut groups = month.unwrap().groups.into_iter();
			let group = groups.find(|group| group.is_income == income).unwrap();
			let change = session.perform(Command::CreateCategory {
				group_id: group.id,
				name: name.to_owned(),
			});
			let category_id = created(&change.unwrap(), EntityKind::Category);
			session
				.perform(Command::SetCategoryTaxBucket {
					category_id: category_id.clone(),
					bucket,
				})
				.unwrap();
			category_id
		};
		let principal = match session.kind_target(CategoryKind::DebtPrincipal).unwrap() {
			KindTarget::One { category_id } => category_id,
			other => panic!("{other:?}"),
		};
		let mut home = Home {
			loan_interest: category("Interest on loans", false, Some(TaxBucket::BusinessExpense)),
			escrow: category("Property tax and insurance", false, None),
			savings_interest: category("Savings interest", true, Some(TaxBucket::InterestIncome)),
			principal,
			ids: BTreeMap::new(),
			loans: Vec::new(),
			today: today.to_owned(),
			since: next(month_of(today)),
			entries: Vec::new(),
			unit: if code == "USD" { 1 } else { 100 },
			session,
			scratch,
		};
		home.account(CHECKING, NewAccountKind::Checking, 4_000_000);
		home
	}

	fn account(&mut self, name: &'static str, kind: NewAccountKind, starting: i64) {
		let is_loan = matches!(
			kind,
			NewAccountKind::Mortgage
				| NewAccountKind::StudentLoan
				| NewAccountKind::AutoLoan
				| NewAccountKind::PersonalLoan
		);
		let change = self.act(Command::CreateAccount {
			account: NewAccount {
				name: name.to_owned(),
				kind,
				starting_balance: starting,
				loan: None,
				savings_rate: None,
			},
		});
		self.ids.insert(name, created(&change, EntityKind::Account));
		if is_loan {
			self.loans.push(name);
		}
		let signed = if is_loan { -starting } else { starting };
		let today = self.today.clone();
		self.put(&today, name, signed, What::Opening);
	}

	fn act(&self, command: Command) -> Change {
		self.session.perform(command).unwrap()
	}

	/// Saves what the person agreed to, and gives what they were shown.
	fn tell(&self, command: InterestCommand) -> Option<InterestChanges> {
		let today = self.today.clone();
		let shown = self
			.session
			.interest_changes(command.clone(), today.clone())
			.unwrap();
		self.act(Command::Interest {
			command,
			today,
			shown: shown.clone(),
			previewed: None,
		});
		shown
	}

	fn details(&self, loan: &str) -> LoanDetails {
		let form = self
			.session
			.loan_details(self.ids[loan].clone(), self.today.clone());
		form.unwrap().details
	}

	/// Opens Loan details, changes it and saves it.
	fn save_details(
		&self,
		loan: &str,
		change: impl FnOnce(&mut LoanDetails),
	) -> Option<InterestChanges> {
		let mut details = self.details(loan);
		change(&mut details);
		let account_id = self.ids[loan].clone();
		let preview = self
			.session
			.loan_details_preview(account_id.clone(), details.clone(), self.today.clone())
			.unwrap();
		let shown = self.tell(InterestCommand::SaveLoanDetails {
			account_id,
			details,
		});
		assert_eq!(preview.changes, shown);
		shown
	}

	fn set_stretch(&self, loan: &str, old: Option<&str>, stretch: Option<LoanStretch>) {
		self.tell(InterestCommand::SetStretch {
			account_id: self.ids[loan].clone(),
			old: old.map(str::to_owned),
			stretch,
			to_principal: None,
		});
	}

	fn interest(&self, account: &str) -> AccountInterest {
		self.session
			.account_interest(self.ids[account].clone(), self.today.clone())
			.unwrap()
	}

	fn owed_with_interest(&self, loan: &str) -> Option<i64> {
		self.interest(loan).loan.unwrap().with_interest
	}

	/// Opens the budget on a later day, which adds what's due.
	fn on(&mut self, today: &str) {
		self.today = today.to_owned();
		self.session.maintain(today.to_owned()).unwrap();
	}

	fn put(&mut self, date: &str, account: &'static str, amount: i64, what: What) {
		self.entries.push(Entry {
			date: date.to_owned(),
			account,
			amount,
			what,
		});
	}

	/// The lender adds this much to the balance.
	fn grows(&mut self, loan: &'static str, date: &str, interest: i64) {
		self.put(date, loan, -interest, What::LoanInterestAdded);
	}

	/// The household's own record of the interest on that day.
	fn recorded(&mut self, account: &str, date: &str) -> &mut Entry {
		let mut rows = self.entries.iter_mut();
		rows.find(|row| {
			row.account == account
				&& row.date == date
				&& [What::LoanInterestAdded, What::SavingsInterest].contains(&row.what)
		})
		.unwrap()
	}

	fn forget(&mut self, account: &str, date: &str) {
		self.recorded(account, date);
		self.entries.retain(|row| {
			row.account != account
				|| row.date != date
				|| ![What::LoanInterestAdded, What::SavingsInterest].contains(&row.what)
		});
	}

	fn rounded(&self, exact: f64) -> i64 {
		(exact / self.unit as f64).round() as i64 * self.unit
	}

	/// What a lender charges by the day: `(days, balance)` for each stretch of
	/// days, at a rate in percent, on top of `before`.
	fn by_the_day(&self, percent: f64, year: f64, spans: &[(i64, i64)], before: i64) -> i64 {
		let days: i64 = spans.iter().map(|(days, owed)| days * owed).sum();
		self.rounded(days as f64 * percent / 100.0 / year + before as f64)
	}

	fn balance(&self, account: &str, on: &str) -> i64 {
		let rows = self.entries.iter();
		rows.filter(|row| row.account == account && row.date.as_str() <= on)
			.map(|row| row.amount)
			.sum()
	}

	fn earns(&self, from: &str) -> i64 {
		let month = month_of(from);
		let last: u32 = last_day(month)[8..].parse().unwrap();
		let mut built = 0.0_f64;
		for on in from[8..].parse().unwrap()..=last {
			let on = format!("{}-{:02}-{on:02}", month.year, month.month);
			let daily = (1.0 + APY).powf(1.0 / 365.0) - 1.0;
			built += (self.balance(SAVINGS, &on) as f64 + built) * daily;
		}
		self.rounded(built)
	}

	fn draft(&self, loan: &str, date: &str, total: i64, escrow: i64) -> LoanPaymentDraft {
		LoanPaymentDraft {
			id: None,
			from_account_id: self.ids[CHECKING].clone(),
			loan_account_id: self.ids[loan].clone(),
			date: date.to_owned(),
			total,
			interest: 0,
			escrow,
			fees: 0,
			principal_category_id: self.principal.clone(),
			interest_category_id: Some(self.loan_interest.clone()),
			escrow_category_id: Some(self.escrow.clone()),
			fees_category_id: None,
			notes: None,
			cleared: false,
			fund_principal: false,
			sides: Vec::new(),
		}
	}

	/// The interest Record payment opens with.
	fn filled_in(&self, draft: &LoanPaymentDraft) -> i64 {
		let preview = self.session.loan_payment_preview(draft.clone()).unwrap();
		preview.due.unwrap().interest.unwrap_or(0)
	}

	/// Records a payment as it opens, which has to be how the lender splits it.
	fn pays(&mut self, loan: &'static str, date: &str, total: i64, escrow: i64, interest: i64) {
		let mut draft = self.draft(loan, date, total, escrow);
		draft.interest = self.filled_in(&draft);
		assert_eq!(draft.interest, interest, "{loan}'s interest on {date}");
		self.act(Command::RecordLoanPayment { payment: draft });
		self.paid(loan, date, [interest, escrow, total - escrow - interest]);
	}

	fn paid(&mut self, loan: &'static str, date: &str, [interest, escrow, principal]: [i64; 3]) {
		self.put(date, CHECKING, -interest, What::LoanInterestPaid);
		self.put(date, CHECKING, -escrow, What::Escrow);
		self.put(date, CHECKING, -principal, What::Principal);
		self.put(date, loan, principal, What::Principal);
	}

	/// Moves the payment of that day between interest and principal, as the
	/// lender's statement has it.
	fn correct_payment(&mut self, loan: &'static str, date: &str, total: i64, interest: i64) {
		let rows = self.register(loan);
		let row = rows
			.iter()
			.find(|row| row.date == date && row.amount > 0)
			.unwrap();
		self.act(Command::RecordLoanPayment {
			payment: LoanPaymentDraft {
				id: row.counterpart_parent_id.clone(),
				interest,
				..self.draft(loan, date, total, 0)
			},
		});
		self.entries.retain(|row| {
			row.date != date || ![What::LoanInterestPaid, What::Principal].contains(&row.what)
		});
		self.paid(loan, date, [interest, 0, total - interest]);
	}

	/// The new loan's money goes straight to the old lender.
	fn pays_off(&mut self, old: &'static str, new: &'static str, date: &str, payoff: i64) {
		let mut payees = self.session.payees().unwrap().into_iter();
		let to_old = payees
			.find(|payee| payee.transfer_account_id.as_ref() == Some(&self.ids[old]))
			.unwrap();
		self.act(Command::AddTransaction {
			transaction: TransactionDraft {
				id: None,
				account_id: self.ids[new].clone(),
				date: date.to_owned(),
				amount: -payoff,
				payee_id: Some(to_old.id),
				payee_name: None,
				category_id: None,
				notes: None,
				cleared: false,
				splits: Vec::new(),
			},
		});
		self.put(date, new, -payoff, What::Refinance);
		self.put(date, old, payoff, What::Refinance);
	}

	fn register(&self, account: &str) -> Vec<RegisterRow> {
		let scope = RegisterScope::Account {
			account_id: self.ids[account].clone(),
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

	fn interest_row(&self, account: &str, date: &str) -> RegisterRow {
		let mut rows = self.register(account).into_iter();
		rows.find(|row| row.date == date && row.is_interest)
			.unwrap()
	}

	fn clear(&self, row: &RegisterRow, cleared: bool) {
		self.act(Command::SetCleared {
			transaction_ids: vec![row.id.clone()],
			cleared,
		});
	}

	fn delete(&self, row: &RegisterRow) {
		self.act(Command::DeleteTransaction {
			transaction_id: row.id.clone(),
		});
	}

	fn retype(&self, row: &RegisterRow, amount: i64) {
		self.act(Command::EditTransaction {
			transaction_id: row.id.clone(),
			transaction: TransactionDraft {
				id: None,
				account_id: row.account_id.clone(),
				date: row.date.clone(),
				amount,
				payee_id: row.payee_id.clone(),
				payee_name: None,
				category_id: row.category_id.clone(),
				notes: row.notes.clone(),
				cleared: row.cleared,
				splits: Vec::new(),
			},
		});
	}

	/// Checks everything through `through` against a statement and finishes.
	fn reconcile(&self, account: &str, through: &str) {
		let rows = self.register(account);
		let on_it = rows.iter().filter(|row| row.date.as_str() <= through);
		self.act(Command::SetCleared {
			transaction_ids: on_it.map(|row| row.id.clone()).collect(),
			cleared: true,
		});
		self.act(Command::FinishReconcile {
			account_id: self.ids[account].clone(),
			statement_balance: self.balance(account, through),
		});
	}

	fn undo(&self, times: usize) {
		for _ in 0..times {
			self.session.undo().unwrap();
		}
	}

	fn redo(&self, times: usize) {
		for _ in 0..times {
			self.session.redo().unwrap();
		}
	}

	/// Back to an empty budget and forward again, which has to change nothing.
	fn undo_and_redo_everything(&self) {
		let mut steps = 0;
		while self.session.state().unwrap().can_undo {
			self.session.undo().unwrap();
			steps += 1;
		}
		assert!(self.session.accounts().unwrap().accounts.is_empty());
		self.redo(steps);
		assert!(!self.session.state().unwrap().can_redo);
		self.agrees("everything undone and done again");
	}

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
		if let Some(oracle) = oracle() {
			let ours: BTreeMap<String, i64> = self
				.ids
				.keys()
				.map(|account| ((*account).to_owned(), self.balance(account, &self.today)))
				.collect();
			assert_eq!(balances_in_actual(&oracle, &zip, &self.today), ours);
		}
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

	/// What the forecast says a loan will owe in three months.
	fn foresees(&self, loan: &str) -> i64 {
		let forecast = block_on(self.session.forecast(
			self.today.clone(),
			Vec::new(),
			CancelToken::new(),
		))
		.unwrap();
		let horizon = &forecast.baseline.horizons[0];
		assert_eq!(horizon.months, 3);
		let mut accounts = horizon.accounts.iter();
		let account = accounts.find(|account| account.name == loan).unwrap();
		-account.balance
	}

	/// Every place a figure appears, against the household's own record.
	fn agrees(&self, when: &str) {
		let today = self.today.as_str();
		let cancel = CancelToken::new;
		for account in self.ids.keys() {
			let mut ours: Vec<(&str, i64)> = Vec::new();
			let mut rows = self
				.entries
				.iter()
				.filter(|row| row.account == *account && row.amount != 0)
				.collect::<Vec<_>>();
			rows.sort_by(|a, b| a.date.cmp(&b.date));
			// A payment is one row in the register, whatever its parts.
			for row in rows {
				let part = [What::LoanInterestPaid, What::Escrow, What::Principal];
				match ours.last_mut() {
					Some(last)
						if *account == CHECKING
							&& last.0 == row.date && part.contains(&row.what) =>
					{
						last.1 += row.amount;
					}
					_ => ours.push((&row.date, row.amount)),
				}
			}
			ours.sort_unstable();
			let register = self.register(account);
			let mut theirs: Vec<(&str, i64)> = register
				.iter()
				.filter(|row| row.amount != 0)
				.map(|row| (row.date.as_str(), row.amount))
				.collect();
			theirs.sort_unstable();
			assert_eq!(theirs, ours, "{when}: {account}'s register");
			let running = register.last().and_then(|row| row.running_balance);
			assert_eq!(running, Some(self.balance(account, today)), "{when}");
		}
		for loan in &self.loans {
			let owed = self.interest(loan).loan.unwrap().owed;
			assert_eq!(owed, -self.balance(loan, today), "{when}: {loan} owed");
		}
		let balances: BTreeMap<String, i64> = self
			.ids
			.keys()
			.map(|account| ((*account).to_owned(), self.balance(account, today)))
			.collect();
		let net_worth: i64 = balances.values().sum();
		let debts: i64 = self.loans.iter().map(|loan| balances[*loan]).sum();
		let sheet = block_on(self.session.balance_sheet(self.today.clone(), cancel())).unwrap();
		assert_eq!(
			(sheet.net_worth, sheet.total_liabilities),
			(net_worth, -debts),
			"{when}: the balance sheet"
		);
		let forecast = block_on(
			self.session
				.forecast(self.today.clone(), Vec::new(), cancel()),
		)
		.unwrap();
		assert_eq!(forecast.net_worth_today, net_worth, "{when}: the forecast");
		let mut month = self.since;
		while first_day(month).as_str() <= today {
			self.month_agrees(when, month);
			month = next(month);
		}
		for year in month_of(&first_day(self.since)).year..=month_of(today).year {
			self.tax_agrees(when, year);
		}
	}

	fn sum(&self, what: &[What], from: &str, to: &str) -> i64 {
		let rows = self.entries.iter().filter(|row| what.contains(&row.what));
		rows.filter(|row| (from..=to).contains(&row.date.as_str()))
			.map(|row| row.amount)
			.sum()
	}

	fn month_agrees(&self, when: &str, month: Month) {
		let cancel = CancelToken::new;
		let label = format!("{when}, in {}-{:02}", month.year, month.month);
		let (first, last) = (first_day(month), last_day(month));
		let worth_on = |on: &str| -> i64 { self.ids.keys().map(|a| self.balance(a, on)).sum() };
		let mut before = self.entries.clone();
		before.retain(|row| row.date < first);
		let opening: i64 = before.iter().map(|row| row.amount).sum();
		let of = |what: &[What]| self.sum(what, &first, &last);
		let income = of(&[What::SavingsInterest]);
		let added = -of(&[What::LoanInterestAdded]);
		let expenses = added - of(&[What::Escrow, What::LoanInterestPaid]);
		let principal: i64 = self
			.entries
			.iter()
			.filter(|row| row.what == What::Principal && row.account == CHECKING)
			.filter(|row| (first.as_str()..=last.as_str()).contains(&row.date.as_str()))
			.map(|row| -row.amount)
			.sum();

		let worth = block_on(self.session.net_worth(month, month, cancel())).unwrap();
		assert_eq!(worth[0].net_worth, worth_on(&last), "{label}: Net worth");
		let profit = block_on(self.session.net_profit(month, month, cancel())).unwrap();
		let column = &profit.months[0];
		assert_eq!(
			[
				column.income.total,
				column.expenses.total,
				column.added_interest.total,
				column.net_profit.total,
				column.debt_paydown.total,
			],
			[income, expenses, added, income - expenses, principal],
			"{label}: Net profit"
		);
		let statement = block_on(self.session.income_statement(
			first.clone(),
			last.clone(),
			cancel(),
		))
		.unwrap();
		assert_eq!(
			[
				statement.total_revenue.total,
				statement.total_expenses.total,
				statement.added_interest.total,
				statement.net_income.total,
			],
			[income, expenses, added, income - expenses],
			"{label}: Income statement"
		);
		let equity = block_on(
			self.session
				.owners_equity(first.clone(), last.clone(), cancel()),
		)
		.unwrap();
		assert_eq!(
			[
				equity.opening,
				equity.net_income.total,
				equity.revaluations.total,
				equity.loan_entries.total,
				equity.closing,
			],
			[opening, income - expenses, 0, 0, worth_on(&last)],
			"{label}: Owner's equity"
		);
		let flow = block_on(self.session.cash_flow(month, month, cancel())).unwrap();
		assert_eq!(
			[
				flow[0].added_interest.total,
				flow[0].debt_paydown.total.abs()
			],
			[added, principal],
			"{label}: Cash flow"
		);
	}

	/// The loan interest here is a business expense, so only what was paid from
	/// an account on budget is counted.
	fn tax_agrees(&self, when: &str, year: i32) {
		let tax = block_on(self.session.tax_summary(year, CancelToken::new())).unwrap();
		let total = |bucket: TaxBucket| -> i64 {
			let buckets = tax.buckets.iter();
			buckets
				.filter(|one| one.bucket == bucket)
				.map(|one| one.total)
				.sum()
		};
		let (first, last) = (format!("{year}-01-01"), format!("{year}-12-31"));
		assert_eq!(
			[
				total(TaxBucket::InterestIncome),
				total(TaxBucket::BusinessExpense),
				tax.off_budget_interest.iter().map(|one| one.total).sum(),
			],
			[
				self.sum(&[What::SavingsInterest], &first, &last),
				-self.sum(&[What::LoanInterestPaid], &first, &last),
				0,
			],
			"{when}: Tax summary for {year}"
		);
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
fn balances_in_actual(oracle: &Path, zip: &str, today: &str) -> BTreeMap<String, i64> {
	let output = children::output(
		std::process::Command::new("node")
			.current_dir(oracle)
			.args(["src/main.ts", "dump", zip, "--today", today]),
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

fn not_paying(since: &str) -> LoanPaying {
	LoanPaying::No {
		since: since.to_owned(),
		is_building: true,
		starts_again: None,
		charged_on_added: LoanChargedOnAdded::NotYet,
	}
}

const CAR: &str = "Car loan";

/// 14,860.00 at 6.49% on the paper statement, with 18.00 of unpaid interest.
/// The lender's last payment is February 12, and the person types the 21st.
fn a_car_with_the_wrong_date(home: &mut Home, paying: LoanPaying) {
	home.account(CAR, NewAccountKind::AutoLoan, 1_486_000);
	home.on("2027-03-02");
	// While nobody pays, what was unpaid is on the balance from the first day.
	if matches!(paying, LoanPaying::No { .. }) {
		home.grows(CAR, "2027-03-01", 1_800);
	}
	let shown = home.save_details(CAR, |details| {
		assert_eq!(details.method, LoanInterestMethod::Daily);
		details.rate_e8 = Some(6_490_000);
		details.payment = Some(38_900);
		details.payment_day = Some(20);
		details.last_payment = Some("2027-02-21".to_owned());
		details.unpaid = Some(1_800);
		details.paying = paying;
	});
	assert_eq!(shown, None);
	assert_eq!(home.details(CAR).unpaid, Some(1_800));
}

/// Two payments go in before the lender's statement shows the date was wrong.
fn a_car_loan_paid_from_the_wrong_date(code: &str) {
	let mut home = Home::new(code, "2027-02-28");
	a_car_with_the_wrong_date(
		&mut home,
		LoanPaying::Yes {
			first_payment: None,
		},
	);
	home.agrees("set up");
	let by_day =
		|home: &Home, days, owed, before| home.by_the_day(6.49, 365.0, &[(days, owed)], before);

	home.on("2027-03-20");
	let short = by_day(&home, 27, 1_486_000, 1_800);
	home.pays(CAR, "2027-03-20", 38_900, 0, short);
	home.on("2027-04-20");
	let owed = 1_486_000 - 38_900 + short;
	let april = by_day(&home, 31, owed, 0);
	home.pays(CAR, "2027-04-20", 38_900, 0, april);
	home.agrees("two payments from the wrong date");
	assert_eq!(
		home.details(CAR).last_payment.as_deref(),
		Some("2027-04-20")
	);

	// The statement: February 12 to March 20 is 36 days.
	home.on("2027-05-09");
	let march = by_day(&home, 36, 1_486_000, 1_800);
	home.correct_payment(CAR, "2027-03-20", 38_900, march);
	let owed = 1_486_000 - 38_900 + march;
	let april = by_day(&home, 31, owed, 0);
	home.correct_payment(CAR, "2027-04-20", 38_900, april);
	home.agrees("both payments as the lender has them");
	let owed = owed - 38_900 + april;
	assert_eq!(
		home.owed_with_interest(CAR),
		Some(owed + by_day(&home, 19, owed, 0))
	);
	home.quit_and_reopen("again");
	home.on("2027-05-20");
	let may = by_day(&home, 30, owed, 0);
	home.pays(CAR, "2027-05-20", 38_900, 0, may);
	home.agrees("May");
}

/// Payments are paused, so the wrong date is in interest already added.
fn a_paused_car_loan_from_the_wrong_date(code: &str) {
	let mut home = Home::new(code, "2027-02-28");
	a_car_with_the_wrong_date(&mut home, not_paying("2027-03-01"));
	let by_day =
		|home: &Home, days, owed, before| home.by_the_day(6.49, 365.0, &[(days, owed)], before);
	home.agrees("set up");
	home.on("2027-05-09");
	// 8 days of February come with March.
	let was = by_day(&home, 8 + 31, 1_486_000, 0);
	home.grows(CAR, "2027-03-31", was);
	let april = by_day(&home, 30, 1_486_000, 0);
	home.grows(CAR, "2027-04-30", april);
	home.agrees("two months from the wrong date");

	let shown = home
		.save_details(CAR, |details| {
			assert_eq!(details.last_payment.as_deref(), Some("2027-02-21"));
			details.last_payment = Some("2027-02-12".to_owned());
		})
		.unwrap();
	let now = by_day(&home, 17 + 31, 1_486_000, 0);
	home.recorded(CAR, "2027-03-31").amount = -now;
	assert_eq!(
		shown
			.changed
			.iter()
			.map(|one| (one.was.amount, one.now.amount))
			.collect::<Vec<_>>(),
		[(was, now)]
	);
	assert_eq!((shown.net, shown.removed.len()), (now - was, 0));
	home.agrees("from the right date");
	assert_eq!(home.details(CAR).unpaid, Some(1_800));

	home.on("2027-06-20");
	let may = by_day(&home, 31, 1_486_000, 0);
	home.grows(CAR, "2027-05-31", may);
	home.agrees("before payments start again");
	home.save_details(CAR, |details| {
		details.paying = LoanPaying::Yes {
			first_payment: Some("2027-06-20".to_owned()),
		};
	});
	let june = by_day(&home, 19, 1_486_000, 0);
	home.grows(CAR, "2027-06-19", june);
	home.agrees("the pause is over");
	home.pays(CAR, "2027-06-20", 38_900, 0, 0);
	home.agrees("the first payment covers what was added");

	// It paid all the added interest, and the rest came off what is charged.
	let charged = 1_486_000 - (38_900 - (1_800 + now + april + may + june));
	assert!(charged < 1_486_000);
	assert_eq!(-home.balance(CAR, "2027-06-20"), charged);
	home.on("2027-07-20");
	home.pays(CAR, "2027-07-20", 38_900, 0, by_day(&home, 30, charged, 0));
	home.agrees("July");
	home.undo_and_redo_everything();
}

/// March was checked against a statement before the date was put right, so it
/// stays, and the nine days it left out come with April.
fn a_paused_car_loan_with_a_checked_month(code: &str) {
	let mut home = Home::new(code, "2027-02-28");
	a_car_with_the_wrong_date(&mut home, not_paying("2027-03-01"));
	home.on("2027-05-09");
	let by_day = |home: &Home, days| home.by_the_day(6.49, 365.0, &[(days, 1_486_000)], 0);
	let march = by_day(&home, 8 + 31);
	home.grows(CAR, "2027-03-31", march);
	home.clear(&home.interest_row(CAR, "2027-03-31"), true);
	home.save_details(CAR, |details| {
		details.last_payment = Some("2027-02-12".to_owned());
	});
	let april = by_day(&home, 9 + 30);
	home.grows(CAR, "2027-04-30", april);
	home.agrees("the checked month stays");
	assert_eq!(home.details(CAR).unpaid, Some(1_800));
}

/// The lender's last payment was four days after the date typed, and the
/// unpaid 18.00 beside it was right.
fn a_paused_car_loan_paid_later_than_typed(code: &str) {
	let mut home = Home::new(code, "2027-02-28");
	a_car_with_the_wrong_date(&mut home, not_paying("2027-03-01"));
	home.on("2027-05-09");
	home.save_details(CAR, |details| {
		details.last_payment = Some("2027-02-25".to_owned());
	});
	let by_day = |home: &Home, days| home.by_the_day(6.49, 365.0, &[(days, 1_486_000)], 0);
	let march = by_day(&home, 4 + 31);
	home.grows(CAR, "2027-03-31", march);
	let april = by_day(&home, 30);
	home.grows(CAR, "2027-04-30", april);
	assert_eq!(home.details(CAR).unpaid, Some(1_800));
	home.agrees("from the later date");
}

#[test]
fn a_car_loan_set_up_with_the_wrong_last_payment_is_put_right_from_the_statement() {
	a_car_loan_paid_from_the_wrong_date("USD");
	a_car_loan_paid_from_the_wrong_date("JPY");
}

#[test]
fn a_paused_car_loan_charges_from_the_right_date_once_it_is_corrected() {
	a_paused_car_loan_from_the_wrong_date("USD");
	a_paused_car_loan_from_the_wrong_date("JPY");
}

const STUDY: &str = "Student loan";

/// 23,400.00 at 5.50%, put off from September 2027 through August 2028, with
/// February 29 in it. Interest-only payments through December, then full ones.
/// A payment of March 31, 2028 is found in May, on a day that has interest.
fn a_student_loan_put_off_for_a_year(code: &str) {
	let owed = 2_340_000;
	let mut home = Home::new(code, "2027-08-31");
	home.account(STUDY, NewAccountKind::StudentLoan, owed);
	home.on("2027-09-01");
	home.save_details(STUDY, |details| {
		assert_eq!(details.method, LoanInterestMethod::DailyOverAYearOf36525);
		details.rate_e8 = Some(5_500_000);
		details.payment = Some(45_000);
		details.payment_day = Some(30);
		details.paying = not_paying("2027-09-01");
	});
	let by_day = |home: &Home, spans: &[(i64, i64)]| home.by_the_day(5.5, 365.25, spans, 0);

	home.on("2028-05-06");
	for (end, days) in [
		("2027-09-30", 30),
		("2027-10-31", 31),
		("2027-11-30", 30),
		("2027-12-31", 31),
		("2028-01-31", 31),
		("2028-02-29", 29),
		("2028-03-31", 31),
		("2028-04-30", 30),
	] {
		let interest = by_day(&home, &[(days, owed)]);
		home.grows(STUDY, end, interest);
	}
	home.agrees("eight months put off");

	// 1,200.00 on March 31 covers what was added through February and brings
	// the rest down for the last day of March. April is on all that is left.
	home.pays(STUDY, "2028-03-31", 120_000, 0, 0);
	home.agrees("a late payment changes no interest by itself");
	let before = -home.balance(STUDY, "2028-02-29") - 120_000;
	let march = by_day(&home, &[(30, owed), (1, before)]);
	let left = before + march;
	let mut expected = vec![
		("2028-03-31", by_day(&home, &[(31, owed)]), march),
		(
			"2028-04-30",
			by_day(&home, &[(30, owed)]),
			by_day(&home, &[(30, left)]),
		),
	];
	expected.retain(|(_, was, now)| was != now);
	let revised = home.interest(STUDY).revised;
	let offers = revised
		.iter()
		.map(|one| (one.end.as_str(), one.recorded, one.now));
	assert_eq!(offers.collect::<Vec<_>>(), expected);
	home.tell(InterestCommand::JustThisOnce {
		account_id: home.ids[STUDY].clone(),
	});
	for (end, _, now) in expected {
		home.tell(InterestCommand::UseNew {
			account_id: home.ids[STUDY].clone(),
			end: end.to_owned(),
			unpaid_id: None,
		});
		home.recorded(STUDY, end).amount = -now;
	}
	assert!(home.interest(STUDY).revised.is_empty());
	home.agrees("the interest after the late payment is worked out again");
	let foreseen = home.foresees(STUDY);

	home.on("2028-09-03");
	for (end, days) in [
		("2028-05-31", 31),
		("2028-06-30", 30),
		("2028-07-31", 31),
		("2028-08-31", 31),
	] {
		let interest = by_day(&home, &[(days, left)]);
		home.grows(STUDY, end, interest);
	}
	home.agrees("the year is over");
	assert_eq!(
		foreseen,
		-home.balance(STUDY, "2028-08-31"),
		"foreseen in May"
	);
	home.set_stretch(
		STUDY,
		Some("2027-09-01"),
		Some(LoanStretch {
			from: "2027-09-01".to_owned(),
			until: Some("2028-08-31".to_owned()),
			charged_from: None,
			reason: LoanStretchReason::NotPaying,
			added: 0,
		}),
	);
	home.agrees("being paid again");

	// Interest only: the principal and what was added both stand still.
	for (date, days) in [
		("2028-09-30", 29),
		("2028-10-30", 30),
		("2028-11-30", 31),
		("2028-12-30", 30),
	] {
		home.on(date);
		let interest = by_day(&home, &[(days, left)]);
		assert_eq!(
			home.owed_with_interest(STUDY),
			Some(-home.balance(STUDY, date) + interest)
		);
		home.pays(STUDY, date, interest, 0, interest);
	}
	home.agrees("interest only through December");
	home.quit_and_reopen("again");

	// Full payments go to what was added first, so the charged part waits.
	let mut added = -home.balance(STUDY, "2028-12-31") - left;
	assert!(added > 0);
	let mut charged = left;
	let mut foreseen = None;
	for (date, days) in [
		("2029-01-30", 31),
		("2029-02-28", 29),
		("2029-03-30", 30),
		("2029-04-30", 31),
	] {
		home.on(date);
		let interest = by_day(&home, &[(days, charged)]);
		home.pays(STUDY, date, 45_000, 0, interest);
		let principal = 45_000 - interest;
		charged -= (principal - added).max(0);
		added = (added - principal).max(0);
		if date == "2029-01-30" {
			foreseen = Some(home.foresees(STUDY));
		}
	}
	assert_eq!(
		foreseen,
		Some(-home.balance(STUDY, "2029-04-30")),
		"foreseen in January"
	);
	assert!(charged < left, "the added interest is paid off");
	home.agrees("full payments through April");
}

const HOUSE: &str = "Mortgage";

/// 248,500.00 at 5.875%, due on the 1st with 380.00 of escrow. It is set up by
/// the day, and in April the lender's letter says it charges by the month.
fn a_mortgage_the_letter_puts_right(code: &str) {
	let owed = 24_850_000;
	let mut home = Home::new(code, "2026-12-31");
	home.account(HOUSE, NewAccountKind::Mortgage, owed);
	home.on("2027-01-04");
	home.save_details(HOUSE, |details| {
		assert_eq!(details.method, LoanInterestMethod::Monthly);
		details.method = LoanInterestMethod::Daily;
		details.rate_e8 = Some(5_875_000);
		details.payment = Some(195_000);
		details.payment_day = Some(1);
		details.last_payment = Some("2027-01-01".to_owned());
	});
	let by_day = |home: &Home, days, owed| home.by_the_day(5.875, 365.0, &[(days, owed)], 0);
	let month = |home: &Home, owed: i64| home.rounded(owed as f64 * 0.05875 / 12.0);

	let mut owes = owed;
	for (date, days) in [("2027-02-01", 31), ("2027-03-01", 28), ("2027-04-01", 31)] {
		home.on(date);
		let interest = by_day(&home, days, owes);
		home.pays(HOUSE, date, 195_000, 38_000, interest);
		owes -= 157_000 - interest;
		if date == "2027-03-01" {
			home.on("2027-03-08");
			home.reconcile(CHECKING, "2027-03-01");
			home.reconcile(HOUSE, "2027-03-01");
		}
	}
	home.agrees("three payments by the day");
	home.on("2027-04-10");
	let shown = home.save_details(HOUSE, |details| {
		details.method = LoanInterestMethod::Monthly
	});
	assert_eq!(shown, None);
	home.agrees("the letter changes nothing already paid");
	assert_eq!(
		home.owed_with_interest(HOUSE),
		Some(owes + by_day(&home, 9, owes)),
		"nine days into April"
	);
	let mut foreseen = None;
	for date in ["2027-05-01", "2027-06-01", "2027-07-01", "2027-08-01"] {
		home.on(date);
		let interest = month(&home, owes);
		home.pays(HOUSE, date, 195_000, 38_000, interest);
		owes -= 157_000 - interest;
		if date == "2027-05-01" {
			foreseen = Some(home.foresees(HOUSE));
		}
	}
	home.agrees("by the month from May");
	assert_eq!(foreseen, Some(owes), "foreseen in May");
	home.undo_and_redo_everything();
}

/// The same mortgage paid in whole transfers, so its interest is added.
fn a_mortgage_paid_whole_changes_to_the_month(code: &str) {
	let owed = 24_850_000;
	let mut home = Home::new(code, "2026-12-31");
	home.account(HOUSE, NewAccountKind::Mortgage, owed);
	home.on("2027-01-04");
	home.save_details(HOUSE, |details| {
		details.method = LoanInterestMethod::Daily;
		details.rate_e8 = Some(5_875_000);
		details.payment = Some(157_000);
		details.payment_day = Some(1);
		details.last_payment = Some("2027-01-01".to_owned());
	});
	home.set_stretch(
		HOUSE,
		None,
		Some(LoanStretch {
			from: "2027-01-02".to_owned(),
			until: None,
			charged_from: None,
			reason: LoanStretchReason::WholePayments,
			added: 0,
		}),
	);
	let by_day = |home: &Home, days, owed| home.by_the_day(5.875, 365.0, &[(days, owed)], 0);
	let month = |home: &Home, owed: i64| home.rounded(owed as f64 * 0.05875 / 12.0);

	home.on("2027-02-01");
	let january = by_day(&home, 31, owed);
	home.grows(HOUSE, "2027-01-31", january);
	home.pays(HOUSE, "2027-02-01", 157_000, 0, 0);
	let owed_on = |home: &Home, date| -home.balance(HOUSE, date);
	home.on("2027-03-01");
	let february = by_day(&home, 28, owed_on(&home, "2027-02-01"));
	home.grows(HOUSE, "2027-02-28", february);
	home.pays(HOUSE, "2027-03-01", 157_000, 0, 0);
	home.on("2027-03-05");
	home.reconcile(HOUSE, "2027-03-01");
	home.on("2027-04-01");
	let march = by_day(&home, 31, owed_on(&home, "2027-03-01"));
	home.grows(HOUSE, "2027-03-31", march);
	home.pays(HOUSE, "2027-04-01", 157_000, 0, 0);
	home.agrees("three months by the day");

	// March was not reconciled, so it becomes the month due April 1.
	home.on("2027-04-10");
	let shown = home.save_details(HOUSE, |details| {
		details.method = LoanInterestMethod::Monthly
	});
	let now = month(&home, owed_on(&home, "2027-03-01"));
	let shown = shown.unwrap();
	let figure = |date: &str, amount| (date.to_owned(), amount);
	let changed = shown.changed.into_iter().map(|one| {
		let [was, now] = [one.was, one.now].map(|figure| (figure.date, figure.amount));
		(was, now)
	});
	assert_eq!(
		changed.collect::<Vec<_>>(),
		[(figure("2027-03-31", march), figure("2027-04-01", now))]
	);
	let kept = shown
		.kept
		.into_iter()
		.map(|one| (one.entry.date, one.entry.amount));
	assert_eq!(
		kept.collect::<Vec<_>>(),
		[
			figure("2027-01-31", january),
			figure("2027-02-28", february)
		]
	);
	assert_eq!(shown.net, now - march);
	assert!(shown.added.is_empty() && shown.removed.is_empty());
	*home.recorded(HOUSE, "2027-03-31") = Entry {
		date: "2027-04-01".to_owned(),
		account: HOUSE,
		amount: -now,
		what: What::LoanInterestAdded,
	};
	home.agrees("by the month, with the reconciled months as they were");
	home.quit_and_reopen("again");
	home.on("2027-06-02");
	// May's own interest is never charged interest in June.
	let interest = month(&home, owed_on(&home, "2027-04-01"));
	home.grows(HOUSE, "2027-05-01", interest);
	home.grows(HOUSE, "2027-06-01", interest);
	assert!(home.interest(HOUSE).waiting.is_empty());
	home.agrees("two months later, with no payments");
}

const PERSONAL: &str = "Personal loan";

/// 6,400.00 at 9.90% with nobody paying, and savings at 4.00% APY beside it.
/// The person clears, retypes and deletes interest in no sensible order.
fn a_muddle_of_interest_entries(code: &str) {
	let owed = 640_000;
	let mut home = Home::new(code, "2026-12-31");
	home.account(PERSONAL, NewAccountKind::PersonalLoan, owed);
	home.account(SAVINGS, NewAccountKind::Savings, 900_000);
	home.on("2027-01-01");
	home.save_details(PERSONAL, |details| {
		assert_eq!(details.method, LoanInterestMethod::Daily);
		details.rate_e8 = Some(9_900_000);
		details.payment_day = Some(15);
		details.paying = not_paying("2027-01-01");
	});
	home.tell(InterestCommand::SaveSavings {
		account_id: home.ids[SAVINGS].clone(),
		interest: SavingsInterest {
			is_on: true,
			posting: InterestPosting::AddIt,
			arrives: InterestArrives::EveryMonth,
			compounds: InterestCompounds::EveryDay,
			last_arrived: Some("2026-12-31".to_owned()),
			category_id: Some(home.savings_interest.clone()),
			rate: Some(InterestRateDraft {
				from: None,
				rate_e8: 4_000_000,
				basis: InterestBasis::Apy,
				forgives_unpaid: false,
			}),
		},
	});
	let by_day = |home: &Home, days, owed| home.by_the_day(9.9, 365.0, &[(days, owed)], 0);
	let mut months = vec![
		("2027-01-31", 31),
		("2027-02-28", 28),
		("2027-03-31", 31),
		("2027-04-30", 30),
		("2027-05-31", 31),
	];
	home.on("2027-06-03");
	for (end, days) in months.drain(..) {
		let interest = by_day(&home, days, owed);
		home.grows(PERSONAL, end, interest);
		let earned = home.earns(&format!("{}-01", &end[..7]));
		home.put(end, SAVINGS, earned, What::SavingsInterest);
	}
	home.agrees("five months on both");

	let row = |home: &Home, account: &str, date: &str| home.interest_row(account, date);
	home.clear(&row(&home, PERSONAL, "2027-03-31"), true);
	home.retype(&row(&home, PERSONAL, "2027-02-28"), -4_500);
	home.delete(&row(&home, PERSONAL, "2027-01-31"));
	home.clear(&row(&home, PERSONAL, "2027-03-31"), false);
	home.delete(&row(&home, PERSONAL, "2027-03-31"));
	home.retype(&row(&home, PERSONAL, "2027-02-28"), -4_600);
	home.undo(3);
	home.recorded(PERSONAL, "2027-02-28").amount = -4_500;
	home.forget(PERSONAL, "2027-01-31");
	home.agrees("after three undone");
	assert!(row(&home, PERSONAL, "2027-03-31").cleared);
	home.undo(1);
	let january = by_day(&home, 31, owed);
	home.grows(PERSONAL, "2027-01-31", january);
	home.agrees("January is back");
	home.redo(1);
	home.forget(PERSONAL, "2027-01-31");
	home.delete(&row(&home, PERSONAL, "2027-04-30"));
	home.forget(PERSONAL, "2027-04-30");
	home.agrees("January and April deleted");
	assert!(
		home.interest(PERSONAL).revised.is_empty(),
		"added interest is never charged"
	);
	assert!(
		home.interest(PERSONAL).waiting.is_empty(),
		"a deleted month never returns"
	);

	// The bank paid more for February, and nothing for April. Each month after
	// is on the balance with those in it.
	home.retype(&row(&home, SAVINGS, "2027-02-28"), 5_000);
	home.recorded(SAVINGS, "2027-02-28").amount = 5_000;
	home.delete(&row(&home, SAVINGS, "2027-04-30"));
	home.forget(SAVINGS, "2027-04-30");
	for end in ["2027-03-31", "2027-05-31"] {
		let now = home.earns(&format!("{}-01", &end[..7]));
		let was = home.recorded(SAVINGS, end).amount;
		let revised = home.interest(SAVINGS).revised;
		let offer = revised.iter().find(|one| one.end == end);
		let offer = offer.map(|one| (one.recorded, one.now));
		assert_eq!(offer, (was != now).then_some((was, now)), "{end}");
		if offer.is_some() {
			home.tell(InterestCommand::UseNew {
				account_id: home.ids[SAVINGS].clone(),
				end: end.to_owned(),
				unpaid_id: None,
			});
			home.recorded(SAVINGS, end).amount = now;
		}
	}
	assert!(home.interest(SAVINGS).revised.is_empty());
	home.agrees("savings follow the bank");

	home.go_through_actual("back");
	home.agrees("back from Actual");
	home.on("2027-08-20");
	for (end, days) in [("2027-06-30", 30), ("2027-07-31", 31)] {
		let interest = by_day(&home, days, owed);
		home.grows(PERSONAL, end, interest);
		let earned = home.earns(&format!("{}-01", &end[..7]));
		home.put(end, SAVINGS, earned, What::SavingsInterest);
	}
	home.agrees("two more months after Actual");

	// Paid again: the first payment covers what is still on the balance.
	home.save_details(PERSONAL, |details| {
		details.paying = LoanPaying::Yes {
			first_payment: Some("2027-08-20".to_owned()),
		};
	});
	let last = by_day(&home, 19, owed);
	home.grows(PERSONAL, "2027-08-19", last);
	home.pays(PERSONAL, "2027-08-20", 60_000, 0, 0);
	home.agrees("paid again");
	let charged = -home.balance(PERSONAL, "2027-08-20");
	assert!(charged < owed, "it covers all the added interest and more");
	home.on("2027-09-20");
	let earned = home.earns("2027-08-01");
	home.put("2027-08-31", SAVINGS, earned, What::SavingsInterest);
	home.pays(
		PERSONAL,
		"2027-09-20",
		60_000,
		0,
		by_day(&home, 31, charged),
	);
	home.agrees("and a month later");
}

const NEW: &str = "New car loan";

/// 11,200.00 at 11.90%, paused in April and refinanced at 6.25% on July 15.
fn a_loan_refinanced_the_same_day(code: &str) {
	let owed = 1_120_000;
	let mut home = Home::new(code, "2027-03-31");
	home.account(CAR, NewAccountKind::AutoLoan, owed);
	home.on("2027-04-01");
	home.save_details(CAR, |details| {
		details.rate_e8 = Some(11_900_000);
		details.payment = Some(41_000);
		details.payment_day = Some(15);
		details.last_payment = Some("2027-03-15".to_owned());
		details.paying = not_paying("2027-04-01");
	});
	let old = |home: &Home, days| home.by_the_day(11.9, 365.0, &[(days, owed)], 0);
	home.on("2027-07-15");
	// March 15 to 31 comes with April.
	for (end, days) in [
		("2027-04-30", 17 + 30),
		("2027-05-31", 31),
		("2027-06-30", 30),
	] {
		let interest = old(&home, days);
		home.grows(CAR, end, interest);
	}
	home.agrees("paused for three months");

	// The payoff letter charges through July 14.
	home.set_stretch(
		CAR,
		Some("2027-04-01"),
		Some(LoanStretch {
			from: "2027-04-01".to_owned(),
			until: Some("2027-07-14".to_owned()),
			charged_from: None,
			reason: LoanStretchReason::NotPaying,
			added: 0,
		}),
	);
	let last = old(&home, 14);
	home.grows(CAR, "2027-07-14", last);
	home.agrees("the payoff letter");
	let payoff = -home.balance(CAR, "2027-07-15");

	home.account(NEW, NewAccountKind::AutoLoan, 0);
	home.pays_off(CAR, NEW, "2027-07-15", payoff);
	home.save_details(NEW, |details| {
		details.rate_e8 = Some(6_250_000);
		details.payment = Some(38_000);
		details.payment_day = Some(15);
	});
	home.agrees("refinanced");
	assert_eq!(home.balance(CAR, "2027-07-15"), 0);
	assert_eq!(home.owed_with_interest(CAR), None);

	home.on("2027-08-15");
	assert_eq!(
		home.owed_with_interest(CAR),
		None,
		"a loan paid off charges nothing"
	);
	let mut owes = payoff;
	let mut foreseen = None;
	for (date, days) in [
		("2027-08-15", 31),
		("2027-09-15", 31),
		("2027-10-15", 30),
		("2027-11-15", 31),
	] {
		home.on(date);
		let interest = home.by_the_day(6.25, 365.0, &[(days, owes)], 0);
		home.pays(NEW, date, 38_000, 0, interest);
		owes -= 38_000 - interest;
		if date == "2027-08-15" {
			foreseen = Some(home.foresees(NEW));
		}
	}
	home.agrees("four payments on the new loan");
	assert_eq!(foreseen, Some(owes), "foreseen in August");
	home.undo_and_redo_everything();
	home.go_through_actual("back");
	home.agrees("back from Actual");
}

/// The same loan paid off on July 1 with nobody ending the pause, by one that
/// charges by the month.
fn a_loan_refinanced_while_still_paused(code: &str) {
	let owed = 1_120_000;
	let mut home = Home::new(code, "2027-03-31");
	home.account(CAR, NewAccountKind::AutoLoan, owed);
	home.on("2027-04-01");
	home.save_details(CAR, |details| {
		details.rate_e8 = Some(11_900_000);
		details.payment_day = Some(15);
		details.last_payment = Some("2027-03-15".to_owned());
		details.paying = not_paying("2027-04-01");
	});
	home.on("2027-07-01");
	for (end, days) in [
		("2027-04-30", 17 + 30),
		("2027-05-31", 31),
		("2027-06-30", 30),
	] {
		let interest = home.by_the_day(11.9, 365.0, &[(days, owed)], 0);
		home.grows(CAR, end, interest);
	}
	let payoff = -home.balance(CAR, "2027-07-01");
	home.account(NEW, NewAccountKind::AutoLoan, 0);
	home.pays_off(CAR, NEW, "2027-07-01", payoff);
	home.save_details(NEW, |details| {
		details.method = LoanInterestMethod::Monthly;
		details.rate_e8 = Some(6_250_000);
		details.payment = Some(38_000);
		details.payment_day = Some(1);
	});
	home.agrees("refinanced");
	let mut owes = payoff;
	for date in ["2027-08-01", "2027-09-01", "2027-10-01"] {
		home.on(date);
		let interest = home.rounded(owes as f64 * 0.0625 / 12.0);
		home.pays(NEW, date, 38_000, 0, interest);
		owes -= 38_000 - interest;
	}
	home.on("2027-10-02");
	assert!(home.interest(CAR).waiting.is_empty());
	home.agrees("nothing is added to the loan that was paid off");
}

/// The student loan again, where the servicer charges interest on what was
/// added once the year is over. Then payments stop a second time.
fn a_student_loan_that_charges_on_what_was_added(code: &str) {
	let owed = 2_340_000;
	let mut home = Home::new(code, "2027-08-31");
	home.account(STUDY, NewAccountKind::StudentLoan, owed);
	home.on("2027-09-01");
	home.save_details(STUDY, |details| {
		details.rate_e8 = Some(5_500_000);
		details.payment_day = Some(30);
		details.paying = LoanPaying::No {
			since: "2027-09-01".to_owned(),
			is_building: true,
			starts_again: None,
			charged_on_added: LoanChargedOnAdded::From {
				date: "2028-09-01".to_owned(),
			},
		};
	});
	let by_day = |home: &Home, days, owed| home.by_the_day(5.5, 365.25, &[(days, owed)], 0);
	home.on("2028-09-02");
	let mut month = month_of("2027-09-01");
	while first_day(month).as_str() < "2028-09-01" {
		let end = last_day(month);
		let interest = by_day(&home, end[8..].parse().unwrap(), owed);
		home.grows(STUDY, &end, interest);
		month = next(month);
	}
	home.save_details(STUDY, |details| {
		details.paying = LoanPaying::Yes {
			first_payment: Some("2028-09-30".to_owned()),
		};
	});
	home.agrees("the year is over");

	let all = -home.balance(STUDY, "2028-08-31");
	home.on("2028-09-30");
	let interest = by_day(&home, 29, all);
	home.pays(STUDY, "2028-09-30", interest, 0, interest);
	home.on("2028-10-30");
	home.pays(STUDY, "2028-10-30", 45_000, 0, by_day(&home, 30, all));
	let left = -home.balance(STUDY, "2028-10-30");

	home.on("2028-11-02");
	home.save_details(STUDY, |details| details.paying = not_paying("2028-11-01"));
	home.on("2029-01-05");
	// October 30 and 31 come with November.
	let interest = by_day(&home, 2 + 30, left);
	home.grows(STUDY, "2028-11-30", interest);
	let interest = by_day(&home, 31, left);
	home.grows(STUDY, "2028-12-31", interest);
	home.agrees("a second pause");
	home.go_through_actual("back");
	home.agrees("back from Actual");
}

#[test]
fn a_loan_refinanced_during_a_pause_gets_nothing_more_added() {
	a_loan_refinanced_while_still_paused("USD");
	a_loan_refinanced_while_still_paused("JPY");
}

#[test]
fn interest_added_in_a_deferment_is_charged_from_the_day_it_ends() {
	a_student_loan_that_charges_on_what_was_added("USD");
	a_student_loan_that_charges_on_what_was_added("JPY");
}

#[test]
fn a_checked_month_stays_when_an_earlier_last_payment_is_given() {
	a_paused_car_loan_with_a_checked_month("USD");
	a_paused_car_loan_with_a_checked_month("JPY");
}

#[test]
fn typed_unpaid_interest_stays_when_a_later_last_payment_is_given() {
	a_paused_car_loan_paid_later_than_typed("USD");
	a_paused_car_loan_paid_later_than_typed("JPY");
}

#[test]
fn a_muddle_of_cleared_retyped_and_deleted_interest_carries_on_after_actual() {
	a_muddle_of_interest_entries("USD");
	a_muddle_of_interest_entries("JPY");
}

#[test]
fn a_refinanced_loan_ends_at_nothing_and_the_new_one_charges_from_that_day() {
	a_loan_refinanced_the_same_day("USD");
	a_loan_refinanced_the_same_day("JPY");
}

#[test]
fn a_student_loan_put_off_for_a_year_is_paid_down_as_the_lender_has_it() {
	a_student_loan_put_off_for_a_year("USD");
	a_student_loan_put_off_for_a_year("JPY");
}

#[test]
fn a_mortgage_charges_by_the_month_from_the_lenders_letter_on() {
	a_mortgage_the_letter_puts_right("USD");
	a_mortgage_the_letter_puts_right("JPY");
}

#[test]
fn a_mortgage_paid_whole_keeps_its_reconciled_months_when_the_method_changes() {
	a_mortgage_paid_whole_changes_to_the_month("USD");
	a_mortgage_paid_whole_changes_to_the_month("JPY");
}
