use veritas_domain::{CivilDate, CoreError, Money, RateBasis};
use veritas_rules::{Entry, Revised};

/// A list this long is shown whole.
const FITS: usize = 4;
/// How many of a longer one are shown.
const SHOWN: usize = 3;

/// The waiting entries a shortened list leaves out (INT-6.14).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HiddenEntries {
	/// The last day of each, oldest first.
	pub ends: Vec<CivilDate>,
	/// Above 0 for savings, below 0 for a loan.
	pub total: Money,
	/// Every rate they used, oldest first, when the entries shown don't name
	/// them all.
	pub rates: Vec<(i64, RateBasis)>,
}

/// The same for estimates that come to something else now (INT-6.6).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HiddenRevisions {
	pub ends: Vec<CivilDate>,
	pub recorded: Money,
	pub now: Money,
}

fn apart<T>(all: &[T], stays: impl Fn(&T) -> bool) -> (Vec<&T>, Vec<&T>) {
	let short = all.len() > FITS;
	let mut shown = Vec::new();
	let mut hidden = Vec::new();
	for (at, one) in all.iter().enumerate() {
		if !short || at < SHOWN || stays(one) {
			shown.push(one);
		} else {
			hidden.push(one);
		}
	}
	(shown, hidden)
}

pub fn hidden_entries(waiting: &[Entry]) -> Result<Option<HiddenEntries>, CoreError> {
	let (shown, hidden) = apart(waiting, |entry| {
		entry.is_answered_alone() || entry.unrated.is_some() || entry.unpaid.is_some()
	});
	if hidden.is_empty() {
		return Ok(None);
	}
	let used = |entry: &&Entry| {
		let rates = entry.rates.iter();
		let rates = rates.map(|days| (days.rate.rate_e8, days.rate.basis));
		rates.collect::<Vec<_>>()
	};
	let named: Vec<_> = shown.iter().flat_map(used).collect();
	let mut rates = Vec::new();
	for rate in hidden.iter().flat_map(used) {
		if !rates.contains(&rate) {
			rates.push(rate);
		}
	}
	if rates.iter().all(|rate| named.contains(rate)) {
		rates.clear();
	}
	Ok(Some(HiddenEntries {
		ends: hidden.iter().map(|entry| entry.end).collect(),
		total: Money::checked_sum(hidden.iter().map(|entry| entry.amount))?,
		rates,
	}))
}

pub fn hidden_revisions(revised: &[Revised]) -> Result<Option<HiddenRevisions>, CoreError> {
	let (_, hidden) = apart(revised, |one| one.unpaid().is_some());
	if hidden.is_empty() {
		return Ok(None);
	}
	Ok(Some(HiddenRevisions {
		ends: hidden.iter().map(|one| one.end).collect(),
		recorded: Money::checked_sum(hidden.iter().map(|one| one.recorded))?,
		now: Money::checked_sum(hidden.iter().map(|one| one.now))?,
	}))
}
