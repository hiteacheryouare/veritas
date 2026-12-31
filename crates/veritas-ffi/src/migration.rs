//! v26, docs/finance/migration.md: the "Upgrade to Veritas features" read,
//! its one Apply command, per-item Revert, and the two settings the sheet
//! records outside undo (MIG-1.8).

use veritas_domain::{BudgetData, CategoryGroupId, CivilDate, CoreError, Money, Row};
use veritas_engine::EnvelopeSheet;
use veritas_reports::Classification;
use veritas_session::migration::{self as core, Inputs};
use veritas_session::{PlannedRows, UndoName};

use crate::bills::BillFiling;
use crate::budget::civil_date;
use crate::money::CategoryKind;
use crate::records::Change;
use crate::session::Session;
use crate::{FfiError, Month};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MigrationConversion {
	/// (a) A custom report that rebuilds the native Net worth card (MIG-3).
	Report,
	/// (b) An envelope used as a savings target becomes a goal (MIG-4).
	Goal,
	/// (c) A category used for debt or savings transfers gets its kind (MIG-5).
	Kind,
	/// (d) A bill's Veritas-only name and icon (MIG-6).
	Bill,
}

impl From<core::Conversion> for MigrationConversion {
	fn from(conversion: core::Conversion) -> Self {
		match conversion {
			core::Conversion::Report => MigrationConversion::Report,
			core::Conversion::Goal => MigrationConversion::Goal,
			core::Conversion::Kind => MigrationConversion::Kind,
			core::Conversion::Bill => MigrationConversion::Bill,
		}
	}
}

/// MIG-1.4: pre-ticked, or shown unticked. "Not shown" is never sent.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum MigrationConfidence {
	PreTicked,
	Shown,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationFigure {
	pub name: String,
	/// Minor units for money, a count otherwise.
	pub value: i64,
}

/// One "Why" line.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationSignal {
	pub code: String,
	pub text: String,
	pub figures: Vec<MigrationFigure>,
	/// v92. `YYYY-MM-DD`, for a target in Actual that is due by a date.
	pub date: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationProposal {
	/// (b) `None`: the user must enter one (MIG-4.4).
	pub target: Option<i64>,
	/// (b) `YYYY-MM-DD`.
	pub target_date: Option<String>,
	pub kind: Option<CategoryKind>,
	pub display_name: Option<String>,
	pub icon: Option<String>,
	pub native_type: Option<String>,
	pub native_meta: Option<String>,
}

/// A report figure before and after the item (MIG-2.4).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationEffect {
	pub report: String,
	pub month: Option<Month>,
	pub before: i64,
	pub after: i64,
}

/// MIG-5.4's counts over all history: "{transfers} past moves ({amount}) will
/// count as …" and "{purchases} purchases will be flagged as misfiled."
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationKindChange {
	pub rows: u32,
	pub transfers: u32,
	pub amount: i64,
	pub purchases: u32,
	pub kind: CategoryKind,
}

/// MIG-2.4: what the Goals screen will say once the goal is set up.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationGoalPreview {
	/// GOAL-9's backfill when the envelope already holds the target; Wrapped
	/// counts the goal in this month's year.
	pub reached_month: Option<Month>,
	/// DEBT-8.1, with a target date.
	pub monthly: Option<i64>,
	pub months_left: Option<u32>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationSuggestion {
	/// `<conversion>:<subject id>`.
	pub key: String,
	pub conversion: MigrationConversion,
	pub subject_id: String,
	/// v92. Empty for a schedule with no name and no payee.
	pub subject_name: String,
	/// v92 (d). Where the schedule is listed (BL-7).
	pub filing: Option<BillFiling>,
	pub confidence: MigrationConfidence,
	/// v92. Where it came from, such as "Actual's goal settings".
	pub found_in: String,
	pub signals: Vec<MigrationSignal>,
	pub proposal: MigrationProposal,
	/// What the user has to judge, each a sentence.
	pub conflicts: Vec<String>,
	/// Why it can't be ticked, such as "Rename one of them first."
	pub blocked: Option<String>,
	/// It can't be ticked while this other key is ticked.
	pub blocked_by: Option<String>,
	/// (c) The report figures that change in the last complete month.
	pub effects: Vec<MigrationEffect>,
	pub kind_change: Option<MigrationKindChange>,
	/// (b) The goal lines, for the proposed target or, from
	/// `migration_preview`, the edited one.
	pub goal_preview: Option<MigrationGoalPreview>,
	/// (b) MIG-4.4's `H`: what the envelope holds for the current month, beside
	/// the target field. Never tested by a signal.
	pub available_now: Option<i64>,
	/// (b) Actual already shows the target, so there's no "Put this target in
	/// exports to Actual" box.
	pub target_in_actual: bool,
	/// v92 (b). There's no Goals group yet, so applying makes one.
	pub makes_goals_group: bool,
	/// v92 (b). The Goals group's name while it's hidden; Apply needs
	/// `consent_show_goals_group`.
	pub hidden_goals_group: Option<String>,
	/// v92 (a). The report's dates are fixed, and the card runs up to today.
	pub fixed_dates: bool,
	/// "Don't suggest again" was chosen; shown only with "Show dismissed".
	pub dismissed: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct GoalOfferSource {
	pub words: String,
	pub amount: i64,
	pub date: Option<String>,
}

/// GOAL-11.2: what the Turn into Goal sheet shows.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct GoalOffer {
	pub name: String,
	/// GOAL-11.1's sentence; nothing can be written while it is set.
	pub refusal: Option<String>,
	pub target: Option<i64>,
	pub target_date: Option<String>,
	pub other_sources: Vec<GoalOfferSource>,
	pub available: i64,
	pub moved_off_budget: i64,
	pub target_in_actual: bool,
	pub makes_goals_group: bool,
	pub hidden_goals_group: Option<String>,
	pub preview: Option<MigrationGoalPreview>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct GoalRequest {
	pub category_id: String,
	pub target: i64,
	pub target_date: Option<String>,
	pub icon: Option<String>,
	pub color: Option<String>,
	pub write_note_in_actual: bool,
	pub consent_show_goals_group: bool,
}

/// GOAL-12.4's facts.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct EnvelopeOffer {
	pub name: String,
	pub refusal: Option<String>,
	pub target: i64,
	pub group_name: Option<String>,
	pub reached_year: Option<i32>,
	pub note_removed: bool,
	pub note_stays: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct MigrationEdits {
	pub target: Option<i64>,
	/// `YYYY-MM-DD`. v92: empty takes the proposed date off.
	pub target_date: Option<String>,
	pub write_note_in_actual: bool,
	pub kind: Option<CategoryKind>,
	pub display_name: Option<String>,
	pub icon: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationItem {
	pub key: String,
	pub edits: MigrationEdits,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MigrationSelection {
	pub items: Vec<MigrationItem>,
	pub consent_show_goals_group: bool,
	/// MIG-11: the account types the user changed.
	pub account_types: Vec<crate::account_type::PendingAccountType>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AppliedMigration {
	pub key: String,
	pub conversion: MigrationConversion,
	pub subject_id: String,
	/// v92. What the item is called now. `None` once it's gone.
	pub subject_name: Option<String>,
	/// v92 (c). The kind the upgrade gave the envelope.
	pub kind: Option<CategoryKind>,
	/// v92 (d). Where the schedule is listed now (BL-7).
	pub filing: Option<BillFiling>,
	/// MIG-4.7: a goal closed since, which Revert no longer offers; the list
	/// marks it "Closed".
	pub closed: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum MigrationRevert {
	/// Reverted as one undo step. `notes` say what was left as it is.
	Reverted { change: Change, notes: Vec<String> },
	/// Nothing written: the goal's group is gone (MIG-4.7). Revert again
	/// with the group the user picks.
	ChooseGroup { message: String },
	/// Nothing written: show MIG-5.6's reversed confirm, then revert again
	/// with `confirmed`.
	ConfirmKind {
		change: MigrationKindChange,
		effects: Vec<MigrationEffect>,
		/// A kind the user set since, which the Revert overwrites.
		replaces: Option<CategoryKind>,
	},
}

pub(crate) fn money(value: Money) -> i64 {
	value.minor()
}

fn kind_change(change: &core::KindChange) -> MigrationKindChange {
	MigrationKindChange {
		rows: change.rows,
		transfers: change.transfers,
		amount: money(change.amount),
		purchases: change.purchases,
		kind: change.kind.into(),
	}
}

fn effect(effect: &core::Effect) -> MigrationEffect {
	MigrationEffect {
		report: effect.report.clone(),
		month: effect.month.map(Month::from),
		before: money(effect.before),
		after: money(effect.after),
	}
}

impl From<&core::Suggestion> for MigrationSuggestion {
	fn from(suggestion: &core::Suggestion) -> Self {
		MigrationSuggestion {
			key: suggestion.key.clone(),
			conversion: suggestion.conversion.into(),
			subject_id: suggestion.subject_id.clone(),
			subject_name: suggestion.subject_name.clone(),
			filing: suggestion.filing.map(Into::into),
			confidence: match suggestion.confidence {
				core::Confidence::PreTicked => MigrationConfidence::PreTicked,
				core::Confidence::Shown => MigrationConfidence::Shown,
			},
			found_in: suggestion.found_in.clone(),
			signals: suggestion
				.signals
				.iter()
				.map(|signal| MigrationSignal {
					code: signal.code.clone(),
					text: signal.text.clone(),
					figures: signal
						.figures
						.iter()
						.map(|figure| MigrationFigure {
							name: figure.name.clone(),
							value: figure.value,
						})
						.collect(),
					date: signal.date.map(|date| date.to_string()),
				})
				.collect(),
			proposal: MigrationProposal {
				target: suggestion.proposed.target.map(money),
				target_date: suggestion.proposed.target_date.map(|date| date.to_string()),
				kind: suggestion.proposed.kind.map(Into::into),
				display_name: suggestion.proposed.display_name.clone(),
				icon: suggestion.proposed.icon.clone(),
				native_type: suggestion.proposed.native_type.clone(),
				native_meta: suggestion.proposed.native_meta.clone(),
			},
			conflicts: suggestion.conflicts.clone(),
			blocked: suggestion.blocked.clone(),
			blocked_by: suggestion.blocked_by.clone(),
			effects: suggestion.effects.iter().map(effect).collect(),
			kind_change: suggestion.kind_change.as_ref().map(kind_change),
			goal_preview: suggestion
				.goal_preview
				.as_ref()
				.map(|preview| MigrationGoalPreview {
					reached_month: preview.reached_month.map(Month::from),
					monthly: preview.monthly.map(money),
					months_left: preview.months_left,
				}),
			available_now: suggestion.available_now.map(|amount| amount.minor()),
			target_in_actual: suggestion.target_in_actual,
			makes_goals_group: suggestion.makes_goals_group,
			hidden_goals_group: suggestion.hidden_goals_group.clone(),
			fixed_dates: suggestion.fixed_dates,
			dismissed: suggestion.dismissed,
		}
	}
}

fn selection(selection: &MigrationSelection) -> Result<core::Selection, CoreError> {
	let items = selection
		.items
		.iter()
		.map(|item| {
			Ok(core::Selected {
				key: item.key.clone(),
				edits: core::Edits {
					target: item.edits.target.map(Money::from_minor),
					target_date: item
						.edits
						.target_date
						.as_deref()
						.filter(|date| !date.is_empty())
						.map(civil_date)
						.transpose()?,
					no_target_date: item.edits.target_date.as_deref() == Some(""),
					write_note_in_actual: item.edits.write_note_in_actual,
					kind: item.edits.kind.map(Into::into),
					display_name: item.edits.display_name.clone(),
					icon: item.edits.icon.clone(),
				},
			})
		})
		.collect::<Result<_, CoreError>>()?;
	Ok(core::Selection {
		items,
		consent_show_goals_group: selection.consent_show_goals_group,
		account_types: crate::account_type::pins(&selection.account_types)?,
	})
}

fn with_inputs<T>(
	today: CivilDate,
	read: impl FnOnce(&Inputs<'_>) -> Result<T, CoreError>,
) -> impl FnOnce(&BudgetData, &EnvelopeSheet, &Classification) -> Result<T, CoreError> {
	with_pins(today, Vec::new(), read)
}

/// MIG-11.3: the suggestions are computed on a copy with the pending account
/// types pinned.
pub(crate) fn with_pins<T>(
	today: CivilDate,
	pins: Vec<(veritas_domain::AccountId, veritas_domain::AccountLabel)>,
	read: impl FnOnce(&Inputs<'_>) -> Result<T, CoreError>,
) -> impl FnOnce(&BudgetData, &EnvelopeSheet, &Classification) -> Result<T, CoreError> {
	move |data, sheet, classification| {
		let patched =
			(!pins.is_empty()).then(|| veritas_session::account_type::pinned(data, &pins));
		read(&Inputs {
			data: patched.as_ref().unwrap_or(data),
			sheet,
			classification,
			today,
			name_key: &veritas_bridge::names::name_key,
		})
	}
}

#[uniffi::export]
impl Session {
	/// Every suggestion, recomputed now (MIG-1.6). Writes nothing (MIG-7.2).
	/// `today` is the local date, `YYYY-MM-DD`.
	pub fn migration_suggestions(
		&self,
		today: String,
		account_types: Vec<crate::account_type::PendingAccountType>,
	) -> Result<Vec<MigrationSuggestion>, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			let pins = crate::account_type::pins(&account_types)?;
			session.with_sheet_and_classification(
				today,
				with_pins(today, pins, |inputs| {
					Ok(core::suggestions(inputs)?
						.iter()
						.map(MigrationSuggestion::from)
						.collect())
				}),
			)
		})
	}

	/// MIG-2.4: the given suggestions with their figures recomputed for the
	/// user's edits: a goal's pace for its edited target and date, and a
	/// kind's counts, report figures and conflict for the chosen kind.
	/// Writes nothing.
	pub fn migration_preview(
		&self,
		selection: MigrationSelection,
		today: String,
	) -> Result<Vec<MigrationSuggestion>, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			let chosen = self::selection(&selection)?;
			let pins = chosen.account_types.clone();
			session.with_sheet_and_classification(
				today,
				with_pins(today, pins, |inputs| {
					Ok(core::preview(inputs, &chosen)?
						.iter()
						.map(MigrationSuggestion::from)
						.collect())
				}),
			)
		})
	}

	/// MIG-1.1 (#128): whether the sheet should offer itself now. Only an
	/// Actual or a YNAB import makes it pending, it stops once shown, and it is due only
	/// while at least one suggestion is at a shown level. The first offer after
	/// an import and a later re-arm ask the same question. A read-only budget
	/// can't record the offer as shown, so it never offers.
	pub fn migration_offer_due(&self, today: String) -> Result<bool, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			if session.read_only().is_some() {
				return Ok(false);
			}
			session.with_sheet_and_classification(today, with_inputs(today, core::offer_due))
		})
	}

	/// MIG-1.1: records the offer, as a settings write that is not an undo
	/// step (MIG-1.8).
	pub fn mark_migration_offered(&self) -> Result<Change, FfiError> {
		self.core
			.call(|session| {
				let rows = core::offered_rows(session.data()?);
				session.write_outside_undo(rows)
			})
			.map(|changes| Change::from(&changes))
	}

	/// MIG-1.6: "Don't suggest again", or with `dismissed` false, "Show
	/// dismissed" bringing one back. Not an undo step (MIG-1.8).
	pub fn set_migration_dismissed(
		&self,
		key: String,
		dismissed: bool,
	) -> Result<Change, FfiError> {
		self.core
			.call(|session| {
				let rows = core::dismissal_rows(session.data()?, &key, dismissed)?;
				session.write_outside_undo(rows)
			})
			.map(|changes| Change::from(&changes))
	}

	/// MIG-1.5: every ticked item as one command and one undo step, named
	/// "Upgrade to Veritas features". A key that is no longer suggested, or a
	/// blocked one, refuses it with nothing written.
	pub fn apply_migration(
		&self,
		selection: MigrationSelection,
		today: String,
	) -> Result<Change, FfiError> {
		self.core
			.call(|session| {
				let today = civil_date(&today)?;
				let chosen = self::selection(&selection)?;
				let pins = chosen.account_types.clone();
				let rows: Vec<Row> = session.with_sheet_and_classification(
					today,
					|data, sheet, classification| {
						with_pins(today, pins, |inputs| core::apply(inputs, data, &chosen))(
							data,
							sheet,
							classification,
						)
					},
				)?;
				session.perform(&PlannedRows {
					name: UndoName::UpgradeToVeritasFeatures,
					rows,
				})
			})
			.map(|changes| Change::from(&changes))
	}

	/// v41, GOAL-11.2: what the Turn into Goal sheet shows for one envelope.
	/// Writes nothing. An envelope the goal can't be made from carries
	/// `refusal`.
	pub fn goal_offer(&self, category_id: String, today: String) -> Result<GoalOffer, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.with_sheet_and_classification(
				today,
				with_inputs(today, |inputs| {
					let offer = core::goal_offer(
						inputs,
						&veritas_domain::CategoryId::new(category_id.as_str()),
					)?;
					Ok(GoalOffer {
						name: offer.name,
						refusal: offer.refusal,
						target: offer.target.map(money),
						target_date: offer.target_date.map(|date| date.to_string()),
						other_sources: offer
							.other_sources
							.into_iter()
							.map(|(words, amount, date)| GoalOfferSource {
								words,
								amount: money(amount),
								date: date.map(|date| date.to_string()),
							})
							.collect(),
						available: money(offer.available),
						moved_off_budget: money(offer.moved_off_budget),
						target_in_actual: offer.target_in_actual,
						makes_goals_group: offer.makes_goals_group,
						hidden_goals_group: offer.hidden_goals_group,
						preview: offer.preview.map(|preview| MigrationGoalPreview {
							reached_month: preview.reached_month.map(Month::from),
							monthly: preview.monthly.map(money),
							months_left: preview.months_left,
						}),
					})
				}),
			)
		})
	}

	/// v41, GOAL-11.3: one envelope becomes a goal, as one undo step named
	/// "Turn into Goal". Nothing is written when it is refused.
	pub fn turn_into_goal(&self, request: GoalRequest) -> Result<Change, FfiError> {
		self.core
			.call(|session| {
				let today = session.today();
				let target_date = request.target_date.as_deref().map(civil_date).transpose()?;
				let rows = session.with_sheet_and_classification(today, |data, sheet, _| {
					core::turn_into_goal(
						data,
						sheet,
						&core::GoalRequest {
							category: veritas_domain::CategoryId::new(request.category_id.as_str()),
							target: Money::from_minor(request.target),
							target_date,
							icon: request.icon.clone(),
							color: request.color.clone(),
							write_note_in_actual: request.write_note_in_actual,
							consent_show_goals_group: request.consent_show_goals_group,
						},
					)
				})?;
				session.perform(&PlannedRows {
					name: UndoName::TurnIntoGoal,
					rows,
				})
			})
			.map(|changes| Change::from(&changes))
	}

	/// v41, GOAL-12.4: the facts the Turn into Envelope confirm states.
	pub fn envelope_offer(
		&self,
		goal_id: String,
		today: String,
	) -> Result<EnvelopeOffer, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.with_sheet_and_classification(
				today,
				with_inputs(today, |inputs| {
					let offer = core::envelope_offer(
						inputs,
						&veritas_domain::GoalId::new(goal_id.as_str()),
					)?;
					Ok(EnvelopeOffer {
						name: offer.name,
						refusal: offer.refusal,
						target: money(offer.target),
						group_name: offer.group_name,
						reached_year: offer.reached_year,
						note_removed: offer.note_removed,
						note_stays: offer.note_stays,
					})
				}),
			)
		})
	}

	/// v41, GOAL-12.2: the goal becomes an envelope again, as one undo step
	/// named "Turn into Envelope". `group_id` answers `chooseGroup`.
	pub fn turn_into_envelope(
		&self,
		goal_id: String,
		group_id: Option<String>,
		today: String,
	) -> Result<MigrationRevert, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			let group = group_id.map(CategoryGroupId::new);
			let plan = session.with_sheet_and_classification(
				today,
				with_inputs(today, |inputs| {
					core::turn_into_envelope(
						inputs,
						&veritas_domain::GoalId::new(goal_id.as_str()),
						group.as_ref(),
					)
				}),
			)?;
			Ok(match plan {
				core::RevertPlan::Rows { rows, notes } => {
					let changes = session.perform(&PlannedRows {
						name: UndoName::TurnIntoEnvelope,
						rows,
					})?;
					MigrationRevert::Reverted {
						change: Change::from(&changes),
						notes,
					}
				}
				core::RevertPlan::ChooseGroup { message } => {
					MigrationRevert::ChooseGroup { message }
				}
				core::RevertPlan::ConfirmKind(_) => {
					return Err(CoreError::Invalid(
						"That goal can't be turned back.".to_owned(),
					));
				}
			})
		})
	}

	/// The converted items a Revert can still undo, after a reopen too.
	pub fn applied_migrations(&self) -> Result<Vec<AppliedMigration>, FfiError> {
		self.core.call(|session| {
			Ok(core::applied_items(session.data()?, session.today())?
				.into_iter()
				.map(|item| AppliedMigration {
					key: item.key,
					conversion: item.conversion.into(),
					subject_id: item.subject_id,
					subject_name: item.subject_name,
					kind: item.kind.map(Into::into),
					filing: item.filing.map(Into::into),
					closed: item.closed,
				})
				.collect())
		})
	}

	/// One item's Revert, its own undo step (MIG-2.3). `group_id` answers
	/// `ChooseGroup`; `confirmed` answers `ConfirmKind`.
	pub fn revert_migration(
		&self,
		key: String,
		group_id: Option<String>,
		confirmed: bool,
		today: String,
	) -> Result<MigrationRevert, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			let group = group_id.map(CategoryGroupId::new);
			let plan = session.with_sheet_and_classification(
				today,
				with_inputs(today, |inputs| {
					core::revert(inputs, &key, group.as_ref(), confirmed)
				}),
			)?;
			Ok(match plan {
				core::RevertPlan::Rows { rows, notes } => {
					let changes = session.perform(&PlannedRows {
						name: UndoName::RevertUpgrade,
						rows,
					})?;
					MigrationRevert::Reverted {
						change: Change::from(&changes),
						notes,
					}
				}
				core::RevertPlan::ChooseGroup { message } => {
					MigrationRevert::ChooseGroup { message }
				}
				core::RevertPlan::ConfirmKind(confirm) => MigrationRevert::ConfirmKind {
					change: kind_change(&confirm.change),
					effects: confirm.effects.iter().map(effect).collect(),
					replaces: confirm.replaces.map(Into::into),
				},
			})
		})
	}
}
