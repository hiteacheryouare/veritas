use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

use veritas_domain::CoreError;

/// Asks long work (import, create, export) to stop. The work checks it just
/// before its one visible step, the rename into place, so a cancelled run
/// leaves nothing behind. After that step it finishes regardless.
#[derive(Clone, Debug, Default)]
pub struct CancelToken {
	cancelled: Arc<AtomicBool>,
	checks: Arc<AtomicUsize>,
	cancel_after: Option<usize>,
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
}
