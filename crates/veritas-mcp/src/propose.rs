//! `propose` and `proposal_status`. The helper checks a proposal with the
//! same code the app uses, against the read model, then leaves it in the
//! inbox folder. Its checks only inform the AI: the app checks every file
//! again from scratch and nothing is applied without the person.

use std::collections::BTreeMap;
use std::path::Path;

use serde_json::{Map, Value, json};
use veritas_bridge::proposal::{
	self, AccountEntry, Amount, CategoryEntry, Check, GoalEntry, MAX_PENDING_FROM_BRIDGE,
	MonthFigures, PayeeEntry, Resolution, Stale, TransactionEntry, Vocabulary,
};
use veritas_bridge::view::{self, INBOX, Reader};

const OTHER_BUDGET: &str = "These suggestions were made for a different budget.";
const WAITING: &str = "Each change waits in Veritas until the person approves or dismisses it.";

fn cap_message() -> String {
	format!(
		"{MAX_PENDING_FROM_BRIDGE} sets of suggestions from AI apps are already waiting, which is as many as we hold. Ask the person to approve or dismiss some in Veritas, then send this one again."
	)
}

fn money(value: &Value) -> Option<i64> {
	value
		.as_str()
		.and_then(|text| proposal::parse_amount(text).ok())
		.map(|amount| amount.cents)
}

fn text(value: &Value) -> String {
	value.as_str().unwrap_or_default().to_owned()
}

/// Amounts the view leaves out (percentages only) can't be compared, so
/// they never count as changed here.
struct ViewCompare {
	amounts: bool,
}

impl Resolution for ViewCompare {
	fn same(&self, expected: &Amount, now: i64) -> bool {
		!self.amounts || expected.cents == now
	}
}

fn vocabulary(snapshot: &Value, rows: &[Value]) -> Vocabulary {
	let mut vocabulary = Vocabulary::default();
	let mut categories = BTreeMap::new();
	for month in snapshot["months"].as_array().into_iter().flatten() {
		let to_budget = money(&month["toBudget"]);
		let mut figures = MonthFigures {
			to_budget: to_budget.unwrap_or(0),
			envelopes: BTreeMap::new(),
		};
		for group in month["groups"].as_array().into_iter().flatten() {
			for envelope in group["envelopes"].as_array().into_iter().flatten() {
				let id = text(&envelope["id"]);
				categories.insert(
					id.clone(),
					CategoryEntry {
						id: id.clone(),
						name: text(&envelope["name"]),
						group_name: text(&group["name"]),
						is_income: group["isIncome"].as_bool().unwrap_or(false),
					},
				);
				if let (Some(budgeted), Some(available)) =
					(money(&envelope["budgeted"]), money(&envelope["available"]))
				{
					figures.envelopes.insert(id, (budgeted, available));
				}
			}
		}
		if let Some(month) = month["month"].as_str().and_then(proposal::year_month)
			&& to_budget.is_some()
		{
			vocabulary.months.insert(month, figures);
		}
	}
	vocabulary.categories = categories.into_values().collect();
	vocabulary.goals = snapshot["goals"]
		.as_array()
		.into_iter()
		.flatten()
		.map(|goal| GoalEntry {
			id: text(&goal["id"]),
			name: text(&goal["name"]),
			category_id: text(&goal["categoryId"]),
			target: money(&goal["target"]).unwrap_or(0),
			target_date: goal["targetDate"].as_str().and_then(proposal::civil_date),
			closed: goal["state"] == "closed",
		})
		.collect();
	let off_budget: Vec<&str> = snapshot["accounts"]
		.as_array()
		.into_iter()
		.flatten()
		.filter(|account| {
			matches!(
				account["type"].as_str(),
				Some("investmentOrOtherAsset" | "loan")
			)
		})
		.filter_map(|account| account["id"].as_str())
		.collect();
	vocabulary.accounts = snapshot["accounts"]
		.as_array()
		.into_iter()
		.flatten()
		.map(|account| AccountEntry {
			id: text(&account["id"]),
			name: text(&account["name"]),
		})
		.collect();
	let mut payees = BTreeMap::new();
	for row in rows {
		let lines = row["lines"].as_array().cloned().unwrap_or_default();
		for item in std::iter::once(row).chain(lines.iter()) {
			if let (Some(id), Some(name)) =
				(item["payee"]["id"].as_str(), item["payee"]["name"].as_str())
			{
				payees.entry(id.to_owned()).or_insert_with(|| PayeeEntry {
					id: id.to_owned(),
					name: name.to_owned(),
				});
			}
		}
		let id = text(&row["id"]);
		vocabulary.transactions.insert(
			id.clone(),
			TransactionEntry {
				id,
				amount: money(&row["amount"]).unwrap_or(0),
				category_id: row["category"]["id"].as_str().map(str::to_owned),
				takes_no_category: proposal::category_refusal(
					row["lines"]
						.as_array()
						.is_some_and(|lines| !lines.is_empty()),
					row["valueUpdate"] == true,
					row["account"]["id"]
						.as_str()
						.is_some_and(|account| off_budget.contains(&account)),
				)
				.map(str::to_owned),
			},
		);
	}
	vocabulary.payees = payees.into_values().collect();
	vocabulary
}

fn stale_json(stale: &Stale) -> Value {
	match stale {
		Stale::Money {
			field,
			expected,
			now,
		} => json!({ "field": field, "expected": expected.text, "now": cents_text(*now) }),
		Stale::Category { expected, now } => {
			json!({ "field": "categoryId", "expected": expected, "now": now })
		}
		Stale::TargetDate { expected, now } => json!({
			"field": "targetDate",
			"expected": expected.map(|d| d.to_string()),
			"now": now.map(|d| d.to_string()),
		}),
	}
}

fn cents_text(cents: i64) -> String {
	let sign = if cents < 0 { "-" } else { "" };
	let whole = cents.unsigned_abs();
	format!("{sign}{}.{:02}", whole / 100, whole % 100)
}

fn waiting_in_inbox(folder: &Path) -> usize {
	std::fs::read_dir(folder.join(INBOX))
		.map(|entries| {
			entries
				.flatten()
				.filter(|entry| {
					let name = entry.file_name();
					let name = name.to_string_lossy();
					!name.starts_with('.') && name.ends_with(".json")
				})
				.count()
		})
		.unwrap_or(0)
}

fn new_id() -> String {
	uuid::Uuid::new_v4().to_string()
}

pub fn propose(
	folder: &Path,
	reader: &Reader,
	budget_id: &str,
	proposal: &Value,
) -> Result<Map<String, Value>, String> {
	let json = match proposal {
		Value::String(text) => text.clone(),
		other => other.to_string(),
	};
	let read = proposal::read(&json).map_err(|refusal| refusal.message())?;
	if read.based_on.budget_id != budget_id {
		return Err(OTHER_BUDGET.to_owned());
	}
	let pending: usize = reader
		.meta("pendingFromBridge")
		.ok()
		.flatten()
		.and_then(|n| n.parse().ok())
		.unwrap_or(0);
	if pending + waiting_in_inbox(folder) >= MAX_PENDING_FROM_BRIDGE {
		return Err(cap_message());
	}
	let snapshot: Value = serde_json::from_str(&reader.snapshot().map_err(|e| e.0)?)
		.map_err(|error| error.to_string())?;
	let rows: Vec<Value> = reader
		.all_transactions()
		.map_err(|e| e.0)?
		.iter()
		.filter_map(|row| serde_json::from_str(row).ok())
		.collect();
	let vocabulary = vocabulary(&snapshot, &rows);
	let compare = ViewCompare {
		amounts: snapshot["redaction"]["rounding"] != "percent",
	};
	let changes: Vec<Value> = read
		.changes
		.iter()
		.map(|change| {
			let mut map = Map::new();
			map.insert("id".to_owned(), json!(change.id));
			map.insert("op".to_owned(), json!(change.op));
			match &change.body {
				Err(problem) => {
					map.insert("check".to_owned(), json!("refused"));
					map.insert("message".to_owned(), json!(problem.ai_message(&change.op)));
				}
				Ok(op) => match proposal::resolve(op, &vocabulary, &[], &compare) {
					Check::Ready { stale, .. } if stale.is_empty() => {
						map.insert("check".to_owned(), json!("ok"));
					}
					Check::Ready { stale, .. } => {
						map.insert("check".to_owned(), json!("stale"));
						map.insert(
							"changed".to_owned(),
							Value::Array(stale.iter().map(stale_json).collect()),
						);
					}
					Check::Unresolved(list) => {
						map.insert("check".to_owned(), json!("needsPick"));
						map.insert(
							"unresolved".to_owned(),
							Value::Array(
								list.iter()
									.map(
										|u| json!({ "slot": u.slot.to_string(), "asked": u.asked, "closest": u.closest }),
									)
									.collect(),
							),
						);
					}
					Check::Invalid(message) => {
						map.insert("check".to_owned(), json!("refused"));
						map.insert("message".to_owned(), json!(message));
					}
					Check::Worded { ai, .. } => {
						map.insert("check".to_owned(), json!("refused"));
						map.insert("message".to_owned(), json!(ai));
					}
				},
			}
			Value::Object(map)
		})
		.collect();
	let id = new_id();
	view::drop_in_inbox(folder, &id, &read.json).map_err(|error| error.0)?;
	let mut map = Map::new();
	map.insert("proposalId".to_owned(), json!(id));
	map.insert("state".to_owned(), json!("sent"));
	map.insert("changes".to_owned(), Value::Array(changes));
	map.insert("next".to_owned(), json!(WAITING));
	Ok(map)
}

pub fn status(folder: &Path, reader: &Reader, id: Option<&str>) -> Result<Value, String> {
	let mut list: Vec<Value> = reader
		.statuses(id)
		.map_err(|e| e.0)?
		.into_iter()
		.map(|row| {
			let mut map = Map::new();
			map.insert("proposalId".to_owned(), json!(row.id));
			map.insert("title".to_owned(), json!(row.title));
			map.insert("state".to_owned(), json!(row.state));
			map.insert("receivedAt".to_owned(), json!(row.received_at));
			if let Some(reason) = row.reason {
				map.insert("reason".to_owned(), json!(reason));
			}
			if let Ok(changes) = serde_json::from_str::<Value>(&row.changes)
				&& !changes.is_null()
			{
				map.insert("changes".to_owned(), changes);
			}
			Value::Object(map)
		})
		.collect();
	if let Some(id) = id
		&& list.is_empty()
	{
		let state =
			if view::is_budget_id(id) && folder.join(INBOX).join(format!("{id}.json")).is_file() {
				"sent"
			} else {
				"unknown"
			};
		list.push(json!({ "proposalId": id, "state": state }));
	}
	Ok(Value::Array(list))
}
