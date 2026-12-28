/// Every tax bucket's id and the name the app shows for it, in TAX-2's order
/// (docs/finance/tax-buckets.md).
pub const TAX_BUCKETS: [(&str, &str); 10] = [
	("w2_income", "W-2 income"),
	("interest_income", "Interest income"),
	("business_income", "Business income"),
	("business_expense", "Business expenses"),
	("charitable", "Charitable giving"),
	("medical", "Medical"),
	("education", "Education"),
	("hsa", "HSA contributions"),
	(
		"retirement_contribution",
		"Retirement contributions withheld",
	),
	("taxes_withheld", "Taxes withheld from pay"),
];

/// `None` for an id that isn't a bucket, `none` included.
pub fn tax_bucket_name(id: &str) -> Option<&'static str> {
	TAX_BUCKETS
		.iter()
		.find(|(bucket, _)| *bucket == id)
		.map(|(_, name)| *name)
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn the_names_are_the_ones_in_tax_2() {
		let spec = std::fs::read_to_string(concat!(
			env!("CARGO_MANIFEST_DIR"),
			"/../../docs/finance/tax-buckets.md"
		))
		.unwrap();
		let (_, table) = spec
			.split_once("| Bucket id | Label | Direction |")
			.unwrap();
		let rows: Vec<(&str, &str)> = table
			.lines()
			.skip(2)
			.map_while(|line| line.strip_prefix("| `")?.split_once("` | "))
			.map(|(id, rest)| (id, rest.split_once(" |").unwrap().0))
			.filter(|(id, _)| *id != "none")
			.collect();
		assert_eq!(rows, TAX_BUCKETS);
		assert_eq!(tax_bucket_name("none"), None);
	}
}
