//! A loan payment's other side when the loan's own file brought it in first
//! (docs/finance/loans.md LN-5.8): the payment joins that transaction instead
//! of adding a second one.

use std::collections::BTreeMap;

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, MATCH_WINDOW_DAYS, Money, SplitRole, Transaction,
	TransactionId,
};

use crate::bills_page::live;
use crate::split::PaidLine;

/// Which transaction in each loan's account the person said a payment is.
/// `None` for a loan means none of them.
pub type Sides = BTreeMap<AccountId, Option<TransactionId>>;

/// More than one transaction in a loan's account could be the payment.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OtherSide {
	pub loan: AccountId,
	/// The nearest by date first.
	pub rows: Vec<TransactionId>,
}

/// The transactions a payment joins, by loan, and the loans to ask about.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Joins {
	pub rows: BTreeMap<AccountId, TransactionId>,
	pub asks: Vec<OtherSide>,
	/// The ones the person already answered, so an answer can be changed.
	pub answered: Vec<OtherSide>,
}

impl Joins {
	/// Refuses a payment that would have to guess.
	pub fn check(&self, budget: &BudgetData) -> Result<(), CoreError> {
		let Some(ask) = self.asks.first() else {
			return Ok(());
		};
		let loan = budget
			.accounts
			.get(&ask.loan)
			.map_or("the loan's account", |account| &account.name);
		Err(CoreError::Invalid(format!(
			"We didn't add anything, because more than one transaction in {loan} could be this payment. Choose which one it is."
		)))
	}

	/// Takes the answer, or the only one that fits. Returns the row to leave
	/// out of what the loan owes, the first of several while they are asked
	/// about.
	pub(crate) fn choose(
		&mut self,
		loan: &AccountId,
		mut fits: Vec<TransactionId>,
		answer: Option<&Option<TransactionId>>,
	) -> Option<TransactionId> {
		let question = |rows: &[TransactionId]| OtherSide {
			loan: loan.clone(),
			rows: rows.to_vec(),
		};
		let known = match answer {
			Some(None) => {
				if !fits.is_empty() {
					self.answered.push(question(&fits));
				}
				return None;
			}
			Some(Some(id)) if fits.contains(id) => {
				if fits.len() > 1 {
					self.answered.push(question(&fits));
				}
				Some(id.clone())
			}
			_ if fits.len() == 1 => fits.pop(),
			_ => None,
		};
		if let Some(row) = &known {
			self.rows.insert(loan.clone(), row.clone());
			return known;
		}
		let first = fits.first().cloned();
		if first.is_some() {
			self.asks.push(question(&fits));
		}
		first
	}
}

/// Money into an account that nothing says the source of.
pub(crate) fn unjoined(budget: &BudgetData, row: &Transaction) -> bool {
	row.amount > Money::ZERO
		&& live(budget, row)
		&& row.transfer.is_none()
		&& row.category.is_none()
		&& row.schedule.is_none()
		&& row.split == SplitRole::None
		&& !row.starting_balance
		&& !budget.bill_payments.contains_key(&row.id)
}

/// Orders rows by how far they are from `on`, or `None` past the match window.
pub(crate) fn nearness(on: CivilDate, date: CivilDate) -> Option<(i64, CivilDate)> {
	let apart = (date.naive() - on.naive()).num_days().abs();
	(apart <= MATCH_WINDOW_DAYS).then_some((apart, date))
}

/// The principal `lines` pay `loan` in one line, as a magnitude.
pub(crate) fn principal_line(lines: &[PaidLine], loan: &AccountId) -> Option<Money> {
	let mut found = lines
		.iter()
		.filter(|line| line.loan.as_ref() == Some(loan) && line.part.is_none());
	match (found.next(), found.next()) {
		(Some(line), None) => Some(Money::from_minor(line.amount.minor().saturating_abs())),
		_ => None,
	}
}

/// What a payment of `principal` to `loan` on `on` joins.
pub fn join_loan(
	budget: &BudgetData,
	loan: &AccountId,
	on: CivilDate,
	principal: Money,
	sides: &Sides,
) -> Joins {
	let mut near: Vec<_> = budget
		.transactions
		.values()
		.filter(|row| row.account == *loan && row.amount == principal && unjoined(budget, row))
		.filter_map(|row| Some((nearness(on, row.date)?, &row.id)))
		.collect();
	near.sort();
	let fits = near.into_iter().map(|(_, id)| id.clone()).collect();
	let mut joins = Joins::default();
	joins.choose(loan, fits, sides.get(loan));
	joins
}
