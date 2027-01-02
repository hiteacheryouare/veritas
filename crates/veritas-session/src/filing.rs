//! Bills, paychecks and scheduled transactions (docs/finance/bills.md BL-7):
//! where a schedule is filed, where it may be, and moving it. Filing never
//! changes a figure or one of Actual's rows.

use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, Filing, Money, Row, ScheduleId, ScheduleMeta,
	ScheduleMetaRow, check_identity_image, is_goal_icon,
};
use veritas_rules::{Bill, Direction, LinkedRows, Route};

/// What the person picked for a schedule's tile. `Letter` clears it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum BillIconChoice {
	Letter,
	Icon(String),
	Image(Vec<u8>),
}

/// Rule 4: money out is never a paycheck, and money in never a bill.
pub fn allowed(direction: Direction) -> [Filing; 2] {
	match direction {
		Direction::Out | Direction::Move => [Filing::Bill, Filing::Scheduled],
		Direction::In => [Filing::Paycheck, Filing::Scheduled],
	}
}

/// Rule 1's table, first match first. `balance` is an account's balance today.
pub fn default_filing(
	data: &BudgetData,
	route: &Route,
	balance: impl FnOnce(&AccountId) -> Result<Money, CoreError>,
) -> Result<Filing, CoreError> {
	if route.one_time {
		return Ok(Filing::Scheduled);
	}
	Ok(match (route.direction, &route.receiver) {
		(Direction::In, _) => Filing::Paycheck,
		(Direction::Out, None) => Filing::Bill,
		(Direction::Out, Some(Some(receiver)))
			if data
				.accounts
				.get(receiver)
				.is_some_and(|account| !account.tombstone) =>
		{
			if crate::overview::placement(data, receiver, balance(receiver)?).0 {
				Filing::Bill
			} else {
				Filing::Scheduled
			}
		}
		(Direction::Out, Some(_)) | (Direction::Move, _) => Filing::Scheduled,
	})
}

/// Where the schedule is listed: the stored choice while its direction
/// allows it (rule 6), else the default. A deleted schedule keeps its
/// filing, and one whose rule can't be read is filed by its rows (rule 16).
pub fn filing(
	data: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<Filing, CoreError> {
	let Some(route) = veritas_rules::schedule_route(data, id) else {
		return Ok(if veritas_rules::only_received(data, linked, id) {
			Filing::Scheduled
		} else {
			Filing::Bill
		});
	};
	let chosen = data
		.schedule_meta
		.get(id)
		.and_then(|meta| meta.filed_as)
		.filter(|chosen| allowed(route.direction).contains(chosen));
	match chosen {
		Some(chosen) => Ok(chosen),
		None => default_filing(data, &route, |account| linked.balance_on(account, today)),
	}
}

/// The places the budget's schedules are listed, for what an export says it leaves out.
pub fn filings_in_use(data: &BudgetData, today: CivilDate) -> Result<BTreeSet<Filing>, CoreError> {
	let linked = LinkedRows::new(data);
	data.schedules
		.values()
		.filter(|schedule| !schedule.tombstone)
		.map(|schedule| filing(data, &linked, &schedule.id, today))
		.collect()
}

fn meta(data: &BudgetData, id: &ScheduleId) -> ScheduleMeta {
	data.schedule_meta.get(id).cloned().unwrap_or_default()
}

fn written(data: &BudgetData, id: &ScheduleId, after: ScheduleMeta) -> Vec<Row> {
	if meta(data, id) == after {
		return Vec::new();
	}
	vec![Row::ScheduleMeta(ScheduleMetaRow {
		schedule: id.clone(),
		meta: after,
	})]
}

const NOT_A_BILL: &str =
	"Money coming in can't be a bill. File it as a paycheck or a scheduled transaction.";
const NOT_A_PAYCHECK: &str =
	"Only money coming in can be a paycheck. File this as a bill or a scheduled transaction.";

fn stored_filing(
	data: &BudgetData,
	route: &Route,
	chosen: Filing,
	today: CivilDate,
) -> Result<Option<Filing>, CoreError> {
	if !allowed(route.direction).contains(&chosen) {
		return Err(CoreError::Invalid(
			match route.direction {
				Direction::In => NOT_A_BILL,
				Direction::Out | Direction::Move => NOT_A_PAYCHECK,
			}
			.to_owned(),
		));
	}
	let default = default_filing(data, route, |account| {
		crate::loans::balance_on(data, account, today)
	})?;
	Ok((default != chosen).then_some(chosen))
}

fn with_icon(meta: ScheduleMeta, choice: &BillIconChoice) -> Result<ScheduleMeta, CoreError> {
	let (icon, image) = match choice {
		BillIconChoice::Letter => (None, None),
		BillIconChoice::Icon(icon) if is_goal_icon(icon) || meta.icon.as_ref() == Some(icon) => {
			(Some(icon.clone()), None)
		}
		BillIconChoice::Icon(_) => {
			return Err(CoreError::Invalid(
				"Choose a symbol or one emoji.".to_owned(),
			));
		}
		BillIconChoice::Image(bytes) => {
			check_identity_image(bytes)
				.map_err(|message| CoreError::Invalid(message.to_owned()))?;
			(None, Some(bytes.clone()))
		}
	};
	Ok(ScheduleMeta {
		icon,
		image,
		..meta
	})
}

fn live(data: &BudgetData, id: &ScheduleId) -> Result<(), CoreError> {
	data.schedules
		.get(id)
		.filter(|schedule| !schedule.tombstone)
		.map(|_| ())
		.ok_or_else(|| CoreError::NotFound {
			entity: "bill",
			id: id.to_string(),
		})
}

/// Rule 5: files a schedule somewhere its direction allows. The default
/// filing clears the field.
pub fn file_schedule(
	data: &BudgetData,
	id: &ScheduleId,
	chosen: Filing,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	live(data, id)?;
	let route = veritas_rules::schedule_route(data, id).ok_or_else(|| {
		CoreError::Invalid(
			"Its settings are missing, so it can't be filed anywhere else.".to_owned(),
		)
	})?;
	let filed_as = stored_filing(data, &route, chosen, today)?;
	Ok(written(
		data,
		id,
		ScheduleMeta {
			filed_as,
			..meta(data, id)
		},
	))
}

/// A schedule's symbol, emoji or picture, kept only in Veritas.
pub fn set_bill_icon(
	data: &BudgetData,
	id: &ScheduleId,
	choice: &BillIconChoice,
) -> Result<Vec<Row>, CoreError> {
	live(data, id)?;
	Ok(written(data, id, with_icon(meta(data, id), choice)?))
}

/// What the editor saves beside the bill itself, in the same undo step
/// (rule 7). `None` leaves what is stored.
pub fn editor_rows(
	data: &BudgetData,
	id: &ScheduleId,
	bill: &Bill,
	chosen: Option<Filing>,
	icon: Option<&BillIconChoice>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let mut after = meta(data, id);
	if let Some(chosen) = chosen {
		after.filed_as = stored_filing(data, &bill.route(data), chosen, today)?;
	}
	if let Some(icon) = icon {
		after = with_icon(after, icon)?;
	}
	Ok(written(data, id, after))
}
