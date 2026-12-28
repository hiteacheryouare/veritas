//! The statement packets and sidebar pins a budget keeps, exactly as the app
//! wrote them.

use veritas_session::Backend;

use crate::FfiError;
use crate::session::{Core, Session};

/// v83. `content` is the app's own JSON.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct StatementPacketText {
	pub year: i32,
	pub content: String,
}

impl<B: Backend> Core<B> {
	pub(crate) fn statement_packets(&self) -> Result<Vec<StatementPacketText>, FfiError> {
		self.call(|session| {
			let packets = &session.data()?.statement_packets;
			Ok(packets
				.iter()
				.map(|(year, content)| StatementPacketText {
					year: *year,
					content: content.clone(),
				})
				.collect())
		})
	}

	pub(crate) fn pins(&self) -> Result<Vec<String>, FfiError> {
		self.call(|session| Ok(veritas_session::packets::pins(session.data()?)))
	}
}

#[uniffi::export]
impl Session {
	/// v83. By statement year.
	pub fn statement_packets(&self) -> Result<Vec<StatementPacketText>, FfiError> {
		self.core.statement_packets()
	}

	/// v83. Everything pinned to the sidebar, in order.
	pub fn pins(&self) -> Result<Vec<String>, FfiError> {
		self.core.pins()
	}
}
