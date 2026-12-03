//! The part of the card's settings the Mac edits: its one-off withdrawals
//! (`MonteCarloLumpSums.tsx`), with the plan facts the editor needs to
//! offer them. Each lump sum is written back key by key, so a key Veritas
//! doesn't know, or a value it reads rounded, keeps its stored text.

use veritas_domain::CoreError;

use super::config::{MonteCarloLumpSum, TaxModel, monte_carlo_config_from_meta};
use super::js::{clamp, js_round};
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
	/// out, and amounts are rounded to whole minor units within the bounds
	/// the run clamps them to.
	pub lump_sums: Vec<MonteCarloLumpSum>,
	pub pots: Vec<MonteCarloPotChoice>,
	/// The bands model taxes a lump sum's taxable share; the flat model its
	/// own rate.
	pub uses_tax_bands: bool,
	pub current_age: f64,
	pub target_age: f64,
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
		if !(0.0..=MAX_AMOUNT).contains(&lump_sum.amount) {
			return Err(invalid(
				"A one-off withdrawal's amount can't be negative or that large.",
			));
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
