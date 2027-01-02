use std::fmt;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock};

use crate::CoreError;

/// How many times a listener hears about one piece of work, at most.
const REPORTS: u64 = 200;

/// How far long work has got, in rows it has gone over. Work that goes over
/// every row more than once counts each time.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Progress {
	pub done: u64,
	pub total: u64,
}

/// Hears how far work has got, on the thread that does it. Work whose size
/// isn't known yet says nothing.
pub trait ProgressListener: Send + Sync {
	fn moved(&self, progress: Progress);
}

#[derive(Default)]
struct Meter {
	listener: OnceLock<Arc<dyn ProgressListener>>,
	total: OnceLock<u64>,
	done: AtomicU64,
	told: AtomicU64,
}

impl fmt::Debug for Meter {
	fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
		f.debug_struct("Meter")
			.field("total", &self.total.get())
			.field("done", &self.done)
			.finish_non_exhaustive()
	}
}

/// Asks long work (import, create, export) to stop, and hears how far it has
/// got. The work checks it as it goes and just before its one visible step,
/// the rename into place, so a cancelled run leaves nothing behind. After
/// that step it finishes regardless.
#[derive(Clone, Debug, Default)]
pub struct CancelToken {
	cancelled: Arc<AtomicBool>,
	checks: Arc<AtomicUsize>,
	cancel_after: Option<usize>,
	meter: Arc<Meter>,
}

impl CancelToken {
	/// A token that cancels itself once the work has looked at it `checks` times, so a test can stop work in the middle of a loop.
	#[doc(hidden)]
	pub fn cancelling_after(checks: usize) -> Self {
		Self {
			cancel_after: Some(checks),
			..Self::default()
		}
	}

	/// How many times the work has looked at this token.
	#[doc(hidden)]
	pub fn checks_made(&self) -> usize {
		self.checks.load(Ordering::SeqCst)
	}

	pub fn cancel(&self) {
		self.cancelled.store(true, Ordering::SeqCst);
	}

	pub fn is_cancelled(&self) -> bool {
		self.cancelled.load(Ordering::SeqCst)
	}

	/// Whether to stop, counted in [`Self::checks_made`]: work calls this
	/// as it goes.
	pub fn check(&self) -> Result<(), CoreError> {
		let made = self.checks.fetch_add(1, Ordering::SeqCst);
		if self.cancel_after.is_some_and(|limit| made >= limit) {
			self.cancel();
		}
		if self.is_cancelled() {
			Err(CoreError::Cancelled)
		} else {
			Ok(())
		}
	}

	/// Who hears about this work. Only the first listener is kept.
	pub fn report_to(&self, listener: Arc<dyn ProgressListener>) {
		let _ = self.meter.listener.set(listener);
	}

	/// Says how many rows the work goes over, once that is known. Only the
	/// first answer counts, so the total never moves.
	pub fn expect(&self, total: u64) {
		if self.meter.total.set(total).is_ok() && total > 0 {
			self.tell(0, total);
		}
	}

	/// Counts `rows` more as done, and stops the work if it was cancelled.
	pub fn advance(&self, rows: u64) -> Result<(), CoreError> {
		self.check()?;
		let Some(&total) = self.meter.total.get() else {
			return Ok(());
		};
		let before = self.meter.done.load(Ordering::Relaxed);
		let done = before.saturating_add(rows).min(total);
		if done == before {
			return Ok(());
		}
		self.meter.done.store(done, Ordering::Relaxed);
		let told = self.meter.told.load(Ordering::Relaxed);
		if done == total || done - told >= (total / REPORTS).max(1) {
			self.tell(done, total);
		}
		Ok(())
	}

	/// One pass that counts as `rows`, over `items` of anything.
	pub fn pass(&self, rows: u64, items: usize) -> Pass<'_> {
		Pass {
			token: self,
			rows,
			items: items as u64,
			seen: 0,
			given: 0,
		}
	}

	/// The last pass: whatever hasn't been counted yet, over `items`. Work
	/// that never said its size is as long as this pass.
	pub fn last_pass(&self, items: usize) -> Pass<'_> {
		let total = *self.meter.total.get_or_init(|| items as u64);
		let done = self.meter.done.load(Ordering::Relaxed);
		if done == 0 && total > 0 {
			self.tell(0, total);
		}
		self.pass(total - done, items)
	}

	fn tell(&self, done: u64, total: u64) {
		self.meter.told.store(done, Ordering::Relaxed);
		if let Some(listener) = self.meter.listener.get() {
			listener.moved(Progress { done, total });
		}
	}
}

/// Spreads a pass's rows over the items it goes through.
pub struct Pass<'a> {
	token: &'a CancelToken,
	rows: u64,
	items: u64,
	seen: u64,
	given: u64,
}

impl Pass<'_> {
	pub fn step(&mut self) -> Result<(), CoreError> {
		self.seen = (self.seen + 1).min(self.items);
		let reached = u128::from(self.rows) * u128::from(self.seen) / u128::from(self.items.max(1));
		self.move_to(u64::try_from(reached).unwrap_or(self.rows))
	}

	/// Counts what is left of the pass: items it skipped, or had none of.
	pub fn finish(mut self) -> Result<(), CoreError> {
		self.move_to(self.rows)
	}

	fn move_to(&mut self, reached: u64) -> Result<(), CoreError> {
		let more = reached - self.given;
		self.given = reached;
		self.token.advance(more)
	}
}

#[cfg(test)]
mod tests {
	use std::sync::Mutex;

	use super::*;

	#[derive(Default)]
	struct Heard(Mutex<Vec<(u64, u64)>>);

	impl ProgressListener for Heard {
		fn moved(&self, progress: Progress) {
			self.0.lock().unwrap().push((progress.done, progress.total));
		}
	}

	fn listening() -> (CancelToken, Arc<Heard>) {
		let (token, heard) = (CancelToken::default(), Arc::new(Heard::default()));
		token.report_to(heard.clone());
		(token, heard)
	}

	#[test]
	fn nothing_is_said_until_the_size_is_known() {
		let (token, heard) = listening();
		token.advance(5).unwrap();
		assert!(heard.0.lock().unwrap().is_empty());
		token.expect(3);
		token.expect(9);
		for _ in 0..4 {
			token.advance(1).unwrap();
		}
		assert_eq!(*heard.0.lock().unwrap(), [(0, 3), (1, 3), (2, 3), (3, 3)]);
	}

	#[test]
	fn a_long_job_is_said_in_steps_and_always_ends_at_the_total() {
		let (token, heard) = listening();
		token.expect(100_001);
		for _ in 0..100_001 {
			token.advance(1).unwrap();
		}
		let heard = heard.0.lock().unwrap();
		assert!(heard.len() <= REPORTS as usize + 2, "{}", heard.len());
		assert_eq!(heard.last(), Some(&(100_001, 100_001)));
		assert!(heard.windows(2).all(|pair| pair[0].0 < pair[1].0));
	}

	#[test]
	fn a_pass_counts_its_rows_however_many_items_it_has() {
		for items in [0_usize, 1, 3, 7, 40] {
			let (token, heard) = listening();
			token.expect(20);
			let mut pass = token.pass(10, items);
			for _ in 0..items {
				pass.step().unwrap();
			}
			pass.finish().unwrap();
			assert_eq!(heard.0.lock().unwrap().last(), Some(&(10, 20)), "{items}");
			let mut last = token.last_pass(items);
			for _ in 0..items {
				last.step().unwrap();
			}
			last.finish().unwrap();
			assert_eq!(heard.0.lock().unwrap().last(), Some(&(20, 20)), "{items}");
		}
	}

	#[test]
	fn a_cancelled_token_stops_the_count() {
		let (token, heard) = listening();
		token.expect(3);
		token.advance(1).unwrap();
		token.cancel();
		assert!(matches!(token.advance(1), Err(CoreError::Cancelled)));
		assert_eq!(*heard.0.lock().unwrap(), [(0, 3), (1, 3)]);
	}
}
