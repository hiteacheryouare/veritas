use veritas_domain::{AccountId, AccountKind, BudgetData, Money};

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
	let has_loan = meta.is_some_and(|meta| {
		meta.loan_rate_bps.is_some() || meta.loan_payment.is_some() || meta.lender.is_some()
	});
	if has_loan {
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

impl Placement {
	/// Rules 1 and 2: the account is known to be what it is, whatever its balance.
	pub fn explicit(self) -> bool {
		matches!(
			self.rule,
			PlacementRule::Pinned | PlacementRule::LoanDetails
		)
	}
}
