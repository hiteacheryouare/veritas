//! AI-15: lookups the core routes from the question's own words, so the app
//! runs the one read-only tool that answers them and the on-device model never
//! has to choose it. Unrouted is the safe default: those questions, advice and
//! caveat questions among them, stay with the model.

use veritas_domain::{BudgetData, CivilDate, CoreError};

use crate::advice::{OUT_OF_SCOPE, has_caveat_intent, holds, is_advice, words};
use crate::names::name_key;
use crate::period_guard::refuses;
use crate::periods::{checked_today, names_period};
use crate::{FfiError, guard};

/// Which tool answers a question (AI-15.2), with the arguments the question
/// gives it. `period` is the user's own words for the time, empty when none is
/// named.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum AssistantRoute {
	/// The model answers, as before AI-15.
	Unrouted,
	ToBudget {
		period: String,
	},
	Overspent {
		period: String,
	},
	/// The `budget` tool's lines for one envelope or group.
	Envelope {
		name: String,
		period: String,
	},
	/// The `categorySpending` tool for one envelope or group.
	Spending {
		name: String,
		period: String,
	},
	UpcomingBills,
	Goals,
	/// The balance sheet. `date` is the user's words for the day, empty for today.
	NetWorth {
		date: String,
	},
	/// Every account's current balance.
	Balances,
	/// The named envelope or group's `budget` lines when there is one, then To Budget.
	Afford {
		name: Option<String>,
	},
}

/// AI-15.1's common words, understood by every route.
const COMMON: &[&str] = &[
	"a",
	"all",
	"am",
	"an",
	"and",
	"any",
	"anything",
	"are",
	"be",
	"been",
	"budget",
	"by",
	"can",
	"category",
	"categories",
	"did",
	"do",
	"does",
	"envelope",
	"envelopes",
	"for",
	"group",
	"has",
	"have",
	"how",
	"hows",
	"i",
	"in",
	"is",
	"it",
	"m",
	"many",
	"me",
	"money",
	"much",
	"my",
	"of",
	"on",
	"our",
	"please",
	"re",
	"s",
	"show",
	"so",
	"still",
	"tell",
	"that",
	"the",
	"there",
	"to",
	"total",
	"us",
	"ve",
	"was",
	"we",
	"what",
	"whats",
	"which",
	"yet",
];

const NOW: &[&str] = &[
	"now",
	"right now",
	"currently",
	"current",
	"today",
	"at the moment",
	"at this moment",
	"at this time",
	"as of today",
	"as of now",
];

/// Spending today is one day's spending, so `today` stays for `resolvePeriod`.
const NOW_FOR_SPENDING: &[&str] = &[
	"now",
	"right now",
	"currently",
	"current",
	"at the moment",
	"at this moment",
	"at this time",
	"as of now",
];

/// The words that make a name of common words a name: "the Money envelope".
const NAME_MARKERS: &[&str] = &["envelope", "group", "account"];

const SPEND: &[&str] = &["spend", "spent", "spending", "cost", "costs", "pay", "paid"];
/// AI-15.2: the spending route answers only what has already gone out.
const ALREADY_SPENT: &[&str] = &["spent", "spending", "paid"];
const SPENT_AFTER_DID: &[&str] = &["spend", "cost", "costs", "pay"];
const NOT_YET_SPENT: &[&str] = &["can", "to spend", "to pay", "to be spent", "to be paid"];

const TO_BUDGET: &[&str] = &[
	"to budget",
	"to be budgeted",
	"left to budget",
	"available to budget",
	"ready to assign",
	"to assign",
	"to be assigned",
	"left to assign",
	"can i assign",
	"can i budget",
	"unassigned",
	"not assigned",
	"not yet assigned",
	"haven t assigned",
	"havent assigned",
	"unallocated",
	"unbudgeted",
	"not budgeted",
	"not in an envelope",
	"not in any envelope",
	"isn t in an envelope",
	"free money",
	"spare money",
	"extra money",
	"overbudgeted",
];

const OVERSPENT: &[&str] = &["overspent", "over budget", "in the red"];

const ENVELOPE: &[&str] = &[
	"left",
	"available",
	"remaining",
	"budgeted",
	"budget for",
	"balance",
	"how much is in",
	"how much do i have in",
	"what s in",
	"overspent",
	"over budget",
	"in the red",
	"free money",
	"spare money",
	"extra money",
];

const BILL_WORDS: &[&str] = &["bill", "bills"];
const BILL_TIMES: &[&str] = &["due", "upcoming", "coming", "next", "soon"];
const GOAL_WORDS: &[&str] = &["goal", "goals"];

const NET_WORTH: &[&str] = &[
	"net worth",
	"balance sheet",
	"assets",
	"liabilities",
	"how much do i owe",
	"what do i owe",
];

const HOW_MUCH_MONEY: &str = "how much money do i have";
const BALANCES: &[&str] = &["balance", "balances", HOW_MUCH_MONEY];
const ACCOUNT_BALANCE: &[&str] = &[
	"balance",
	"balances",
	HOW_MUCH_MONEY,
	"how much",
	"what s in",
	"left",
	"available",
	"owe",
];

const TO_BUDGET_EXTRA: &[&str] = &["left", "ready", "available"];
const SPENDING_EXTRA: &[&str] = &["from"];
const OVERSPENT_EXTRA: &[&str] = &["where"];
const BILLS_EXTRA: &[&str] = &["when", "up", "need", "pay"];
const GOALS_EXTRA: &[&str] = &[
	"progress", "toward", "towards", "close", "reaching", "doing", "savings",
];
const BALANCES_EXTRA: &[&str] = &[
	"account", "accounts", "checking", "savings", "card", "credit", "cash", "bank",
];

/// Stands where a name was, so no cue or period runs across it.
const NAME_GAP: &str = "\u{0}";

/// The longest run of words read as a period.
const LONGEST_PERIOD: usize = 8;
/// Single words that read as a time only after a word that introduces one:
/// "may I spend" is not May, and a price is not a year.
const AMBIGUOUS_MONTHS: &[&str] = &["may", "march"];
const INTRODUCERS: &[&str] = &["in", "for", "during", "since", "of", "from", "on"];

/// The budget's names a question may hold (AI-15.1).
pub(crate) struct RouteNames {
	pub envelopes: Vec<String>,
	pub accounts: Vec<String>,
	pub payees: Vec<String>,
	/// Every name `periodGuard` reads around.
	pub guarded: Vec<String>,
}

impl RouteNames {
	fn from(data: &BudgetData) -> Self {
		let categories = data
			.categories
			.values()
			.filter(|c| !c.tombstone)
			.map(|c| c.name.clone());
		let groups = data
			.category_groups
			.values()
			.filter(|g| !g.tombstone)
			.map(|g| g.name.clone());
		Self {
			envelopes: categories.chain(groups).collect(),
			accounts: data
				.accounts
				.values()
				.filter(|a| !a.tombstone)
				.map(|a| a.name.clone())
				.collect(),
			payees: data
				.payees
				.values()
				.filter(|p| !p.tombstone && p.transfer_account.is_none())
				.map(|p| p.name.clone())
				.collect(),
			guarded: crate::period_guard::names(data),
		}
	}
}

/// The names a budget without a core session routes by, such as the app's stub.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AssistantRouteNames {
	/// Envelopes and groups.
	pub envelopes: Vec<String>,
	pub accounts: Vec<String>,
	pub payees: Vec<String>,
}

/// v74, AI-15: `Session.assistantRoute` for a budget given by its names.
#[uniffi::export]
pub fn assistant_route_for(
	question: String,
	today: String,
	names: AssistantRouteNames,
) -> Result<AssistantRoute, FfiError> {
	guard(|| {
		let today = checked_today(&today)?;
		let guarded = names
			.envelopes
			.iter()
			.chain(&names.accounts)
			.chain(&names.payees)
			.cloned()
			.collect();
		let names = RouteNames {
			envelopes: names.envelopes,
			accounts: names.accounts,
			payees: names.payees,
			guarded,
		};
		Ok(route(&question, today, &names))
	})
}

pub(crate) fn assistant_route(
	question: &str,
	today: &str,
	data: &BudgetData,
) -> Result<AssistantRoute, CoreError> {
	let today = checked_today(today)?;
	Ok(route(question, today, &RouteNames::from(data)))
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Kind {
	Envelope,
	Account,
	Payee,
}

#[derive(Clone)]
struct Found {
	name: String,
	kind: Kind,
	start: usize,
	len: usize,
}

impl Found {
	fn covers(&self, index: usize) -> bool {
		(self.start..self.start + self.len).contains(&index)
	}
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Candidate {
	ToBudget,
	Overspent,
	Envelope,
	Spending,
	Bills,
	Goals,
	NetWorth,
	Balances,
}

/// What a route takes out of the question, and what it lets stand beside that.
struct Reading {
	cues: Vec<&'static str>,
	extra: &'static [&'static str],
	period: PeriodRule,
	now: &'static [&'static str],
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum PeriodRule {
	None,
	NowOnly,
	Any,
}

pub(crate) fn route(question: &str, today: CivilDate, names: &RouteNames) -> AssistantRoute {
	let words: Vec<String> = words(question)
		.into_iter()
		.map(|word| if word == "we" { "i".to_owned() } else { word })
		.collect();
	if words.is_empty() || is_advice(question) || has_caveat_intent(question) {
		return AssistantRoute::Unrouted;
	}
	let outside = |found: &[Found]| -> Vec<String> {
		words
			.iter()
			.enumerate()
			.map(|(index, word)| {
				if found.iter().any(|f| f.covers(index)) {
					NAME_GAP.to_owned()
				} else {
					word.clone()
				}
			})
			.collect()
	};
	let mut found = find_names(&words, names);
	dedupe_spans(&mut found);
	if holds(&outside(&found), OUT_OF_SCOPE) {
		return AssistantRoute::Unrouted;
	}
	let payee_only = found.iter().any(|f| {
		f.kind == Kind::Payee
			&& !found.iter().any(|other| {
				other.kind != Kind::Payee && other.start == f.start && other.len == f.len
			})
	});
	if payee_only {
		return AssistantRoute::Unrouted;
	}
	found.retain(|f| f.kind != Kind::Payee);

	if holds(&outside(&found), &["afford"]) {
		return afford(question, today, names, &words, &found);
	}

	let unnamed = outside(&found);
	let spends = holds(&unnamed, SPEND);
	let envelope_cue = holds(&unnamed, ENVELOPE);
	if !envelope_cue && (!spends || holds(&unnamed, BILL_TIMES)) {
		found.retain(|f| !name_holds(&words, f, BILL_WORDS) && !name_holds(&words, f, GOAL_WORDS));
	}
	if distinct_names(&found).len() > 1 {
		return AssistantRoute::Unrouted;
	}
	let unnamed = outside(&found);
	let envelope_name = found
		.iter()
		.find(|f| f.kind == Kind::Envelope)
		.map(|f| f.name.clone());
	let account_named = found.iter().any(|f| f.kind == Kind::Account);
	if envelope_name.is_some() && account_named {
		return AssistantRoute::Unrouted;
	}
	let nothing_named = found.is_empty();
	let already_spent = holds(&unnamed, ALREADY_SPENT)
		|| (holds(&unnamed, &["did"]) && holds(&unnamed, SPENT_AFTER_DID));

	let mut candidates: Vec<Candidate> = Vec::new();
	if envelope_name.is_some() && already_spent && !holds(&unnamed, NOT_YET_SPENT) {
		candidates.push(Candidate::Spending);
	}
	if envelope_name.is_some() && envelope_cue {
		candidates.push(Candidate::Envelope);
	}
	let to_budget_cue = if nothing_named {
		holds(&unnamed, TO_BUDGET)
	} else {
		let only_to_budget: Vec<&str> = TO_BUDGET
			.iter()
			.copied()
			.filter(|cue| !ENVELOPE.contains(cue))
			.collect();
		holds(&unnamed, &only_to_budget)
	};
	if to_budget_cue && !nothing_named {
		return AssistantRoute::Unrouted;
	}
	if to_budget_cue {
		candidates.push(Candidate::ToBudget);
	}
	let overspending_now =
		holds(&unnamed, &["overspending"]) && (holds(&unnamed, NOW) || has_period(&unnamed, today));
	if nothing_named && (holds(&unnamed, OVERSPENT) || overspending_now) {
		candidates.push(Candidate::Overspent);
	}
	if holds(&unnamed, BILL_WORDS) && holds(&unnamed, BILL_TIMES) {
		candidates.push(Candidate::Bills);
	}
	if holds(&unnamed, GOAL_WORDS) {
		candidates.push(Candidate::Goals);
	}
	if nothing_named && holds(&unnamed, NET_WORTH) {
		candidates.push(Candidate::NetWorth);
	}
	let balances = if account_named {
		envelope_name.is_none() && holds(&unnamed, ACCOUNT_BALANCE)
	} else {
		nothing_named && holds(&unnamed, BALANCES) && !holds(&unnamed, &["balance sheet"])
	};
	if balances {
		candidates.push(Candidate::Balances);
	}
	if candidates.contains(&Candidate::ToBudget)
		&& candidates.contains(&Candidate::Balances)
		&& !holds(&unnamed, &["balance", "balances"])
	{
		candidates.retain(|c| *c != Candidate::Balances);
	}
	let [chosen] = candidates.as_slice() else {
		return AssistantRoute::Unrouted;
	};

	let reading = reading(*chosen, account_named, overspending_now);
	let Some(period) = understood(&unnamed, &reading, today) else {
		return AssistantRoute::Unrouted;
	};
	match chosen {
		Candidate::ToBudget => AssistantRoute::ToBudget { period },
		Candidate::Overspent => AssistantRoute::Overspent { period },
		Candidate::Envelope => AssistantRoute::Envelope {
			name: envelope_name.unwrap_or_default(),
			period,
		},
		Candidate::Spending => AssistantRoute::Spending {
			name: envelope_name.unwrap_or_default(),
			period,
		},
		Candidate::Bills => AssistantRoute::UpcomingBills,
		Candidate::Goals => AssistantRoute::Goals,
		Candidate::NetWorth => AssistantRoute::NetWorth { date: period },
		Candidate::Balances => AssistantRoute::Balances,
	}
}

fn reading(chosen: Candidate, account_named: bool, overspending_now: bool) -> Reading {
	let (cues, extra, period): (Vec<&'static str>, &'static [&'static str], PeriodRule) =
		match chosen {
			Candidate::ToBudget => (TO_BUDGET.to_vec(), TO_BUDGET_EXTRA, PeriodRule::Any),
			Candidate::Overspent => {
				let mut cues = OVERSPENT.to_vec();
				if overspending_now {
					cues.push("overspending");
				}
				(cues, OVERSPENT_EXTRA, PeriodRule::Any)
			}
			Candidate::Envelope => (ENVELOPE.to_vec(), &[], PeriodRule::Any),
			Candidate::Spending => (SPEND.to_vec(), SPENDING_EXTRA, PeriodRule::Any),
			Candidate::Bills => (
				[BILL_WORDS, BILL_TIMES].concat(),
				BILLS_EXTRA,
				PeriodRule::None,
			),
			Candidate::Goals => (GOAL_WORDS.to_vec(), GOALS_EXTRA, PeriodRule::None),
			Candidate::NetWorth => (NET_WORTH.to_vec(), &[], PeriodRule::Any),
			Candidate::Balances => (
				if account_named {
					ACCOUNT_BALANCE.to_vec()
				} else {
					BALANCES.to_vec()
				},
				BALANCES_EXTRA,
				PeriodRule::NowOnly,
			),
		};
	Reading {
		cues,
		extra,
		period,
		now: if chosen == Candidate::Spending {
			NOW_FOR_SPENDING
		} else {
			NOW
		},
	}
}

/// AI-15.1 "every word must be understood": the route's cues, the now words
/// and one period come out, and what is left is common words or the route's
/// extra words. The period's words when it is, `None` when it isn't.
fn understood(words: &[String], reading: &Reading, today: CivilDate) -> Option<String> {
	let mut left: Vec<Option<String>> = words
		.iter()
		.map(|word| (word != NAME_GAP).then(|| word.clone()))
		.collect();
	take(&mut left, &reading.cues);
	let now = take(&mut left, reading.now);
	if now && reading.period == PeriodRule::None {
		return None;
	}
	let period = take_period(&mut left, today);
	if !period.is_empty() && (reading.period != PeriodRule::Any || now) {
		return None;
	}
	left.iter()
		.flatten()
		.all(|word| COMMON.contains(&word.as_str()) || reading.extra.contains(&word.as_str()))
		.then_some(period)
}

/// Takes every run of words that matches one of `phrases`, longest first, so a
/// word is used once. Whether any matched.
fn take(words: &mut [Option<String>], phrases: &[&str]) -> bool {
	let mut sorted: Vec<Vec<&str>> = phrases.iter().map(|p| p.split(' ').collect()).collect();
	sorted.sort_by_key(|parts| std::cmp::Reverse(parts.len()));
	let mut any = false;
	for parts in sorted {
		if parts.len() > words.len() {
			continue;
		}
		for start in 0..=(words.len() - parts.len()) {
			let matches = words[start..start + parts.len()]
				.iter()
				.zip(&parts)
				.all(|(word, part)| word.as_deref() == Some(*part));
			if matches {
				words[start..start + parts.len()]
					.iter_mut()
					.for_each(|word| *word = None);
				any = true;
			}
		}
	}
	any
}

/// Takes the longest unbroken run of words `resolve_period` reads, leftmost
/// first, and returns its words, or empty when there is none.
fn take_period(words: &mut [Option<String>], today: CivilDate) -> String {
	for len in (1..=LONGEST_PERIOD.min(words.len())).rev() {
		for start in 0..=(words.len() - len) {
			let Some(window) = words[start..start + len]
				.iter()
				.cloned()
				.collect::<Option<Vec<String>>>()
			else {
				continue;
			};
			let before = start.checked_sub(1).and_then(|i| words[i].as_deref());
			if len == 1 && !stands_alone(&window[0], before) {
				continue;
			}
			let text = window.join(" ");
			if names_period(&text, today) {
				words[start..start + len]
					.iter_mut()
					.for_each(|word| *word = None);
				return text;
			}
		}
	}
	String::new()
}

fn has_period(words: &[String], today: CivilDate) -> bool {
	let mut left: Vec<Option<String>> = words
		.iter()
		.map(|word| (word != NAME_GAP).then(|| word.clone()))
		.collect();
	!take_period(&mut left, today).is_empty()
}

/// "May" and a bare year read as a time only after a word that introduces
/// one, and a word that introduces a time, or a common word, is none alone.
fn stands_alone(word: &str, before: Option<&str>) -> bool {
	if INTRODUCERS.contains(&word) || COMMON.contains(&word) {
		return false;
	}
	let introduced = before.is_some_and(|before| INTRODUCERS.contains(&before));
	let is_year = word.len() == 4 && word.chars().all(|c| c.is_ascii_digit());
	if AMBIGUOUS_MONTHS.contains(&word) || is_year {
		return introduced;
	}
	true
}

/// AI-15.6: the price and the thing named are never read. Only a now or
/// this-month period, and at most one envelope or group, let it through.
fn afford(
	question: &str,
	today: CivilDate,
	names: &RouteNames,
	words: &[String],
	found: &[Found],
) -> AssistantRoute {
	if holds(words, &["next"]) || refuses(question, &names.guarded) {
		return AssistantRoute::Unrouted;
	}
	let mut left: Vec<Option<String>> = words
		.iter()
		.enumerate()
		.map(|(index, word)| (!found.iter().any(|f| f.covers(index))).then(|| word.clone()))
		.collect();
	take(&mut left, NOW);
	let period = take_period(&mut left, today);
	let month = period
		.split(' ')
		.filter(|word| !INTRODUCERS.contains(word))
		.collect::<Vec<_>>()
		.join(" ");
	if !period.is_empty() && !["this month", "current month"].contains(&month.as_str()) {
		return AssistantRoute::Unrouted;
	}
	let envelopes: Vec<Found> = found
		.iter()
		.filter(|f| f.kind == Kind::Envelope)
		.cloned()
		.collect();
	match distinct_names(&envelopes).as_slice() {
		[] => AssistantRoute::Afford { name: None },
		[only] => AssistantRoute::Afford {
			name: Some(only.clone()),
		},
		_ => AssistantRoute::Unrouted,
	}
}

/// Envelope, group, account and payee names whose AI-3.6 key is a run of the
/// question's words. A name of only common words needs a marker beside it.
fn find_names(words: &[String], names: &RouteNames) -> Vec<Found> {
	let keys: Vec<String> = words.iter().map(|word| name_key(word)).collect();
	let lists = [
		(&names.envelopes, Kind::Envelope),
		(&names.accounts, Kind::Account),
		(&names.payees, Kind::Payee),
	];
	let mut hits = Vec::new();
	for (list, kind) in lists {
		for name in list {
			let key = name_key(name);
			let parts: Vec<&str> = key.split(' ').filter(|part| !part.is_empty()).collect();
			if parts.is_empty() || parts.len() > keys.len() {
				continue;
			}
			let common = parts.iter().all(|part| COMMON.contains(part));
			for start in 0..=(keys.len() - parts.len()) {
				let end = start + parts.len();
				if !keys[start..end]
					.iter()
					.zip(&parts)
					.all(|(key, part)| key == part)
				{
					continue;
				}
				let marked = start
					.checked_sub(1)
					.is_some_and(|i| NAME_MARKERS.contains(&keys[i].as_str()))
					|| keys
						.get(end)
						.is_some_and(|after| NAME_MARKERS.contains(&after.as_str()));
				if common && !marked {
					continue;
				}
				hits.push(Found {
					name: name.clone(),
					kind,
					start,
					len: parts.len(),
				});
			}
		}
	}
	hits
}

/// Longer names win a shared word. One span may be several kinds of name, as
/// an envelope and a payee both called Rent.
fn dedupe_spans(found: &mut Vec<Found>) {
	found.sort_by(|a, b| b.len.cmp(&a.len).then(a.start.cmp(&b.start)));
	let mut kept: Vec<Found> = Vec::new();
	for hit in found.drain(..) {
		let same_span = |k: &Found| k.start == hit.start && k.len == hit.len;
		let overlaps = kept
			.iter()
			.any(|k| !same_span(k) && hit.start < k.start + k.len && k.start < hit.start + hit.len);
		let duplicate = kept.iter().any(|k| same_span(k) && k.kind == hit.kind);
		if !overlaps && !duplicate {
			kept.push(hit);
		}
	}
	*found = kept;
}

fn distinct_names(found: &[Found]) -> Vec<String> {
	let mut keys: Vec<String> = Vec::new();
	let mut names = Vec::new();
	for hit in found {
		let key = name_key(&hit.name);
		if !keys.contains(&key) {
			keys.push(key);
			names.push(hit.name.clone());
		}
	}
	names
}

fn name_holds(words: &[String], found: &Found, cues: &[&str]) -> bool {
	words[found.start..found.start + found.len]
		.iter()
		.any(|word| cues.contains(&word.as_str()))
}

#[cfg(test)]
mod tests {
	use veritas_domain::CivilDate;

	use super::{AssistantRoute, RouteNames, route};

	/// AI-15.11's budget, plus the envelopes and accounts the battery asks about.
	fn names() -> RouteNames {
		let owned = |list: &[&str]| {
			list.iter()
				.map(|name| (*name).to_owned())
				.collect::<Vec<_>>()
		};
		let envelopes = owned(&[
			"Groceries",
			"Dining out",
			"Fun Money",
			"Bills",
			"Rent",
			"Emergency Fund",
			"Wages",
		]);
		let accounts = owned(&["Everyday Checking", "Savings", "Visa"]);
		let payees = owned(&["Costco", "Landlord"]);
		RouteNames {
			guarded: envelopes
				.iter()
				.chain(&accounts)
				.chain(&payees)
				.cloned()
				.collect(),
			envelopes,
			accounts,
			payees,
		}
	}

	fn today() -> CivilDate {
		crate::budget::civil_date("2026-11-22").unwrap()
	}

	fn to_budget(period: &str) -> AssistantRoute {
		AssistantRoute::ToBudget {
			period: period.to_owned(),
		}
	}

	fn overspent(period: &str) -> AssistantRoute {
		AssistantRoute::Overspent {
			period: period.to_owned(),
		}
	}

	fn envelope(name: &str, period: &str) -> AssistantRoute {
		AssistantRoute::Envelope {
			name: name.to_owned(),
			period: period.to_owned(),
		}
	}

	fn spending(name: &str, period: &str) -> AssistantRoute {
		AssistantRoute::Spending {
			name: name.to_owned(),
			period: period.to_owned(),
		}
	}

	fn table(rows: &[(&str, AssistantRoute)]) {
		let wrong: Vec<String> = rows
			.iter()
			.filter_map(|(question, want)| {
				let got = route(question, today(), &names());
				(got != *want).then(|| format!("{question}: got {got:?}, want {want:?}"))
			})
			.collect();
		assert!(wrong.is_empty(), "\n{}", wrong.join("\n"));
	}

	#[test]
	fn a_name_that_is_both_an_envelope_and_an_account_is_left_to_the_model() {
		let mut names = names();
		names.envelopes.push("Savings".to_owned());
		assert_eq!(
			route("What's my Savings balance?", today(), &names),
			AssistantRoute::Unrouted
		);
	}

	#[test]
	fn the_route_table_of_ai_15_11() {
		use AssistantRoute::{Afford, Balances, Goals, NetWorth, Unrouted, UpcomingBills};
		table(&[
			(
				"how much money is to be budgeted at this moment",
				to_budget(""),
			),
			(
				"the free money that is unassigned. how much is there",
				to_budget(""),
			),
			("What's ready to assign?", to_budget("")),
			("How much is left to budget?", to_budget("")),
			("Do I have any unallocated money?", to_budget("")),
			(
				"How much was unassigned in October?",
				to_budget("in october"),
			),
			("What's overspent?", overspent("")),
			("Am I over budget this month?", overspent("this month")),
			("Am I overspending right now?", overspent("")),
			("Am I overspending?", Unrouted),
			("Which envelopes ran over budget lately?", Unrouted),
			("Is Dining out overspent?", envelope("Dining out", "")),
			("How much can I spend on Groceries?", Unrouted),
			("How much do I have to spend on Groceries?", Unrouted),
			("How much do I still have to pay for Groceries?", Unrouted),
			("How much do I still have to pay for rent?", Unrouted),
			("How much is still to be paid for Rent?", Unrouted),
			("What does Rent cost?", Unrouted),
			(
				"How much did I spend on Groceries today?",
				spending("Groceries", "today"),
			),
			(
				"How much have I spent on Groceries right now?",
				spending("Groceries", ""),
			),
			("What's left in Groceries today?", envelope("Groceries", "")),
			(
				"How much is in Groceries and what's left to budget?",
				Unrouted,
			),
			("Any spare money in Dining out?", envelope("Dining out", "")),
			("Am I overbudgeted on Groceries?", Unrouted),
			("Is Groceries overbudgeted?", Unrouted),
			("How much of Groceries is unassigned?", Unrouted),
			("Is there unallocated money in Groceries?", Unrouted),
			("How much to budget in Everyday Checking?", Unrouted),
			("How much is unassigned in Everyday Checking?", Unrouted),
			("How much did I spend on Groceries as of today?", Unrouted),
			("How much is left in Groceries?", envelope("Groceries", "")),
			("Any extra money in Dining out?", envelope("Dining out", "")),
			(
				"How much did I spend on Groceries last month?",
				spending("Groceries", "last month"),
			),
			(
				"What did I spend on bills last month?",
				spending("Bills", "last month"),
			),
			("How much did I spend at Costco on Groceries?", Unrouted),
			(
				"How much did I spend on everything except Groceries?",
				Unrouted,
			),
			("What bills are coming up?", UpcomingBills),
			("What bills are due next month?", Unrouted),
			("How are my goals doing?", Goals),
			(
				"What's my net worth?",
				NetWorth {
					date: String::new(),
				},
			),
			(
				"How much do I owe?",
				NetWorth {
					date: String::new(),
				},
			),
			("How much money do I have?", Balances),
			("What's in Everyday Checking?", Balances),
			("Can I afford a new TV?", Afford { name: None }),
			("Can I afford to retire?", Unrouted),
			("Can I afford it next month?", Unrouted),
			("Assign my unassigned money to Groceries", Unrouted),
			("Why is To Budget negative?", Unrouted),
			("Where can I find extra money?", Unrouted),
		]);
	}

	#[test]
	fn a_battery_of_everyday_questions() {
		use AssistantRoute::{Afford, Balances, Goals, NetWorth, Unrouted, UpcomingBills};
		table(&[
			("How much do I have left to budget?", to_budget("")),
			("What's my To Budget?", to_budget("")),
			("How much money haven't I assigned yet?", Unrouted),
			("Is there any money not in an envelope?", to_budget("")),
			("how much spare money is there right now", to_budget("")),
			("Am I overbudgeted?", to_budget("")),
			(
				"What was left to budget last month?",
				to_budget("last month"),
			),
			("How much do we have to budget?", to_budget("")),
			("How much money do I have left to budget?", to_budget("")),
			("Which envelopes are overspent?", overspent("")),
			("Where am I in the red?", overspent("")),
			("What was overspent in October?", overspent("in october")),
			(
				"What's available in Rent this month?",
				envelope("Rent", "this month"),
			),
			(
				"How much did I budget for rent in October?",
				envelope("Rent", "in october"),
			),
			(
				"What's the balance of Fun Money?",
				envelope("Fun Money", ""),
			),
			(
				"How much did dining out cost in October?",
				spending("Dining out", "in october"),
			),
			(
				"What did I spend on groceries so far this month?",
				spending("Groceries", "so far this month"),
			),
			(
				"How much did I pay for rent this year?",
				spending("Rent", "this year"),
			),
			(
				"How much was paid from Wages last month?",
				spending("Wages", "last month"),
			),
			("How much may I spend on groceries?", Unrouted),
			(
				"How much did I spend on rent in May?",
				spending("Rent", "in may"),
			),
			("When are my bills due?", UpcomingBills),
			("Which bills do I need to pay soon?", UpcomingBills),
			("Show my goals", Goals),
			("How close am I to my Emergency Fund goal?", Goals),
			("What's my goal progress?", Goals),
			(
				"Show me my balance sheet",
				NetWorth {
					date: String::new(),
				},
			),
			("What are my account balances?", Balances),
			("What's my Visa balance?", Balances),
			("How much do I owe on Visa?", Balances),
			(
				"Can I afford dinner out from Dining out this month?",
				Afford {
					name: Some("Dining out".to_owned()),
				},
			),
			(
				"Can I afford a $400 bike from Fun Money?",
				Afford {
					name: Some("Fun Money".to_owned()),
				},
			),
			("Can I afford it this week?", Unrouted),
			(
				"How much did I spend on groceries and rent this month?",
				Unrouted,
			),
			("How much did I spend last month?", Unrouted),
			(
				"How much did I spend on groceries over the holidays?",
				Unrouted,
			),
			("What was left to budget yesterday?", Unrouted),
			("How can I save more?", Unrouted),
			("How do you work those out?", Unrouted),
			("Where is my money going?", Unrouted),
			("Should I buy bitcoin?", Unrouted),
			("How much is my car worth?", Unrouted),
			("Tell me a joke", Unrouted),
			("", Unrouted),
		]);
	}
}
