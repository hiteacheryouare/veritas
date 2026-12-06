//! The storage-neutral pieces every backing store shares. Actual's physical format lives in `veritas-actual` (D85).

use veritas_domain::ReadOnlyReason;

/// Whether Veritas may write a budget. A read-only budget is opened without
/// any write, so it isn't switched to WAL, adopted or edited.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Access {
	ReadWrite,
	ReadOnly(ReadOnlyReason),
}

/// An id in the shape Actual generates: a lowercase UUIDv4.
pub fn new_id() -> String {
	uuid::Uuid::new_v4().to_string()
}
