//! Net Profit's Expenses section by category, ranked and summed for the
//! Spending by category report (docs/finance/statements.md ST-14).

use std::cmp::Ordering;
use std::sync::Arc;

use veritas_bridge::names::name_key;
use veritas_domain::{BudgetData, CoreError, Money};
use veritas_reports::{self as reports, Classification, Period};

use crate::FfiError;
use crate::blocking::{CancelToken as CancelHandle, run};
use crate::reports::{ReportCategory, period, report_category};
use crate::session::Session;

/// The categories left out of the shown lines (ST-14.2).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct EverythingElse {
	pub count: u32,
	pub total: i64,
}

/// The Net Profit Expenses section by category (ST-14), ranked and summed
/// here. `shown`, `everything_else` and `uncategorized` add up to
/// `expense_total` to the cent.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CategoryBreakdown {
	pub expense_total: i64,
	pub shown: Vec<ReportCategory>,
	pub everything_else: Option<EverythingElse>,
	pub uncategorized: Option<ReportCategory>,
}

const BREAKDOWN_IN_FULL: usize = 6;

/// ST-14.1 to ST-14.3: categories largest first, a negative last, zero lines
/// left out; above 6, the top 5 and the rest summed; Uncategorized apart.
pub(crate) fn rank_breakdown(
	expense_total: i64,
	lines: Vec<ReportCategory>,
) -> Result<CategoryBreakdown, CoreError> {
	let uncategorized = lines
		.iter()
		.find(|line| line.category_id.is_none() && line.total != 0)
		.cloned();
	let mut ranked: Vec<ReportCategory> = lines
		.into_iter()
		.filter(|line| line.category_id.is_some() && line.total != 0)
		.collect();
	ranked.sort_by(|a, b| match b.total.cmp(&a.total) {
		Ordering::Equal => name_key(&a.name)
			.cmp(&name_key(&b.name))
			.then_with(|| a.category_id.cmp(&b.category_id)),
		order => order,
	});
	let rest = if ranked.len() > BREAKDOWN_IN_FULL {
		ranked.split_off(BREAKDOWN_IN_FULL - 1)
	} else {
		Vec::new()
	};
	let everything_else = if rest.is_empty() {
		None
	} else {
		let total = rest.iter().try_fold(Money::ZERO, |sum, line| {
			sum.checked_add(Money::from_minor(line.total))
		})?;
		Some(EverythingElse {
			count: rest.len() as u32,
			total: total.minor(),
		})
	};
	Ok(CategoryBreakdown {
		expense_total,
		shown: ranked,
		everything_else,
		uncategorized,
	})
}

fn category_breakdown(
	budget: &BudgetData,
	classification: &Classification,
	period: Period,
) -> Result<CategoryBreakdown, CoreError> {
	let report = reports::net_profit(budget, classification, period)?;
	let lines = report
		.expenses
		.categories
		.iter()
		.map(|line| report_category(budget, line))
		.collect();
	rank_breakdown(report.expenses.total.minor(), lines)
}

#[uniffi::export]
impl Session {
	/// v20 (ST-14): the Expenses line of Net Profit for an inclusive
	/// `YYYY-MM-DD` range, by category, ranked and summed in the core.
	pub async fn spending_by_category(
		&self,
		first: String,
		last: String,
		cancel: Arc<CancelHandle>,
	) -> Result<CategoryBreakdown, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			core.report(cancel, |budget, classification| {
				category_breakdown(budget, classification, period(&first, &last)?)
			})
		})
		.await
	}
}

#[cfg(test)]
mod tests {
	use super::*;
	use crate::reports::ReportLabels;

	fn line(name: &str, total: i64) -> ReportCategory {
		ReportCategory {
			category_id: Some(name.to_lowercase()),
			name: name.to_owned(),
			group_id: None,
			group_name: None,
			labels: ReportLabels {
				hidden: false,
				archived: false,
				deleted: false,
				closed_goal: false,
				needs_review: false,
			},
			total,
			count: 1,
		}
	}

	fn uncategorized(total: i64) -> ReportCategory {
		ReportCategory {
			category_id: None,
			name: String::new(),
			labels: ReportLabels {
				needs_review: true,
				..line("", 0).labels
			},
			..line("", total)
		}
	}

	fn breakdown(lines: Vec<ReportCategory>) -> CategoryBreakdown {
		let total = lines.iter().map(|l| l.total).sum();
		rank_breakdown(total, lines).unwrap()
	}

	fn example1() -> Vec<ReportCategory> {
		vec![
			line("Rent", 150_000),
			line("Groceries", 41_200),
			line("Utilities", 12_000),
			line("Gas", 10_000),
			line("Dining out", 5_000),
			line("Fun Money", 4_500),
			line("Gifts", 2_500),
		]
	}

	fn names(b: &CategoryBreakdown) -> Vec<(&str, i64)> {
		b.shown.iter().map(|l| (l.name.as_str(), l.total)).collect()
	}

	fn adds_up(b: &CategoryBreakdown) {
		let shown: i64 = b.shown.iter().map(|l| l.total).sum();
		let rest = b.everything_else.map_or(0, |e| e.total);
		let unc = b.uncategorized.as_ref().map_or(0, |u| u.total);
		assert_eq!(shown + rest + unc, b.expense_total);
	}

	#[test]
	fn ex1_more_than_6_lines() {
		let b = breakdown(example1());
		assert_eq!(b.expense_total, 225_200);
		assert_eq!(
			names(&b),
			[
				("Rent", 150_000),
				("Groceries", 41_200),
				("Utilities", 12_000),
				("Gas", 10_000),
				("Dining out", 5_000)
			]
		);
		assert_eq!(
			b.everything_else,
			Some(EverythingElse {
				count: 2,
				total: 7_000
			})
		);
		adds_up(&b);
	}

	#[test]
	fn ex2_exactly_6_categories() {
		let b = breakdown(example1()[..6].to_vec());
		assert_eq!(b.shown.len(), 6);
		assert_eq!(b.everything_else, None);
		adds_up(&b);
	}

	#[test]
	fn ex3_a_negative_line_falls_into_everything_else() {
		let mut lines: Vec<_> = ["A", "B", "C", "D", "E", "F"]
			.iter()
			.enumerate()
			.map(|(i, n)| line(n, 100_000 - 10_000 * i as i64))
			.collect();
		lines.push(line("Dining out", -8_000));
		let b = breakdown(lines);
		assert_eq!(b.expense_total, 442_000);
		assert_eq!(
			b.everything_else,
			Some(EverythingElse {
				count: 2,
				total: 42_000
			})
		);
		adds_up(&b);
	}

	#[test]
	fn ex4_uncategorized_and_deleted() {
		let b = breakdown(vec![
			line("Groceries", 41_200),
			line("Gas", 10_000),
			line("Dining out", 5_000),
			line("Old Gym", 1_200),
			uncategorized(-4_000),
		]);
		assert_eq!(b.expense_total, 53_400);
		assert_eq!(b.shown.len(), 4);
		assert_eq!(b.uncategorized.as_ref().map(|u| u.total), Some(-4_000));
		adds_up(&b);
	}

	#[test]
	fn ex5_ties_go_to_the_folded_name() {
		let b = breakdown(vec![
			line("Rent", 150_000),
			line("Groceries", 41_200),
			line("Utilities", 12_000),
			line("Gas", 10_000),
			line("Dining out", 5_000),
			line("Coffee", 5_000),
			line("Gifts", 2_500),
		]);
		assert!(b.shown.iter().any(|l| l.name == "Coffee"));
		assert!(!b.shown.iter().any(|l| l.name == "Dining out"));
	}

	#[test]
	fn ex6_and_8_zero_lines_are_left_out() {
		let b = breakdown(vec![line("Groceries", 41_200), line("Dining out", 0)]);
		assert_eq!(names(&b), [("Groceries", 41_200)]);
		let empty = breakdown(vec![line("Dining out", 0)]);
		assert!(
			empty.shown.is_empty()
				&& empty.everything_else.is_none()
				&& empty.uncategorized.is_none()
		);
		assert!(breakdown(Vec::new()).shown.is_empty());
	}

	#[test]
	fn ex12_uncategorized_sits_outside_the_limit() {
		let mut lines = example1();
		lines.push(uncategorized(3_000));
		let b = breakdown(lines);
		assert_eq!(
			b.everything_else,
			Some(EverythingElse {
				count: 2,
				total: 7_000
			})
		);
		assert_eq!(b.uncategorized.as_ref().map(|u| u.total), Some(3_000));
		adds_up(&b);
	}

	#[test]
	fn an_overflowing_everything_else_is_an_error() {
		let tail = vec![
			line("A", 900),
			line("B", 800),
			line("C", 700),
			line("D", 600),
			line("E", 500),
			line("F", i64::MIN + 1),
			line("G", i64::MIN + 1),
		];
		assert!(
			rank_breakdown(0, tail).is_err(),
			"two near-minimum lines overflow the Everything else sum"
		);
	}

	#[test]
	fn the_fixtures_breakdown_adds_up_to_its_expenses() {
		let (_scratch, core) = crate::test_support::imported("all-features");
		let b = core
			.report(
				&veritas_session::CancelToken::default(),
				|budget, classification| {
					category_breakdown(budget, classification, period("2026-01-01", "2026-12-31")?)
				},
			)
			.unwrap();
		assert!(b.shown.len() <= BREAKDOWN_IN_FULL);
		adds_up(&b);
		assert_ne!(b.expense_total, 0);
	}
}
