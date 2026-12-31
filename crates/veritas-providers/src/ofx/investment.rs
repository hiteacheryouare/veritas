//! VAL-10.1 and VAL-10.2: an OFX investment statement's value, for the
//! account's "Value on {date}" review. Positions and cash are added at the
//! file's own precision and rounded once to cents, half away from zero.

use veritas_domain::{CivilDate, Money};

use super::tree::{self, Node};
use super::{civil_date, transaction};
use crate::plan::{MAX_REJECTED_SAMPLE, RejectedRow, StagedValue};
use crate::text::decode;
use crate::{ImportError, StagedAccount, StagedAccountKind, StagedTransactions};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatementValue {
	/// DTASOF of the balances, else DTEND. `None` when the file has neither:
	/// the user types one.
	pub date: Option<CivilDate>,
	pub value: Money,
	pub currency: Option<String>,
	/// Positions of type SHORT subtracted from the value (VAL-10.8).
	pub shorts: usize,
}

const MAX_PLACES: u32 = 12;

/// VAL-10.5: the bank entries that move cash across the account's boundary.
/// Interest, dividends, fees and every security trade stay inside it.
const BOUNDARY_TYPES: [&str; 12] = [
	"DEP",
	"XFER",
	"DIRECTDEP",
	"DIRECTDEBIT",
	"CHECK",
	"PAYMENT",
	"ATM",
	"POS",
	"CASH",
	"REPEATPMT",
	"CREDIT",
	"DEBIT",
];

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
				"This file holds more than one investment statement, so export one account at a time."
					.to_owned(),
			));
		}
	};
	let read = holdings(statement)?;
	budget_currency_check(read.currency.as_deref(), budget_currency)?;
	let value = read.value.ok_or_else(|| {
		ImportError::Unsupported("This statement has no positions or balances in it.".to_owned())
	})?;
	Ok(StatementValue {
		date: read.date,
		value,
		currency: read.currency,
		shorts: read.shorts,
	})
}

/// VAL-10.2: a budget with a currency takes only a statement that says it is
/// in that currency. A budget with none takes the amounts as they are.
pub fn budget_currency_check(
	statement: Option<&str>,
	budget: Option<&str>,
) -> Result<(), ImportError> {
	let Some(budget) = budget else {
		return Ok(());
	};
	let budget = budget.to_ascii_uppercase();
	match statement {
		None => Err(ImportError::Unsupported(format!(
			"We didn't import this statement because it doesn't say its currency, so we can't tell whether it's in {budget} like the budget."
		))),
		Some(code) if !code.eq_ignore_ascii_case(&budget) => {
			Err(ImportError::Unsupported(format!(
				"We didn't import this statement because it's in {} and the budget is in {budget}.",
				code.to_ascii_uppercase()
			)))
		}
		Some(_) => Ok(()),
	}
}

struct Holdings {
	value: Option<Money>,
	currency: Option<String>,
	date: Option<CivilDate>,
	shorts: usize,
}

/// VAL-10.1: every position's market value plus AVAILCASH, at the file's
/// precision, rounded once. Margin and short balances are not added.
fn holdings(statement: &Node) -> Result<Holdings, ImportError> {
	let declared = statement.value("CURDEF").map(str::to_ascii_uppercase);
	let mut seen: Vec<String> = declared.iter().cloned().collect();
	let mut note = |code: String| -> Result<(), ImportError> {
		match seen.first() {
			Some(first) if *first != code => Err(ImportError::Unsupported(format!(
				"We didn't import this statement because it has amounts in more than one currency, {first} and {code}."
			))),
			Some(_) => Ok(()),
			None => {
				seen.push(code);
				Ok(())
			}
		}
	};
	let mut total = Exact::ZERO;
	let mut stated = false;
	let mut shorts = 0;
	if let Some(list) = statement.child("INVPOSLIST") {
		stated = true;
		for holding in &list.children {
			let Some(position) = holding.child("INVPOS") else {
				continue;
			};
			if let Some(code) = position
				.child("CURRENCY")
				.and_then(|c| c.value("CURSYM"))
				.map(str::to_ascii_uppercase)
			{
				note(code)?;
			}
			let value = position.value("MKTVAL").ok_or_else(|| {
				ImportError::Malformed("A position has no market value.".to_owned())
			})?;
			let mut value = Exact::parse(value)?;
			let short = position
				.value("POSTYPE")
				.is_some_and(|kind| kind.eq_ignore_ascii_case("SHORT"));
			if short {
				shorts += 1;
				if value.units > 0 {
					value.units = -value.units;
				}
			}
			total = total.add(value)?;
		}
	}
	if let Some(balance) = statement.child("INVBAL") {
		stated = true;
		if let Some(cash) = balance.value("AVAILCASH") {
			total = total.add(Exact::parse(cash)?)?;
		}
	}
	let as_of = statement.value("DTASOF").and_then(civil_date);
	let end = statement
		.child("INVTRANLIST")
		.and_then(|list| list.value("DTEND"))
		.and_then(civil_date);
	Ok(Holdings {
		value: if stated { Some(total.cents()?) } else { None },
		currency: declared.or_else(|| seen.into_iter().next()),
		date: as_of.or(end),
		shorts,
	})
}

fn label(statement: &Node) -> String {
	let tail = statement
		.child("INVACCTFROM")
		.and_then(|from| from.value("ACCTID"))
		.map(|id| {
			let chars: Vec<char> = id.chars().collect();
			let skip = chars.len().saturating_sub(4);
			chars.iter().skip(skip).collect::<String>()
		})
		.filter(|tail| !tail.is_empty());
	match tail {
		Some(tail) => format!("Investment …{tail}"),
		None => "Investment".to_owned(),
	}
}

/// Stages an investment statement for the D86 review: its cash legs as rows
/// (VAL-10.5) and its value (VAL-10.1).
pub(super) fn investment_statement(
	node: &Node,
	staged: &mut StagedTransactions,
	rejected: &mut Vec<RejectedRow>,
) -> Result<(), ImportError> {
	let read = holdings(node)?;
	let index = staged.accounts.len();
	let mut account = StagedAccount::new(label(node), StagedAccountKind::Investment);
	account.currency = read.currency;
	let list = node.child("INVTRANLIST");
	let mut value = StagedValue {
		date: read.date,
		value: read.value,
		start: list.and_then(|l| l.value("DTSTART")).and_then(civil_date),
		end: list.and_then(|l| l.value("DTEND")).and_then(civil_date),
		shorts: read.shorts,
		..StagedValue::default()
	};
	let entries = list
		.map(|list| {
			list.children
				.iter()
				.filter(|child| !child.children.is_empty())
		})
		.into_iter()
		.flatten();
	let mut number = 0;
	for entry in entries {
		let leg = (entry.name == "INVBANKTRAN")
			.then(|| entry.child("STMTTRN"))
			.flatten()
			.filter(|row| {
				row.value("TRNTYPE").is_some_and(|kind| {
					BOUNDARY_TYPES
						.iter()
						.any(|boundary| boundary.eq_ignore_ascii_case(kind))
				})
			});
		match (leg, entry.name.as_str()) {
			(Some(row), _) => {
				number += 1;
				match transaction(row, index) {
					Ok(transaction) => staged.transactions.push(transaction),
					Err(reason) => {
						account.unreadable += 1;
						if rejected.len() < MAX_REJECTED_SAMPLE {
							rejected.push(RejectedRow {
								account: index,
								position: format!("transaction {number}"),
								reason: reason.to_owned(),
							});
						}
					}
				}
			}
			(None, "TRANSFER") => value.securities_transfers += 1,
			(None, _) => value.inside += 1,
		}
	}
	account.value = Some(value);
	staged.accounts.push(account);
	Ok(())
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
		if digits.matches(['.', ',']).count() > 1 {
			return Err(unreadable());
		}
		let (whole, fraction) = digits.split_once(['.', ',']).unwrap_or((digits, ""));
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
				"We didn't import this statement because it's in USD and the budget is in EUR."
					.to_owned()
			)
			.to_string()
		);
	}

	#[test]
	fn a_bank_statement_is_not_an_investment_statement() {
		let bank = "<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD</STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>";
		assert!(matches!(read(bank), Err(ImportError::Unsupported(_))));
	}
	fn position(value: &str, kind: &str, currency: Option<&str>) -> String {
		format!(
			"<POSSTOCK><INVPOS><SECID><UNIQUEID>1<UNIQUEIDTYPE>CUSIP</SECID><HELDINACCT>CASH<POSTYPE>{kind}<UNITS>1<UNITPRICE>{value}<MKTVAL>{value}{}<DTPRICEASOF>20270130</INVPOS></POSSTOCK>",
			currency
				.map(|code| format!("<CURRENCY><CURRATE>1<CURSYM>{code}</CURRENCY>"))
				.unwrap_or_default()
		)
	}

	fn raw(curdef: Option<&str>, positions: &str, transactions: &str) -> String {
		format!(
			"OFXHEADER:100\nDATA:OFXSGML\n\n<OFX><INVSTMTMSGSRSV1><INVSTMTTRNRS><INVSTMTRS><DTASOF>20270131{}<INVACCTFROM><BROKERID>b<ACCTID>98765</INVACCTFROM><INVTRANLIST><DTSTART>20270101<DTEND>20270131{transactions}</INVTRANLIST><INVPOSLIST>{positions}</INVPOSLIST></INVSTMTRS></INVSTMTTRNRS></INVSTMTMSGSRSV1></OFX>",
			curdef.map(|c| format!("<CURDEF>{c}")).unwrap_or_default()
		)
	}

	fn bank(kind: &str, amount: &str, id: &str) -> String {
		format!(
			"<INVBANKTRAN><STMTTRN><TRNTYPE>{kind}<DTPOSTED>20270115<TRNAMT>{amount}<FITID>{id}<NAME>Move</STMTTRN><SUBACCTFUND>CASH</INVBANKTRAN>"
		)
	}

	#[test]
	fn a_short_position_with_a_positive_market_value_is_subtracted() {
		let positions = format!(
			"{}{}",
			position("1000.00", "LONG", None),
			position("300.00", "SHORT", None)
		);
		let found =
			investment_value(raw(Some("USD"), &positions, "").as_bytes(), Some("USD")).unwrap();
		assert_eq!(found.value, Money::from_minor(70_000));
		assert_eq!(found.shorts, 1);
		let given = position("-300.00", "SHORT", None);
		let negative = investment_value(raw(Some("USD"), &given, "").as_bytes(), None).unwrap();
		assert_eq!(negative.value, Money::from_minor(-30_000));
	}

	#[test]
	fn a_comma_is_a_decimal_mark_and_two_marks_are_refused() {
		let found = investment_value(
			raw(Some("EUR"), &position("1234,567", "LONG", None), "").as_bytes(),
			Some("EUR"),
		)
		.unwrap();
		assert_eq!(found.value, Money::from_minor(123_457));
		assert!(
			investment_value(
				raw(Some("EUR"), &position("1.234,56", "LONG", None), "").as_bytes(),
				Some("EUR"),
			)
			.is_err()
		);
	}

	#[test]
	fn a_statement_that_doesnt_say_its_currency_is_refused_by_a_budget_with_one() {
		let file = raw(None, &position("1.00", "LONG", None), "");
		assert_eq!(
			investment_value(file.as_bytes(), Some("usd"))
				.unwrap_err()
				.to_string(),
			ImportError::Unsupported(
				"We didn't import this statement because it doesn't say its currency, so we can't tell whether it's in USD like the budget."
					.to_owned()
			)
			.to_string()
		);
		assert!(investment_value(file.as_bytes(), None).is_ok());
	}

	#[test]
	fn amounts_in_two_currencies_are_refused_with_or_without_curdef() {
		let mixed = format!(
			"{}{}",
			position("1.00", "LONG", Some("USD")),
			position("1.00", "LONG", Some("CAD"))
		);
		let expected = ImportError::Unsupported(
			"We didn't import this statement because it has amounts in more than one currency, USD and CAD."
				.to_owned(),
		)
		.to_string();
		for curdef in [None, Some("USD")] {
			assert_eq!(
				investment_value(raw(curdef, &mixed, "").as_bytes(), None)
					.unwrap_err()
					.to_string(),
				expected
			);
		}
		let other = position("1.00", "LONG", Some("CAD"));
		assert_eq!(
			investment_value(raw(Some("USD"), &other, "").as_bytes(), None)
				.unwrap_err()
				.to_string(),
			expected
		);
	}

	#[test]
	fn only_cash_that_crosses_the_boundary_is_staged() {
		let transactions = format!(
			"{}{}{}{}<TRANSFER><INVTRAN><FITID>t1<DTTRADE>20270110</INVTRAN><SECID><UNIQUEID>1<UNIQUEIDTYPE>CUSIP</SECID><SUBACCTSEC>CASH<UNITS>5<TFERACTION>IN<POSTYPE>LONG</TRANSFER><REINVEST><INVTRAN><FITID>r1<DTTRADE>20270112</INVTRAN><TOTAL>-10.00</REINVEST>",
			bank("DEP", "500.00", "d1"),
			bank("DEBIT", "-200.00", "w1"),
			bank("DIV", "10.00", "v1"),
			bank("OTHER", "1.00", "o1")
		);
		let file = raw(Some("USD"), &position("1.00", "LONG", None), &transactions);
		let mut staged = StagedTransactions::default();
		let mut rejected = Vec::new();
		let root = tree::parse(&file).unwrap();
		let mut stack = vec![&root];
		while let Some(node) = stack.pop() {
			if node.name == "INVSTMTRS" {
				investment_statement(node, &mut staged, &mut rejected).unwrap();
			} else {
				stack.extend(node.children.iter());
			}
		}
		let amounts: Vec<i64> = staged
			.transactions
			.iter()
			.map(|row| row.amount.minor())
			.collect();
		assert_eq!(amounts, vec![50_000, -20_000]);
		let account = &staged.accounts[0];
		assert_eq!(account.kind, StagedAccountKind::Investment);
		assert_eq!(account.label, "Investment …8765");
		let value = account.value.as_ref().unwrap();
		assert_eq!(value.inside, 3);
		assert_eq!(value.securities_transfers, 1);
		assert_eq!(value.value, Some(Money::from_minor(100)));
		assert_eq!(value.start, Some(CivilDate::new(2027, 1, 1).unwrap()));
		assert_eq!(value.end, Some(CivilDate::new(2027, 1, 31).unwrap()));
	}
}
