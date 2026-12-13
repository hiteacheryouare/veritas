//! What a YNAB register row says about itself through the CSV mapper
//! (CSV-9.7): counted for the review, never used to decide anything (CLS-3.4).

const TRANSFER_PREFIXES: [&str; 4] = ["Transfer : ", "Transfer: ", "Payment : ", "Payment: "];

/// YNAB-7.4's marker, without the check that the remainder names an account.
pub fn is_transfer(payee: &str) -> bool {
	let payee = payee.trim();
	TRANSFER_PREFIXES.iter().any(|prefix| {
		payee
			.strip_prefix(prefix)
			.is_some_and(|rest| !rest.trim().is_empty())
	})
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
		for payee in [
			"Transfer : Savings",
			"Transfer: Savings",
			"Payment : Visa",
			"Payment: Visa",
			"  Transfer : Savings ",
		] {
			assert!(is_transfer(payee), "{payee}");
		}
		for payee in [
			"Wire Transfer : Savings",
			"transfer : Savings",
			"Transfer :",
			"Transfer : ",
			"Transferred",
		] {
			assert!(!is_transfer(payee), "{payee}");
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
