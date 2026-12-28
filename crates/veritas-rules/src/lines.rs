//! A bill whose payment is several lines (docs/finance/loans.md LN-16). They
//! are the split actions of the bill's rule, where Actual keeps them.

use veritas_domain::{
	BudgetData, CategoryId, CivilDate, Money, PayeeId, Rule, ScheduleId, Transaction,
};

use crate::action::{Action, SetField, SplitMethod};
use crate::condition::Field;
use crate::ledger::Ledger;
use crate::linked::LinkedRows;
use crate::posting::schedule_parts;
use crate::rule::ParsedRule;
use crate::sentence::{ActionOp, SentenceAction, Value};
use crate::split::{less, more};

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct BillLine {
	/// A magnitude in the bill's direction, below 0 for a line that goes the
	/// other way. `None` takes what the other lines leave.
	pub amount: Option<Money>,
	/// `None` is the bill's own.
	pub payee: Option<PayeeId>,
	pub category: Option<CategoryId>,
	pub notes: Option<String>,
}

/// The bill's lines, when each is a fixed amount except one that takes the
/// rest. `None` for a bill with no lines, or with lines only Actual edits.
pub fn bill_lines(budget: &BudgetData, id: &ScheduleId) -> Option<Vec<BillLine>> {
	let schedule = budget.schedules.get(id)?;
	let (payee, _, amount) = schedule_parts(budget, id)?;
	rule_lines(
		budget.rules.get(&schedule.rule)?,
		payee.as_ref(),
		amount.unwrap_or(-1) <= 0,
	)
}

/// The lines a bill's rule holds, for a bill with this payee and direction.
pub fn rule_lines(rule: &Rule, payee: Option<&PayeeId>, outflow: bool) -> Option<Vec<BillLine>> {
	let rule = ParsedRule::parse(rule);
	let mut category = None;
	let mut lines: Vec<(BillLine, Option<bool>)> = Vec::new();
	for item in &rule.actions {
		let Ok(action) = &item.parsed else {
			return None;
		};
		if let Action::Set(SetField::Category(set)) = action {
			category.clone_from(set);
		}
		let Some(index) = action.split().checked_sub(1) else {
			continue;
		};
		let index = usize::try_from(index).ok()?;
		if index == lines.len() {
			let before = lines.last().map(|(line, _)| line.payee.clone());
			lines.push((
				BillLine {
					payee: before.unwrap_or_else(|| payee.cloned()),
					category: category.clone(),
					..BillLine::default()
				},
				None,
			));
		}
		let (line, fixed) = lines.get_mut(index)?;
		match action {
			Action::SplitAmount {
				method: SplitMethod::FixedAmount(amount),
				..
			} if fixed.is_none() => {
				line.amount = Some(turned(*amount, outflow));
				*fixed = Some(true);
			}
			Action::SplitAmount {
				method: SplitMethod::Remainder,
				..
			} if fixed.is_none() => *fixed = Some(false),
			Action::InSplit { action, .. } => match action.as_ref() {
				Action::Set(SetField::Payee(set)) => line.payee.clone_from(set),
				Action::Set(SetField::Category(set)) => line.category.clone_from(set),
				Action::Set(SetField::Notes(set)) => line.notes.clone_from(set),
				_ => return None,
			},
			_ => return None,
		}
	}
	let rests = lines
		.iter()
		.filter(|(_, fixed)| *fixed == Some(false))
		.count();
	let whole = lines.iter().all(|(_, fixed)| fixed.is_some());
	(rests == 1 && whole).then(|| {
		lines
			.into_iter()
			.map(|(line, _)| BillLine {
				payee: line.payee.filter(|own| Some(own) != payee),
				..line
			})
			.collect()
	})
}

fn turned(amount: Money, outflow: bool) -> Money {
	if outflow {
		Money::from_minor(-amount.minor())
	} else {
		amount
	}
}

/// The rule actions that keep `lines`, as Actual's editor writes them. A line
/// with no payee of its own takes the one before it (`rule.ts:47-52`).
pub fn line_actions(
	lines: &[BillLine],
	payee: Option<&PayeeId>,
	outflow: bool,
) -> Vec<SentenceAction> {
	let mut actions = Vec::new();
	let mut before = payee;
	for (split, line) in (1..).zip(lines) {
		let mut add = |op, field, value| {
			actions.push(SentenceAction {
				op,
				field,
				value,
				split,
			});
		};
		let amount = line.amount.map_or(Value::Nothing, |amount| {
			Value::Amount(turned(amount, outflow).minor())
		});
		let id = |id: &str| Value::Id(Some(id.to_owned()));
		add(ActionOp::SetSplitAmount, None, amount);
		let own = line.payee.as_ref().or(payee);
		if own != before
			&& let Some(own) = own
		{
			add(ActionOp::Set, Some(Field::Payee), id(own.as_str()));
		}
		before = own;
		if let Some(category) = &line.category {
			add(ActionOp::Set, Some(Field::Category), id(category.as_str()));
		}
		if let Some(notes) = &line.notes {
			add(
				ActionOp::Set,
				Some(Field::Notes),
				Value::Text(notes.clone()),
			);
		}
	}
	actions
}

/// Lines with one payment to divide, as magnitudes.
pub(crate) struct Division<'a> {
	pub(crate) lines: &'a [BillLine],
	/// The bill's whole amount.
	pub(crate) usual: Money,
	/// Which lines pay a loan.
	pub(crate) loans: Vec<bool>,
}

impl Division<'_> {
	/// Whether every line goes the bill's way. A paycheck's deduction doesn't,
	/// and such a line can't be filled in turn.
	pub(crate) fn one_way(&self) -> bool {
		self.lines
			.iter()
			.all(|line| line.amount.is_none_or(|amount| amount.minor() >= 0))
	}

	pub(crate) fn all_loans(&self) -> bool {
		self.loans.iter().all(|loan| *loan)
	}

	pub(crate) fn rest(&self) -> usize {
		self.lines
			.iter()
			.position(|line| line.amount.is_none())
			.unwrap_or(0)
	}

	fn fixed(&self) -> Money {
		self.lines
			.iter()
			.filter_map(|line| line.amount)
			.fold(Money::ZERO, more)
	}

	fn usual_lines(&self) -> Vec<Money> {
		let rest = less(self.usual, self.fixed());
		self.lines
			.iter()
			.map(|line| line.amount.unwrap_or(rest))
			.collect()
	}

	/// What each line takes of a date whose whole amount is `total`. `None`
	/// when the line that takes the rest would fall below 0.
	pub(crate) fn whole(&self, total: Money) -> Option<Vec<Money>> {
		let mut lines = self.usual_lines();
		let rest = self.rest();
		if total >= self.usual {
			lines[rest] = more(lines[rest], less(total, self.usual));
			return Some(lines);
		}
		if self.all_loans() {
			return Some(fill(&lines, total).0);
		}
		if self.fixed() > total {
			return None;
		}
		lines[rest] = less(total, self.fixed());
		Some(lines)
	}

	/// What each line takes of one part of a date: the first line still short,
	/// then the next, and anything above them all to the line that takes the
	/// rest.
	pub(crate) fn part(&self, total: Money, filled: &[Money], part: Money) -> Vec<Money> {
		let whole = self.whole(total).unwrap_or_else(|| self.usual_lines());
		let short: Vec<Money> = whole
			.iter()
			.zip(filled)
			.map(|(whole, filled)| less(*whole, *filled))
			.collect();
		let (mut lines, left) = fill(&short, part);
		let rest = self.rest();
		lines[rest] = more(lines[rest], left);
		lines
	}

	/// One part of a date whose lines go both ways: the fixed lines come with
	/// its first payment, and the line that takes the rest gets everything else.
	pub(crate) fn both_ways(&self, part: Money, first: bool) -> Vec<Money> {
		let mut lines: Vec<Money> = self
			.lines
			.iter()
			.map(|line| line.amount.filter(|_| first).unwrap_or(Money::ZERO))
			.collect();
		let fixed = lines.iter().copied().fold(Money::ZERO, more);
		let rest = self.rest();
		lines[rest] = Money::from_minor(part.minor().saturating_sub(fixed.minor()));
		lines
	}

	/// What the date's payments so far put on each line. A row that paid other
	/// dates too, or whose lines aren't the bill's, counts for the lines in
	/// their listed order.
	pub(crate) fn filled(
		&self,
		budget: &BudgetData,
		linked: &LinkedRows,
		ledger: &Ledger,
		date: CivilDate,
		total: Money,
	) -> Vec<Money> {
		let mut filled = vec![Money::ZERO; self.lines.len()];
		let mut other = Money::ZERO;
		for share in ledger.shares().iter().filter(|share| share.date == date) {
			let children = crate::split::children(linked, share.row);
			let shared = ledger
				.shares()
				.iter()
				.any(|also| also.row.id == share.row.id && also.date != date);
			if shared || children.is_empty() {
				other = more(other, share.amount);
				continue;
			}
			let sign = share.row.amount.minor().signum();
			for child in children {
				let amount = Money::from_minor(child.amount.minor().saturating_mul(sign));
				match self.line_of(budget, child) {
					Some(line) => filled[line] = more(filled[line], amount),
					None => other = more(other, amount),
				}
			}
		}
		if other > Money::ZERO {
			let more_filled = self.part(total, &filled, other);
			for (line, amount) in filled.iter_mut().zip(more_filled) {
				*line = more(*line, amount);
			}
		}
		filled
	}

	fn line_of(&self, budget: &BudgetData, child: &Transaction) -> Option<usize> {
		let payee = |id: &Option<PayeeId>| {
			id.as_ref()
				.map(|id| budget.resolve_payee(id).unwrap_or(id).clone())
		};
		let category = |id: &Option<CategoryId>| {
			id.as_ref()
				.map(|id| budget.resolve_category(id).unwrap_or(id).clone())
		};
		let loan = crate::split::loan_of(budget, child);
		self.lines.iter().position(|line| match &loan {
			Some(loan) => crate::split::transfer_to(budget, line.payee.as_ref()) == Some(loan),
			None => {
				payee(&line.payee) == payee(&child.payee)
					&& category(&line.category) == category(&child.category)
			}
		})
	}
}

/// Puts `amount` on lines that each still need something, in order.
fn fill(needs: &[Money], amount: Money) -> (Vec<Money>, Money) {
	let mut left = amount;
	let lines = needs
		.iter()
		.map(|need| {
			let share = left.min(*need);
			left = less(left, share);
			share
		})
		.collect();
	(lines, left)
}

/// What a bill needs before its lines can be saved (LN-16).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LinesProblem {
	/// Exactly one line takes the rest.
	NotOneRest,
	/// A fixed line is 0 or less.
	NoAmount,
	/// The fixed lines leave the last one less than nothing.
	TooMuch { over: Money },
}

pub fn lines_problem(lines: &[BillLine], total: Money) -> Option<LinesProblem> {
	if lines.iter().filter(|line| line.amount.is_none()).count() != 1 {
		return Some(LinesProblem::NotOneRest);
	}
	if lines
		.iter()
		.any(|line| line.amount.is_some_and(|amount| amount.minor() <= 0))
	{
		return Some(LinesProblem::NoAmount);
	}
	let fixed = lines
		.iter()
		.filter_map(|line| line.amount)
		.fold(Money::ZERO, more);
	(fixed > total).then(|| LinesProblem::TooMuch {
		over: less(fixed, total),
	})
}
