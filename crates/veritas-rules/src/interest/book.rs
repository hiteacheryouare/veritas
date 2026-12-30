use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, AccountInterest, AccountRate, BudgetData, CategoryId, CivilDate, CoreError,
	HeldDays, InterestPeriod, LoanMethod, Money, PayeeId, PeriodStatus, Posting, SpanReason,
	SplitRole, Transaction, TransactionId, UnpaidFigure, UnpaidFigureId, day_after, day_before,
	days_between, interest_day_from,
};

use super::{
	Before, Line, LoanInterest, LoanPayment, SavingsInterest, Tile, TileState, Unpaid,
	is_adjustment, month_rated_on,
};
use crate::bills_page::live;
use crate::linked::LinkedRows;
use crate::split::{less, loan_interest, transfer_to};

/// Every open account whose interest is tracked, read once for a page or a
/// command. It borrows the budget, so the budget can't change while one is in
/// use.
pub struct InterestBook<'a> {
	budget: &'a BudgetData,
	today: CivilDate,
	savings: BTreeMap<&'a AccountId, SavingsInterest<'a>>,
	loans: BTreeMap<&'a AccountId, LoanInterest>,
	/// The live rows of each tracked account, in id order.
	rows: BTreeMap<&'a AccountId, Vec<&'a Transaction>>,
}

/// One period's interest as a row would hold it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Entry {
	pub account: AccountId,
	pub loan: bool,
	pub start: CivilDate,
	pub end: CivilDate,
	/// Above 0 for savings, below 0 for a loan.
	pub amount: Money,
	pub state: TileState,
	pub rates: Vec<RateStretch>,
	/// Days of it before the account has any rate (INT-2.4).
	pub unrated: Option<(CivilDate, CivilDate)>,
	/// A row that may already be this interest (INT-6.8).
	pub maybe: Option<TransactionId>,
	/// The day the account was reconciled, when that is past its end (INT-6.5).
	pub reconciled: Option<CivilDate>,
	pub holds: Option<HeldDays>,
	/// The unpaid interest a person typed that it is, instead of a period's
	/// (INT-11.1).
	pub unpaid: Option<UnpaidFigureId>,
	/// How much of it later payments may have paid, above 0, while it waits
	/// (INT-4.1h).
	pub may_be_paid: Option<Money>,
}

impl Entry {
	/// Whether it asks something other than how much it is.
	pub fn asks(&self) -> bool {
		self.maybe.is_some() || self.reconciled.is_some()
	}

	/// Whether Add All leaves it to the person: it asks something, or a payment
	/// may have paid some of it.
	pub fn is_answered_alone(&self) -> bool {
		self.asks() || self.may_be_paid.is_some()
	}

	/// Whether it is the entry of a period or of a figure.
	pub fn is_of(&self, unpaid: Option<&UnpaidFigureId>, end: CivilDate) -> bool {
		self.unpaid.as_ref() == unpaid && self.end == end
	}

	/// The record of what became of a period.
	pub fn record(
		&self,
		status: PeriodStatus,
		transaction: Option<TransactionId>,
		computed: Option<Money>,
	) -> InterestPeriod {
		InterestPeriod {
			account: self.account.clone(),
			start: self.start,
			end: self.end,
			status,
			transaction,
			computed,
			holds: self.holds,
		}
	}
}

/// A rate as the person typed it, for some days of a period.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RateStretch {
	pub rate: AccountRate,
	pub start: CivilDate,
	pub end: CivilDate,
}

/// A rate and the first and last day it was used for.
type Rated<'a> = (Option<&'a AccountRate>, CivilDate, CivilDate);

/// A booked estimate that would come to something else now (INT-6.6).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Revised {
	pub of: Answered,
	pub row: TransactionId,
	pub start: CivilDate,
	pub end: CivilDate,
	pub recorded: Money,
	pub now: Money,
	/// The days `now` is for.
	pub holds: Option<HeldDays>,
}

/// The record a booked estimate was added with.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Answered {
	Period(InterestPeriod),
	Unpaid(UnpaidFigure),
}

impl Revised {
	pub fn unpaid(&self) -> Option<&UnpaidFigureId> {
		match &self.of {
			Answered::Period(_) => None,
			Answered::Unpaid(figure) => Some(&figure.id),
		}
	}
}

/// What we ask about a loan, once each (INT-4.1c, INT-4.1f).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LoanQuestion {
	/// No payment for 90 days. `None` when it never had one.
	StillPaying { last_paid: Option<CivilDate> },
	/// A payment came while it isn't being paid.
	PayingAgain {
		payment: Option<TransactionId>,
		date: CivilDate,
		amount: Money,
	},
}

/// How long a loan goes without a payment before we ask.
const QUIET_DAYS: i64 = 90;
/// How long before its principal alone would mislead (INT-10.2).
const BEHIND_DAYS: i64 = 45;

/// A payment whose interest is partly for days the balance already took
/// (INT-4.1a).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Overlap {
	pub payment: Option<TransactionId>,
	pub date: CivilDate,
	pub interest: Money,
	/// What built since the balance stopped taking it.
	pub built: Money,
	/// The rest of its interest, which the balance already took.
	pub counted_twice: Money,
}

/// The person's own day when they last reconciled the account.
fn reconciled_on(budget: &BudgetData, account: &AccountId) -> Option<CivilDate> {
	let account = budget.accounts.get(account)?;
	let at: i64 = account.last_reconciled.as_deref()?.trim().parse().ok()?;
	budget.local_time.day_of(at)
}

impl<'a> InterestBook<'a> {
	pub fn new(linked: &LinkedRows<'a>, today: CivilDate) -> Result<Self, CoreError> {
		let (book, mut failed) = Self::read(linked, today, |_| true);
		failed.pop_first().map_or(Ok(book), |(_, error)| Err(error))
	}

	/// The same for one account, which another account's amounts can't stop.
	pub fn of_account(
		linked: &LinkedRows<'a>,
		today: CivilDate,
		account: &AccountId,
	) -> Result<Self, CoreError> {
		let (book, mut failed) = Self::read(linked, today, |found| found == account);
		failed.pop_first().map_or(Ok(book), |(_, error)| Err(error))
	}

	/// Works an account's interest out as if the rows a save takes out to work
	/// them out again still came to what they did (INT-4.1h).
	pub fn as_before(mut self, account: &AccountId, before: Before) -> Self {
		if let Some(loan) = self.loans.get_mut(account) {
			loan.before = before;
		}
		self
	}

	/// The accounts of `wanted` that can be worked out, and why each of the
	/// others can't.
	pub fn read(
		linked: &LinkedRows<'a>,
		today: CivilDate,
		wanted: impl Fn(&AccountId) -> bool,
	) -> (Self, BTreeMap<&'a AccountId, CoreError>) {
		let budget = linked.budget();
		let tracked: Vec<_> = budget
			.account_interest
			.values()
			.filter(|settings| settings.active && wanted(&settings.account))
			.filter(|settings| {
				let account = budget.accounts.get(&settings.account);
				account.is_some_and(|account| !account.closed && !account.tombstone)
			})
			.collect();
		let mut book = InterestBook {
			budget,
			today,
			savings: BTreeMap::new(),
			loans: BTreeMap::new(),
			rows: BTreeMap::new(),
		};
		let mut failed = BTreeMap::new();
		if tracked.is_empty() {
			return (book, failed);
		}
		let accounts = tracked.iter().map(|settings| &settings.account).collect();
		book.rows = linked.rows_of(&accounts);
		for settings in tracked {
			if let Err(error) = book.track(linked, settings) {
				failed.insert(&settings.account, error);
			}
		}
		(book, failed)
	}

	fn track(
		&mut self,
		linked: &LinkedRows<'a>,
		settings: &'a AccountInterest,
	) -> Result<(), CoreError> {
		let account = &settings.account;
		if settings.is_loan() {
			if let Some(loan) = loan_interest(self.budget, linked, account, self.today, None)? {
				self.loans.insert(account, loan);
			}
			return Ok(());
		}
		let rows = self.rows.get(account).cloned().unwrap_or_default();
		if let Some(savings) = SavingsInterest::of(self.budget, settings, rows)? {
			self.savings.insert(account, savings);
		}
		Ok(())
	}

	pub fn budget(&self) -> &'a BudgetData {
		self.budget
	}

	/// The tracked accounts, open ones only.
	pub fn accounts(&self) -> impl Iterator<Item = &'a AccountId> {
		self.savings.keys().chain(self.loans.keys()).copied()
	}

	pub fn tracks(&self, account: &AccountId) -> bool {
		self.savings.contains_key(account) || self.loans.contains_key(account)
	}

	/// What to ask about a loan now. `coming` says a bill that pays it has a
	/// date after today.
	pub fn question(
		&self,
		account: &AccountId,
		coming: bool,
	) -> Result<Option<LoanQuestion>, CoreError> {
		let Some(loan) = self.loans.get(account) else {
			return Ok(None);
		};
		let today = self.today;
		if let Some(span) = loan.span_on(today) {
			let asks = span.reason == SpanReason::NotPaying && !span.asked_paying;
			let inside = |paid: &&LoanPayment| {
				asks && paid.on <= today && span.covers(paid.on) && paid.principal > Money::ZERO
			};
			let mut first: Option<&LoanPayment> = None;
			for paid in loan.payments.iter().filter(inside) {
				let sooner = first.is_none_or(|first| paid.on < first.on);
				if sooner && !loan.pays_off(paid.on)? {
					first = Some(paid);
				}
			}
			return Ok(first.map(|paid| LoanQuestion::PayingAgain {
				payment: paid.row.clone(),
				date: paid.on,
				amount: paid.total,
			}));
		}
		let last_paid = loan.last_paid(today);
		let last = last_paid.map_or(loan.accrue_from, |on| on.max(loan.accrue_from));
		let asked = self
			.budget
			.account_interest
			.get(account)
			.and_then(|settings| settings.unpaid_asked_on)
			.is_some_and(|asked| asked >= last);
		if coming
			|| asked || days_between(last, today) < QUIET_DAYS
			|| loan.rates.on(today).unwrap_or(0) == 0
			|| loan.owed(today)? == Money::ZERO
		{
			return Ok(None);
		}
		Ok(Some(LoanQuestion::StillPaying { last_paid }))
	}

	/// The payment that already has interest for the days before `until`.
	pub fn overlap(
		&self,
		account: &AccountId,
		until: CivilDate,
	) -> Result<Option<Overlap>, CoreError> {
		let Some(loan) = self.loans.get(account) else {
			return Ok(None);
		};
		Ok(loan.overlapping(until)?.map(|(paid, built)| Overlap {
			payment: paid.row.clone(),
			date: paid.on,
			interest: paid.interest,
			built,
			counted_twice: less(paid.interest, built),
		}))
	}

	/// What a loan's payments haven't covered, at the end of the day before
	/// `on` (INT-4.3).
	pub fn unpaid(&self, loan: &AccountId, on: CivilDate) -> Result<Option<Unpaid>, CoreError> {
		self.loans.get(loan).map(|loan| loan.unpaid(on)).transpose()
	}

	/// The loans whose principal alone would mislead on `on`, with about how
	/// much interest is unpaid (INT-10.2). A day after today has today's.
	pub fn behind(&self, on: CivilDate) -> Result<BTreeMap<AccountId, Money>, CoreError> {
		let on = on.min(self.today);
		let mut found = BTreeMap::new();
		for (&account, loan) in &self.loans {
			if on < loan.accrue_from || loan.span_on(on).is_some() {
				continue;
			}
			let unpaid = loan.unpaid(on)?;
			let since = loan.last_paid(on).unwrap_or(loan.accrue_from);
			let behind = unpaid.months >= 2 || days_between(since, on) > BEHIND_DAYS;
			if behind && unpaid.interest > Money::ZERO {
				found.insert(account.clone(), unpaid.interest);
			}
		}
		Ok(found)
	}

	/// Interest added to a loan that nothing has covered yet (INT-4.1e).
	pub fn uncovered(&self, loan: &AccountId, on: CivilDate) -> Result<Money, CoreError> {
		self.loans
			.get(loan)
			.map_or(Ok(Money::ZERO), |loan| loan.uncovered(on))
	}

	/// The first day each period of a loan charged, by its end. One that holds
	/// what a payment left short, or whose figure isn't what the payments give
	/// now, goes back to where interest was last added.
	pub fn charged_from(
		&self,
		loan: &AccountId,
	) -> Result<BTreeMap<CivilDate, CivilDate>, CoreError> {
		let Some(found) = self.loans.get(loan) else {
			return Ok(BTreeMap::new());
		};
		let mut from = BTreeMap::new();
		let mut since = found.accrue_from;
		let tiles = found.tiles(self.today)?.into_iter();
		for tile in tiles.filter(|tile| tile.unpaid.is_none()) {
			let stored = found.periods.iter().find(|period| period.end == tile.end);
			let is_old = stored
				.and_then(|period| period.computed)
				.is_some_and(|figure| figure.minor().saturating_abs() != tile.interest.minor());
			let first = if is_old || tile.short {
				since.min(tile.from)
			} else {
				tile.from
			};
			from.insert(tile.end, first);
			if tile.end >= found.accrue_from {
				since = day_after(tile.end)?;
			}
		}
		Ok(from)
	}

	/// Every period that ended before today and every entry of what a person
	/// typed as unpaid, oldest first.
	pub fn entries(&self, account: &AccountId) -> Result<Vec<Entry>, CoreError> {
		self.entries_as_of(account, self.today)
	}

	fn entries_as_of(
		&self,
		account: &AccountId,
		before: CivilDate,
	) -> Result<Vec<Entry>, CoreError> {
		let tiles = if let Some(savings) = self.savings.get(account) {
			savings.tiles(before)?
		} else if let Some(loan) = self.loans.get(account) {
			loan.tiles(before)?
		} else {
			return Ok(Vec::new());
		};
		tiles
			.into_iter()
			.map(|tile| self.entry(account, tile))
			.collect()
	}

	/// Every period that ends by `through`, which may be after today.
	pub fn entries_through(
		&self,
		account: &AccountId,
		through: CivilDate,
	) -> Result<Vec<Entry>, CoreError> {
		self.entries_as_of(account, day_after(through)?)
	}

	/// Whether the loan's interest is added to its balance on that day.
	pub fn adds_on(&self, loan: &AccountId, on: CivilDate) -> bool {
		self.loans
			.get(loan)
			.is_some_and(|loan| loan.span_on(on).is_some())
	}

	/// The part of a savings period under way when an account closes on
	/// `end` (INT-6.7).
	pub fn closing(&self, account: &AccountId, end: CivilDate) -> Result<Option<Entry>, CoreError> {
		let Some(savings) = self.savings.get(account) else {
			return Ok(None);
		};
		savings
			.through(end)?
			.map(|tile| self.entry(account, tile))
			.transpose()
	}

	/// The entries that wait for the person, oldest first in each account
	/// (INT-6.13). A loan's are booked without asking, so only held ones wait.
	pub fn waiting(&self, account: &AccountId) -> Result<Vec<Entry>, CoreError> {
		let loan = self.loans.contains_key(account);
		Ok(self
			.entries(account)?
			.into_iter()
			.filter(|entry| {
				entry.amount != Money::ZERO
					&& (entry.state == TileState::Held || (entry.state == TileState::Due && !loan))
			})
			.collect())
	}

	/// [`InterestBook::waiting`] in every account.
	pub fn all_waiting(&self) -> Result<Vec<Entry>, CoreError> {
		let mut found = Vec::new();
		for account in self.accounts() {
			found.extend(self.waiting(account)?);
		}
		Ok(found)
	}

	/// The due periods the daily run looks at, oldest first, up to the first
	/// that has to wait. `false` beside one says it can't be booked without
	/// asking.
	pub fn to_book(&self, account: &AccountId) -> Result<Vec<(Entry, bool)>, CoreError> {
		let asks = self
			.savings
			.get(account)
			.is_some_and(|savings| savings.posting == Posting::Ask);
		let mut found = Vec::new();
		if asks {
			return Ok(found);
		}
		for entry in self.entries(account)? {
			if !entry.state.open() || entry.amount == Money::ZERO {
				continue;
			}
			if entry.state == TileState::Held {
				break;
			}
			let books = !entry.asks();
			found.push((entry, books));
			if !books {
				break;
			}
		}
		Ok(found)
	}

	/// Booked estimates that a later change made different, oldest first.
	pub fn revised(&self, account: &AccountId) -> Result<Vec<Revised>, CoreError> {
		let mut found = Vec::new();
		for entry in self.entries(account)? {
			if entry.state != TileState::Booked {
				continue;
			}
			let Some((of, row)) = self.estimate(account, &entry) else {
				continue;
			};
			// What was added before in finer units isn't wrong for that.
			let unit = self.budget.format.smallest_unit();
			let recorded = unit.round(row.amount);
			let apart = entry.amount.minor().abs_diff(recorded.minor());
			// A row holds the days before a typed figure to that much.
			let near = match of {
				Answered::Unpaid(_) => unit.times(1).minor().unsigned_abs(),
				Answered::Period(_) => 0,
			};
			if apart > near {
				found.push(Revised {
					of,
					row: row.id.clone(),
					start: entry.start,
					end: entry.end,
					recorded: row.amount,
					now: entry.amount,
					holds: entry.holds,
				});
			}
		}
		Ok(found)
	}

	/// The record and row of an entry nobody cleared or gave a figure of their
	/// own.
	fn estimate(&self, account: &AccountId, entry: &Entry) -> Option<(Answered, &'a Transaction)> {
		let budget = self.budget;
		if let Some(id) = &entry.unpaid {
			let figure = budget.unpaid_figures.get(&(account.clone(), id.clone()))?;
			let row = budget.unpaid_estimate(figure)?;
			return Some((Answered::Unpaid(figure.clone()), row));
		}
		let mut periods = budget.periods_of(account);
		let period = periods.find(|period| period.end == entry.end)?;
		let row = budget.interest_row(period)?;
		let is_ours = !row.cleared && period.computed == Some(row.amount);
		is_ours.then(|| (Answered::Period(period.clone()), row))
	}

	fn entry(&self, account: &AccountId, tile: Tile) -> Result<Entry, CoreError> {
		let loan = self.loans.contains_key(account);
		let amount = if loan {
			tile.interest.checked_neg()?
		} else {
			tile.interest
		};
		let last_reconciled = reconciled_on(self.budget, account);
		let maybe = tile
			.state
			.open()
			.then(|| self.like(account, tile.end, amount))
			.flatten();
		let used = match tile.unpaid {
			Some(_) => Vec::new(),
			None => self.rates_used(account, tile.start, tile.end)?,
		};
		Ok(Entry {
			account: account.clone(),
			loan,
			start: tile.start,
			end: tile.end,
			amount,
			state: tile.state,
			rates: used
				.iter()
				.filter_map(|(rate, start, end)| {
					Some(RateStretch {
						rate: (*rate)?.clone(),
						start: *start,
						end: *end,
					})
				})
				.collect(),
			unrated: used
				.first()
				.filter(|(rate, ..)| rate.is_none())
				.map(|(_, start, end)| (*start, *end)),
			maybe,
			reconciled: last_reconciled.filter(|on| *on >= tile.end),
			holds: tile.holds,
			unpaid: tile.unpaid,
			may_be_paid: Some(tile.paid)
				.filter(|paid| *paid > self.budget.format.smallest_unit().times(1)),
		})
	}

	/// The rate each of an entry's days used, as they were entered. A monthly
	/// loan's month has the one it began with (INT-4.2).
	fn rates_used(
		&self,
		account: &AccountId,
		start: CivilDate,
		end: CivilDate,
	) -> Result<Vec<Rated<'a>>, CoreError> {
		let monthly = self
			.loans
			.get(account)
			.filter(|loan| loan.method == LoanMethod::Monthly);
		let changes: Vec<CivilDate> = self
			.budget
			.rates_of(account)
			.filter_map(|rate| rate.from)
			.collect();
		let rate_on = |day| self.budget.rate_entry_on(account, day);
		let mut found: Vec<Rated> = Vec::new();
		let mut day = start;
		while day <= end {
			let (rate, until) = if let Some(loan) = monthly {
				let due = interest_day_from(day, loan.day)?;
				let rate_e8 = |day| self.budget.rate_on(account, day);
				let on = month_rated_on(due, loan.day, rate_e8, &loan.spans)?;
				(rate_on(on), due)
			} else {
				let next = changes.iter().find(|from| **from > day);
				let until = next.map_or(Ok(end), |next| day_before(*next))?;
				(rate_on(day), until)
			};
			let until = until.min(end);
			match found.last_mut() {
				Some((known, _, last)) if *known == rate => *last = until,
				_ => found.push((rate, day, until)),
			}
			day = day_after(until)?;
		}
		Ok(found)
	}

	/// The payees of the account's booked interest.
	pub fn payees(&self, account: &AccountId) -> BTreeSet<&'a PayeeId> {
		let budget = self.budget;
		let periods = budget.periods_of(account);
		let periods = periods.filter_map(|period| budget.interest_row(period));
		let typed = budget.unpaid_of(account).into_iter();
		let typed = typed.filter_map(|figure| budget.unpaid_row(figure));
		periods
			.chain(typed)
			.filter_map(|row| row.payee.as_ref())
			.collect()
	}

	/// Where the account's interest is filed.
	pub fn category(&self, account: &AccountId) -> Option<&'a CategoryId> {
		self.savings.get(account)?.category
	}

	/// The row that most looks like the interest of the period ending on `end`
	/// and that no period holds.
	fn like(&self, account: &AccountId, end: CivilDate, ours: Money) -> Option<TransactionId> {
		let budget = self.budget;
		let unpaid = budget.unpaid_of(account).into_iter();
		let unpaid = unpaid.filter_map(|figure| figure.transaction.as_ref());
		let held: BTreeSet<&TransactionId> = budget
			.periods_of(account)
			.filter_map(|period| period.transaction.as_ref())
			.chain(unpaid)
			.collect();
		let payees = self.payees(account);
		let category = self.category(account);
		self.rows
			.get(account)?
			.iter()
			.filter(|row| !row.ids().any(|id| held.contains(id)) && can_be_interest(budget, row))
			.filter_map(|row| {
				let payee = row.payee.as_ref();
				let name = payee.and_then(|payee| {
					let payee = budget.resolve_payee(payee).unwrap_or(payee);
					budget.payees.get(payee).map(|payee| payee.name.as_str())
				});
				let line = Line {
					date: row.date,
					amount: row.amount,
					payee,
					texts: [name, row.imported_payee.as_deref(), row.notes.as_deref()],
					category: row.category.as_ref(),
					typed: false,
				};
				let likeness =
					line.likeness(end, ours, &payees, category, budget.format.smallest_unit())?;
				let apart = (row.amount.minor().saturating_sub(ours.minor())).saturating_abs();
				Some((std::cmp::Reverse(likeness), apart, row.date, &row.id))
			})
			.min()
			.map(|(.., id)| id.clone())
	}
}

/// [`InterestBook::behind`] for a page with no index of its own. It builds one
/// only when a loan's interest is tracked.
pub fn behind_on_payments(
	budget: &BudgetData,
	on: CivilDate,
	today: CivilDate,
) -> Result<BTreeMap<AccountId, Money>, CoreError> {
	let tracks_a_loan = budget
		.account_interest
		.values()
		.any(|settings| settings.active && settings.is_loan());
	if !tracks_a_loan {
		return Ok(BTreeMap::new());
	}
	InterestBook::new(&LinkedRows::new(budget), today)?.behind(on)
}

/// Whether a payment from `from` through `until` paid down interest that had
/// been added to its loan's balance (INT-10.7).
pub fn paid_added_interest(budget: &BudgetData, from: CivilDate, until: CivilDate) -> bool {
	let is_loan = |account: &AccountId| {
		let settings = budget.account_interest.get(account);
		settings.is_some_and(|settings| settings.is_loan())
	};
	let added: BTreeSet<&TransactionId> = budget
		.added_interest_rows()
		.filter(|entry| is_loan(&entry.row.account))
		.map(|entry| &entry.row.id)
		.collect();
	let loans: BTreeSet<&AccountId> = added
		.iter()
		.filter_map(|id| Some(&budget.transactions.get(*id)?.account))
		.collect();
	if loans.is_empty() {
		return false;
	}
	let mut rows: Vec<&Transaction> = budget
		.transactions
		.values()
		.filter(|row| row.date <= until && loans.contains(&row.account))
		.filter(|row| live(budget, row) && !matches!(row.split, SplitRole::Parent))
		.collect();
	let is_added = |row: &Transaction| row.ids().any(|id| added.contains(id));
	rows.sort_by_key(|row| (row.date, !is_added(row)));
	let mut uncovered: BTreeMap<&AccountId, i64> = BTreeMap::new();
	for row in rows {
		let left = uncovered.entry(&row.account).or_default();
		let amount = row.amount.minor();
		if is_added(row) {
			*left = left.saturating_sub(amount);
		} else if amount > 0 {
			let payment = transfer_to(budget, row.payee.as_ref()).is_some();
			if payment && *left > 0 && row.date >= from {
				return true;
			}
			*left = left.saturating_sub(amount).max(0);
		}
	}
	false
}

/// Not a transfer, a starting balance, a reconcile's adjustment or a value
/// update (INT-6.8).
pub fn can_be_interest(budget: &BudgetData, row: &Transaction) -> bool {
	row.transfer.is_none()
		&& transfer_to(budget, row.payee.as_ref()).is_none()
		&& !row.starting_balance
		&& !is_adjustment(budget, row)
		&& !budget.value_updates.contains_key(&row.id)
}
