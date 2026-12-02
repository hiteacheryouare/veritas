use crate::is_single_emoji;

/// The most a stored account image may weigh, in bytes. A 128 by 128 PNG of a
/// logo is a few KB, and a noisy photo at that size stays under this.
pub const MAX_IDENTITY_IMAGE_BYTES: usize = 128 * 1024;

/// The longest side a stored account image may have, in pixels.
pub const MAX_IDENTITY_IMAGE_SIDE: u32 = 128;

const PNG_SIGNATURE: [u8; 8] = [0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A];

/// An account's `veritas_account_identity` row. The shell stores one choice
/// at a time, but a row from elsewhere may hold several, so
/// [`AccountIdentity::shown`] applies the priority: emoji, then logo, then
/// image.
#[derive(Clone, Debug, PartialEq, Eq, Default)]
pub struct AccountIdentity {
	pub emoji: Option<String>,
	/// A bundled bank logo's id (`bank_logos`).
	pub logo: Option<String>,
	/// A PNG no larger than 128 by 128.
	pub image: Option<Vec<u8>>,
}

/// What the user picked for an account. `Monogram` removes the row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum AccountIdentityChoice {
	Monogram,
	Emoji(String),
	Logo(String),
	Image(Vec<u8>),
}

/// What the user picked for a category. `Suggested` removes the row, `None`
/// keeps a row with no emoji so the suggestion stays hidden.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CategoryEmojiChoice {
	Suggested,
	None,
	Emoji(String),
}

/// What an account shows beside its name.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ShownIdentity {
	Emoji(String),
	Logo(String),
	Image(Vec<u8>),
	Monogram(String),
}

impl AccountIdentity {
	/// The first of emoji, logo and image the row holds, else the monogram of
	/// `account_name`. A logo id the build doesn't bundle is skipped.
	pub fn shown(this: Option<&AccountIdentity>, account_name: &str) -> ShownIdentity {
		if let Some(identity) = this {
			if let Some(emoji) = identity.emoji.as_ref().filter(|e| is_single_emoji(e)) {
				return ShownIdentity::Emoji(emoji.clone());
			}
			if let Some(logo) = identity
				.logo
				.as_ref()
				.filter(|id| crate::bank_logo(id).is_some())
			{
				return ShownIdentity::Logo(logo.clone());
			}
			if let Some(image) = identity
				.image
				.as_ref()
				.filter(|bytes| check_identity_image(bytes).is_ok())
			{
				return ShownIdentity::Image(image.clone());
			}
		}
		ShownIdentity::Monogram(monogram(account_name))
	}
}

/// An account's initials: the first letter of each of its first two words,
/// or the first two letters of a single word, in capitals. `?` when the name
/// has no letter or digit.
pub fn monogram(name: &str) -> String {
	let words: Vec<&str> = name
		.split(|c: char| !c.is_alphanumeric())
		.filter(|word| !word.is_empty())
		.collect();
	let letters: Vec<char> = match words.as_slice() {
		[] => Vec::new(),
		[only] => only.chars().take(2).collect(),
		[first, second, ..] => first
			.chars()
			.take(1)
			.chain(second.chars().take(1))
			.collect(),
	};
	if letters.is_empty() {
		return "?".to_owned();
	}
	letters.iter().flat_map(|c| c.to_uppercase()).collect()
}

/// A PNG that is at most 128 by 128 pixels and 128 KB. The shell resizes an
/// upload; the core refuses anything else, so a stored image can always be
/// drawn small. Reads only the signature and the IHDR chunk.
pub fn check_identity_image(bytes: &[u8]) -> Result<(), &'static str> {
	if bytes.len() > MAX_IDENTITY_IMAGE_BYTES {
		return Err("The image is too large. Use a PNG of 128 by 128 pixels or smaller.");
	}
	let header = bytes.get(..24).ok_or("The image isn't a PNG.")?;
	if header[..8] != PNG_SIGNATURE || &header[12..16] != b"IHDR" {
		return Err("The image isn't a PNG.");
	}
	let side = |at: usize| {
		u32::from_be_bytes([header[at], header[at + 1], header[at + 2], header[at + 3]])
	};
	let (width, height) = (side(16), side(20));
	if width == 0
		|| height == 0
		|| width > MAX_IDENTITY_IMAGE_SIDE
		|| height > MAX_IDENTITY_IMAGE_SIDE
	{
		return Err("The image is larger than 128 by 128 pixels.");
	}
	Ok(())
}

/// A category's `veritas_category_emoji` row. `emoji: None` is a deliberate
/// "no emoji", which hides the suggestion. No row means the suggestion shows.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CategoryEmoji {
	pub emoji: Option<String>,
}

/// Where a category's emoji came from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EmojiSource {
	Chosen,
	Suggested,
	Cleared,
	Unmatched,
}

/// The emoji shown beside a category: the user's row if there is one, else
/// the name's suggestion.
pub fn category_emoji_shown(
	row: Option<&CategoryEmoji>,
	name: &str,
) -> (Option<String>, EmojiSource) {
	match row {
		Some(CategoryEmoji { emoji: Some(emoji) }) if is_single_emoji(emoji) => {
			(Some(emoji.clone()), EmojiSource::Chosen)
		}
		Some(_) => (None, EmojiSource::Cleared),
		None => match crate::suggest_category_emoji(name) {
			Some(emoji) => (Some(emoji.to_owned()), EmojiSource::Suggested),
			None => (None, EmojiSource::Unmatched),
		},
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn a_monogram_is_two_initials_or_two_letters() {
		assert_eq!(monogram("Chase Checking"), "CC");
		assert_eq!(monogram("chase sapphire reserve"), "CS");
		assert_eq!(monogram("Savings"), "SA");
		assert_eq!(monogram("X"), "X");
		assert_eq!(monogram("  --Ally  Bank-- "), "AB");
		assert_eq!(monogram("émile"), "ÉM");
		assert_eq!(monogram("ß"), "SS");
		assert_eq!(monogram("★ ☆"), "?");
		assert_eq!(monogram(""), "?");
	}

	fn png(width: u32, height: u32) -> Vec<u8> {
		let mut bytes = PNG_SIGNATURE.to_vec();
		bytes.extend_from_slice(&13u32.to_be_bytes());
		bytes.extend_from_slice(b"IHDR");
		bytes.extend_from_slice(&width.to_be_bytes());
		bytes.extend_from_slice(&height.to_be_bytes());
		bytes
	}

	#[test]
	fn an_image_must_be_a_small_png() {
		assert!(check_identity_image(&png(128, 128)).is_ok());
		assert!(check_identity_image(&png(32, 1)).is_ok());
		assert!(check_identity_image(&png(129, 128)).is_err());
		assert!(check_identity_image(&png(0, 5)).is_err());
		assert!(check_identity_image(b"GIF89a....................").is_err());
		assert!(check_identity_image(&png(1, 1)[..20]).is_err());
		let mut heavy = png(8, 8);
		heavy.resize(MAX_IDENTITY_IMAGE_BYTES + 1, 0);
		assert!(check_identity_image(&heavy).is_err());
	}

	#[test]
	fn the_priority_is_emoji_then_logo_then_image_then_monogram() {
		let all = AccountIdentity {
			emoji: Some("🏦".to_owned()),
			logo: Some("chase".to_owned()),
			image: Some(png(8, 8)),
		};
		assert_eq!(
			AccountIdentity::shown(Some(&all), "Joint"),
			ShownIdentity::Emoji("🏦".to_owned())
		);
		let no_emoji = AccountIdentity {
			emoji: None,
			..all.clone()
		};
		assert_eq!(
			AccountIdentity::shown(Some(&no_emoji), "Joint"),
			ShownIdentity::Logo("chase".to_owned())
		);
		let image_only = AccountIdentity {
			logo: None,
			..no_emoji.clone()
		};
		assert_eq!(
			AccountIdentity::shown(Some(&image_only), "Joint"),
			ShownIdentity::Image(png(8, 8))
		);
		assert_eq!(
			AccountIdentity::shown(None, "Joint Checking"),
			ShownIdentity::Monogram("JC".to_owned())
		);
	}

	#[test]
	fn a_value_the_core_wouldnt_store_falls_through() {
		let bad = AccountIdentity {
			emoji: Some("abc".to_owned()),
			logo: Some("no-such-bank".to_owned()),
			image: Some(png(500, 500)),
		};
		assert_eq!(
			AccountIdentity::shown(Some(&bad), "Rainy Day"),
			ShownIdentity::Monogram("RD".to_owned())
		);
	}

	#[test]
	fn a_category_shows_its_row_before_its_suggestion() {
		let chosen = CategoryEmoji {
			emoji: Some("🥕".to_owned()),
		};
		let cleared = CategoryEmoji { emoji: None };
		assert_eq!(
			category_emoji_shown(Some(&chosen), "Groceries"),
			(Some("🥕".to_owned()), EmojiSource::Chosen)
		);
		assert_eq!(
			category_emoji_shown(Some(&cleared), "Groceries"),
			(None, EmojiSource::Cleared)
		);
		assert_eq!(
			category_emoji_shown(None, "Groceries"),
			(Some("🛒".to_owned()), EmojiSource::Suggested)
		);
		assert_eq!(
			category_emoji_shown(None, "Zzyzx"),
			(None, EmojiSource::Unmatched)
		);
	}
}
