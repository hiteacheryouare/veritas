use std::collections::BTreeSet;

use veritas_domain::{
	AccountInterest, BudgetData, CivilDate, CoreError, HeldDays, InterestPeriod, LoanMethod, Money,
	PeriodStatus, Row, Transaction, day_before, days_between, interest_day_from,
	interest_day_until,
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

/// Cuts each row `picks` that has days before `start`, the day interest counts
/// from, and is only partly in `from` through `until`.
pub(super) fn cut(
	data: &BudgetData,
	settings: &AccountInterest,
	start: CivilDate,
	picks: impl Fn(&InterestPeriod) -> bool,
	(from, until): (Option<CivilDate>, Option<CivilDate>),
) -> Result<Cut, CoreError> {
	let mut cut = Cut::default();
	let unit = data.format.smallest_unit();
	// The days left are all charged from the start.
	if from >= Some(start) {
		return Ok(cut);
	}
	let recorded = data.periods_of(&settings.account).filter(|period| {
		period.status != PeriodStatus::Rejected && period.is_settled(start) && picks(period)
	});
	for period in recorded {
		let days = covers(settings, period)?;
		let end = until.map_or(period.end, |until| until.min(period.end));
		let kept = HeldDays {
			from: from.map_or(days.from, |from| from.max(days.from)),
			through: days.through.min(end),
		};
		if kept.through < kept.from || kept == days && end == period.end {
			continue;
		}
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
		let length = |days: HeldDays| days_between(days.from, days.through) + 1;
		let figure = period
			.computed
			.map(|figure| day_share(figure, length(kept), length(days), unit))
			.transpose()?;
		if figure == Some(Money::ZERO) {
			let nothing_left = let_go(data, &settings.account, |other| other == period)?;
			cut.removed.join(nothing_left)?;
			continue;
		}
		if end != period.end {
			cut.rows.push(remove_period(period));
		}
		cut.rows.push(put_period(InterestPeriod {
			start: from.map_or(period.start, |from| from.max(period.start)),
			end,
			computed: figure,
			holds: Some(kept),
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
