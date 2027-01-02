//! What an account and a category show beside their names: an account's
//! emoji, bundled bank logo, uploaded image or initials, and a category's
//! emoji (R-ACC). The choice and every rule behind it live in the core, and
//! the app only draws what these return.

use veritas_domain::{
	AccountIdentityChoice, BankLogo, BankLogoKind as CoreLogoKind, BudgetData, CategoryEmojiChoice,
	EmojiSource, ICONS, ShownIdentity, category_emoji_shown, monogram, search_bank_logos,
	suggest_category_emoji,
};
use veritas_session::Backend;

use crate::session::{Core, Session};
use crate::{FfiError, guard};

/// What an account shows beside its name.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum AccountIdentityShown {
	Emoji {
		emoji: String,
	},
	/// A bundled logo's id: the full logo `BankLogos/<id>.svg` or `.png`, and the icon `BankLogos/Icons/<id>.png`.
	Logo {
		logo_id: String,
	},
	/// A PNG of at most 128 by 128 pixels.
	Image {
		png: Vec<u8>,
	},
	/// One or two capitals from the account's name.
	Monogram {
		initials: String,
	},
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountIdentityView {
	pub account_id: String,
	pub shown: AccountIdentityShown,
	/// False when the account shows its initials because nothing was chosen.
	pub chosen: bool,
}

/// What the user picked for an account (`Command::SetAccountIdentity`).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum AccountIdentityPick {
	/// Back to the initials; removes the stored row.
	Monogram,
	Emoji {
		emoji: String,
	},
	Logo {
		logo_id: String,
	},
	/// A PNG of at most 128 by 128 pixels and 128 KB. The app resizes an upload
	/// first; anything larger is refused with `Invalid`.
	Image {
		png: Vec<u8>,
	},
}

impl From<&AccountIdentityPick> for AccountIdentityChoice {
	fn from(pick: &AccountIdentityPick) -> Self {
		match pick {
			AccountIdentityPick::Monogram => AccountIdentityChoice::Monogram,
			AccountIdentityPick::Emoji { emoji } => AccountIdentityChoice::Emoji(emoji.clone()),
			AccountIdentityPick::Logo { logo_id } => AccountIdentityChoice::Logo(logo_id.clone()),
			AccountIdentityPick::Image { png } => AccountIdentityChoice::Image(png.clone()),
		}
	}
}

/// Where a category's emoji comes from.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CategoryEmojiSource {
	/// The user picked it.
	Chosen,
	/// The name's keyword suggests it.
	Suggested,
	/// The user cleared it, so there is none.
	Cleared,
	/// No keyword matched, so there is none.
	Unmatched,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CategoryEmojiView {
	pub category_id: String,
	pub emoji: Option<String>,
	pub source: CategoryEmojiSource,
}

/// What the user picked for a category (`Command::SetCategoryEmoji`).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CategoryEmojiPick {
	/// Back to the name's suggestion; removes the stored row.
	Suggested,
	/// No emoji, even though the name suggests one.
	None,
	Emoji {
		emoji: String,
	},
}

impl From<&CategoryEmojiPick> for CategoryEmojiChoice {
	fn from(pick: &CategoryEmojiPick) -> Self {
		match pick {
			CategoryEmojiPick::Suggested => CategoryEmojiChoice::Suggested,
			CategoryEmojiPick::None => CategoryEmojiChoice::None,
			CategoryEmojiPick::Emoji { emoji } => CategoryEmojiChoice::Emoji(emoji.clone()),
		}
	}
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BankLogoKind {
	Bank,
	CreditUnion,
	Card,
	Brokerage,
	Fintech,
	Lender,
}

/// A bundled bank logo, for the picker.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BankLogoView {
	pub id: String,
	pub name: String,
	pub kind: BankLogoKind,
}

impl From<&BankLogo> for BankLogoView {
	fn from(logo: &BankLogo) -> Self {
		BankLogoView {
			id: logo.id.to_owned(),
			name: logo.name.to_owned(),
			kind: match logo.kind {
				CoreLogoKind::Bank => BankLogoKind::Bank,
				CoreLogoKind::CreditUnion => BankLogoKind::CreditUnion,
				CoreLogoKind::Card => BankLogoKind::Card,
				CoreLogoKind::Brokerage => BankLogoKind::Brokerage,
				CoreLogoKind::Fintech => BankLogoKind::Fintech,
				CoreLogoKind::Lender => BankLogoKind::Lender,
			},
		}
	}
}

pub(crate) fn account_identities(data: &BudgetData) -> Vec<AccountIdentityView> {
	data.accounts
		.values()
		.filter(|account| !account.tombstone)
		.map(|account| {
			let row = data.account_identities.get(&account.id);
			let shown = veritas_domain::AccountIdentity::shown(row, &account.name);
			AccountIdentityView {
				account_id: account.id.to_string(),
				chosen: !matches!(shown, ShownIdentity::Monogram(_)),
				shown: match shown {
					ShownIdentity::Emoji(emoji) => AccountIdentityShown::Emoji { emoji },
					ShownIdentity::Logo(logo_id) => AccountIdentityShown::Logo { logo_id },
					ShownIdentity::Image(png) => AccountIdentityShown::Image { png },
					ShownIdentity::Monogram(initials) => {
						AccountIdentityShown::Monogram { initials }
					}
				},
			}
		})
		.collect()
}

pub(crate) fn category_emojis(data: &BudgetData) -> Vec<CategoryEmojiView> {
	data.categories
		.values()
		.filter(|category| !category.tombstone)
		.map(|category| {
			let (emoji, source) =
				category_emoji_shown(data.category_emoji.get(&category.id), &category.name);
			CategoryEmojiView {
				category_id: category.id.to_string(),
				emoji,
				source: match source {
					EmojiSource::Chosen => CategoryEmojiSource::Chosen,
					EmojiSource::Suggested => CategoryEmojiSource::Suggested,
					EmojiSource::Cleared => CategoryEmojiSource::Cleared,
					EmojiSource::Unmatched => CategoryEmojiSource::Unmatched,
				},
			}
		})
		.collect()
}

impl<B: Backend> Core<B> {
	pub(crate) fn account_identities(&self) -> Result<Vec<AccountIdentityView>, FfiError> {
		self.call(|session| Ok(account_identities(session.data()?)))
	}

	pub(crate) fn category_emojis(&self) -> Result<Vec<CategoryEmojiView>, FfiError> {
		self.call(|session| Ok(category_emojis(session.data()?)))
	}
}

#[uniffi::export]
impl Session {
	/// v27. What every account shows beside its name, with its initials when
	/// nothing was chosen. Emoji first, then logo, then image (R-ACC).
	pub fn account_identities(&self) -> Result<Vec<AccountIdentityView>, FfiError> {
		self.core.account_identities()
	}

	/// v27. The emoji beside every category's name: the user's pick, else the
	/// name's suggestion.
	pub fn category_emojis(&self) -> Result<Vec<CategoryEmojiView>, FfiError> {
		self.core.category_emojis()
	}
}

/// v27. The bundled bank logos whose name or alias matches `query`, best
/// match first. An empty query lists all of them by name. "BofA", "amex" and
/// "us bank" find their institutions.
#[uniffi::export]
pub fn search_bank_logos_by_name(query: String) -> Result<Vec<BankLogoView>, FfiError> {
	guard(|| {
		Ok(search_bank_logos(&query)
			.into_iter()
			.map(BankLogoView::from)
			.collect())
	})
}

/// v97. Every icon a goal or a bill can have, by name. Each front end draws
/// them its own way, and draws nothing for a name it doesn't know.
#[uniffi::export]
pub fn icon_names() -> Vec<String> {
	ICONS.iter().map(|&name| name.to_owned()).collect()
}

/// v27. An account name's initials: the first letters of its first two words,
/// or the first two letters of one word, in capitals; `?` when it has none.
#[uniffi::export]
pub fn account_monogram(name: String) -> Result<String, FfiError> {
	guard(|| Ok(monogram(&name)))
}

/// v27. The emoji a category name suggests, or `None`.
#[uniffi::export]
pub fn suggested_category_emoji(name: String) -> Result<Option<String>, FfiError> {
	guard(|| Ok(suggest_category_emoji(&name).map(str::to_owned)))
}
