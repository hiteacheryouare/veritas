//! What an account and a category show beside their names. Both live in
//! Veritas-only tables, so a choice never touches Actual's rows.

use veritas_domain::{
	AccountId, AccountIdentity, AccountIdentityChoice, AccountIdentityRow, BudgetData,
	CategoryEmoji, CategoryEmojiChoice, CategoryEmojiRow, CategoryId, CoreError, Row, bank_logo,
	check_identity_image, is_single_emoji,
};

use crate::accounts::live_account;

fn invalid(message: &str) -> CoreError {
	CoreError::Invalid(message.to_owned())
}

/// Sets what an account shows. One choice replaces the others: picking a logo
/// drops the emoji and the image. `Monogram` deletes the row.
pub fn set_account_identity(
	data: &BudgetData,
	id: &AccountId,
	choice: &AccountIdentityChoice,
) -> Result<Vec<Row>, CoreError> {
	live_account(data, id)?;
	let value = match choice {
		AccountIdentityChoice::Monogram => None,
		AccountIdentityChoice::Emoji(emoji) => {
			if !is_single_emoji(emoji) {
				return Err(invalid("Choose one emoji."));
			}
			Some(AccountIdentity {
				emoji: Some(emoji.clone()),
				..AccountIdentity::default()
			})
		}
		AccountIdentityChoice::Logo(logo) => {
			if bank_logo(logo).is_none() {
				return Err(invalid("That logo isn't one Veritas has."));
			}
			Some(AccountIdentity {
				logo: Some(logo.clone()),
				..AccountIdentity::default()
			})
		}
		AccountIdentityChoice::Image(bytes) => {
			check_identity_image(bytes).map_err(invalid)?;
			Some(AccountIdentity {
				image: Some(bytes.clone()),
				..AccountIdentity::default()
			})
		}
	};
	if data.account_identities.get(id) == value.as_ref() {
		return Ok(Vec::new());
	}
	Ok(vec![Row::AccountIdentity(AccountIdentityRow {
		account: id.clone(),
		value,
	})])
}

/// Sets a category's emoji: its own, none at all, or back to the suggestion.
pub fn set_category_emoji(
	data: &BudgetData,
	id: &CategoryId,
	choice: &CategoryEmojiChoice,
) -> Result<Vec<Row>, CoreError> {
	data.categories
		.get(id)
		.filter(|category| !category.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "category",
			id: id.to_string(),
		})?;
	let value = match choice {
		CategoryEmojiChoice::Suggested => None,
		CategoryEmojiChoice::None => Some(CategoryEmoji { emoji: None }),
		CategoryEmojiChoice::Emoji(emoji) => {
			if !is_single_emoji(emoji) {
				return Err(invalid("Choose one emoji."));
			}
			Some(CategoryEmoji {
				emoji: Some(emoji.clone()),
			})
		}
	};
	if data.category_emoji.get(id) == value.as_ref() {
		return Ok(Vec::new());
	}
	Ok(vec![Row::CategoryEmoji(CategoryEmojiRow {
		category: id.clone(),
		value,
	})])
}
