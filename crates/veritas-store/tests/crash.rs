//! PLAN §6.6's crash harness on the native working copy (R-REL-1): a child
//! process commits two-row commands, and now and then saves a document, while
//! the parent SIGKILLs it at random moments. Every reopen must find the
//! working copy sound and writable, holding the last committed command or the
//! one in flight, never half of one, and every save the child finished must
//! load with the value it was saved at. `cargo test` runs 25 kills; set
//! VERITAS_CRASH_KILLS=1000 for the full run.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::time::Duration;

use common::*;
use veritas_domain::*;
use veritas_store::{Checked, WorkingCopy, load_document, write_document};

const CRASH_DIR: &str = "VERITAS_CRASH_DIR";

fn working_copy_path(dir: &Path) -> PathBuf {
	dir.join("working.veritas-wc")
}

fn saves(dir: &Path) -> PathBuf {
	dir.join("saves")
}

fn target_month() -> YearMonth {
	month(2027, 3)
}

/// The value both rows of the last command hold, or `None` if they disagree,
/// which would mean a command landed in half.
fn value(data: &BudgetData) -> Option<i64> {
	let named = data.accounts[&AccountId::new("acct-1")]
		.name
		.strip_prefix("Edit ")
		.and_then(|n| n.parse::<i64>().ok())
		.unwrap_or(0);
	let budgeted = data
		.budget_cells
		.get(&(target_month(), CategoryId::new("cat-1")))
		.map_or(0, |cell| cell.budgeted.minor());
	(named == budgeted).then_some(named)
}

fn set_to(copy: &mut WorkingCopy, data: &mut BudgetData, n: i64) {
	let mut renamed = data.accounts[&AccountId::new("acct-1")].clone();
	renamed.name = format!("Edit {n}");
	let rows = [
		Row::Account(renamed),
		Row::BudgetCell(BudgetCell {
			month: target_month(),
			category: CategoryId::new("cat-1"),
			budgeted: money(n),
			carryover: false,
			goal: None,
			long_goal: false,
		}),
	];
	let mut tx = Store::begin(copy).unwrap();
	let mut changes = Vec::new();
	for row in rows {
		let change = Change::put(data, row);
		tx.apply(&change).unwrap();
		changes.push(change);
	}
	tx.commit().unwrap();
	for change in changes {
		change.apply(data);
	}
}

fn say(line: &str) {
	println!("\ncrash-{line}");
	std::io::stdout().flush().unwrap();
}

#[test]
#[ignore = "helper process, spawned and killed by the crash harness"]
fn edit_and_save_until_killed() {
	let Some(dir) = std::env::var_os(CRASH_DIR) else {
		return;
	};
	let dir = PathBuf::from(dir);
	let mut copy = WorkingCopy::open(&working_copy_path(&dir)).unwrap();
	let mut data = copy.load().unwrap();
	let mut current = value(&data).expect("the two rows agree");
	say(&format!("ready {current}"));
	let mut step: u64 = 0;
	loop {
		step += 1;
		if step.is_multiple_of(7) {
			let document = saves(&dir).join(format!("save-{current}-{step}.veritas"));
			let saved = write_document(&copy, &document, "Mac").unwrap();
			copy.record_saved(&saved).unwrap();
			say(&format!("saved {current} {}", document.display()));
			continue;
		}
		let next = current + 1;
		say(&format!("next {next}"));
		set_to(&mut copy, &mut data, next);
		current = next;
		say(&format!("committed {current}"));
	}
}

/// What the child said before it died.
struct Heard {
	committed: i64,
	in_flight: i64,
	saved: Vec<(i64, PathBuf)>,
}

fn run_and_kill(dir: &Path, delay: Duration) -> Heard {
	let mut child = Command::new(std::env::current_exe().unwrap())
		.args([
			"--exact",
			"edit_and_save_until_killed",
			"--ignored",
			"--nocapture",
			"--test-threads=1",
		])
		.env(CRASH_DIR, dir)
		.stdin(Stdio::null())
		.stdout(Stdio::piped())
		.stderr(Stdio::null())
		.spawn()
		.unwrap();
	let stdout = child.stdout.take().unwrap();
	let (ready, started) = mpsc::channel();
	let reader = std::thread::spawn(move || {
		let mut heard: Option<Heard> = None;
		for line in BufReader::new(stdout).lines().map_while(Result::ok) {
			let Some(event) = line.strip_prefix("crash-") else {
				continue;
			};
			let mut words = event.splitn(3, ' ');
			let kind = words.next().unwrap();
			let n: i64 = words.next().unwrap().parse().unwrap();
			match kind {
				"ready" => {
					heard = Some(Heard {
						committed: n,
						in_flight: n,
						saved: Vec::new(),
					});
					let _ = ready.send(());
				}
				"next" => heard.as_mut().unwrap().in_flight = n,
				"committed" => {
					let heard = heard.as_mut().unwrap();
					heard.committed = n;
					heard.in_flight = n;
				}
				"saved" => heard
					.as_mut()
					.unwrap()
					.saved
					.push((n, PathBuf::from(words.next().unwrap()))),
				other => panic!("unexpected event {other}"),
			}
		}
		heard
	});
	if started.recv_timeout(Duration::from_secs(60)).is_err() {
		let _ = child.kill();
		panic!("the editing process never opened the working copy");
	}
	std::thread::sleep(delay);
	child.kill().unwrap();
	child.wait().unwrap();
	reader.join().unwrap().unwrap()
}

/// A small xorshift, so each run kills at the same moments.
struct Moments(u64);

impl Moments {
	fn next_delay(&mut self) -> Duration {
		self.0 ^= self.0 << 13;
		self.0 ^= self.0 >> 7;
		self.0 ^= self.0 << 17;
		Duration::from_micros(self.0 % 60_000)
	}
}

#[test]
fn a_killed_writer_never_damages_the_working_copy_or_loses_a_commit_r_rel_1() {
	let kills: usize = std::env::var("VERITAS_CRASH_KILLS")
		.ok()
		.and_then(|kills| kills.parse().ok())
		.unwrap_or(25);
	let scratch = Scratch::new("crash");
	drop(working_copy(&scratch, &every_map()));
	std::fs::create_dir(saves(&scratch.0)).unwrap();
	let mut moments = Moments(0x9E37_79B9_7F4A_7C15);
	let (mut highest, mut saves_checked) = (0, 0);

	for kill in 0..kills {
		let heard = run_and_kill(&scratch.0, moments.next_delay());

		let mut copy = WorkingCopy::open(&working_copy_path(&scratch.0))
			.unwrap_or_else(|error| panic!("kill {kill}: the working copy won't open: {error}"));
		assert_eq!(
			copy.integrity_check().unwrap(),
			Vec::<String>::new(),
			"kill {kill}"
		);
		let mut data = copy.load().unwrap();
		let found = value(&data).unwrap_or_else(|| panic!("kill {kill}: a command landed in half"));
		assert!(
			found == heard.committed || found == heard.in_flight,
			"kill {kill}: found {found}, but {} was committed and {} in flight",
			heard.committed,
			heard.in_flight
		);
		copy.header()
			.unwrap_or_else(|error| panic!("kill {kill}: {error}"));

		for (n, document) in &heard.saved {
			let target = scratch.join(&format!("loaded-{kill}-{saves_checked}"));
			let loaded = match load_document(document, &target).unwrap() {
				Checked::Valid(loaded) => loaded,
				Checked::Refused(refusal) => {
					panic!("kill {kill}: a finished save is refused: {refusal}")
				}
			};
			assert_eq!(
				value(&loaded.data),
				Some(*n),
				"kill {kill}: {}",
				document.display()
			);
			saves_checked += 1;
		}

		set_to(&mut copy, &mut data, found + 1);
		drop(copy);
		let reopened = WorkingCopy::open(&working_copy_path(&scratch.0)).unwrap();
		assert_eq!(
			value(&reopened.load().unwrap()),
			Some(found + 1),
			"kill {kill}: an edit after recovery was lost"
		);
		highest = highest.max(found + 1);
	}
	assert!(highest > 0, "no command committed before a kill");
	eprintln!(
		"native crash harness: {kills} kills, the working copy reached edit {highest}, {saves_checked} finished saves loaded"
	);
}
