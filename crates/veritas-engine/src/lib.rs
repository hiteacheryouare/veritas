//! Envelope budget math identical to Actual's, the arithmetic evaluator, goals and moving budget between envelopes.

mod amount_field;
mod arithmetic;
mod budget_edits;
pub mod category_kinds;
mod envelope;
pub mod goals;
pub mod split;
mod to_budget;
mod withholding;

pub use amount_field::{
	AmountEdit, MAX_SAFE_MINOR, Rejection, amount_text, amount_to_minor, budget_edit_text,
	commit_amount, currency_text, currency_text_at, edit_text, js_round, other_format_hint,
	register_edit_text, single_operator_rule,
};
pub use arithmetic::{
	NumberFormat, currency_to_amount, eval_arithmetic, eval_expression, is_currency_symbol,
};
pub use budget_edits::{
	AverageSpan, BudgetEditor, BudgetWrites, CellWrite, Envelope, GoalColumns, HoldPlan,
};
pub use envelope::{
	BudgetRange, CategoryMonth, EnvelopeSheet, GroupMonth, MonthSheet, MonthSummary, SheetChange,
	latest_allocated_month,
};
pub use split::{SplitRow, split_evenly};
pub use to_budget::{Fill, FillReason, Skip, ToBudgetPlan, WithholdingPlan, WithholdingRow};
pub use withholding::{Paycheck, gross_split_paycheck};
