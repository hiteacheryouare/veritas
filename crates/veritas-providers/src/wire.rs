//! The wire format of `veritas.export/1`, written by hand over
//! `serde_json::Value` (D86 declined `schemars`). One trait describes how a
//! value is written and read back. A struct lists its fields once and gets
//! both directions, so the two can't drift, and a file with a field the type
//! doesn't have is refused.

use std::collections::BTreeMap;

use serde_json::{Map, Number, Value};
use veritas_domain::{
	AccountGroupId, AccountId, CancelToken, CardId, CategoryGroupId, CategoryId, CivilDate,
	CoreError, CustomReportId, DashboardPageId, GoalId, LoanPaymentPartId, Money, PayeeId,
	ProposalId, ReportCardId, RuleId, ScenarioEventId, ScenarioId, ScheduleId, TagId,
	TransactionId, UnpaidFigureId, ValuationId, WidgetId, YearMonth,
};

use crate::ImportError;
use crate::amount::parse_exact;

pub(crate) type Put = Result<Value, CoreError>;
pub(crate) type Get<T> = Result<T, ImportError>;

pub(crate) trait Wire: Sized {
	fn put(&self) -> Put;
	fn get(value: &Value, path: &str) -> Get<Self>;

	/// What a missing key means. Only `Option` has an answer.
	fn absent() -> Option<Self> {
		None
	}
}

pub(crate) fn bad(path: &str, expected: &str) -> ImportError {
	ImportError::Malformed(format!("{path} should be {expected}."))
}

pub(crate) fn object<'a>(value: &'a Value, path: &str) -> Get<&'a Map<String, Value>> {
	value.as_object().ok_or_else(|| bad(path, "an object"))
}

pub(crate) fn check_keys(object: &Map<String, Value>, known: &[&str], path: &str) -> Get<()> {
	match object.keys().find(|key| !known.contains(&key.as_str())) {
		Some(key) => Err(ImportError::Malformed(format!(
			"{path} has a field called {key:?}, which this version of Veritas doesn't know."
		))),
		None => Ok(()),
	}
}

pub(crate) fn field<T: Wire>(object: &Map<String, Value>, key: &str, path: &str) -> Get<T> {
	let here = format!("{path}.{key}");
	match object.get(key) {
		Some(value) => T::get(value, &here),
		None => T::absent().ok_or_else(|| ImportError::Malformed(format!("{here} is missing."))),
	}
}

pub(crate) fn text<'a>(value: &'a Value, path: &str) -> Get<&'a str> {
	value.as_str().ok_or_else(|| bad(path, "text"))
}

impl Wire for String {
	fn put(&self) -> Put {
		Ok(Value::String(self.clone()))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		text(value, path).map(str::to_owned)
	}
}

impl Wire for bool {
	fn put(&self) -> Put {
		Ok(Value::Bool(*self))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		value.as_bool().ok_or_else(|| bad(path, "true or false"))
	}
}

impl Wire for i64 {
	fn put(&self) -> Put {
		Ok(Value::Number(Number::from(*self)))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		value.as_i64().ok_or_else(|| bad(path, "a whole number"))
	}
}

macro_rules! small_int {
	($($ty:ty),*) => {$(
		impl Wire for $ty {
			fn put(&self) -> Put {
				Ok(Value::Number(Number::from(*self)))
			}

			fn get(value: &Value, path: &str) -> Get<Self> {
				value
					.as_i64()
					.and_then(|n| <$ty>::try_from(n).ok())
					.ok_or_else(|| bad(path, "a whole number in range"))
			}
		}
	)*};
}

small_int!(u8, u32, i32);

impl Wire for f64 {
	fn put(&self) -> Put {
		Number::from_f64(*self)
			.map(Value::Number)
			.ok_or_else(|| CoreError::Invalid("A number in the budget isn't finite.".to_owned()))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		value.as_f64().ok_or_else(|| bad(path, "a number"))
	}
}

impl Wire for Money {
	fn put(&self) -> Put {
		Ok(Value::String(self.to_string()))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		parse_exact(text(value, path)?)
			.map(Money::from_minor)
			.ok_or_else(|| bad(path, "an amount like \"-12.34\""))
	}
}

impl Wire for CivilDate {
	fn put(&self) -> Put {
		Ok(Value::String(self.to_string()))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		let raw = text(value, path)?;
		let parts: Vec<&str> = raw.split('-').collect();
		let ok = parts.len() == 3
			&& parts.first().is_some_and(|p| p.len() == 4)
			&& parts.get(1).is_some_and(|p| p.len() == 2)
			&& parts.get(2).is_some_and(|p| p.len() == 2)
			&& parts.iter().all(|p| p.bytes().all(|b| b.is_ascii_digit()));
		let parsed = ok
			.then(|| {
				let year = parts.first()?.parse().ok()?;
				let month = parts.get(1)?.parse().ok()?;
				let day = parts.get(2)?.parse().ok()?;
				CivilDate::new(year, month, day).ok()
			})
			.flatten();
		parsed.ok_or_else(|| bad(path, "a date like \"2026-03-14\""))
	}
}

impl Wire for YearMonth {
	fn put(&self) -> Put {
		Ok(Value::String(self.to_string()))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		YearMonth::parse(text(value, path)?).map_err(|_| bad(path, "a month like \"2026-03\""))
	}
}

macro_rules! wire_id {
	($($ty:ident),*) => {$(
		impl Wire for $ty {
			fn put(&self) -> Put {
				Ok(Value::String(self.as_str().to_owned()))
			}

			fn get(value: &Value, path: &str) -> Get<Self> {
				text(value, path).map($ty::new)
			}
		}
	)*};
}

wire_id!(
	AccountGroupId,
	AccountId,
	CardId,
	UnpaidFigureId,
	CategoryGroupId,
	CategoryId,
	CustomReportId,
	DashboardPageId,
	GoalId,
	LoanPaymentPartId,
	PayeeId,
	RuleId,
	ScenarioEventId,
	ScenarioId,
	ScheduleId,
	TagId,
	TransactionId,
	ValuationId,
	ReportCardId,
	ProposalId,
	WidgetId
);

impl<T: Wire> Wire for Option<T> {
	fn put(&self) -> Put {
		match self {
			Some(value) => value.put(),
			None => Ok(Value::Null),
		}
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		if value.is_null() {
			Ok(None)
		} else {
			T::get(value, path).map(Some)
		}
	}

	fn absent() -> Option<Self> {
		Some(None)
	}
}

impl<T: Wire> Wire for Vec<T> {
	fn put(&self) -> Put {
		self.iter()
			.map(Wire::put)
			.collect::<Result<Vec<_>, _>>()
			.map(Value::Array)
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		value
			.as_array()
			.ok_or_else(|| bad(path, "a list"))?
			.iter()
			.enumerate()
			.map(|(i, item)| T::get(item, &format!("{path}[{i}]")))
			.collect()
	}
}

/// Raw bytes, as standard base64 with padding, written by hand.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Bytes(pub Vec<u8>);

const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

pub(crate) fn base64_encode(bytes: &[u8]) -> String {
	let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
	for chunk in bytes.chunks(3) {
		let b = [
			chunk.first().copied().unwrap_or(0),
			chunk.get(1).copied().unwrap_or(0),
			chunk.get(2).copied().unwrap_or(0),
		];
		let n = (u32::from(b[0]) << 16) | (u32::from(b[1]) << 8) | u32::from(b[2]);
		let sextet = |shift: u32| char::from(ALPHABET[((n >> shift) & 63) as usize]);
		out.push(sextet(18));
		out.push(sextet(12));
		out.push(if chunk.len() > 1 { sextet(6) } else { '=' });
		out.push(if chunk.len() > 2 { sextet(0) } else { '=' });
	}
	out
}

pub(crate) fn base64_decode(text: &str) -> Option<Vec<u8>> {
	if !text.len().is_multiple_of(4) {
		return None;
	}
	let mut out = Vec::with_capacity(text.len() / 4 * 3);
	let bytes = text.as_bytes();
	for (index, chunk) in bytes.chunks(4).enumerate() {
		let last = (index + 1) * 4 == bytes.len();
		let padding = chunk.iter().rev().take_while(|b| **b == b'=').count();
		if padding > 2 || (padding > 0 && !last) {
			return None;
		}
		let mut n: u32 = 0;
		for (position, &byte) in chunk.iter().enumerate() {
			let sextet = if byte == b'=' && position >= 4 - padding {
				0
			} else {
				u32::try_from(ALPHABET.iter().position(|&a| a == byte)?).ok()?
			};
			n = (n << 6) | sextet;
		}
		out.push((n >> 16) as u8);
		if padding < 2 {
			out.push((n >> 8) as u8);
		}
		if padding < 1 {
			out.push(n as u8);
		}
	}
	Some(out)
}

impl Wire for Bytes {
	fn put(&self) -> Put {
		Ok(Value::String(base64_encode(&self.0)))
	}

	fn get(value: &Value, path: &str) -> Get<Self> {
		base64_decode(text(value, path)?)
			.map(Bytes)
			.ok_or_else(|| bad(path, "base64"))
	}
}

/// A list of rows each holding its map key under `key_name` next to the
/// value's own fields.
pub(crate) fn keyed_put<K: Wire, V: Wire>(
	map: &BTreeMap<K, V>,
	key_name: &str,
	cancel: &CancelToken,
) -> Put {
	let mut rows = Vec::with_capacity(map.len());
	for (k, v) in map {
		cancel.advance(1)?;
		let mut row = Map::new();
		row.insert(key_name.to_owned(), k.put()?);
		match v.put()? {
			Value::Object(rest) => row.extend(rest),
			other => {
				row.insert("value".to_owned(), other);
			}
		}
		rows.push(Value::Object(row));
	}
	Ok(Value::Array(rows))
}

pub(crate) fn keyed_get<K: Wire + Ord + Clone, V: Wire>(
	value: &Value,
	key_name: &str,
	path: &str,
) -> Get<BTreeMap<K, V>> {
	let rows = value.as_array().ok_or_else(|| bad(path, "a list"))?;
	let mut map = BTreeMap::new();
	for (i, row) in rows.iter().enumerate() {
		let here = format!("{path}[{i}]");
		let object = object(row, &here)?;
		let key: K = field(object, key_name, &here)?;
		let mut rest = object.clone();
		rest.remove(key_name);
		let value = V::get(&Value::Object(rest), &here)?;
		if map.insert(key.clone(), value).is_some() {
			return Err(ImportError::Malformed(format!(
				"{here} repeats an earlier row."
			)));
		}
	}
	Ok(map)
}

/// A list of rows that carry their own key.
pub(crate) fn values_put<'a, V: Wire + 'a>(
	values: impl Iterator<Item = &'a V>,
	cancel: &CancelToken,
) -> Put {
	values
		.map(|value| {
			cancel.advance(1)?;
			value.put()
		})
		.collect::<Result<Vec<_>, _>>()
		.map(Value::Array)
}

pub(crate) fn values_get<K: Ord + Clone, V: Wire>(
	value: &Value,
	key: impl Fn(&V) -> K,
	path: &str,
) -> Get<BTreeMap<K, V>> {
	let rows = value.as_array().ok_or_else(|| bad(path, "a list"))?;
	let mut map = BTreeMap::new();
	for (i, row) in rows.iter().enumerate() {
		let here = format!("{path}[{i}]");
		let parsed = V::get(row, &here)?;
		if map.insert(key(&parsed), parsed).is_some() {
			return Err(ImportError::Malformed(format!(
				"{here} repeats an earlier row."
			)));
		}
	}
	Ok(map)
}

/// Lists a struct's fields once for both directions. Every field is written
/// under its own name, and a file with any other key is refused.
macro_rules! wire_struct {
	($ty:ty { $($field:ident),* $(,)? }) => {
		impl $crate::wire::Wire for $ty {
			fn put(&self) -> $crate::wire::Put {
				let mut object = serde_json::Map::new();
				$(object.insert(stringify!($field).to_owned(), $crate::wire::Wire::put(&self.$field)?);)*
				Ok(serde_json::Value::Object(object))
			}

			fn get(value: &serde_json::Value, path: &str) -> $crate::wire::Get<Self> {
				let object = $crate::wire::object(value, path)?;
				$crate::wire::check_keys(object, &[$(stringify!($field)),*], path)?;
				Ok(Self { $($field: $crate::wire::field(object, stringify!($field), path)?),* })
			}
		}
	};
}

/// A unit-variant enum written as the listed strings.
macro_rules! wire_enum {
	($ty:ty { $($variant:path => $name:literal),* $(,)? }) => {
		impl $crate::wire::Wire for $ty {
			fn put(&self) -> $crate::wire::Put {
				Ok(serde_json::Value::String(match self {
					$($variant => $name,)*
				}.to_owned()))
			}

			fn get(value: &serde_json::Value, path: &str) -> $crate::wire::Get<Self> {
				match $crate::wire::text(value, path)? {
					$($name => Ok($variant),)*
					_ => Err($crate::wire::bad(path, concat!("one of ", $(stringify!($name), " "),*))),
				}
			}
		}
	};
}

pub(crate) use {wire_enum, wire_struct};
