use std::collections::BTreeSet;

use veritas_domain::{
	AccountInterest, BudgetData, CivilDate, CoreError, HeldDays, InterestPeriod, LoanMethod, Money,
	PeriodStatus, Row, Transaction, day_after, day_before, interest_day_from, interest_day_until,
};
use veritas_rules::day_share;

use super::redo::{Fixed, Reworked, Stays, magnitude};
use super::spans::{Removed, let_go};
use super::{invalid, put_period, remove_period, words};
use crate::transactions::storable;

/// Rows from before the day a loan's interest counts from, cut to the days a
/// change leaves them (INT-4.1a, INT-4.1g). They can't be worked out again.
#[derive(Clone, Debug, Default, PartialEq)]
pub(super) struct Cut {
	pub(super) rows: Vec<Row>,
	pub(super) reworked: Vec<Reworked>,
	pub(super) stays: Vec<Stays>,
	/// Those the days left come to nothing for (INT-9.2).
	pub(super) removed: Removed,
	/// The last days of the periods it cut, or left whole because the figure is
	/// the person's own.
	pub(super) ends: BTreeSet<CivilDate>,
}

/// Why rows are cut, which says what days they keep.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Cuts {
	Stretch {
		from: Option<CivilDate>,
		until: Option<CivilDate>,
	},
	/// The balance includes the interest through this day.
	InBalance(CivilDate),
}

impl Cuts {
	fn days(self) -> Result<(Option<CivilDate>, Option<CivilDate>), CoreError> {
		match self {
			Cuts::Stretch { from, until } => Ok((from, until)),
			Cuts::InBalance(through) => Ok((Some(day_after(through)?), None)),
		}
	}

	/// Whether the balance has what a row through `last` took of a typed unpaid
	/// figure, as it does unless that was about a payment since.
	fn has_taken(self, settings: &AccountInterest, last: CivilDate) -> bool {
		let Cuts::InBalance(through) = self else {
			return false;
		};
		let since = |(day, _)| day > through && day <= last;
		!settings.left_unpaid.is_some_and(since)
	}
}

/// Cuts each row `picks` that has days before `start`, the day interest counts
/// from, and is only partly in the days `cuts` leaves. Days another record
/// holds stay with that one, and so does its date.
pub(super) fn cut(
	data: &BudgetData,
	settings: &AccountInterest,
	start: CivilDate,
	picks: impl Fn(&InterestPeriod) -> bool,
	cuts: Cuts,
) -> Result<Cut, CoreError> {
	let (from, until) = cuts.days()?;
	let mut cut = Cut::default();
	let unit = data.format.smallest_unit();
	// The days left are all charged from the start.
	if from >= Some(start) {
		return Ok(cut);
	}
	let recorded = data.periods_of(&settings.account).filter(|period| {
		period.status != PeriodStatus::Rejected && period.is_settled(start) && picks(period)
	});
	let taken = |end: CivilDate| {
		let end = (settings.account.clone(), end);
		data.interest_periods.contains_key(&end)
	};
	let mut placed = BTreeSet::new();
	for period in recorded {
		let days = covers(settings, period)?;
		let earlier = data.periods_of(&settings.account);
		let earlier = earlier.filter(|other| other.end < period.end);
		let earlier = earlier.map(|other| covers(settings, other));
		let earlier = earlier.collect::<Result<Vec<_>, _>>()?;
		let end = until.map_or(period.end, |until| until.min(period.end));
		let kept = HeldDays {
			from: from.map_or(days.from, |from| from.max(days.from)),
			through: days.through.min(end),
		};
		if kept.through < kept.from || kept == days && end == period.end {
			continue;
		}
		let left = kept.without(&earlier)?;
		// A month doesn't charge the due date it starts on by itself.
		let starts_a_month = settings.loan_method() == Some(LoanMethod::Monthly)
			&& end != period.end
			&& interest_day_from(end, settings.interest_day)? == end;
		let first = HeldDays { from: end, ..kept };
		let comes_out = left == 0 || starts_a_month && left == first.without(&earlier)?;
		cut.ends.insert(period.end);
		let row = data.interest_row(period);
		if let Some(row) = row {
			if row.cleared || row.reconciled {
				return Err(invalid(words::cleared(row.date)));
			}
			if data.estimate_row(period).is_none() {
				cut.stays.push(Stays {
					row: magnitude(row.date, row.amount)?,
					why: Fixed::OwnFigure,
				});
				continue;
			}
		}
		let all = days.without(&earlier)?.max(left).max(1);
		// What it took of a typed figure is for no days.
		let took = period.took_unpaid;
		let keeps = took.filter(|_| !cuts.has_taken(settings, period.end));
		let share = |figure: Money| -> Result<Money, CoreError> {
			let size = figure.checked_abs()?;
			let took = took.map_or(Money::ZERO, |took| took.min(size));
			let built = day_share(size.checked_sub(took)?, left, all, unit)?;
			let size = built.checked_add(keeps.map_or(Money::ZERO, |_| took))?;
			if figure.is_negative() {
				size.checked_neg()
			} else {
				Ok(size)
			}
		};
		let figure = period.computed.map(share).transpose()?;
		if comes_out || figure == Some(Money::ZERO) {
			let nothing_left = let_go(data, &settings.account, |other| other == period)?;
			cut.removed.join(nothing_left)?;
			continue;
		}
		// Two records can't have one last day, so only the row takes the date.
		let named = if taken(end) || placed.contains(&end) {
			period.end
		} else {
			end
		};
		placed.insert(named);
		if named != period.end {
			cut.rows.push(remove_period(period));
		}
		cut.rows.push(put_period(InterestPeriod {
			start: from.map_or(period.start, |from| from.max(period.start)),
			end: named,
			computed: figure,
			holds: Some(kept),
			took_unpaid: keeps,
			..period.clone()
		}));
		if let (Some(row), Some(figure)) = (row, figure) {
			let date = if end == period.end { row.date } else { end };
			let amount = storable(figure)?;
			cut.reworked.push(Reworked {
				was: magnitude(row.date, row.amount)?,
				now: magnitude(date, amount)?,
			});
			cut.rows.push(Row::Transaction(Transaction {
				date,
				amount,
				..row.clone()
			}));
		}
	}
	Ok(cut)
}

/// The days a period's figure is for. A monthly one that doesn't say has those
/// from the due date before it, and not its own when it is one.
fn covers(settings: &AccountInterest, period: &InterestPeriod) -> Result<HeldDays, CoreError> {
	if let Some(days) = period.holds {
		return Ok(days);
	}
	let (start, end, day) = (period.start, period.end, settings.interest_day);
	if settings.loan_method() != Some(LoanMethod::Monthly) {
		return Ok(HeldDays {
			from: start,
			through: end,
		});
	}
	let due = interest_day_from(end, day)?;
	let before = interest_day_until(day_before(due)?, day)?;
	Ok(HeldDays {
		from: before,
		through: if due == end { day_before(due)? } else { end },
	})
}
