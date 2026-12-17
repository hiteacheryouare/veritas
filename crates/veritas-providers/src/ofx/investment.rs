//! VAL-10.1 and VAL-10.2: an OFX investment statement's value, for the
//! account's "Value on {date}" review. Positions and cash are added at the
//! file's own precision and rounded once to cents, half away from zero.

use veritas_domain::{CivilDate, Money};

use super::civil_date;
use super::tree;
use crate::ImportError;
use crate::text::decode;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatementValue {
	/// DTASOF of the balances, else DTEND. `None` when the file has neither:
	/// the user types one.
	pub date: Option<CivilDate>,
	pub value: Money,
	pub currency: Option<String>,
}

const MAX_PLACES: u32 = 12;

/// `budget_currency` is the budget's code, when it has one.
pub fn investment_value(
	bytes: &[u8],
	budget_currency: Option<&str>,
) -> Result<StatementValue, ImportError> {
	let decoded = decode(bytes)?;
	let root = tree::parse(&decoded.text)?;
	let ofx = root.child("OFX").ok_or(ImportError::Unrecognized {
		expected: "an OFX or QFX file",
	})?;
	let mut statements = Vec::new();
	let mut stack = vec![ofx];
	while let Some(node) = stack.pop() {
		if node.name == "INVSTMTRS" {
			statements.push(node);
		} else {
			stack.extend(node.children.iter());
		}
	}
	let statement = match statements.as_slice() {
		[one] => *one,
		[] => {
			return Err(ImportError::Unsupported(
				"This file has no investment statement in it.".to_owned(),
			));
		}
		_ => {
			return Err(ImportError::Unsupported(
				"This file holds more than one investment statement. Export one account at a time."
					.to_owned(),
			));
		}
	};
	let currency = statement.value("CURDEF").map(str::to_ascii_uppercase);
	let mut total = Exact::ZERO;
	if let Some(list) = statement.child("INVPOSLIST") {
		for holding in &list.children {
			let Some(position) = holding.child("INVPOS") else {
				continue;
			};
			if let Some(code) = position
				.child("CURRENCY")
				.and_then(|c| c.value("CURSYM"))
				.map(str::to_ascii_uppercase)
				&& currency
					.as_deref()
					.is_some_and(|statement| statement != code)
			{
				return Err(refused_currency(&code, currency.as_deref()));
			}
			let value = position.value("MKTVAL").ok_or_else(|| {
				ImportError::Malformed("A position has no market value.".to_owned())
			})?;
			total = total.add(Exact::parse(value)?)?;
		}
	}
	let balance = statement.child("INVBAL");
	if let Some(cash) = balance.and_then(|b| b.value("AVAILCASH")) {
		total = total.add(Exact::parse(cash)?)?;
	}
	if let (Some(budget), Some(code)) = (budget_currency, currency.as_deref())
		&& !budget.eq_ignore_ascii_case(code)
	{
		return Err(refused_currency(code, Some(budget)));
	}
	let as_of = statement.value("DTASOF").and_then(civil_date);
	let end = statement
		.child("INVTRANLIST")
		.and_then(|list| list.value("DTEND"))
		.and_then(civil_date);
	Ok(StatementValue {
		date: as_of.or(end),
		value: total.cents()?,
		currency,
	})
}

fn refused_currency(code: &str, budget: Option<&str>) -> ImportError {
	ImportError::Unsupported(match budget {
		Some(budget) => format!(
			"This statement is in {code}. The budget is in {}. Nothing was imported.",
			budget.to_ascii_uppercase()
		),
		None => format!("This statement has a position in {code}. Nothing was imported."),
	})
}

/// A decimal held as an integer count of `10^-places`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Exact {
	units: i128,
	places: u32,
}

impl Exact {
	const ZERO: Exact = Exact {
		units: 0,
		places: 0,
	};

	fn parse(text: &str) -> Result<Exact, ImportError> {
		let unreadable = || ImportError::Malformed(format!("{text} isn't an amount."));
		let trimmed = text.trim();
		let (negative, digits) = match trimmed.strip_prefix('-') {
			Some(rest) => (true, rest),
			None => (false, trimmed.strip_prefix('+').unwrap_or(trimmed)),
		};
		let (whole, fraction) = digits.split_once('.').unwrap_or((digits, ""));
		if whole.is_empty() && fraction.is_empty()
			|| !whole
				.chars()
				.chain(fraction.chars())
				.all(|c| c.is_ascii_digit())
		{
			return Err(unreadable());
		}
		let places = u32::try_from(fraction.len()).map_err(|_| unreadable())?;
		if places > MAX_PLACES {
			return Err(unreadable());
		}
		let units: i128 = format!("{whole}{fraction}")
			.parse()
			.map_err(|_| unreadable())?;
		Ok(Exact {
			units: if negative { -units } else { units },
			places,
		})
	}

	fn rescaled(self, places: u32) -> Result<i128, ImportError> {
		10i128
			.checked_pow(places - self.places)
			.and_then(|factor| self.units.checked_mul(factor))
			.ok_or_else(too_large)
	}

	fn add(self, other: Exact) -> Result<Exact, ImportError> {
		let places = self.places.max(other.places);
		let units = self
			.rescaled(places)?
			.checked_add(other.rescaled(places)?)
			.ok_or_else(too_large)?;
		Ok(Exact { units, places })
	}

	fn cents(self) -> Result<Money, ImportError> {
		let cents = if self.places <= 2 {
			self.rescaled(2)?
		} else {
			let divisor = 10i128.pow(self.places - 2);
			let (quotient, remainder) = (self.units / divisor, self.units % divisor);
			if remainder.abs() * 2 >= divisor {
				quotient + self.units.signum()
			} else {
				quotient
			}
		};
		i64::try_from(cents)
			.map(Money::from_minor)
			.map_err(|_| too_large())
	}
}

fn too_large() -> ImportError {
	ImportError::Malformed("The statement's value is too large.".to_owned())
}

#[cfg(test)]
mod tests {
	use super::*;

	fn statement(
		positions: &[&str],
		cash: Option<&str>,
		as_of: Option<&str>,
		end: Option<&str>,
	) -> String {
		let positions: String = positions
			.iter()
			.map(|value| {
				format!("<POSSTOCK><INVPOS><SECID><UNIQUEID>1<UNIQUEIDTYPE>CUSIP</SECID><HELDINACCT>CASH<POSTYPE>LONG<UNITS>1<UNITPRICE>{value}<MKTVAL>{value}<DTPRICEASOF>20270130</INVPOS></POSSTOCK>")
			})
			.collect();
		format!(
			"OFXHEADER:100\nDATA:OFXSGML\n\n<OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><INVSTMTRS>{}<CURDEF>USD<INVACCTFROM><BROKERID>b<ACCTID>1</INVACCTFROM>{}<INVPOSLIST>{positions}</INVPOSLIST>{}</INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1></OFX>",
			as_of.map(|d| format!("<DTASOF>{d}")).unwrap_or_default(),
			end.map(|d| format!("<INVTRANLIST><DTSTART>20270101<DTEND>{d}</INVTRANLIST>"))
				.unwrap_or_default(),
			cash.map(|c| format!(
				"<INVBAL><AVAILCASH>{c}<MARGINBALANCE>9999<SHORTBALANCE>0</INVBAL>"
			))
			.unwrap_or_default(),
		)
	}

	fn read(text: &str) -> Result<StatementValue, ImportError> {
		investment_value(text.as_bytes(), Some("USD"))
	}

	#[test]
	fn positions_and_cash_are_summed_exactly_then_rounded_once() {
		let found = read(&statement(
			&["1234.5678"],
			Some("100.0050"),
			Some("20270131"),
			None,
		))
		.unwrap();
		assert_eq!(found.value, Money::from_minor(133_457));
		let small = read(&statement(
			&["0.004", "0.004", "0.004"],
			None,
			Some("20270131"),
			None,
		))
		.unwrap();
		assert_eq!(small.value, Money::from_minor(1));
	}

	#[test]
	fn margin_is_not_cash_and_a_short_counts_against_the_total() {
		let found = read(&statement(
			&["300.00", "-500.00"],
			None,
			Some("20270131"),
			None,
		))
		.unwrap();
		assert_eq!(found.value, Money::from_minor(-20_000));
		let cash = read(&statement(&[], Some("12.34"), Some("20270131"), None)).unwrap();
		assert_eq!(cash.value, Money::from_minor(1234));
	}

	#[test]
	fn the_balances_as_of_date_wins_over_the_list_end() {
		let found = read(&statement(
			&["1.00"],
			None,
			Some("20270131"),
			Some("20270203"),
		))
		.unwrap();
		assert_eq!(found.date, Some(CivilDate::new(2027, 1, 31).unwrap()));
		let fallback = read(&statement(&["1.00"], None, None, Some("20270203"))).unwrap();
		assert_eq!(fallback.date, Some(CivilDate::new(2027, 2, 3).unwrap()));
	}

	#[test]
	fn another_currency_is_refused_and_nothing_is_read() {
		let error = investment_value(
			statement(&["1.00"], None, Some("20270131"), None).as_bytes(),
			Some("EUR"),
		)
		.unwrap_err();
		assert_eq!(
			error.to_string(),
			ImportError::Unsupported(
				"This statement is in USD. The budget is in EUR. Nothing was imported.".to_owned()
			)
			.to_string()
		);
	}

	#[test]
	fn a_bank_statement_is_not_an_investment_statement() {
		let bank = "<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD</STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>";
		assert!(matches!(read(bank), Err(ImportError::Unsupported(_))));
	}
}
