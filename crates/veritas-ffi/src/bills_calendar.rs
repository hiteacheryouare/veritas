//! The bills calendar (docs/finance/bills.md BL-8): one month's unpaid
//! dates, payments and paused dates, each on the day it belongs to.

use std::collections::BTreeMap;

use veritas_domain::{BudgetData, CivilDate, CoreError, Money, ScheduleId, YearMonth};
use veritas_rules::{Direction, DueDate, LinkedRows};
use veritas_session::filing::filing;

use crate::FfiError;
use crate::Month;
use crate::bills::{BillFiling, payee_name, schedule_payee_name, summary};
use crate::bills_page::{BillFigure, BillFlow, BillPartPaid, Sum, paid_in_part, part_paid};
use crate::budget::{civil_date, year_month};
use crate::session::Session;

/// v78, BL-8 rule 2. The order a day lists them in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, uniffi::Enum)]
pub enum CalendarState {
	Missed,
	/// Due today, or v86: paid in part, whatever its date.
	Due,
	Upcoming,
	/// On the day the money left, never the day it was due (rule 3).
	Paid,
	Received,
	Paused,
}

/// v78. One schedule on one day.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CalendarEntry {
	pub bill_id: String,
	/// The Veritas display name, then Actual's name.
	pub name: Option<String>,
	pub payee_name: Option<String>,
	pub icon: Option<String>,
	pub filing: BillFiling,
	pub flow: BillFlow,
	/// Its own account takes the money in: a deposit, or the receiving side
	/// of a move, as on its card (BL-6 rule 7).
	pub receives: bool,
	pub state: CalendarState,
	/// As scheduled, or exact from the rows once paid or received.
	pub amount: BillFigure,
	/// Payments or deposits in this entry; 0 for a date still unpaid or paused.
	pub payment_count: u32,
	/// Rule 4: a payment entered for a date after today.
	pub entered_ahead: bool,
	/// The schedule was deleted and only its payment is left.
	pub deleted: bool,
	/// v86. Set when the date is paid in part, and `amount` is what is left.
	#[uniffi(default = None)]
	pub part_paid: Option<BillPartPaid>,
}

/// v78. One day that holds something. The four totals are never netted (rule 8).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CalendarDay {
	/// `YYYY-MM-DD`.
	pub date: String,
	/// Missed, due, upcoming, paid, received, then paused, each by name.
	pub entries: Vec<CalendarEntry>,
	pub to_pay: BillFigure,
	pub paid: i64,
	pub coming_in: BillFigure,
	pub received: i64,
}

/// v78, BL-8. The days of `month` that hold something, in order.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillsCalendar {
	pub month: Month,
	pub days: Vec<CalendarDay>,
}

#[derive(Default)]
struct Day {
	entries: Vec<CalendarEntry>,
	to_pay: Sum,
	paid: Money,
	coming_in: Sum,
	received: Money,
}

fn month_end(month: YearMonth) -> Result<CivilDate, CoreError> {
	month
		.offset(1)?
		.first_day()
		.naive()
		.pred_opt()
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)
}

fn exact(amount: Money) -> BillFigure {
	BillFigure {
		low: amount.minor(),
		high: amount.minor(),
		..BillFigure::default()
	}
}

/// One item's payments on one day, one way.
#[derive(Default)]
struct DayTotal {
	amount: Money,
	count: u32,
	payee: Option<String>,
}

pub(crate) fn calendar(
	data: &BudgetData,
	month: YearMonth,
	today: CivilDate,
) -> Result<BillsCalendar, CoreError> {
	let start = month.first_day();
	let end = month_end(month)?;
	let linked = LinkedRows::new(data);
	let mut days: BTreeMap<CivilDate, Day> = BTreeMap::new();
	for schedule in data.schedules.values().filter(|s| !s.tombstone) {
		let id = &schedule.id;
		let paused =
			schedule.completed && data.schedule_meta.get(id).is_some_and(|meta| meta.paused);
		let in_month = |date: &CivilDate| (start..=end).contains(date);
		let mut resting = if paused {
			veritas_rules::paused_dates(data, &linked, id, end, today)
		} else {
			Vec::new()
		};
		resting.retain(in_month);
		let mut dates = veritas_rules::due_dates(data, &linked, id, end, today)?;
		dates.retain(|due| in_month(&due.date));
		resting.retain(|date| dates.iter().all(|due| due.date != *date));
		if dates.is_empty() && resting.is_empty() {
			continue;
		}
		let bill = summary(data, &linked, id, today)?;
		let direction = veritas_rules::direction(data, id);
		let range = veritas_rules::amount_range(data, id);
		let mut one = Sum::default();
		one.add(id, range)?;
		let entry = CalendarEntry {
			bill_id: bill.id.clone(),
			name: bill.display_name.clone().or_else(|| bill.name.clone()),
			payee_name: bill.payee_name.clone(),
			icon: bill.icon.clone(),
			filing: bill.filing,
			flow: direction.into(),
			receives: direction == Direction::In
				|| (direction == Direction::Move
					&& bill.scheduled_amount.is_some_and(|amount| amount > 0)),
			state: CalendarState::Paused,
			amount: one.figure()?,
			payment_count: 0,
			entered_ahead: false,
			deleted: false,
			part_paid: None,
		};
		for date in resting {
			days.entry(date).or_default().entries.push(entry.clone());
		}
		for due in dates {
			let DueDate {
				date, left: range, ..
			} = due;
			let day = days.entry(date).or_default();
			let mut one = Sum::default();
			one.add(id, range)?;
			match direction {
				Direction::Out => day.to_pay.add(id, range)?,
				Direction::In if date >= today => day.coming_in.add(id, range)?,
				Direction::In | Direction::Move => {}
			}
			day.entries.push(CalendarEntry {
				state: match date.cmp(&today) {
					_ if part_paid(&due) => CalendarState::Due,
					std::cmp::Ordering::Less => CalendarState::Missed,
					std::cmp::Ordering::Equal => CalendarState::Due,
					std::cmp::Ordering::Greater => CalendarState::Upcoming,
				},
				amount: one.figure()?,
				part_paid: paid_in_part(&due),
				..entry.clone()
			});
		}
	}

	let mut payments: BTreeMap<(CivilDate, ScheduleId, bool), DayTotal> = BTreeMap::new();
	for payment in veritas_rules::month_payments(data, &linked, month) {
		let sum = payments
			.entry((payment.date, payment.schedule, payment.out))
			.or_default();
		sum.amount = sum.amount.checked_add(payment.amount)?;
		sum.count = sum.count.checked_add(1).ok_or(CoreError::Overflow)?;
		if sum.payee.is_none() {
			sum.payee = payment
				.payee
				.as_ref()
				.and_then(|payee| payee_name(data, payee));
		}
	}
	for (
		(date, id, out),
		DayTotal {
			amount,
			count,
			payee,
		},
	) in payments
	{
		let schedule = data.schedules.get(&id);
		let live = schedule.is_some_and(|schedule| !schedule.tombstone);
		let meta = data.schedule_meta.get(&id);
		let day = days.entry(date).or_default();
		if out {
			day.paid = day.paid.checked_add(amount)?;
		} else {
			day.received = day.received.checked_add(amount)?;
		}
		day.entries.push(CalendarEntry {
			bill_id: id.to_string(),
			name: meta
				.and_then(|meta| meta.display_name.clone())
				.or_else(|| schedule.and_then(|schedule| schedule.name.clone())),
			payee_name: if live {
				schedule_payee_name(data, &id)
			} else {
				payee
			},
			icon: meta.and_then(|meta| meta.icon.clone()),
			filing: filing(data, &linked, &id, today)?.into(),
			flow: if out { BillFlow::Out } else { BillFlow::In },
			receives: !out,
			state: if out {
				CalendarState::Paid
			} else {
				CalendarState::Received
			},
			amount: exact(amount),
			payment_count: count,
			entered_ahead: date > today,
			deleted: !live,
			part_paid: None,
		});
	}

	Ok(BillsCalendar {
		month: month.into(),
		days: days
			.into_iter()
			.map(|(date, mut day)| {
				day.entries.sort_by(|a, b| {
					let named = |entry: &CalendarEntry| {
						entry.name.clone().or_else(|| entry.payee_name.clone())
					};
					a.state
						.cmp(&b.state)
						.then_with(|| named(a).cmp(&named(b)))
						.then_with(|| a.bill_id.cmp(&b.bill_id))
				});
				Ok(CalendarDay {
					date: date.to_string(),
					entries: day.entries,
					to_pay: day.to_pay.figure()?,
					paid: day.paid.minor(),
					coming_in: day.coming_in.figure()?,
					received: day.received.minor(),
				})
			})
			.collect::<Result<_, CoreError>>()?,
	})
}

#[uniffi::export]
impl Session {
	/// v78, BL-8: what one month holds, as of `today`, `YYYY-MM-DD`.
	pub fn bills_calendar(&self, month: Month, today: String) -> Result<BillsCalendar, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			calendar(session.data()?, year_month(month)?, today)
		})
	}
}
