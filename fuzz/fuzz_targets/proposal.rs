#![no_main]

use libfuzzer_sys::fuzz_target;
use veritas_bridge::proposal::{self, CategoryEntry, Vocabulary, resolve};

// Hostile text as a pasted proposal (D87 section 4): reading and resolving it
// must return a proposal, a refusal or a marked change, never panic or hang.
fuzz_target!(|bytes: &[u8]| {
	let text = String::from_utf8_lossy(bytes);
	let Ok(read) = proposal::read(&text) else {
		return;
	};
	let vocabulary = Vocabulary {
		categories: vec![CategoryEntry {
			id: "groceries".to_owned(),
			name: "Groceries".to_owned(),
			group_name: "Everyday".to_owned(),
			is_income: false,
		}],
		..Vocabulary::default()
	};
	for change in &read.changes {
		if let Ok(op) = &change.body {
			let _ = resolve(op, &vocabulary, &[], &());
		}
	}
});
