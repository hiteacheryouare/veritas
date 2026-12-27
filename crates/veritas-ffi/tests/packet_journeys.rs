#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! Statement packets and sidebar pins, kept in the budget: what undo calls
//! each change, one step for one visit to the packet sheet, a reopen, and a
//! round trip through an Actual export (docs/export-audit.md 7.1).

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	ActualExportOptions, CancelToken, Command, EntityKind, Session, StatementPacketText,
};

const TODAY: &str = "2026-11-13";

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(PathBuf);

impl Scratch {
	fn new(label: &str) -> Self {
		let path = Path::new(env!("CARGO_TARGET_TMPDIR"))
			.join(format!("ffi-packets-{label}-{}", std::process::id()));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	fn path(&self, name: &str) -> String {
		self.0.join(name).display().to_string()
	}

	fn import(&self, zip: &str, name: &str) -> Arc<Session> {
		block_on(Session::import_actual_zip(
			zip.to_owned(),
			self.path(name),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap()
	}

	fn sample(&self) -> Arc<Session> {
		let fixture =
			Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
		self.import(&fixture.display().to_string(), "budget")
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn packet(year: i32, content: &str) -> StatementPacketText {
	StatementPacketText {
		year,
		content: content.to_owned(),
	}
}

fn write(session: &Session, year: i32, content: &str, is_continuing: bool) {
	session
		.perform(Command::SetStatementPacket {
			year,
			content: Some(content.to_owned()),
			is_continuing,
		})
		.unwrap();
}

fn pin_all(session: &Session, pins: &[&str]) {
	session
		.perform(Command::SetPins {
			pins: pins.iter().map(|pin| (*pin).to_owned()).collect(),
		})
		.unwrap();
}

fn undo_name(session: &Session) -> Option<String> {
	session.state().unwrap().undo_name
}

#[test]
fn one_visit_to_the_packet_sheet_undoes_as_one_step() {
	let scratch = Scratch::new("visit");
	let session = scratch.sample();
	write(&session, 2026, "first visit", false);
	write(&session, 2026, "second visit, one word", false);
	write(&session, 2026, "second visit, two words", true);
	write(&session, 2026, "second visit, done", true);
	assert_eq!(
		undo_name(&session).as_deref(),
		Some("Edit Statement Packet")
	);

	session.undo().unwrap();
	assert_eq!(
		session.statement_packets().unwrap(),
		[packet(2026, "first visit")]
	);
	session.redo().unwrap();
	assert_eq!(
		session.statement_packets().unwrap(),
		[packet(2026, "second visit, done")]
	);
	session.undo().unwrap();
	session.undo().unwrap();
	assert_eq!(session.statement_packets().unwrap(), []);
	assert!(!session.state().unwrap().can_undo);
}

#[test]
fn a_save_joins_only_the_same_packets_step_right_before_it() {
	let scratch = Scratch::new("joins");
	let session = scratch.sample();
	write(&session, 2026, "this year", false);
	write(&session, 2025, "last year", true);
	session.undo().unwrap();
	assert_eq!(
		session.statement_packets().unwrap(),
		[packet(2026, "this year")]
	);

	pin_all(&session, &["report:sankey"]);
	write(&session, 2026, "after the pin", true);
	session.undo().unwrap();
	assert_eq!(
		session.statement_packets().unwrap(),
		[packet(2026, "this year")]
	);
	assert_eq!(session.pins().unwrap(), ["report:sankey"]);
}

#[test]
fn pins_keep_their_order_and_name_their_own_undo_steps() {
	let scratch = Scratch::new("pins");
	let session = scratch.sample();
	let steps: [(&[&str], &str); 4] = [
		(&["report:sankey"], "Pin to Sidebar"),
		(&["report:sankey", "goal:g", "account:a"], "Pin to Sidebar"),
		(&["account:a", "report:sankey", "goal:g"], "Move Pin"),
		(&["account:a", "goal:g"], "Unpin"),
	];
	for (pins, name) in steps {
		pin_all(&session, pins);
		assert_eq!(session.pins().unwrap(), pins);
		assert_eq!(undo_name(&session).as_deref(), Some(name));
	}
	for (pins, _) in steps.iter().rev().skip(1) {
		session.undo().unwrap();
		assert_eq!(session.pins().unwrap(), *pins);
	}
}

#[test]
fn what_this_mac_kept_moves_in_as_one_step_and_survives_a_reopen_and_an_export() {
	let scratch = Scratch::new("move");
	let session = scratch.sample();
	let packets = vec![packet(2025, "last year"), packet(2026, "this year")];
	let pins = vec!["report:netProfit".to_owned(), "goal:g".to_owned()];
	let changed = session
		.perform(Command::MoveIntoFile {
			packets: packets.clone(),
			pins: pins.clone(),
		})
		.unwrap();
	let count = |kind| {
		changed
			.entities
			.iter()
			.filter(|entity| entity.kind == kind)
			.count()
	};
	assert_eq!(count(EntityKind::StatementPacket), 2);
	assert_eq!(count(EntityKind::Pin), 2);
	assert_eq!(
		undo_name(&session).as_deref(),
		Some("Move Statement Packets and Pins into the File")
	);
	session.undo().unwrap();
	assert_eq!(session.statement_packets().unwrap(), []);
	assert_eq!(session.pins().unwrap(), [""; 0]);
	session.redo().unwrap();

	let zip = scratch.path("export.zip");
	block_on(session.export_actual_zip(
		zip.clone(),
		ActualExportOptions::default(),
		CancelToken::new(),
	))
	.unwrap();
	session.close().unwrap();

	let reopened = block_on(Session::open(
		scratch.path("budget"),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	let imported = scratch.import(&zip, "again");
	for budget in [reopened, imported] {
		assert_eq!(budget.statement_packets().unwrap(), packets);
		assert_eq!(budget.pins().unwrap(), pins);
	}
}

#[test]
fn the_move_is_named_for_what_moved() {
	let scratch = Scratch::new("names");
	let session = scratch.sample();
	for (packets, pins, name) in [
		(
			vec![packet(2026, "p")],
			vec![],
			"Move Statement Packets into the File",
		),
		(vec![], vec!["goal:g".to_owned()], "Move Pins into the File"),
	] {
		session
			.perform(Command::MoveIntoFile { packets, pins })
			.unwrap();
		assert_eq!(undo_name(&session).as_deref(), Some(name));
	}
}
