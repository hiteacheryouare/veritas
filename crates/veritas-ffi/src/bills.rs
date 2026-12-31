//! The Bills screens (R-BILL-1 to R-BILL-5): the list, the editor, and the
//! upcoming tray and timeline. Bills are Actual schedules with the rule they
//! own; rules never show in the bill flow (R-BILL-4).

use std::collections::BTreeSet;

use chrono::{Days, Weekday};
use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, Filing, LiveRows, Money, PayeeId,
	ScheduleId,
};
use veritas_rules::{
	AmountKind, Bill, BillAmount as CoreAmount, BillDate as CoreDate, Frequency, LinkedRows,
	NotABill, Repeat, RepeatEnd, RepeatPattern, ScheduleStatus, WeekendMove, bill_dates,
	bill_status,
};

use veritas_session::filing::{self, BillIconChoice};

use crate::FfiError;
use crate::bill_tools::BillLine;
use crate::bills_page::{BillFlow, posts_amount};
use crate::budget::civil_date;
use crate::rules::{RuleAction, RuleCondition, RuleConditionsOp, rule_action, rule_condition};
use crate::session::Session;

/// Negative amounts are bills, positive ones income such as a paycheck (R-BILL-5).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillAmount {
	Exact {
		amount: i64,
	},
	/// "About": Actual matches within 7.5%.
	About {
		amount: i64,
	},
	/// Posts the rounded middle.
	Between {
		low: i64,
		high: i64,
	},
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillFrequency {
	Daily,
	Weekly,
	Monthly,
	Yearly,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillWeekday {
	Sunday,
	Monday,
	Tuesday,
	Wednesday,
	Thursday,
	Friday,
	Saturday,
}

/// Monthly only. `day` is 1 to 31 or −1 for the last day; `nth` is 1 to 5 or
/// −1 for the last such weekday.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillRepeatPattern {
	Day { day: i8 },
	Weekday { weekday: BillWeekday, nth: i8 },
}

/// Where a date that lands on a weekend moves to.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillWeekend {
	FridayBefore,
	MondayAfter,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum BillRepeatEnd {
	Never,
	AfterOccurrences {
		count: u32,
	},
	/// `YYYY-MM-DD`.
	OnDate {
		date: String,
	},
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillRepeat {
	/// `YYYY-MM-DD`.
	pub start: String,
	pub interval: u32,
	pub frequency: BillFrequency,
	/// Empty means the start's day of the month.
	pub patterns: Vec<BillRepeatPattern>,
	/// `nil` leaves weekends alone.
	pub weekend: Option<BillWeekend>,
	pub end: BillRepeatEnd,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum BillDate {
	/// `YYYY-MM-DD`.
	Once {
		date: String,
	},
	Repeat {
		repeat: BillRepeat,
	},
}

/// What the bill editor saves.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct BillDraft {
	pub name: Option<String>,
	pub payee_id: Option<String>,
	/// A bill without an account never posts.
	pub account_id: Option<String>,
	pub amount: BillAmount,
	pub date: BillDate,
	pub category_id: Option<String>,
	/// R-BILL-2: posts on its date, or waits in Upcoming for Paid.
	pub auto_post: bool,
	/// v64. The rule's other conditions and actions, as the bill editor
	/// leaves them. `nil` keeps the stored ones. Refused with "Some of its
	/// settings can only be changed in Actual, and the export keeps them."
	/// when the stored ones aren't
	/// `BillSummary.extrasEditable`, and when a condition or action would
	/// read as the bill's own payee, account, amount, date or category.
	#[uniffi(default = None)]
	pub extras: Option<BillExtras>,
	/// v78, BL-7 rule 7: where the editor files it, saved in the same undo
	/// step. `nil` keeps what is stored. Refused with `Invalid` when the
	/// bill's direction doesn't allow it.
	#[uniffi(default = None)]
	pub filed_as: Option<BillFiling>,
	/// v78: the tile the editor picked, saved in the same undo step. `nil`
	/// keeps what is stored.
	#[uniffi(default = None)]
	pub icon: Option<BillIconPick>,
	/// v86, LN-16. The bill's lines, exactly one of which takes the rest.
	/// Empty makes it an ordinary bill again, `nil` keeps what is stored. A
	/// saved bill's draft has them unless only Actual can edit them.
	#[uniffi(default = None)]
	pub lines: Option<Vec<BillLine>>,
}

/// v78, docs/finance/bills.md BL-7: where a schedule is listed and what it
/// is called. It never changes a figure.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum BillFiling {
	Bill,
	Paycheck,
	Scheduled,
}

impl From<Filing> for BillFiling {
	fn from(filing: Filing) -> Self {
		match filing {
			Filing::Bill => BillFiling::Bill,
			Filing::Paycheck => BillFiling::Paycheck,
			Filing::Scheduled => BillFiling::Scheduled,
		}
	}
}

impl From<BillFiling> for Filing {
	fn from(filing: BillFiling) -> Self {
		match filing {
			BillFiling::Bill => Filing::Bill,
			BillFiling::Paycheck => Filing::Paycheck,
			BillFiling::Scheduled => Filing::Scheduled,
		}
	}
}

/// v78. What the person picked for a schedule's tile. `letter` clears it,
/// so the tile shows the name's first letter.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum BillIconPick {
	Letter,
	/// An SF Symbol name or exactly one emoji.
	Icon {
		icon: String,
	},
	/// A PNG of at most 128 by 128 pixels and 128 KB, checked as an
	/// account's image is.
	Image {
		png: Vec<u8>,
	},
}

impl From<&BillIconPick> for BillIconChoice {
	fn from(pick: &BillIconPick) -> Self {
		match pick {
			BillIconPick::Letter => BillIconChoice::Letter,
			BillIconPick::Icon { icon } => BillIconChoice::Icon(icon.clone()),
			BillIconPick::Image { png } => BillIconChoice::Image(png.clone()),
		}
	}
}

/// v78. One schedule's uploaded picture.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillPicture {
	pub bill_id: String,
	pub png: Vec<u8>,
}

/// v78, BL-7 rule 4: where an unsaved draft may be filed, and where it is
/// filed when the person doesn't choose.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillFilingChoices {
	pub flow: BillFlow,
	/// The two places its direction allows, `scheduled` last.
	pub allowed: Vec<BillFiling>,
	pub default_filing: BillFiling,
}

/// v78, BL-7 rule 15: how a finished item finished.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillFinish {
	/// A one-time item with its payment in, or a scheduled transaction that
	/// has run out after its last one.
	Done,
	/// Ended by the person, or a bill or paycheck whose repeat has run out.
	Ended,
}

/// v64. What a bill's rule holds besides the bill's own fields: conditions
/// other than its payee, account, amount and date, and actions other than
/// its link and its category. Actual runs them with the bill's rule.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct BillExtras {
	pub conditions: Vec<RuleCondition>,
	pub actions: Vec<RuleAction>,
	/// How the rule joins all its conditions. Read only: a save keeps the
	/// stored one.
	pub conditions_op: RuleConditionsOp,
}

/// How a bill's amount matches a payment (`ScheduleAmountCell`,
/// `dc/components/schedules/SchedulesTable.tsx:66-147`).
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillAmountKind {
	Exact,
	About,
	Between,
}

/// v78, BL-5 rule 13 and BL-6 rule 11: why nothing can be posted for a bill.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillAccountProblem {
	/// The forecast leaves the bill out.
	NotChosen,
	/// Deleted, or missing from the budget. The forecast still expects the bill.
	Deleted,
	/// The forecast still expects the bill.
	Closed,
	/// The other account of a transfer is deleted, or missing from the budget.
	OtherDeleted,
	/// The other account of a transfer is closed.
	OtherClosed,
}

impl From<veritas_rules::AccountProblem> for BillAccountProblem {
	fn from(problem: veritas_rules::AccountProblem) -> Self {
		match problem {
			veritas_rules::AccountProblem::NotChosen => Self::NotChosen,
			veritas_rules::AccountProblem::Deleted => Self::Deleted,
			veritas_rules::AccountProblem::Closed => Self::Closed,
			veritas_rules::AccountProblem::OtherDeleted => Self::OtherDeleted,
			veritas_rules::AccountProblem::OtherClosed => Self::OtherClosed,
		}
	}
}

/// Why a bill is read-only ("Edit in Actual").
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillReadOnlyReason {
	/// The schedule's rule is gone.
	MissingRule,
	/// The rule's stored conditions or actions can't be read.
	UnreadableRule,
	/// No amount condition `extractScheduleConds` finds
	/// (`lc/shared/schedules.ts:255-281`).
	NoAmount,
	/// The amount, or an end of its range, isn't a whole number of minor units.
	UnsupportedAmount,
	/// No date condition.
	NoDate,
	/// A date or repeat shape the bill editor can't show.
	UnsupportedDate,
}

/// What a bill's rule holds besides what the bill editor shows. Saving
/// keeps it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillCustomPart {
	/// Conditions besides payee, account, date and amount.
	ExtraConditions,
	/// Actions besides the bill's link and one plain category.
	ExtraActions,
}

/// Pause and End both complete the schedule in Actual; only the label differs.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillState {
	Active,
	Paused,
	Ended,
}

/// Actual's schedule status, as of the `today` the query was given.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillStatus {
	Paid,
	Due,
	Upcoming,
	Missed,
	Scheduled,
	Completed,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct BillSummary {
	pub id: String,
	pub name: Option<String>,
	pub payee_id: Option<String>,
	pub payee_name: Option<String>,
	pub account_id: Option<String>,
	pub account_name: Option<String>,
	pub category_id: Option<String>,
	/// What a post writes, minor units; negative for a bill, positive for income.
	pub scheduled_amount: Option<i64>,
	/// v75: `flow == .in` (BL-6 rule 3), so a move between accounts is never income.
	pub is_income: bool,
	/// v75, BL-6 rule 3.
	pub flow: BillFlow,
	pub auto_post: bool,
	/// v78, BL-5 rule 13. `auto_post` with a problem never adds a transaction.
	#[uniffi(default = None)]
	pub account_problem: Option<BillAccountProblem>,
	/// v78. `account_problem` in the words a refused `payBill` answers with.
	#[uniffi(default = None)]
	pub account_refusal: Option<String>,
	/// `YYYY-MM-DD`.
	pub next_date: Option<String>,
	pub state: BillState,
	pub status: BillStatus,
	/// v39. The bill belongs in the list's Ended group: ended or completed
	/// (Pause keeps a bill out), a one-time bill whose payment is in, or a
	/// repeating bill whose last occurrence is paid and whose end date or
	/// count leaves nothing after it (Actual leaves that schedule
	/// active). A one-time bill still ahead of its date, a repeating bill
	/// with a date still to come or one still due, and a paused bill, are not.
	#[uniffi(default = false)]
	pub is_ended: bool,
	/// The editor's model. `nil` when Actual holds a schedule shape the bill
	/// screen can't show; that bill is read-only, "Edit in Actual".
	pub draft: Option<BillDraft>,
	/// The schedule's rule also holds conditions or actions the bill doesn't
	/// show; saving keeps them.
	pub custom_rule: bool,
	/// v13. `nil` when the schedule has no amount condition.
	#[uniffi(default = None)]
	pub amount_kind: Option<BillAmountKind>,
	/// v13. Why `draft` is `nil`; set exactly when it is.
	#[uniffi(default = None)]
	pub read_only_reason: Option<BillReadOnlyReason>,
	/// v13. What makes `custom_rule` true; empty exactly when it is false.
	#[uniffi(default = [])]
	pub custom_parts: Vec<BillCustomPart>,
	/// v64. The rule's extra conditions and actions, for the bill editor.
	/// Empty for a read-only bill.
	#[uniffi(default = None)]
	pub extras: Option<BillExtras>,
	/// v64. The bill editor can change every one of `extras`. When false the
	/// bill editor shows them read-only, "Some of its settings can only be
	/// changed in Actual, and the export keeps them.", and saving keeps them
	/// as stored.
	#[uniffi(default = false)]
	pub extras_editable: bool,
	/// v13. The amount of the most recent live transaction linked to the
	/// bill, in the bill's account when it has one, split lines left out.
	#[uniffi(default = None)]
	pub last_paid_amount: Option<i64>,
	/// v13. That transaction's date, `YYYY-MM-DD`.
	#[uniffi(default = None)]
	pub last_paid_date: Option<String>,
	/// v13. Whether Skip moves the bill: active, with a later date to move to.
	#[uniffi(default = false)]
	pub can_skip: bool,
	/// v26: the name Bills shows in Veritas only (MIG-6.2), before `name`
	/// and the payee's. Actual never sees it.
	#[uniffi(default = None)]
	pub display_name: Option<String>,
	/// v26: an SF Symbol name or one emoji, Veritas only (MIG-6.3).
	#[uniffi(default = None)]
	pub icon: Option<String>,
	/// v78, BL-7.
	pub filing: BillFiling,
	/// v78, BL-7 rule 4: the places it can be filed, `scheduled` last. Only
	/// `filing` for a schedule whose rule can't be read.
	pub allowed_filings: Vec<BillFiling>,
	/// v78, BL-7 rule 6: the person's own choice as stored, kept while the
	/// direction doesn't allow it. `nil` when they never made one.
	#[uniffi(default = None)]
	pub stored_filing: Option<BillFiling>,
	/// v78, BL-7 rule 15. Set exactly when `is_ended` is.
	#[uniffi(default = None)]
	pub finish: Option<BillFinish>,
	/// v78. Whether any payment or deposit was ever linked to it.
	#[uniffi(default = false)]
	pub has_posted: bool,
	/// v78, BL-6 rule 9. The latest payment or deposit that went its own way,
	/// as a magnitude. `nil` when there is none: a refund on a bill isn't one.
	#[uniffi(default = None)]
	pub last_amount: Option<i64>,
	/// v78. That payment's date, `YYYY-MM-DD`.
	#[uniffi(default = None)]
	pub last_date: Option<String>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct BillDetail {
	pub bill: BillSummary,
	/// The next few occurrences from `today`, weekend moves applied.
	pub next_dates: Vec<String>,
	/// Whether Paid dated `today` counts as paying the next occurrence in
	/// Actual. When it doesn't, Paid also moves the bill on itself. v30:
	/// Paid before the next date always moves the bill on at once, so this
	/// only matters on or after the next date.
	pub paid_today_counts: bool,
}

/// One occurrence in the upcoming tray or timeline.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct UpcomingBill {
	pub bill_id: String,
	/// v26: the Veritas display name when there is one (MIG-6.2), else
	/// Actual's name.
	pub name: Option<String>,
	pub payee_name: Option<String>,
	pub account_id: Option<String>,
	/// v13.
	#[uniffi(default = None)]
	pub account_name: Option<String>,
	/// v13. The bill's category, `nil` for a read-only bill or one without one.
	#[uniffi(default = None)]
	pub category_name: Option<String>,
	/// v13.
	#[uniffi(default = None)]
	pub amount_kind: Option<BillAmountKind>,
	/// `YYYY-MM-DD`.
	pub date: String,
	pub scheduled_amount: Option<i64>,
	/// v75: the amount as the bill states it, both ends of a range. `nil`
	/// when the bill has no amount Veritas can read.
	#[uniffi(default = None)]
	pub amount: Option<BillAmount>,
	/// v75: `flow == .in`.
	pub is_income: bool,
	/// v75, BL-6 rule 3.
	pub flow: BillFlow,
	/// v78, BL-7.
	pub filing: BillFiling,
	pub auto_post: bool,
	/// Due, Missed or Upcoming.
	pub status: BillStatus,
}

const UPCOMING_DAYS: i64 = 7;
const NEXT_DATES: usize = 5;
const MAX_PREVIEW_DATES: u32 = 100;

fn weekday_of(weekday: BillWeekday) -> Weekday {
	match weekday {
		BillWeekday::Sunday => Weekday::Sun,
		BillWeekday::Monday => Weekday::Mon,
		BillWeekday::Tuesday => Weekday::Tue,
		BillWeekday::Wednesday => Weekday::Wed,
		BillWeekday::Thursday => Weekday::Thu,
		BillWeekday::Friday => Weekday::Fri,
		BillWeekday::Saturday => Weekday::Sat,
	}
}

fn bill_weekday(weekday: Weekday) -> BillWeekday {
	match weekday {
		Weekday::Sun => BillWeekday::Sunday,
		Weekday::Mon => BillWeekday::Monday,
		Weekday::Tue => BillWeekday::Tuesday,
		Weekday::Wed => BillWeekday::Wednesday,
		Weekday::Thu => BillWeekday::Thursday,
		Weekday::Fri => BillWeekday::Friday,
		Weekday::Sat => BillWeekday::Saturday,
	}
}

fn some_id<T>(id: &Option<String>, make: impl Fn(&str) -> T) -> Option<T> {
	id.as_deref().filter(|id| !id.is_empty()).map(make)
}

/// A bill's rows with everything else its editor saves in the same step:
/// the rule's extras, where it is filed and its icon.
pub(crate) fn with_editor_rows(
	data: &BudgetData,
	id: &ScheduleId,
	rows: Vec<veritas_domain::Row>,
	draft: &BillDraft,
	today: CivilDate,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	let mut rows = with_extras(data, id, rows, draft)?;
	if let Some(lines) = &draft.lines {
		let lines: Vec<_> = lines.iter().map(Into::into).collect();
		rows = veritas_session::bills::with_lines(data, id, rows, &bill(draft)?, &lines)?;
	}
	rows.extend(filing::editor_rows(
		data,
		id,
		&bill(draft)?,
		draft.filed_as.map(Into::into),
		draft.icon.as_ref().map(Into::into).as_ref(),
		today,
	)?);
	Ok(rows)
}

/// A bill's rows with the draft's extras in its rule, when it has any.
fn with_extras(
	data: &BudgetData,
	id: &ScheduleId,
	rows: Vec<veritas_domain::Row>,
	draft: &BillDraft,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	let Some(extras) = &draft.extras else {
		return Ok(rows);
	};
	let conditions = crate::rules::core_conditions(&extras.conditions)?;
	let mut actions = crate::rules::core_actions(&extras.actions)?;
	if veritas_rules::bill_lines(data, id).is_some() {
		let stored = rows.iter().find_map(|row| match row {
			veritas_domain::Row::Rule(rule) => veritas_rules::bill_extras(data, rule),
			_ => None,
		});
		let stored = stored.map(|stored| stored.actions).unwrap_or_default();
		actions.extend(stored.into_iter().filter(|action| action.split > 0));
	}
	veritas_session::bills::with_extras(data, id, rows, (&conditions, &actions))
}

fn core_amount(amount: BillAmount) -> CoreAmount {
	match amount {
		BillAmount::Exact { amount } => CoreAmount::Exact(Money::from_minor(amount)),
		BillAmount::About { amount } => CoreAmount::About(Money::from_minor(amount)),
		BillAmount::Between { low, high } => {
			CoreAmount::Between(Money::from_minor(low), Money::from_minor(high))
		}
	}
}

/// The core bill a draft describes.
pub(crate) fn bill(draft: &BillDraft) -> Result<Bill, CoreError> {
	let amount = core_amount(draft.amount);
	let date = match &draft.date {
		BillDate::Once { date } => CoreDate::Once(civil_date(date)?),
		BillDate::Repeat { repeat } => CoreDate::Repeat(Repeat {
			start: civil_date(&repeat.start)?,
			interval: repeat.interval,
			frequency: match repeat.frequency {
				BillFrequency::Daily => Frequency::Daily,
				BillFrequency::Weekly => Frequency::Weekly,
				BillFrequency::Monthly => Frequency::Monthly,
				BillFrequency::Yearly => Frequency::Yearly,
			},
			patterns: repeat
				.patterns
				.iter()
				.map(|pattern| match *pattern {
					BillRepeatPattern::Day { day } => RepeatPattern::Day(day),
					BillRepeatPattern::Weekday { weekday, nth } => {
						RepeatPattern::Weekday(weekday_of(weekday), nth)
					}
				})
				.collect(),
			weekend: repeat.weekend.map(|weekend| match weekend {
				BillWeekend::FridayBefore => WeekendMove::Before,
				BillWeekend::MondayAfter => WeekendMove::After,
			}),
			end: match &repeat.end {
				BillRepeatEnd::Never => RepeatEnd::Never,
				BillRepeatEnd::AfterOccurrences { count } => RepeatEnd::AfterOccurrences(*count),
				BillRepeatEnd::OnDate { date } => RepeatEnd::OnDate(civil_date(date)?),
			},
		}),
	};
	Ok(Bill {
		name: draft.name.clone(),
		payee: some_id(&draft.payee_id, |id| PayeeId::new(id)),
		account: some_id(&draft.account_id, |id| AccountId::new(id)),
		amount,
		date,
		category: some_id(&draft.category_id, |id| CategoryId::new(id)),
		posts_transaction: draft.auto_post,
	})
}

fn draft(bill: &Bill) -> BillDraft {
	BillDraft {
		name: bill.name.clone(),
		payee_id: bill.payee.as_ref().map(ToString::to_string),
		account_id: bill.account.as_ref().map(ToString::to_string),
		amount: match bill.amount {
			CoreAmount::Exact(amount) => BillAmount::Exact {
				amount: amount.minor(),
			},
			CoreAmount::About(amount) => BillAmount::About {
				amount: amount.minor(),
			},
			CoreAmount::Between(low, high) => BillAmount::Between {
				low: low.minor(),
				high: high.minor(),
			},
		},
		date: match &bill.date {
			CoreDate::Once(date) => BillDate::Once {
				date: date.to_string(),
			},
			CoreDate::Repeat(repeat) => BillDate::Repeat {
				repeat: BillRepeat {
					start: repeat.start.to_string(),
					interval: repeat.interval,
					frequency: match repeat.frequency {
						Frequency::Daily => BillFrequency::Daily,
						Frequency::Weekly => BillFrequency::Weekly,
						Frequency::Monthly => BillFrequency::Monthly,
						Frequency::Yearly => BillFrequency::Yearly,
					},
					patterns: repeat
						.patterns
						.iter()
						.map(|pattern| match *pattern {
							RepeatPattern::Day(day) => BillRepeatPattern::Day { day },
							RepeatPattern::Weekday(weekday, nth) => BillRepeatPattern::Weekday {
								weekday: bill_weekday(weekday),
								nth,
							},
						})
						.collect(),
					weekend: repeat.weekend.map(|weekend| match weekend {
						WeekendMove::Before => BillWeekend::FridayBefore,
						WeekendMove::After => BillWeekend::MondayAfter,
					}),
					end: match repeat.end {
						RepeatEnd::Never => BillRepeatEnd::Never,
						RepeatEnd::AfterOccurrences(count) => {
							BillRepeatEnd::AfterOccurrences { count }
						}
						RepeatEnd::OnDate(date) => BillRepeatEnd::OnDate {
							date: date.to_string(),
						},
					},
				},
			},
		},
		category_id: bill.category.as_ref().map(ToString::to_string),
		auto_post: bill.posts_transaction,
		extras: None,
		filed_as: None,
		icon: None,
		lines: None,
	}
}

fn bill_status_of(status: ScheduleStatus) -> BillStatus {
	match status {
		ScheduleStatus::Paid => BillStatus::Paid,
		ScheduleStatus::Due => BillStatus::Due,
		ScheduleStatus::Upcoming => BillStatus::Upcoming,
		ScheduleStatus::Missed => BillStatus::Missed,
		ScheduleStatus::Scheduled => BillStatus::Scheduled,
		ScheduleStatus::Completed => BillStatus::Completed,
	}
}

pub(crate) fn payee_name(data: &BudgetData, payee: &PayeeId) -> Option<String> {
	let row = data.payees.get(payee)?;
	match &row.transfer_account {
		Some(account) => data.accounts.get(account).map(|a| a.name.clone()),
		None => Some(row.name.clone()),
	}
}

fn read_only_reason(reason: NotABill) -> BillReadOnlyReason {
	match reason {
		NotABill::MissingRule => BillReadOnlyReason::MissingRule,
		NotABill::UnreadableRule => BillReadOnlyReason::UnreadableRule,
		NotABill::NoAmount => BillReadOnlyReason::NoAmount,
		NotABill::UnsupportedAmount => BillReadOnlyReason::UnsupportedAmount,
		NotABill::NoDate => BillReadOnlyReason::NoDate,
		NotABill::UnsupportedDate => BillReadOnlyReason::UnsupportedDate,
	}
}

pub(crate) fn schedule_payee_name(data: &BudgetData, id: &ScheduleId) -> Option<String> {
	let (payee, ..) = veritas_rules::schedule_parts(data, id)?;
	payee_name(data, &payee?)
}

pub(crate) fn summary(
	data: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<BillSummary, CoreError> {
	let schedule = data
		.schedules
		.get(id)
		.filter(|schedule| !schedule.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "bill",
			id: id.to_string(),
		})?;
	let account_problem = veritas_rules::account_problem(data, id);
	let read = veritas_rules::read_bill(schedule, data.rules.get(&schedule.rule), data);
	let read_only = read.as_ref().err().copied().map(read_only_reason);
	let view = read.ok();
	let bill_rule = view.as_ref().and_then(|_| data.rules.get(&schedule.rule));
	let mut extras = bill_rule.and_then(|rule| veritas_rules::bill_extras(data, rule));
	let lines = view
		.as_ref()
		.and_then(|_| veritas_rules::bill_lines(data, id));
	let mut extra_actions = view.as_ref().is_some_and(|view| view.extra_actions);
	if let (Some(_), Some(extras)) = (&lines, &mut extras) {
		extras.actions.retain(|action| action.split == 0);
		extra_actions = !extras.actions.is_empty();
	}
	let conditions_op = match bill_rule.map(|rule| rule.conditions_op) {
		Some(veritas_domain::ConditionsOp::Or) => RuleConditionsOp::Or,
		_ => RuleConditionsOp::And,
	};
	// A schedule whose rule is missing or unreadable has no facts to read,
	// but it is still listed, read-only.
	let readable = !matches!(
		read_only,
		Some(BillReadOnlyReason::MissingRule | BillReadOnlyReason::UnreadableRule)
	);
	let last_paid = if readable {
		veritas_rules::last_paid(data, linked, id)?
	} else {
		None
	};
	let status = if readable {
		bill_status(data, linked, id, UPCOMING_DAYS, today)?
	} else {
		veritas_rules::status(
			schedule.next_date,
			schedule.completed,
			false,
			UPCOMING_DAYS,
			today,
		)
	};
	let (payee, account, amount) =
		veritas_rules::schedule_parts(data, id).unwrap_or((None, None, None));
	let state = match (schedule.completed, data.schedule_meta.get(id)) {
		(false, _) => BillState::Active,
		(true, Some(meta)) if meta.paused => BillState::Paused,
		(true, _) => BillState::Ended,
	};
	let status = bill_status_of(status);
	let flow = BillFlow::from(veritas_rules::direction(data, id));
	let is_ended = match state {
		BillState::Ended => true,
		BillState::Paused => false,
		BillState::Active => {
			status == BillStatus::Paid
				&& (veritas_rules::is_one_time(data, id) == Some(true)
					|| veritas_rules::has_run_out(data, id) == Some(true))
		}
	};
	let one_time = veritas_rules::is_one_time(data, id) == Some(true);
	let run_out = veritas_rules::has_run_out(data, id) == Some(true);
	let filing = filing::filing(data, linked, id, today)?;
	let last_linked = veritas_rules::last_linked(data, linked, id);
	let has_posted = veritas_rules::has_linked(data, linked, id);
	let finish = is_ended.then(|| {
		let done = one_time || (run_out && filing == Filing::Scheduled);
		if done && has_posted {
			BillFinish::Done
		} else {
			BillFinish::Ended
		}
	});
	Ok(BillSummary {
		filing: filing.into(),
		allowed_filings: match veritas_rules::schedule_route(data, id) {
			Some(route) => filing::allowed(route.direction).map(Into::into).to_vec(),
			None => vec![filing.into()],
		},
		stored_filing: data
			.schedule_meta
			.get(id)
			.and_then(|meta| meta.filed_as)
			.map(Into::into),
		finish,
		has_posted,
		last_amount: last_linked.map(|(_, amount)| amount.minor()),
		last_date: last_linked.map(|(date, _)| date.to_string()),
		id: id.to_string(),
		name: schedule.name.clone(),
		payee_name: payee.as_ref().and_then(|p| payee_name(data, p)),
		payee_id: payee.as_ref().map(ToString::to_string),
		account_name: account
			.as_ref()
			.and_then(|a| data.accounts.get(a))
			.map(|a| a.name.clone()),
		account_id: account.as_ref().map(ToString::to_string),
		category_id: view
			.as_ref()
			.and_then(|view| view.bill.category.as_ref())
			.map(ToString::to_string),
		scheduled_amount: amount,
		is_income: flow == BillFlow::In,
		flow,
		auto_post: schedule.posts_transaction,
		account_problem: account_problem.map(Into::into),
		account_refusal: account_problem.map(|problem| problem.refusal().to_owned()),
		next_date: schedule.next_date.map(|date| date.to_string()),
		state,
		status,
		is_ended,
		custom_rule: view.as_ref().is_some_and(|view| {
			view.custom_rule && (view.extra_conditions || extra_actions || !view.extra_actions)
		}),
		custom_parts: view.as_ref().map_or_else(Vec::new, |view| {
			[
				(view.extra_conditions, BillCustomPart::ExtraConditions),
				(extra_actions, BillCustomPart::ExtraActions),
			]
			.into_iter()
			.filter_map(|(on, part)| on.then_some(part))
			.collect()
		}),
		extras_editable: extras.as_ref().is_some_and(|extras| extras.editable),
		extras: extras.map(|extras| BillExtras {
			conditions: extras.conditions.into_iter().map(rule_condition).collect(),
			actions: extras.actions.into_iter().map(rule_action).collect(),
			conditions_op,
		}),
		draft: view.map(|view| BillDraft {
			lines: lines.map(|lines| lines.iter().map(Into::into).collect()),
			..draft(&view.bill)
		}),
		amount_kind: veritas_rules::amount_kind(schedule, data).map(|kind| match kind {
			AmountKind::Exact => BillAmountKind::Exact,
			AmountKind::About => BillAmountKind::About,
			AmountKind::Between => BillAmountKind::Between,
		}),
		read_only_reason: read_only,
		last_paid_amount: last_paid.map(|(_, amount)| amount.minor()),
		last_paid_date: last_paid.map(|(date, _)| date.to_string()),
		can_skip: readable && veritas_rules::can_skip(data, id)?,
		display_name: data
			.schedule_meta
			.get(id)
			.and_then(|meta| meta.display_name.clone()),
		icon: data
			.schedule_meta
			.get(id)
			.and_then(|meta| meta.icon.clone()),
	})
}

fn sorted(mut bills: Vec<BillSummary>) -> Vec<BillSummary> {
	bills.sort_by(|a, b| {
		(a.state != BillState::Active)
			.cmp(&(b.state != BillState::Active))
			.then_with(|| a.next_date.is_none().cmp(&b.next_date.is_none()))
			.then_with(|| a.next_date.cmp(&b.next_date))
			.then_with(|| a.name.cmp(&b.name))
			.then_with(|| a.id.cmp(&b.id))
	});
	bills
}

pub(crate) fn bills(data: &BudgetData, today: CivilDate) -> Result<Vec<BillSummary>, CoreError> {
	bills_except(
		data,
		&LinkedRows::among(&LiveRows::new(data)),
		&BTreeSet::new(),
		today,
	)
}

pub(crate) fn bills_except(
	data: &BudgetData,
	linked: &LinkedRows,
	left_out: &BTreeSet<ScheduleId>,
	today: CivilDate,
) -> Result<Vec<BillSummary>, CoreError> {
	let mut out = Vec::new();
	for schedule in data
		.schedules
		.values()
		.filter(|schedule| !schedule.tombstone && !left_out.contains(&schedule.id))
	{
		out.push(summary(data, linked, &schedule.id, today)?);
	}
	Ok(sorted(out))
}

pub(crate) fn bill_detail(
	data: &BudgetData,
	id: &str,
	today: CivilDate,
) -> Result<BillDetail, CoreError> {
	let id = ScheduleId::new(id);
	let bill = summary(data, &LinkedRows::new(data), &id, today)?;
	let far = today
		.naive()
		.checked_add_days(Days::new(366 * 5))
		.map_or(today, CivilDate::from);
	let next_dates = if bill.state == BillState::Active {
		let start = data.schedules[&id]
			.next_date
			.map_or(today, |next| next.min(today));
		bill_dates(data, &id, start.max(today), far)
			.unwrap_or_default()
			.into_iter()
			.take(NEXT_DATES)
			.map(|date| date.to_string())
			.collect()
	} else {
		Vec::new()
	};
	Ok(BillDetail {
		paid_today_counts: match bill.read_only_reason {
			Some(BillReadOnlyReason::MissingRule | BillReadOnlyReason::UnreadableRule) => false,
			_ => veritas_rules::counts_as_paid(data, &id, today)?,
		},
		bill,
		next_dates,
	})
}

/// Every unpaid occurrence of an active bill through `today + days`, oldest
/// first (BL-6 rule 2): missed ones Actual's service would still count, then
/// due and upcoming ones.
pub(crate) fn upcoming(
	data: &BudgetData,
	days: u32,
	today: CivilDate,
) -> Result<Vec<UpcomingBill>, CoreError> {
	let end = today
		.naive()
		.checked_add_days(Days::new(u64::from(days)))
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)?;
	let linked = LinkedRows::new(data);
	let mut out = Vec::new();
	for schedule in data
		.schedules
		.values()
		.filter(|schedule| !schedule.tombstone)
	{
		let dates = veritas_rules::due_dates(data, &linked, &schedule.id, end, today)?;
		if !dates.iter().any(|due| due.date <= end) {
			continue;
		}
		let bill = summary(data, &linked, &schedule.id, today)?;
		let amount = stated_amount(data, &schedule.id, &bill);
		for due in dates.into_iter().filter(|due| due.date <= end) {
			let date = due.date;
			let own = due.own.and(posts_amount(&due, bill.scheduled_amount));
			let status = match date.cmp(&today) {
				std::cmp::Ordering::Less => BillStatus::Missed,
				std::cmp::Ordering::Equal => BillStatus::Due,
				std::cmp::Ordering::Greater => BillStatus::Upcoming,
			};
			out.push(UpcomingBill {
				bill_id: bill.id.clone(),
				name: bill.display_name.clone().or_else(|| bill.name.clone()),
				payee_name: bill.payee_name.clone(),
				account_id: bill.account_id.clone(),
				account_name: bill.account_name.clone(),
				category_name: bill
					.category_id
					.as_ref()
					.and_then(|id| data.categories.get(&CategoryId::new(id.as_str())))
					.filter(|category| !category.tombstone)
					.map(|category| category.name.clone()),
				amount_kind: bill.amount_kind,
				date: date.to_string(),
				scheduled_amount: own.or(bill.scheduled_amount),
				amount: match own {
					Some(amount) if due.left.is_some_and(|left| left.about) => {
						Some(BillAmount::About { amount })
					}
					Some(amount) => Some(BillAmount::Exact { amount }),
					None => amount,
				},
				is_income: bill.is_income,
				flow: bill.flow,
				filing: bill.filing,
				auto_post: veritas_rules::auto_posting(data, &schedule.id),
				status,
			});
		}
	}
	out.sort_by(|a, b| {
		a.date
			.cmp(&b.date)
			.then_with(|| a.name.cmp(&b.name))
			.then_with(|| a.bill_id.cmp(&b.bill_id))
	});
	Ok(out)
}

/// The editor's amount, or for a bill it can't show, the stored one rebuilt
/// with the scheduled amount's sign.
fn stated_amount(data: &BudgetData, id: &ScheduleId, bill: &BillSummary) -> Option<BillAmount> {
	if let Some(draft) = &bill.draft {
		return Some(draft.amount);
	}
	let range = veritas_rules::amount_range(data, id)?;
	let sign = if bill.scheduled_amount.is_some_and(|amount| amount > 0) {
		1
	} else {
		-1
	};
	let (low, high) = (sign * range.low.minor(), sign * range.high.minor());
	Some(match bill.amount_kind? {
		BillAmountKind::Exact => BillAmount::Exact { amount: low },
		BillAmountKind::About => BillAmount::About { amount: low },
		BillAmountKind::Between => BillAmount::Between { low, high },
	})
}

fn pictures(data: &BudgetData) -> Vec<BillPicture> {
	data.schedule_meta
		.iter()
		.filter_map(|(id, meta)| {
			Some(BillPicture {
				bill_id: id.to_string(),
				png: meta.shown_image()?.to_vec(),
			})
		})
		.collect()
}

fn filing_choices(
	data: &BudgetData,
	model: &BillDraft,
	today: CivilDate,
) -> Result<BillFilingChoices, CoreError> {
	let route = bill(model)?.route(data);
	Ok(BillFilingChoices {
		flow: route.direction.into(),
		allowed: filing::allowed(route.direction).map(Into::into).to_vec(),
		default_filing: filing::default_filing(data, &route, |account| {
			veritas_session::loans::balance_on(data, account, today)
		})?
		.into(),
	})
}

/// The dates the schedule editor previews for a draft's date, up to
/// `count` (Actual's editor shows 3, `dc/hooks/useScheduleEdit.ts:325-328`;
/// its repeat picker 4, `dc/components/select/RecurringSchedulePicker.tsx:412-415`).
pub(crate) fn preview_dates(
	model: &BillDraft,
	today: CivilDate,
	count: u32,
) -> Result<Vec<String>, CoreError> {
	if count > MAX_PREVIEW_DATES {
		return Err(CoreError::Invalid(format!(
			"Preview at most {MAX_PREVIEW_DATES} dates"
		)));
	}
	Ok(bill(model)?
		.upcoming_dates(today, count as usize)?
		.into_iter()
		.map(|date| date.to_string())
		.collect())
}

/// The next dates Actual's schedule editor previews for an unsaved or edited
/// bill, at most `count` (up to 100): a one-time date when it is `today` or
/// later, or the repeat's next occurrences from `today`, each moved off the
/// weekend. `Invalid` where Actual's editor says "Invalid rule". Nothing is
/// saved, and a draft the preview accepts can still fail `createBill`'s checks.
#[uniffi::export]
pub fn preview_bill_dates(
	bill: BillDraft,
	today: String,
	count: u32,
) -> Result<Vec<String>, FfiError> {
	crate::guard(|| preview_dates(&bill, civil_date(&today)?, count))
}

/// v64, BL-2 rule 4: the warning beside an extra condition that shares no
/// value with the bill's own `amount`, so Actual never links a payment to the
/// bill. `nil` otherwise, and for a rule whose conditions join with "or",
/// where an extra condition widens the match. Saving still goes ahead.
#[uniffi::export]
pub fn bill_extra_warning(
	amount: BillAmount,
	condition: RuleCondition,
	conditions_op: RuleConditionsOp,
) -> Result<Option<String>, FfiError> {
	crate::guard(|| {
		if conditions_op == RuleConditionsOp::Or {
			return Ok(None);
		}
		let amount = core_amount(amount);
		let condition = crate::rules::core_conditions(std::slice::from_ref(&condition))?;
		Ok(condition
			.first()
			.filter(|condition| veritas_rules::never_links(amount, condition))
			.map(|_| veritas_rules::NEVER_LINKS.to_owned()))
	})
}

#[uniffi::export]
impl Session {
	/// Every bill, active ones first by next date, then paused and ended
	/// ones. `today` is the local date, `YYYY-MM-DD`.
	pub fn bills(&self, today: String) -> Result<Vec<BillSummary>, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			bills(session.data()?, today)
		})
	}

	/// v78. Every schedule's uploaded picture, a deleted schedule's
	/// included, since its payments still show. A schedule with a symbol or
	/// an emoji has none.
	pub fn bill_pictures(&self) -> Result<Vec<BillPicture>, FfiError> {
		self.core.call(|session| Ok(pictures(session.data()?)))
	}

	/// v78, BL-7: where `bill` may be filed as it stands in the editor.
	/// Writes nothing.
	pub fn bill_filing_choices(
		&self,
		bill: BillDraft,
		today: String,
	) -> Result<BillFilingChoices, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			filing_choices(session.data()?, &bill, today)
		})
	}

	/// One bill for the editor, with its next few dates.
	pub fn bill(&self, bill_id: String, today: String) -> Result<BillDetail, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			bill_detail(session.data()?, &bill_id, today)
		})
	}

	/// The upcoming tray (Actual shows 7 days) and the timeline: unpaid
	/// occurrences through `today + days`, oldest first.
	pub fn upcoming(&self, days: u32, today: String) -> Result<Vec<UpcomingBill>, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			upcoming(session.data()?, days, today)
		})
	}
}
