#![allow(
	dead_code,
	reason = "each test crate includes this file and uses only part of it"
)]

//! Child processes and budget locks, for the tests in one binary that run on
//! parallel threads. Include it with
//! `#[path = "support/children.rs"] mod children;`.

use std::io::{self, Read};
use std::process::{Child, Command, Output, Stdio};
use std::sync::{PoisonError, RwLock};
use std::thread;
use std::time::{Duration, Instant};

/// From fork to exec a child process holds a copy of every file this process
/// has open, and a budget's lock isn't released until every copy closes. So
/// children start under the read side, and opening a budget this process
/// closed takes the write side, which waits for every child mid-spawn to exec.
/// Every test that reopens a budget it needs to write must open it through
/// `while_no_child_starts`, and every child must start through `output`.
static STARTING_CHILDREN: RwLock<()> = RwLock::new(());

/// `command.output()`, started where `while_no_child_starts` waits for it.
pub fn output(command: &mut Command) -> io::Result<Output> {
	spawn(command)?.wait_with_output()
}

/// `output`, except that a child still running after `limit` is killed and
/// `None` comes back.
pub fn output_within(command: &mut Command, limit: Duration) -> io::Result<Option<Output>> {
	let mut child = spawn(command)?;
	let drain = |pipe: Option<Box<dyn Read + Send>>| {
		thread::spawn(move || {
			let mut bytes = Vec::new();
			if let Some(mut pipe) = pipe {
				let _ = pipe.read_to_end(&mut bytes);
			}
			bytes
		})
	};
	let stdout = drain(child.stdout.take().map(|pipe| Box::new(pipe) as _));
	let stderr = drain(child.stderr.take().map(|pipe| Box::new(pipe) as _));
	let deadline = Instant::now() + limit;
	let status = loop {
		if let Some(status) = child.try_wait()? {
			break Some(status);
		}
		if Instant::now() >= deadline {
			child.kill()?;
			child.wait()?;
			break None;
		}
		thread::sleep(Duration::from_millis(50));
	};
	let stdout = stdout.join().unwrap_or_default();
	let stderr = stderr.join().unwrap_or_default();
	Ok(status.map(|status| Output {
		status,
		stdout,
		stderr,
	}))
}

fn spawn(command: &mut Command) -> io::Result<Child> {
	let _starting = STARTING_CHILDREN
		.read()
		.unwrap_or_else(PoisonError::into_inner);
	command
		.stdin(Stdio::null())
		.stdout(Stdio::piped())
		.stderr(Stdio::piped())
		.spawn()
}

/// Runs `work` while no child process is starting, so no other test's child
/// holds a copy of a lock that `work` takes. Never start a child inside it:
/// the lock isn't reentrant, and the test would hang.
pub fn while_no_child_starts<T>(work: impl FnOnce() -> T) -> T {
	let _quiet = STARTING_CHILDREN
		.write()
		.unwrap_or_else(PoisonError::into_inner);
	work()
}
