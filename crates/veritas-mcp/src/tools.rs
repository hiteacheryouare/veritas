//! The tools, as plain functions over the bridge folder. Each answer is a
//! JSON object that starts with `asOf` and says when Veritas is closed.

use std::fs::{File, TryLockError};
use std::path::Path;

use serde_json::{Map, Value, json};
use veritas_bridge::view::{Filter, MAX_ROWS_PER_CALL, PRESENCE, Reader};

use crate::location::off_message;
use crate::propose;

pub const CLOSED_NOTE: &str = "Veritas is closed, so this may be out of date.";
const TEXT_CHARS: usize = 100;
const DEFAULT_ROWS: usize = 50;
const FIGURES: [&str; 6] = [
	"budget_month",
	"accounts",
	"goals",
	"bills",
	"net_profit",
	"transactions",
];

pub struct Tool {
	pub name: &'static str,
	pub description: &'static str,
	pub read_only: bool,
	pub input: Value,
}

fn no_input() -> Value {
	json!({ "type": "object", "properties": {}, "additionalProperties": false })
}

pub fn list() -> Vec<Tool> {
	vec![
		Tool {
			name: "budget_month",
			description: "The envelope budget for one month: To Budget, each group and envelope with budgeted, activity and available. The view holds the previous month and the current one.",
			read_only: true,
			input: json!({
				"type": "object",
				"properties": { "month": { "type": "string", "pattern": "^[0-9]{4}-[0-9]{2}$", "description": "YYYY-MM. Leave out for the current month." } },
				"additionalProperties": false
			}),
		},
		Tool {
			name: "accounts",
			description: "Every account with its type and balance, and the totals.",
			read_only: true,
			input: no_input(),
		},
		Tool {
			name: "goals",
			description: "Savings goals with their target, progress and pace.",
			read_only: true,
			input: no_input(),
		},
		Tool {
			name: "bills",
			description: "Missed and upcoming bills, paychecks and scheduled transactions. Each one's direction says whether money comes in or goes out, and filedAs says which of the three it is.",
			read_only: true,
			input: no_input(),
		},
		Tool {
			name: "net_profit",
			description: "Income, expenses, net profit, debt paydown and savings for up to six complete months and the current one.",
			read_only: true,
			input: no_input(),
		},
		Tool {
			name: "transactions",
			description: "Transactions in the view, newest first, at most 200 per call. Filter by account, category, date range and text in payee names and notes.",
			read_only: true,
			input: json!({
				"type": "object",
				"properties": {
					"accountId": { "type": "string" },
					"categoryId": { "type": "string" },
					"from": { "type": "string", "pattern": "^[0-9]{4}-[0-9]{2}-[0-9]{2}$" },
					"to": { "type": "string", "pattern": "^[0-9]{4}-[0-9]{2}-[0-9]{2}$" },
					"text": { "type": "string", "maxLength": TEXT_CHARS },
					"offset": { "type": "integer", "minimum": 0 },
					"limit": { "type": "integer", "minimum": 1, "maximum": MAX_ROWS_PER_CALL }
				},
				"additionalProperties": false
			}),
		},
		Tool {
			name: "proposal_format",
			description: "How to write Suggestions, the only way to suggest changes to this budget. Read it before you call propose: it has the format for each kind of change, and how to write the reason the person reads. The person approves or dismisses each change in Veritas.",
			read_only: true,
			input: no_input(),
		},
		Tool {
			name: "propose",
			description: "Send Suggestions to Veritas. Nothing in the budget changes until the person approves each change there. They read your reason for each change word for word, so write it to them: one or two plain sentences on why the change helps, with no ids, field names, dates like 2026-12 or terms they haven't used. Returns the proposalId and what Veritas found for each change.",
			read_only: false,
			input: json!({
				"type": "object",
				"properties": { "proposal": { "type": "object", "description": "Your Suggestions as one whole object, exactly as proposal_format describes, not just its changes." } },
				"required": ["proposal"],
				"additionalProperties": false
			}),
		},
		Tool {
			name: "proposal_status",
			description: "Where the Suggestions sent from here stand, change by change: sent (not in Veritas yet), pending, approved, rejected (the person dismissed it) or refused. A pending change is stale when the budget no longer matches its expect.",
			read_only: true,
			input: json!({
				"type": "object",
				"properties": { "proposalId": { "type": "string" } },
				"additionalProperties": false
			}),
		},
	]
}

/// What a tool returned, and how many rows go in the access log.
pub struct Answer {
	pub value: Value,
	pub rows: u32,
}

pub fn veritas_open(folder: &Path) -> bool {
	let Ok(file) = File::open(folder.join(PRESENCE)) else {
		return false;
	};
	matches!(file.try_lock_shared(), Err(TryLockError::WouldBlock))
}

fn envelope(reader: &Reader, folder: &Path, body: Map<String, Value>) -> Value {
	let mut map = Map::new();
	map.insert(
		"asOf".to_owned(),
		json!(reader.meta("asOf").ok().flatten().unwrap_or_default()),
	);
	let open = veritas_open(folder);
	map.insert("veritasOpen".to_owned(), json!(open));
	if !open {
		map.insert("note".to_owned(), json!(CLOSED_NOTE));
	}
	map.extend(body);
	Value::Object(map)
}

fn count(value: &Value) -> u32 {
	u32::try_from(value.as_array().map_or(1, Vec::len)).unwrap_or(u32::MAX)
}

fn text_arg(arguments: &Map<String, Value>, key: &str) -> Result<Option<String>, String> {
	match arguments.get(key) {
		None | Some(Value::Null) => Ok(None),
		Some(Value::String(text)) => Ok(Some(text.clone())),
		Some(_) => Err(format!("\"{key}\" must be a string.")),
	}
}

fn number_arg(arguments: &Map<String, Value>, key: &str) -> Result<Option<usize>, String> {
	match arguments.get(key) {
		None | Some(Value::Null) => Ok(None),
		Some(value) => value
			.as_u64()
			.and_then(|n| usize::try_from(n).ok())
			.map(Some)
			.ok_or_else(|| format!("\"{key}\" must be a whole number.")),
	}
}

fn only(arguments: &Map<String, Value>, allowed: &[&str]) -> Result<(), String> {
	match arguments
		.keys()
		.find(|key| !allowed.contains(&key.as_str()))
	{
		Some(key) => Err(format!("This tool has no \"{key}\" argument.")),
		None => Ok(()),
	}
}

fn is_date(text: &str) -> bool {
	let bytes = text.as_bytes();
	bytes.len() == 10
		&& bytes.iter().enumerate().all(|(at, byte)| match at {
			4 | 7 => *byte == b'-',
			_ => byte.is_ascii_digit(),
		})
}

fn section(snapshot: &Value, key: &str) -> Value {
	snapshot.get(key).cloned().unwrap_or(Value::Null)
}

/// SNAP-0.10: what a figure answer must say about how its figures were
/// redacted. The core writes the lines; this picks the ones that apply.
fn notices(reader: &Reader, tool: &str) -> Value {
	let stored: Value = reader
		.meta("notices")
		.ok()
		.flatten()
		.and_then(|text| serde_json::from_str(&text).ok())
		.unwrap_or(Value::Null);
	let mut lines: Vec<Value> = stored["base"].as_array().cloned().unwrap_or_default();
	let mut add = |key: &str| {
		if let Some(line) = stored[key].as_str() {
			lines.push(json!(line));
		}
	};
	if tool == "transactions" {
		add("leftOutRows");
	}
	if matches!(tool, "transactions" | "bills") {
		add("payees");
	}
	if tool == "transactions" {
		add("notes");
	}
	if tool == "accounts" {
		add("valueUpdated");
		add("interest");
	}
	if tool == "transactions" {
		add("valueUpdates");
		add("estimates");
		add("cut");
	}
	if tool == "bills" {
		add("bills");
	}
	add("oldScale");
	Value::Array(lines)
}

/// SNAP-0.10.5: a left-out transaction list is said so, never served as no
/// rows. `None` when the list is there.
fn left_out_list(reader: &Reader) -> Option<Value> {
	let stored: Value = reader
		.meta("notices")
		.ok()
		.flatten()
		.and_then(|text| serde_json::from_str(&text).ok())?;
	stored["leftOutList"].as_str().map(|line| json!([line]))
}

/// Runs one tool. `Err` is a message for the AI, returned as a tool error.
pub fn call(
	folder: &Path,
	budget_id: &str,
	name: &str,
	arguments: &Map<String, Value>,
) -> Result<Answer, String> {
	let reader = Reader::open(folder).map_err(|_| off_message(budget_id))?;
	let snapshot = || -> Result<Value, String> {
		let text = reader.snapshot().map_err(|error| error.0)?;
		serde_json::from_str(&text).map_err(|error| error.to_string())
	};
	let mut body = Map::new();
	let rows = match name {
		"budget_month" => {
			only(arguments, &["month"])?;
			let snapshot = snapshot()?;
			let months = section(&snapshot, "months");
			let list = months.as_array().cloned().unwrap_or_default();
			let wanted = text_arg(arguments, "month")?;
			let month = match &wanted {
				Some(wanted) => list.iter().find(|month| month["month"] == wanted.as_str()),
				None => list.last(),
			};
			let Some(month) = month else {
				let names: Vec<&str> = list.iter().filter_map(|m| m["month"].as_str()).collect();
				return Err(format!("Only {} are in the view.", names.join(" and ")));
			};
			body.insert("month".to_owned(), month.clone());
			1
		}
		"accounts" => {
			only(arguments, &[])?;
			let snapshot = snapshot()?;
			let accounts = section(&snapshot, "accounts");
			let rows = count(&accounts);
			body.insert("accounts".to_owned(), accounts);
			body.insert("totals".to_owned(), section(&snapshot, "totals"));
			rows
		}
		"goals" => {
			only(arguments, &[])?;
			let goals = section(&snapshot()?, "goals");
			let rows = count(&goals);
			body.insert("goals".to_owned(), goals);
			rows
		}
		"bills" => {
			only(arguments, &[])?;
			let bills = section(&snapshot()?, "bills");
			let rows = ["missed", "upcoming"]
				.iter()
				.map(|key| count(&bills[key]))
				.sum();
			body.insert("bills".to_owned(), bills);
			rows
		}
		"net_profit" => {
			only(arguments, &[])?;
			let months = section(&snapshot()?, "netProfit");
			let rows = count(&months);
			body.insert("netProfit".to_owned(), months);
			rows
		}
		"transactions" => {
			only(
				arguments,
				&[
					"accountId",
					"categoryId",
					"from",
					"to",
					"text",
					"offset",
					"limit",
				],
			)?;
			if let Some(notices) = left_out_list(&reader) {
				body.insert("leftOut".to_owned(), json!(true));
				body.insert("redaction".to_owned(), section(&snapshot()?, "redaction"));
				body.insert("notices".to_owned(), notices);
				return Ok(Answer {
					value: envelope(&reader, folder, body),
					rows: 0,
				});
			}
			let from = text_arg(arguments, "from")?;
			let to = text_arg(arguments, "to")?;
			if [&from, &to]
				.into_iter()
				.flatten()
				.any(|date| !is_date(date))
			{
				return Err("Dates are YYYY-MM-DD.".to_owned());
			}
			let text = text_arg(arguments, "text")?;
			if text
				.as_ref()
				.is_some_and(|text| text.chars().count() > TEXT_CHARS)
			{
				return Err(format!("\"text\" is at most {TEXT_CHARS} characters."));
			}
			let limit = number_arg(arguments, "limit")?.unwrap_or(DEFAULT_ROWS);
			if !(1..=MAX_ROWS_PER_CALL).contains(&limit) {
				return Err(format!("\"limit\" is 1 to {MAX_ROWS_PER_CALL}."));
			}
			let offset = number_arg(arguments, "offset")?.unwrap_or(0);
			let page = reader
				.transactions(&Filter {
					account_id: text_arg(arguments, "accountId")?,
					category_id: text_arg(arguments, "categoryId")?,
					from,
					to,
					text,
					offset,
					limit,
				})
				.map_err(|error| error.0)?;
			let rows: Vec<Value> = page
				.rows
				.iter()
				.filter_map(|row| serde_json::from_str(row).ok())
				.collect();
			let shown = u32::try_from(rows.len()).unwrap_or(u32::MAX);
			let snapshot = snapshot()?;
			let range = &snapshot["transactions"];
			body.insert("totalMatching".to_owned(), json!(page.total));
			body.insert("offset".to_owned(), json!(offset));
			body.insert("rows".to_owned(), Value::Array(rows));
			if !range.is_null() {
				body.insert("inView".to_owned(), range.clone());
			}
			shown
		}
		"proposal_format" => {
			only(arguments, &[])?;
			body.insert(
				"instructions".to_owned(),
				json!(veritas_bridge::proposal::instructions()),
			);
			body.insert("budgetId".to_owned(), json!(budget_id));
			1
		}
		"propose" => {
			only(arguments, &["proposal"])?;
			let proposal = arguments
				.get("proposal")
				.ok_or_else(|| "\"proposal\" is required.".to_owned())?;
			let result = propose::propose(folder, &reader, budget_id, proposal)?;
			body.extend(result);
			1
		}
		"proposal_status" => {
			only(arguments, &["proposalId"])?;
			let id = text_arg(arguments, "proposalId")?;
			let list = propose::status(folder, &reader, id.as_deref())?;
			let rows = count(&list);
			body.insert("proposals".to_owned(), list);
			rows
		}
		_ => return Err(format!("There is no \"{name}\" tool.")),
	};
	if FIGURES.contains(&name) {
		body.insert("redaction".to_owned(), section(&snapshot()?, "redaction"));
		body.insert("notices".to_owned(), notices(&reader, name));
	}
	Ok(Answer {
		value: envelope(&reader, folder, body),
		rows,
	})
}

/// The snapshot resource: the read model's snapshot, without its rows.
pub fn snapshot_text(folder: &Path, budget_id: &str) -> Result<String, String> {
	let reader = Reader::open(folder).map_err(|_| off_message(budget_id))?;
	reader.snapshot().map_err(|error| error.0)
}
