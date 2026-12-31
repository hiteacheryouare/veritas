#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! The helper started exactly as Magic Money's snippet starts it,
//! with no `--root`, finds the read model the app wrote in the shared folder
//! of the person's home, from inside its sandbox container or outside it.

use std::future::Future;
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_ffi::{
	CancelToken, Month, Session, ai_snapshot_defaults, bridge_config_snippet, hold_bridge_presence,
};

const TODAY: &str = "2026-11-13";
const AS_OF: &str = "2026-11-13T14:02:11Z";
const HELPER: &str = env!("CARGO_BIN_EXE_veritas-mcp");
const SHARED: &str = "Library/Application Support/Veritas Bridge";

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
			"mcp-shared-{label}-{}-{}",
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

/// The app's side: the budget open, sharing on, the read model written into
/// `<home>/Library/Application Support/Veritas Bridge/bridge/<id>`.
fn app_sharing(scratch: &Scratch) -> (Arc<Session>, String, PathBuf) {
	let zip =
		Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/all-features.zip");
	let session = block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.0.join("budget").display().to_string(),
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	session
		.budget_month(
			Month {
				year: 2026,
				month: 11,
			},
			TODAY.to_owned(),
		)
		.unwrap();
	let id = session.budget_id().unwrap().unwrap();
	let home = scratch.0.join("home");
	let folder = home.join(SHARED).join("bridge").join(&id);
	std::fs::create_dir_all(&folder).unwrap();
	session
		.write_bridge_view(
			folder.display().to_string(),
			ai_snapshot_defaults(),
			TODAY.to_owned(),
			AS_OF.to_owned(),
		)
		.unwrap();
	(session, id, home)
}

/// What an AI app runs from the snippet the person pasted.
fn snippet_command(id: &str) -> (String, Vec<String>) {
	let snippet: Value =
		serde_json::from_str(&bridge_config_snippet(HELPER.to_owned(), id.to_owned()).unwrap())
			.unwrap();
	let server = &snippet["mcpServers"][format!("veritas-{id}")];
	let args = server["args"]
		.as_array()
		.unwrap()
		.iter()
		.map(|arg| arg.as_str().unwrap().to_owned())
		.collect();
	(server["command"].as_str().unwrap().to_owned(), args)
}

fn accounts_through_the_helper(command: &str, args: &[String], home: &Path) -> Value {
	let mut child = Command::new(command)
		.args(args)
		.env("HOME", home)
		.stdin(Stdio::piped())
		.stdout(Stdio::piped())
		.stderr(Stdio::piped())
		.spawn()
		.unwrap();
	let mut input = child.stdin.take().unwrap();
	let mut output = BufReader::new(child.stdout.take().unwrap());
	let mut call = |id: u64, method: &str, params: Value| -> Value {
		writeln!(
			input,
			"{}",
			json!({ "jsonrpc": "2.0", "id": id, "method": method, "params": params })
		)
		.unwrap();
		input.flush().unwrap();
		loop {
			let mut line = String::new();
			assert!(
				output.read_line(&mut line).unwrap() > 0,
				"the helper hung up"
			);
			let message: Value = serde_json::from_str(&line).unwrap();
			if message["id"] == id {
				return message;
			}
		}
	};
	call(
		1,
		"initialize",
		json!({
			"protocolVersion": "2025-11-25",
			"capabilities": {},
			"clientInfo": { "name": "shared-folder", "version": "1.0.0" }
		}),
	);
	let answer = call(
		2,
		"tools/call",
		json!({ "name": "accounts", "arguments": {} }),
	);
	drop(input);
	child.wait().unwrap();
	answer
}

#[test]
fn the_pasted_snippet_finds_the_budget_with_no_root_given() {
	let scratch = Scratch::new("snippet");
	let (_session, id, home) = app_sharing(&scratch);
	let _window = hold_bridge_presence(
		home.join(SHARED)
			.join("bridge")
			.join(&id)
			.display()
			.to_string(),
	)
	.unwrap();
	let (command, args) = snippet_command(&id);
	assert_eq!(command, HELPER);
	assert_eq!(
		args,
		["--budget", id.as_str()],
		"no folder in the snippet, so a moved bridge needs no new setup"
	);

	let sandboxed = home.join("Library/Containers/app.veritas.Veritas.mcp/Data");
	for (label, as_home) in [
		("outside the sandbox", &home),
		("inside its container", &sandboxed),
	] {
		let answer = accounts_through_the_helper(&command, &args, as_home);
		assert!(answer.get("error").is_none(), "{label}: {answer}");
		assert_ne!(
			answer["result"]["isError"],
			json!(true),
			"{label}: {answer}"
		);
		let text = answer["result"]["content"][0]["text"]
			.as_str()
			.unwrap_or_default();
		assert!(
			text.contains("Checking"),
			"{label}: the budget's accounts came back: {text}"
		);
	}
}

#[test]
fn a_read_model_left_in_the_old_app_group_is_not_read() {
	a_read_model_left_in_an_old_folder_is_not_read(
		"old-group",
		"Library/Group Containers/app.veritas",
	);
}

/// Before the bridge had a folder of its own, the grant covered all of
/// `Application Support/Veritas`.
#[test]
fn a_read_model_left_in_the_old_shared_folder_is_not_read() {
	a_read_model_left_in_an_old_folder_is_not_read(
		"old-shared",
		"Library/Application Support/Veritas",
	);
}

fn a_read_model_left_in_an_old_folder_is_not_read(name: &str, folder: &str) {
	let scratch = Scratch::new(name);
	let (session, id, home) = app_sharing(&scratch);
	std::fs::remove_dir_all(home.join(SHARED)).unwrap();
	let old = home.join(folder).join("bridge").join(&id);
	std::fs::create_dir_all(&old).unwrap();
	session
		.write_bridge_view(
			old.display().to_string(),
			ai_snapshot_defaults(),
			TODAY.to_owned(),
			AS_OF.to_owned(),
		)
		.unwrap();
	let (command, args) = snippet_command(&id);
	let output = Command::new(command)
		.args(&args)
		.env("HOME", &home)
		.stdin(Stdio::null())
		.output()
		.unwrap();
	assert!(!output.status.success());
	assert_eq!(
		String::from_utf8_lossy(&output.stderr).trim(),
		format!(
			"AI apps can't read budget {id} because access is off. To turn it on, open that budget in Veritas and go to Magic Money."
		)
	);
}
