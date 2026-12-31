#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! Veritas's own report cards in a household with loans, savings and bills,
//! through the exported API: each figure against the transactions it opens,
//! against a fresh load after every kind of edit, and through a save, a close
//! and a file an earlier Veritas wrote (docs/finance/report-cards.md).

#[path = "support/children.rs"]
mod children;

use std::collections::{BTreeMap, BTreeSet};
use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_domain::{BudgetData, CategoryId, GoalId, ReadOnlyReason, SplitRole};
use veritas_ffi::{
	BillAmount, BillDate, BillDraft, BillFigure, BillFiling, BillFrequency, BillRepeat,
	BillRepeatEnd, BillsMonthCard, CancelToken, CardFigure, CardLine, CardPeriod, CategoryKind,
	Change, Command, DashboardPage, DashboardWidget, DebtPaydownCard, DrillCategory, EntityKind,
	LoanTerms, MoneyWentCard, Month, NetProfitCard, NetProfitLine, NewAccount, NewAccountKind,
	ReportDrill, Session, SplitLineDraft, TransactionDraft, WidgetConfig, WidgetView,
};

const TODAY: &str = "2026-11-13";
const CHECKING: &str = "0a1c000f-c328-42b8-8966-a4be59a2504b";
const INCOME: &str = "3c1699a5-522a-435e-86dc-93d900a14f0e";
const GROCERIES: &str = "fc093a41-2d11-4d98-a211-e5db92205f23";
const ACME: &str = "5e14fce3-f9bf-4b33-acda-d252992d9b26";
const NET_WORTH_CARD: &str = "a8828813-ceda-452a-8de4-4a24a78c531e";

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
			"ffi-report-cards-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn join(&self, name: &str) -> PathBuf {
		self.0.join(name)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn text(path: &Path) -> String {
	path.display().to_string()
}

fn see(session: &Session, today: &str) {
	let month = Month {
		year: today[..4].parse().unwrap(),
		month: today[5..7].parse().unwrap(),
	};
	session.budget_month(month, today.to_owned()).unwrap();
}

fn import(folder: &Path, zip: &Path) -> Arc<Session> {
	let session = block_on(Session::import_actual_zip(
		text(zip),
		text(folder),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	see(&session, TODAY);
	session
}

fn all_features(folder: &Path) -> Arc<Session> {
	import(
		folder,
		&Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip"),
	)
}

fn open(folder: &Path) -> Arc<Session> {
	let session = children::while_no_child_starts(|| {
		block_on(Session::open(
			text(folder),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	});
	see(&session, TODAY);
	session
}

fn perform(session: &Session, command: Command) -> Change {
	session
		.perform(command.clone())
		.unwrap_or_else(|error| panic!("{command:?}: {error:?}"))
}

fn created(change: &Change, kind: EntityKind) -> String {
	change
		.entities
		.iter()
		.find(|entity| entity.kind == kind && entity.id.is_some())
		.and_then(|entity| entity.id.clone())
		.unwrap()
}

fn on_disk(folder: &Path) -> BudgetData {
	veritas_store::WorkingCopy::open_read_only(
		&folder.join(veritas_session::DB_FILE),
		ReadOnlyReason::OpenElsewhere,
	)
	.unwrap()
	.load()
	.unwrap()
}

fn dashboards(session: &Session) -> Vec<DashboardPage> {
	block_on(session.dashboards(TODAY.to_owned(), 1, CancelToken::new())).unwrap()
}

fn blank() -> WidgetConfig {
	WidgetConfig {
		name: None,
		time_frame: None,
		conditions: Vec::new(),
		conditions_or: false,
		mode: None,
		summary: None,
		content: None,
		text_align: None,
		formula: None,
		report_id: None,
		show_balance: None,
		forecast_lines: None,
		forecast_accounts: None,
		forecast_account_names: Vec::new(),
		forecast_max_lines: 4,
		monte_carlo: None,
		period: None,
		spending: None,
	}
}

fn covering(period: CardPeriod) -> WidgetConfig {
	WidgetConfig {
		period: Some(period),
		..blank()
	}
}

/// A household that pays loans every way RC-3 lists.
struct Household {
	session: Arc<Session>,
	folder: PathBuf,
	loans: Vec<String>,
	brokerage: String,
	/// Its transfers never have an envelope, so none is learned for its payee.
	old_brokerage: String,
	credit_line: String,
	debt: String,
	unsorted: String,
	savings: String,
}

impl Household {
	fn new(folder: PathBuf) -> Self {
		let session = all_features(&folder);
		let group = on_disk(&folder).categories[&CategoryId::new(GROCERIES)]
			.group
			.to_string();
		let account = |name: &str, kind, starting_balance| {
			created(
				&perform(
					&session,
					Command::CreateAccount {
						account: NewAccount {
							name: name.to_owned(),
							kind,
							starting_balance,
							loan: None,
							savings_rate: None,
						},
					},
				),
				EntityKind::Account,
			)
		};
		let envelope = |name: &str, kind: Option<CategoryKind>| {
			let id = created(
				&perform(
					&session,
					Command::CreateCategory {
						group_id: group.clone(),
						name: name.to_owned(),
					},
				),
				EntityKind::Category,
			);
			if let Some(kind) = kind {
				perform(
					&session,
					Command::SetCategoryKind {
						category_id: id.clone(),
						kind,
					},
				);
			}
			id
		};
		let loans = vec![
			account("Hatchback", NewAccountKind::AutoLoan, 1_400_000),
			account("Tuition", NewAccountKind::StudentLoan, 2_100_000),
			account("Lake house", NewAccountKind::Mortgage, 9_900_000),
			account("Kayak", NewAccountKind::PersonalLoan, 90_000),
			account("Piano", NewAccountKind::Loan, 260_000),
		];
		let brokerage = account("Index funds", NewAccountKind::Investment, 700_000);
		let old_brokerage = account("Old funds", NewAccountKind::Investment, 300_000);
		let credit_line = account("Credit line", NewAccountKind::LineOfCredit, 55_000);
		let in_budget = |off_budget| Command::SetAccountOffBudget {
			account_id: credit_line.clone(),
			off_budget,
			interest_category_id: None,
		};
		perform(&session, in_budget(true));
		perform(
			&session,
			Command::SetLoanTerms {
				account_id: credit_line.clone(),
				terms: LoanTerms {
					rate_e8: Some(11_500_000),
					payment: None,
					payment_day: None,
					lender: None,
				},
			},
		);
		perform(&session, in_budget(false));
		let household = Household {
			debt: envelope("Loan payments", Some(CategoryKind::DebtPrincipal)),
			unsorted: envelope("Odds and ends", None),
			savings: envelope("Investing", Some(CategoryKind::Savings)),
			session: session.clone(),
			folder,
			loans,
			brokerage,
			old_brokerage,
			credit_line,
		};
		household.live_two_years();
		household
	}

	fn payee_of(&self, account: &str) -> String {
		self.session
			.payees()
			.unwrap()
			.into_iter()
			.find(|payee| payee.transfer_account_id.as_deref() == Some(account))
			.unwrap()
			.id
	}

	fn row(&self, id: &str, date: &str, amount: i64, category: Option<&str>) -> TransactionDraft {
		TransactionDraft {
			id: Some(id.to_owned()),
			account_id: CHECKING.to_owned(),
			date: date.to_owned(),
			amount,
			payee_id: Some(ACME.to_owned()),
			payee_name: None,
			category_id: category.map(str::to_owned),
			notes: None,
			cleared: true,
			splits: Vec::new(),
		}
	}

	fn transfer(
		&self,
		id: &str,
		date: &str,
		amount: i64,
		to: &str,
		category: Option<&str>,
	) -> TransactionDraft {
		TransactionDraft {
			payee_id: Some(self.payee_of(to)),
			..self.row(id, date, amount, category)
		}
	}

	/// 20001 to a loan and the rest to an ordinary payee.
	fn split(
		&self,
		id: &str,
		date: &str,
		rest: i64,
		loan: &str,
		category: Option<&str>,
	) -> TransactionDraft {
		let line = |amount: i64, payee_id: String, category: Option<&str>| SplitLineDraft {
			id: None,
			amount,
			payee_id: Some(payee_id),
			payee_name: None,
			category_id: category.map(str::to_owned),
			notes: None,
		};
		TransactionDraft {
			splits: vec![
				line(-20_001, self.payee_of(loan), Some(&self.debt)),
				line(rest, ACME.to_owned(), category),
			],
			payee_id: None,
			..self.row(id, date, rest - 20_001, None)
		}
	}

	fn add(&self, transaction: TransactionDraft) {
		perform(&self.session, Command::AddTransaction { transaction });
	}

	fn live_two_years(&self) {
		let (debt, unsorted, savings) = (
			Some(self.debt.as_str()),
			Some(self.unsorted.as_str()),
			Some(self.savings.as_str()),
		);
		let months = (1..=12)
			.map(|month| (2025, month))
			.chain((1..=11).map(|month| (2026, month)));
		for (n, (year, month)) in months.enumerate() {
			let n = n as i64;
			let day = |day: u32| format!("{year}-{month:02}-{day:02}");
			let id = |what: &str| format!("{what}-{n}");
			self.add(self.row(&id("pay"), &day(1), 310_000 + n, Some(INCOME)));
			for (at, loan) in self.loans.iter().enumerate() {
				let amount = -(5_003 * (at as i64 + 1) + n);
				self.add(self.transfer(&id(&format!("loan{at}")), &day(3), amount, loan, debt));
			}
			let car = &self.loans[0];
			self.add(self.split(&id("split"), &day(5), -3_007 - n, car, Some(GROCERIES)));
			let boat = &self.loans[3];
			self.add(self.transfer(&id("unsorted"), &day(6), -1_009 - n, boat, unsorted));
			self.add(self.transfer(&id("bare"), &day(7), -707 - n, boat, None));
			self.add(self.transfer(&id("invest"), &day(8), -9_001 - n, &self.brokerage, savings));
			self.add(self.transfer(&id("withdraw"), &day(9), 2_003, &self.brokerage, savings));
			self.add(self.transfer(&id("arrived"), &day(10), 1_301, &self.old_brokerage, None));
			self.add(self.transfer(&id("line"), &day(10), -4_111, &self.credit_line, None));
			self.add(self.row(&id("misfiled"), &day(11), -611, debt));
			self.add(self.row(&id("refund"), &day(12), 503, debt));
			self.add(self.row(&id("later"), &day(27), -8_017, Some(GROCERIES)));
		}
	}

	fn preview(&self, kind: &str, period: CardPeriod, year_start: u32) -> WidgetView {
		block_on(self.session.widget_preview(
			None,
			kind.to_owned(),
			Some(covering(period)),
			TODAY.to_owned(),
			year_start,
			CancelToken::new(),
		))
		.unwrap()
		.view
	}

	fn money_went(&self, period: CardPeriod, year_start: u32) -> MoneyWentCard {
		match self.preview("veritas/money-went", period, year_start) {
			WidgetView::MoneyWent { card } => card,
			other => panic!("{other:?}"),
		}
	}

	fn net_profit(&self, period: CardPeriod, year_start: u32) -> NetProfitCard {
		match self.preview("veritas/net-profit", period, year_start) {
			WidgetView::NetProfit { card } => card,
			other => panic!("{other:?}"),
		}
	}

	fn debt_paydown(&self, period: CardPeriod, year_start: u32) -> DebtPaydownCard {
		match self.preview("veritas/debt-paydown", period, year_start) {
			WidgetView::DebtPaydown { card } => card,
			other => panic!("{other:?}"),
		}
	}

	/// The figure's transactions number `count` and add up to `amount`, under
	/// `sign`, and none falls outside the dates (RC-1.6).
	fn opens(&self, what: &str, figure: CardFigure, sign: i64, drill: ReportDrill) {
		let (first, last) = match &drill {
			ReportDrill::Card { first, last, .. } | ReportDrill::NetProfit { first, last, .. } => {
				(first.clone(), last.clone())
			}
			other => panic!("{other:?}"),
		};
		let rows = block_on(
			self.session
				.report_transactions(drill.clone(), CancelToken::new()),
		)
		.unwrap();
		let total: i64 = rows.iter().map(|row| row.amount).sum();
		assert_eq!(
			(rows.len() as u64, sign * total),
			(figure.count, figure.amount),
			"{what} and the rows it opens: {drill:?}"
		);
		assert!(
			rows.iter().all(|row| first <= row.date && row.date <= last),
			"{what}: a row outside {first} to {last}"
		);
		let ids: BTreeSet<&str> = rows.iter().map(|row| row.id.as_str()).collect();
		assert_eq!(ids.len(), rows.len(), "{what} lists a row twice");
	}

	/// The cards against a plain reading of the transactions on disk, which
	/// shares no code with the reports: what left and arrived is the change
	/// in the budget accounts' cash (RC-2.4), and an ordinary envelope's
	/// spending is the sum of its rows.
	fn check_against_the_transactions(&self, period: CardPeriod, year_start: u32) {
		let went = self.money_went(period, year_start);
		let profit = self.net_profit(period, year_start);
		let data = on_disk(&self.folder);
		let (first, last) = (&went.dates.first, &went.dates.last);
		let within = |date: String| *first <= date && date <= *last;
		let rows: Vec<_> = data
			.transactions
			.values()
			.filter(|row| {
				!row.tombstone
					&& !row.starting_balance
					&& row.split != SplitRole::Parent
					&& within(row.date.to_string())
					&& !data.accounts[&row.account].off_budget
			})
			.collect();
		let cash: i64 = rows.iter().map(|row| row.amount.minor()).sum();
		assert_eq!(
			profit.income.amount + went.unreviewed_in.amount - went.total.amount,
			cash,
			"cash from {first} to {last}"
		);
		for envelope in [GROCERIES, self.unsorted.as_str()] {
			let spent: i64 = rows
				.iter()
				.filter(|row| {
					row.category
						.as_ref()
						.is_some_and(|id| id.as_str() == envelope)
				})
				.map(|row| -row.amount.minor())
				.sum();
			let shown = went
				.spending_by_envelope
				.iter()
				.find(|line| line.category_id.as_deref() == Some(envelope))
				.map_or(0, |line| line.figure.amount);
			assert_eq!(shown, spent, "{envelope} from {first} to {last}");
		}
	}

	fn check_every_figure(&self, period: CardPeriod, year_start: u32) {
		let went = self.money_went(period, year_start);
		let (first, last) = (went.dates.first.clone(), went.dates.last.clone());
		let what = |part: &str| format!("{part}, {first} to {last}");
		let card = |line| ReportDrill::Card {
			first: first.clone(),
			last: last.clone(),
			line,
		};
		let report = |line, category: Option<Option<String>>| ReportDrill::NetProfit {
			first: first.clone(),
			last: last.clone(),
			line,
			category: category.map(|id| match id {
				Some(id) => DrillCategory::Category { id },
				None => DrillCategory::Uncategorized,
			}),
		};
		let sum = |figures: &[CardFigure]| -> (i64, u64) {
			(
				figures.iter().map(|figure| figure.amount).sum(),
				figures.iter().map(|figure| figure.count).sum(),
			)
		};
		let both = |figure: CardFigure| (figure.amount, figure.count);

		self.opens(&what("Total"), went.total, -1, card(CardLine::Total));
		assert_eq!(
			both(went.total),
			sum(&[
				went.spending,
				went.debt_paydown,
				went.savings,
				went.unreviewed_out
			]),
			"{}",
			what("the four parts")
		);
		for (part, figure, line, list) in [
			(
				"Spending",
				went.spending,
				NetProfitLine::Expenses,
				Some(&went.spending_by_envelope),
			),
			(
				"Debt paydown",
				went.debt_paydown,
				NetProfitLine::DebtPaydown,
				None,
			),
			(
				"Savings",
				went.savings,
				NetProfitLine::Savings,
				Some(&went.savings_by_envelope),
			),
		] {
			self.opens(&what(part), figure, -1, report(line, None));
			let Some(list) = list else { continue };
			let figures: Vec<_> = list.iter().map(|envelope| envelope.figure).collect();
			assert_eq!(sum(&figures), both(figure), "{}", what(part));
			for envelope in list {
				self.opens(
					&what(part),
					envelope.figure,
					-1,
					report(line, Some(envelope.category_id.clone())),
				);
			}
		}
		self.opens(
			&what("Unreviewed out"),
			went.unreviewed_out,
			-1,
			card(CardLine::UnreviewedOut),
		);
		self.opens(
			&what("Unreviewed in"),
			went.unreviewed_in,
			1,
			card(CardLine::UnreviewedIn),
		);
		self.opens(
			&what("Unsorted"),
			went.unsorted,
			-1,
			card(CardLine::Unsorted { category_id: None }),
		);
		for envelope in &went.unsorted_envelopes {
			let category_id = envelope.category_id.clone();
			assert!(category_id.is_some());
			self.opens(
				&what("One unsorted envelope"),
				envelope.figure,
				-1,
				card(CardLine::Unsorted { category_id }),
			);
		}
		for account in &went.on_budget_loans {
			let account_id = account.account_id.clone();
			self.opens(
				&what("A loan in the budget"),
				account.figure,
				1,
				card(CardLine::OnBudgetLoan { account_id }),
			);
		}
		for account in &went.budget_moves {
			let account_id = account.account_id.clone();
			self.opens(
				&what("Moves"),
				account.figure,
				1,
				card(CardLine::BudgetMoves { account_id }),
			);
		}
		let by_loan: Vec<_> = went
			.debt_by_account
			.iter()
			.map(|loan| loan.figure)
			.collect();
		assert_eq!(
			sum(&by_loan),
			both(went.debt_paydown),
			"{}",
			what("by loan")
		);

		let profit = self.net_profit(period, year_start);
		assert_eq!(profit.dates, went.dates);
		assert_eq!(profit.expenses, went.spending, "{}", what("one number"));
		assert_eq!(profit.unsorted, went.unsorted);
		assert_eq!(
			profit.net_profit.amount,
			profit.income.amount - profit.expenses.amount
		);
		self.opens(
			&what("Income"),
			profit.income,
			1,
			report(NetProfitLine::Income, None),
		);
		self.opens(
			&what("Net profit"),
			profit.net_profit,
			1,
			report(NetProfitLine::NetProfit, None),
		);
		if let Some(change) = &profit.change {
			assert_eq!(
				change.amount,
				profit.net_profit.amount - change.before.amount
			);
			self.opens(
				&what("Net profit before"),
				change.before,
				1,
				ReportDrill::NetProfit {
					first: change.first.clone(),
					last: change.last.clone(),
					line: NetProfitLine::NetProfit,
					category: None,
				},
			);
		}
		if let Some(change) = &went.change {
			assert_eq!(change.amount, went.total.amount - change.before.amount);
			self.opens(
				&what("Total before"),
				change.before,
				-1,
				ReportDrill::Card {
					first: change.first.clone(),
					last: change.last.clone(),
					line: CardLine::Total,
				},
			);
		}

		let debt = self.debt_paydown(period, year_start);
		assert_eq!(debt.paydown, went.debt_paydown);
		let shown = debt.accounts_shown as usize;
		let paid: Vec<_> = debt
			.accounts
			.iter()
			.take(shown)
			.map(|loan| loan.paid)
			.chain(debt.rest)
			.collect();
		assert_eq!(
			sum(&paid),
			both(debt.paydown),
			"{}",
			what("the loans listed and the rest")
		);
		if let Some(rest) = debt.rest {
			self.opens(&what("Other loans"), rest, -1, card(CardLine::DebtToOthers));
		}
		for loan in &debt.accounts {
			let account_id = loan.account_id.clone();
			self.opens(
				&what(&loan.name),
				loan.paid,
				-1,
				card(CardLine::DebtTo {
					account_id: account_id.clone(),
				}),
			);
			if let Some(same) = loan.same_payment {
				self.opens(
					&what("In the same payment"),
					same,
					-1,
					card(CardLine::SamePayment { account_id }),
				);
			}
		}
		for payment in &debt.uncounted {
			self.opens(
				&what("Not counted"),
				payment.envelope.figure,
				-1,
				card(CardLine::Uncounted {
					account_id: payment.account_id.clone(),
					category_id: payment.envelope.category_id.clone(),
				}),
			);
		}
		for envelope in &debt.misfiled {
			self.opens(
				&what("Misfiled"),
				envelope.figure,
				-1,
				card(CardLine::Misfiled {
					category_id: envelope.category_id.clone().unwrap(),
				}),
			);
		}
	}
}

const PERIODS: [CardPeriod; 8] = [
	CardPeriod::ThisMonth,
	CardPeriod::Month {
		month: Month {
			year: 2026,
			month: 8,
		},
	},
	CardPeriod::LastMonths { count: 1 },
	CardPeriod::LastMonths { count: 3 },
	CardPeriod::LastMonths { count: 14 },
	CardPeriod::ThisYear,
	CardPeriod::Year { year: 2026 },
	CardPeriod::Year { year: 2025 },
];

#[test]
fn every_figure_on_our_cards_opens_exactly_the_rows_it_adds_up_for_any_dates() {
	let scratch = Scratch::new("drill");
	let household = Household::new(scratch.join("budget"));

	let october = household.debt_paydown(
		CardPeriod::Month {
			month: Month {
				year: 2026,
				month: 10,
			},
		},
		1,
	);
	assert_eq!(october.accounts.len(), 5);
	assert!(october.rest.is_some() && !october.uncounted.is_empty());
	assert!(!october.misfiled.is_empty() && !october.on_budget_loans.is_empty());
	assert!(october.accounts.iter().any(|l| l.same_payment.is_some()));
	let went = household.money_went(CardPeriod::ThisMonth, 1);
	assert!(went.unreviewed_in.count > 0 && went.unreviewed_out.count > 0);
	assert!(went.unsorted.count > 0 && !went.budget_moves.is_empty());

	for year_start in [1, 7] {
		for period in PERIODS {
			household.check_every_figure(period, year_start);
			household.check_against_the_transactions(period, year_start);
		}
	}
}

/// The pages as a second window that loads from disk shows them.
fn second_window(folder: &Path) -> Vec<DashboardPage> {
	let window = open(folder);
	let shown = dashboards(&window);
	window.close().unwrap();
	shown
}

struct Random(u64);

impl Random {
	fn below(&mut self, n: u64) -> u64 {
		self.0 = self
			.0
			.wrapping_mul(6_364_136_223_846_793_005)
			.wrapping_add(1_442_695_040_888_963_407);
		(self.0 >> 33) % n
	}
}

/// A weekly bill and a goal with an envelope, so the Bills and Goals cards
/// have something that edits can move. Returns the goal's envelope.
fn add_a_bill_and_a_goal(household: &Household) -> String {
	let session = &household.session;
	see(session, "2026-10-20");
	bill(session, "cleaner", CHECKING, -2_500, weekly("2026-10-26"));
	see(session, TODAY);
	let goal = created(
		&perform(
			session,
			Command::CreateGoal {
				name: "Canoe".to_owned(),
				target: 120_000,
				target_date: None,
				icon: None,
				color: None,
			},
		),
		EntityKind::Goal,
	);
	on_disk(&household.folder).goals[&GoalId::new(goal)]
		.category
		.to_string()
}

#[test]
fn the_dashboard_read_first_after_any_edit_undo_or_redo_shows_what_a_fresh_load_shows() {
	let scratch = Scratch::new("fresh");
	let household = Household::new(scratch.join("budget"));
	let session = &household.session;
	let canoe = add_a_bill_and_a_goal(&household);
	let page = dashboards(session)[0].id.clone();
	for (n, period) in PERIODS.into_iter().enumerate() {
		let kind = ["veritas/money-went", "veritas/debt-paydown"][n % 2];
		perform(
			session,
			Command::AddWidget {
				page_id: page.clone(),
				kind: kind.to_owned(),
				x: 0,
				y: 60 + n as i64 * 3,
				width: 4,
				height: 3,
				config: covering(period),
			},
		);
	}
	let mut random = Random(290);
	let mut rows: Vec<String> = Vec::new();
	let mut tried = BTreeMap::new();
	let mut shown = dashboards(session);
	for step in 0..90 {
		let date = format!(
			"{}-{:02}-{:02}",
			2025 + random.below(2),
			1 + random.below(11),
			1 + random.below(28)
		);
		let amount = -(random.below(90_000) as i64) - 1;
		let loan = &household.loans[random.below(5) as usize];
		let categories = [
			Some(household.debt.as_str()),
			Some(household.unsorted.as_str()),
			Some(household.savings.as_str()),
			Some(canoe.as_str()),
			Some(GROCERIES),
			None,
		];
		let category = categories[random.below(6) as usize];
		let shape = random.below(4);
		let draft = |id: &str| match shape {
			0 => household.row(id, &date, amount, category),
			1 => household.split(id, &date, amount, loan, category),
			_ => household.transfer(id, &date, amount, loan, category),
		};
		let what = match random.below(12) {
			0..=2 => {
				let id = format!("random-{step}");
				household.add(draft(&id));
				rows.push(id);
				"add"
			}
			3 | 4 if !rows.is_empty() => {
				let id = rows[random.below(rows.len() as u64) as usize].clone();
				let transaction = draft(&id);
				// An undo may have taken the row away, and then there is nothing to edit.
				let _ = session.perform(Command::EditTransaction {
					transaction_id: id,
					transaction,
				});
				"edit"
			}
			5 if !rows.is_empty() => {
				let id = rows[random.below(rows.len() as u64) as usize].clone();
				let _ = session.perform(Command::DeleteTransaction { transaction_id: id });
				"delete"
			}
			6 => {
				session.undo().unwrap();
				"undo"
			}
			7 => {
				session.undo().unwrap();
				let _ = dashboards(session);
				session.redo().unwrap();
				"undo and redo"
			}
			8 => {
				let kinds = [
					CategoryKind::Savings,
					CategoryKind::Expense,
					CategoryKind::DebtPrincipal,
				];
				let of = [&household.debt, &household.savings][random.below(2) as usize];
				perform(
					session,
					Command::SetCategoryKind {
						category_id: of.clone(),
						kind: kinds[random.below(3) as usize],
					},
				);
				"change what an envelope is for"
			}
			9 => {
				perform(
					session,
					Command::SetAccountOffBudget {
						account_id: household.old_brokerage.clone(),
						off_budget: random.below(2) == 0,
						interest_category_id: None,
					},
				);
				"move an account in or out of the budget"
			}
			10 => {
				if let Some(next) = bills_card(session).next
					&& next.bill_id == "cleaner"
				{
					perform(
						session,
						Command::PostBillNow {
							bill_id: next.bill_id,
							occurrence: next.date,
							dated_today: random.below(2) == 0,
							showed: None,
						},
					);
				}
				"pay a bill"
			}
			_ => continue,
		};
		let now = dashboards(session);
		assert_eq!(
			now,
			second_window(&household.folder),
			"step {step}, after {what}"
		);
		if now != shown {
			*tried.entry(what).or_insert(0) += 1;
		}
		shown = now;
		let period = PERIODS[step % PERIODS.len()];
		household.check_every_figure(period, 1);
		household.check_against_the_transactions(period, 1);
	}
	assert_eq!(
		tried.len(),
		7,
		"every kind but undo and redo, which cancel out, moved a figure: {tried:?}"
	);
}

fn save(session: &Session, document: &Path) {
	let temp = document.with_extension("saving");
	let header = session
		.write_document(text(&temp), "First Mac".to_owned())
		.unwrap();
	std::fs::rename(&temp, document).unwrap();
	session.record_saved(header).unwrap();
}

fn load(document: &Path, folder: &Path) -> Arc<Session> {
	let session = block_on(Session::load_document(
		text(document),
		text(folder),
		"Household".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	see(&session, TODAY);
	session
}

fn all(pages: &[DashboardPage]) -> impl Iterator<Item = &DashboardWidget> {
	pages.iter().flat_map(|page| &page.widgets)
}

/// Every card change a person can make, one after another. Returns the id of
/// the card that was added.
fn arrange(session: &Session) -> String {
	let pages = dashboards(session);
	let (first, second) = (pages[0].id.clone(), pages[1].id.clone());
	let added = created(
		&perform(
			session,
			Command::AddWidget {
				page_id: first,
				kind: "veritas/net-profit".to_owned(),
				x: 8,
				y: 50,
				width: 4,
				height: 3,
				config: WidgetConfig {
					name: Some("Last year".to_owned()),
					..covering(CardPeriod::Year { year: 2025 })
				},
			},
		),
		EntityKind::ReportCard,
	);
	perform(
		session,
		Command::SetWidgetConfig {
			widget_id: "veritas-money-went".to_owned(),
			config: WidgetConfig {
				name: Some("Outgoings".to_owned()),
				..covering(CardPeriod::LastMonths { count: 6 })
			},
		},
	);
	perform(
		session,
		Command::PlaceWidget {
			widget_id: "veritas-debt-paydown".to_owned(),
			x: 0,
			y: -5,
			width: 6,
			height: 4,
		},
	);
	perform(
		session,
		Command::DuplicateWidget {
			widget_id: added.clone(),
		},
	);
	perform(
		session,
		Command::MoveWidgetToPage {
			widget_id: "veritas-goals".to_owned(),
			page_id: second,
		},
	);
	perform(
		session,
		Command::RemoveWidget {
			widget_id: "veritas-bills".to_owned(),
		},
	);
	perform(
		session,
		Command::PlaceWidget {
			widget_id: NET_WORTH_CARD.to_owned(),
			x: 0,
			y: -9,
			width: 6,
			height: 2,
		},
	);
	added
}

#[test]
fn a_rearranged_dashboard_comes_back_from_its_file_and_from_an_actual_export_as_it_was_left() {
	let scratch = Scratch::new("arranged");
	let household = Household::new(scratch.join("budget"));
	let session = &household.session;
	let untouched = dashboards(session);
	let added = arrange(session);
	let left = dashboards(session);
	assert_eq!(left[0].widgets[0].id, NET_WORTH_CARD, "it went to the top");
	assert!(!all(&left).any(|card| card.id == "veritas-bills"));
	assert!(
		left[1]
			.widgets
			.iter()
			.any(|card| card.id == "veritas-goals")
	);
	let copies: Vec<_> = all(&left)
		.filter(|card| card.config.name.as_deref() == Some("Last year"))
		.collect();
	assert_eq!(copies.len(), 2);
	assert!(copies.iter().any(|card| card.id == added));
	assert_eq!(copies[0].view, copies[1].view);
	assert_eq!(
		all(&left)
			.filter(|card| !card.kind.starts_with("veritas/"))
			.count(),
		all(&untouched)
			.filter(|card| !card.kind.starts_with("veritas/"))
			.count(),
		"Actual's own cards are all still there"
	);

	let document = scratch.join("Household.veritas");
	save(session, &document);
	let exported = scratch.join("export.zip");
	block_on(session.export_actual_zip(
		text(&exported),
		veritas_ffi::ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	session.close().unwrap();

	assert_eq!(dashboards(&open(&household.folder)), left, "reopened");
	let elsewhere = load(&document, &scratch.join("elsewhere"));
	assert_eq!(dashboards(&elsewhere), left, "opened on another Mac");
	assert_eq!(
		dashboards(&import(&scratch.join("back"), &exported)),
		left,
		"imported from the Actual export"
	);
	for _ in 0..3 {
		perform(
			&elsewhere,
			Command::RemoveWidget {
				widget_id: all(&dashboards(&elsewhere)).next().unwrap().id.clone(),
			},
		);
	}
	let fewer = dashboards(&elsewhere);
	assert_eq!(all(&fewer).count() + 3, all(&left).count());
	save(&elsewhere, &document);
	elsewhere.close().unwrap();
	assert_eq!(
		dashboards(&load(&document, &scratch.join("third"))),
		fewer,
		"removed cards stay removed"
	);
}

// ---- the Bills card ----

fn weekly(start: &str) -> BillDate {
	repeating(start, BillFrequency::Weekly)
}

fn repeating(start: &str, frequency: BillFrequency) -> BillDate {
	BillDate::Repeat {
		repeat: BillRepeat {
			start: start.to_owned(),
			interval: 1,
			frequency,
			patterns: Vec::new(),
			weekend: None,
			end: BillRepeatEnd::Never,
		},
	}
}

fn bill(session: &Session, id: &str, account: &str, amount: i64, date: BillDate) {
	perform(
		session,
		Command::CreateBill {
			bill_id: Some(id.to_owned()),
			bill: BillDraft {
				name: Some(id.to_owned()),
				payee_id: Some(ACME.to_owned()),
				account_id: Some(account.to_owned()),
				amount: BillAmount::Exact { amount },
				date,
				category_id: Some(GROCERIES.to_owned()),
				auto_post: false,
				extras: None,
				filed_as: None,
				icon: None,
				lines: None,
				parties: None,
			},
		},
	);
}

/// The dashboard's Bills card, after checking it against the two pages it
/// speaks for (RC-8.1).
fn bills_card(session: &Session) -> BillsMonthCard {
	let card = all(&dashboards(session))
		.find_map(|card| match &card.view {
			WidgetView::BillsMonth { card } => Some(card.clone()),
			_ => None,
		})
		.unwrap();
	let page = session.bills_overview(TODAY.to_owned()).unwrap();
	let automations = session.automations_overview(TODAY.to_owned()).unwrap();
	assert_eq!(
		(card.left_to_pay, card.paid, &card.through),
		(page.left_to_pay, page.paid, &page.through)
	);
	let missed: u32 = page
		.needs_you
		.iter()
		.chain(&automations.needs_you)
		.filter(|card| card.flow == veritas_ffi::BillFlow::Out)
		.map(|card| card.missed_count)
		.sum();
	assert_eq!(card.missed_count, missed);
	card
}

fn exactly(amount: i64) -> BillFigure {
	BillFigure {
		low: amount,
		high: amount,
		about: false,
		no_amount_count: 0,
	}
}

fn next(card: &BillsMonthCard) -> Option<(&str, &str, i64)> {
	card.next
		.as_ref()
		.map(|next| (next.bill_id.as_str(), next.date.as_str(), next.amount.low))
}

#[test]
fn the_bills_card_counts_missed_and_scheduled_items_and_leaves_paused_ones_out() {
	let scratch = Scratch::new("bills");
	let session = all_features(&scratch.join("budget"));
	see(&session, "2026-10-20");
	for old in session.bills("2026-10-20".to_owned()).unwrap() {
		perform(&session, Command::DeleteBill { bill_id: old.id });
	}
	let old_account = created(
		&perform(
			&session,
			Command::CreateAccount {
				account: NewAccount {
					name: "Old checking".to_owned(),
					kind: NewAccountKind::Checking,
					starting_balance: 0,
					loan: None,
					savings_rate: None,
				},
			},
		),
		EntityKind::Account,
	);
	bill(&session, "cleaner", CHECKING, -2_500, weekly("2026-10-26"));
	bill(
		&session,
		"rent",
		CHECKING,
		-90_000,
		repeating("2026-11-28", BillFrequency::Monthly),
	);
	bill(&session, "gym", CHECKING, -3_300, weekly("2026-10-27"));
	bill(
		&session,
		"phone",
		&old_account,
		-4_400,
		repeating("2026-11-20", BillFrequency::Monthly),
	);
	bill(&session, "wages", CHECKING, 200_000, weekly("2026-10-23"));
	bill(
		&session,
		"roof",
		CHECKING,
		-70_000,
		BillDate::Once {
			date: "2026-11-24".to_owned(),
		},
	);
	perform(
		&session,
		Command::PauseBill {
			bill_id: "gym".to_owned(),
		},
	);
	perform(
		&session,
		Command::CloseAccount {
			account_id: old_account,
			transfer_to_account_id: None,
			category_id: None,
			final_interest: None,
		},
	);
	see(&session, TODAY);

	let paid = bills_card(&session).paid;
	let card = bills_card(&session);
	// The cleaner on October 26, November 2, 9, 16, 23 and 30.
	let cleaner = 6 * 2_500;
	assert_eq!(card.left_to_pay, exactly(cleaner + 90_000 + 4_400 + 70_000));
	assert_eq!(
		card.missed_count, 3,
		"the cleaner's three, and no missed wages"
	);
	assert_eq!(next(&card), Some(("cleaner", "2026-10-26", 2_500)));
	assert!(!card.empty);

	let pay = |bill: &str, occurrence: &str| {
		perform(
			&session,
			Command::PostBillNow {
				bill_id: bill.to_owned(),
				occurrence: occurrence.to_owned(),
				dated_today: true,
				showed: None,
			},
		);
	};
	pay("cleaner", "2026-10-26");
	let after = bills_card(&session);
	assert_eq!(after.paid, paid + 2_500);
	assert_eq!(after.missed_count, 2, "a payment pays the date it covers");
	assert_eq!(next(&after), Some(("cleaner", "2026-11-02", 2_500)));
	session.undo().unwrap();
	assert_eq!(bills_card(&session), card, "undoing the payment");

	for bill in ["cleaner", "rent", "phone"] {
		perform(
			&session,
			Command::PauseBill {
				bill_id: bill.to_owned(),
			},
		);
	}
	let scheduled_only = bills_card(&session);
	assert_eq!(scheduled_only.left_to_pay, exactly(70_000));
	assert_eq!(scheduled_only.missed_count, 0);
	assert_eq!(next(&scheduled_only), Some(("roof", "2026-11-24", 70_000)));
	assert!(!scheduled_only.empty);
	perform(
		&session,
		Command::PauseBill {
			bill_id: "roof".to_owned(),
		},
	);
	let nothing = bills_card(&session);
	assert_eq!(
		(nothing.left_to_pay, nothing.missed_count, next(&nothing)),
		(exactly(0), 0, None)
	);
}

// ---- files at other schemas ----

/// Puts back what migration 8, migration 9 or both changed.
fn without(document: &Path, versions: &[i64]) {
	let conn = rusqlite::Connection::open(document).unwrap();
	for version in versions {
		conn.execute_batch(match version {
			8 => {
				"ALTER TABLE bills DROP COLUMN image;
				ALTER TABLE bills DROP COLUMN filed_as;
				DELETE FROM schema_migrations WHERE version = 8;"
			}
			9 => {
				"DROP TABLE report_cards;
				DELETE FROM schema_migrations WHERE version = 9;"
			}
			other => panic!("no way back from {other}"),
		})
		.unwrap();
	}
}

fn versions(document: &Path) -> Vec<i64> {
	let conn =
		rusqlite::Connection::open_with_flags(document, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
			.unwrap();
	let mut statement = conn
		.prepare("SELECT version FROM schema_migrations ORDER BY version")
		.unwrap();
	statement
		.query_map([], |row| row.get(0))
		.unwrap()
		.collect::<Result<_, _>>()
		.unwrap()
}

#[test]
fn a_file_missing_the_bills_or_the_cards_version_opens_with_everything_else_and_can_be_edited() {
	let scratch = Scratch::new("schemas");
	let household = Household::new(scratch.join("budget"));
	let session = &household.session;
	bill(
		session,
		"rent",
		CHECKING,
		-90_000,
		repeating("2026-11-28", BillFrequency::Monthly),
	);
	perform(
		session,
		Command::FileBill {
			bill_id: "rent".to_owned(),
			filing: BillFiling::Scheduled,
		},
	);
	perform(
		session,
		Command::CreateGoal {
			name: "Canoe".to_owned(),
			target: 120_000,
			target_date: None,
			icon: None,
			color: None,
		},
	);
	arrange(session);
	let current = scratch.join("Current.veritas");
	save(session, &current);
	session.close().unwrap();
	let whole = on_disk(&household.folder);
	assert!(!whole.report_cards.is_empty());

	for missing in [&[9][..], &[8], &[8, 9]] {
		let document = scratch.join(&format!("without-{missing:?}.veritas"));
		std::fs::copy(&current, &document).unwrap();
		without(&document, missing);
		let before = versions(&document);
		assert!(missing.iter().all(|version| !before.contains(version)));

		let folder = scratch.join(&format!("copy-{missing:?}"));
		let opened = load(&document, &folder);
		let mut expected = whole.clone();
		if missing.contains(&9) {
			expected.report_cards.clear();
		}
		if missing.contains(&8) {
			for meta in expected.schedule_meta.values_mut() {
				meta.filed_as = None;
			}
		}
		assert_eq!(on_disk(&folder), expected, "missing {missing:?}");
		let pages = dashboards(&opened);
		assert_eq!(
			all(&pages).any(|card| card.id == "veritas-bills"),
			missing.contains(&9),
			"a removed card is back only where its version is missing"
		);

		perform(
			&opened,
			Command::FileBill {
				bill_id: "rent".to_owned(),
				filing: BillFiling::Scheduled,
			},
		);
		perform(
			&opened,
			Command::SetWidgetConfig {
				widget_id: "veritas-net-profit".to_owned(),
				config: covering(CardPeriod::ThisYear),
			},
		);
		let edited = dashboards(&opened);
		save(&opened, &document);
		opened.close().unwrap();
		assert_eq!(versions(&document), versions(&current));
		let again = scratch.join(&format!("again-{missing:?}"));
		assert_eq!(dashboards(&load(&document, &again)), edited);
		assert_eq!(
			on_disk(&again).schedule_meta,
			whole.schedule_meta,
			"filed again, and saved"
		);
	}
}
