use crate::bank_logo_data::CATALOG;

/// What kind of institution a bundled logo belongs to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BankLogoKind {
	Bank,
	CreditUnion,
	Card,
	Brokerage,
	Fintech,
	Lender,
}

/// One bundled bank. `id` names two bundled files, each `<id>.svg` or `<id>.png`: the full logo, and the square app icon under `Icons/`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BankLogo {
	pub id: &'static str,
	pub name: &'static str,
	pub kind: BankLogoKind,
	pub aliases: &'static [&'static str],
}

/// Every bundled logo, sorted by id.
pub fn bank_logos() -> &'static [BankLogo] {
	CATALOG
}

pub fn bank_logo(id: &str) -> Option<&'static BankLogo> {
	CATALOG.iter().find(|logo| logo.id == id)
}

/// Lowercase letters and digits only, so "U.S. Bank", "us bank" and "USBank"
/// compare equal.
fn squash(text: &str) -> String {
	text.chars()
		.filter(|c| c.is_alphanumeric())
		.flat_map(char::to_lowercase)
		.collect()
}

/// How well `query` (already squashed) matches one name or alias: 0 equal, 1
/// prefix, 2 prefix of a later word, 3 anywhere. `None` for no match.
fn rank(query: &str, candidate: &str) -> Option<u8> {
	let squashed = squash(candidate);
	if squashed == query {
		return Some(0);
	}
	if squashed.starts_with(query) {
		return Some(1);
	}
	let word_starts = candidate
		.split(|c: char| !c.is_alphanumeric())
		.filter(|word| !word.is_empty())
		.any(|word| squash(word).starts_with(query));
	if word_starts {
		return Some(2);
	}
	squashed.contains(query).then_some(3)
}

/// The logos whose name or alias matches `query`, best match first and then
/// by name. An empty query lists them all by name. "BofA", "amex" and
/// "us bank" find their institutions.
pub fn search_bank_logos(query: &str) -> Vec<&'static BankLogo> {
	let query = squash(query);
	let mut found: Vec<(u8, &'static BankLogo)> = CATALOG
		.iter()
		.filter_map(|logo| {
			let best = std::iter::once(logo.name)
				.chain(logo.aliases.iter().copied())
				.filter_map(|candidate| rank(&query, candidate))
				.min()?;
			Some((best, logo))
		})
		.collect();
	found.sort_by(|a, b| {
		a.0.cmp(&b.0)
			.then_with(|| a.1.name.to_lowercase().cmp(&b.1.name.to_lowercase()))
	});
	found.into_iter().map(|(_, logo)| logo).collect()
}
