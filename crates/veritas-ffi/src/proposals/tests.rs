use super::card::{
	LARGE_KIND, LARGE_NO_INCOME, LARGE_SHARE, LATER_MONTHS, NO_EFFECT, NO_EFFECT_GOAL,
	NO_EFFECT_RULE, NO_GOAL_BEFORE, NOT_IN_BUDGET, OVERBUDGETED, OVERSPENT, PAST_MONTH,
	RULE_MATCHES, RULE_MATCHES_NONE, RULE_MATCHES_ONE, STALE, UNCHECKED,
};
use super::commands::{FIGURES_CHANGED, GROUP_CHANGED, SPLIT_PARENT};
use super::group::{CHECKED_OVERBUDGETED, UNCHECKED_FOR};

const SPEC: &str = include_str!("../../../../docs/finance/proposals.md");

/// PROP-7: every fixed string a card prints is the spec's, word for word.
#[test]
fn the_card_strings_are_the_specs() {
	for (id, line) in [
		("PROP-2.2", NOT_IN_BUDGET),
		("PROP-2.5", FIGURES_CHANGED),
		("PROP-2.6", LATER_MONTHS),
		("PROP-2.7", PAST_MONTH),
		("PROP-3", NO_EFFECT),
		("PROP-3", NO_EFFECT_GOAL),
		("PROP-3", NO_EFFECT_RULE),
		("PROP-3.4", OVERSPENT),
		("PROP-3.4", OVERBUDGETED),
		("PROP-3.5", SPLIT_PARENT),
		("PROP-4.3", STALE),
		("PROP-4.5", UNCHECKED),
		("PROP-5.3", LARGE_NO_INCOME),
		("PROP-5.4", LARGE_KIND),
		("PROP-5.5", LARGE_SHARE),
		("PROP-11.6", CHECKED_OVERBUDGETED),
		("PROP-11.7", UNCHECKED_FOR),
		("PROP-11.10", GROUP_CHANGED),
	] {
		assert!(
			SPEC.contains(&format!("`{line}`")) || SPEC.contains(&format!("\"{line}\"")),
			"{id}: \"{line}\" is not in docs/finance/proposals.md"
		);
	}
	for (id, line) in [
		("PROP-3", NO_GOAL_BEFORE),
		("PROP-3", RULE_MATCHES),
		("PROP-3", RULE_MATCHES_ONE),
		("PROP-3", RULE_MATCHES_NONE),
	] {
		assert!(
			SPEC.contains(line),
			"{id}: \"{line}\" is not in docs/finance/proposals.md"
		);
	}
}
