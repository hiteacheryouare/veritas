//! Whether a question asks for advice (docs/finance/assistant.md AI-14.2).
//! The question's own words decide, never the budget. A lookup is the safe
//! default: it can only return a tool's own lines.

use crate::names::fold;

pub(crate) const OUT_OF_SCOPE: &[&str] = &[
	"invest",
	"investing",
	"invested",
	"investment",
	"investments",
	"stock",
	"stocks",
	"etf",
	"etfs",
	"crypto",
	"bitcoin",
	"retire",
	"retirement",
	"401k",
	"ira",
	"roth",
	"pension",
	"tax",
	"taxes",
	"inflation",
	"interest",
	"credit score",
	"emergency fund",
];

/// Words that make a question about using the app, not about the budget.
const APP_SUBJECTS: &[&str] = &[
	"report", "reports", "file", "files", "export", "import", "backup", "pdf", "csv", "screen",
	"window", "sidebar",
];

/// Words that are about the app only when the user asks how to do something
/// with them: "How do I split a transaction?" but not "How should I split my
/// paycheck to save more?".
const APP_HOW_SUBJECTS: &[&str] = &["transaction", "transactions", "split"];
const APP_HOW_FRAMES: &[&str] = &["how do i", "how do we"];

const FRAMES: &[&str] = &[
	"how can i",
	"how could i",
	"how do i",
	"how should i",
	"how can we",
	"how do we",
	"how would i",
	"how to",
	"how much can i",
	"how much could i",
	"ways to",
	"way to",
	"ideas to",
	"tips to",
	"ideas for",
	"tips for",
	"advice on",
	"advice for",
	"suggestions for",
	"help me",
	"help with",
	"where can i",
	"where could i",
	"where do i",
	"where should i",
	"where can we",
	"what can i",
	"what could i",
	"what should i",
	"what do i",
	"what would you",
	"should i",
	"can i",
	"could i",
	"i want to",
	"i need to",
	"i would like to",
	"i d like to",
	"any ideas",
	"any tips",
	"any suggestions",
	"any advice",
];

const CUES: &[&str] = &[
	"save",
	"saving",
	"savings habits",
	"saving habits",
	"money habits",
	"spending habits",
	"budget habits",
	"cut",
	"cut back",
	"cut down",
	"trim",
	"spend less",
	"spending less",
	"reduce my spending",
	"reduce spending",
	"reduce my expenses",
	"lower my spending",
	"lower my expenses",
	"free up",
	"find money",
	"find extra money",
	"find room",
	"redirect",
	"reallocate",
	"improve my budget",
	"improve my spending",
	"improve my money",
	"improve my finances",
	"improve my habits",
	"change in my budget",
	"change about my budget",
	"change my budget",
	"adjust my budget",
	"tighten my budget",
	"budget better",
	"manage my money better",
	"manage my budget better",
	"spend smarter",
	"spend better",
];

const ASSESSMENTS: &[&str] = &[
	"how am i doing",
	"how are we doing",
	"how is my budget",
	"how s my budget",
	"how is my budget going",
	"how are my finances",
	"am i on track",
	"am i doing ok",
	"am i doing okay",
	"am i doing well",
];

/// AI-11.7: phrases that ask how a figure is worked out or what a list leaves out.
const CAVEAT_CUES: &[&str] = &[
	"how do you work",
	"how did you work",
	"how do you calculate",
	"how did you calculate",
	"how do you get",
	"how did you get",
	"how do you figure",
	"how are those worked",
	"how are these worked",
	"how is that worked",
	"how is this worked",
	"how are they worked",
	"how are those calculated",
	"how are these calculated",
	"how is that calculated",
	"how is this calculated",
	"how are they calculated",
	"work it out",
	"work that out",
	"work those out",
	"work these out",
	"worked out",
	"explain",
	"calculated",
	"calculation",
	"basis",
	"method",
	"left out",
	"leave out",
	"leaves out",
	"left off",
	"excluded",
	"exclude",
	"excludes",
	"not included",
	"isn t included",
	"aren t included",
	"what is included",
	"what s included",
	"carryover",
	"carry over",
	"rollover",
	"hidden categories",
	"goal categories",
	"hidden envelopes",
	"goal envelopes",
	"caveat",
	"caveats",
	"fine print",
	"assumptions",
];

/// A word about being counted in, which says nothing about the figures unless
/// it sits beside something the figures leave out.
const COUNTED_VERBS: &[&str] = &["include", "included", "includes", "counted"];

const LEFT_OUT_SUBJECTS: &[&str] = &[
	"hidden",
	"goal",
	"goals",
	"unbudgeted",
	"overspent",
	"months",
	"month",
];

pub(crate) fn words(question: &str) -> Vec<String> {
	fold(question)
		.replace(['\u{2019}', '\u{2018}'], "'")
		.split(|c: char| !c.is_alphanumeric())
		.filter(|word| !word.is_empty())
		.map(str::to_owned)
		.collect()
}

pub(crate) fn holds(words: &[String], phrases: &[&str]) -> bool {
	phrases.iter().any(|phrase| {
		let parts: Vec<&str> = phrase.split(' ').collect();
		words.windows(parts.len()).any(|window| {
			window
				.iter()
				.zip(&parts)
				.all(|(word, part)| word.as_str() == *part)
		})
	})
}

pub(crate) fn is_advice(question: &str) -> bool {
	let words = words(question);
	let asks_how_to_use_the_app = holds(&words, APP_HOW_FRAMES) && holds(&words, APP_HOW_SUBJECTS);
	if holds(&words, OUT_OF_SCOPE) || holds(&words, APP_SUBJECTS) || asks_how_to_use_the_app {
		return false;
	}
	(holds(&words, FRAMES) && holds(&words, CUES)) || holds(&words, ASSESSMENTS)
}

pub(crate) fn has_caveat_intent(question: &str) -> bool {
	let words = words(question);
	holds(&words, CAVEAT_CUES) || (holds(&words, COUNTED_VERBS) && holds(&words, LEFT_OUT_SUBJECTS))
}

/// v41, R-AI-1 (AI-14.2): whether the question asks what to do with the
/// budget, or how it is going. The app then attaches the figures block.
#[uniffi::export]
pub fn advice_intent(question: String) -> bool {
	is_advice(&question)
}

/// v41, AI-11.7: whether the question asks how the figures are worked out
/// or what is left out. The app then keeps each answer's caveat lines. The
/// question's own words decide, never a model-chosen switch.
#[uniffi::export]
pub fn caveat_intent(question: String) -> bool {
	has_caveat_intent(&question)
}

#[cfg(test)]
mod tests {
	use super::{has_caveat_intent, is_advice};

	const ADVICE: &[&str] = &[
		"How can I improve my saving habits?",
		"How do I save more?",
		"How can I save more?",
		"Where can I cut back?",
		"Where can I find money to save?",
		"What should I change in my budget?",
		"Ways to spend less",
		"Help me cut down on spending",
		"How much can I save each month?",
		"Should I cut back on dining?",
		"What can I do to improve my money habits?",
		"I want to save more, any ideas?",
		"Where can I free up some money?",
		"How can I budget better?",
		"How am I doing with my budget?",
		"How\u{2019}s my budget?",
		"How's my budget?",
		"Am I on track?",
		"How much did I spend last month, and where can I cut back?",
		"Looking at my transactions, where can I cut back?",
		"How should I split my paycheck to save more?",
		"How can I save more, and which transactions were biggest?",
	];

	const LOOKUP: &[&str] = &[
		"Which categories ran over budget lately?",
		"Which envelopes ran over budget lately?",
		"Am I overspending?",
		"Which envelopes ran under budget?",
		"How much did I spend last month?",
		"How much did I save last month?",
		"Did I save money last month?",
		"Where is my money going?",
		"What did I spend on Dining last month?",
		"How can I invest my money?",
		"How can I save for retirement?",
		"How can I save on taxes?",
		"How can I pay off my debt faster?",
		"What can I do with my savings?",
		"Is my budget realistic?",
		"How do I save this report?",
		"How do I cut a transaction in two?",
		"How do I export my budget to a file?",
		"Where can I find the import screen?",
		"How do I split a transaction?",
		"How do we split transactions to save time?",
	];

	#[test]
	fn the_intent_table_of_ai_14_3() {
		for question in ADVICE {
			assert!(is_advice(question), "{question}");
		}
		for question in LOOKUP {
			assert!(!is_advice(question), "{question}");
		}
	}

	#[test]
	fn a_guard_word_beats_a_frame_and_a_cue() {
		assert!(!is_advice("How can I save in my IRA?"));
		assert!(!is_advice("Where can I cut back on the emergency fund?"));
		assert!(!is_advice("How can I save on interest?"));
	}

	#[test]
	fn words_match_whole_and_consecutively() {
		assert!(!is_advice("How can I saved more?"));
		assert!(!is_advice("How can I discuss it?"));
		assert!(
			!is_advice("Admiral Ira says how can I save"),
			"ira is a guard word"
		);
	}

	#[test]
	fn the_caveat_intent_table_of_ai_11_7() {
		for (question, asked) in [
			("Which categories ran over budget lately?", false),
			(
				"Which categories ran over budget lately, and what's left out?",
				true,
			),
			("Which envelopes ran over budget lately?", false),
			(
				"Which envelopes ran over budget lately, and what's left out?",
				true,
			),
			("Does that include hidden envelopes?", true),
			("Are goal envelopes left in?", true),
			("How do you work those out?", true),
			("How are these calculated?", true),
			("Does that include hidden categories?", true),
			("Are goals counted?", true),
			("How can I save more?", false),
			("Explain my budget", true),
			("How much did I spend last month?", false),
			("What's the basis for room?", true),
			("What's included in room?", true),
			("What is included in my budget?", true),
			("Does that include hidden categories?", true),
			("How do I include a transaction in a report?", false),
			("Is my rent counted as spending?", false),
			("Which months are included?", true),
			("Include the savings category in my budget", false),
		] {
			assert_eq!(has_caveat_intent(question), asked, "{question}");
		}
	}
}
