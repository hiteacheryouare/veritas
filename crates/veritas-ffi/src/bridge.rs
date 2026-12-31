//! D87 section 3, the app's half of the bridge: the read model it writes for
//! the `veritas-mcp` helper, the lock that tells the helper the app is open,
//! the access log it shows, and the config snippet it copies.

use std::fs::File;
use std::path::Path;
use std::sync::Arc;

use serde_json::Value;
use veritas_bridge::set_aside::SetAside;
use veritas_bridge::view::{self, REFUSED, StatusRow, View, ViewError, ViewRow};
use veritas_domain::{BudgetData, CoreError, ProposalDecision, ProposalSource};
use veritas_engine::EnvelopeSheet;
use veritas_reports::Classification;

use crate::FfiError;
use crate::ai_snapshot::{AiSnapshotOptions, MAX_TRANSACTIONS, export_for_bridge};
use crate::budget::civil_date;
use crate::session::Session;

fn io(error: std::io::Error) -> CoreError {
	CoreError::Io(ViewError::from(error).0)
}

fn text(value: &Value) -> String {
	value.as_str().unwrap_or_default().to_owned()
}

fn view_row(row: &Value) -> ViewRow {
	let mut category_ids = Vec::new();
	let mut search = Vec::new();
	let mut take = |item: &Value| {
		if let Some(id) = item["category"]["id"].as_str() {
			category_ids.push(id.to_owned());
		}
		if let Some(name) = item["payee"]["name"].as_str() {
			search.push(name.to_lowercase());
		}
		if let Some(notes) = item["notes"].as_str() {
			search.push(notes.to_lowercase());
		}
	};
	take(row);
	for line in row["lines"].as_array().into_iter().flatten() {
		take(line);
	}
	ViewRow {
		id: text(&row["id"]),
		date: text(&row["date"]),
		account_id: text(&row["account"]["id"]),
		category_ids,
		search: search.join(" "),
		json: row.to_string(),
	}
}

/// A pending change whose `expect` no longer matches the budget is `stale`,
/// so the AI can tell its proposal was written against older figures.
fn statuses(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	classification: &Classification,
) -> Vec<StatusRow> {
	let mut list = Vec::new();
	for (id, stored) in &data.ai_proposals {
		if stored.source != ProposalSource::Bridge {
			continue;
		}
		let Ok(parsed) = veritas_bridge::proposal::parse_json(&stored.text) else {
			continue;
		};
		let words = crate::proposals::vocabulary(data, sheet, classification, &parsed).ok();
		let is_stale = |change: &veritas_bridge::proposal::Change| {
			let (Some(words), Ok(op)) = (&words, &change.body) else {
				return false;
			};
			matches!(
				veritas_bridge::proposal::resolve(op, words, &[], &()),
				veritas_bridge::proposal::Check::Ready { stale, .. } if !stale.is_empty()
			)
		};
		let states: Vec<(&str, &str)> = parsed
			.changes
			.iter()
			.map(|change| {
				let key = veritas_domain::ProposalChangeKey {
					proposal: id.clone(),
					change: change.id.clone(),
				};
				let state = match data.ai_decisions.get(&key).map(|row| row.decision) {
					Some(ProposalDecision::Approved) => "approved",
					Some(ProposalDecision::Rejected) => "rejected",
					None if is_stale(change) => "stale",
					None => "pending",
				};
				(change.id.as_str(), state)
			})
			.collect();
		let state = if states
			.iter()
			.any(|(_, state)| matches!(*state, "pending" | "stale"))
		{
			"pending"
		} else if states.iter().any(|(_, state)| *state == "approved") {
			"approved"
		} else {
			"rejected"
		};
		list.push(StatusRow {
			id: id.to_string(),
			source: "bridge".to_owned(),
			title: parsed.title.clone(),
			state: state.to_owned(),
			received_at: chrono::DateTime::<chrono::Utc>::from_timestamp_millis(stored.received_at)
				.map(crate::records::utc)
				.unwrap_or_default(),
			reason: None,
			changes: serde_json::to_string(
				&states
					.iter()
					.map(|(id, state)| serde_json::json!({ "id": id, "state": state }))
					.collect::<Vec<_>>(),
			)
			.unwrap_or_else(|_| "[]".to_owned()),
		});
	}
	list
}

/// Files the app set aside, so the helper can say why (D87 section 3), in
/// fixed words only: a reason file may have been written by anyone.
fn refused(folder: &Path) -> Vec<StatusRow> {
	let Ok(entries) = std::fs::read_dir(folder.join(REFUSED)) else {
		return Vec::new();
	};
	let mut list: Vec<StatusRow> = entries
		.filter_map(Result::ok)
		.map(|entry| entry.path())
		.filter(|path| path.extension().is_some_and(|ext| ext == "json"))
		.filter_map(|path| {
			let id = path.file_stem()?.to_str()?.to_owned();
			let reason = std::fs::read_to_string(path.with_extension("json.reason"))
				.map_or_else(|_| SetAside::Other.message(), |text| SetAside::shown(&text));
			Some(StatusRow {
				id,
				source: "bridge".to_owned(),
				title: String::new(),
				state: "refused".to_owned(),
				received_at: String::new(),
				reason: Some(reason),
				changes: "[]".to_owned(),
			})
		})
		.collect();
	list.sort_by(|a, b| a.id.cmp(&b.id));
	list
}

/// v62. One line of the bridge's access log.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BridgeAccessEntry {
	/// A UTC time like `2026-12-05T14:02:11Z`.
	pub at: String,
	pub tool: String,
	pub rows: u32,
}

/// v62. Holds the lock that tells the helper the app has this budget open.
/// Released when dropped.
#[derive(uniffi::Object)]
pub struct BridgePresence {
	file: File,
}

/// Closing the file isn't enough: a child process being started holds a copy
/// of it until it execs, and the lock would last as long.
impl Drop for BridgePresence {
	fn drop(&mut self) {
		let _ = self.file.unlock();
	}
}

/// v62. Takes the presence lock in `folder` (the budget's bridge folder),
/// creating the folder when it isn't there.
#[uniffi::export]
pub fn hold_bridge_presence(folder: String) -> Result<Arc<BridgePresence>, FfiError> {
	crate::guard(|| {
		let folder = Path::new(&folder);
		std::fs::create_dir_all(folder).map_err(io)?;
		let file = File::create(folder.join(view::PRESENCE)).map_err(io)?;
		file.try_lock().map_err(|error| match error {
			std::fs::TryLockError::WouldBlock => {
				CoreError::ReadOnly(veritas_domain::ReadOnlyReason::OpenElsewhere)
			}
			std::fs::TryLockError::Error(error) => io(error),
		})?;
		Ok(Arc::new(BridgePresence { file }))
	})
}

/// v62. The newest `limit` tool calls the helper logged, newest first.
#[uniffi::export]
pub fn bridge_access(folder: String, limit: u32) -> Result<Vec<BridgeAccessEntry>, FfiError> {
	crate::guard(|| {
		Ok(
			veritas_bridge::access::read(Path::new(&folder), limit as usize)
				.map_err(|error| CoreError::Io(error.0))?
				.into_iter()
				.map(|entry| BridgeAccessEntry {
					at: entry.at,
					tool: entry.tool,
					rows: entry.rows,
				})
				.collect(),
		)
	})
}

/// v62. Turning the bridge off: deletes the budget's bridge folder, so a
/// client set up earlier finds nothing. Refuses a path that isn't
/// `…/bridge/<budget id>`.
#[uniffi::export]
pub fn remove_bridge_folder(folder: String) -> Result<(), FfiError> {
	crate::guard(|| {
		let path = budget_folder(&folder)?;
		match std::fs::remove_dir_all(path) {
			Ok(()) => Ok(()),
			Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
			Err(error) => Err(io(error)),
		}
	})
}

/// v65. A window that turns read-only: deletes the read model only, so the
/// helper answers that sharing is off while the inbox and the access log
/// stay. Refuses a path that isn't `…/bridge/<budget id>`.
#[uniffi::export]
pub fn remove_bridge_view(folder: String) -> Result<(), FfiError> {
	crate::guard(|| {
		let path = budget_folder(&folder)?.join(view::VIEW_FILE);
		match std::fs::remove_file(path) {
			Ok(()) => Ok(()),
			Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
			Err(error) => Err(io(error)),
		}
	})
}

fn budget_folder(folder: &str) -> Result<&Path, CoreError> {
	let path = Path::new(folder);
	let named = path
		.file_name()
		.and_then(|name| name.to_str())
		.is_some_and(view::is_budget_id);
	let parent = path
		.parent()
		.and_then(|parent| parent.file_name())
		.is_some_and(|name| name == "bridge");
	if named && parent {
		Ok(path)
	} else {
		Err(CoreError::Invalid(
			"That isn't a budget's bridge folder.".to_owned(),
		))
	}
}

/// v62. The config an AI app needs to start the helper for one budget:
/// `command` is the helper inside the app, `args` names the budget.
#[uniffi::export]
pub fn bridge_config_snippet(helper_path: String, budget_id: String) -> Result<String, FfiError> {
	crate::guard(|| {
		if !view::is_budget_id(&budget_id) {
			return Err(CoreError::Invalid("That isn't a budget id.".to_owned()));
		}
		let snippet = serde_json::json!({
			"mcpServers": {
				format!("veritas-{budget_id}"): {
					"command": helper_path,
					"args": ["--budget", budget_id],
				}
			}
		});
		serde_json::to_string_pretty(&snippet)
			.map_err(|error| CoreError::Internal(error.to_string()))
	})
}

#[uniffi::export]
impl Session {
	/// v62. The budget's id, which names its bridge folder: a native
	/// document's, else the Actual budget's own.
	pub fn budget_id(&self) -> Result<Option<String>, FfiError> {
		self.core.call(|session| session.budget_id())
	}

	/// v62. Writes a new version of the bridge's read model into `folder`
	/// (the budget's bridge folder): the snapshot under `options`, its
	/// transaction rows as a table, and the state of each proposal from
	/// other AI apps. Debounce calls to one a second after commits.
	pub fn write_bridge_view(
		&self,
		folder: String,
		options: AiSnapshotOptions,
		today: String,
		as_of: String,
	) -> Result<(), FfiError> {
		self.core.call(|session| {
			let budget_id = session.budget_id()?.ok_or_else(|| {
				CoreError::Invalid(
					"Save this budget to a file before you connect an AI app.".to_owned(),
				)
			})?;
			if !view::is_budget_id(&budget_id) {
				return Err(CoreError::Invalid(
					"This budget's id can't name a bridge folder.".to_owned(),
				));
			}
			let today = civil_date(&today)?;
			let (json, notices) =
				export_for_bridge(session, &options, today, &as_of, MAX_TRANSACTIONS)?;
			let mut snapshot: Value = serde_json::from_str(&json)
				.map_err(|error| CoreError::Internal(error.to_string()))?;
			let rows = snapshot
				.get_mut("transactions")
				.and_then(|list| list.get_mut("rows"))
				.map(Value::take)
				.and_then(|rows| rows.as_array().cloned())
				.unwrap_or_default();
			let folder = Path::new(&folder);
			let mut status = session
				.with_sheet_and_classification(today, |data, sheet, classification| {
					Ok(statuses(data, sheet, classification))
				})?;
			let data = session.data()?;
			status.extend(refused(folder));
			let view = View {
				budget_id,
				as_of: as_of.clone(),
				snapshot: snapshot.to_string(),
				rows: rows.iter().map(view_row).collect(),
				statuses: status,
				pending_from_bridge: u32::try_from(crate::proposals::pending_from_bridge(data))
					.unwrap_or(u32::MAX),
				notices: notices.to_string(),
			};
			view::write(folder, &view).map_err(|error| CoreError::Io(error.0))
		})
	}
}
