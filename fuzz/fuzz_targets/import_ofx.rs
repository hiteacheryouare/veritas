#![no_main]

use libfuzzer_sys::fuzz_target;
use veritas_providers::{ImportInput, ImportOptions, ImportProvider, OfxImport};

// Hostile bytes as a bank file: the provider must return a plan or an error, never panic or hang.
fuzz_target!(|bytes: &[u8]| {
	let input = ImportInput {
		bytes,
		file_name: "statement.ofx",
	};
	let provider = OfxImport;
	let _ = provider.sniff(&input);
	for date_order in [
		None,
		Some(veritas_providers::DateOrder::DayFirst),
		Some(veritas_providers::DateOrder::MonthFirst),
	] {
		let _ = provider.parse(&input, &ImportOptions { date_order });
	}
});
