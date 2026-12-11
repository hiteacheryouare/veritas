#![no_main]

use libfuzzer_sys::fuzz_target;
use veritas_domain::CivilDate;
use veritas_providers::csv_import::{
	self, DateFormat, Delimiter, MapperInput, Mapping, Options, Role, stage,
};
use veritas_providers::{DecimalMark, ProviderId};

const SIGNED: [Role; 8] = [
	Role::Date,
	Role::Payee,
	Role::Amount,
	Role::Category,
	Role::Balance,
	Role::Tags,
	Role::Account,
	Role::Id,
];
const DEBIT_CREDIT: [Role; 6] = [
	Role::Date,
	Role::Memo,
	Role::Debit,
	Role::Credit,
	Role::OriginalPayee,
	Role::Account,
];

// Hostile bytes as a CSV: the mapper, the analysis and the plan must return a value or an error, never panic or hang.
// The first byte picks the mapping, so one corpus covers every layout.
fuzz_target!(|bytes: &[u8]| {
	let Some((&knobs, file)) = bytes.split_first() else {
		return;
	};
	let Ok(today) = CivilDate::new(2026, 12, 7) else {
		return;
	};
	let options = Options {
		today,
		tag_excluded: knobs & 1 == 1,
	};
	let _ = csv_import::preview(MapperInput {
		bytes: file,
		mapping: None,
		saved: &[],
		expected: None,
		target_account: None,
		options,
	});
	let roles: Vec<Option<Role>> = if knobs & 2 == 0 {
		SIGNED.iter().map(|role| Some(*role)).collect()
	} else {
		DEBIT_CREDIT.iter().map(|role| Some(*role)).collect()
	};
	let mapping = Mapping {
		delimiter: Some(Delimiter::ALL[usize::from(knobs >> 2) % 4]),
		roles,
		date_format: Some(DateFormat::ALL[usize::from(knobs >> 4) % 3]),
		decimal_mark: [DecimalMark::Automatic, DecimalMark::Point, DecimalMark::Comma]
			[usize::from(knobs >> 6) % 3],
		reverse_signs: knobs & 0x20 != 0,
		skip_first: usize::from(knobs >> 7),
		..Mapping::default()
	};
	let _ = csv_import::preview(MapperInput {
		bytes: file,
		mapping: Some(mapping.clone()),
		saved: &[],
		expected: None,
		target_account: None,
		options,
	});
	if let Ok(opened) = csv_import::open(file, &mapping)
		&& let Ok(analysis) = csv_import::analyze(&opened, &mapping, &options)
	{
		let _ = stage::plan(
			&analysis,
			ProviderId::CSV,
			"statement.csv",
			mapping.date_format,
			options.tag_excluded,
			&|minor| minor.to_string(),
			&|_| false,
		);
	}
});
