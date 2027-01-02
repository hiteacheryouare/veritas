//! The statement packets and sidebar pins a budget keeps.

use veritas_domain::CoreError;
use veritas_session::{Backend, packets as core};

use crate::FfiError;
use crate::session::{Core, Session};

/// v97. In the order the statements build on each other.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, uniffi::Enum)]
pub enum PacketStatement {
	IncomeStatement,
	OwnersEquity,
	BalanceSheet,
	CashFlow,
}

/// v97. What a page of a statement packet prints. `card` is a dashboard
/// card's id, and `title` what it was called when it was added.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum StoredPageContent {
	Preface { text: String },
	Statement { statement: PacketStatement },
	Custom { title: String, text: String },
	DashboardCard { card: String, title: String },
	Sankey,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct StoredPage {
	pub id: String,
	pub content: StoredPageContent,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct StoredNote {
	pub statement: PacketStatement,
	pub text: String,
}

/// v97. A statement packet. `notes` has at most one for each statement; the
/// last one given wins.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct StoredPacket {
	pub pages: Vec<StoredPage>,
	pub notes: Vec<StoredNote>,
}

/// v97. The packet of one statement year.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct YearPacket {
	pub year: i32,
	pub packet: StoredPacket,
}

/// v97. By statement year. `unread` are the years whose packet a newer
/// Veritas wrote in a way this one can't read. Saving over one is refused.
#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct StatementPackets {
	pub packets: Vec<YearPacket>,
	pub unread: Vec<i32>,
}

impl From<core::PacketStatement> for PacketStatement {
	fn from(statement: core::PacketStatement) -> Self {
		match statement {
			core::PacketStatement::IncomeStatement => PacketStatement::IncomeStatement,
			core::PacketStatement::OwnersEquity => PacketStatement::OwnersEquity,
			core::PacketStatement::BalanceSheet => PacketStatement::BalanceSheet,
			core::PacketStatement::CashFlow => PacketStatement::CashFlow,
		}
	}
}

impl From<PacketStatement> for core::PacketStatement {
	fn from(statement: PacketStatement) -> Self {
		match statement {
			PacketStatement::IncomeStatement => core::PacketStatement::IncomeStatement,
			PacketStatement::OwnersEquity => core::PacketStatement::OwnersEquity,
			PacketStatement::BalanceSheet => core::PacketStatement::BalanceSheet,
			PacketStatement::CashFlow => core::PacketStatement::CashFlow,
		}
	}
}

impl From<core::PacketContent> for StoredPageContent {
	fn from(content: core::PacketContent) -> Self {
		match content {
			core::PacketContent::Preface { text } => StoredPageContent::Preface { text },
			core::PacketContent::Statement { statement } => StoredPageContent::Statement {
				statement: statement.into(),
			},
			core::PacketContent::Custom { title, text } => {
				StoredPageContent::Custom { title, text }
			}
			core::PacketContent::DashboardCard { card, title } => {
				StoredPageContent::DashboardCard { card, title }
			}
			core::PacketContent::Sankey {} => StoredPageContent::Sankey,
		}
	}
}

impl From<&StoredPageContent> for core::PacketContent {
	fn from(content: &StoredPageContent) -> Self {
		match content.clone() {
			StoredPageContent::Preface { text } => core::PacketContent::Preface { text },
			StoredPageContent::Statement { statement } => core::PacketContent::Statement {
				statement: statement.into(),
			},
			StoredPageContent::Custom { title, text } => {
				core::PacketContent::Custom { title, text }
			}
			StoredPageContent::DashboardCard { card, title } => {
				core::PacketContent::DashboardCard { card, title }
			}
			StoredPageContent::Sankey => core::PacketContent::Sankey {},
		}
	}
}

impl From<core::StatementPacket> for StoredPacket {
	fn from(packet: core::StatementPacket) -> Self {
		StoredPacket {
			pages: packet
				.pages
				.into_iter()
				.map(|page| StoredPage {
					id: page.id,
					content: page.content.into(),
				})
				.collect(),
			notes: packet
				.notes
				.into_iter()
				.map(|(statement, text)| StoredNote {
					statement: statement.into(),
					text,
				})
				.collect(),
		}
	}
}

impl From<&StoredPacket> for core::StatementPacket {
	fn from(packet: &StoredPacket) -> Self {
		core::StatementPacket {
			pages: packet
				.pages
				.iter()
				.map(|page| core::PacketPage {
					id: page.id.clone(),
					content: (&page.content).into(),
				})
				.collect(),
			notes: packet
				.notes
				.iter()
				.map(|note| (note.statement.into(), note.text.clone()))
				.collect(),
		}
	}
}

pub(crate) fn rows(
	data: &veritas_domain::BudgetData,
	year: i32,
	packet: Option<&StoredPacket>,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	let packet = packet.map(core::StatementPacket::from);
	core::set_statement_packet(data, year, packet.as_ref())
}

impl<B: Backend> Core<B> {
	pub(crate) fn statement_packets(&self) -> Result<StatementPackets, FfiError> {
		self.call(|session| {
			let mut read = StatementPackets::default();
			for (&year, content) in &session.data()?.statement_packets {
				match core::StatementPacket::from_stored(content) {
					Some(packet) => read.packets.push(YearPacket {
						year,
						packet: packet.into(),
					}),
					None => read.unread.push(year),
				}
			}
			Ok(read)
		})
	}

	pub(crate) fn pins(&self) -> Result<Vec<String>, FfiError> {
		self.call(|session| Ok(core::pins(session.data()?)))
	}
}

#[uniffi::export]
impl Session {
	/// v97.
	pub fn statement_packets(&self) -> Result<StatementPackets, FfiError> {
		self.core.statement_packets()
	}

	/// v83. Everything pinned to the sidebar, in order.
	pub fn pins(&self) -> Result<Vec<String>, FfiError> {
		self.core.pins()
	}
}
