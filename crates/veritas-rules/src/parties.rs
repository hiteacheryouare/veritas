//! Who a bill pays and which account pays it, by the way the money goes
//! (docs/finance/bills.md BL-9), and what a save stores for that.

use veritas_domain::{AccountId, BudgetData, CoreError, Filing, Money, PayeeId};

use crate::bill::{Bill, BillAmount};
use crate::bills_page::on_budget;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Happens {
	PaySomeone,
	GetPaid,
	MoveMoney,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum Party {
	/// Someone who isn't one of the budget's accounts.
	Payee(PayeeId),
	Account(AccountId),
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct Parties {
	pub happens: Happens,
	/// Where the money leaves.
	pub from: Option<Party>,
	/// Where it goes.
	pub to: Option<Party>,
}

/// What an edit does to the stored next date (BL-9 rules 3, 8 and 11).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NextDate {
	/// As Actual does: it resets when the stored account or the date changed.
	ByWhatIsStored,
	/// It resets only when the date changed.
	Keep,
	Reset,
}

/// What a save stores for a bill's parties.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Placed {
	pub bill: Bill,
	pub next_date: NextDate,
	/// The stored envelope is for money going another way (BL-9 rule 8).
	pub drops_envelope: bool,
}

/// Which envelopes an editor lists for a bill (BL-9 rules 4, 7 and 9).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EnvelopeChoice {
	Hidden,
	All,
	NoIncome,
}

fn invalid(message: &str) -> CoreError {
	CoreError::Invalid(message.to_owned())
}

fn party(budget: &BudgetData, payee: &PayeeId) -> Party {
	let payee = budget.payee_mapping.get(payee).unwrap_or(payee);
	match budget
		.payees
		.get(payee)
		.and_then(|row| row.transfer_account.clone())
	{
		Some(account) => Party::Account(account),
		None => Party::Payee(payee.clone()),
	}
}

fn payee_of(budget: &BudgetData, party: &Party) -> Result<PayeeId, CoreError> {
	match party {
		Party::Payee(payee) => Ok(payee.clone()),
		Party::Account(account) => budget
			.payees
			.values()
			.find(|row| !row.tombstone && row.transfer_account.as_ref() == Some(account))
			.map(|row| row.id.clone())
			.ok_or_else(|| CoreError::NotFound {
				entity: "account",
				id: account.to_string(),
			}),
	}
}

impl BillAmount {
	pub fn negated(self) -> BillAmount {
		let turned = |amount: Money| Money::from_minor(amount.minor().saturating_neg());
		match self {
			BillAmount::Exact(amount) => BillAmount::Exact(turned(amount)),
			BillAmount::About(amount) => BillAmount::About(turned(amount)),
			BillAmount::Between(low, high) => BillAmount::Between(turned(low), turned(high)),
		}
	}

	fn is_like(self, other: BillAmount) -> bool {
		self.signed(true) == other.signed(true)
	}

	fn signed(self, positive: bool) -> BillAmount {
		let signed = |amount: Money| {
			let size = amount.minor().saturating_abs();
			Money::from_minor(if positive { size } else { -size })
		};
		match self {
			BillAmount::Exact(amount) => BillAmount::Exact(signed(amount)),
			BillAmount::About(amount) => BillAmount::About(signed(amount)),
			BillAmount::Between(low, high) => BillAmount::Between(signed(low), signed(high)),
		}
	}
}

/// Only the budget's own side of one transfer holds an envelope. `other` is
/// the account the money moves to or from, if it is a transfer.
pub fn uses_envelope(
	budget: &BudgetData,
	own: Option<&AccountId>,
	other: Option<&AccountId>,
) -> bool {
	on_budget(budget, own) && !(other.is_some() && on_budget(budget, other))
}

impl Bill {
	/// BL-6 rule 3's payer is the bill's own account.
	fn gives(&self) -> bool {
		self.amount.posted().minor() <= 0
	}

	fn other(&self, budget: &BudgetData) -> Option<Party> {
		self.payee.as_ref().map(|payee| party(budget, payee))
	}

	fn is_transfer(&self, budget: &BudgetData) -> bool {
		matches!(self.other(budget), Some(Party::Account(_)))
	}

	/// BL-9 rules 1 and 7: what the editor shows for a bill filed as `filed`.
	pub fn parties(&self, filed: Filing, budget: &BudgetData) -> Parties {
		let own = self.account.clone().map(Party::Account);
		let other = self.other(budget);
		let gives = self.gives();
		let happens = match filed {
			Filing::Scheduled if self.is_transfer(budget) => Happens::MoveMoney,
			Filing::Paycheck => Happens::GetPaid,
			Filing::Bill if self.is_transfer(budget) => Happens::PaySomeone,
			Filing::Bill | Filing::Scheduled if gives => Happens::PaySomeone,
			Filing::Bill | Filing::Scheduled => Happens::GetPaid,
		};
		let (from, to) = if gives { (own, other) } else { (other, own) };
		Parties { happens, from, to }
	}

	/// BL-9 rule 4. False when this side of the money has no envelope, so a
	/// stored one is only kept.
	pub fn uses_envelope(&self, budget: &BudgetData) -> bool {
		let other = match self.other(budget) {
			Some(Party::Account(other)) => Some(other),
			_ => None,
		};
		uses_envelope(budget, self.account.as_ref(), other.as_ref())
	}

	/// The envelopes to list for this bill.
	pub fn envelope_choice(
		&self,
		happens: Happens,
		from_loan: bool,
		budget: &BudgetData,
	) -> EnvelopeChoice {
		if !self.uses_envelope(budget) {
			EnvelopeChoice::Hidden
		} else if happens == Happens::MoveMoney && (self.gives() || from_loan) {
			EnvelopeChoice::NoIncome
		} else {
			EnvelopeChoice::All
		}
	}
}

impl Parties {
	/// BL-9 rule 8: the same item after the person picks another choice under
	/// What happens.
	pub fn switched(&self, to: Happens) -> Parties {
		use Happens::{GetPaid, MoveMoney, PaySomeone};
		let (from, receiver) = (self.from.clone(), self.to.clone());
		let (from, receiver) = match (self.happens, to) {
			(PaySomeone, GetPaid) | (GetPaid, PaySomeone) => (receiver, from),
			(PaySomeone, MoveMoney) | (MoveMoney, PaySomeone) => (from, None),
			(GetPaid, MoveMoney) | (MoveMoney, GetPaid) => (None, receiver),
			_ => (from, receiver),
		};
		Parties {
			happens: to,
			from,
			to: receiver,
		}
	}

	/// What happens for an item filed as `filed`, which decides whether two
	/// accounts are a move or a payment.
	pub fn filed(&self, filed: Filing) -> Happens {
		let both = matches!(
			(&self.from, &self.to),
			(Some(Party::Account(_)), Some(Party::Account(_)))
		);
		match (filed, self.happens) {
			(Filing::Scheduled, _) if both => Happens::MoveMoney,
			(Filing::Bill, Happens::MoveMoney) => Happens::PaySomeone,
			(Filing::Paycheck, Happens::MoveMoney) => Happens::GetPaid,
			(_, happens) => happens,
		}
	}

	/// The row that stays when `before` is switched to this, before and after.
	fn carried<'a>(
		&'a self,
		before: &'a Parties,
	) -> Option<(Option<&'a Party>, Option<&'a Party>)> {
		use Happens::{GetPaid, MoveMoney, PaySomeone};
		let (from, to) = (self.from.as_ref(), self.to.as_ref());
		let (was_from, was_to) = (before.from.as_ref(), before.to.as_ref());
		match (before.happens, self.happens) {
			(PaySomeone, GetPaid) => Some((was_from, to)),
			(GetPaid, PaySomeone) => Some((was_to, from)),
			(PaySomeone, MoveMoney) | (MoveMoney, PaySomeone) => Some((was_from, from)),
			(GetPaid, MoveMoney) | (MoveMoney, GetPaid) => Some((was_to, to)),
			_ => None,
		}
	}

	/// The bill's own account is the one the money goes to.
	fn own_is_to(&self, stored: Option<&Bill>, budget: &BudgetData) -> Result<bool, CoreError> {
		if let (Some(Party::Account(from)), Some(Party::Account(to))) = (&self.from, &self.to) {
			if from == to {
				return Err(invalid("Choose two different accounts."));
			}
			let (from_in, to_in) = (on_budget(budget, Some(from)), on_budget(budget, Some(to)));
			let kept = stored.filter(|stored| stored.is_transfer(budget));
			return Ok(match kept {
				Some(stored) => {
					let to_side = !stored.gives();
					let (own_in, other_in) = if to_side {
						(to_in, from_in)
					} else {
						(from_in, to_in)
					};
					let leaves = on_budget(budget, stored.account.as_ref()) && !own_in && other_in;
					to_side != leaves
				}
				None => to_in && !from_in,
			});
		}
		match self.happens {
			Happens::PaySomeone => Ok(false),
			Happens::GetPaid => Ok(true),
			Happens::MoveMoney => Err(invalid("Choose two different accounts.")),
		}
	}

	/// BL-9 rules 2, 3, 5, 8 and 9: `draft` with the account, payee and sign
	/// these parties are stored as. `stored` is the bill being edited, read
	/// with the filing it is saved under.
	pub fn place(
		&self,
		draft: Bill,
		stored: Option<(&Bill, &Parties)>,
		budget: &BudgetData,
	) -> Result<Placed, CoreError> {
		let same = stored.filter(|(_, before)| before.from == self.from && before.to == self.to);
		let (account, payee, to_side) = if let Some((stored, _)) = same {
			(
				stored.account.clone(),
				stored.payee.clone(),
				!stored.gives(),
			)
		} else {
			let to_side = self.own_is_to(stored.map(|(stored, _)| stored), budget)?;
			let (own, other) = if to_side {
				(&self.to, &self.from)
			} else {
				(&self.from, &self.to)
			};
			let account = match own {
				Some(Party::Account(account)) => Some(account.clone()),
				None => None,
				Some(Party::Payee(_)) => {
					return Err(invalid(
						"Choose an account first, so we know where the transaction goes.",
					));
				}
			};
			let kept = stored.filter(|(stored, _)| stored.other(budget) == *other);
			let payee = match kept {
				Some((stored, _)) => stored.payee.clone(),
				None => other
					.as_ref()
					.map(|other| payee_of(budget, other))
					.transpose()?,
			};
			(account, payee, to_side)
		};
		let amount = match stored {
			Some((stored, _))
				if stored.gives() != to_side && stored.amount.is_like(draft.amount) =>
			{
				stored.amount
			}
			_ => draft.amount.signed(to_side),
		};
		if to_side && amount.posted().minor() <= 0 {
			return Err(invalid("Enter an amount above zero."));
		}
		let mut bill = Bill {
			account,
			payee,
			amount,
			..draft
		};
		let mut next_date = NextDate::ByWhatIsStored;
		let mut drops_envelope = false;
		if let Some((stored, before)) = stored {
			let carried = self.carried(before);
			next_date = match carried {
				Some((was, is)) if was == is => NextDate::Keep,
				Some(_) => NextDate::Reset,
				None => next_date,
			};
			let crossed = same.is_none()
				&& stored.is_transfer(budget)
				&& bill.is_transfer(budget)
				&& stored.gives() != bill.gives();
			drops_envelope = carried.is_some() || crossed;
		}
		if bill.envelope_choice(self.happens, false, budget) == EnvelopeChoice::Hidden {
			bill.category = stored
				.filter(|_| !drops_envelope)
				.and_then(|(stored, _)| stored.category.clone());
		}
		Ok(Placed {
			bill,
			next_date,
			drops_envelope,
		})
	}
}
