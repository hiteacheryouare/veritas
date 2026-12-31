//! The Wallet's cards (docs/finance/wallet.md WAL-1, WAL-5). A card's number
//! and PIN are not here and never may be: everything in [`BudgetData`] is
//! exported, snapshotted and read by the bridge.

use std::fmt;

use chrono::Datelike;

use crate::{
	AccountId, BudgetData, CardId, CategoryId, CivilDate, Money, TransactionId, YearMonth,
};

/// `veritas_card.design` for a card nobody chose a design for, and what a
/// design id this version doesn't know draws as (design/card-art.md).
pub const DEFAULT_CARD_DESIGN: &str = "rosette";

/// WAL-6.6: this many digits in a row in a name is a card number.
const DIGITS_THAT_LOOK_LIKE_A_NUMBER: usize = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum CardKind {
	Gift,
	Transit,
	Credit,
	Debit,
}

impl CardKind {
	pub const ALL: [CardKind; 4] = [
		CardKind::Gift,
		CardKind::Transit,
		CardKind::Credit,
		CardKind::Debit,
	];

	pub fn stored(self) -> &'static str {
		match self {
			CardKind::Gift => "gift",
			CardKind::Transit => "transit",
			CardKind::Credit => "credit",
			CardKind::Debit => "debit",
		}
	}

	pub fn from_stored(text: &str) -> Option<Self> {
		CardKind::ALL.into_iter().find(|kind| kind.stored() == text)
	}

	/// WAL-1: a credit or debit card is a face on an account that exists
	/// without it.
	pub fn is_face(self) -> bool {
		matches!(self, CardKind::Credit | CardKind::Debit)
	}
}

/// GC-8.1: what is printed on the card. A month means its last day.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CardExpiry {
	Month(YearMonth),
	Day(CivilDate),
}

impl CardExpiry {
	/// `2028-06` or `2028-06-14`.
	pub fn stored(self) -> String {
		match self {
			CardExpiry::Month(month) => month.to_string(),
			CardExpiry::Day(day) => day.to_string(),
		}
	}

	pub fn from_stored(text: &str) -> Option<Self> {
		if let Ok(month) = YearMonth::parse(text) {
			return Some(CardExpiry::Month(month));
		}
		let (month, day) = text.rsplit_once('-')?;
		let month = YearMonth::parse(month).ok()?;
		let digits = day.len() == 2 && day.bytes().all(|byte| byte.is_ascii_digit());
		let day = day.parse().ok().filter(|_| digits)?;
		CivilDate::new(month.year(), month.month(), day)
			.ok()
			.map(CardExpiry::Day)
	}

	pub fn last_day(self) -> CivilDate {
		match self {
			CardExpiry::Day(day) => day,
			CardExpiry::Month(month) => {
				let first = month.first_day().naive();
				let days = u32::from(first.num_days_in_month());
				first.with_day(days).unwrap_or(first).into()
			}
		}
	}

	pub fn has_passed(self, today: CivilDate) -> bool {
		today > self.last_day()
	}
}

/// One `veritas_card` row.
#[derive(Clone, PartialEq)]
pub struct Card {
	pub id: CardId,
	pub kind: CardKind,
	/// `None` only for a transit card counted when it's loaded (TR-2.1).
	pub account: Option<AccountId>,
	/// Faces and counted transit cards. A gift or tracked transit card goes by
	/// its account's name (WAL-5.1).
	pub name: Option<String>,
	/// A design's id, kept as stored when this version doesn't know it.
	pub design: String,
	/// The colorway's place in the design's list.
	pub colorway: u32,
	/// A JPEG that [`crate::clean_card_picture`] passed. It replaces the design.
	pub picture: Option<Vec<u8>>,
	pub expiry: Option<CardExpiry>,
	pub sort_order: f64,
	/// The card envelope (GC-1.3), or a counted card's usual envelope (TR-2.2).
	pub envelope: Option<CategoryId>,
	/// GC-2.1's "Budget follows purchases".
	pub follows_purchases: bool,
	/// Credit and debit only (WAL-6.1).
	pub last_four: Option<String>,
	pub name_on_card: Option<String>,
	/// Set by putting away here. A card closed in Actual has none.
	pub put_away_on: Option<CivilDate>,
}

impl Card {
	/// What is wrong with the card before the account it names is looked at.
	/// Every way in checks it, files included: a crafted file could otherwise
	/// carry a whole card number as its last four digits.
	pub fn problem(&self) -> Option<&'static str> {
		let face = self.kind.is_face();
		if self.account.is_none() && self.kind != CardKind::Transit {
			return Some("the card has no account");
		}
		if self
			.last_four
			.as_deref()
			.is_some_and(|text| !is_last_four(text))
		{
			return Some("the card's last four digits aren't four digits");
		}
		if !face && (self.last_four.is_some() || self.name_on_card.is_some()) {
			return Some("only a credit or debit card has last four digits and a name on it");
		}
		if face && (self.envelope.is_some() || self.put_away_on.is_some()) {
			return Some("a credit or debit card has no envelope and isn't put away");
		}
		if !self.sort_order.is_finite() {
			return Some("the card's order isn't a number");
		}
		if self
			.picture
			.as_ref()
			.is_some_and(|bytes| crate::clean_card_picture(bytes).as_ref() != Ok(bytes))
		{
			return Some("the card's picture isn't one Veritas made");
		}
		None
	}
}

/// WAL-6.4: the last four digits and the name on the card reach no log, so
/// this only says whether they are set.
impl fmt::Debug for Card {
	fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
		f.debug_struct("Card")
			.field("id", &self.id)
			.field("kind", &self.kind)
			.field("account", &self.account)
			.field("name", &self.name)
			.field("design", &self.design)
			.field("colorway", &self.colorway)
			.field("has_picture", &self.picture.is_some())
			.field("expiry", &self.expiry)
			.field("sort_order", &self.sort_order)
			.field("envelope", &self.envelope)
			.field("follows_purchases", &self.follows_purchases)
			.field("has_last_four", &self.last_four.is_some())
			.field("has_name_on_card", &self.name_on_card.is_some())
			.field("put_away_on", &self.put_away_on)
			.finish()
	}
}

impl Card {
	/// The picture as an export may carry it (WAL-6.3a). One on a gift or
	/// transit card can show its number, so it stays in the budget.
	pub fn shareable_picture(&self) -> Option<&Vec<u8>> {
		self.picture.as_ref().filter(|_| self.kind.is_face())
	}
}

/// One `veritas_card_move` row: the budget that moved with one card row
/// (GC-2.6), 0 included, so an edit can take back exactly that.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CardMove {
	pub transaction: TransactionId,
	/// The card account the row is on.
	pub account: AccountId,
	/// The other card's account, for a transfer between two cards.
	pub other_account: Option<AccountId>,
	/// The card envelope used.
	pub envelope: CategoryId,
	/// The other side. `None` is To Budget.
	pub other: Option<CategoryId>,
	pub month: YearMonth,
	/// Into the card envelope when positive, out of it when negative.
	pub amount: Money,
	/// The part of money arriving that only brought the card back up to 0, so
	/// it was never set aside (GC-2.4). 0 or more.
	pub owed: Money,
}

/// `veritas_card` as a row a command may also delete.
#[derive(Clone, Debug, PartialEq)]
pub struct CardRow {
	pub id: CardId,
	pub value: Option<Card>,
}

/// `veritas_card_move`, deletable the same way.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CardMoveRow {
	pub transaction: TransactionId,
	pub value: Option<CardMove>,
}

impl BudgetData {
	/// The gift or tracked transit card that `account` is (WAL-5.2). WAL-8: a
	/// card whose account came back off budget or deleted is kept in the file
	/// and not applied, so it isn't found here.
	pub fn stored_value_card(&self, account: &AccountId) -> Option<&Card> {
		self.cards
			.values()
			.find(|card| !card.kind.is_face() && card.account.as_ref() == Some(account))
			.filter(|card| self.card_applies(card))
	}

	/// Whether the account a card needs is there to be one. A counted transit
	/// card needs none.
	pub fn card_applies(&self, card: &Card) -> bool {
		let Some(id) = &card.account else {
			return card.kind == CardKind::Transit;
		};
		self.accounts.get(id).is_some_and(|account| {
			!account.tombstone && (card.kind == CardKind::Debit || !account.off_budget)
		})
	}
}

/// WAL-6.6: a name holding 8 or more digits in a row, spaces and dashes
/// ignored, is a card number typed where it would be exported.
pub fn looks_like_a_card_number(name: &str) -> bool {
	let mut run = 0;
	for c in name.chars() {
		if c.is_numeric() {
			run += 1;
			if run >= DIGITS_THAT_LOOK_LIKE_A_NUMBER {
				return true;
			}
		} else if !is_space_or_dash(c) {
			run = 0;
		}
	}
	false
}

fn is_space_or_dash(c: char) -> bool {
	c.is_whitespace()
		|| matches!(
			c,
			'-' | '\u{00AD}' | '\u{2010}'..='\u{2015}' | '\u{2212}' | '\u{FE58}' | '\u{FE63}' | '\u{FF0D}'
				| '\u{200B}'..='\u{200D}' | '\u{2060}' | '\u{FEFF}'
		)
}

/// WAL-6.1: four digits and nothing else.
pub fn is_last_four(text: &str) -> bool {
	text.len() == 4 && text.bytes().all(|byte| byte.is_ascii_digit())
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn a_month_runs_to_its_last_day() {
		let expiry = CardExpiry::from_stored("2028-02").unwrap();
		assert_eq!(expiry.last_day(), CivilDate::new(2028, 2, 29).unwrap());
		assert!(!expiry.has_passed(CivilDate::new(2028, 2, 29).unwrap()));
		assert!(expiry.has_passed(CivilDate::new(2028, 3, 1).unwrap()));
	}

	#[test]
	fn expiry_reads_back_as_it_was_stored() {
		for text in ["2028-06", "2028-06-14", "2031-12-31"] {
			assert_eq!(CardExpiry::from_stored(text).unwrap().stored(), text);
		}
		for text in ["", "2028", "2028-13", "2028-02-30", "2028-6-1", "June 2028"] {
			assert_eq!(CardExpiry::from_stored(text), None, "{text:?}");
		}
	}

	#[test]
	fn a_card_number_in_a_name_is_seen_through_spaces_and_dashes() {
		for name in [
			"12345678",
			"Corner Cafe 1234 5678",
			"1234-5678",
			"12\u{2013}34\u{00A0}56\u{200B}78",
			"\u{FF11}\u{FF12}\u{FF13}\u{FF14}\u{FF15}\u{FF16}\u{FF17}\u{FF18}",
		] {
			assert!(looks_like_a_card_number(name), "{name:?}");
		}
		for name in ["Corner Cafe", "Bookshop 2026", "1234567", "1234 and 5678"] {
			assert!(!looks_like_a_card_number(name), "{name:?}");
		}
	}

	#[test]
	fn last_four_takes_four_digits_only() {
		assert!(is_last_four("0042"));
		for text in ["", "042", "00425", "00a2", " 042", "\u{0661}\u{0662}"] {
			assert!(!is_last_four(text), "{text:?}");
		}
	}

	#[test]
	fn a_card_in_a_log_never_says_its_digits_or_whose_name_is_on_it() {
		let card = Card {
			id: CardId::new("card"),
			kind: CardKind::Credit,
			account: None,
			name: None,
			design: DEFAULT_CARD_DESIGN.to_owned(),
			colorway: 0,
			picture: None,
			expiry: None,
			sort_order: 0.0,
			envelope: None,
			follows_purchases: true,
			last_four: Some("7391".to_owned()),
			name_on_card: Some("ROWAN PIKE".to_owned()),
			put_away_on: None,
		};
		let logged = format!(
			"{card:?} {:?}",
			CardRow {
				id: card.id.clone(),
				value: Some(card.clone())
			}
		);
		assert!(
			!logged.contains("7391") && !logged.contains("ROWAN"),
			"{logged}"
		);
	}
}
