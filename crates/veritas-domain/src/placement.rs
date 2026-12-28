use crate::{AccountId, AccountKind, BudgetData, Money};

/// Which ST-9.1 rule decided an account's side.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PlacementRule {
	/// Rule 1: the user pinned it.
	Pinned,
	/// Rule 2: it carries loan details.
	LoanDetails,
	/// Rule 3: its balance is below zero.
	NegativeBalance,
	/// Rule 4: nothing marks it as a debt.
	Nothing,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Placement {
	pub liability: bool,
	pub rule: PlacementRule,
}

/// docs/finance/statements.md ST-9.1, the one liability test (ST-11.9):
/// explicit kind, then loan fields, then a negative balance.
pub fn placement(data: &BudgetData, id: &AccountId, balance: Money) -> Placement {
	let meta = data.account_meta.get(id);
	match meta.and_then(|meta| meta.kind) {
		Some(AccountKind::Liability) => {
			return Placement {
				liability: true,
				rule: PlacementRule::Pinned,
			};
		}
		Some(AccountKind::Asset) => {
			return Placement {
				liability: false,
				rule: PlacementRule::Pinned,
			};
		}
		None => {}
	}
	if data.has_loan_details(id) {
		Placement {
			liability: true,
			rule: PlacementRule::LoanDetails,
		}
	} else if balance.is_negative() {
		Placement {
			liability: true,
			rule: PlacementRule::NegativeBalance,
		}
	} else {
		Placement {
			liability: false,
			rule: PlacementRule::Nothing,
		}
	}
}

impl BudgetData {
	/// ST-9.1 rule 2. An account with a rate and no interest settings brought
	/// it in with a loan's details.
	pub fn has_loan_details(&self, account: &AccountId) -> bool {
		let described = self
			.account_meta
			.get(account)
			.is_some_and(|meta| meta.loan_payment.is_some() || meta.lender.is_some());
		described
			|| match self.account_interest.get(account) {
				Some(settings) => settings.is_loan(),
				None => self.rates_of(account).next().is_some(),
			}
	}
}

impl Placement {
	/// Rules 1 and 2: the account is known to be what it is, whatever its balance.
	pub fn explicit(self) -> bool {
		matches!(
			self.rule,
			PlacementRule::Pinned | PlacementRule::LoanDetails
		)
	}
}
