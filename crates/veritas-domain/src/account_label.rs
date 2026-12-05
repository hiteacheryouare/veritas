//! docs/finance/statements.md ST-11.10: a label is a friendlier name that
//! belongs to exactly one of the four account types and changes no number.

use crate::kinds::AccountKind;

macro_rules! labels {
	($($name:ident => ($code:literal, $off_budget:literal, $kind:ident),)+) => {
		#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
		pub enum AccountLabel {
			$($name,)+
		}

		impl AccountLabel {
			pub const ALL: &[AccountLabel] = &[$(AccountLabel::$name,)+];

			/// What `veritas_account_meta.label` stores. A shipped code never changes.
			pub fn code(self) -> &'static str {
				match self {
					$(AccountLabel::$name => $code,)+
				}
			}

			pub fn off_budget(self) -> bool {
				match self {
					$(AccountLabel::$name => $off_budget,)+
				}
			}

			/// The `kind` that the label's type writes (ST-11.4).
			pub fn kind(self) -> AccountKind {
				match self {
					$(AccountLabel::$name => AccountKind::$kind,)+
				}
			}
		}
	};
}

labels! {
	Checking => ("checking", false, Asset),
	Savings => ("savings", false, Asset),
	Cash => ("cash", false, Asset),
	CreditCard => ("credit_card", false, Liability),
	LineOfCredit => ("line_of_credit", false, Liability),
	Brokerage => ("brokerage", true, Asset),
	Retirement => ("retirement", true, Asset),
	House => ("house", true, Asset),
	Vehicle => ("vehicle", true, Asset),
	OtherAsset => ("other_asset", true, Asset),
	StudentLoan => ("student_loan", true, Liability),
	Mortgage => ("mortgage", true, Liability),
	AutoLoan => ("auto_loan", true, Liability),
	PersonalLoan => ("personal_loan", true, Liability),
	OtherLoan => ("other_loan", true, Liability),
}

impl AccountLabel {
	/// `None` for a code Veritas never shipped (ST-11.10.5).
	pub fn from_code(code: &str) -> Option<AccountLabel> {
		AccountLabel::ALL
			.iter()
			.copied()
			.find(|label| label.code() == code)
	}
}

#[cfg(test)]
mod tests {
	use std::collections::HashSet;

	use super::AccountLabel;

	#[test]
	fn codes_are_unique_and_round_trip() {
		let codes: HashSet<_> = AccountLabel::ALL.iter().map(|label| label.code()).collect();
		assert_eq!(codes.len(), 15);
		for label in AccountLabel::ALL {
			assert_eq!(AccountLabel::from_code(label.code()), Some(*label));
		}
		assert_eq!(AccountLabel::from_code("boat"), None);
	}

	#[test]
	fn five_labels_are_on_budget_and_ten_are_off() {
		let on = AccountLabel::ALL
			.iter()
			.filter(|label| !label.off_budget())
			.count();
		assert_eq!((on, AccountLabel::ALL.len() - on), (5, 10));
	}
}
