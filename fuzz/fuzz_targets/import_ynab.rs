#![no_main]

use libfuzzer_sys::fuzz_target;
use veritas_domain::{CivilDate, NumberStyle};
use veritas_providers::csv_import::DateFormat;
use veritas_providers::ynab::{InputFile, Marks, open, read_all};

const STYLES: [NumberStyle; 5] = [
	NumberStyle::CommaDot,
	NumberStyle::DotComma,
	NumberStyle::SpaceComma,
	NumberStyle::ApostropheDot,
	NumberStyle::CommaDotIn,
];

// Hostile bytes as a YNAB register, a register and a plan, or a zip: opening and reading must return a value or an error, never panic or hang.
// The first byte picks the number style, the date order and whether the rest is split into a register and a plan at the first NUL.
fuzz_target!(|bytes: &[u8]| {
	let Some((&knobs, rest)) = bytes.split_first() else {
		return;
	};
	let Ok(today) = CivilDate::new(2026, 12, 7) else {
		return;
	};
	let marks = Marks {
		style: STYLES[usize::from(knobs) % STYLES.len()],
		symbol: (knobs & 0x08 != 0).then(|| "$".to_owned()),
		code: (knobs & 0x10 != 0).then(|| "USD".to_owned()),
	};
	let order = match knobs >> 5 {
		0 => None,
		n => Some(DateFormat::ALL[usize::from(n) % DateFormat::ALL.len()]),
	};
	let (first, second) = match rest.iter().position(|byte| *byte == 0) {
		Some(at) if knobs & 0x80 != 0 => (&rest[..at], Some(&rest[at + 1..])),
		_ => (rest, None),
	};
	let mut files = vec![InputFile {
		name: "export-Register.csv",
		bytes: first,
	}];
	if let Some(plan) = second {
		files.push(InputFile {
			name: "export-Plan.csv",
			bytes: plan,
		});
	}
	if let Ok(opened) = open(&files) {
		let _ = read_all(&opened, &marks, order, today);
	}
	let zipped = [InputFile {
		name: "export.zip",
		bytes: first,
	}];
	if let Ok(opened) = open(&zipped) {
		let _ = read_all(&opened, &marks, order, today);
	}
});
