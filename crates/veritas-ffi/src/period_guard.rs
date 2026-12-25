//! AI-6.17: time words the model dropped. The model chooses what it passes
//! as a tool's period, so "over the holidays last year" can arrive as "last
//! year". Before a tool with a period runs, the user's own question is read
//! for the listed time words, outside any name the budget holds.

use veritas_domain::BudgetData;

use crate::names::{fold, name_key};
use crate::periods::PERIOD_HINT;

/// Words that always name a time the period words don't read.
const ALWAYS: &[&str] = &[
	"holiday",
	"holidays",
	"christmas",
	"thanksgiving",
	"easter",
	"summer",
	"winter",
	"spring",
	"autumn",
	"season",
	"seasons",
	"weekend",
	"weekends",
	"weekly",
	"daily",
	"yesterday",
	"tomorrow",
	"tonight",
	"lately",
	"recently",
	"recent",
	"ago",
	"trailing",
	"rolling",
	"quarterly",
	"fiscal",
];

/// What makes `past` a period: "the past 3 months", "the past few weeks".
const AFTER_PAST: &[&str] = &[
	"few", "couple", "several", "day", "days", "week", "weeks", "month", "months", "quarter",
	"quarters", "year", "years",
];

const DAYS_AND_WEEKS: &[&str] = &["day", "days", "week", "weeks"];
/// What makes `day` or `week` a period when written before it: "last week".
const BEFORE_DAY: &[&str] = &["this", "last", "next", "past", "each", "every", "per"];
/// ... or after it: "3 days ago", "the day before".
const AFTER_DAY: &[&str] = &["ago", "before", "after"];

/// Whether a period question may go to its tool (AI-6.17).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum PeriodGuard {
	Clear,
	/// The question names a time the tools don't read: answer with `hint`
	/// and no figure.
	Refused {
		hint: String,
	},
}

struct Word {
	text: String,
	/// Part of a whole name the budget holds.
	named: bool,
}

pub(crate) fn period_guard(question: &str, data: &BudgetData) -> PeriodGuard {
	if refuses(question, &names(data)) {
		PeriodGuard::Refused {
			hint: PERIOD_HINT.to_owned(),
		}
	} else {
		PeriodGuard::Clear
	}
}

/// Every category, group, payee, account and bill name. A goal's name is its
/// category's.
pub(crate) fn names(data: &BudgetData) -> Vec<String> {
	let categories = data
		.categories
		.values()
		.filter(|c| !c.tombstone)
		.map(|c| &c.name);
	let groups = data
		.category_groups
		.values()
		.filter(|g| !g.tombstone)
		.map(|g| &g.name);
	let payees = data
		.payees
		.values()
		.filter(|p| !p.tombstone)
		.map(|p| &p.name);
	let accounts = data
		.accounts
		.values()
		.filter(|a| !a.tombstone)
		.map(|a| &a.name);
	let bills = data
		.schedules
		.values()
		.filter(|s| !s.tombstone)
		.filter_map(|s| s.name.as_ref());
	categories
		.chain(groups)
		.chain(payees)
		.chain(accounts)
		.chain(bills)
		.cloned()
		.collect()
}

pub(crate) fn refuses(question: &str, names: &[String]) -> bool {
	let mut words = words(question);
	mark_names(&mut words, names);
	(0..words.len()).any(|index| counts(&words, index))
}

/// Runs of letters or digits, folded, with curly apostrophes made straight
/// first, so `day's` gives `day` and `s`. A possessive needs no mark of its
/// own: an always-count word counts either way, and a context-only word
/// counts only with a counting context, which a bare possessive lacks.
fn words(question: &str) -> Vec<Word> {
	let text = fold(question)
		.replace(['\u{2019}', '\u{2018}'], "'")
		.replace('&', " and ");
	let mut words = Vec::new();
	let mut rest = text.as_str();
	while let Some(start) = rest.find(char::is_alphanumeric) {
		rest = &rest[start..];
		let end = rest
			.find(|c: char| !c.is_alphanumeric())
			.unwrap_or(rest.len());
		words.extend(
			split_digits(&rest[..end])
				.into_iter()
				.map(|text| Word { text, named: false }),
		);
		rest = &rest[end..];
	}
	words
}

/// A run of digits is a token of its own, even with letters beside it:
/// `3days` gives `3` and `days`.
fn split_digits(run: &str) -> Vec<String> {
	let mut parts: Vec<String> = Vec::new();
	let mut was_digit = None;
	for c in run.chars() {
		let is_digit = c.is_ascii_digit();
		match parts.last_mut() {
			Some(part) if was_digit == Some(is_digit) => part.push(c),
			_ => parts.push(c.to_string()),
		}
		was_digit = Some(is_digit);
	}
	parts
}

/// Marks each run of words that equals a whole name by its AI-3.6 key.
fn mark_names(words: &mut [Word], names: &[String]) {
	let keys: Vec<String> = words.iter().map(|word| name_key(&word.text)).collect();
	for name in names {
		let split: Vec<String> = name.split_whitespace().flat_map(split_digits).collect();
		let key = name_key(&split.join(" "));
		let parts: Vec<&str> = key.split(' ').filter(|part| !part.is_empty()).collect();
		if parts.is_empty() || parts.len() > keys.len() {
			continue;
		}
		for start in 0..=(keys.len() - parts.len()) {
			if keys[start..start + parts.len()]
				.iter()
				.zip(&parts)
				.all(|(key, part)| key == part)
			{
				for word in &mut words[start..start + parts.len()] {
					word.named = true;
				}
			}
		}
	}
}

fn counts(words: &[Word], index: usize) -> bool {
	let word = &words[index];
	if word.named {
		return false;
	}
	let before = index.checked_sub(1).map(|i| words[i].text.as_str());
	let after = words.get(index + 1).map(|w| w.text.as_str());
	let text = word.text.as_str();
	if ALWAYS.contains(&text) {
		return true;
	}
	if text == "past" {
		return after.is_some_and(|after| is_number(after) || AFTER_PAST.contains(&after));
	}
	if DAYS_AND_WEEKS.contains(&text) {
		return before.is_some_and(|before| is_number(before) || BEFORE_DAY.contains(&before))
			|| after.is_some_and(|after| AFTER_DAY.contains(&after));
	}
	false
}

fn is_number(word: &str) -> bool {
	!word.is_empty() && word.chars().all(|c| c.is_ascii_digit())
}

#[cfg(test)]
mod tests {
	use super::refuses;

	fn names(list: &[&str]) -> Vec<String> {
		list.iter().map(|name| (*name).to_owned()).collect()
	}

	#[test]
	fn every_always_counting_word_refuses_a_period_question() {
		for word in super::ALWAYS {
			let question = format!("How much did I spend {word} last month?");
			assert!(refuses(&question, &[]), "{question}");
		}
		for question in [
			"How much did I spend over the holidays last year?",
			"What did I spend this summer?",
			"Spending yesterday",
		] {
			assert!(refuses(question, &[]), "{question}");
		}
	}

	#[test]
	fn past_day_and_week_count_only_in_a_period_use() {
		for question in [
			"What did I spend the past 3 months?",
			"What did I spend the past few weeks?",
			"What did I spend the past year?",
			"What did I spend last week?",
			"What do I spend every day?",
			"What did I spend 3 days ago?",
			"What did I spend the day before?",
		] {
			assert!(refuses(question, &[]), "{question}");
		}
		for question in [
			"What were my past-due bills last month?",
			"In the past I spent a lot, what did I spend last month?",
			"What was the day's spending last month?",
			"What was the week's spending last month?",
			"What was the week\u{2019}s spending last month?",
			"What were the weeks' totals last month?",
			"A good day, what did I spend last month?",
			"What is my day-to-day spending last month?",
		] {
			assert!(!refuses(question, &[]), "{question}");
		}
	}

	#[test]
	fn a_possessive_counts_only_as_its_word_would() {
		for question in [
			"What was yesterday's spending?",
			"What was the summer's spending?",
			"What was last week's spending?",
			"What was 3 days' spending?",
			"What was every day's spending last month?",
		] {
			assert!(refuses(question, &[]), "{question}");
		}
		for question in [
			"What was the day's spending last month?",
			"What was a week's worth of groceries last month?",
			"What were the weeks' totals last month?",
			"What did the day's after-party cost last month?",
		] {
			assert!(!refuses(question, &[]), "{question}");
		}
	}

	#[test]
	fn a_run_of_digits_is_its_own_token() {
		let tokens: Vec<String> = super::words("What did 3days cost? 10Things")
			.into_iter()
			.map(|word| word.text)
			.collect();
		assert_eq!(tokens, ["what", "did", "3", "days", "cost", "10", "things"]);
		assert!(refuses("What was my 3days spending last month?", &[]));
		assert!(refuses("What was my 3 days spending last month?", &[]));
	}

	#[test]
	fn a_name_with_a_digit_letter_run_is_still_a_span() {
		let budget = names(&["Holidays 10Things"]);
		assert!(!refuses(
			"How much on Holidays 10Things last year?",
			&budget
		));
		assert!(!refuses(
			"How much on holidays 10 things last year?",
			&budget
		));
		assert!(refuses("How much on holidays 10Things last year?", &[]));
		assert!(!refuses(
			"How much on Summer 4Gas last year?",
			&names(&["Summer 4Gas"])
		));
		assert!(!refuses(
			"How much on Summer 4Pies last year?",
			&names(&["Summer 4Pies"])
		));
	}

	#[test]
	fn an_ampersand_name_is_one_span_however_it_is_asked() {
		let budget = names(&["Food & Drink", "Holidays & Gifts"]);
		for question in [
			"How much did I spend on Food & Drink last year?",
			"How much did I spend on food and drink last year?",
			"How much did I spend on Holidays & Gifts last year?",
			"How much did I spend on holidays and gifts last year?",
		] {
			assert!(!refuses(question, &budget), "{question}");
		}
		assert!(
			refuses("How much did I spend on holidays and gifts last year?", &[]),
			"without the name, holidays is a time word"
		);
		assert!(
			refuses(
				"How much did I spend on Holidays & Gifts over the holidays last year?",
				&budget
			),
			"a time word outside the span still refuses"
		);
	}

	#[test]
	fn a_greeting_is_not_a_time() {
		assert!(!refuses("Good morning, what did I spend last month?", &[]));
		assert!(!refuses("Good afternoon, and good evening", &[]));
	}

	#[test]
	fn a_whole_name_is_never_read_for_time_words() {
		let budget = names(&[
			"Holiday Gifts",
			"Spring Street Cafe",
			"Easter Seals",
			"Weekend Trips",
		]);
		assert!(!refuses(
			"How much did I spend on Holiday Gifts last year?",
			&budget
		));
		assert!(refuses(
			"How much did I spend on Holiday Gifts over the holidays last year?",
			&budget
		));
		assert!(!refuses(
			"How much did I spend at Spring Street Cafe last month?",
			&budget
		));
		assert!(!refuses(
			"What did I give to Easter Seals this year?",
			&budget
		));
		assert!(
			!refuses("How much went on weekend trips this year?", &budget),
			"by the AI-3.6 key"
		);
		assert!(
			refuses(
				"How much did I spend at Spring Street Cafe last month?",
				&[]
			),
			"not a name in this budget"
		);
		assert!(
			refuses(
				"How much did I spend on Holiday last year?",
				&names(&["Holiday Gifts"])
			),
			"part of a name is not the name"
		);
	}

	#[test]
	fn a_question_with_none_of_the_words_is_clear() {
		for question in [
			"How much did I spend last month?",
			"What was my income this year?",
			"How much did I spend from November 2025 to January 2026?",
			"How much have I spent since October?",
			"",
		] {
			assert!(!refuses(question, &[]), "{question}");
		}
	}
}
