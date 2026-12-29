//! docs/schemas/export-1.schema.json describes what `JsonExport` writes. The
//! validator here reads only the keywords that schema uses, so a keyword it
//! doesn't know fails the test instead of passing unchecked.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use serde_json::Value;
use support::{load_fixture, with_veritas_rows};
use veritas_domain::BudgetData;
use veritas_providers::{ExportOptions, ExportProvider, ExportScope, JsonExport};

const SCHEMA: &str = include_str!("../../../docs/schemas/export-1.schema.json");

struct Validator<'a> {
	root: &'a Value,
}

impl<'a> Validator<'a> {
	fn check(&self, schema: &'a Value, value: &Value, path: &str) -> Result<(), String> {
		let Some(schema) = schema.as_object() else {
			return Err(format!("{path}: the schema itself isn't an object"));
		};
		for (keyword, rule) in schema {
			match keyword.as_str() {
				"$schema" | "$id" | "title" | "description" | "$defs" => {}
				"$ref" => {
					let name = rule
						.as_str()
						.and_then(|r| r.strip_prefix("#/$defs/"))
						.ok_or_else(|| format!("{path}: unsupported $ref {rule}"))?;
					let target = self.root["$defs"]
						.get(name)
						.ok_or_else(|| format!("{path}: $ref {name} has no definition"))?;
					self.check(target, value, path)?;
				}
				"type" => {
					let names: Vec<&str> = match rule {
						Value::String(name) => vec![name.as_str()],
						Value::Array(names) => names.iter().filter_map(Value::as_str).collect(),
						_ => return Err(format!("{path}: unsupported type {rule}")),
					};
					if !names.iter().any(|name| has_type(value, name)) {
						return Err(format!("{path}: expected {rule}, found {value}"));
					}
				}
				"const" => {
					if value != rule {
						return Err(format!("{path}: expected {rule}, found {value}"));
					}
				}
				"enum" => {
					if !rule.as_array().is_some_and(|all| all.contains(value)) {
						return Err(format!("{path}: {value} is not one of {rule}"));
					}
				}
				"pattern" => {
					if let Some(text) = value.as_str() {
						let pattern = rule.as_str().ok_or("pattern isn't text")?;
						if !pattern_matches(pattern, text)? {
							return Err(format!("{path}: {text:?} doesn't match {pattern}"));
						}
					}
				}
				"minLength" => {
					if let Some(text) = value.as_str() {
						let least = rule.as_u64().ok_or("minLength isn't a number")?;
						if (text.chars().count() as u64) < least {
							return Err(format!("{path}: shorter than {least}"));
						}
					}
				}
				"oneOf" => {
					let options = rule.as_array().ok_or("oneOf isn't a list")?;
					let passing = options
						.iter()
						.filter(|option| self.check(option, value, path).is_ok())
						.count();
					if passing != 1 {
						return Err(format!(
							"{path}: {passing} of the oneOf options match {value}"
						));
					}
				}
				"properties" | "required" | "additionalProperties" => {
					self.object_rules(schema, value, path)?;
				}
				"minimum" | "maximum" => {
					let past = value
						.as_f64()
						.zip(rule.as_f64())
						.is_some_and(|(value, limit)| {
							if keyword == "minimum" {
								value < limit
							} else {
								value > limit
							}
						});
					if past {
						return Err(format!("{path}: {value} is past its {keyword}, {rule}"));
					}
				}
				"items" => {
					if let Some(items) = value.as_array() {
						for (i, item) in items.iter().enumerate() {
							self.check(rule, item, &format!("{path}[{i}]"))?;
						}
					}
				}
				other => return Err(format!("{path}: the validator doesn't know {other:?}")),
			}
		}
		Ok(())
	}

	fn object_rules(
		&self,
		schema: &'a serde_json::Map<String, Value>,
		value: &Value,
		path: &str,
	) -> Result<(), String> {
		let Some(object) = value.as_object() else {
			return Ok(());
		};
		let empty = serde_json::Map::new();
		let properties = schema
			.get("properties")
			.and_then(Value::as_object)
			.unwrap_or(&empty);
		for name in schema
			.get("required")
			.and_then(Value::as_array)
			.into_iter()
			.flatten()
			.filter_map(Value::as_str)
		{
			if !object.contains_key(name) {
				return Err(format!("{path}: {name} is missing"));
			}
		}
		for (name, member) in object {
			match properties.get(name) {
				Some(rule) => self.check(rule, member, &format!("{path}.{name}"))?,
				None if schema.get("additionalProperties") == Some(&Value::Bool(false)) => {
					return Err(format!("{path}: {name} isn't in the schema"));
				}
				None => {}
			}
		}
		Ok(())
	}
}

fn has_type(value: &Value, name: &str) -> bool {
	match name {
		"string" => value.is_string(),
		"boolean" => value.is_boolean(),
		"null" => value.is_null(),
		"array" => value.is_array(),
		"object" => value.is_object(),
		"number" => value.is_number(),
		"integer" => value.is_i64() || value.is_u64(),
		_ => false,
	}
}

/// Just what the schema's patterns use: literals, `[...]` classes with
/// ranges, `\.`, and `?`, `*`, `+`, `{n}` and `{n,m}` between `^` and `$`.
fn pattern_matches(pattern: &str, text: &str) -> Result<bool, String> {
	struct Piece {
		accepts: Vec<(char, char)>,
		least: usize,
		most: usize,
	}
	let chars: Vec<char> = pattern.chars().collect();
	if chars.first() != Some(&'^') || chars.last() != Some(&'$') {
		return Err(format!("pattern {pattern} isn't anchored"));
	}
	let body = &chars[1..chars.len() - 1];
	let mut pieces: Vec<Piece> = Vec::new();
	let mut i = 0;
	while i < body.len() {
		let accepts = match body[i] {
			'[' => {
				let end = body[i..]
					.iter()
					.position(|c| *c == ']')
					.ok_or("unclosed class")?
					+ i;
				let inside = &body[i + 1..end];
				let mut ranges = Vec::new();
				let mut k = 0;
				while k < inside.len() {
					if inside.get(k + 1) == Some(&'-') && k + 2 < inside.len() {
						ranges.push((inside[k], inside[k + 2]));
						k += 3;
					} else {
						ranges.push((inside[k], inside[k]));
						k += 1;
					}
				}
				i = end;
				ranges
			}
			'\\' => {
				i += 1;
				let escaped = *body.get(i).ok_or("dangling escape")?;
				vec![(escaped, escaped)]
			}
			c => vec![(c, c)],
		};
		i += 1;
		let (mut least, mut most) = (1, 1);
		match body.get(i) {
			Some('?') => (least, most, i) = (0, 1, i + 1),
			Some('*') => (least, most, i) = (0, usize::MAX, i + 1),
			Some('+') => (least, most, i) = (1, usize::MAX, i + 1),
			Some('{') => {
				let end = body[i..]
					.iter()
					.position(|c| *c == '}')
					.ok_or("unclosed {")?
					+ i;
				let count: String = body[i + 1..end].iter().collect();
				let (low, high) = count.split_once(',').unwrap_or((&count, &count));
				let low: usize = low.parse().map_err(|_| "bad count")?;
				let high: usize = high.parse().map_err(|_| "bad count")?;
				(least, most, i) = (low, high, end + 1);
			}
			_ => {}
		}
		pieces.push(Piece {
			accepts,
			least,
			most,
		});
	}
	fn run(pieces: &[Piece], text: &[char]) -> bool {
		let Some((piece, rest)) = pieces.split_first() else {
			return text.is_empty();
		};
		let fits = |c: &char| piece.accepts.iter().any(|(lo, hi)| lo <= c && c <= hi);
		let available = text.iter().take_while(|c| fits(c)).count().min(piece.most);
		(piece.least..=available)
			.rev()
			.any(|taken| run(rest, &text[taken..]))
	}
	Ok(run(&pieces, &text.chars().collect::<Vec<_>>()))
}

type Change = Box<dyn Fn(&mut Value)>;

fn schema() -> Value {
	serde_json::from_str(SCHEMA).expect("the schema file is JSON")
}

fn validate(document: &Value) -> Result<(), String> {
	let schema = schema();
	Validator { root: &schema }.check(&schema, document, "$")
}

fn exported(data: &BudgetData, origin: Option<Vec<u8>>) -> Value {
	let artifact = JsonExport
		.export(
			data,
			&ExportScope::default(),
			&ExportOptions {
				include_actual_origin: true,
				actual_origin: origin,
				..ExportOptions::default()
			},
		)
		.unwrap();
	serde_json::from_slice(&artifact.bytes).unwrap()
}

#[test]
fn the_pattern_matcher_reads_the_patterns_the_schema_uses() {
	assert!(pattern_matches(r"^-?[0-9]+\.[0-9]{2}$", "-12.34").unwrap());
	assert!(pattern_matches(r"^-?[0-9]+\.[0-9]{2}$", "0.05").unwrap());
	for no in ["12", "12.3", "12.345", "1,2.34", "--1.00", ".50", ""] {
		assert!(
			!pattern_matches(r"^-?[0-9]+\.[0-9]{2}$", no).unwrap(),
			"{no}"
		);
	}
	assert!(pattern_matches("^[A-Za-z0-9+/]*={0,2}$", "").unwrap());
	assert!(pattern_matches("^[A-Za-z0-9+/]*={0,2}$", "QUJD/+==").unwrap());
	assert!(!pattern_matches("^[A-Za-z0-9+/]*={0,2}$", "QUJD===").unwrap());
	assert!(!pattern_matches("^[0-9]{4}-[0-9]{2}$", "2026-1").unwrap());
	assert!(pattern_matches("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", "2026-01-05").unwrap());
}

#[test]
fn every_reference_in_the_schema_resolves() {
	fn walk(value: &Value, defs: &Value, found: &mut usize) {
		match value {
			Value::Object(map) => {
				if let Some(Value::String(target)) = map.get("$ref") {
					let name = target.strip_prefix("#/$defs/").expect("a local reference");
					assert!(defs.get(name).is_some(), "{target} has no definition");
					*found += 1;
				}
				map.values().for_each(|inner| walk(inner, defs, found));
			}
			Value::Array(items) => items.iter().for_each(|inner| walk(inner, defs, found)),
			_ => {}
		}
	}
	let schema = schema();
	let mut found = 0;
	walk(&schema, &schema["$defs"], &mut found);
	assert!(found > 50);
}

#[test]
fn every_fixture_export_matches_the_schema() {
	for name in ["small", "all-features", "perf-100k"] {
		let data = load_fixture(name);
		let data = if name == "all-features" {
			with_veritas_rows(data)
		} else {
			data
		};
		let origin = (name == "small").then(|| b"actual bytes".to_vec());
		let mut document = exported(&data, origin);
		if name == "perf-100k" {
			// Every row of a table has one shape, and checking all 100,000 takes minutes unoptimized.
			for table in document["budget"].as_object_mut().unwrap().values_mut() {
				if let Some(rows) = table.as_array_mut() {
					rows.truncate(500);
				}
			}
		}
		validate(&document).unwrap_or_else(|why| panic!("{name}: {why}"));
	}
	validate(&exported(
		&BudgetData::empty(veritas_domain::BudgetType::Tracking),
		None,
	))
	.unwrap();
}

#[test]
fn the_schema_rejects_what_the_importer_would() {
	let good = exported(&load_fixture("small"), None);
	let first_amount = |doc: &mut Value| doc["budget"]["transactions"][0]["amount"].take();
	let cases: Vec<(&str, Change)> = vec![
		(
			"amount as a number",
			Box::new(|d| d["budget"]["transactions"][0]["amount"] = Value::from(-7.49)),
		),
		(
			"amount with one place",
			Box::new(|d| d["budget"]["transactions"][0]["amount"] = Value::from("-7.4")),
		),
		(
			"a bad date",
			Box::new(|d| d["budget"]["transactions"][0]["date"] = Value::from("2026-1-4")),
		),
		(
			"a missing field",
			Box::new(|d| {
				d["budget"]["transactions"][0]
					.as_object_mut()
					.unwrap()
					.remove("cleared");
			}),
		),
		(
			"an unknown field",
			Box::new(|d| d["budget"]["transactions"][0]["surprise"] = Value::from(1)),
		),
		(
			"an unknown budget key",
			Box::new(|d| d["budget"]["surprise"] = Value::Array(vec![])),
		),
		(
			"a wrong budget type",
			Box::new(|d| d["budget"]["budget_type"] = Value::from("hybrid")),
		),
		(
			"another version",
			Box::new(|d| d["schema"] = Value::from("veritas.export/2")),
		),
		(
			"no origin key",
			Box::new(|d| {
				d.as_object_mut().unwrap().remove("actual_origin");
			}),
		),
		(
			"origin that isn't base64",
			Box::new(|d| d["actual_origin"] = Value::from("not base64!")),
		),
		(
			"a split with a bad role",
			Box::new(|d| {
				d["budget"]["transactions"][0]["split"]["role"] = Value::from("grandparent")
			}),
		),
		(
			"a null amount",
			Box::new(move |d| {
				first_amount(d);
			}),
		),
	];
	assert!(validate(&good).is_ok());
	for (what, change) in cases {
		let mut bad = good.clone();
		change(&mut bad);
		assert!(validate(&bad).is_err(), "the schema accepted {what}");
	}
}
