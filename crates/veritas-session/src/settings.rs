//! Veritas settings kept as `veritas_meta` rows: the statements' entity name
//! (docs/finance/statements.md ST-3).

use veritas_domain::{BudgetData, CoreError, FormatPrefs, Row, Setting, SettingKey, currency};

pub const ENTITY_NAME_MAX_CHARS: usize = 100;

/// The name a statement's header shows, and the one the user set.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct EntityName {
	/// The user's name when set, else the budget's name, else empty.
	pub shown: String,
	pub custom: Option<String>,
}

pub fn entity_name(data: &BudgetData, budget_name: Option<&str>) -> EntityName {
	let custom = data
		.settings
		.get(&SettingKey::EntityName)
		.map(|name| name.trim())
		.filter(|name| !name.is_empty())
		.map(str::to_owned);
	EntityName {
		shown: custom
			.clone()
			.or_else(|| budget_name.map(str::to_owned))
			.unwrap_or_default(),
		custom,
	}
}

/// Trimmed; blank clears it, so the budget's name shows again.
pub fn set_entity_name(data: &BudgetData, name: &str) -> Result<Vec<Row>, CoreError> {
	let name = name.trim();
	if name.chars().any(is_line_break) {
		return Err(CoreError::Invalid(
			"Put the entity name on one line.".to_owned(),
		));
	}
	if name.chars().count() > ENTITY_NAME_MAX_CHARS {
		return Err(CoreError::Invalid(format!(
			"Keep the entity name to {ENTITY_NAME_MAX_CHARS} characters."
		)));
	}
	let value = (!name.is_empty()).then(|| name.to_owned());
	if data.settings.get(&SettingKey::EntityName) == value.as_ref() {
		return Ok(Vec::new());
	}
	Ok(vec![Row::Setting(Setting {
		key: SettingKey::EntityName,
		value,
	})])
}

/// The budget's currency, set the way Actual's Settings > Currency sets it:
/// the code, and with it the currency's number format, whether fractions are
/// hidden, and the symbol's side and spacing. Only display changes; stored
/// amounts stay at 2 implied decimals in every currency (CLS-12.15). The
/// empty code is Actual's "None" and writes `defaultCurrencyCode = ''` alone,
/// leaving the other four as they were. A code the currency table doesn't
/// list is `Invalid`, and the code the budget already has changes nothing
/// (CLS-12.23).
pub fn set_currency(data: &BudgetData, code: &str) -> Result<Vec<Row>, CoreError> {
	let chosen = currency(code).ok_or_else(|| {
		CoreError::Invalid(format!("{code} isn't one of the currencies Veritas lists."))
	})?;
	let mut format = data.format.clone();
	if chosen.code.is_empty() {
		format.currency_code = Some(String::new());
	} else {
		let (symbol_first, symbol_space) = (chosen.symbol_first, chosen.symbol_space());
		format = FormatPrefs {
			number_format: Some(chosen.number_format.actual_value().to_owned()),
			hide_fraction: chosen.decimal_places == 0,
			hide_fraction_pref: Some((chosen.decimal_places == 0).to_string()),
			currency_code: Some(chosen.code.to_owned()),
			symbol_position: Some(if symbol_first { "before" } else { "after" }.to_owned()),
			symbol_space: Some(symbol_space.to_string()),
		};
	}
	let unset = |prefs: &FormatPrefs| prefs.currency_code.clone().unwrap_or_default();
	let unchanged = FormatPrefs {
		currency_code: data.format.currency_code.clone(),
		..format.clone()
	} == data.format;
	if unset(&format) == unset(&data.format) && unchanged {
		return Ok(Vec::new());
	}
	Ok(vec![Row::Format(format)])
}

/// Actual's `numberFormat` values (`loot-core/src/shared/util.ts`).
const NUMBER_FORMATS: [&str; 5] = [
	"comma-dot",
	"dot-comma",
	"space-comma",
	"apostrophe-dot",
	"comma-dot-in",
];

/// One preference of the format, changed on its own (CLS-12.24). Nothing is
/// written when the preference already holds exactly that text.
fn change_format(
	data: &BudgetData,
	change: impl FnOnce(&mut FormatPrefs),
) -> Result<Vec<Row>, CoreError> {
	let mut format = data.format.clone();
	change(&mut format);
	if format == data.format {
		return Ok(Vec::new());
	}
	Ok(vec![Row::Format(format)])
}

/// `numberFormat`, one of Actual's five values; any other text is `Invalid`.
pub fn set_number_format(data: &BudgetData, value: &str) -> Result<Vec<Row>, CoreError> {
	if !NUMBER_FORMATS.contains(&value) {
		return Err(CoreError::Invalid(format!(
			"{value} isn't one of the number formats Veritas lists."
		)));
	}
	change_format(data, |format| format.number_format = Some(value.to_owned()))
}

/// `hideFraction`, written as the text `true` or `false` whichever it is.
pub fn set_hide_fraction(data: &BudgetData, hidden: bool) -> Result<Vec<Row>, CoreError> {
	change_format(data, |format| {
		format.hide_fraction = hidden;
		format.hide_fraction_pref = Some(hidden.to_string());
	})
}

/// `currencySymbolPosition`, `before` or `after`; any other text is `Invalid`.
pub fn set_symbol_position(data: &BudgetData, value: &str) -> Result<Vec<Row>, CoreError> {
	if !matches!(value, "before" | "after") {
		return Err(CoreError::Invalid(format!(
			"{value} isn't a symbol position. Choose before or after."
		)));
	}
	change_format(data, |format| {
		format.symbol_position = Some(value.to_owned())
	})
}

/// `currencySpaceBetweenAmountAndSymbol`, written as `true` or `false`.
pub fn set_symbol_space(data: &BudgetData, space: bool) -> Result<Vec<Row>, CoreError> {
	change_format(data, |format| format.symbol_space = Some(space.to_string()))
}

/// Unicode's mandatory breaks (UAX #14 BK, CR, LF, NL): LF, VT, FF, CR, NEL,
/// LINE SEPARATOR and PARAGRAPH SEPARATOR.
fn is_line_break(c: char) -> bool {
	matches!(
		c,
		'\n' | '\u{b}' | '\u{c}' | '\r' | '\u{85}' | '\u{2028}' | '\u{2029}'
	)
}

#[cfg(test)]
mod tests {
	use veritas_domain::BudgetType;

	use super::*;

	fn set(name: &str) -> Result<Vec<Row>, CoreError> {
		set_entity_name(&BudgetData::empty(BudgetType::Envelope), name)
	}

	fn chosen(data: &BudgetData, code: &str) -> FormatPrefs {
		match set_currency(data, code).unwrap().as_slice() {
			[Row::Format(format)] => format.clone(),
			other => panic!("expected one format row, got {other:?}"),
		}
	}

	#[test]
	fn cls_12_23_a_code_writes_the_pickers_five_preferences() {
		let data = BudgetData::empty(BudgetType::Envelope);
		assert_eq!(
			chosen(&data, "EUR"),
			FormatPrefs {
				number_format: Some("dot-comma".to_owned()),
				hide_fraction: false,
				hide_fraction_pref: Some("false".to_owned()),
				currency_code: Some("EUR".to_owned()),
				symbol_position: Some("after".to_owned()),
				symbol_space: Some("true".to_owned()),
			}
		);
		let yen = chosen(&data, "JPY");
		assert!(yen.hide_fraction);
		assert_eq!(yen.hide_fraction_pref.as_deref(), Some("true"));
		assert_eq!(chosen(&data, "CHF").symbol_space.as_deref(), Some("true"));
	}

	#[test]
	fn cls_12_23_none_writes_the_code_alone() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.format = chosen(&data, "JPY");
		let none = chosen(&data, "");
		assert_eq!(none.currency_code.as_deref(), Some(""));
		assert!(none.hide_fraction, "hideFraction stays, as in Actual");
		assert_eq!(none.hide_fraction_pref.as_deref(), Some("true"));
		assert_eq!(none.number_format, data.format.number_format);
	}

	#[test]
	fn cls_12_23_the_own_code_is_a_change_when_the_format_was_customised() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.format = chosen(&data, "USD");
		data.format.symbol_position = Some("after".to_owned());
		let rewritten = chosen(&data, "USD");
		assert_eq!(rewritten.symbol_position.as_deref(), Some("before"));
		data.format.symbol_position = Some("before".to_owned());
		data.format.hide_fraction_pref = None;
		assert_eq!(
			chosen(&data, "USD").hide_fraction_pref.as_deref(),
			Some("false"),
			"Actual writes the row even for a 2-place currency"
		);
	}

	#[test]
	fn cls_12_23_the_budgets_own_code_and_an_unknown_one() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		assert_eq!(set_currency(&data, "").unwrap(), Vec::new(), "already none");
		data.format = chosen(&data, "USD");
		assert_eq!(set_currency(&data, "usd").unwrap(), Vec::new());
		assert!(matches!(
			set_currency(&data, "XXX"),
			Err(CoreError::Invalid(_))
		));
	}

	fn written(rows: Result<Vec<Row>, CoreError>) -> FormatPrefs {
		match rows.unwrap().as_slice() {
			[Row::Format(format)] => format.clone(),
			other => panic!("expected one format row, got {other:?}"),
		}
	}

	fn usd() -> BudgetData {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.format = chosen(&data, "USD");
		data
	}

	#[test]
	fn cls_12_24_each_control_writes_its_own_preference_and_no_other() {
		let data = usd();
		let before = data.format.clone();

		let format = written(set_number_format(&data, "dot-comma"));
		assert_eq!(format.number_format.as_deref(), Some("dot-comma"));
		assert_eq!(
			FormatPrefs {
				number_format: before.number_format.clone(),
				..format
			},
			before
		);

		let format = written(set_hide_fraction(&data, true));
		assert!(format.hide_fraction);
		assert_eq!(format.hide_fraction_pref.as_deref(), Some("true"));
		assert_eq!(
			FormatPrefs {
				hide_fraction: false,
				hide_fraction_pref: before.hide_fraction_pref.clone(),
				..format
			},
			before
		);

		let format = written(set_symbol_position(&data, "after"));
		assert_eq!(format.symbol_position.as_deref(), Some("after"));
		assert_eq!(
			FormatPrefs {
				symbol_position: before.symbol_position.clone(),
				..format
			},
			before
		);

		let format = written(set_symbol_space(&data, true));
		assert_eq!(format.symbol_space.as_deref(), Some("true"));
		assert_eq!(
			FormatPrefs {
				symbol_space: before.symbol_space.clone(),
				..format
			},
			before
		);
	}

	#[test]
	fn cls_12_24_the_currency_code_is_never_touched() {
		let data = usd();
		for rows in [
			set_number_format(&data, "space-comma"),
			set_hide_fraction(&data, true),
			set_symbol_position(&data, "after"),
			set_symbol_space(&data, true),
		] {
			assert_eq!(written(rows).currency_code.as_deref(), Some("USD"));
		}
		let none = BudgetData::empty(BudgetType::Envelope);
		assert_eq!(written(set_hide_fraction(&none, true)).currency_code, None);
	}

	#[test]
	fn cls_12_24_all_five_number_formats_are_accepted_and_nothing_else() {
		let data = usd();
		for value in ["dot-comma", "space-comma", "apostrophe-dot", "comma-dot-in"] {
			assert_eq!(
				written(set_number_format(&data, value))
					.number_format
					.as_deref(),
				Some(value)
			);
		}
		assert_eq!(
			set_number_format(&data, "comma-dot").unwrap(),
			Vec::new(),
			"USD already stores comma-dot"
		);
		for value in ["", "comma-dot ", "COMMA-DOT", "dot comma", "indian"] {
			assert!(
				matches!(set_number_format(&data, value), Err(CoreError::Invalid(_))),
				"{value:?}"
			);
		}
	}

	#[test]
	fn cls_12_24_only_before_and_after_are_symbol_positions() {
		let data = usd();
		assert!(set_symbol_position(&data, "after").is_ok());
		for value in ["", "Before", "left", "after "] {
			assert!(
				matches!(
					set_symbol_position(&data, value),
					Err(CoreError::Invalid(_))
				),
				"{value:?}"
			);
		}
	}

	#[test]
	fn cls_12_24_the_value_already_stored_is_no_change() {
		let mut data = usd();
		assert_eq!(set_number_format(&data, "comma-dot").unwrap(), Vec::new());
		assert_eq!(set_hide_fraction(&data, false).unwrap(), Vec::new());
		assert_eq!(set_symbol_position(&data, "before").unwrap(), Vec::new());
		assert_eq!(set_symbol_space(&data, false).unwrap(), Vec::new());

		data.format = written(set_symbol_space(&data, true));
		assert_eq!(set_symbol_space(&data, true).unwrap(), Vec::new());
		assert_eq!(set_symbol_space(&data, false).unwrap().len(), 1);
	}

	#[test]
	fn cls_12_24_an_absent_preference_is_not_the_text_it_reads_as() {
		let mut data = usd();
		data.format.hide_fraction_pref = None;
		data.format.symbol_position = None;
		data.format.symbol_space = None;
		data.format.number_format = None;
		assert_eq!(
			written(set_hide_fraction(&data, false))
				.hide_fraction_pref
				.as_deref(),
			Some("false")
		);
		assert_eq!(
			written(set_symbol_position(&data, "before"))
				.symbol_position
				.as_deref(),
			Some("before")
		);
		assert_eq!(
			written(set_symbol_space(&data, false))
				.symbol_space
				.as_deref(),
			Some("false")
		);
		assert_eq!(
			written(set_number_format(&data, "comma-dot"))
				.number_format
				.as_deref(),
			Some("comma-dot")
		);
	}

	#[test]
	fn cls_12_24_a_later_currency_choice_overwrites_them() {
		let mut data = usd();
		data.format = written(set_number_format(&data, "dot-comma"));
		data.format = written(set_symbol_position(&data, "after"));
		data.format = written(set_symbol_space(&data, true));
		data.format = written(set_hide_fraction(&data, true));
		assert_eq!(
			chosen(&data, "USD"),
			chosen(&BudgetData::empty(BudgetType::Envelope), "USD")
		);
	}

	#[test]
	fn cls_12_24_worked_example() {
		use veritas_domain::Money;
		use veritas_engine::currency_text;

		let stored = Money::from_minor(123_456);
		let mut data = usd();
		assert_eq!(currency_text(stored, &data.format), "$1,234.56");

		data.format = written(set_number_format(&data, "dot-comma"));
		assert_eq!(currency_text(stored, &data.format), "$1.234,56");

		data.format = written(set_number_format(&data, "comma-dot"));
		data.format = written(set_hide_fraction(&data, true));
		assert_eq!(currency_text(stored, &data.format), "$1,235");

		data.format = written(set_hide_fraction(&data, false));
		data.format = written(set_symbol_position(&data, "after"));
		data.format = written(set_symbol_space(&data, true));
		assert_eq!(currency_text(stored, &data.format), "1,234.56\u{202F}$");

		data.format = written(set_number_format(&data, "dot-comma"));
		data.format = written(set_hide_fraction(&data, true));
		assert_eq!(currency_text(stored, &data.format), "1.235\u{202F}$");

		data.format = usd().format;
		data.format = written(set_hide_fraction(&data, true));
		let shown = |minor| currency_text(Money::from_minor(minor), &data.format);
		assert_eq!(shown(123_450), "$1,235", "the tie goes up");
		assert_eq!(
			shown(-123_450),
			"\u{2212}$1,235",
			"and away from zero below it"
		);
		assert_eq!(shown(123_449), "$1,234");
		assert_eq!(shown(-20), "$0", "no minus on a zero");
	}

	#[test]
	fn cls_12_24_a_currency_with_no_places_shows_none_whether_hiding_is_on_or_off() {
		use veritas_domain::Money;
		use veritas_engine::currency_text;

		let stored = Money::from_minor(150_050);
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.format = chosen(&data, "JPY");
		assert!(data.format.hide_fraction);
		assert_eq!(currency_text(stored, &data.format), "\u{a5}1,501");
		data.format = written(set_hide_fraction(&data, false));
		assert_eq!(data.format.hide_fraction_pref.as_deref(), Some("false"));
		assert_eq!(currency_text(stored, &data.format), "\u{a5}1,501");
	}

	#[test]
	fn cls_12_24_yen_then_none_keeps_hiding_until_it_is_turned_off() {
		use veritas_domain::Money;
		use veritas_engine::currency_text;

		let stored = Money::from_minor(150_050);
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.format = chosen(&data, "JPY");
		data.format = chosen(&data, "");
		assert_eq!(currency_text(stored, &data.format), "1,501");
		data.format = written(set_hide_fraction(&data, false));
		assert_eq!(
			currency_text(stored, &data.format),
			"1,500.50",
			"None has 2 places, as Actual's table says"
		);
	}

	#[test]
	fn st_3_any_line_break_inside_the_name_is_invalid() {
		for name in [
			"Household\nLLC",
			"Household\rLLC",
			"Household\r\nLLC",
			"Household\u{b}LLC",
			"Household\u{c}LLC",
			"Household\u{85}LLC",
			"Household\u{2028}LLC",
			"Household\u{2029}LLC",
		] {
			assert!(matches!(set(name), Err(CoreError::Invalid(_))), "{name:?}");
		}
		assert!(
			set(" Household, LLC\n").is_ok(),
			"a trailing break is trimmed away"
		);
	}

	#[test]
	fn st_3_the_limit_is_100_unicode_scalar_values() {
		assert!(set(&"é".repeat(100)).is_ok(), "100 scalars, 200 bytes");
		assert!(matches!(set(&"é".repeat(101)), Err(CoreError::Invalid(_))));
		let decomposed = "e\u{301}";
		assert!(
			set(&decomposed.repeat(50)).is_ok(),
			"50 characters as seen, 100 scalars"
		);
		assert!(
			matches!(set(&decomposed.repeat(51)), Err(CoreError::Invalid(_))),
			"51 characters as seen, but 102 scalars"
		);
	}
}
