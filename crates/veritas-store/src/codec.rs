//! How model values are stored: money as i64 minor units, dates as YYYYMMDD
//! and months as YYYYMM integers, enums as the text the CHECK constraints list.

use veritas_domain::{
	AccountKind, BudgetType, CardKind, CategoryKind, CivilDate, ConditionsOp, GoalStatus, LoanPart,
	Money, RuleStage, YearMonth,
};

/// Why a stored value couldn't become a model value.
pub(crate) type Decoded<T> = Result<T, String>;

pub(crate) fn date(value: CivilDate) -> i64 {
	i64::from(value.year()) * 10_000 + i64::from(value.month()) * 100 + i64::from(value.day())
}

pub(crate) fn date_of(stored: i64) -> Decoded<CivilDate> {
	let year = i32::try_from(stored.div_euclid(10_000)).map_err(|_| bad_date(stored))?;
	let rest = stored.rem_euclid(10_000);
	let (month, day) = ((rest / 100) as u32, (rest % 100) as u32);
	CivilDate::new(year, month, day).map_err(|_| bad_date(stored))
}

fn bad_date(stored: i64) -> String {
	format!("{stored} isn't a YYYYMMDD date")
}

pub(crate) fn month(value: YearMonth) -> i64 {
	i64::from(value.year()) * 100 + i64::from(value.month())
}

pub(crate) fn month_of(stored: i64) -> Decoded<YearMonth> {
	let year = i32::try_from(stored.div_euclid(100)).map_err(|_| bad_month(stored))?;
	let month = stored.rem_euclid(100) as u32;
	YearMonth::new(year, month).map_err(|_| bad_month(stored))
}

fn bad_month(stored: i64) -> String {
	format!("{stored} isn't a YYYYMM month")
}

pub(crate) fn money(value: Money) -> i64 {
	value.minor()
}

pub(crate) fn money_of(stored: i64) -> Money {
	Money::from_minor(stored)
}

pub(crate) fn flag_of(stored: i64) -> Decoded<bool> {
	match stored {
		0 => Ok(false),
		1 => Ok(true),
		other => Err(format!("{other} isn't 0 or 1")),
	}
}

macro_rules! text_enum {
	($store:ident, $load:ident, $ty:ty { $($variant:path => $text:literal),* $(,)? }) => {
		pub(crate) fn $store(value: $ty) -> &'static str {
			match value {
				$($variant => $text,)*
			}
		}

		pub(crate) fn $load(stored: &str) -> Decoded<$ty> {
			match stored {
				$($text => Ok($variant),)*
				other => Err(format!("{other:?} isn't a {}", stringify!($ty))),
			}
		}
	};
}

text_enum!(budget_type, budget_type_of, BudgetType {
	BudgetType::Envelope => "envelope",
	BudgetType::Tracking => "tracking",
});

text_enum!(rule_stage, rule_stage_of, RuleStage {
	RuleStage::Pre => "pre",
	RuleStage::Default => "default",
	RuleStage::Post => "post",
});

text_enum!(conditions_op, conditions_op_of, ConditionsOp {
	ConditionsOp::And => "and",
	ConditionsOp::Or => "or",
});

text_enum!(category_kind, category_kind_of, CategoryKind {
	CategoryKind::Income => "income",
	CategoryKind::Expense => "expense",
	CategoryKind::DebtPrincipal => "debt_principal",
	CategoryKind::Savings => "savings",
});

text_enum!(account_kind, account_kind_of, AccountKind {
	AccountKind::Asset => "asset",
	AccountKind::Liability => "liability",
});

text_enum!(card_kind, card_kind_of, CardKind {
	CardKind::Gift => "gift",
	CardKind::Transit => "transit",
	CardKind::Credit => "credit",
	CardKind::Debit => "debit",
});

text_enum!(goal_status, goal_status_of, GoalStatus {
	GoalStatus::Active => "active",
	GoalStatus::Reached => "reached",
	GoalStatus::Closed => "closed",
});

text_enum!(loan_part, loan_part_of, LoanPart {
	LoanPart::Interest => "interest",
	LoanPart::Escrow => "escrow",
	LoanPart::Fees => "fees",
});

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn dates_and_months_survive_every_year_chrono_holds() {
		for (y, m, d) in [
			(2026, 12, 13),
			(1, 1, 1),
			(0, 2, 29),
			(-44, 3, 15),
			(9999, 12, 31),
			(10_000, 1, 1),
			(262_000, 6, 30),
		] {
			let value = CivilDate::new(y, m, d).unwrap();
			assert_eq!(date_of(date(value)), Ok(value), "{value}");
			let ym = value.year_month();
			assert_eq!(month_of(month(ym)), Ok(ym), "{ym}");
		}
		assert_eq!(date(CivilDate::new(2026, 10, 3).unwrap()), 20_261_003);
		assert_eq!(month(YearMonth::new(2026, 10).unwrap()), 202_610);
		assert!(date_of(20_261_301).is_err());
		assert!(date_of(20_260_230).is_err());
		assert!(month_of(202_600).is_err());
	}
}
