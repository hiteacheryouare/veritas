//! The forecast (R-FC-1, R-FC-2, R-FC-4, docs/finance/forecasting.md): the
//! baseline and up to three what-ifs over the budget's known flows, and
//! goal ETAs. It writes nothing (FC-5.2).

use veritas_domain::{BudgetData, CivilDate, CoreError, Scenario, ScenarioId};
use veritas_engine::EnvelopeSheet;
use veritas_forecast::{Comparison, Forecaster, GoalEta, MAX_COMPARED, ScheduledFlows, goal_etas};
use veritas_reports::NetWorthPoint;

use crate::CancelToken;

/// One forecast screen: the projections, the known flows they used, and
/// each projection's goal ETAs, baseline first, then each scenario in the
/// order asked.
pub struct ForecastView {
	pub comparison: Comparison,
	pub scenarios: Vec<Scenario>,
	pub flows: ScheduledFlows,
	pub goal_etas: Vec<Vec<GoalEta>>,
	/// FC-3's net worth history before today's month (ST-2).
	pub history: Vec<NetWorthPoint>,
}

pub fn forecast(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	today: CivilDate,
	scenario_ids: &[ScenarioId],
	cancel: &CancelToken,
) -> Result<ForecastView, CoreError> {
	if scenario_ids.len() > MAX_COMPARED {
		return Err(CoreError::Invalid(format!(
			"Compare up to {MAX_COMPARED} what-ifs at a time."
		)));
	}
	let scenarios: Vec<Scenario> = scenario_ids
		.iter()
		.map(|id| {
			data.scenarios
				.get(id)
				.cloned()
				.ok_or_else(|| CoreError::NotFound {
					entity: "scenario",
					id: id.to_string(),
				})
		})
		.collect::<Result<_, _>>()?;
	cancel.check()?;
	let forecaster = Forecaster::new(data)?;
	cancel.check()?;
	let flows = forecaster.scheduled_flows(today, Forecaster::horizon_end(today)?)?;
	cancel.check()?;
	let baseline = forecaster.project(today, &flows.flows, None)?;
	let mut projections = Vec::new();
	for scenario in &scenarios {
		cancel.check()?;
		projections.push(forecaster.project(today, &flows.flows, Some(scenario))?);
	}
	let mut etas = vec![goal_etas(data, sheet, today, None)?];
	for scenario in &scenarios {
		etas.push(goal_etas(data, sheet, today, Some(scenario))?);
	}
	let history = forecaster.net_worth_history(today)?;
	cancel.check()?;
	Ok(ForecastView {
		comparison: Comparison {
			baseline,
			scenarios: projections,
		},
		scenarios,
		flows,
		goal_etas: etas,
		history,
	})
}
