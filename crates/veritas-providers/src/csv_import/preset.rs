//! Mint, Monarch, Copilot and YNAB presets (CSV-9). Every header, sign and date
//! format here is unverified against a real export: the tests in
//! `tests/csv_import.rs` pin each one and name the source and date.

use super::date::DateFormat;
use super::mapping::Role;
use crate::ProviderId;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Preset {
	Mint,
	Monarch,
	Copilot,
	Ynab,
}

impl Preset {
	pub const ALL: [Preset; 4] = [Preset::Mint, Preset::Monarch, Preset::Copilot, Preset::Ynab];

	pub fn id(self) -> &'static str {
		match self {
			Preset::Mint => "mint",
			Preset::Monarch => "monarch",
			Preset::Copilot => "copilot",
			Preset::Ynab => "ynab",
		}
	}

	pub fn parse(id: &str) -> Option<Preset> {
		Preset::ALL.into_iter().find(|preset| preset.id() == id)
	}

	pub fn name(self) -> &'static str {
		match self {
			Preset::Mint => "Mint",
			Preset::Monarch => "Monarch",
			Preset::Copilot => "Copilot",
			Preset::Ynab => "YNAB",
		}
	}

	pub fn provider(self) -> ProviderId {
		match self {
			Preset::Mint => ProviderId::MINT,
			Preset::Monarch => ProviderId::MONARCH,
			Preset::Copilot => ProviderId::COPILOT,
			Preset::Ynab => ProviderId::YNAB_CSV,
		}
	}

	/// The headers a file must all have, by normalized text (CSV-9.4).
	pub fn required(self) -> &'static [&'static str] {
		match self {
			Preset::Mint => &[
				"date",
				"description",
				"original description",
				"amount",
				"transaction type",
				"account name",
			],
			Preset::Monarch => &[
				"date",
				"merchant",
				"account",
				"original statement",
				"amount",
			],
			Preset::Copilot => &["date", "name", "amount", "account", "account mask"],
			Preset::Ynab => &[
				"account",
				"date",
				"payee",
				"category group",
				"category",
				"memo",
				"outflow",
				"inflow",
			],
		}
	}

	/// The date orders a file of this app can use (CSV-9.1 to CSV-9.4).
	pub fn date_candidates(self) -> &'static [DateFormat] {
		match self {
			Preset::Mint => &[DateFormat::MonthDayYear],
			Preset::Monarch => &[DateFormat::YearMonthDay, DateFormat::MonthDayYear],
			Preset::Copilot => &[DateFormat::YearMonthDay],
			Preset::Ynab => &DateFormat::ALL,
		}
	}

	/// The order a file is read with when none fits it. YNAB's own format
	/// follows the user's settings and is never defaulted (CSV-9.4, CSV-4.2).
	pub fn unfit_date_order(self) -> Option<DateFormat> {
		match self {
			Preset::Ynab => None,
			_ => self.date_candidates().first().copied(),
		}
	}

	/// Copilot shows spending as positive (CSV-9.3).
	pub fn reverse_signs(self) -> bool {
		self == Preset::Copilot
	}

	fn role_of(self, header: &str) -> Option<Role> {
		Some(match (self, header) {
			(_, "date") => Role::Date,
			(Preset::Mint, "description") => Role::Payee,
			(Preset::Mint, "original description") => Role::OriginalPayee,
			(Preset::Mint, "amount") => Role::Amount,
			(Preset::Mint, "transaction type") => Role::Direction,
			(Preset::Mint, "category") => Role::Category,
			(Preset::Mint, "account name") => Role::Account,
			(Preset::Mint, "labels") => Role::Tags,
			(Preset::Mint, "notes") => Role::Memo,
			(Preset::Monarch, "merchant") => Role::Payee,
			(Preset::Monarch, "category") => Role::Category,
			(Preset::Monarch, "account") => Role::Account,
			(Preset::Monarch, "original statement") => Role::OriginalPayee,
			(Preset::Monarch, "notes") => Role::Memo,
			(Preset::Monarch, "amount") => Role::Amount,
			(Preset::Monarch, "tags") => Role::Tags,
			(Preset::Monarch, "owner") => Role::Owner,
			(Preset::Monarch, "id") => Role::Id,
			(Preset::Copilot, "name") => Role::Payee,
			(Preset::Copilot, "amount") => Role::Amount,
			(Preset::Copilot, "status") => Role::Status,
			(Preset::Copilot, "category") => Role::Category,
			(Preset::Copilot, "parent category") => Role::ParentCategory,
			(Preset::Copilot, "excluded") => Role::Excluded,
			(Preset::Copilot, "tags") => Role::Tags,
			(Preset::Copilot, "type") => Role::Kind,
			(Preset::Copilot, "account") => Role::Account,
			(Preset::Copilot, "account mask") => Role::AccountMask,
			(Preset::Copilot, "note" | "notes") => Role::Memo,
			(Preset::Copilot, "recurring") => Role::Recurring,
			(Preset::Ynab, "payee") => Role::Payee,
			(Preset::Ynab, "category") => Role::Category,
			(Preset::Ynab, "memo") => Role::Memo,
			(Preset::Ynab, "outflow") => Role::Debit,
			(Preset::Ynab, "inflow") => Role::Credit,
			(Preset::Ynab, "account") => Role::Account,
			_ => return None,
		})
	}

	/// The preset's role for each column of `signature`. A role is given to
	/// the first column that names it.
	pub fn roles(self, signature: &[String]) -> Vec<Option<Role>> {
		assign(signature, |header| self.role_of(header))
	}
}

fn assign(signature: &[String], role_of: impl Fn(&str) -> Option<Role>) -> Vec<Option<Role>> {
	let mut taken: Vec<Role> = Vec::new();
	signature
		.iter()
		.map(|header| {
			let role = role_of(header).filter(|role| !taken.contains(role))?;
			taken.push(role);
			Some(role)
		})
		.collect()
}

/// The one preset whose required headers all appear, if exactly one does.
pub fn detect(signature: &[String]) -> Option<Preset> {
	let mut found = Preset::ALL.into_iter().filter(|preset| {
		preset
			.required()
			.iter()
			.all(|header| signature.iter().any(|cell| cell == header))
	});
	let first = found.next()?;
	found.next().is_none().then_some(first)
}

/// What the generic mapper proposes: a role for a header that exactly equals
/// a documented preset header, and never from similarity or a guess (CSV-4.1,
/// CSV-9.4). Accounts and categories are never proposed, since either makes
/// the import a different one (CSV-7, CSV-9.5), and the app-only columns
/// have no generic role.
pub fn generic_proposal(signature: &[String]) -> Vec<Option<Role>> {
	assign(signature, |header| {
		Preset::ALL
			.into_iter()
			.find_map(|preset| preset.role_of(header))
			.filter(|role| role.is_generic())
			.filter(|role| !matches!(role, Role::Account | Role::Category))
	})
}

#[cfg(test)]
mod tests {
	use super::*;

	fn sig(cells: &[&str]) -> Vec<String> {
		cells.iter().map(|c| c.to_string()).collect()
	}

	#[test]
	fn a_file_matches_at_most_one_preset() {
		let mint = sig(&[
			"date",
			"description",
			"original description",
			"amount",
			"transaction type",
			"category",
			"account name",
			"labels",
			"notes",
		]);
		assert_eq!(detect(&mint), Some(Preset::Mint));
		let monarch = sig(&[
			"date",
			"merchant",
			"category",
			"account",
			"original statement",
			"notes",
			"amount",
			"tags",
		]);
		assert_eq!(detect(&monarch), Some(Preset::Monarch));
		let copilot = sig(&[
			"date",
			"name",
			"amount",
			"status",
			"category",
			"account",
			"account mask",
		]);
		assert_eq!(detect(&copilot), Some(Preset::Copilot));
		let ynab = sig(&[
			"account",
			"flag",
			"date",
			"payee",
			"category group/category",
			"category group",
			"category",
			"memo",
			"outflow",
			"inflow",
			"cleared",
		]);
		assert_eq!(
			detect(&ynab),
			Some(Preset::Ynab),
			"YNAB-2.4 register headers, parse-ynab-export sample, unverified, read 2026-12-07"
		);
		let ynab_without_combined = sig(&[
			"account",
			"date",
			"payee",
			"category group",
			"category",
			"memo",
			"outflow",
			"inflow",
		]);
		assert_eq!(
			detect(&ynab_without_combined),
			Some(Preset::Ynab),
			"YNAB-2.4 makes the combined column, flag and cleared optional"
		);
		let ynab_4 = sig(&[
			"account",
			"flag",
			"check number",
			"date",
			"payee",
			"category",
			"master category",
			"sub category",
			"memo",
			"outflow",
			"inflow",
			"cleared",
			"running balance",
		]);
		assert_eq!(
			detect(&ynab_4),
			None,
			"YNAB-2.5 refuses a YNAB 4 register by name (beancount.io, unverified)"
		);
		assert_eq!(
			detect(&sig(&["account", "date", "payee", "outflow", "inflow"])),
			None,
			"YNAB-2.4 also requires category group, category and memo"
		);
		assert_eq!(detect(&sig(&["date", "amount", "description"])), None);
		let everything: Vec<String> = Preset::ALL
			.iter()
			.flat_map(|p| p.required().iter().map(|h| h.to_string()))
			.collect();
		assert_eq!(detect(&everything), None, "more than one matches");
	}

	#[test]
	fn the_ynab_register_maps_the_columns_the_spec_names_and_leaves_flag_and_cleared() {
		let roles = Preset::Ynab.roles(&sig(&[
			"account",
			"flag",
			"date",
			"payee",
			"category group/category",
			"category group",
			"category",
			"memo",
			"outflow",
			"inflow",
			"cleared",
		]));
		assert_eq!(
			roles,
			vec![
				Some(Role::Account),
				None,
				Some(Role::Date),
				Some(Role::Payee),
				None,
				None,
				Some(Role::Category),
				Some(Role::Memo),
				Some(Role::Debit),
				Some(Role::Credit),
				None,
			]
		);
	}

	#[test]
	fn a_register_with_no_account_column_still_gets_the_generic_proposal() {
		assert_eq!(
			generic_proposal(&sig(&["date", "payee", "memo", "outflow", "inflow"])),
			vec![
				Some(Role::Date),
				Some(Role::Payee),
				Some(Role::Memo),
				Some(Role::Debit),
				Some(Role::Credit),
			]
		);
	}

	#[test]
	fn the_generic_proposal_is_exact_headers_only() {
		let proposal = generic_proposal(&sig(&[
			"date",
			"description",
			"amount",
			"category",
			"account",
			"debit",
		]));
		assert_eq!(
			proposal,
			vec![
				Some(Role::Date),
				Some(Role::Payee),
				Some(Role::Amount),
				None,
				None,
				None
			]
		);
		assert_eq!(
			generic_proposal(&sig(&["transaction date", "amt"])),
			vec![None, None],
			"no similarity"
		);
	}
}
