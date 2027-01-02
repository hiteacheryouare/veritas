//! What a person writes and arranges that isn't a figure: the statement packet
//! of each statement year and the sidebar's pins. docs/native-format.md has
//! the packet's JSON.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use veritas_domain::{BudgetData, CoreError, PinRow, Row, StatementPacketRow};

use crate::undo_name::UndoName;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum PacketStatement {
	IncomeStatement,
	OwnersEquity,
	BalanceSheet,
	CashFlow,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "kebab-case", deny_unknown_fields)]
pub enum PacketContent {
	Preface { text: String },
	Statement { statement: PacketStatement },
	Custom { title: String, text: String },
	DashboardCard { card: String, title: String },
	Sankey {},
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PacketPage {
	pub id: String,
	pub content: PacketContent,
}

/// The pages between a statement export's cover and its back page, in order,
/// and the Markdown notes under each statement.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct StatementPacket {
	pub pages: Vec<PacketPage>,
	pub notes: BTreeMap<PacketStatement, String>,
}

impl StatementPacket {
	/// `None` for anything this version can't read whole, such as a page a
	/// newer Veritas added. Saving over it would lose that.
	pub fn from_stored(content: &str) -> Option<Self> {
		serde_json::from_str(content).ok()
	}

	fn stored(&self) -> Result<String, CoreError> {
		serde_json::to_string(self).map_err(|error| CoreError::Internal(error.to_string()))
	}
}

/// Refuses to replace a packet this version can't read. The app shows one as
/// unread and offers no way to edit it, so asking is a bug.
pub fn set_statement_packet(
	data: &BudgetData,
	year: i32,
	packet: Option<&StatementPacket>,
) -> Result<Vec<Row>, CoreError> {
	let stored = data.statement_packets.get(&year);
	if packet.is_some()
		&& stored.is_some_and(|content| StatementPacket::from_stored(content).is_none())
	{
		return Err(CoreError::Internal(format!(
			"a newer Veritas wrote the {year} statement packet"
		)));
	}
	let content = packet.map(StatementPacket::stored).transpose()?;
	if stored == content.as_ref() {
		return Ok(Vec::new());
	}
	Ok(vec![Row::StatementPacket(StatementPacketRow {
		year,
		content,
	})])
}

/// `pins` is every pin in order. A pin given twice keeps its first place.
pub fn set_pins(data: &BudgetData, pins: &[String]) -> Vec<Row> {
	let mut order: Vec<&String> = Vec::with_capacity(pins.len());
	for pin in pins {
		if !order.contains(&pin) {
			order.push(pin);
		}
	}
	let placed = (0_i64..)
		.zip(&order)
		.filter(|(position, pin)| data.pins.get(**pin) != Some(position))
		.map(|(position, pin)| (*pin, Some(position)));
	let removed = data
		.pins
		.keys()
		.filter(|pin| !order.contains(pin))
		.map(|pin| (pin, None));
	placed
		.chain(removed)
		.map(|(pin, position)| {
			Row::Pin(PinRow {
				pin: pin.clone(),
				position,
			})
		})
		.collect()
}

pub(crate) fn rows(data: &BudgetData) -> Vec<Row> {
	let packets = data.statement_packets.iter().map(|(year, content)| {
		Row::StatementPacket(StatementPacketRow {
			year: *year,
			content: Some(content.clone()),
		})
	});
	let pins = data.pins.iter().map(|(pin, position)| {
		Row::Pin(PinRow {
			pin: pin.clone(),
			position: Some(*position),
		})
	});
	packets.chain(pins).collect()
}

pub fn pins(data: &BudgetData) -> Vec<String> {
	let mut pins: Vec<(&String, &i64)> = data.pins.iter().collect();
	pins.sort_by_key(|(_, position)| **position);
	pins.into_iter().map(|(pin, _)| pin.clone()).collect()
}

pub fn pins_undo_name(data: &BudgetData, pins: &[String]) -> UndoName {
	if pins.iter().any(|pin| !data.pins.contains_key(pin)) {
		UndoName::PinToSidebar
	} else if data.pins.keys().any(|pin| !pins.contains(pin)) {
		UndoName::Unpin
	} else {
		UndoName::MovePin
	}
}
