//! The part of the card's settings the Mac edits: its one-off withdrawals
//! (`MonteCarloLumpSums.tsx`), with the plan facts the editor needs to
//! offer them. Each lump sum is written back key by key, so a key Veritas
//! doesn't know, or a value it reads rounded, keeps its stored text.

use veritas_domain::CoreError;

use super::config::{MonteCarloLumpSum, TaxModel, monte_carlo_config_from_meta};
use super::js::{clamp, js_min, js_round};
use super::simulation::{MAX_AMOUNT, MAX_WITHDRAWAL_TAX_RATE};
use crate::json::Json;
use crate::widgets::formula::js_number_text;

/// A pot a lump sum can name as its source.
#[derive(Clone, Debug, PartialEq)]
pub struct MonteCarloPotChoice {
	pub id: String,
	/// As stored; blank when the user never named it.
	pub name: String,
	/// Never drained first, so Actual's editor doesn't offer it.
	pub is_surplus: bool,
	pub access_age: Option<f64>,
}

/// What the editor shows. Only `lump_sums` is ever written; the rest is
/// read from the plan.
#[derive(Clone, Debug, PartialEq)]
pub struct MonteCarloSettings {
	/// Entries without a finite age are left out, as the card leaves them
	/// out, and amounts, rates and taxable shares read within the bounds the
	/// run clamps them to (amounts rounded to whole minor units).
	pub lump_sums: Vec<MonteCarloLumpSum>,
	pub pots: Vec<MonteCarloPotChoice>,
	/// The bands model taxes a lump sum's taxable share; the flat model its
	/// own rate.
	pub uses_tax_bands: bool,
	pub current_age: f64,
	pub target_age: f64,
	/// The plan's last simulated age, the one before the target age: the
	/// latest a lump sum can land.
	pub last_age: f64,
	/// The flat model's highest lump-sum tax rate, which the run clamps to.
	pub max_tax_rate: f64,
	/// `createMonteCarloLumpSum` for this plan, with a blank id the shell
	/// fills with a fresh UUID, as Actual's editor does.
	pub new_lump_sum: MonteCarloLumpSum,
}

/// Why a lump sum won't be taken as set (`MonteCarloLumpSums.tsx:182-196`
/// and its two notes).
#[derive(Clone, Debug, PartialEq)]
pub enum LumpSumWarning {
	/// Its age is outside the plan's simulated years, so it's never taken.
	OutsidePlan {
		age: f64,
		current_age: f64,
		last_age: f64,
	},
	/// Its pot can't be drawn yet at that age, so the withdrawal order pays.
	/// `pot_name` is as stored, blank for "that pot".
	SourceLocked {
		pot_name: String,
		access_age: f64,
		age: f64,
	},
}

/// The note Actual's editor shows under a lump sum, if any.
pub fn lump_sum_warning(
	settings: &MonteCarloSettings,
	lump_sum: &MonteCarloLumpSum,
) -> Option<LumpSumWarning> {
	let last_age = settings.last_age;
	if lump_sum.age < settings.current_age || lump_sum.age > last_age {
		return Some(LumpSumWarning::OutsidePlan {
			age: lump_sum.age,
			current_age: settings.current_age,
			last_age,
		});
	}
	let pot = settings
		.pots
		.iter()
		.find(|pot| Some(&pot.id) == lump_sum.source_pot_id.as_ref())?;
	let access_age = pot.access_age.filter(|access| *access > lump_sum.age)?;
	Some(LumpSumWarning::SourceLocked {
		pot_name: pot.name.clone(),
		access_age,
		age: lump_sum.age,
	})
}

/// `createMonteCarloLumpSum` with the editor's starting age: a few years
/// out, so it lands inside the plan without sitting on the current year
/// (`MonteCarloLumpSums.tsx:78-87`, `monteCarloSimulation.ts:548-563`).
fn new_lump_sum(current_age: f64, target_age: f64) -> MonteCarloLumpSum {
	MonteCarloLumpSum {
		id: String::new(),
		name: String::new(),
		age: js_min(target_age - 1.0, current_age + 5.0),
		amount: 1_000_000.0,
		adjusts_with_inflation: true,
		source_pot_id: None,
		tax_rate: 0.0,
		taxable_fraction: 0.0,
	}
}

/// The editor's view of the card's meta, or `None` when the card can't
/// read it.
pub fn monte_carlo_settings(meta: Option<&Json>) -> Option<MonteCarloSettings> {
	let config = monte_carlo_config_from_meta(meta).ok()?;
	Some(MonteCarloSettings {
		lump_sums: config
			.lump_sums
			.into_iter()
			.map(|lump_sum| MonteCarloLumpSum {
				amount: clamp(js_round(lump_sum.amount), 0.0, MAX_AMOUNT),
				tax_rate: clamp(lump_sum.tax_rate, 0.0, MAX_WITHDRAWAL_TAX_RATE),
				taxable_fraction: clamp(lump_sum.taxable_fraction, 0.0, 1.0),
				..lump_sum
			})
			.collect(),
		pots: config
			.pots
			.into_iter()
			.map(|pot| MonteCarloPotChoice {
				id: pot.id,
				name: pot.name,
				is_surplus: pot.is_surplus,
				access_age: pot.access_age,
			})
			.collect(),
		uses_tax_bands: config.tax_model == TaxModel::Bands,
		current_age: config.current_age,
		target_age: config.target_age,
		last_age: config.target_age - 1.0,
		max_tax_rate: MAX_WITHDRAWAL_TAX_RATE,
		new_lump_sum: new_lump_sum(config.current_age, config.target_age),
	})
}

fn invalid(message: &str) -> CoreError {
	CoreError::Invalid(message.to_owned())
}

fn check(lump_sums: &[MonteCarloLumpSum]) -> Result<(), CoreError> {
	for (index, lump_sum) in lump_sums.iter().enumerate() {
		if lump_sum.id.is_empty() {
			return Err(invalid("A one-off withdrawal needs an id."));
		}
		if lump_sums[..index]
			.iter()
			.any(|other| other.id == lump_sum.id)
		{
			return Err(invalid("Two one-off withdrawals share an id."));
		}
		if !lump_sum.age.is_finite() {
			return Err(invalid("A one-off withdrawal needs an age."));
		}
		if !lump_sum.amount.is_finite() {
			return Err(invalid("A one-off withdrawal needs an amount."));
		}
		if !(0.0..=MAX_WITHDRAWAL_TAX_RATE).contains(&lump_sum.tax_rate) {
			return Err(invalid(
				"A one-off withdrawal's tax rate must be between 0% and 75%.",
			));
		}
		if !(0.0..=1.0).contains(&lump_sum.taxable_fraction) {
			return Err(invalid(
				"A one-off withdrawal's taxable portion must be between 0% and 100%.",
			));
		}
	}
	Ok(())
}

/// How one stored key reads from a lump sum.
type Field = fn(&MonteCarloLumpSum) -> Json;

fn number(value: f64) -> Json {
	Json::Number(js_number_text(value))
}

fn set(entries: &mut Vec<(String, Json)>, key: &str, value: Json) {
	match entries.iter_mut().find(|(name, _)| name == key) {
		Some(entry) => entry.1 = value,
		None => entries.push((key.to_owned(), value)),
	}
}

/// The stored entry each read lump sum came from, by its read id.
fn stored_entries(meta: Option<&Json>) -> Vec<(String, Vec<(String, Json)>)> {
	let Some(Json::Array(items)) = meta.and_then(|meta| meta.get("lumpSums")) else {
		return Vec::new();
	};
	let mut kept = Vec::new();
	for item in items {
		let Json::Object(entries) = item else {
			continue;
		};
		if !item
			.get("age")
			.and_then(Json::as_f64)
			.is_some_and(f64::is_finite)
		{
			continue;
		}
		let id = item
			.get("id")
			.and_then(Json::as_str)
			.filter(|id| !id.is_empty())
			.map_or_else(|| format!("lump-sum-{}", kept.len() + 1), str::to_owned);
		kept.push((id, entries.clone()));
	}
	kept
}

/// `meta.lumpSums` as Actual's editor saves it after these edits. An
/// unchanged field keeps its stored text; a new lump sum gets every field,
/// in `createMonteCarloLumpSum`'s order. Entries the card drops (no finite
/// age) are dropped here too, as Actual's save drops them.
pub(crate) fn lump_sums_json(
	meta: Option<&Json>,
	old: &[MonteCarloLumpSum],
	new: &[MonteCarloLumpSum],
) -> Result<Json, CoreError> {
	let floored: Vec<MonteCarloLumpSum> = new
		.iter()
		.map(|lump_sum| {
			let edited = old
				.iter()
				.find(|old| old.id == lump_sum.id)
				.is_none_or(|old| old.amount != lump_sum.amount);
			MonteCarloLumpSum {
				amount: if edited && lump_sum.amount.is_finite() {
					clamp(lump_sum.amount, 0.0, MAX_AMOUNT)
				} else {
					lump_sum.amount
				},
				..lump_sum.clone()
			}
		})
		.collect();
	let new = floored.as_slice();
	check(new)?;
	let stored = stored_entries(meta);
	let items = new
		.iter()
		.map(|lump_sum| {
			let before = old.iter().find(|old| old.id == lump_sum.id);
			let mut entries = stored
				.iter()
				.find(|(id, _)| *id == lump_sum.id)
				.map(|(_, entries)| entries.clone())
				.unwrap_or_default();
			let changed = |read: Field| before.is_none_or(|before| read(before) != read(lump_sum));
			let fields: [(&str, Field); 8] = [
				("id", |it| Json::String(it.id.clone())),
				("name", |it| Json::String(it.name.clone())),
				("age", |it| number(it.age)),
				("amount", |it| number(it.amount)),
				("adjustsWithInflation", |it| {
					Json::Bool(it.adjusts_with_inflation)
				}),
				("sourcePotId", |it| {
					it.source_pot_id.clone().map_or(Json::Null, Json::String)
				}),
				("taxRate", |it| number(it.tax_rate)),
				("taxableFraction", |it| number(it.taxable_fraction)),
			];
			for (key, read) in fields {
				if changed(read) {
					set(&mut entries, key, read(lump_sum));
				}
			}
			Json::Object(entries)
		})
		.collect();
	Ok(Json::Array(items))
}
