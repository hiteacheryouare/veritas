//! docs/schemas/proposal-1.schema.json and the Rust types say the same thing.
//! Every fixture is checked by both. Then every key of the fixture that uses
//! every op and every optional field is removed in turn, and a made-up key
//! added beside it: the schema and the parser must agree each time on whether
//! the proposal is still good. The validator reads only the keywords the
//! schema uses, so a keyword it doesn't know fails the test.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use std::path::{Path, PathBuf};

use regex::Regex;
use serde_json::{Map, Value};
use veritas_bridge::proposal::{self, Refusal};

const SCHEMA: &str = include_str!("../../../docs/schemas/proposal-1.schema.json");

fn fixtures(kind: &str) -> Vec<(PathBuf, String)> {
	let dir = Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic/proposals")
		.join(kind);
	let mut files: Vec<(PathBuf, String)> = std::fs::read_dir(&dir)
		.unwrap()
		.map(|entry| entry.unwrap().path())
		.filter(|path| path.extension().is_some_and(|ext| ext == "json"))
		.map(|path| {
			let text = std::fs::read_to_string(&path).unwrap();
			(path, text)
		})
		.collect();
	files.sort();
	assert!(!files.is_empty(), "no fixtures in {}", dir.display());
	files
}

struct Validator {
	root: Value,
}

impl Validator {
	fn new() -> Self {
		Validator {
			root: serde_json::from_str(SCHEMA).unwrap(),
		}
	}

	fn valid(&self, value: &Value) -> Result<(), String> {
		self.check(&self.root, value, "$")
	}

	fn check(&self, schema: &Value, value: &Value, path: &str) -> Result<(), String> {
		let schema = schema
			.as_object()
			.ok_or_else(|| format!("{path}: the schema isn't an object"))?;
		for (keyword, rule) in schema {
			match keyword.as_str() {
				"$schema" | "$id" | "title" | "description" | "$defs" => {}
				"$ref" => {
					let name = rule
						.as_str()
						.and_then(|r| r.strip_prefix("#/$defs/"))
						.unwrap();
					let target = self.root["$defs"]
						.get(name)
						.ok_or_else(|| format!("$ref {name} has no definition"))?;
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
					if !rule.as_array().unwrap().contains(value) {
						return Err(format!("{path}: {value} is not one of {rule}"));
					}
				}
				"pattern" => {
					if let Some(text) = value.as_str() {
						let pattern = Regex::new(rule.as_str().unwrap()).unwrap();
						if !pattern.is_match(text) {
							return Err(format!("{path}: {text:?} doesn't match {rule}"));
						}
					}
				}
				"minLength" => {
					if let Some(text) = value.as_str()
						&& (text.chars().count() as u64) < rule.as_u64().unwrap()
					{
						return Err(format!("{path}: too short"));
					}
				}
				"minItems" | "maxItems" => {
					if let Some(items) = value.as_array() {
						let bound = rule.as_u64().unwrap() as usize;
						let ok = if keyword == "minItems" {
							items.len() >= bound
						} else {
							items.len() <= bound
						};
						if !ok {
							return Err(format!(
								"{path}: {} items breaks {keyword} {bound}",
								items.len()
							));
						}
					}
				}
				"oneOf" => {
					let passing = rule
						.as_array()
						.unwrap()
						.iter()
						.filter(|option| self.check(option, value, path).is_ok())
						.count();
					if passing != 1 {
						return Err(format!("{path}: {passing} of the oneOf options match"));
					}
				}
				"anyOf" => {
					if !rule
						.as_array()
						.unwrap()
						.iter()
						.any(|option| self.check(option, value, path).is_ok())
					{
						return Err(format!("{path}: no anyOf option matches"));
					}
				}
				"properties" | "required" | "additionalProperties" => {
					self.object_rules(schema, value, path)?;
				}
				"items" => {
					if let Some(items) = value.as_array() {
						for (at, item) in items.iter().enumerate() {
							self.check(rule, item, &format!("{path}[{at}]"))?;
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
		schema: &Map<String, Value>,
		value: &Value,
		path: &str,
	) -> Result<(), String> {
		let Some(object) = value.as_object() else {
			return Ok(());
		};
		let empty = Map::new();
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
		"integer" => value.is_i64() || value.is_u64(),
		_ => false,
	}
}

/// The parser's verdict: read, with every change approvable as far as the
/// format goes.
fn parser_accepts(value: &Value) -> Result<(), String> {
	let read = proposal::parse_json(&value.to_string()).map_err(|refusal| refusal.message())?;
	for change in &read.changes {
		if let Err(problem) = &change.body {
			return Err(format!("{}: {}", change.id, problem.ai_message(&change.op)));
		}
	}
	Ok(())
}

#[test]
fn valid_fixtures_pass_both() {
	let validator = Validator::new();
	for (path, text) in fixtures("valid") {
		let value: Value = serde_json::from_str(&text).unwrap();
		validator
			.valid(&value)
			.unwrap_or_else(|error| panic!("{}: schema: {error}", path.display()));
		parser_accepts(&value)
			.unwrap_or_else(|error| panic!("{}: parser: {error}", path.display()));
	}
}

#[test]
fn problem_fixtures_fail_the_schema_and_mark_a_change() {
	let validator = Validator::new();
	for (path, text) in fixtures("problems") {
		let value: Value = serde_json::from_str(&text).unwrap();
		assert!(
			validator.valid(&value).is_err(),
			"{}: schema passed",
			path.display()
		);
		let read = proposal::parse_json(&text)
			.unwrap_or_else(|refusal| panic!("{}: refused: {refusal:?}", path.display()));
		assert!(
			read.changes.iter().any(|change| change.body.is_err()),
			"{}: no change was marked",
			path.display()
		);
	}
}

#[test]
fn refused_fixtures_fail_both() {
	let validator = Validator::new();
	for (path, text) in fixtures("refused") {
		let value: Value = serde_json::from_str(&text).unwrap();
		// JSON Schema can't say that ids are unique across array items; the
		// schema's description says Veritas checks it.
		if !path.ends_with("duplicate-ids.json") {
			assert!(
				validator.valid(&value).is_err(),
				"{}: schema passed",
				path.display()
			);
		}
		let refused = proposal::parse_json(&text);
		assert!(refused.is_err(), "{}: the parser read it", path.display());
	}
}

#[test]
fn a_newer_version_is_refused_as_newer_even_with_fields_this_build_lacks() {
	let text = fixtures("refused")
		.into_iter()
		.find(|(path, _)| path.ends_with("newer-version.json"))
		.unwrap()
		.1;
	assert_eq!(proposal::parse_json(&text), Err(Refusal::NewerVersion(2)));
}

/// Every path to an object in `value`, as a list of keys and indexes.
fn objects(value: &Value, at: Vec<Step>, out: &mut Vec<Vec<Step>>) {
	match value {
		Value::Object(map) => {
			out.push(at.clone());
			for (key, member) in map {
				let mut next = at.clone();
				next.push(Step::Key(key.clone()));
				objects(member, next, out);
			}
		}
		Value::Array(items) => {
			for (index, item) in items.iter().enumerate() {
				let mut next = at.clone();
				next.push(Step::Index(index));
				objects(item, next, out);
			}
		}
		_ => {}
	}
}

#[derive(Clone, Debug)]
enum Step {
	Key(String),
	Index(usize),
}

fn at<'a>(value: &'a mut Value, path: &[Step]) -> &'a mut Value {
	path.iter().fold(value, |value, step| match step {
		Step::Key(key) => value.get_mut(key).unwrap(),
		Step::Index(index) => value.get_mut(*index).unwrap(),
	})
}

#[test]
fn schema_and_types_agree_on_every_key_of_every_op() {
	let validator = Validator::new();
	let (_, text) = fixtures("valid")
		.into_iter()
		.find(|(path, _)| path.ends_with("everything.json"))
		.unwrap();
	let everything: Value = serde_json::from_str(&text).unwrap();
	let mut paths = Vec::new();
	objects(&everything, Vec::new(), &mut paths);
	let mut checked = 0;
	for path in paths {
		let keys: Vec<String> = at(&mut everything.clone(), &path)
			.as_object()
			.unwrap()
			.keys()
			.cloned()
			.collect();
		let mut extra = everything.clone();
		at(&mut extra, &path)
			.as_object_mut()
			.unwrap()
			.insert("madeUpKey".to_owned(), Value::Bool(true));
		assert!(
			validator.valid(&extra).is_err(),
			"schema took an unknown key at {path:?}"
		);
		assert!(
			parser_accepts(&extra).is_err(),
			"parser took an unknown key at {path:?}"
		);
		for key in keys {
			let mut without = everything.clone();
			at(&mut without, &path)
				.as_object_mut()
				.unwrap()
				.remove(&key);
			let schema = validator.valid(&without).is_ok();
			let parser = parser_accepts(&without).is_ok();
			assert_eq!(
				schema, parser,
				"removing {key} at {path:?}: schema says {schema}, parser says {parser}"
			);
			checked += 1;
		}
	}
	assert!(checked > 80, "only {checked} keys were checked");
}

#[test]
fn the_schema_covers_exactly_the_ops_the_parser_knows() {
	let schema: Value = serde_json::from_str(SCHEMA).unwrap();
	let ops: Vec<String> = schema["properties"]["changes"]["items"]["oneOf"]
		.as_array()
		.unwrap()
		.iter()
		.map(|option| {
			let name = option["$ref"]
				.as_str()
				.unwrap()
				.trim_start_matches("#/$defs/");
			schema["$defs"][name]["properties"]["op"]["const"]
				.as_str()
				.unwrap()
				.to_owned()
		})
		.collect();
	assert_eq!(
		ops,
		[
			"budget.set",
			"budget.move",
			"goal.create",
			"goal.update",
			"rule.create",
			"transaction.categorize"
		]
	);
	let (_, text) = fixtures("valid")
		.into_iter()
		.find(|(path, _)| path.ends_with("everything.json"))
		.unwrap();
	let read = proposal::parse_json(&text).unwrap();
	for op in &ops {
		assert!(
			read.changes
				.iter()
				.any(|change| &change.op == op && change.body.is_ok()),
			"everything.json has no {op}"
		);
	}
}
