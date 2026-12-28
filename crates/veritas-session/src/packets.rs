//! What a person writes and arranges that isn't a figure: the statement packet
//! of each statement year and the sidebar's pins. The app writes and reads
//! both; the core only keeps them in the budget.

use veritas_domain::{BudgetData, PinRow, Row, StatementPacketRow};

use crate::undo_name::UndoName;

pub fn set_statement_packet(data: &BudgetData, year: i32, content: Option<&str>) -> Vec<Row> {
	if data.statement_packets.get(&year).map(String::as_str) == content {
		return Vec::new();
	}
	vec![Row::StatementPacket(StatementPacketRow {
		year,
		content: content.map(str::to_owned),
	})]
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
