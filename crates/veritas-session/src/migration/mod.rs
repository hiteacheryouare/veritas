//! Upgrade to Veritas features (docs/finance/migration.md). Detection reads
//! the budget and writes nothing (MIG-7.2). Apply writes every ticked item as
//! one command and one undo step (MIG-1.5), and each item keeps the record
//! its own Revert restores from (MIG-7.1).

mod apply;
mod bill;
mod convert;
mod fingerprint;
mod goal;
mod kind;
mod report;
mod revert;

use std::collections::BTreeSet;

use veritas_domain::{
	BudgetData, CategoryKind, CivilDate, CoreError, Filing, Money, Row, Setting, SettingKey,
	WidgetId, WidgetOverride, YearMonth,
};
use veritas_engine::EnvelopeSheet;
use veritas_reports::Classification;

pub use apply::{Edits, Selected, Selection, apply, preview};
pub use convert::{
	EnvelopeOffer, GoalOffer, GoalRequest, envelope_offer, goal_offer, turn_into_envelope,
	turn_into_goal,
};
pub use fingerprint::fingerprint;
pub use goal::has_actual_goal;
pub use revert::{
	AppliedItem, KindRevert, RevertPlan, applied_items, can_revert, kind_revert, revert,
};

/// Everything detection reads, as of the shell's local `today`.
pub struct Inputs<'a> {
	pub data: &'a BudgetData,
	pub sheet: &'a EnvelopeSheet,
	pub classification: &'a Classification,
	pub today: CivilDate,
	/// CLS-13.1's name key, which MIG-4.1, MIG-4.2 S3 and MIG-6.2 compare by.
	pub name_key: &'a dyn Fn(&str) -> String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Conversion {
	/// (a) MIG-3: a custom report that imitates a native card.
	Report,
	/// (b) MIG-4: an envelope used as a savings target.
	Goal,
	/// (c) MIG-5: a category used for debt principal or savings transfers.
	Kind,
	/// (d) MIG-6: a bill's Veritas-only name and icon.
	Bill,
}

impl Conversion {
	pub fn prefix(self) -> &'static str {
		match self {
			Conversion::Report => "report",
			Conversion::Goal => "goal",
			Conversion::Kind => "kind",
			Conversion::Bill => "bill",
		}
	}

	/// `<conversion>:<subject id>` (MIG-1.6).
	pub fn key(self, subject: &str) -> String {
		format!("{}:{subject}", self.prefix())
	}

	pub fn parse_key(key: &str) -> Option<(Conversion, &str)> {
		let (prefix, subject) = key.split_once(':')?;
		let conversion = [
			Conversion::Report,
			Conversion::Goal,
			Conversion::Kind,
			Conversion::Bill,
		]
		.into_iter()
		.find(|conversion| conversion.prefix() == prefix)?;
		(!subject.is_empty()).then_some((conversion, subject))
	}
}

/// MIG-1.4. "Not shown" is never returned.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Confidence {
	PreTicked,
	Shown,
}

/// A named figure behind a signal: minor units for money, a count otherwise.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Figure {
	pub name: String,
	pub value: i64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Signal {
	pub code: String,
	pub text: String,
	pub figures: Vec<Figure>,
	/// The date a target in Actual is for.
	pub date: Option<CivilDate>,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Proposed {
	/// (b). `None` with S2 alone: the user must enter it.
	pub target: Option<Money>,
	pub target_date: Option<CivilDate>,
	/// (c)
	pub kind: Option<CategoryKind>,
	/// (d)
	pub display_name: Option<String>,
	pub icon: Option<String>,
	/// (a)
	pub native_type: Option<String>,
	pub native_meta: Option<String>,
}

/// One report figure before and after the item is applied (MIG-2.4).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Effect {
	pub report: String,
	pub month: Option<YearMonth>,
	pub before: Money,
	pub after: Money,
}

/// MIG-2.4: what the Goals screen will say once the goal is set up.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct GoalPreview {
	/// GOAL-9's backfill when the envelope already holds the target.
	pub reached_month: Option<YearMonth>,
	/// DEBT-8.1, with a target date.
	pub monthly: Option<Money>,
	pub months_left: Option<u32>,
}

/// MIG-5.4's counts, over all history: `rows` change, `transfers` of
/// `amount` move between spending and `to`, `purchases` gain or lose the
/// misfiled flag.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct KindChange {
	pub rows: u32,
	pub transfers: u32,
	pub amount: Money,
	pub purchases: u32,
	pub kind: CategoryKind,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Suggestion {
	pub key: String,
	pub conversion: Conversion,
	pub subject_id: String,
	/// Empty for a schedule with no name and no payee.
	pub subject_name: String,
	/// (d) Where the schedule is listed.
	pub filing: Option<Filing>,
	pub confidence: Confidence,
	/// Where it came from, such as "Actual's goal settings".
	pub found_in: String,
	pub signals: Vec<Signal>,
	pub proposed: Proposed,
	/// What the user has to judge: targets that disagree, or an envelope
	/// that already has the kind.
	pub conflicts: Vec<String>,
	/// Why it can't be ticked at all, such as "Rename one of them first."
	pub blocked: Option<String>,
	/// It can't be ticked while this other item is ticked (MIG-4.1).
	pub blocked_by: Option<String>,
	/// (c) The report figures that change in the last complete month.
	pub effects: Vec<Effect>,
	pub kind_change: Option<KindChange>,
	/// (b) MIG-2.4's goal lines, for the proposed or edited target.
	pub goal_preview: Option<GoalPreview>,
	/// (b) `H` of MIG-4.4: the envelope's `available` for the current month,
	/// shown beside the target field and never tested.
	pub available_now: Option<Money>,
	/// (b) Actual already shows the target (a `#goal` line or long-term goal
	/// rows), so putting it in exports doesn't apply (MIG-4.5).
	pub target_in_actual: bool,
	/// (b) There's no Goals group yet, so this makes one (MIG-4.5).
	pub makes_goals_group: bool,
	/// (b) The Goals group's name while it's hidden. Apply shows it again,
	/// and needs the user's yes (MIG-4.5).
	pub hidden_goals_group: Option<String>,
	/// (a) The report's dates are fixed, and the card runs up to today.
	pub fixed_dates: bool,
	pub dismissed: bool,
}

impl Suggestion {
	fn new(conversion: Conversion, subject_id: &str, subject_name: &str) -> Suggestion {
		Suggestion {
			key: conversion.key(subject_id),
			conversion,
			subject_id: subject_id.to_owned(),
			subject_name: subject_name.to_owned(),
			filing: None,
			confidence: Confidence::Shown,
			found_in: String::new(),
			signals: Vec::new(),
			proposed: Proposed::default(),
			conflicts: Vec::new(),
			blocked: None,
			blocked_by: None,
			effects: Vec::new(),
			kind_change: None,
			goal_preview: None,
			available_now: None,
			target_in_actual: false,
			makes_goals_group: false,
			hidden_goals_group: None,
			fixed_dates: false,
			dismissed: false,
		}
	}
}

fn signal(code: &str, text: impl Into<String>, figures: Vec<Figure>) -> Signal {
	Signal {
		code: code.to_owned(),
		text: text.into(),
		figures,
		date: None,
	}
}

/// "a", "a and b", "a, b and c".
fn and_list(items: &[String]) -> String {
	match items {
		[] => String::new(),
		[only] => only.clone(),
		[rest @ .., last] => format!("{} and {last}", rest.join(", ")),
	}
}

fn figure(name: &str, value: i64) -> Figure {
	Figure {
		name: name.to_owned(),
		value,
	}
}

/// Every suggestion, recomputed from the budget each time (MIG-1.6), in
/// conversion order: reports, goals, kinds, bills. Dismissed items are
/// included with `dismissed` set, for "Show dismissed".
pub fn suggestions(inputs: &Inputs<'_>) -> Result<Vec<Suggestion>, CoreError> {
	let dismissed = dismissed_keys(inputs.data);
	let kinds = kind::suggestions(inputs)?;
	let mut all = report::suggestions(inputs)?;
	all.extend(goal::suggestions(inputs)?);
	all.extend(kinds);
	all.extend(bill::suggestions(inputs)?);
	for suggestion in &mut all {
		suggestion.dismissed = dismissed.contains(&suggestion.key);
	}
	Ok(all)
}

/// The keys in `migration.dismissed`. Text that isn't a JSON array of
/// strings reads as none dismissed.
pub fn dismissed_keys(data: &BudgetData) -> BTreeSet<String> {
	data.settings
		.get(&SettingKey::MigrationDismissed)
		.and_then(|text| serde_json::from_str::<Vec<String>>(text).ok())
		.unwrap_or_default()
		.into_iter()
		.collect()
}

/// MIG-1.1 (#128): `migration.offered` is `0` once an Actual or a YNAB import
/// makes the offer due, and `1` once the sheet has shown. No row means the
/// budget was never imported, so it is never offered.
pub fn offer_pending(data: &BudgetData) -> bool {
	data.settings
		.get(&SettingKey::MigrationOffered)
		.is_some_and(|value| value == "0")
}

/// MIG-1.1: the offer shows when it is pending and at least one suggestion
/// is at a shown level, not dismissed. The first offer after an import and
/// the re-arm on a later open share this one test.
pub fn offer_due(inputs: &Inputs<'_>) -> Result<bool, CoreError> {
	if !offer_pending(inputs.data) {
		return Ok(false);
	}
	Ok(suggestions(inputs)?
		.iter()
		.any(|suggestion| !suggestion.dismissed))
}

/// What an Actual or a YNAB import writes, outside undo: the offer is due.
pub fn offer_due_rows() -> Vec<Row> {
	vec![Row::Setting(Setting {
		key: SettingKey::MigrationOffered,
		value: Some("0".to_owned()),
	})]
}

/// What showing the sheet writes, outside undo (MIG-1.8): it has been
/// offered.
pub fn offered_rows(data: &BudgetData) -> Vec<Row> {
	if data
		.settings
		.get(&SettingKey::MigrationOffered)
		.map(String::as_str)
		== Some("1")
	{
		return Vec::new();
	}
	vec![Row::Setting(Setting {
		key: SettingKey::MigrationOffered,
		value: Some("1".to_owned()),
	})]
}

/// MIG-1.6's "Don't suggest again", or "Show dismissed" bringing one back,
/// for `Session::write_outside_undo`.
pub fn dismissal_rows(
	data: &BudgetData,
	key: &str,
	dismissed: bool,
) -> Result<Vec<Row>, CoreError> {
	if Conversion::parse_key(key).is_none() {
		return Err(CoreError::Invalid(format!("{key} isn't an upgrade item")));
	}
	let mut keys = dismissed_keys(data);
	let changed = if dismissed {
		keys.insert(key.to_owned())
	} else {
		keys.remove(key)
	};
	if !changed {
		return Ok(Vec::new());
	}
	let value = (!keys.is_empty()).then(|| {
		serde_json::to_string(&keys.into_iter().collect::<Vec<_>>())
			.unwrap_or_else(|_| "[]".to_owned())
	});
	Ok(vec![Row::Setting(Setting {
		key: SettingKey::MigrationDismissed,
		value,
	})])
}

/// How Veritas shows an Actual widget (MIG-3.4, MIG-3.6).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum OverrideState<'a> {
	/// No override: the widget shows as Actual stored it.
	None,
	/// Shown as the native card.
	Active(&'a WidgetOverride),
	/// The report or widget changed in Actual since, so the widget shows as
	/// stored again with "This report changed in Actual, so Veritas shows it
	/// again." The row is kept.
	Stale,
}

pub const STALE_OVERRIDE: &str =
	"This report changed in Actual, so we're showing Actual's version again.";

pub fn override_state<'a>(data: &'a BudgetData, widget: &WidgetId) -> OverrideState<'a> {
	let Some(row) = data.widget_overrides.get(widget) else {
		return OverrideState::None;
	};
	let current = data
		.widgets
		.get(widget)
		.and_then(|widget| Some((widget, report::widget_report(data, widget)?)))
		.map(|(widget, report)| fingerprint(report, widget));
	if current.as_deref() == Some(row.fingerprint.as_str()) {
		OverrideState::Active(row)
	} else {
		OverrideState::Stale
	}
}

/// The custom reports an active override stands in for, which Veritas's
/// report list hides unless "Show hidden reports" is on (MIG-3.4).
pub fn overridden_reports(data: &BudgetData) -> BTreeSet<veritas_domain::CustomReportId> {
	data.widget_overrides
		.keys()
		.filter(|widget| matches!(override_state(data, widget), OverrideState::Active(_)))
		.filter_map(|widget| data.widgets.get(widget))
		.filter_map(|widget| report::widget_report(data, widget))
		.map(|report| report.id.clone())
		.collect()
}

/// The last complete month before today's, whose figures an opened row shows
/// (MIG-5.4).
pub(crate) fn last_complete_month(today: CivilDate) -> Result<YearMonth, CoreError> {
	today.year_month().offset(-1)
}

#[cfg(test)]
mod tests;
