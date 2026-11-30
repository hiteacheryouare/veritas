//! Logo search over the bundled catalog.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::{bank_logos, search_bank_logos};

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
