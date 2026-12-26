use crate::{DashboardPageId, ReportCardId};

/// Veritas's own dashboard cards (docs/finance/report-cards.md). Actual has
/// none of them, so they are kept apart from its `dashboard` rows.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum ReportCardKind {
	MoneyWent,
	NetProfit,
	DebtPaydown,
	Bills,
	Goals,
}

impl ReportCardKind {
	/// In the order a new dashboard shows them.
	pub const ALL: [ReportCardKind; 5] = [
		ReportCardKind::MoneyWent,
		ReportCardKind::NetProfit,
		ReportCardKind::DebtPaydown,
		ReportCardKind::Bills,
		ReportCardKind::Goals,
	];

	pub fn stored(self) -> &'static str {
		match self {
			ReportCardKind::MoneyWent => "money-went",
			ReportCardKind::NetProfit => "net-profit",
			ReportCardKind::DebtPaydown => "debt-paydown",
			ReportCardKind::Bills => "bills",
			ReportCardKind::Goals => "goals",
		}
	}

	pub fn from_stored(text: &str) -> Option<Self> {
		ReportCardKind::ALL
			.into_iter()
			.find(|kind| kind.stored() == text)
	}

	/// Whether the card covers a period. Bills and goals are about now.
	pub fn has_period(self) -> bool {
		!matches!(self, ReportCardKind::Bills | ReportCardKind::Goals)
	}
}

/// A card's place and settings, never a figure. `y` can be below zero: the
/// cards in front of Actual's own sit above its first row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReportCard {
	pub id: ReportCardId,
	pub page: DashboardPageId,
	pub kind: ReportCardKind,
	pub x: i64,
	pub y: i64,
	pub width: i64,
	pub height: i64,
	pub name: Option<String>,
	/// `veritas_reports::CardPeriod` as stored; `None` is this month.
	pub period: Option<String>,
	/// A removed card. The first dashboard's own five are only gone once a
	/// row says so.
	pub tombstone: bool,
}
