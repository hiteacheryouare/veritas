use std::borrow::Cow;
use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CategoryKind, CivilDate, CoreError, FormatPrefs,
	IncomeDelta, Money, Scenario, ScenarioEventId, ScenarioId, ScheduleId, TransactionId,
	TransactionKind, YearMonth,
};
use veritas_engine::currency_text_at;
use veritas_reports::{
	Classification, ClassifiedRow, Decision, NetWorthPoint, Period, classify, net_worth,
	net_worth_by_month,
};
use veritas_rules::LinkedRows;

use crate::band::{Band, band};
use crate::baseline::{Baseline, SEASON_MIN, WINDOW, complete_months};
use crate::earlier::EarlierRows;
use crate::flows::{FlowKind, Known, KnownFlow};
use crate::history::{BillRows, History, Series, Side, balances, is_capitalized};
use crate::math::{median, round_half_away, to_money};
use crate::scenario::{MAX_COMPARED, Overlay, in_the_past, validate};
use crate::shared_splits::{SharedSplits, loans_on};

/// FC-3's horizons, in complete months after the current month.
pub const HORIZONS: [u32; 4] = [3, 6, 10, 12];
const LAST_HORIZON: i32 = 12;

#[derive(Clone, Debug, PartialEq)]
pub struct MonthForecast {
	pub month: YearMonth,
	/// Net income from known flows (income minus expenses).
	pub known_net_income: Money,
	/// `F_t`: baselined income minus baselined spending (FC-4.1).
	pub baselined_net_flow: Money,
	pub scenario_net_income: Money,
	pub net_income: Money,
	/// At the end of the month.
	pub net_worth: Money,
	/// FC-4.2 step 5: `[NW + lo_h, NW + hi_h]` with `h` the complete months
	/// after the current one; absent for the current month's remainder and
	/// with no history.
	pub band: Option<(Money, Money)>,
	pub balances: BTreeMap<AccountId, Money>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct HorizonForecast {
	pub months: u32,
	pub month: YearMonth,
	pub net_worth: Money,
	/// `[NW + lo, NW + hi]`, absent with no history.
	pub band: Option<(Money, Money)>,
	pub balances: BTreeMap<AccountId, Money>,
}

/// A baseline (or scenario) projection for one "today" (R-FC-1).
#[derive(Clone, Debug, PartialEq)]
pub struct Projection {
	/// `None` for the baseline.
	pub scenario: Option<ScenarioId>,
	pub today: CivilDate,
	pub net_worth_today: Money,
	pub balances_today: BTreeMap<AccountId, Money>,
	pub baselines: Vec<Baseline>,
	pub band: Band,
	/// The current month's remainder first, then 12 complete months.
	pub months: Vec<MonthForecast>,
	pub horizons: Vec<HorizonForecast>,
	/// Known flows dated before today, counted as due now.
	pub overdue: Vec<KnownFlow>,
	/// The scenario's stored events dated in the past (D67): kept, left out
	/// of the projection, shown so the user can delete or re-date them.
	pub in_the_past: Vec<ScenarioEventId>,
	/// Categories whose unlinked median is at least half an active bill's
	/// amount, where a hand-typed bill may be counted twice (FC-2).
	pub possible_double_counts: Vec<CategoryId>,
	/// FC-3: the median monthly spending no baseline covers (uncategorized,
	/// hidden, archived or deleted categories) over the window. It is shown,
	/// never projected.
	pub not_forecast: Money,
	/// FC-3: asset purchases (CLS-4 rows 8 and 9) in the baseline window,
	/// which no baseline counts, and their net amount as money out.
	pub asset_purchases: usize,
	pub asset_purchase_total: Money,
}

impl Projection {
	/// "N asset purchase(s) excluded: $X", omitted when there are none. `$`
	/// is the budget's currency (CLS-12.3).
	pub fn asset_purchase_note(&self, prefs: &FormatPrefs) -> Option<String> {
		let total = whole_text(self.asset_purchase_total, prefs);
		match self.asset_purchases {
			0 => None,
			1 => Some(format!(
				"We left out 1 asset purchase of {total} from the past months this forecast is based on."
			)),
			n => Some(format!(
				"We left out {n} asset purchases, {total} in all, from the past months this forecast is based on."
			)),
		}
	}

	/// "Not forecast: $X a month in uncategorized or hidden spending", in
	/// whole dollars rounded half up, omitted when that rounds to $0.
	pub fn not_forecast_note(&self, prefs: &FormatPrefs) -> Option<String> {
		(whole_dollars(self.not_forecast) > 0).then(|| {
			format!(
				"Not forecast: {} a month in uncategorized or hidden spending",
				whole_text(self.not_forecast, prefs)
			)
		})
	}
}

/// A register amount rounded half up to whole units, in the budget's
/// currency. A rounded i64 still fits once multiplied back by 100.
fn whole_text(amount: Money, prefs: &FormatPrefs) -> String {
	let rounded = i64::try_from(whole_dollars(amount) * 100).unwrap_or(amount.minor());
	currency_text_at(Money::from_minor(rounded), prefs, 0)
}

/// Each schedule's most common category over the classified rows it posted
/// (a split child counts through its linked parent), ties to the lower id.
fn schedule_categories(
	classification: &Classification,
	bill_rows: &BillRows,
	earlier: &EarlierRows,
) -> BTreeMap<ScheduleId, CategoryId> {
	let mut counts: BTreeMap<(&ScheduleId, &CategoryId), usize> = BTreeMap::new();
	for row in classification.rows() {
		let Some(category) = row.category.as_ref().filter(|_| row.is_primary()) else {
			continue;
		};
		if let Some(schedule) = bill_rows.bill(row).or_else(|| earlier.bill(row)) {
			*counts.entry((schedule, category)).or_default() += 1;
		}
	}
	let mut best: BTreeMap<ScheduleId, (usize, CategoryId)> = BTreeMap::new();
	for ((schedule, category), count) in counts {
		let entry = best
			.entry(schedule.clone())
			.or_insert((0, category.clone()));
		if count > entry.0 {
			*entry = (count, category.clone());
		}
	}
	best.into_iter()
		.map(|(schedule, (_, category))| (schedule, category))
		.collect()
}

/// FC-2: what a schedule's payments say a deposit with no envelope is.
#[derive(Clone, Debug, Default)]
struct Deposit {
	/// More of them put money back in a spending envelope than paid income.
	is_spending_back: bool,
	/// The envelope it feeds.
	category: Option<CategoryId>,
}

#[derive(Default)]
struct Votes<'a> {
	/// Each payment's spending envelopes, and whether it has an income line.
	payments: BTreeMap<&'a TransactionId, (bool, BTreeSet<&'a CategoryId>)>,
	/// Each income envelope's lines and their total.
	income: BTreeMap<&'a CategoryId, (usize, i128)>,
}

impl Votes<'_> {
	fn deposit(&self) -> Deposit {
		let mut pays = 0;
		let mut returns = 0;
		let mut spending: BTreeMap<&CategoryId, usize> = BTreeMap::new();
		for (is_pay, envelopes) in self.payments.values() {
			if *is_pay {
				pays += 1;
			} else {
				returns += 1;
				for envelope in envelopes {
					*spending.entry(envelope).or_default() += 1;
				}
			}
		}
		let is_spending_back = returns > pays;
		let category = if is_spending_back {
			most(&spending)
		} else {
			most(&self.income)
		};
		Deposit {
			is_spending_back,
			category,
		}
	}
}

/// The one with the most, ties to the lower id.
fn most<T: Ord>(counts: &BTreeMap<&CategoryId, T>) -> Option<CategoryId> {
	let best = counts.iter().rev().max_by_key(|(_, count)| *count);
	best.map(|(id, _)| (*id).clone())
}

fn deposits(
	budget: &BudgetData,
	classification: &Classification,
	bill_rows: &BillRows,
	earlier: &EarlierRows,
) -> BTreeMap<ScheduleId, Deposit> {
	let mut votes: BTreeMap<&ScheduleId, Votes> = BTreeMap::new();
	for row in classification.rows() {
		let Some(category) = row.category.as_ref().filter(|_| row.is_primary()) else {
			continue;
		};
		let Some(schedule) = bill_rows.bill(row).or_else(|| earlier.bill(row)) else {
			continue;
		};
		let votes = votes.entry(schedule).or_default();
		let payment = row.parent.as_ref().unwrap_or(&row.id);
		match budget.category_kind(category) {
			CategoryKind::Income => {
				votes.payments.entry(payment).or_default().0 = true;
				let (lines, total) = votes.income.entry(category).or_default();
				*lines += 1;
				*total += i128::from(row.amount.minor());
			}
			CategoryKind::Expense => {
				let (_, spending) = votes.payments.entry(payment).or_default();
				spending.insert(category);
			}
			CategoryKind::DebtPrincipal | CategoryKind::Savings => {}
		}
	}
	let all = votes.into_iter();
	all.map(|(schedule, votes)| (schedule.clone(), votes.deposit()))
		.collect()
}

/// Cents to whole dollars, rounded half up (toward +infinity on a tie) in
/// i128, so no amount overflows.
fn whole_dollars(amount: Money) -> i128 {
	(2 * i128::from(amount.minor()) + 100).div_euclid(200)
}

#[derive(Clone, Debug, PartialEq)]
pub struct Comparison {
	pub baseline: Projection,
	pub scenarios: Vec<Projection>,
}

/// FC-3's what-if difference at one horizon: the what-if less the baseline,
/// positive when the what-if leaves more.
#[derive(Clone, Debug, PartialEq)]
pub struct HorizonDifference {
	pub months: u32,
	pub net_worth: Money,
	/// Every account either projection holds, a missing one as 0.
	pub balances: BTreeMap<AccountId, Money>,
}

impl Comparison {
	/// `scenario` against the baseline at each horizon both have. The band
	/// isn't differenced: a what-if never moves its offsets (FC-3).
	pub fn differences(&self, scenario: &Projection) -> Result<Vec<HorizonDifference>, CoreError> {
		let mut differences = Vec::new();
		for horizon in &scenario.horizons {
			let Some(base) = self
				.baseline
				.horizons
				.iter()
				.find(|base| base.months == horizon.months)
			else {
				continue;
			};
			let mut balances = BTreeMap::new();
			for account in horizon.balances.keys().chain(base.balances.keys()) {
				let of = |balances: &BTreeMap<AccountId, Money>| {
					balances.get(account).copied().unwrap_or(Money::ZERO)
				};
				balances.insert(
					account.clone(),
					of(&horizon.balances).checked_sub(of(&base.balances))?,
				);
			}
			differences.push(HorizonDifference {
				months: horizon.months,
				net_worth: horizon.net_worth.checked_sub(base.net_worth)?,
				balances,
			});
		}
		Ok(differences)
	}
}

/// Reads one budget for every forecast. It only ever borrows the budget, so
/// nothing it computes can change real data.
pub struct Forecaster<'a> {
	pub(crate) budget: &'a BudgetData,
	pub(crate) linked: LinkedRows<'a>,
	pub(crate) bill_rows: BillRows<'a>,
	pub(crate) earlier: EarlierRows<'a>,
	pub(crate) shared_splits: SharedSplits,
	pub(crate) classification: Classification,
	pub(crate) history: History,
	pub(crate) season_min: i32,
	/// FC-2: the most common category of each schedule's posted rows.
	schedule_categories: BTreeMap<ScheduleId, CategoryId>,
	deposits: BTreeMap<ScheduleId, Deposit>,
}

impl<'a> Forecaster<'a> {
	pub fn new(budget: &'a BudgetData) -> Result<Forecaster<'a>, CoreError> {
		let classification = classify(budget);
		let linked = LinkedRows::new(budget);
		let bill_rows = BillRows::new(&linked);
		let shared_splits = SharedSplits::new(budget, &linked, &classification)?;
		let rows = classification.rows();
		let earlier = match rows.iter().map(|row| row.date).max() {
			Some(last) => EarlierRows::new(budget, &linked, &bill_rows, last)?,
			None => EarlierRows::default(),
		};
		let history = History::new(budget, &classification, |row| {
			bill_rows.has(row) || earlier.has(row)
		})?;
		let schedule_categories = schedule_categories(&classification, &bill_rows, &earlier);
		let deposits = deposits(budget, &classification, &bill_rows, &earlier);
		Ok(Forecaster {
			budget,
			linked,
			bill_rows,
			earlier,
			shared_splits,
			classification,
			history,
			season_min: SEASON_MIN,
			schedule_categories,
			deposits,
		})
	}

	/// The same forecaster with seasonality never turning on, for FC-7's
	/// seasonality-off backtest. Not for projections a user sees.
	pub fn without_seasonality(self) -> Forecaster<'a> {
		Forecaster {
			season_min: i32::MAX,
			..self
		}
	}

	pub fn classification(&self) -> &Classification {
		&self.classification
	}

	/// FC-2: the category a flow feeds. Its own, or for a schedule with none, the
	/// one its payments say.
	fn feeding_category(&self, flow: &KnownFlow) -> Option<CategoryId> {
		let own = flow.category.clone();
		own.or_else(|| {
			let schedule = flow.schedule.as_ref()?;
			if flow.amount.is_negative() {
				self.schedule_categories.get(schedule).cloned()
			} else {
				self.deposits.get(schedule)?.category.clone()
			}
		})
	}

	/// FC-2: whether money in from a schedule with no category lowers what was
	/// spent, such as a roommate's share of the rent.
	pub(crate) fn is_spending_back(&self, schedule: &ScheduleId) -> bool {
		let deposit = self.deposits.get(schedule);
		deposit.is_some_and(|deposit| deposit.is_spending_back)
	}

	/// The series that get a baseline: income categories fed by an active,
	/// repeating income schedule are known flows instead (FC-1, FC-2).
	/// A stored loan payment's interest and escrow are known flows too.
	pub(crate) fn baselined_series(&self, known: Known) -> Result<Vec<Cow<'_, Series>>, CoreError> {
		let scheduled_income: BTreeSet<CategoryId> = known
			.flows
			.iter()
			.filter(|flow| flow.kind == FlowKind::Income && self.is_regular(flow))
			.filter_map(|flow| self.feeding_category(flow))
			.collect();
		let mut repeated: BTreeMap<&CategoryId, Vec<&ClassifiedRow>> = BTreeMap::new();
		if known.repeated.is_some_and(|rows| !rows.is_empty()) {
			for row in self.classification.rows() {
				if known.repeats(&row.id)
					&& row.is_primary()
					&& !is_capitalized(row)
					&& !self.bill_rows.has(row)
					&& !self.earlier.has(row)
					&& let Some(category) = &row.category
				{
					repeated.entry(category).or_default().push(row);
				}
			}
		}
		self.history
			.series
			.iter()
			.filter(|series| {
				series.side == Side::Spending || !scheduled_income.contains(&series.category)
			})
			.map(|series| match repeated.get(&series.category) {
				Some(rows) => {
					let rows = rows.iter().copied();
					series.without(self.budget, rows).map(Cow::Owned)
				}
				None => Ok(Cow::Borrowed(series)),
			})
			.collect()
	}

	fn is_regular(&self, flow: &KnownFlow) -> bool {
		let schedule = flow.schedule.as_ref();
		match schedule.and_then(|id| self.budget.schedules.get(id)) {
			Some(schedule) => {
				!schedule.completed
					&& !schedule.tombstone
					&& veritas_rules::is_one_time(self.budget, &schedule.id) != Some(true)
			}
			None => !flow.is_typed(),
		}
	}

	pub fn baselines<'k>(
		&self,
		today: CivilDate,
		known: impl Into<Known<'k>>,
	) -> Result<Vec<Baseline>, CoreError> {
		self.baselines_of(&self.baselined_series(known.into())?, today)
	}

	fn baselines_of(
		&self,
		series: &[Cow<Series>],
		today: CivilDate,
	) -> Result<Vec<Baseline>, CoreError> {
		series
			.iter()
			.map(|series| {
				let current = today.year_month();
				let mut baseline =
					Baseline::new(self.budget, series, current, Some(today), self.season_min)?;
				if baseline.account.is_none() {
					let window = i32::try_from(baseline.window_months).unwrap_or(0);
					baseline.account = self.history.account_for_cards(
						self.budget,
						series,
						&complete_months(current, window)?,
					)?;
				}
				Ok(baseline)
			})
			.collect()
	}

	pub fn project<'k>(
		&self,
		today: CivilDate,
		known: impl Into<Known<'k>>,
		scenario: Option<&Scenario>,
	) -> Result<Projection, CoreError> {
		let of = known.into();
		let known = of.flows;
		if let Some(scenario) = scenario {
			validate(scenario)?;
		}
		let overlay = Overlay::new(scenario);
		let current = today.year_month();
		let series = self.baselined_series(of)?;
		let baselines = self.baselines_of(&series, today)?;
		let series: Vec<&Series> = series.iter().map(AsRef::as_ref).collect();
		let band = band(self.budget, &series, current, self.season_min)?;
		let start = balances(self.budget, &self.classification, today)?;
		let mut running = start.clone();
		let mut worth = net_worth(&self.classification, today)?.minor();
		let net_worth_today = worth;
		let last = Period::month(current.offset(LAST_HORIZON)?).last();
		let scenario_flows = overlay.flows(today, last)?;
		let (asset_purchases, asset_purchase_total) = self.asset_purchases(today)?;

		let mut months = Vec::new();
		for step in 0..=LAST_HORIZON {
			let month = current.offset(step)?;
			let period = Period::month(month);
			// Unpaid flows dated today or earlier are due now (step 0); the
			// caller has already removed occurrences that were posted.
			let in_month = |date: CivilDate| {
				if step == 0 {
					date <= period.last()
				} else {
					period.contains(date)
				}
			};
			let mut known_net = 0i64;
			let mut known_income: BTreeMap<Option<CategoryId>, i64> = BTreeMap::new();
			let mut typed: BTreeMap<&CategoryId, i64> = BTreeMap::new();
			for flow in known.iter().filter(|flow| in_month(flow.date)) {
				post(&mut running, &flow.account, flow.amount.minor())?;
				if let FlowKind::Transfer { counterpart } = &flow.kind {
					post(
						&mut running,
						counterpart,
						flow.amount.checked_neg()?.minor(),
					)?;
				}
				known_net = add(known_net, flow.net_income().minor())?;
				if flow.kind == FlowKind::Income {
					let total = known_income.entry(self.feeding_category(flow)).or_default();
					*total = add(*total, flow.amount.minor())?;
				}
				if let Some(category) = &flow.category
					&& matches!(flow.kind, FlowKind::Income | FlowKind::Expense)
					&& flow.is_typed()
					&& !flow.row.as_ref().is_some_and(|row| of.repeats(row))
				{
					let total = typed.entry(category).or_default();
					*total = add(*total, flow.amount.minor())?;
				}
			}

			let mut baselined = 0i64;
			let mut baseline_income: BTreeMap<&CategoryId, i64> = BTreeMap::new();
			for baseline in &baselines {
				let forecast = overlay.adjust_baseline(
					&baseline.category,
					month,
					baseline.forecast_plus(month)?,
				)?;
				let landed = if step == 0 {
					baseline.month_to_date
				} else {
					Money::ZERO
				};
				let typed = Money::from_minor(typed.get(&baseline.category).copied().unwrap_or(0));
				let typed = match baseline.side {
					Side::Income => typed,
					Side::Spending => typed.checked_neg()?,
				};
				let amount = forecast
					.checked_sub(landed)?
					.checked_sub(typed.max(Money::ZERO))?
					.max(Money::ZERO)
					.minor();
				let signed = match baseline.side {
					Side::Income => {
						baseline_income.insert(&baseline.category, amount);
						amount
					}
					Side::Spending => amount.checked_neg().ok_or(CoreError::Overflow)?,
				};
				baselined = add(baselined, signed)?;
				if let Some(account) = &baseline.account {
					post(&mut running, account, signed)?;
				}
			}

			let mut scenario_net = 0i64;
			for flow in scenario_flows.iter().filter(|flow| in_month(flow.date)) {
				post(&mut running, &flow.account, flow.amount.minor())?;
				match &flow.counterpart {
					Some(counterpart) => {
						post(
							&mut running,
							counterpart,
							flow.amount.checked_neg()?.minor(),
						)?;
					}
					None => scenario_net = add(scenario_net, flow.amount.minor())?,
				}
			}
			for (account, category, change) in overlay.income_changes(month) {
				let delta = match change {
					IncomeDelta::Amount(amount) => amount.minor(),
					IncomeDelta::Percent(bp) => {
						let base = known_income
							.iter()
							.filter(|(fed, _)| category.is_none() || fed.as_ref() == category)
							.map(|(_, amount)| *amount)
							.chain(
								baseline_income
									.iter()
									.filter(|(id, _)| {
										category.is_none_or(|category| category == **id)
									})
									.map(|(_, amount)| *amount),
							)
							.try_fold(0i64, i64::checked_add)
							.ok_or(CoreError::Overflow)?;
						to_money(round_half_away(i128::from(base) * i128::from(bp), 10_000))?
							.minor()
					}
				};
				post(&mut running, account, delta)?;
				scenario_net = add(scenario_net, delta)?;
			}

			let net_income = add(add(known_net, baselined)?, scenario_net)?;
			worth = add(worth, net_income)?;
			let offsets = match u32::try_from(step) {
				Ok(complete) if complete > 0 => band.offsets(complete)?,
				_ => None,
			};
			let month_band = match offsets {
				Some((low, high)) => Some((
					Money::from_minor(worth).checked_add(low)?,
					Money::from_minor(worth).checked_add(high)?,
				)),
				None => None,
			};
			months.push(MonthForecast {
				month,
				known_net_income: Money::from_minor(known_net),
				baselined_net_flow: Money::from_minor(baselined),
				scenario_net_income: Money::from_minor(scenario_net),
				net_income: Money::from_minor(net_income),
				net_worth: Money::from_minor(worth),
				band: month_band,
				balances: money_map(&running),
			});
		}

		let mut horizons = Vec::new();
		for horizon in HORIZONS {
			let Some(month) = months.get(usize::try_from(horizon).unwrap_or(0)) else {
				continue;
			};
			horizons.push(HorizonForecast {
				months: horizon,
				month: month.month,
				net_worth: month.net_worth,
				band: month.band,
				balances: month.balances.clone(),
			});
		}

		Ok(Projection {
			scenario: scenario.map(|scenario| scenario.id.clone()),
			today,
			net_worth_today: Money::from_minor(net_worth_today),
			balances_today: money_map(&start),
			in_the_past: match scenario {
				Some(scenario) => {
					let mut past = Vec::new();
					for event in &scenario.events {
						if in_the_past(&event.change, today)? {
							past.push(event.id.clone());
						}
					}
					past
				}
				None => Vec::new(),
			},
			overdue: known
				.iter()
				.filter(|flow| flow.date < today)
				.cloned()
				.collect(),
			possible_double_counts: double_counts(self, &baselines, known),
			asset_purchases,
			asset_purchase_total,
			not_forecast: self.not_forecast(&baselines, current, of)?,
			baselines,
			band,
			months,
			horizons,
		})
	}

	/// FC-3's net worth history: ST-2's month-end figures, from the net worth
	/// report's own function, for the up to 12 complete months before
	/// today's month. Months before the first row's month are left out.
	pub fn net_worth_history(&self, today: CivilDate) -> Result<Vec<NetWorthPoint>, CoreError> {
		let current = today.year_month();
		let Some(first_row) = self
			.classification
			.rows()
			.first()
			.map(|row| row.date.year_month())
		else {
			return Ok(Vec::new());
		};
		let first = first_row.max(current.offset(-LAST_HORIZON)?);
		let last = current.offset(-1)?;
		if first > last {
			return Ok(Vec::new());
		}
		net_worth_by_month(self.budget, &self.classification, first, last)
	}

	/// The baseline and up to `MAX_COMPARED` scenarios over the same inputs.
	pub fn compare<'k>(
		&self,
		today: CivilDate,
		known: impl Into<Known<'k>>,
		scenarios: &[&Scenario],
	) -> Result<Comparison, CoreError> {
		let known = known.into();
		if scenarios.len() > MAX_COMPARED {
			return Err(CoreError::Invalid(format!(
				"Compare up to {MAX_COMPARED} what-ifs at a time."
			)));
		}
		Ok(Comparison {
			baseline: self.project(today, known, None)?,
			scenarios: scenarios
				.iter()
				.map(|scenario| self.project(today, known, Some(scenario)))
				.collect::<Result<_, _>>()?,
		})
	}

	fn not_forecast(
		&self,
		baselines: &[Baseline],
		current: YearMonth,
		known: Known,
	) -> Result<Money, CoreError> {
		let spending: BTreeSet<&CategoryId> = baselines
			.iter()
			.filter(|baseline| baseline.side == Side::Spending)
			.map(|baseline| &baseline.category)
			.collect();
		let first = self
			.classification
			.rows()
			.first()
			.map(|row| row.date.year_month());
		let mut totals = Vec::new();
		for month in complete_months(current, WINDOW)? {
			if first.is_none_or(|first| month < first) {
				continue;
			}
			let mut total = 0i64;
			for row in self.classification.within(Period::month(month)) {
				let covered = row
					.category
					.as_ref()
					.is_some_and(|id| spending.contains(id));
				let spending = row.kind() == TransactionKind::Expense
					&& !is_capitalized(row)
					&& !matches!(
						row.decision,
						Decision::MisfiledTransferCategory | Decision::AddedInterest
					);
				let is_known =
					self.bill_rows.has(row) || self.earlier.has(row) || known.repeats(&row.id);
				if row.is_primary() && spending && !covered && !is_known {
					total = total
						.checked_sub(row.amount.minor())
						.ok_or(CoreError::Overflow)?;
				}
			}
			totals.push(total);
		}
		Ok(Money::from_minor(median(&totals).unwrap_or(0)))
	}

	/// FC-3's asset purchases in the baseline window: how many, and their
	/// net amount as money out. Paying a loan or a card buys nothing.
	fn asset_purchases(&self, today: CivilDate) -> Result<(usize, Money), CoreError> {
		let window = complete_months(today.year_month(), WINDOW)?;
		let (Some(first), Some(last)) = (window.first(), window.last()) else {
			return Ok((0, Money::ZERO));
		};
		let period = Period::new(Period::month(*first).first(), Period::month(*last).last())?;
		let loans = loans_on(self.budget, &self.linked, today)?;
		let is_asset = |row: &&ClassifiedRow| {
			let other = row.transfer_account.as_ref();
			!other.is_some_and(|other| loans.contains(other))
		};
		let rows: Vec<_> = self
			.classification
			.within(period)
			.iter()
			.filter(|row| row.is_primary() && is_capitalized(row) && !self.bill_rows.has(row))
			.filter(is_asset)
			.collect();
		let total = Money::checked_sum(rows.iter().map(|row| row.amount))?.checked_neg()?;
		Ok((rows.len(), total))
	}
}

fn add(a: i64, b: i64) -> Result<i64, CoreError> {
	a.checked_add(b).ok_or(CoreError::Overflow)
}

fn post(
	balances: &mut BTreeMap<AccountId, i64>,
	account: &AccountId,
	amount: i64,
) -> Result<(), CoreError> {
	let balance = balances.entry(account.clone()).or_default();
	*balance = add(*balance, amount)?;
	Ok(())
}

fn money_map(balances: &BTreeMap<AccountId, i64>) -> BTreeMap<AccountId, Money> {
	balances
		.iter()
		.map(|(account, balance)| (account.clone(), Money::from_minor(*balance)))
		.collect()
}

/// FC-2: a baseline at least half a known flow of its own category, or an
/// income baseline at least half an income flow that feeds no category.
fn double_counts(
	forecaster: &Forecaster,
	baselines: &[Baseline],
	known: &[KnownFlow],
) -> Vec<CategoryId> {
	let income: Vec<(&KnownFlow, Option<CategoryId>)> = known
		.iter()
		.filter(|flow| flow.kind == FlowKind::Income && !flow.is_typed())
		.map(|flow| (flow, forecaster.feeding_category(flow)))
		.collect();
	baselines
		.iter()
		.filter(|baseline| baseline.level > Money::ZERO)
		.filter(|baseline| {
			let half = |flow: &KnownFlow| {
				i128::from(baseline.level.minor()) * 2 >= i128::from(flow.amount.minor()).abs()
			};
			match baseline.side {
				Side::Spending => known.iter().any(|flow| {
					flow.kind == FlowKind::Expense
						&& flow.amount.is_negative()
						&& half(flow) && !flow.is_typed()
						&& forecaster.feeding_category(flow).as_ref() == Some(&baseline.category)
				}),
				Side::Income => income.iter().any(|(flow, feeds)| {
					feeds.as_ref().is_none_or(|fed| *fed == baseline.category) && half(flow)
				}),
			}
		})
		.map(|baseline| baseline.category.clone())
		.collect()
}
