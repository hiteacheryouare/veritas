//! Veritas's own dashboard cards (docs/finance/report-cards.md): their
//! figures as the app shows them, and the line that says what an envelope's
//! transfers would become (RC-4).

use std::sync::Arc;

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, GoalStatus, LiveRows, Money,
	ReportCard, ReportCardKind,
};
use veritas_reports::{self as reports, Classification, Period};
use veritas_rules::{LinkedRows, behind_on_payments};
use veritas_session::goals::GoalPace as CorePace;

use crate::blocking::{CancelToken as CancelHandle, run};
use crate::budget::{civil_date, year_month};
use crate::goals::GoalSummary;
use crate::money::CategoryKind;
use crate::session::Session;
use crate::{BillCard, BillFigure, FfiError, Month};

/// RC-1.2. `Year` is the fiscal year that ends in `year`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CardPeriod {
	ThisMonth,
	Month { month: Month },
	LastMonths { count: u32 },
	ThisYear,
	Year { year: i32 },
}

impl TryFrom<CardPeriod> for reports::CardPeriod {
	type Error = CoreError;

	fn try_from(period: CardPeriod) -> Result<Self, CoreError> {
		Ok(match period {
			CardPeriod::ThisMonth => reports::CardPeriod::ThisMonth,
			CardPeriod::Month { month } => reports::CardPeriod::Month(year_month(month)?),
			CardPeriod::LastMonths { count }
				if (1..=reports::MOST_LAST_MONTHS).contains(&count) =>
			{
				reports::CardPeriod::LastMonths(count)
			}
			CardPeriod::LastMonths { .. } => {
				return Err(CoreError::Invalid(format!(
					"A card can cover 1 to {} months, so pick a number in that range.",
					reports::MOST_LAST_MONTHS
				)));
			}
			CardPeriod::ThisYear => reports::CardPeriod::ThisYear,
			CardPeriod::Year { year } => reports::CardPeriod::Year(year),
		})
	}
}

impl From<reports::CardPeriod> for CardPeriod {
	fn from(period: reports::CardPeriod) -> Self {
		match period {
			reports::CardPeriod::ThisMonth => CardPeriod::ThisMonth,
			reports::CardPeriod::Month(month) => CardPeriod::Month {
				month: month.into(),
			},
			reports::CardPeriod::LastMonths(count) => CardPeriod::LastMonths { count },
			reports::CardPeriod::ThisYear => CardPeriod::ThisYear,
			reports::CardPeriod::Year(year) => CardPeriod::Year { year },
		}
	}
}

/// `count` is the transactions behind the amount. With none, the figure
/// opens nothing (RC-1.6).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct CardFigure {
	pub amount: i64,
	pub count: u64,
}

/// RC-1.3: the leading figure less the same figure over `first` to `last`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardChange {
	pub amount: i64,
	pub before: CardFigure,
	pub first: String,
	pub last: String,
}

/// The dates the card covers, both days included.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardDates {
	pub first: String,
	pub last: String,
	/// The dates it is compared with, `nil` when the budget's history starts
	/// after they do (RC-1.4).
	pub compared_first: Option<String>,
	pub compared_last: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardAccount {
	pub account_id: String,
	pub name: String,
	/// The account was deleted, and its rows still count (RC-6.1).
	pub deleted: bool,
	pub figure: CardFigure,
}

/// Money under one envelope. `categoryId` is `nil` when it has none, and
/// `openGoal` means its kind can't change (RC-4.1).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardEnvelope {
	pub category_id: Option<String>,
	pub name: Option<String>,
	pub open_goal: bool,
	pub figure: CardFigure,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardLoan {
	pub account_id: String,
	pub name: String,
	/// The account was deleted, and its rows still count (RC-6.1).
	pub deleted: bool,
	pub paid: CardFigure,
	/// The rest of a split payment, in Spending: interest, fees or escrow, and
	/// nothing says which (RC-6.3). `nil` unless the payment was split.
	pub same_payment: Option<CardFigure>,
	/// RC-6.6: a charge was entered in the loan's own account in these dates.
	pub charged_in_account: bool,
	/// v87, INT-10.8: interest added to this loan in these dates.
	pub added_interest: CardFigure,
}

/// RC-6.4.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardUncounted {
	pub account_id: String,
	pub account_name: String,
	/// The account was deleted, and its rows still count (RC-6.1).
	pub account_deleted: bool,
	pub envelope: CardEnvelope,
}

/// RC-2 and RC-3. `total` is the four parts added together. The lists are
/// largest first; `unsorted` is already in `spending`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MoneyWentCard {
	pub dates: CardDates,
	pub change: Option<CardChange>,
	pub total: CardFigure,
	pub spending: CardFigure,
	pub debt_paydown: CardFigure,
	pub savings: CardFigure,
	pub unreviewed_out: CardFigure,
	pub unreviewed_in: CardFigure,
	pub unsorted: CardFigure,
	pub unsorted_envelopes: Vec<CardEnvelope>,
	pub on_budget_loans: Vec<CardAccount>,
	pub spending_by_envelope: Vec<CardEnvelope>,
	pub debt_by_account: Vec<CardAccount>,
	pub savings_by_envelope: Vec<CardEnvelope>,
	/// Outside the total (RC-3.3), by the account that received the money.
	pub budget_moves: Vec<CardAccount>,
	/// RC-2.8.
	pub empty: bool,
	pub no_transactions: bool,
}

/// RC-7. `change` is on `netProfit`.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct NetProfitCard {
	pub dates: CardDates,
	pub change: Option<CardChange>,
	pub net_profit: CardFigure,
	pub income: CardFigure,
	pub expenses: CardFigure,
	pub unsorted: CardFigure,
	pub unsorted_envelopes: Vec<CardEnvelope>,
	pub empty: bool,
	pub no_transactions: bool,
}

/// RC-6. `accounts` holds every loan; a card lists `accountsShown` of them
/// and `rest` for the others, which is `nil` when they all fit.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct DebtPaydownCard {
	pub dates: CardDates,
	pub change: Option<CardChange>,
	pub paydown: CardFigure,
	pub accounts: Vec<CardLoan>,
	pub accounts_shown: u32,
	pub rest: Option<CardFigure>,
	pub owed: i64,
	/// Against the end of the day before the dates begin.
	pub owed_change: Option<i64>,
	/// v87, INT-10.8: interest added to loans in these dates, beside `paydown`
	/// and never part of it.
	pub added_interest: CardFigure,
	/// v87, INT-10.2: about how much interest is unpaid on the loans behind on
	/// payments, on the last of these dates.
	pub unpaid_interest: Option<i64>,
	pub on_budget_loans: Vec<CardAccount>,
	pub uncounted: Vec<CardUncounted>,
	pub misfiled: Vec<CardEnvelope>,
	pub empty: bool,
}

/// RC-8, BL-6's figures as the Bills page has them.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillsMonthCard {
	/// `YYYY-MM`.
	pub month: String,
	pub through: String,
	pub left_to_pay: BillFigure,
	pub paid: i64,
	pub missed_count: u32,
	/// The next unpaid occurrence out. Its `amount` is what `date` alone
	/// comes to, not the Bills page's sum of every missed and due date.
	pub next: Option<BillCard>,
	pub empty: bool,
}

/// RC-9.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct GoalsProgressCard {
	pub goals: Vec<GoalSummary>,
	pub added_this_month: i64,
	/// The goals with a date and enough history to judge (RC-9.2), and how many
	/// of them get there in time.
	pub dated: u32,
	pub on_track: u32,
}

/// One of a card's own lines, for the transactions behind it. Income,
/// Expenses, Debt paydown and Savings open as `ReportDrill.netProfit` over
/// the card's dates.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CardLine {
	Total,
	/// v87. Expenses without interest added to loans (INT-10.8).
	Spending,
	UnreviewedOut,
	UnreviewedIn,
	/// Every unsorted envelope, or one.
	Unsorted {
		category_id: Option<String>,
	},
	OnBudgetLoan {
		account_id: String,
	},
	BudgetMoves {
		account_id: String,
	},
	DebtTo {
		account_id: String,
	},
	DebtToOthers,
	SamePayment {
		account_id: String,
	},
	/// v87. Every loan's, or one's.
	AddedInterest {
		account_id: Option<String>,
	},
	Uncounted {
		account_id: String,
		category_id: Option<String>,
	},
	Misfiled {
		category_id: String,
	},
}

impl From<&CardLine> for reports::CardLine {
	fn from(line: &CardLine) -> Self {
		let account = |id: &String| AccountId::new(id.as_str());
		let category = |id: &String| CategoryId::new(id.as_str());
		match line {
			CardLine::Total => reports::CardLine::Total,
			CardLine::Spending => reports::CardLine::Spending,
			CardLine::UnreviewedOut => reports::CardLine::UnreviewedOut,
			CardLine::UnreviewedIn => reports::CardLine::UnreviewedIn,
			CardLine::Unsorted { category_id } => {
				reports::CardLine::Unsorted(category_id.as_ref().map(category))
			}
			CardLine::OnBudgetLoan { account_id } => {
				reports::CardLine::OnBudgetLoan(account(account_id))
			}
			CardLine::BudgetMoves { account_id } => {
				reports::CardLine::BudgetMoves(account(account_id))
			}
			CardLine::DebtTo { account_id } => reports::CardLine::DebtTo(account(account_id)),
			CardLine::DebtToOthers => reports::CardLine::DebtToOthers,
			CardLine::SamePayment { account_id } => {
				reports::CardLine::SamePayment(account(account_id))
			}
			CardLine::AddedInterest { account_id } => {
				reports::CardLine::AddedInterest(account_id.as_ref().map(account))
			}
			CardLine::Uncounted {
				account_id,
				category_id,
			} => reports::CardLine::Uncounted {
				account: account(account_id),
				category: category_id.as_ref().map(category),
			},
			CardLine::Misfiled { category_id } => {
				reports::CardLine::Misfiled(category(category_id))
			}
		}
	}
}

/// What one envelope's transfers count as, and what else is in it, for the
/// question RC-4 asks.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EnvelopeSorting {
	pub name: String,
	/// The kind it counts as now.
	pub kind: CategoryKind,
	/// RC-4.1: it stays spending, so there is nothing to ask.
	pub open_goal: bool,
	/// RC-4.4: everything it paid was a loan, so debt paydown leads.
	pub pays_only_loans: bool,
	/// RC-4.3: transactions that aren't transfers and stay spending.
	pub purchases: u64,
}

pub(crate) struct OwnCardInputs<'a> {
	pub budget: &'a BudgetData,
	pub sheet: &'a veritas_engine::EnvelopeSheet,
	pub classification: &'a Classification,
	pub live: &'a LiveRows<'a>,
	pub today: CivilDate,
	pub year_start: u32,
}

pub(crate) enum OwnCard {
	MoneyWent(MoneyWentCard),
	NetProfit(NetProfitCard),
	DebtPaydown(DebtPaydownCard),
	Bills(BillsMonthCard),
	Goals(GoalsProgressCard),
}

pub(crate) fn period_of(card: &ReportCard) -> Option<reports::CardPeriod> {
	card.kind.has_period().then(|| {
		card.period
			.as_deref()
			.and_then(reports::CardPeriod::from_stored)
			.unwrap_or_default()
	})
}

fn line(line: &reports::Line) -> CardFigure {
	CardFigure {
		amount: line.total.minor(),
		count: line.rows.len() as u64,
	}
}

fn section(section: &reports::Section) -> CardFigure {
	CardFigure {
		amount: section.total.minor(),
		count: section.rows.len() as u64,
	}
}

fn account_name(budget: &BudgetData, id: &AccountId) -> String {
	budget
		.accounts
		.get(id)
		.map(|account| account.name.clone())
		.unwrap_or_default()
}

fn is_deleted(budget: &BudgetData, id: &AccountId) -> bool {
	budget
		.accounts
		.get(id)
		.is_none_or(|account| account.tombstone)
}

fn accounts(budget: &BudgetData, lines: &[reports::AccountLine]) -> Vec<CardAccount> {
	lines
		.iter()
		.map(|found| CardAccount {
			account_id: found.account.to_string(),
			name: account_name(budget, &found.account),
			deleted: is_deleted(budget, &found.account),
			figure: line(&found.line),
		})
		.collect()
}

fn category_name(budget: &BudgetData, id: Option<&CategoryId>) -> Option<String> {
	id.and_then(|id| budget.categories.get(id))
		.map(|category| category.name.clone())
}

fn envelope(budget: &BudgetData, found: &reports::EnvelopeLine) -> CardEnvelope {
	CardEnvelope {
		category_id: found.category.as_ref().map(ToString::to_string),
		name: category_name(budget, found.category.as_ref()),
		open_goal: found.open_goal,
		figure: line(&found.line),
	}
}

fn envelopes(budget: &BudgetData, lines: &[reports::EnvelopeLine]) -> Vec<CardEnvelope> {
	lines.iter().map(|found| envelope(budget, found)).collect()
}

fn categories(budget: &BudgetData, lines: &[reports::CategoryLine]) -> Vec<CardEnvelope> {
	lines
		.iter()
		.map(|found| CardEnvelope {
			category_id: found.category.as_ref().map(ToString::to_string),
			name: category_name(budget, found.category.as_ref()),
			open_goal: found
				.category
				.as_ref()
				.is_some_and(|category| reports::has_open_goal(budget, category)),
			figure: CardFigure {
				amount: found.total.minor(),
				count: found.rows.len() as u64,
			},
		})
		.collect()
}

fn change(
	now: Money,
	before: Option<(Period, CardFigure)>,
) -> Result<Option<CardChange>, CoreError> {
	before
		.map(|(period, before)| {
			Ok(CardChange {
				amount: now.checked_sub(Money::from_minor(before.amount))?.minor(),
				before,
				first: period.first().to_string(),
				last: period.last().to_string(),
			})
		})
		.transpose()
}

fn money_went(
	inputs: &OwnCardInputs,
	dates: reports::CardDates,
) -> Result<MoneyWentCard, CoreError> {
	let (budget, classification) = (inputs.budget, inputs.classification);
	let compared = dates.comparison(classification);
	let card = reports::money_went(budget, classification, dates.shown)?;
	let before = compared
		.map(|period| {
			reports::money_went(budget, classification, period)
				.map(|card| (period, line(&card.total)))
		})
		.transpose()?;
	Ok(MoneyWentCard {
		dates: shown(dates, compared),
		change: change(card.total.total, before)?,
		total: line(&card.total),
		spending: line(&card.spent),
		debt_paydown: section(&card.net_profit.debt_paydown),
		savings: section(&card.net_profit.savings),
		unreviewed_out: line(&card.unreviewed_out),
		unreviewed_in: line(&card.unreviewed_in),
		unsorted: line(&card.unsorted_out),
		unsorted_envelopes: envelopes(budget, &card.unsorted),
		on_budget_loans: accounts(budget, &card.on_budget_loans),
		spending_by_envelope: categories(budget, &card.spending),
		debt_by_account: accounts(budget, &card.debt_by_account),
		savings_by_envelope: categories(budget, &card.savings),
		budget_moves: accounts(budget, &card.budget_moves),
		empty: card.total.rows.is_empty()
			&& card.unreviewed_in.rows.is_empty()
			&& card.on_budget_loans.is_empty(),
		no_transactions: classification.rows().is_empty(),
	})
}

fn net_profit(
	inputs: &OwnCardInputs,
	dates: reports::CardDates,
) -> Result<NetProfitCard, CoreError> {
	let (budget, classification) = (inputs.budget, inputs.classification);
	let compared = dates.comparison(classification);
	let report = reports::net_profit(budget, classification, dates.shown)?;
	let before = compared
		.map(|period| {
			reports::net_profit(budget, classification, period)
				.map(|report| (period, line(&report.net_profit)))
		})
		.transpose()?;
	let (unsorted, all) = reports::unsorted_line(budget, classification, dates.shown)?;
	Ok(NetProfitCard {
		dates: shown(dates, compared),
		change: change(report.net_profit.total, before)?,
		net_profit: line(&report.net_profit),
		income: section(&report.income),
		expenses: section(&report.expenses),
		unsorted: line(&all),
		unsorted_envelopes: envelopes(budget, &unsorted),
		empty: report.income.rows.is_empty() && report.expenses.rows.is_empty(),
		no_transactions: classification.rows().is_empty(),
	})
}

fn debt_paydown(
	inputs: &OwnCardInputs,
	dates: reports::CardDates,
) -> Result<DebtPaydownCard, CoreError> {
	let (budget, classification) = (inputs.budget, inputs.classification);
	let compared = dates.comparison(classification);
	let card = reports::debt_paydown(budget, classification, dates.shown, dates.day_before()?)?;
	let before = compared
		.map(|period| {
			let report = reports::net_profit(budget, classification, period)?;
			Ok::<_, CoreError>((period, section(&report.debt_paydown)))
		})
		.transpose()?;
	let unpaid = behind_on_payments(budget, dates.shown.last(), inputs.today)?;
	Ok(DebtPaydownCard {
		added_interest: line(&card.added_interest),
		unpaid_interest: (!unpaid.is_empty())
			.then(|| Money::checked_sum(unpaid.values().copied()).map(Money::minor))
			.transpose()?,
		dates: shown(dates, compared),
		change: change(card.paydown.total, before)?,
		paydown: line(&card.paydown),
		empty: !card.has_loans
			&& card.owed_before.is_none()
			&& card.paydown.rows.is_empty()
			&& card.uncounted.is_empty()
			&& card.misfiled.is_empty()
			&& card.on_budget_loans.is_empty(),
		accounts: card
			.accounts
			.iter()
			.map(|loan| CardLoan {
				account_id: loan.account.to_string(),
				name: account_name(budget, &loan.account),
				deleted: is_deleted(budget, &loan.account),
				paid: line(&loan.paid),
				same_payment: loan.same_payment.as_ref().map(line),
				charged_in_account: loan.charged_in_account,
				added_interest: line(&loan.added_interest),
			})
			.collect(),
		accounts_shown: reports::CARD_ACCOUNTS as u32,
		rest: card.rest.as_ref().map(line),
		owed: card.owed.minor(),
		owed_change: card
			.owed_before
			.map(|before| card.owed.checked_sub(before))
			.transpose()?
			.map(Money::minor),
		on_budget_loans: accounts(budget, &card.on_budget_loans),
		uncounted: card
			.uncounted
			.iter()
			.map(|payment| CardUncounted {
				account_id: payment.account.to_string(),
				account_name: account_name(budget, &payment.account),
				account_deleted: is_deleted(budget, &payment.account),
				envelope: envelope(budget, &payment.envelope),
			})
			.collect(),
		misfiled: envelopes(budget, &card.misfiled),
	})
}

fn shown(dates: reports::CardDates, compared: Option<Period>) -> CardDates {
	CardDates {
		first: dates.shown.first().to_string(),
		last: dates.shown.last().to_string(),
		compared_first: compared.map(|period| period.first().to_string()),
		compared_last: compared.map(|period| period.last().to_string()),
	}
}

pub(crate) fn bills(live: &LiveRows, today: CivilDate) -> Result<BillsMonthCard, CoreError> {
	let budget = live.budget();
	let crate::bills_page::Pages {
		bills: page,
		automations,
	} = crate::bills_page::pages(budget, &LinkedRows::among(live), today)?;
	let outgoing = || {
		page.needs_you
			.iter()
			.chain(&page.coming_up)
			.chain(&automations.needs_you)
			.chain(&automations.coming_up)
			.filter(|card| card.flow == crate::BillFlow::Out)
			.filter(|card| card.wait != Some(crate::BillWait::PaidOff))
	};
	let missed_count = outgoing()
		.map(|card| card.missed_count)
		.try_fold(0u32, u32::checked_add)
		.ok_or(CoreError::Overflow)?;
	let next = outgoing()
		.min_by(|a, b| a.date.cmp(&b.date))
		.map(|card| BillCard {
			amount: card.date_left.unwrap_or(crate::BillFigure {
				no_amount_count: 1,
				..crate::BillFigure::default()
			}),
			..card.clone()
		});
	let mut undated = page.undated.iter().chain(&automations.undated);
	Ok(BillsMonthCard {
		empty: next.is_none()
			&& !undated.any(|bill| bill.flow == crate::BillFlow::Out)
			&& page.paid_scheduled.count == 0
			&& !page
				.paid_cards
				.iter()
				.any(|card| card.flow == crate::BillFlow::Out),
		month: page.month,
		through: page.through,
		left_to_pay: page.left_to_pay,
		paid: page.paid,
		missed_count,
		next,
	})
}

fn goals(inputs: &OwnCardInputs) -> Result<GoalsProgressCard, CoreError> {
	let month = inputs.today.year_month();
	let open: Vec<_> =
		veritas_session::goals::goals(inputs.budget, inputs.sheet, inputs.classification)?
			.into_iter()
			.filter(|view| view.goal.status != GoalStatus::Closed)
			.collect();
	let added = Money::checked_sum(open.iter().map(|view| {
		inputs
			.sheet
			.category(month, &view.goal.category)
			.map_or(Money::ZERO, |cell| cell.budgeted)
	}))?;
	let paces = || {
		open.iter()
			.filter_map(|view| view.pace.as_ref())
			.filter(|pace| !matches!(pace, CorePace::NoHistory { .. }))
	};
	Ok(GoalsProgressCard {
		added_this_month: added.minor(),
		dated: paces().count() as u32,
		on_track: paces()
			.filter(|pace| matches!(pace, CorePace::OnTrack { .. }))
			.count() as u32,
		goals: open.into_iter().map(crate::goals::summary).collect(),
	})
}

pub(crate) fn own_card(inputs: &OwnCardInputs, card: &ReportCard) -> Result<OwnCard, CoreError> {
	let dates = || {
		period_of(card)
			.unwrap_or_default()
			.resolve(inputs.today, inputs.year_start)
	};
	Ok(match card.kind {
		ReportCardKind::MoneyWent => OwnCard::MoneyWent(money_went(inputs, dates()?)?),
		ReportCardKind::NetProfit => OwnCard::NetProfit(net_profit(inputs, dates()?)?),
		ReportCardKind::DebtPaydown => OwnCard::DebtPaydown(debt_paydown(inputs, dates()?)?),
		ReportCardKind::Bills => OwnCard::Bills(bills(inputs.live, inputs.today)?),
		ReportCardKind::Goals => OwnCard::Goals(goals(inputs)?),
	})
}

#[uniffi::export]
impl Session {
	/// v80, RC-4: what to ask about an envelope whose transfers may not be
	/// spending. `kindChangePreview` counts what each answer changes.
	pub async fn envelope_sorting(
		&self,
		category_id: String,
		cancel: Arc<CancelHandle>,
	) -> Result<EnvelopeSorting, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			core.report(cancel, |budget, classification| {
				let id = CategoryId::new(category_id.as_str());
				let category = budget
					.categories
					.get(&id)
					.filter(|category| !category.tombstone)
					.ok_or_else(|| CoreError::NotFound {
						entity: "category",
						id: category_id.clone(),
					})?;
				Ok(EnvelopeSorting {
					name: category.name.clone(),
					kind: budget.effective_category_kind(&id).0.into(),
					open_goal: reports::has_open_goal(budget, &id),
					pays_only_loans: reports::pays_only_loans(budget, classification, &id)?,
					purchases: reports::purchases_in(classification, &id) as u64,
				})
			})
		})
		.await
	}

	/// v80, RC-1.2 to RC-1.4: the dates `period` covers as of `today` and the
	/// ones it is compared with, for the line under the editor's period.
	pub async fn card_dates(
		&self,
		period: CardPeriod,
		today: String,
		fiscal_year_start: u32,
		cancel: Arc<CancelHandle>,
	) -> Result<CardDates, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			let today = civil_date(&today)?;
			core.report(cancel, |_, classification| {
				let dates =
					reports::CardPeriod::try_from(period)?.resolve(today, fiscal_year_start)?;
				Ok(shown(dates, dates.comparison(classification)))
			})
		})
		.await
	}
}
