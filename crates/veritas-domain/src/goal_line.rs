//! `#goal` lines in an envelope's note, read as Actual's
//! `goal-template.pegjs` reads them (MIG-4.2).

use crate::{Money, is_currency_symbol};

const BLANK: [char; 2] = [' ', '\t'];

/// Actual reads a template line from its first `#`, case-sensitively
/// (`template-notes.ts:90-93`).
pub fn is_goal_line(line: &str) -> bool {
	line.find('#')
		.is_some_and(|start| line[start..].starts_with("#goal"))
}

/// What an envelope's note says about Actual's long-term goal.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum GoalNote {
	None,
	Amount(Money),
	/// One line Actual can't read either.
	Unreadable,
	Several,
}

pub fn goal_note(note: Option<&str>) -> GoalNote {
	let mut lines = note.unwrap_or_default().lines().filter(|l| is_goal_line(l));
	match (lines.next(), lines.next()) {
		(None, _) => GoalNote::None,
		(Some(line), None) => goal_line_amount(line).map_or(GoalNote::Unreadable, GoalNote::Amount),
		(Some(_), Some(_)) => GoalNote::Several,
	}
}

pub fn goal_line_amount(line: &str) -> Option<Money> {
	let after = line[line.find('#')?..].strip_prefix("#goal")?;
	let (amount, after) = template_amount(after.trim_start_matches(BLANK))?;
	after.trim_matches(BLANK).is_empty().then_some(amount)
}

/// MIG-4.2's `AMOUNT` and what follows it: an optional currency symbol
/// (Unicode `Sc`), optional spaces or tabs, an optional `-`, digits, and
/// optionally a decimal point with none, one or two digits. The digits times
/// 100 in every currency (Actual 26.12's `amountToInteger`, D83).
pub fn template_amount(text: &str) -> Option<(Money, &str)> {
	let mut rest = text;
	if let Some(symbol) = rest.chars().next().filter(|c| is_currency_symbol(*c)) {
		rest = rest[symbol.len_utf8()..].trim_start_matches(BLANK);
	}
	let negative = rest.starts_with('-');
	if negative {
		rest = &rest[1..];
	}
	let digits = |text: &str| text.bytes().take_while(u8::is_ascii_digit).count();
	let (whole, mut rest) = rest.split_at(digits(rest));
	let mut minor = whole.parse::<i64>().ok()?.checked_mul(100)?;
	if let Some(after) = rest.strip_prefix('.') {
		let (fraction, left) = after.split_at(digits(after));
		minor = minor.checked_add(match *fraction.as_bytes() {
			[] => 0,
			[tens] => i64::from(tens - b'0') * 10,
			[tens, ones] => i64::from(tens - b'0') * 10 + i64::from(ones - b'0'),
			_ => return None,
		})?;
		rest = left;
	}
	Some((
		Money::from_minor(if negative { -minor } else { minor }),
		rest,
	))
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn a_goal_line_reads_as_actual_reads_it() {
		let cents = |line| goal_line_amount(line).map(Money::minor);
		assert_eq!(cents("#goal 5000"), Some(500_000));
		assert_eq!(cents("save up #goal $ 5000.5 "), Some(500_050));
		assert_eq!(cents("#goal12.34"), Some(1_234));
		assert_eq!(cents("#goal -3."), Some(-300));
		for unreadable in [
			"#goal",
			"#goal 1.234",
			"#goal 1,000",
			"#goal 5 by 2027-01",
			"goal 5",
		] {
			assert_eq!(cents(unreadable), None, "{unreadable}");
		}
	}

	#[test]
	fn a_note_has_one_goal_none_or_too_many() {
		assert_eq!(goal_note(None), GoalNote::None);
		assert_eq!(goal_note(Some("tent, stove")), GoalNote::None);
		assert_eq!(
			goal_note(Some("tent\n#goal 20.00\nstove")),
			GoalNote::Amount(Money::from_minor(2_000))
		);
		assert_eq!(goal_note(Some("#goal lots")), GoalNote::Unreadable);
		assert_eq!(goal_note(Some("#goal 1\n#goal 2")), GoalNote::Several);
	}
}
