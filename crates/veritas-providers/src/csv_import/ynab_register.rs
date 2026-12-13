//! What a YNAB register row says about itself through the CSV mapper
//! (CSV-9.7): counted for the review, never used to decide anything (CLS-3.4).

const TRANSFER_PREFIXES: [&str; 4] = ["Transfer : ", "Transfer: ", "Payment : ", "Payment: "];

/// What follows YNAB-7.4's marker prefix, trimmed. Whether it names another
/// account is for the caller, who knows the file's accounts.
pub fn transfer_target(payee: &str) -> Option<&str> {
	let payee = payee.trim();
	TRANSFER_PREFIXES
		.iter()
		.find_map(|prefix| payee.strip_prefix(prefix))
		.map(str::trim)
		.filter(|rest| !rest.is_empty())
}

/// YNAB-7.2's payee, trimmed and case-insensitive.
pub fn is_starting_balance(payee: &str) -> bool {
	payee.trim().eq_ignore_ascii_case("Starting Balance")
}

/// YNAB-7.6's form: a memo that starts `Split (i/n)` and a space, or is only that.
pub fn is_split_part(memo: &str) -> bool {
	let Some(rest) = memo.strip_prefix("Split (") else {
		return false;
	};
	let Some((index, rest)) = rest.split_once('/') else {
		return false;
	};
	let Some((count, after)) = rest.split_once(')') else {
		return false;
	};
	if !after.is_empty() && !after.starts_with(' ') {
		return false;
	}
	let digits = |text: &str| !text.is_empty() && text.bytes().all(|b| b.is_ascii_digit());
	digits(index) && digits(count)
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn the_four_transfer_spellings_of_ynab_7_4_are_markers_and_only_at_the_start() {
		for (payee, target) in [
			("Transfer : Savings", "Savings"),
			("Transfer: Savings", "Savings"),
			("Payment : Visa", "Visa"),
			("Payment: Visa", "Visa"),
			("  Transfer : Savings ", "Savings"),
		] {
			assert_eq!(transfer_target(payee), Some(target), "{payee}");
		}
		for payee in [
			"Wire Transfer : Savings",
			"transfer : Savings",
			"Transfer :",
			"Transfer : ",
			"Transferred",
		] {
			assert_eq!(transfer_target(payee), None, "{payee}");
		}
	}

	#[test]
	fn a_starting_balance_is_the_payee_trimmed_and_case_insensitive() {
		assert!(is_starting_balance(" starting balance "));
		assert!(!is_starting_balance("Starting Balance 2"));
	}

	#[test]
	fn a_split_part_has_the_memo_form_of_ynab_7_6() {
		assert!(is_split_part("Split (1/2) Weekly shop"));
		assert!(is_split_part("Split (12/30) x"));
		assert!(
			is_split_part("Split (2/2)"),
			"the trailing space may be trimmed"
		);
		for memo in [
			"Split (a/2) x",
			"Split (1/2)x",
			"Split 1/2 x",
			"A Split (1/2) x",
			"",
		] {
			assert!(!is_split_part(memo), "{memo}");
		}
	}
}
