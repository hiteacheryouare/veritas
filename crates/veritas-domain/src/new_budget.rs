use crate::{AccountKind, AccountLabel, CoreError, Money};

/// Actual's number format preferences: `numberFormat`, `hideFraction`,
/// `defaultCurrencyCode`, `currencySymbolPosition` and
/// `currencySpaceBetweenAmountAndSymbol` (loot-core/src/types/prefs.ts:26-31).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NumberFormat {
	/// An ISO 4217 code, or `None` for no currency symbol, Actual's default.
	pub currency: Option<String>,
	pub style: NumberStyle,
	pub hide_decimals: bool,
	/// The symbol goes before the amount (`€1.234,56`), not after.
	pub symbol_first: bool,
	/// A narrow space separates amount and symbol (`1.234,56 €`).
	pub symbol_space: bool,
}

impl NumberFormat {
	/// Whether the new budget hides fractions: as asked, and always for a
	/// 0-place currency, as Actual's currency picker sets it
	/// (`Currency.tsx:115-122`, CLS-12.3).
	pub fn hides_fraction(&self) -> bool {
		self.hide_decimals
			|| self
				.currency
				.as_deref()
				.and_then(crate::currency)
				.is_some_and(|currency| !currency.code.is_empty() && currency.decimal_places == 0)
	}

	/// Where Actual's currency picker places this currency's symbol, or
	/// Actual's own default (before, no space) without one.
	pub fn currency_symbol_placement(currency: Option<&str>) -> (bool, bool) {
		currency
			.and_then(crate::currency)
			.filter(|currency| !currency.code.is_empty())
			.map_or((true, false), |currency| {
				(currency.symbol_first, currency.symbol_space())
			})
	}
}

/// Actual's `numberFormat` values (loot-core/src/shared/util.ts:265-271).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NumberStyle {
	/// `1,000.33`, Actual's default.
	CommaDot,
	/// `1.000,33`
	DotComma,
	/// `1 000,33`
	SpaceComma,
	/// `1'000.33`
	ApostropheDot,
	/// `1,00,000.33`, Indian grouping.
	CommaDotIn,
}

impl NumberStyle {
	/// The value Actual stores in `preferences.numberFormat`.
	pub fn actual_value(self) -> &'static str {
		match self {
			NumberStyle::CommaDot => "comma-dot",
			NumberStyle::DotComma => "dot-comma",
			NumberStyle::SpaceComma => "space-comma",
			NumberStyle::ApostropheDot => "apostrophe-dot",
			NumberStyle::CommaDotIn => "comma-dot-in",
		}
	}
}

/// What new-budget setup asks for (R-IO-0).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NewBudget {
	pub name: String,
	pub format: NumberFormat,
	/// Off-budget accounts for a 401(k) and an HSA, so gross-paycheck
	/// contributions classify as savings (D56, CLS-10).
	pub retirement_401k: bool,
	pub hsa: bool,
	pub accounts: Vec<NewAccount>,
}

/// An account setup creates, with what it holds today.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NewAccount {
	pub name: String,
	pub kind: NewAccountKind,
	/// As the user typed it: for a card, a line of credit, a loan or a
	/// mortgage, what is owed, as a positive amount. `opening_balance` gives
	/// the signed amount the account stores.
	pub starting_balance: Money,
	/// A loan's terms, stored with it (R-DEBT-1).
	pub loan: Option<LoanTerms>,
}

/// A loan's optional metadata (R-DEBT-1, docs/finance/debt.md DEBT-1), as
/// `veritas_account_meta` keeps it. `lender` is the lender payee's name.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LoanTerms {
	/// The rate in effect today, as a fraction times 100,000,000.
	pub rate_e8: Option<i64>,
	pub payment: Option<Money>,
	pub payment_day: Option<u8>,
	pub lender: Option<String>,
}

/// What setup offers. Each kind decides the budget flag and the account's
/// side (D8: cards stay on budget, loans off; docs/finance/statements.md
/// ST-9.2).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NewAccountKind {
	Checking,
	Savings,
	Cash,
	CreditCard,
	LineOfCredit,
	Investment,
	Retirement,
	Property,
	Loan,
	Mortgage,
	StudentLoan,
	AutoLoan,
	PersonalLoan,
	Vehicle,
	OtherAsset,
}

impl NewAccountKind {
	pub fn off_budget(self) -> bool {
		match self {
			NewAccountKind::Checking
			| NewAccountKind::Savings
			| NewAccountKind::Cash
			| NewAccountKind::CreditCard
			| NewAccountKind::LineOfCredit => false,
			NewAccountKind::Investment
			| NewAccountKind::Retirement
			| NewAccountKind::Property
			| NewAccountKind::Loan
			| NewAccountKind::Mortgage
			| NewAccountKind::StudentLoan
			| NewAccountKind::AutoLoan
			| NewAccountKind::PersonalLoan
			| NewAccountKind::Vehicle
			| NewAccountKind::OtherAsset => true,
		}
	}

	pub fn account_kind(self) -> AccountKind {
		match self {
			NewAccountKind::CreditCard
			| NewAccountKind::LineOfCredit
			| NewAccountKind::Loan
			| NewAccountKind::Mortgage
			| NewAccountKind::StudentLoan
			| NewAccountKind::AutoLoan
			| NewAccountKind::PersonalLoan => AccountKind::Liability,
			NewAccountKind::Checking
			| NewAccountKind::Savings
			| NewAccountKind::Cash
			| NewAccountKind::Investment
			| NewAccountKind::Retirement
			| NewAccountKind::Property
			| NewAccountKind::Vehicle
			| NewAccountKind::OtherAsset => AccountKind::Asset,
		}
	}

	/// A kind that lands in the sidebar's Loans group and takes loan terms (R-DEBT-1).
	pub fn is_loan(self) -> bool {
		matches!(
			self,
			NewAccountKind::Loan
				| NewAccountKind::Mortgage
				| NewAccountKind::StudentLoan
				| NewAccountKind::AutoLoan
				| NewAccountKind::PersonalLoan
		)
	}

	/// ST-11.10.7: the label a new account stores with its kind.
	pub fn label(self) -> AccountLabel {
		match self {
			NewAccountKind::Checking => AccountLabel::Checking,
			NewAccountKind::Savings => AccountLabel::Savings,
			NewAccountKind::Cash => AccountLabel::Cash,
			NewAccountKind::CreditCard => AccountLabel::CreditCard,
			NewAccountKind::LineOfCredit => AccountLabel::LineOfCredit,
			NewAccountKind::Investment => AccountLabel::Brokerage,
			NewAccountKind::Retirement => AccountLabel::Retirement,
			NewAccountKind::Property => AccountLabel::House,
			NewAccountKind::Loan => AccountLabel::OtherLoan,
			NewAccountKind::Mortgage => AccountLabel::Mortgage,
			NewAccountKind::StudentLoan => AccountLabel::StudentLoan,
			NewAccountKind::AutoLoan => AccountLabel::AutoLoan,
			NewAccountKind::PersonalLoan => AccountLabel::PersonalLoan,
			NewAccountKind::Vehicle => AccountLabel::Vehicle,
			NewAccountKind::OtherAsset => AccountLabel::OtherAsset,
		}
	}
}

impl NewAccount {
	/// The starting balance the account stores, in Actual's sign: what a
	/// liability owes becomes negative.
	pub fn opening_balance(&self) -> Result<Money, CoreError> {
		match self.kind.account_kind() {
			AccountKind::Asset => Ok(self.starting_balance),
			AccountKind::Liability => self.starting_balance.checked_neg(),
		}
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	fn account(kind: NewAccountKind, typed: i64) -> NewAccount {
		NewAccount {
			name: "Account".to_owned(),
			kind,
			starting_balance: Money::from_minor(typed),
			loan: None,
		}
	}

	#[test]
	fn each_kind_lands_on_its_side_of_the_budget() {
		use NewAccountKind::*;
		let placed: Vec<_> = [
			Checking,
			Savings,
			Cash,
			CreditCard,
			LineOfCredit,
			Investment,
			Retirement,
			Property,
			Loan,
			Mortgage,
		]
		.into_iter()
		.map(|kind| (kind.off_budget(), kind.account_kind()))
		.collect();
		use AccountKind::{Asset, Liability};
		assert_eq!(
			placed,
			[
				(false, Asset),
				(false, Asset),
				(false, Asset),
				(false, Liability),
				(false, Liability),
				(true, Asset),
				(true, Asset),
				(true, Asset),
				(true, Liability),
				(true, Liability),
			]
		);
	}

	const NEW_KINDS: [NewAccountKind; 15] = [
		NewAccountKind::Checking,
		NewAccountKind::Savings,
		NewAccountKind::Cash,
		NewAccountKind::CreditCard,
		NewAccountKind::LineOfCredit,
		NewAccountKind::Investment,
		NewAccountKind::Retirement,
		NewAccountKind::Property,
		NewAccountKind::Loan,
		NewAccountKind::Mortgage,
		NewAccountKind::StudentLoan,
		NewAccountKind::AutoLoan,
		NewAccountKind::PersonalLoan,
		NewAccountKind::Vehicle,
		NewAccountKind::OtherAsset,
	];

	#[test]
	fn a_new_accounts_label_agrees_with_its_side_and_kind() {
		for kind in NEW_KINDS {
			let label = kind.label();
			assert_eq!(label.off_budget(), kind.off_budget(), "{kind:?}");
			assert_eq!(label.kind(), kind.account_kind(), "{kind:?}");
		}
		let labels: std::collections::HashSet<_> =
			NEW_KINDS.iter().map(|kind| kind.label()).collect();
		assert_eq!(
			labels.len(),
			AccountLabel::ALL.len(),
			"the form offers every label"
		);
	}

	#[test]
	fn what_a_liability_owes_is_stored_negative() {
		assert_eq!(
			account(NewAccountKind::CreditCard, 45_000)
				.opening_balance()
				.unwrap(),
			Money::from_minor(-45_000)
		);
		assert_eq!(
			account(NewAccountKind::Mortgage, 25_000_000)
				.opening_balance()
				.unwrap(),
			Money::from_minor(-25_000_000)
		);
		assert_eq!(
			account(NewAccountKind::Checking, 120_000)
				.opening_balance()
				.unwrap(),
			Money::from_minor(120_000)
		);
		assert!(matches!(
			account(NewAccountKind::Loan, i64::MIN).opening_balance(),
			Err(CoreError::Overflow)
		));
	}
}
