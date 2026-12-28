use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	Account, AccountId, AccountRate, BudgetData, CategoryId, CivilDate, CoreError, InterestPeriod,
	Money, PayeeId, Posting, RateHistory, SpanReason, Transaction, TransactionId, day_before,
	days_between,
};

use super::{
	Line, LoanInterest, LoanPayment, SavingsInterest, Tile, TileState, Unpaid, is_adjustment,
};
use crate::linked::LinkedRows;
use crate::split::{loan_interest, transfer_to};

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
}

impl Entry {
	/// Whether it asks something other than how much it is.
	pub fn asks(&self) -> bool {
		self.maybe.is_some() || self.reconciled.is_some()
	}
}

/// A rate as the person typed it, for some days of a period.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RateStretch {
	pub rate: AccountRate,
	pub start: CivilDate,
	pub end: CivilDate,
}

/// A booked estimate that would come to something else now (INT-6.6).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Revised {
	pub period: InterestPeriod,
	pub recorded: Money,
	pub now: Money,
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

/// A payment whose interest is partly for days the balance already took
/// (INT-4.1a).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Overlap {
	pub payment: Option<TransactionId>,
	pub date: CivilDate,
	pub interest: Money,
	/// What built since the balance stopped taking it.
	pub built: Money,
}

/// The day the account was last reconciled.
fn reconciled_on(account: &Account) -> Option<CivilDate> {
	let at: i64 = account.last_reconciled.as_deref()?.trim().parse().ok()?;
	chrono::DateTime::from_timestamp_millis(at).map(|at| at.date_naive().into())
}

impl<'a> InterestBook<'a> {
	pub fn new(linked: &LinkedRows<'a>, today: CivilDate) -> Result<Self, CoreError> {
		let budget = linked.budget();
		let tracked: Vec<_> = budget
			.account_interest
			.values()
			.filter(|settings| settings.active)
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
		if tracked.is_empty() {
			return Ok(book);
		}
		let accounts = tracked.iter().map(|settings| &settings.account).collect();
		book.rows = linked.rows_of(&accounts);
		for settings in tracked {
			let account = &settings.account;
			if settings.is_loan() {
				if let Some(loan) = loan_interest(budget, linked, account, today, None)? {
					book.loans.insert(account, loan);
				}
				continue;
			}
			let rows = book.rows.get(account).cloned().unwrap_or_default();
			if let Some(savings) = SavingsInterest::of(budget, settings, rows)? {
				book.savings.insert(account, savings);
			}
		}
		Ok(book)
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

	fn rates(&self, account: &AccountId) -> Option<&RateHistory> {
		let savings = self.savings.get(account).map(|savings| &savings.rates);
		savings.or_else(|| self.loans.get(account).map(|loan| &loan.rates))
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
			let first = loan
				.payments
				.iter()
				.filter(inside)
				.min_by_key(|paid| paid.on);
			return Ok(first.map(|paid| LoanQuestion::PayingAgain {
				payment: paid.row.clone(),
				date: paid.on,
				amount: paid.total,
			}));
		}
		let last_paid = loan
			.payments
			.iter()
			.map(|paid| paid.on)
			.filter(|on| *on <= today)
			.max();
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
		}))
	}

	/// What a loan's payments haven't covered, at the end of the day before
	/// `on` (INT-4.3).
	pub fn unpaid(&self, loan: &AccountId, on: CivilDate) -> Result<Option<Unpaid>, CoreError> {
		self.loans.get(loan).map(|loan| loan.unpaid(on)).transpose()
	}

	/// Interest added to a loan that nothing has covered yet (INT-4.1e).
	pub fn uncovered(&self, loan: &AccountId, on: CivilDate) -> Result<Money, CoreError> {
		self.loans
			.get(loan)
			.map_or(Ok(Money::ZERO), |loan| loan.uncovered(on))
	}

	/// Every period that ended before today, oldest first.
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
			let period = self
				.budget
				.periods_of(account)
				.find(|period| period.end == entry.end);
			let Some((period, row)) = period
				.and_then(|period| Some((period, self.budget.interest_row(period)?)))
				.filter(|(period, row)| !row.cleared && period.computed == Some(row.amount))
			else {
				continue;
			};
			if entry.amount != row.amount {
				found.push(Revised {
					period: period.clone(),
					recorded: row.amount,
					now: entry.amount,
				});
			}
		}
		Ok(found)
	}

	fn entry(&self, account: &AccountId, tile: Tile) -> Result<Entry, CoreError> {
		let loan = self.loans.contains_key(account);
		let amount = if loan {
			tile.interest.checked_neg()?
		} else {
			tile.interest
		};
		let last_reconciled = self.budget.accounts.get(account).and_then(reconciled_on);
		let maybe = tile
			.state
			.open()
			.then(|| self.like(account, tile.end, amount))
			.flatten();
		Ok(Entry {
			account: account.clone(),
			loan,
			start: tile.start,
			end: tile.end,
			amount,
			state: tile.state,
			rates: self.stretches(account, tile.start, tile.end)?,
			unrated: self.unrated(account, tile.start, tile.end)?,
			maybe,
			reconciled: last_reconciled.filter(|on| *on >= tile.end),
		})
	}

	fn unrated(
		&self,
		account: &AccountId,
		start: CivilDate,
		end: CivilDate,
	) -> Result<Option<(CivilDate, CivilDate)>, CoreError> {
		let Some(rates) = self
			.rates(account)
			.filter(|rates| rates.on(start).is_none())
		else {
			return Ok(None);
		};
		let until = match rates.next_change(start) {
			Some(first) => end.min(day_before(first)?),
			None => end,
		};
		Ok(Some((start, until)))
	}

	fn stretches(
		&self,
		account: &AccountId,
		start: CivilDate,
		end: CivilDate,
	) -> Result<Vec<RateStretch>, CoreError> {
		let rates: Vec<&AccountRate> = self.budget.rates_of(account).collect();
		let mut found = Vec::new();
		for (at, rate) in rates.iter().enumerate() {
			let from = rate.from.map_or(start, |from| from.max(start));
			let until = match rates.get(at + 1).and_then(|next| next.from) {
				Some(next) => day_before(next)?.min(end),
				None => end,
			};
			if from <= until {
				found.push(RateStretch {
					rate: (*rate).clone(),
					start: from,
					end: until,
				});
			}
		}
		Ok(found)
	}

	/// The payees of the account's booked interest.
	pub fn payees(&self, account: &AccountId) -> BTreeSet<&'a PayeeId> {
		self.budget
			.periods_of(account)
			.filter_map(|period| self.budget.interest_row(period)?.payee.as_ref())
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
		let held: BTreeSet<&TransactionId> = budget
			.periods_of(account)
			.filter_map(|period| period.transaction.as_ref())
			.collect();
		let payees = self.payees(account);
		let category = self.category(account);
		self.rows
			.get(account)?
			.iter()
			.filter(|row| !held.contains(&row.id) && can_be_interest(budget, row))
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
				let likeness = line.likeness(end, ours, &payees, category)?;
				let apart = (row.amount.minor().saturating_sub(ours.minor())).saturating_abs();
				Some((std::cmp::Reverse(likeness), apart, row.date, &row.id))
			})
			.min()
			.map(|(.., id)| id.clone())
	}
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
