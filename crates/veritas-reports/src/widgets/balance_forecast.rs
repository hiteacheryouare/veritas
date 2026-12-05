//! The balance forecast card (`BalanceForecastCard.tsx`,
//! `balanceForecastChartData.ts`, `balanceForecastRange.ts` and
//! `balanceForecastSeries.ts`): `forecast/generate` once per comparison line,
//! over whole months or from today, then each line's combined balance per day
//! or at the end of each month, and what drives the first line
//! (`forecast-contributors.ts`).

use std::cmp::Ordering;
use std::collections::{BTreeMap, BTreeSet, HashMap};

use chrono::{Datelike, Months, NaiveDate};
use veritas_domain::{BudgetData, BudgetType, CivilDate, CoreError, Money, ScheduleId, YearMonth};
use veritas_engine::EnvelopeSheet;

use super::forecast::{
	Forecast, ForecastPoint, ForecastRequest, ForecastSource, generate_forecast, last_of_month,
	live_account_ids,
};
use super::{TimeRange, calculate_time_range};
use crate::json::Json;
use crate::report_eval::locale_compare;
use crate::report_query::{day, parse_date};

/// `MAX_FORECAST_SERIES`: the most lines Actual's editor adds. A file that
/// holds more still draws every one.
pub const MAX_FORECAST_SERIES: usize = 4;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ForecastGranularity {
	Daily,
	Monthly,
}

/// One point on the card's line: `yyyy-MM` when monthly, `yyyy-MM-dd` when
/// daily.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ForecastChartPoint {
	pub date: String,
	pub balance: Money,
}

/// One comparison line (`ForecastChartLine`). Every line shares the card's
/// dates, so `points` is either empty or one point per date drawn.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ForecastLine {
	pub id: String,
	/// The saved name, trimmed, or "Line {n}" when it is blank.
	pub name: String,
	pub points: Vec<ForecastChartPoint>,
	/// The lowest point, the first on a tie, even when it is the last.
	pub lowest: Option<ForecastChartPoint>,
}

/// One schedule's occurrences on one side (`ForecastContributor`).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ForecastContributor {
	pub schedule: ScheduleId,
	/// Empty for a bill with no name, which the panel shows as "Unnamed
	/// schedule".
	pub name: String,
	pub amount: Money,
	pub count: usize,
	pub is_transfer: bool,
	pub is_accountless: bool,
}

/// How many contributors a table lists before "Show all"
/// (`ForecastContributorsTable.tsx:28-29`).
pub const CONTRIBUTORS_SHOWN: usize = 5;

/// The rows past the first `CONTRIBUTORS_SHOWN`, as the table's "Other {n}
/// schedules" line rolls them up.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ContributorRest {
	pub schedules: usize,
	pub occurrences: usize,
	pub amount: Money,
}

/// One side of the panel, inflows or outflows: its rows largest first, then
/// by name and schedule id, their total, and the roll-up past the rows shown.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ContributorSide {
	pub rows: Vec<ForecastContributor>,
	pub total: Money,
	pub rest: Option<ContributorRest>,
}

impl ContributorSide {
	/// Rows already in the panel's order.
	pub fn new(rows: Vec<ForecastContributor>) -> Result<ContributorSide, CoreError> {
		let rest = match rows.get(CONTRIBUTORS_SHOWN..) {
			Some(rest) if !rest.is_empty() => Some(ContributorRest {
				schedules: rest.len(),
				occurrences: rest.iter().map(|row| row.count).sum(),
				amount: Money::checked_sum(rest.iter().map(|row| row.amount))?,
			}),
			_ => None,
		};
		Ok(ContributorSide {
			total: Money::checked_sum(rows.iter().map(|row| row.amount))?,
			rows,
			rest,
		})
	}
}

/// `summarizeForecastContributors`. `opening + recorded + scheduled` is
/// always `ending`, and `scheduled` is the two sides' totals.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ForecastContributors {
	pub opening: Money,
	pub recorded: Money,
	pub scheduled: Money,
	pub ending: Money,
	pub inflows: ContributorSide,
	pub outflows: ContributorSide,
	/// Transfer occurrences whose legs cancel out.
	pub internal_transfers: usize,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BalanceForecastCard {
	pub range: TimeRange,
	/// `monthsFromToday` applies: the range is today through the day before
	/// the anniversary, and `range` holds days.
	pub from_today: bool,
	pub source: ForecastSource,
	pub granularity: ForecastGranularity,
	pub zero_based: bool,
	/// False when there is nothing to draw, and the card shows its empty
	/// message instead of a line.
	pub has_forecast: bool,
	/// The first line, which the headline figures and the footer describe.
	pub points: Vec<ForecastChartPoint>,
	/// The first line's lowest point (the first, on a tie) when it isn't
	/// its last point, which is all the card shows it for.
	pub low: Option<ForecastChartPoint>,
	/// The first line's bill occurrences on the days drawn, each counted
	/// once across accounts and transfer legs.
	pub scheduled: usize,
	/// The card has filters, and they apply (not with the tracking source).
	pub filtered: bool,
	/// The point for today (daily) or this month (monthly), where the card
	/// draws its today line.
	pub today: Option<usize>,
	/// The comparison lines, first line included. Empty when the card has no
	/// `series`, and then `points` is the only line.
	pub lines: Vec<ForecastLine>,
	/// What drives the forecast. Only when the card has no `series`, on the
	/// schedules source.
	pub contributors: Option<ForecastContributors>,
}

fn is_month(text: &str) -> bool {
	text.len() == 7 && YearMonth::parse(text).is_ok()
}

fn month_of(text: &str) -> Result<YearMonth, CoreError> {
	text.get(..7)
		.map(YearMonth::parse)
		.unwrap_or_else(|| Err(CoreError::Invalid(format!("a card month {text:?}"))))
}

/// A bound as a day: a month's first or last day, or the day itself.
fn day_of(text: &str, last: bool) -> Result<NaiveDate, CoreError> {
	if is_month(text) {
		let month = month_of(text)?;
		return if last {
			last_of_month(month)
		} else {
			Ok(month.first_day().naive())
		};
	}
	parse_date(text).ok_or_else(|| CoreError::Invalid(format!("a card date {text:?}")))
}

/// `getForecastRangeFromToday`: today through the day before the
/// anniversary, which date-fns' `addMonths` clamps to a shorter month's last
/// day.
pub fn forecast_range_from_today(
	months: u32,
	today: NaiveDate,
) -> Result<(NaiveDate, NaiveDate), CoreError> {
	let end = today
		.checked_add_months(Months::new(months))
		.and_then(|anniversary| anniversary.pred_opt())
		.ok_or(CoreError::Overflow)?;
	Ok((today, end))
}

/// A JavaScript `Date` built from a month index and a day that may overflow
/// into later months, as `setMonth` and `setDate` build one.
fn js_date(year: i32, month0: i64, day: u32) -> Result<NaiveDate, CoreError> {
	let year = i64::from(year) + month0.div_euclid(12);
	let month = u32::try_from(month0.rem_euclid(12) + 1).map_err(|_| CoreError::Overflow)?;
	let first = i32::try_from(year)
		.ok()
		.and_then(|year| NaiveDate::from_ymd_opt(year, month, 1))
		.ok_or(CoreError::Overflow)?;
	first
		.checked_add_days(chrono::Days::new(u64::from(day.saturating_sub(1))))
		.ok_or(CoreError::Overflow)
}

fn calendar_months(later: NaiveDate, earlier: NaiveDate) -> i64 {
	(i64::from(later.year()) - i64::from(earlier.year())) * 12 + i64::from(later.month())
		- i64::from(earlier.month())
}

fn is_last_day_of_month(date: NaiveDate) -> bool {
	date.succ_opt()
		.is_none_or(|next| next.month() != date.month())
}

fn sign_of(ordering: Ordering) -> i64 {
	match ordering {
		Ordering::Less => -1,
		Ordering::Equal => 0,
		Ordering::Greater => 1,
	}
}

/// date-fns' `differenceInMonths`, the number of full months, with its own
/// handling of February and of month ends.
fn difference_in_months(later: NaiveDate, earlier: NaiveDate) -> Result<i64, CoreError> {
	let sign = sign_of(later.cmp(&earlier));
	let difference = calendar_months(later, earlier).abs();
	if difference < 1 {
		return Ok(0);
	}
	let mut working = later;
	if working.month0() == 1 && working.day() > 27 {
		working = js_date(working.year(), 1, 30)?;
	}
	working = js_date(
		working.year(),
		i64::from(working.month0()) - sign * difference,
		working.day(),
	)?;
	let mut not_full = sign_of(working.cmp(&earlier)) == -sign;
	if is_last_day_of_month(later) && difference == 1 && later > earlier {
		not_full = false;
	}
	Ok(sign * (difference - i64::from(not_full)))
}

/// `getForecastRangeMonths`: how many months the editor reads back for a
/// range, at least 1. Full months through the inclusive end when both
/// bounds are days, calendar months touched otherwise.
pub fn forecast_range_months(start: &str, end: &str) -> Result<i64, CoreError> {
	let months = if !is_month(start) && !is_month(end) {
		let after_end = day_of(end, false)?.succ_opt().ok_or(CoreError::Overflow)?;
		difference_in_months(after_end, day_of(start, false)?)?
	} else {
		calendar_months(
			month_of(end)?.first_day().naive(),
			month_of(start)?.first_day().naive(),
		) + 1
	};
	Ok(months.max(1))
}

/// `meta.monthsFromToday` when Actual honors it: a whole number above 0, on
/// the schedules source only.
fn months_from_today(meta: Option<&Json>, source: ForecastSource) -> Option<f64> {
	let months = meta?.get("monthsFromToday")?.as_f64()?;
	(source == ForecastSource::Schedules
		&& months.is_finite()
		&& months.fract() == 0.0
		&& months > 0.0)
		.then_some(months)
}

/// `resolveBalanceForecastRange`: the range shown, whether it starts today,
/// and the days asked of `forecast/generate`.
fn resolve_range(
	meta: Option<&Json>,
	source: ForecastSource,
	today: NaiveDate,
) -> Result<(TimeRange, bool, NaiveDate, NaiveDate), CoreError> {
	if let Some(months) = months_from_today(meta, source) {
		let months = u32::try_from(months as i64)
			.map_err(|_| CoreError::Invalid("the forecast card's months from today".to_owned()))?;
		let (start, end) = forecast_range_from_today(months, today)?;
		let range = TimeRange {
			start: day(start),
			end: day(end),
			mode: "static".to_owned(),
		};
		return Ok((range, true, start, end));
	}
	let field = |name: &str| {
		meta.and_then(|meta| meta.get(name))
			.filter(|value| !matches!(value, Json::Null))
	};
	let legacy;
	let frame = match field("timeFrame") {
		Some(frame) => frame,
		None => {
			let mut entries = vec![("mode".to_owned(), Json::String("static".to_owned()))];
			for (key, name) in [("start", "startDate"), ("end", "endDate")] {
				if let Some(value) = field(name) {
					entries.push((key.to_owned(), value.clone()));
				}
			}
			legacy = Json::Object(entries);
			&legacy
		}
	};
	let this_month = CivilDate::from(today).year_month();
	let default_start = this_month.to_string();
	let default_end = this_month.offset(11)?.to_string();
	let range = calculate_time_range(
		Some(frame),
		Some((&default_start, &default_end, "static")),
		None,
		today,
	);
	let start = month_of(&range.start)?.first_day().naive();
	let end = last_of_month(month_of(&range.end)?)?;
	Ok((range, false, start, end))
}

/// Each date's accounts summed, the last point of an account winning when
/// `key` puts several in one bucket.
fn combined(
	forecast: &Forecast,
	key: impl Fn(NaiveDate) -> String,
) -> Result<BTreeMap<String, Money>, CoreError> {
	let mut by_key: BTreeMap<String, BTreeMap<&str, Money>> = BTreeMap::new();
	for point in &forecast.points {
		by_key
			.entry(key(point.date))
			.or_default()
			.insert(point.account.as_str(), point.balance);
	}
	by_key
		.into_iter()
		.map(|(key, balances)| Ok((key, Money::checked_sum(balances.into_values())?)))
		.collect()
}

/// `getForecastRange`: whole months when monthly, and a day-shaped bound
/// kept exact when daily.
fn shown_days(
	range: &TimeRange,
	granularity: ForecastGranularity,
) -> Result<(NaiveDate, NaiveDate), CoreError> {
	let exact = |text: &str| granularity == ForecastGranularity::Daily && !is_month(text);
	let start = if exact(&range.start) {
		day_of(&range.start, false)?
	} else {
		month_of(&range.start)?.first_day().naive()
	};
	let end = if exact(&range.end) {
		day_of(&range.end, true)?
	} else {
		last_of_month(month_of(&range.end)?)?
	};
	Ok((start, end))
}

/// `buildBalanceForecastChartData`.
fn chart(
	forecast: &Forecast,
	range: &TimeRange,
	granularity: ForecastGranularity,
) -> Result<Vec<ForecastChartPoint>, CoreError> {
	if forecast.points.is_empty() {
		return Ok(Vec::new());
	}
	let mut points = Vec::new();
	match granularity {
		ForecastGranularity::Daily => {
			let by_day = combined(forecast, day)?;
			let (start, end) = shown_days(range, granularity)?;
			let first = day(start);
			let mut running = by_day
				.range(..first)
				.next_back()
				.map_or(Money::ZERO, |(_, balance)| *balance);
			for date in start.iter_days().take_while(|date| *date <= end) {
				let date = day(date);
				if let Some(balance) = by_day.get(&date) {
					running = *balance;
				}
				points.push(ForecastChartPoint {
					date,
					balance: running,
				});
			}
		}
		ForecastGranularity::Monthly => {
			let by_month = combined(forecast, |date| date.format("%Y-%m").to_string())?;
			let mut running = Money::ZERO;
			let last = month_of(&range.end)?;
			let mut month = month_of(&range.start)?;
			while month <= last {
				let key = month.to_string();
				if let Some(balance) = by_month.get(&key) {
					running = *balance;
				}
				points.push(ForecastChartPoint {
					date: key,
					balance: running,
				});
				month = month.offset(1)?;
			}
		}
	}
	Ok(points)
}

/// `getLowestChartDataPoint`: the first point with the lowest balance.
fn lowest(points: &[ForecastChartPoint]) -> Option<&ForecastChartPoint> {
	points
		.iter()
		.fold(None, |low: Option<&ForecastChartPoint>, point| match low {
			Some(low) if point.balance >= low.balance => Some(low),
			_ => Some(point),
		})
}

/// `countForecastScheduledOccurrences`: distinct (bill date, bill) pairs on
/// the days drawn, so a transfer's two legs count once even when a rule
/// moved one of them.
fn scheduled_count(
	forecast: &Forecast,
	range: &TimeRange,
	granularity: ForecastGranularity,
) -> Result<usize, CoreError> {
	let (start, end) = shown_days(range, granularity)?;
	let mut seen = BTreeSet::new();
	for point in &forecast.points {
		if point.date < start || point.date > end {
			continue;
		}
		for bill in &point.bills {
			seen.insert((bill.occurrence_date, &bill.schedule));
		}
	}
	Ok(seen.len())
}

/// `summarizeForecastContributors` over the points inside `[start, end]`.
/// `None` when there are no such points or one has no recorded amount.
fn contributors(
	points: &[ForecastPoint],
	start: NaiveDate,
	end: NaiveDate,
) -> Result<Option<ForecastContributors>, CoreError> {
	let points: Vec<&ForecastPoint> = points
		.iter()
		.filter(|point| point.date >= start && point.date <= end)
		.collect();
	if points.is_empty() || points.iter().any(|point| point.recorded.is_none()) {
		return Ok(None);
	}
	let mut opening: HashMap<&str, (NaiveDate, Money)> = HashMap::new();
	let mut ending: HashMap<&str, (NaiveDate, Money)> = HashMap::new();
	let mut keys: Vec<(&ScheduleId, NaiveDate)> = Vec::new();
	let mut occurrences: HashMap<(&ScheduleId, NaiveDate), ForecastContributor> = HashMap::new();
	let mut recorded = Money::ZERO;
	for point in &points {
		let entered = point.recorded.unwrap_or(Money::ZERO);
		recorded = recorded.checked_add(entered)?;
		if opening
			.get(point.account.as_str())
			.is_none_or(|(date, _)| point.date < *date)
		{
			let billed = Money::checked_sum(point.bills.iter().map(|bill| bill.amount))?;
			let before = point.balance.checked_sub(entered)?.checked_sub(billed)?;
			opening.insert(point.account.as_str(), (point.date, before));
		}
		if ending
			.get(point.account.as_str())
			.is_none_or(|(date, _)| point.date > *date)
		{
			ending.insert(point.account.as_str(), (point.date, point.balance));
		}
		for bill in &point.bills {
			let key = (&bill.schedule, bill.occurrence_date);
			match occurrences.get_mut(&key) {
				Some(occurrence) => {
					occurrence.amount = occurrence.amount.checked_add(bill.amount)?;
					occurrence.is_transfer |= bill.is_transfer;
					occurrence.is_accountless |= bill.is_accountless;
				}
				None => {
					keys.push(key);
					occurrences.insert(
						key,
						ForecastContributor {
							schedule: bill.schedule.clone(),
							name: bill.schedule_name.clone(),
							amount: bill.amount,
							count: 1,
							is_transfer: bill.is_transfer,
							is_accountless: bill.is_accountless,
						},
					);
				}
			}
		}
	}

	let mut sides: Vec<(ScheduleId, bool)> = Vec::new();
	let mut groups: HashMap<(ScheduleId, bool), ForecastContributor> = HashMap::new();
	let mut internal_transfers = 0;
	for key in keys {
		let Some(occurrence) = occurrences.remove(&key) else {
			continue;
		};
		if occurrence.amount == Money::ZERO {
			if occurrence.is_transfer {
				internal_transfers += 1;
			}
			continue;
		}
		let side = (occurrence.schedule.clone(), occurrence.amount > Money::ZERO);
		match groups.get_mut(&side) {
			Some(group) => {
				group.amount = group.amount.checked_add(occurrence.amount)?;
				group.count += 1;
				group.is_transfer |= occurrence.is_transfer;
				group.is_accountless |= occurrence.is_accountless;
			}
			None => {
				sides.push(side.clone());
				groups.insert(side, occurrence);
			}
		}
	}
	let mut all: Vec<ForecastContributor> = sides
		.iter()
		.filter_map(|side| groups.remove(side))
		.collect();
	all.sort_by(|a, b| {
		b.amount
			.minor()
			.unsigned_abs()
			.cmp(&a.amount.minor().unsigned_abs())
			.then_with(|| locale_compare(&a.name, &b.name))
			.then_with(|| locale_compare(a.schedule.as_str(), b.schedule.as_str()))
	});
	let scheduled = Money::checked_sum(all.iter().map(|contributor| contributor.amount))?;
	let (inflows, outflows): (Vec<_>, Vec<_>) = all
		.into_iter()
		.partition(|contributor| contributor.amount > Money::ZERO);
	Ok(Some(ForecastContributors {
		opening: Money::checked_sum(opening.into_values().map(|(_, balance)| balance))?,
		recorded,
		scheduled,
		ending: Money::checked_sum(ending.into_values().map(|(_, balance)| balance))?,
		inflows: ContributorSide::new(inflows)?,
		outflows: ContributorSide::new(outflows)?,
		internal_transfers,
	}))
}

fn account_list(value: Option<&Json>, what: &str) -> Result<Option<Vec<String>>, CoreError> {
	let invalid = || CoreError::Invalid(format!("the forecast card's {what}"));
	match value {
		None => Ok(None),
		Some(Json::Array(ids)) => ids
			.iter()
			.map(|id| id.as_str().map(str::to_owned).ok_or_else(invalid))
			.collect::<Result<Vec<_>, _>>()
			.map(Some),
		Some(_) => Err(invalid()),
	}
}

fn conditions_of(value: Option<&Json>) -> &[Json] {
	value.and_then(Json::as_array).unwrap_or_default()
}

/// One saved comparison line.
struct SeriesLine<'a> {
	id: String,
	name: String,
	accounts: Option<Vec<String>>,
	conditions: &'a [Json],
	any: bool,
}

/// The words a problem card uses for line `index`: "Line 2", with its
/// name when it has one.
fn line_label(index: usize, line: &Json) -> String {
	match line
		.get("name")
		.and_then(Json::as_str)
		.map(str::trim)
		.filter(|name| !name.is_empty())
	{
		Some(name) => format!("Line {} (\"{name}\")", index + 1),
		None => format!("Line {}", index + 1),
	}
}

/// `meta.series`, with each blank name read as "Line {n}". `None` when the
/// card has no lines or draws the tracking budget. A line Actual's card
/// would throw on is refused with a message naming it; `meta` is never
/// changed.
fn series_lines(
	meta: Option<&Json>,
	source: ForecastSource,
) -> Result<Option<Vec<SeriesLine<'_>>>, CoreError> {
	let Some(lines) = meta
		.and_then(|meta| meta.get("series"))
		.and_then(Json::as_array)
		.filter(|lines| !lines.is_empty() && source == ForecastSource::Schedules)
	else {
		return Ok(None);
	};
	lines
		.iter()
		.enumerate()
		.map(|(index, line)| {
			let refuse = |problem: &str| {
				CoreError::Invalid(format!(
					"{} {problem}, so this card can't be drawn.",
					line_label(index, line)
				))
			};
			let id = match line.get("id") {
				Some(Json::String(id)) => id.clone(),
				Some(other) => other.stringify(),
				None => String::new(),
			};
			let name = line
				.get("name")
				.and_then(Json::as_str)
				.ok_or_else(|| refuse("has no name"))?
				.trim();
			let accounts = match line.get("accounts") {
				None => None,
				Some(Json::Null) => return Err(refuse("has its accounts set to null")),
				value => account_list(value, "line accounts")
					.map_err(|_| refuse("lists accounts Veritas can't read"))?,
			};
			Ok(SeriesLine {
				id,
				name: if name.is_empty() {
					format!("Line {}", index + 1)
				} else {
					name.to_owned()
				},
				accounts,
				conditions: conditions_of(line.get("conditions")),
				any: line.get("conditionsOp").and_then(Json::as_str) == Some("or"),
			})
		})
		.collect::<Result<Vec<_>, _>>()
		.map(Some)
}

struct CardRequests<'a> {
	range: TimeRange,
	from_today: bool,
	source: ForecastSource,
	/// The card's own filters, which its footer reports.
	filtered: bool,
	series: Option<Vec<SeriesLine<'a>>>,
	/// One request per line, keyed by the line's id (`balance` for a card
	/// without lines).
	requests: Vec<(String, ForecastRequest<'a>)>,
}

/// The `forecast/generate` requests the card makes for its meta
/// (`buildBalanceForecastSeriesRequests`, `useBalanceForecast.ts:102-122`).
fn card_requests<'a>(
	budget: &BudgetData,
	meta: Option<&'a Json>,
	today: NaiveDate,
) -> Result<CardRequests<'a>, CoreError> {
	let field = |name: &str| meta.and_then(|meta| meta.get(name));
	let source = if field("source").and_then(Json::as_str) == Some("tracking-budget")
		&& budget.budget_type == BudgetType::Tracking
	{
		ForecastSource::TrackingBudget
	} else {
		ForecastSource::Schedules
	};
	let tracking = source == ForecastSource::TrackingBudget;
	let (range, from_today, start, end) = resolve_range(meta, source, today)?;
	let series = series_lines(meta, source)?;
	let requests = match &series {
		Some(lines) => lines
			.iter()
			.map(|line| {
				let request = ForecastRequest {
					accounts: line.accounts.clone(),
					conditions: line.conditions,
					any: line.any,
					start,
					end,
					include_accountless: line.accounts.is_none(),
					source,
				};
				(line.id.clone(), request)
			})
			.collect(),
		None => {
			let accounts = match field("accounts") {
				None | Some(Json::Null) => None,
				value => account_list(value, "accounts")?,
			};
			let request = ForecastRequest {
				accounts: Some(accounts.unwrap_or_else(|| live_account_ids(budget))),
				conditions: if tracking {
					&[]
				} else {
					conditions_of(field("conditions"))
				},
				any: !tracking && field("conditionsOp").and_then(Json::as_str) == Some("or"),
				start,
				end,
				include_accountless: !tracking && field("accounts").is_none(),
				source,
			};
			vec![("balance".to_owned(), request)]
		}
	};
	Ok(CardRequests {
		range,
		from_today,
		source,
		filtered: !tracking && !conditions_of(field("conditions")).is_empty(),
		series,
		requests,
	})
}

/// What `forecast/generate` returns for each request the card makes for
/// `meta`, keyed by line id.
pub fn card_forecast(
	budget: &BudgetData,
	sheet: &EnvelopeSheet,
	meta: Option<&Json>,
	today: NaiveDate,
) -> Result<Vec<(String, Forecast)>, CoreError> {
	card_requests(budget, meta, today)?
		.requests
		.into_iter()
		.map(|(id, request)| Ok((id, generate_forecast(budget, sheet, &request, today)?)))
		.collect()
}

/// The balance forecast card for `meta`, as of `today`.
pub fn balance_forecast_card(
	budget: &BudgetData,
	sheet: &EnvelopeSheet,
	meta: Option<&Json>,
	today: NaiveDate,
) -> Result<BalanceForecastCard, CoreError> {
	let card = card_requests(budget, meta, today)?;
	let field = |name: &str| meta.and_then(|meta| meta.get(name));
	let granularity = match field("granularity").and_then(Json::as_str) {
		Some("Daily") => ForecastGranularity::Daily,
		_ => ForecastGranularity::Monthly,
	};
	let mut forecasts = Vec::with_capacity(card.requests.len());
	for (id, request) in &card.requests {
		forecasts.push((id, generate_forecast(budget, sheet, request, today)?));
	}
	let first = forecasts
		.first()
		.map(|(_, forecast)| forecast)
		.ok_or_else(|| CoreError::Invalid("a forecast card with no lines".to_owned()))?;
	let points = chart(first, &card.range, granularity)?;
	let low = lowest(&points)
		.filter(|low| points.last().is_some_and(|last| last.date != low.date))
		.cloned();
	let lines = match &card.series {
		None => Vec::new(),
		Some(series) => forecasts
			.iter()
			.map(|(id, forecast)| {
				let points = chart(forecast, &card.range, granularity)?;
				Ok(ForecastLine {
					id: (*id).clone(),
					name: series
						.iter()
						.find(|line| line.id == **id)
						.map(|line| line.name.clone())
						.unwrap_or_default(),
					lowest: lowest(&points).cloned(),
					points,
				})
			})
			.collect::<Result<Vec<_>, CoreError>>()?,
	};
	let visible: Vec<&str> = if lines.is_empty() {
		points.iter().map(|point| point.date.as_str()).collect()
	} else {
		let dates: BTreeSet<&str> = lines
			.iter()
			.flat_map(|line| line.points.iter().map(|point| point.date.as_str()))
			.collect();
		dates.into_iter().collect()
	};
	let today_key = match granularity {
		ForecastGranularity::Daily => day(today),
		ForecastGranularity::Monthly => CivilDate::from(today).year_month().to_string(),
	};
	let (shown_start, shown_end) = shown_days(&card.range, granularity)?;
	let contributors = if card.series.is_none() && card.source == ForecastSource::Schedules {
		contributors(&first.points, shown_start, shown_end)?
	} else {
		None
	};
	Ok(BalanceForecastCard {
		scheduled: scheduled_count(first, &card.range, granularity)?,
		today: visible.iter().position(|date| *date == today_key),
		has_forecast: !visible.is_empty(),
		filtered: card.filtered,
		zero_based: field("yAxisBase").and_then(Json::as_str) == Some("Zero-Based"),
		points,
		low,
		range: card.range,
		from_today: card.from_today,
		source: card.source,
		granularity,
		lines,
		contributors,
	})
}

#[cfg(test)]
mod tests {
	use super::*;

	fn date(text: &str) -> NaiveDate {
		NaiveDate::parse_from_str(text, "%Y-%m-%d").unwrap()
	}

	/// `balanceForecastRange.test.ts`'s "forecast ranges from today" rows,
	/// plus PAR-6 rule 2's.
	#[test]
	fn a_range_from_today_ends_the_day_before_the_clamped_anniversary() {
		for (today, months, end) in [
			("2026-10-13", 3, "2027-01-12"),
			("2026-10-13", 6, "2027-04-12"),
			("2026-10-13", 12, "2027-10-12"),
			("2026-10-01", 6, "2027-03-31"),
			("2026-08-31", 6, "2027-02-27"),
			("2023-08-31", 6, "2024-02-28"),
			("2024-02-29", 12, "2025-02-27"),
			("2026-12-31", 3, "2027-03-30"),
			("2027-03-15", 3, "2027-06-14"),
			("2027-01-31", 1, "2027-02-27"),
			("2028-02-29", 12, "2029-02-27"),
		] {
			assert_eq!(
				forecast_range_from_today(months, date(today)).unwrap(),
				(date(today), date(end)),
				"{today} + {months}"
			);
			assert_eq!(
				forecast_range_months(today, end).unwrap(),
				i64::from(months),
				"{today} to {end}"
			);
		}
	}

	#[test]
	fn the_editor_reads_back_whole_months_for_days_and_calendar_months_otherwise() {
		for (start, end, months) in [
			("2026-10-21", "2027-04-20", 6),
			("2026-10-13", "2027-04-12", 6),
			("2026-10", "2027-03", 6),
			("2026-12", "2027-02", 3),
			("2026-10-21", "2026-10-21", 1),
			("2026-10-21", "2026-11-19", 1),
			("2026-10-21", "2026-11-21", 1),
			("2026-10", "2026-12-15", 3),
			("2026-10-31", "2026-12", 3),
		] {
			assert_eq!(
				forecast_range_months(start, end).unwrap(),
				months,
				"{start} to {end}"
			);
		}
	}

	#[test]
	fn months_from_today_is_honored_only_as_a_whole_number_above_zero_on_schedules() {
		let meta = |text: &str| Json::parse(text).unwrap();
		let today = date("2027-03-15");
		let frame = r#""timeFrame": {"start": "2026-01", "end": "2026-02", "mode": "static"}"#;
		let honored = meta(&format!(r#"{{"monthsFromToday": 3, {frame}}}"#));
		let (range, from_today, start, end) =
			resolve_range(Some(&honored), ForecastSource::Schedules, today).unwrap();
		assert!(from_today);
		assert_eq!(
			(range.start.as_str(), range.end.as_str()),
			("2027-03-15", "2027-06-14")
		);
		assert_eq!((start, end), (date("2027-03-15"), date("2027-06-14")));
		let (_, tracking, start, _) =
			resolve_range(Some(&honored), ForecastSource::TrackingBudget, today).unwrap();
		assert!(!tracking);
		assert_eq!(start, date("2026-01-01"));
		for ignored in ["0", "1.5", "-2", "\"3\"", "null", "1e400"] {
			let meta = meta(&format!(r#"{{"monthsFromToday": {ignored}, {frame}}}"#));
			let (range, from_today, start, end) =
				resolve_range(Some(&meta), ForecastSource::Schedules, today).unwrap();
			assert!(!from_today, "{ignored}");
			assert_eq!(range.start, "2026-01");
			assert_eq!((start, end), (date("2026-01-01"), date("2026-02-28")));
		}
		let whole = meta(r#"{"monthsFromToday": 3.0}"#);
		assert!(
			resolve_range(Some(&whole), ForecastSource::Schedules, today)
				.unwrap()
				.1
		);
	}

	fn point(on: &str, balance: i64, recorded: i64, bills: &[(&str, i64)]) -> ForecastPoint {
		ForecastPoint {
			date: date(on),
			balance: Money::from_minor(balance),
			account: "chk".to_owned(),
			account_name: "Checking".to_owned(),
			bills: bills
				.iter()
				.map(|(schedule, amount)| super::super::forecast::ForecastBill {
					amount: Money::from_minor(*amount),
					payee: String::new(),
					schedule: ScheduleId::new(*schedule),
					schedule_name: "Refund".to_owned(),
					occurrence_date: date(on),
					is_transfer: false,
					is_accountless: false,
				})
				.collect(),
			recorded: Some(Money::from_minor(recorded)),
		}
	}

	/// PAR-6 rule 4: the rows shown plus the "Other" line are the side's
	/// total, to the cent. Never plugged.
	#[test]
	fn the_roll_up_past_five_rows_closes_to_the_cent() {
		let row = |id: &str, amount: i64, count: usize| ForecastContributor {
			schedule: ScheduleId::new(id),
			name: id.to_owned(),
			amount: Money::from_minor(amount),
			count,
			is_transfer: false,
			is_accountless: false,
		};
		let side = ContributorSide::new(vec![
			row("a", -90_000, 1),
			row("b", -80_000, 1),
			row("c", -70_000, 1),
			row("d", -60_000, 1),
			row("e", -50_000, 1),
			row("f", -4_000, 2),
			row("g", -3_000, 1),
		])
		.unwrap();
		assert_eq!(side.total, Money::from_minor(-357_000));
		assert_eq!(
			side.rest,
			Some(ContributorRest {
				schedules: 2,
				occurrences: 3,
				amount: Money::from_minor(-7_000),
			})
		);
		let shown = Money::checked_sum(
			side.rows
				.iter()
				.take(CONTRIBUTORS_SHOWN)
				.map(|row| row.amount),
		)
		.unwrap();
		assert_eq!(
			shown.checked_add(side.rest.unwrap().amount).unwrap(),
			side.total
		);
		let five = ContributorSide::new(vec![row("a", 1, 1); 5]).unwrap();
		assert_eq!(five.rest, None);
	}

	/// P6-5: a schedule whose direction a rule changed shows on both sides.
	#[test]
	fn a_schedule_rules_turn_around_shows_as_an_inflow_and_an_outflow() {
		let points = [
			point("2027-01-01", 10_000, 0, &[]),
			point("2027-01-10", 14_000, 0, &[("refund", 4_000)]),
			point("2027-01-20", 12_500, -500, &[("refund", -1_000)]),
		];
		let summary = contributors(&points, date("2027-01-01"), date("2027-01-31"))
			.unwrap()
			.unwrap();
		let side = |side: &ContributorSide| {
			side.rows
				.iter()
				.map(|row| (row.amount.minor(), row.count))
				.collect::<Vec<_>>()
		};
		assert_eq!(side(&summary.inflows), [(4_000, 1)]);
		assert_eq!(side(&summary.outflows), [(-1_000, 1)]);
		assert_eq!(summary.opening.minor(), 10_000);
		assert_eq!(summary.recorded.minor(), -500);
		assert_eq!(summary.scheduled.minor(), 3_000);
		assert_eq!(summary.ending.minor(), 12_500);
		let mut tracking = points.clone();
		tracking[1].recorded = None;
		assert_eq!(
			contributors(&tracking, date("2027-01-01"), date("2027-01-31")).unwrap(),
			None
		);
		assert_eq!(
			contributors(&points, date("2027-02-01"), date("2027-02-28")).unwrap(),
			None
		);
	}

	#[test]
	fn a_card_without_a_time_frame_reads_its_legacy_dates() {
		let meta = Json::parse(r#"{"startDate": "2025-11", "endDate": "2026-01"}"#).unwrap();
		let (range, _, start, end) =
			resolve_range(Some(&meta), ForecastSource::Schedules, date("2026-10-13")).unwrap();
		assert_eq!(
			(range.start.as_str(), range.end.as_str()),
			("2025-11", "2026-01")
		);
		assert_eq!((start, end), (date("2025-11-01"), date("2026-01-31")));
		let (range, ..) =
			resolve_range(None, ForecastSource::Schedules, date("2026-10-13")).unwrap();
		assert_eq!(
			(range.start.as_str(), range.end.as_str()),
			("2026-10", "2027-09")
		);
	}
}
