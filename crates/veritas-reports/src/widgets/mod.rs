//! The numbers behind Actual's dashboard cards, computed the way each card
//! and its spreadsheet compute them (`desktop-client/src/components/reports`).
//! Every function reads the widget's `meta` as Actual stores it.

mod age_of_money;
mod balance_forecast;
mod budget_analysis;
mod calendar;
mod cash_flow;
mod crossover;
mod forecast;
mod formula;
pub mod monte_carlo;
mod net_worth;
mod sankey;
mod spending;
mod summary;
mod time_frame;

pub use age_of_money::{AgeOfMoney, AgePoint, Granularity, Trend, age_of_money};
pub use balance_forecast::{
	BalanceForecastCard, CONTRIBUTORS_SHOWN, ContributorRest, ContributorSide, ForecastChartPoint,
	ForecastContributor, ForecastContributors, ForecastGranularity, ForecastLine,
	MAX_FORECAST_SERIES, balance_forecast_card, card_forecast, forecast_range_from_today,
	forecast_range_months,
};
pub use budget_analysis::{BudgetAnalysis, BudgetAnalysisMonth, budget_analysis};
pub use calendar::{CalendarDay, CalendarMonth, calendar};
pub use cash_flow::{CashFlowCard, cash_flow_card};
pub use crossover::{Crossover, CrossoverPoint, crossover};
pub use forecast::{
	FORECAST_UNASSIGNED_ACCOUNT, Forecast, ForecastBill, ForecastLowest, ForecastPoint,
	ForecastRequest, ForecastSource, generate_forecast,
};
pub use formula::{
	DEFAULT_FORMULA, FontSizeMode, FormulaCard, FormulaError, FormulaErrorKind, FormulaValue,
	formula_card,
};
pub use monte_carlo::{MonteCarloCard, MonteCarloChartPoint, monte_carlo_card};
pub use net_worth::{
	NetWorthCard, NetWorthInterval, NetWorthPeriod, NetWorthStack, net_worth_card,
};
pub use sankey::{
	SankeyCard, SankeyColor, SankeyLabel, SankeyLayer, SankeyLink, SankeyMode, SankeyNode,
	SankeySort, sankey_card, sankey_height_limit,
};
pub use spending::{Spending, SpendingDay, SpendingMode, spending};
pub use summary::{SummaryContent, SummaryData, summary};
pub use time_frame::{TimeRange, calculate_time_range};

use veritas_domain::{BudgetData, CoreError, LiveRow, LiveRows, Transaction};

use crate::filter::TransactionFilter;
use crate::json::Json;
use crate::report_query::is_row;

/// The widget's `conditions` and `conditionsOp`, as every filtered card reads
/// them.
pub(crate) fn meta_filter(meta: Option<&Json>) -> Result<TransactionFilter, CoreError> {
	conditions_filter(meta, "conditions", "conditionsOp")
}

pub(crate) fn conditions_filter(
	meta: Option<&Json>,
	conditions: &str,
	op: &str,
) -> Result<TransactionFilter, CoreError> {
	let list = meta
		.and_then(|meta| meta.get(conditions))
		.and_then(Json::as_array)
		.unwrap_or_default();
	let any = meta.and_then(|meta| meta.get(op)).and_then(Json::as_str) == Some("or");
	TransactionFilter::new(list, any)
}

/// The rows `q('transactions')` shows (split children inline, parents not)
/// that pass the filter.
pub(crate) fn filtered_rows<'a>(
	budget: &'a BudgetData,
	filter: &'a TransactionFilter,
) -> impl Iterator<Item = Result<&'a Transaction, CoreError>> + 'a {
	budget
		.transactions
		.values()
		.filter(move |row| is_row(budget, row))
		.filter_map(move |row| match filter.matches(budget, row) {
			Ok(true) => Some(Ok(row)),
			Ok(false) => None,
			Err(error) => Some(Err(error)),
		})
}

/// [`filtered_rows`] over rows already read, for the cards most dashboards
/// have several of.
pub(crate) fn passing<'a>(
	rows: &'a LiveRows,
	filter: &'a TransactionFilter,
) -> impl Iterator<Item = Result<&'a LiveRow<'a>, CoreError>> + 'a {
	passing_between(rows, filter, chrono::NaiveDate::MIN, chrono::NaiveDate::MAX)
}

/// [`passing`] limited to `start..=end`.
pub(crate) fn passing_between<'a>(
	rows: &'a LiveRows,
	filter: &'a TransactionFilter,
	start: chrono::NaiveDate,
	end: chrono::NaiveDate,
) -> impl Iterator<Item = Result<&'a LiveRow<'a>, CoreError>> + 'a {
	rows.rows()
		.iter()
		.filter(move |row| (start..=end).contains(&row.date))
		.filter_map(
			move |row| match filter.matches(rows.budget(), row.transaction) {
				Ok(true) => Some(Ok(row)),
				Ok(false) => None,
				Err(error) => Some(Err(error)),
			},
		)
}

/// `filtered_rows` limited to `start..=end`, checking the date before the
/// filter, which is the costly part.
pub(crate) fn filtered_rows_between<'a>(
	budget: &'a BudgetData,
	filter: &'a TransactionFilter,
	start: chrono::NaiveDate,
	end: chrono::NaiveDate,
) -> impl Iterator<Item = Result<&'a Transaction, CoreError>> + 'a {
	budget
		.transactions
		.values()
		.filter(move |row| (start..=end).contains(&row.date.naive()))
		.filter(move |row| is_row(budget, row))
		.filter_map(move |row| match filter.matches(budget, row) {
			Ok(true) => Some(Ok(row)),
			Ok(false) => None,
			Err(error) => Some(Err(error)),
		})
}
