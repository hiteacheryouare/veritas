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
