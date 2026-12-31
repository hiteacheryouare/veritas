//! The lines Mark Paid shows for a bill that divides its money (docs/finance/
//! loans.md LN-3, LN-16), and what typing one of them does to the others.

use veritas_domain::{AccountId, BudgetData, CivilDate, CoreError, LoanPart, Money, ScheduleId};
use veritas_rules::{BillLine, LinkedRows, PaidLine};

use crate::bills::InterestTwice;
use crate::loans::defaults_with;
use crate::transactions::transfer_account;

/// A payment's lines with the ones at 0 filled in, so each has a field.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ShownLines {
	pub lines: Vec<PaidLine>,
	/// The line that takes what the others leave.
	pub rest: Option<usize>,
}

/// What the person typed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum LineChange {
	Line {
		at: usize,
		amount: Money,
	},
	/// Everything that goes to one loan.
	Share {
		loan: AccountId,
		amount: Money,
	},
}

fn takes(lines: &mut Vec<PaidLine>, wanted: impl Fn(&PaidLine) -> bool) -> Option<PaidLine> {
	let at = lines.iter().position(wanted)?;
	Some(lines.remove(at))
}

fn empty(own: &BillLine) -> PaidLine {
	PaidLine {
		amount: Money::ZERO,
		payee: own.payee.clone(),
		category: own.category.clone(),
		notes: own.notes.clone(),
		loan: None,
		part: None,
		estimate: false,
	}
}

pub fn shown(
	data: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	lines: &[PaidLine],
	today: CivilDate,
) -> Result<ShownLines, CoreError> {
	let Some(own) = veritas_rules::paying_lines(data, linked, id, today)? else {
		return Ok(ShownLines {
			lines: lines.to_vec(),
			rest: None,
		});
	};
	let mut left = lines.to_vec();
	let mut out = ShownLines::default();
	let mut loans: Vec<AccountId> = Vec::new();
	let pays = left.iter().any(|line| line.loan.is_some())
		|| veritas_rules::schedule_parts(data, id)
			.and_then(|(.., amount)| amount)
			.is_some_and(|amount| amount < 0);
	for line in &own {
		let loan = transfer_account(data, line.payee.as_ref()).filter(|_| pays);
		let loan = match loan {
			Some(loan) if veritas_rules::is_loan(data, linked, &loan, today)? => Some(loan),
			_ => None,
		};
		let Some(loan) = loan else {
			let same = |paid: &PaidLine| {
				paid.loan.is_none()
					&& paid.payee == line.payee
					&& paid.category == line.category
					&& paid.notes == line.notes
			};
			if line.amount.is_none() {
				out.rest = Some(out.lines.len());
			}
			out.lines
				.push(takes(&mut left, same).unwrap_or_else(|| empty(line)));
			continue;
		};
		if loans.contains(&loan) {
			continue;
		}
		let known = defaults_with(data, linked, &loan, today).unwrap_or_default();
		let to = |part| {
			let loan = loan.clone();
			move |paid: &PaidLine| paid.loan.as_ref() == Some(&loan) && paid.part == part
		};
		for (part, category) in [
			(LoanPart::Interest, known.interest_category),
			(LoanPart::Escrow, known.escrow_category),
			(LoanPart::Fees, None),
		] {
			let found = takes(&mut left, to(Some(part)));
			let has_one = match part {
				LoanPart::Interest => true,
				LoanPart::Escrow => veritas_rules::takes_escrow(data, &loan),
				LoanPart::Fees => false,
			};
			out.lines.extend(found.or_else(|| {
				has_one.then(|| PaidLine {
					payee: None,
					category,
					loan: Some(loan.clone()),
					part: Some(part),
					..empty(line)
				})
			}));
		}
		if line.amount.is_none() {
			out.rest = Some(out.lines.len());
		}
		out.lines
			.push(takes(&mut left, to(None)).unwrap_or_else(|| PaidLine {
				category: line.category.clone().filter(|id| data.can_choose(id)),
				loan: Some(loan.clone()),
				..empty(line)
			}));
		loans.push(loan);
	}
	out.lines.append(&mut left);
	Ok(out)
}

/// The lines with no more interest on each of `loans` than is new. Its
/// principal takes the rest.
pub fn without_counted_twice(
	shown: &ShownLines,
	total: Money,
	loans: &[InterestTwice],
) -> Result<Vec<PaidLine>, CoreError> {
	let mut now = shown.clone();
	for found in loans {
		let mut over = found.interest.checked_sub(found.twice.new)?;
		for at in (0..now.lines.len()).rev() {
			let line = &now.lines[at];
			if line.loan.as_ref() != Some(&found.loan) || line.part != Some(LoanPart::Interest) {
				continue;
			}
			let interest = line.amount.checked_abs()?;
			let off = interest.min(over);
			if off > Money::ZERO {
				over = over.checked_sub(off)?;
				let amount = interest.checked_sub(off)?;
				now.lines = with_change(&now, total, &LineChange::Line { at, amount })?;
			}
		}
	}
	Ok(now.lines)
}

/// Puts one typed figure in, a magnitude. A loan's principal takes what its
/// other parts leave of its share, and the rest line what every line leaves of
/// `total`, which is signed as the payment is.
pub fn with_change(
	shown: &ShownLines,
	total: Money,
	change: &LineChange,
) -> Result<Vec<PaidLine>, CoreError> {
	let mut lines = shown.lines.clone();
	let signed = |amount: Money| {
		if total.is_negative() {
			amount.checked_neg()
		} else {
			Ok(amount)
		}
	};
	let principal_of = |lines: &[PaidLine], loan: &AccountId| {
		lines
			.iter()
			.position(|line| line.loan.as_ref() == Some(loan) && line.part.is_none())
	};
	let share = |lines: &[PaidLine], loan: &AccountId| {
		let of = lines.iter().filter(|line| line.loan.as_ref() == Some(loan));
		Money::checked_sum(of.map(|line| line.amount))
	};
	let mut give = |at: Option<usize>, more: Money| -> Result<(), CoreError> {
		if let Some(line) = at.and_then(|at| lines.get_mut(at)) {
			line.estimate &= more == Money::ZERO;
			line.amount = line.amount.checked_add(more)?;
		}
		Ok(())
	};
	match change {
		LineChange::Line { at, amount } => {
			let Some(line) = shown.lines.get(*at) else {
				return Err(CoreError::Internal("no such line".to_owned()));
			};
			let more = signed(*amount)?.checked_sub(line.amount)?;
			give(Some(*at), more)?;
			if let (Some(loan), Some(_)) = (&line.loan, line.part) {
				give(principal_of(&shown.lines, loan), more.checked_neg()?)?;
			}
		}
		LineChange::Share { loan, amount } => {
			let more = signed(*amount)?.checked_sub(share(&shown.lines, loan)?)?;
			give(principal_of(&shown.lines, loan), more)?;
		}
	}
	let sum = Money::checked_sum(lines.iter().map(|line| line.amount))?;
	let over = total.checked_sub(sum)?;
	if let Some(rest) = shown.rest.and_then(|at| lines.get_mut(at)) {
		rest.amount = rest.amount.checked_add(over)?;
	}
	Ok(lines)
}
