//! The transaction classification layer and every report built on it: Net Profit, Sankey, custom reports, statements and tax buckets.
//!
//! [`classify`] is the only place that decides what a row means. Every report
//! reads its [`Classification`] and never looks at `is_income` or `offbudget`.

mod balances;
mod card_period;
mod category_filter;
mod classify;
mod custom_report;
mod dashboard;
mod filter;
mod json;
mod net_profit;
mod own_cards;
mod period;
mod report_cards;
mod report_eval;
mod report_query;
mod report_ranges;
mod sankey;
mod standard;
mod statements;
mod tax;
mod widget_meta;
mod widgets;

pub use balances::{AccountBalance, NetWorthGap, Side, account_balances, net_worth, net_worth_gap};
pub use card_period::{CardDates, CardPeriod, MOST_LAST_MONTHS};
pub use classify::{
	AdjustmentSource, Classification, ClassifiedRow, Decision, Flags, Leg, Partner,
	RECONCILIATION_NOTE, classify, classify_on,
};
pub use custom_report::{BalanceType, CustomReport, GroupBy, Interval, SortBy};
pub use dashboard::{
	Dashboard, DashboardWidget, GRID_COLUMNS, WidgetContent, WidgetType, dashboard_widget,
	dashboards, place_widget,
};
pub use filter::TransactionFilter;
pub use json::Json;
pub use net_profit::{
	CategoryLabels, CategoryLine, GroupLine, Line, NetProfit, Section, group_lines, is_unreviewed,
	labels as category_labels, net_profit,
};
pub use own_cards::{
	add_own_card, duplicate_card, live_own_card, make_room_above, move_card_to_page,
	own_card_minimum_size, own_card_type, own_card_with, own_cards, page_of_card,
	parse_own_card_type, place_own_card, remove_own_card, set_own_card,
};
pub use period::{Period, months};
pub use report_cards::{
	AccountLine, CARD_ACCOUNTS, CardLine, DebtPaydown, EnvelopeLine, LoanLine, MoneyWent,
	UncountedPayment, card_rows, debt_paydown, has_open_goal, is_unsorted, money_went,
	pays_only_loans, purchases_in, unsorted_line,
};
pub use report_eval::{
	Balances, IntervalBalances, ReportData, ReportGroup, ReportInterval, Uncategorized,
	evaluate_report, evaluate_report_until,
};
pub use report_query::{QueryRow, normalise, report_range, report_rows, transaction_date_bounds};
pub use report_ranges::{EditorBounds, PickedEnd, picker_key, validate as validate_report_dates};
pub use sankey::{Flow, Node, NodeKind, Sankey, sankey};
pub use standard::{
	NetWorthPoint, net_profit_by_month, net_profit_by_month_until, net_worth_by_month,
	net_worth_by_month_until,
};
pub use statements::{
	AccountGroupSection, BalanceSheet, CashFlow, IncomeStatement, OwnersEquity, SheetLine,
	StatementGroup, TypeHeading, balance_sheet, cash_flow, cash_flow_by_month,
	cash_flow_by_month_until, income_statement, owners_equity, value_updated_on,
};
pub use tax::{
	Bucket, BucketTotal, Direction, Source, TaxRow, TaxRowText, TaxSummary, detail_csv,
	extract_tags, row_text, summary_csv, tax_summary,
};
pub use veritas_domain::{Placement, PlacementRule, placement};
pub use widget_meta::{
	AverageWindow, DEFAULT_MARKDOWN, FilterScope, ForecastLineSetting, SpendingDates, TimeFrame,
	WidgetControls, WidgetSettings, add_widget, check_conditions, condition, create_page,
	default_markdown_meta, delete_page, live_widget, move_page, parse_meta, read_settings,
	remove_widget, rename_page, set_widget_settings, widget_controls, write_settings,
};
pub use widgets::{
	AgeOfMoney, AgePoint, BalanceForecastCard, BudgetAnalysis, BudgetAnalysisMonth,
	CONTRIBUTORS_SHOWN, CalendarDay, CalendarMonth, CashFlowCard, ContributorRest, ContributorSide,
	Crossover, CrossoverPoint, DEFAULT_FORMULA, FORECAST_UNASSIGNED_ACCOUNT, FontSizeMode,
	Forecast, ForecastBill, ForecastChartPoint, ForecastContributor, ForecastContributors,
	ForecastGranularity, ForecastLine, ForecastLowest, ForecastPoint, ForecastRequest,
	ForecastSource, FormulaCard, FormulaError, FormulaErrorKind, FormulaValue, Granularity,
	MAX_FORECAST_SERIES, MonteCarloCard, MonteCarloChartPoint, NetWorthCard, NetWorthInterval,
	NetWorthPeriod, NetWorthStack, SankeyCard, SankeyColor, SankeyLabel, SankeyLayer, SankeyLink,
	SankeyMode, SankeyNode, SankeySort, Spending, SpendingDay, SpendingMode, SummaryContent,
	SummaryData, TimeRange, Trend, age_of_money, balance_forecast_card, budget_analysis,
	calculate_time_range, calendar, card_forecast, cash_flow_card, crossover,
	forecast_range_from_today, forecast_range_months, formula_card, generate_forecast, monte_carlo,
	monte_carlo_card, net_worth_card, sankey_card, sankey_height_limit, spending, summary,
};
