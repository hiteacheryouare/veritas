#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! D87 section 3, the app's half of the bridge, the way Swift drives it: the
//! read model the helper reads, the presence lock, the access log, the
//! config snippet and turning the bridge off.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_bridge::view::{Filter, Reader};
use veritas_ffi::{
	AiSnapshotAmounts, AiSnapshotOptions, CancelToken, FfiError, Month, ReadOnlyKind, Session,
	ai_snapshot_defaults, bridge_access, bridge_config_snippet, hold_bridge_presence,
	remove_bridge_folder, remove_bridge_view,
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
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-bridge-{label}-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

fn import(scratch: &Scratch) -> Arc<Session> {
	let zip =
		Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
	let session = block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.0.join("budget").display().to_string(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	session.budget_month(month(), TODAY.to_owned()).unwrap();
	session
}

fn month() -> Month {
	Month {
		year: 2026,
		month: 11,
	}
}

fn budget_id(session: &Session) -> String {
	session.budget_id().unwrap().unwrap()
}

fn write(session: &Session, folder: &Path, options: AiSnapshotOptions) -> Reader {
	std::fs::create_dir_all(folder).unwrap();
	session
		.write_bridge_view(
			folder.display().to_string(),
			options,
			TODAY.to_owned(),
			"2026-11-13T14:02:11Z".to_owned(),
		)
		.unwrap();
	Reader::open(folder).unwrap()
}

fn all(reader: &Reader) -> Vec<Value> {
	reader
		.all_transactions()
		.unwrap()
		.iter()
		.map(|row| serde_json::from_str(row).unwrap())
		.collect()
}

#[test]
fn the_read_model_holds_the_snapshot_and_its_rows_under_the_bridges_redaction() {
	let scratch = Scratch::new("view");
	let session = import(&scratch);
	let id = budget_id(&session);
	let folder = scratch.0.join("bridge").join(&id);
	let exact = session
		.ai_snapshot(
			ai_snapshot_defaults(),
			TODAY.to_owned(),
			"2026-11-13T14:02:11Z".to_owned(),
		)
		.unwrap();
	let exact: Value = serde_json::from_str(&exact.json).unwrap();

	let reader = write(&session, &folder, ai_snapshot_defaults());
	assert_eq!(reader.meta("budgetId").unwrap(), Some(id.clone()));
	assert_eq!(
		reader.meta("asOf").unwrap().as_deref(),
		Some("2026-11-13T14:02:11Z")
	);
	let snapshot: Value = serde_json::from_str(&reader.snapshot().unwrap()).unwrap();
	assert_eq!(snapshot["accounts"], exact["accounts"]);
	assert_eq!(
		snapshot["transactions"]["rows"],
		Value::Null,
		"rows live in their table"
	);
	let rows = all(&reader);
	assert_eq!(rows, *exact["transactions"]["rows"].as_array().unwrap());
	let account = rows[0]["account"]["id"].as_str().unwrap().to_owned();
	let page = reader
		.transactions(&Filter {
			account_id: Some(account.clone()),
			limit: 500,
			..Filter::default()
		})
		.unwrap();
	assert_eq!(
		page.total,
		rows.iter()
			.filter(|row| row["account"]["id"] == account.as_str())
			.count()
	);
	drop(reader);

	let percent = write(
		&session,
		&folder,
		AiSnapshotOptions {
			amounts: AiSnapshotAmounts::Percent,
			left_out_account_ids: vec![account.clone()],
			..ai_snapshot_defaults()
		},
	);
	for row in all(&percent) {
		assert!(row.get("amount").is_none());
		assert_ne!(row["account"]["id"], account.as_str());
	}
	assert!(
		!percent
			.snapshot()
			.unwrap()
			.contains(&format!("\"{account}\""))
	);
}

#[test]
fn proposals_from_the_helper_report_their_state_and_refused_files_say_why() {
	let scratch = Scratch::new("status");
	let session = import(&scratch);
	let id = budget_id(&session);
	let folder = scratch.0.join("bridge").join(&id);
	let proposal = serde_json::to_string(&json!({
		"format": "veritas.proposal",
		"version": 1,
		"basedOn": { "budgetId": id, "asOf": "2026-11-13T14:02:11Z" },
		"title": "Trip",
		"changes": [{ "id": "g1", "op": "goal.create", "name": "Trip", "target": "100.00", "reason": "r" }]
	}))
	.unwrap();
	std::fs::create_dir_all(&folder).unwrap();
	veritas_bridge::view::drop_in_inbox(&folder, "helper-given-id", &proposal).unwrap();
	veritas_bridge::view::drop_in_inbox(&folder, "bad-one", "{\"format\": 3}").unwrap();
	let ingest = session
		.ingest_bridge_inbox(
			folder.join("inbox").display().to_string(),
			folder.join("refused").display().to_string(),
		)
		.unwrap();
	assert_eq!((ingest.taken, ingest.refused), (1, 1));
	let reader = write(&session, &folder, ai_snapshot_defaults());
	let taken = reader.statuses(Some("helper-given-id")).unwrap();
	assert_eq!(
		taken.len(),
		1,
		"the proposal keeps the id the helper gave the AI"
	);
	assert_eq!(taken[0].state, "pending");
	assert_eq!(
		reader.meta("pendingFromBridge").unwrap().as_deref(),
		Some("1")
	);
	let bad = reader.statuses(Some("bad-one")).unwrap();
	assert_eq!(bad[0].state, "refused");
	assert!(
		bad[0]
			.reason
			.as_deref()
			.is_some_and(|reason| !reason.is_empty())
	);
	drop(reader);

	session
		.reject_proposal_change("helper-given-id".to_owned(), "g1".to_owned())
		.unwrap();
	let reader = write(&session, &folder, ai_snapshot_defaults());
	assert_eq!(
		reader.statuses(Some("helper-given-id")).unwrap()[0].state,
		"rejected"
	);
	assert_eq!(
		reader.meta("pendingFromBridge").unwrap().as_deref(),
		Some("0")
	);
}

#[test]
fn presence_access_log_snippet_and_turning_off() {
	let scratch = Scratch::new("presence");
	let session = import(&scratch);
	let id = budget_id(&session);
	let folder = scratch.0.join("bridge").join(&id);
	let held = hold_bridge_presence(folder.display().to_string()).unwrap();
	assert!(
		matches!(
			hold_bridge_presence(folder.display().to_string()),
			Err(FfiError::ReadOnly {
				reason: ReadOnlyKind::OpenElsewhere
			})
		),
		"one window holds a budget's bridge, and the next one hears that it's held"
	);
	let lock = std::fs::File::open(folder.join(veritas_bridge::view::PRESENCE)).unwrap();
	assert!(
		lock.try_lock_shared().is_err(),
		"the helper sees the app is open"
	);
	drop(held);
	assert!(lock.try_lock_shared().is_ok(), "and sees it close");
	drop(lock);

	veritas_bridge::access::append(
		&folder,
		&veritas_bridge::access::Entry {
			at: "2026-11-13T14:05:00Z".to_owned(),
			tool: "budget_month".to_owned(),
			rows: 1,
		},
	)
	.unwrap();
	let log = bridge_access(folder.display().to_string(), 10).unwrap();
	assert_eq!(log.len(), 1);
	assert_eq!(log[0].tool, "budget_month");

	let snippet: Value = serde_json::from_str(
		&bridge_config_snippet(
			"/Applications/Veritas.app/Contents/MacOS/veritas-mcp".to_owned(),
			id.clone(),
		)
		.unwrap(),
	)
	.unwrap();
	let server = &snippet["mcpServers"][format!("veritas-{id}")];
	assert_eq!(
		server["command"],
		"/Applications/Veritas.app/Contents/MacOS/veritas-mcp"
	);
	assert_eq!(server["args"], json!(["--budget", id]));
	assert!(bridge_config_snippet("x".to_owned(), "../etc".to_owned()).is_err());

	let view = folder.join(veritas_bridge::view::VIEW_FILE);
	std::fs::create_dir_all(folder.join("inbox")).unwrap();
	std::fs::write(&view, "read model").unwrap();
	assert!(remove_bridge_view(scratch.0.join("bridge").display().to_string()).is_err());
	remove_bridge_view(folder.display().to_string()).unwrap();
	assert!(!view.exists(), "the helper has nothing to read");
	assert!(
		folder.join("inbox").exists(),
		"proposals still waiting stay"
	);
	assert_eq!(
		bridge_access(folder.display().to_string(), 10)
			.unwrap()
			.len(),
		1
	);
	remove_bridge_view(folder.display().to_string()).unwrap();

	assert!(remove_bridge_folder(scratch.0.display().to_string()).is_err());
	assert!(remove_bridge_folder(scratch.0.join("bridge").display().to_string()).is_err());
	remove_bridge_folder(folder.display().to_string()).unwrap();
	assert!(!folder.exists());
	assert!(scratch.0.join("budget").exists(), "nothing else goes");
}

#[test]
fn the_helper_sees_the_app_close_even_while_another_program_starts() {
	let scratch = Scratch::new("presence-children");
	let folder = scratch.0.join("bridge");
	let hold = || hold_bridge_presence(folder.display().to_string());
	drop(hold().unwrap());
	let lock = std::fs::File::open(folder.join(veritas_bridge::view::PRESENCE)).unwrap();
	let is_done = AtomicBool::new(false);
	let stuck = std::thread::scope(|scope| {
		scope.spawn(|| {
			for _ in 0..200 {
				let _ = std::process::Command::new("true").status();
			}
			is_done.store(true, Ordering::Relaxed);
		});
		let mut stuck = 0;
		while !is_done.load(Ordering::Relaxed) {
			drop(hold());
			stuck += usize::from(lock.try_lock_shared().is_err());
			let _ = lock.unlock();
		}
		stuck
	});
	assert_eq!(stuck, 0, "the lock outlived the app's hold on it");
}

#[test]
fn links_pipes_and_huge_files_in_the_inbox_are_set_aside_unread() {
	let scratch = Scratch::new("hostile-inbox");
	let session = import(&scratch);
	let id = budget_id(&session);
	let folder = scratch.0.join("bridge").join(&id);
	let inbox = folder.join("inbox");
	std::fs::create_dir_all(&inbox).unwrap();
	let outside = scratch.0.join("outside.json");
	let proposal = serde_json::to_string(&json!({
		"format": "veritas.proposal",
		"version": 1,
		"basedOn": { "budgetId": id, "asOf": "2026-11-13T14:02:11Z" },
		"title": "Linked",
		"changes": [{ "id": "g1", "op": "goal.create", "name": "Trip", "target": "100.00", "reason": "r" }]
	}))
	.unwrap();
	std::fs::write(&outside, &proposal).unwrap();
	std::os::unix::fs::symlink(&outside, inbox.join("link.json")).unwrap();
	let fifo = inbox.join("pipe.json");
	assert!(
		std::process::Command::new("mkfifo")
			.arg(&fifo)
			.status()
			.unwrap()
			.success()
	);
	std::fs::write(
		inbox.join("huge.json"),
		" ".repeat(veritas_bridge::proposal::MAX_BYTES + 1),
	)
	.unwrap();
	let ingest = session
		.ingest_bridge_inbox(
			inbox.display().to_string(),
			folder.join("refused").display().to_string(),
		)
		.unwrap();
	assert_eq!((ingest.taken, ingest.refused), (0, 3));
	assert!(session.proposals().unwrap().is_empty());
	assert_eq!(std::fs::read_to_string(&outside).unwrap(), proposal);
	let reason = |name: &str| {
		std::fs::read_to_string(folder.join("refused").join(format!("{name}.reason"))).unwrap()
	};
	assert_eq!(reason("link.json").trim(), "This isn't a plain file.");
	assert_eq!(reason("pipe.json").trim(), "This isn't a plain file.");
	assert!(
		reason("huge.json").contains("KB"),
		"{}",
		reason("huge.json")
	);
}

#[test]
fn the_refused_folder_keeps_only_the_newest_fifty() {
	let scratch = Scratch::new("prune");
	let session = import(&scratch);
	let folder = scratch.0.join("bridge").join(budget_id(&session));
	std::fs::create_dir_all(&folder).unwrap();
	let ingest = |count: usize, prefix: &str| {
		for n in 0..count {
			veritas_bridge::view::drop_in_inbox(&folder, &format!("{prefix}-{n:03}"), "{}")
				.unwrap();
		}
		session
			.ingest_bridge_inbox(
				folder.join("inbox").display().to_string(),
				folder.join("refused").display().to_string(),
			)
			.unwrap()
	};
	assert_eq!(ingest(30, "old").refused, 30);
	std::thread::sleep(std::time::Duration::from_millis(20));
	assert_eq!(ingest(40, "new").refused, 40);
	let names: Vec<String> = std::fs::read_dir(folder.join("refused"))
		.unwrap()
		.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
		.collect();
	let files: Vec<&String> = names
		.iter()
		.filter(|name| !name.ends_with(".reason"))
		.collect();
	assert_eq!(files.len(), 50);
	assert_eq!(names.len(), 100, "each kept file keeps its reason");
	assert_eq!(
		files.iter().filter(|name| name.starts_with("new-")).count(),
		40,
		"the newest are the ones kept"
	);
}

fn proposal_text(budget_id: &str, title: &str) -> String {
	serde_json::to_string(&json!({
		"format": "veritas.proposal",
		"version": 1,
		"basedOn": { "budgetId": budget_id, "asOf": "2026-11-13T14:02:11Z" },
		"title": title,
		"changes": [{ "id": "g1", "op": "goal.create", "name": title, "target": "100.00", "reason": "r" }]
	}))
	.unwrap()
}

/// Each way a file from the bridge can be set aside, with the one sentence
/// `proposal_status` gives the AI for it. None quotes the file or a parser.
#[test]
fn every_kind_of_set_aside_file_tells_the_ai_a_fixed_plain_reason() {
	let scratch = Scratch::new("reasons");
	let session = import(&scratch);
	let id = budget_id(&session);
	let folder = scratch.0.join("bridge").join(&id);
	let inbox = folder.join("inbox");
	std::fs::create_dir_all(&inbox).unwrap();
	let good = proposal_text(&id, "Trip");
	let with_changes = |count: usize, duplicate: bool| {
		let changes: Vec<Value> = (0..count)
			.map(|n| {
				let change_id = if duplicate { "c".to_owned() } else { format!("c{n}") };
				json!({ "id": change_id, "op": "goal.create", "name": format!("G{n}"), "target": "1.00", "reason": "r" })
			})
			.collect();
		serde_json::to_string(&json!({
			"format": "veritas.proposal",
			"version": 1,
			"basedOn": { "budgetId": id, "asOf": "2026-11-13T14:02:11Z" },
			"title": "Many",
			"changes": changes
		}))
		.unwrap()
	};
	let too_many = with_changes(101, false);
	let duplicated = with_changes(2, true);
	let none = with_changes(0, false);
	let files: Vec<(&str, Vec<u8>, &str)> = vec![
		(
			"not-text",
			vec![0xff, 0xfe, 0x00, 0x81],
			"This file isn't text.",
		),
		(
			"prose",
			b"Here are my thoughts on your budget.".to_vec(),
			"We couldn't find any suggestions in this file.",
		),
		(
			"broken",
			b"{\"format\": \"veritas.proposal\", ".to_vec(),
			"This file's suggestions aren't valid JSON.",
		),
		(
			"not-ours",
			br#"{"format": "other.thing", "version": 1}"#.to_vec(),
			"This JSON isn't a set of Veritas suggestions, because its format isn't \"veritas.proposal\".",
		),
		(
			"newer",
			br#"{"format": "veritas.proposal", "version": 9}"#.to_vec(),
			"These suggestions were written for a newer version of Veritas.",
		),
		(
			"odd-version",
			br#"{"format": "veritas.proposal", "version": "1"}"#.to_vec(),
			"We don't know the version these suggestions were written for.",
		),
		(
			"misspelled",
			serde_json::to_vec(&json!({
				"format": "veritas.proposal",
				"version": 1,
				"basedOn": { "budgetId": id, "asOf": "2026-11-13T14:02:11Z" },
				"title": "T",
				"secretFieldName": true,
				"changes": []
			}))
			.unwrap(),
			"These suggestions don't follow the format proposal_format describes.",
		),
		(
			"empty",
			none.into_bytes(),
			"The JSON in this file has no suggestions in it.",
		),
		(
			"too-many",
			too_many.into_bytes(),
			"We read at most 100 suggestions at a time, and this file has more. Send fewer.",
		),
		(
			"duplicated",
			duplicated.into_bytes(),
			"Two suggestions in this file have the same id.",
		),
		(
			"other-budget",
			proposal_text("someone-elses-budget", "Elsewhere").into_bytes(),
			"These suggestions were made for a different budget.",
		),
		("first", good.clone().into_bytes(), ""),
	];
	for (name, bytes, _) in &files {
		std::fs::write(inbox.join(format!("{name}.json")), bytes).unwrap();
	}
	let ingest = |session: &Session| {
		session
			.ingest_bridge_inbox(
				inbox.display().to_string(),
				folder.join("refused").display().to_string(),
			)
			.unwrap()
	};
	assert_eq!(ingest(&session).taken, 1);
	std::fs::write(inbox.join("again.json"), &good).unwrap();
	assert_eq!(ingest(&session).refused, 1);

	let reader = write(&session, &folder, ai_snapshot_defaults());
	let reason = |name: &str| {
		let rows = reader.statuses(Some(name)).unwrap();
		assert_eq!(rows.len(), 1, "{name}");
		assert_eq!(rows[0].state, "refused", "{name}");
		rows[0].reason.clone().unwrap()
	};
	for (name, _, expected) in files.iter().filter(|(name, _, _)| *name != "first") {
		assert_eq!(reason(name), *expected, "{name}");
	}
	assert_eq!(
		reason("again"),
		"These suggestions are already waiting for review."
	);
	drop(reader);

	std::fs::write(
		folder.join("refused").join("prose.json.reason"),
		"This suggestion can't be read: unknown field `secretFieldName`.\n",
	)
	.unwrap();
	let reader = write(&session, &folder, ai_snapshot_defaults());
	assert_eq!(
		reader.statuses(Some("prose")).unwrap()[0].reason.as_deref(),
		Some("We set this file aside."),
		"a reason file changed by hand is never passed on"
	);
}

#[test]
fn twenty_waiting_proposals_set_the_next_file_aside_with_a_fixed_reason() {
	let scratch = Scratch::new("cap");
	let session = import(&scratch);
	let id = budget_id(&session);
	let folder = scratch.0.join("bridge").join(&id);
	let inbox = folder.join("inbox");
	std::fs::create_dir_all(&inbox).unwrap();
	for n in 0..=20 {
		std::fs::write(
			inbox.join(format!("p{n:02}.json")),
			proposal_text(&id, &format!("Trip {n}")),
		)
		.unwrap();
	}
	let ingest = session
		.ingest_bridge_inbox(
			inbox.display().to_string(),
			folder.join("refused").display().to_string(),
		)
		.unwrap();
	assert_eq!((ingest.taken, ingest.refused), (20, 1));
	let reader = write(&session, &folder, ai_snapshot_defaults());
	assert_eq!(
		reader.statuses(Some("p20")).unwrap()[0].reason.as_deref(),
		Some(
			"20 sets of suggestions from AI apps are already waiting, which is as many as we hold. Send this one after some are approved or dismissed."
		)
	);
}

/// A window that can't write leaves every inbox file where it is, for the
/// window that can, and says why. Nothing goes to `refused/`.
#[test]
fn a_read_only_session_leaves_the_inbox_alone() {
	let scratch = Scratch::new("read-only-inbox");
	let writable = import(&scratch);
	let id = budget_id(&writable);
	let folder = scratch.0.join("bridge").join(&id);
	let inbox = folder.join("inbox");
	std::fs::create_dir_all(&inbox).unwrap();
	let second = block_on(Session::open(
		scratch.0.join("budget").display().to_string(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	std::fs::write(inbox.join("waiting.json"), proposal_text(&id, "Trip")).unwrap();
	std::fs::write(inbox.join("broken.json"), "not a proposal").unwrap();

	let refused = folder.join("refused");
	let error = second
		.ingest_bridge_inbox(inbox.display().to_string(), refused.display().to_string())
		.unwrap_err();
	assert!(error.to_string().contains("read-only"), "{error}");
	assert!(inbox.join("waiting.json").exists());
	assert!(
		inbox.join("broken.json").exists(),
		"no file is read or set aside before the read-only check"
	);
	assert!(!refused.exists() || std::fs::read_dir(&refused).unwrap().next().is_none());

	let ingest = writable
		.ingest_bridge_inbox(inbox.display().to_string(), refused.display().to_string())
		.unwrap();
	assert_eq!((ingest.taken, ingest.refused), (1, 1));
}

/// A pass that hits an error partway still reports the files it took before
/// it, so the app shows them. The file it stopped at stays in the inbox and
/// the next pass reports the error.
#[test]
fn an_ingest_that_stops_partway_reports_the_files_it_took() {
	let scratch = Scratch::new("partway-inbox");
	let session = import(&scratch);
	let id = budget_id(&session);
	let folder = scratch.0.join("bridge").join(&id);
	let inbox = folder.join("inbox");
	std::fs::create_dir_all(&inbox).unwrap();
	let refused = folder.join("refused");
	std::fs::write(&refused, "a file where the refused folder goes").unwrap();
	std::fs::write(inbox.join("a-trip.json"), proposal_text(&id, "Trip")).unwrap();
	std::fs::write(inbox.join("b-broken.json"), "not a proposal").unwrap();

	let ingest = session
		.ingest_bridge_inbox(inbox.display().to_string(), refused.display().to_string())
		.unwrap();
	assert_eq!((ingest.taken, ingest.refused), (1, 0));
	assert!(!ingest.change.entities.is_empty());
	assert!(!inbox.join("a-trip.json").exists());
	assert!(inbox.join("b-broken.json").exists());

	assert!(
		session
			.ingest_bridge_inbox(inbox.display().to_string(), refused.display().to_string())
			.is_err()
	);
	assert!(inbox.join("b-broken.json").exists());
}

#[test]
fn a_folder_the_sandbox_refuses_is_a_file_error_not_another_window() {
	use std::os::unix::fs::PermissionsExt;
	let scratch = Scratch::new("refused-folder");
	let locked = scratch.0.join("locked");
	std::fs::create_dir_all(&locked).unwrap();
	std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o500)).unwrap();
	let held = hold_bridge_presence(locked.join("budget").display().to_string());
	std::fs::set_permissions(&locked, std::fs::Permissions::from_mode(0o700)).unwrap();
	assert!(matches!(held.err(), Some(FfiError::Io { .. })));
}
