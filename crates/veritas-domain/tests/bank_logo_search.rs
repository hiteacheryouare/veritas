//! Logo search over the bundled catalog.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::{bank_logo, bank_logos, search_bank_logos};

#[test]
fn aliases_find_their_institutions() {
	let first = |query: &str| search_bank_logos(query).first().map(|logo| logo.id);
	assert_eq!(first("BofA"), Some("bank-of-america"));
	assert_eq!(first("amex"), Some("american-express"));
	assert_eq!(first("us bank"), Some("us-bank"));
	assert_eq!(first("Chase"), Some("chase"));
	assert!(search_bank_logos("zzzzzz").is_empty());
	assert_eq!(search_bank_logos("").len(), bank_logos().len());
}

#[test]
fn retired_brands_lead_to_their_successors() {
	assert!(bank_logo("td-ameritrade").is_none());
	assert_eq!(search_bank_logos("TD Ameritrade")[0].id, "charles-schwab");
	assert_eq!(search_bank_logos("Quicken Loans")[0].id, "rocket-mortgage");
	assert_eq!(search_bank_logos("Comerica")[0].id, "fifth-third");
	assert_eq!(search_bank_logos("Discover Card")[0].id, "discover");
}

#[test]
fn the_catalog_is_sorted_unique_and_at_least_a_hundred_banks() {
	let ids: Vec<_> = bank_logos().iter().map(|logo| logo.id).collect();
	assert!(ids.len() >= 100, "{} banks", ids.len());
	assert!(
		ids.windows(2).all(|pair| pair[0] < pair[1]),
		"ids are out of order or repeated"
	);
}
