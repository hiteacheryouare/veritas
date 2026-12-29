//! What a budget holds beyond its transactions, and what each export says
//! about it before the file is saved (docs/export-audit.md section 6). A
//! line names a thing only when the budget has it: what belongs to a deleted
//! envelope or account doesn't count, and what's hidden, archived or closed does.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, AccountIdentity, AccountMeta, BudgetData, BudgetType, Card, Category, CategoryId,
	CategoryKind, CategoryMeta, Filing, Goal, GoalStatus, RuleId, SettingKey, ValuationCadence,
};

use crate::in_actual::{
	account_note_id, bucket_words, goal_words, is_target_in_actual, kind_words,
	loan_words_say_it_all, schedule_names,
};
use crate::plan::{Loss, LossKind};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Part {
	Rules,
	Bills,
	ScheduledTransactions,
	Goals,
	Reports,
	WhatIfs,
	Carryover,
	HeldMoney,
	SavingsAndDebtPaydown,
	TaxBuckets,
	AccountGroups,
	AccountTypes,
	LoanTerms,
	Notes,
	TagColors,
	EmojiAndPictures,
	Suggestions,
	StatementPackets,
	Pins,
	Cards,
}

impl Part {
	fn is_in(self, data: &BudgetData, filings: &BTreeSet<Filing>) -> bool {
		match self {
			Part::Rules => {
				let schedules: BTreeSet<&RuleId> =
					data.schedules.values().map(|row| &row.rule).collect();
				data.rules
					.values()
					.any(|row| !row.tombstone && !schedules.contains(&row.id))
			}
			Part::Bills => bills_and_paychecks(filings).is_some(),
			Part::ScheduledTransactions => filings.contains(&Filing::Scheduled),
			Part::Goals => goals(data).next().is_some(),
			Part::Reports => {
				data.custom_reports.values().any(|row| !row.tombstone)
					|| data.widgets.values().any(|row| !row.tombstone)
					|| has_report_cards(data)
			}
			Part::WhatIfs => !data.scenarios.is_empty(),
			Part::Carryover => carried_over(data).any(|category| !holds_its_income(data, category)),
			Part::HeldMoney => {
				data.holds
					.values()
					.any(|held| held.is_some_and(|amount| amount.minor() != 0))
					|| carried_over(data).any(|category| holds_its_income(data, category))
			}
			Part::SavingsAndDebtPaydown => {
				has_kind(data, CategoryKind::Savings) || has_kind(data, CategoryKind::DebtPrincipal)
			}
			Part::TaxBuckets => {
				!data.tax_tags.is_empty()
					|| category_metas(data).any(|(_, meta)| meta.tax_bucket.is_some())
			}
			Part::AccountGroups => data.account_groups.values().any(|row| !row.tombstone),
			Part::AccountTypes => account_metas(data).any(|meta| {
				meta.kind.is_some()
					|| meta.label.is_some()
					|| meta.valuation_cadence != ValuationCadence::Off
			}),
			Part::LoanTerms => {
				data.loan_payment_parts.values().any(|row| !row.tombstone)
					|| account_metas(data).any(has_loan_terms)
			}
			Part::Notes => {
				let deleted = deleted_note_ids(data);
				data.notes.iter().any(|(id, text)| {
					!deleted.contains(id)
						&& text.as_ref().is_some_and(|text| !text.trim().is_empty())
				})
			}
			Part::TagColors => data
				.tags
				.values()
				.any(|row| !row.tombstone && row.color.is_some()),
			Part::EmojiAndPictures => has_emoji(data) || has_pictures(data),
			Part::Suggestions => !data.ai_proposals.is_empty(),
			Part::StatementPackets => !data.statement_packets.is_empty(),
			Part::Pins => !data.pins.is_empty(),
			Part::Cards => cards(data).next().is_some(),
		}
	}

	fn words(self, data: &BudgetData, filings: &BTreeSet<Filing>) -> &'static str {
		match self {
			Part::Rules => "rules",
			Part::Bills => bills_and_paychecks(filings).unwrap_or_default(),
			Part::ScheduledTransactions => "scheduled transactions",
			Part::Goals => "goals",
			Part::Reports => "report pages and saved reports",
			Part::WhatIfs => "what-ifs",
			// On a tracking budget the flag carries all of what's left, not only a negative.
			Part::Carryover if data.budget_type == BudgetType::Tracking => {
				"which envelopes roll over their balance"
			}
			Part::Carryover => "which envelopes roll over overspending",
			Part::HeldMoney => "money held for next month",
			Part::SavingsAndDebtPaydown => "which envelopes are for savings or debt paydown",
			Part::TaxBuckets => "tax buckets",
			Part::AccountGroups => "account groups",
			Part::AccountTypes => "account types",
			Part::LoanTerms => "loan details",
			Part::Notes => "notes on envelopes, accounts and months",
			Part::TagColors => "tag colors",
			Part::EmojiAndPictures => match (has_emoji(data), has_pictures(data)) {
				(true, true) => "emoji and pictures",
				(true, false) => "emoji",
				_ => "pictures",
			},
			Part::Suggestions => "suggestions from your AI app",
			Part::StatementPackets => "statement packets",
			Part::Pins => "what you pinned to the sidebar",
			Part::Cards => "cards in your Wallet",
		}
	}

	/// The first of the two sentences in a list: things a person set up, as
	/// opposed to details on envelopes, accounts and months.
	fn is_set_up(self) -> bool {
		matches!(
			self,
			Part::Rules
				| Part::Bills
				| Part::ScheduledTransactions
				| Part::Goals
				| Part::WhatIfs
				| Part::Reports
				| Part::Suggestions
				| Part::StatementPackets
				| Part::Cards
		)
	}
}

fn bills_and_paychecks(filings: &BTreeSet<Filing>) -> Option<&'static str> {
	match (
		filings.contains(&Filing::Bill),
		filings.contains(&Filing::Paycheck),
	) {
		(true, true) => Some("bills and paychecks"),
		(true, false) => Some("bills"),
		(false, true) => Some("paychecks"),
		(false, false) => None,
	}
}

fn has_loan_terms(meta: &AccountMeta) -> bool {
	meta.loan_payment.is_some() || meta.loan_payment_day.is_some() || meta.lender.is_some()
}

fn live_category<'a>(data: &'a BudgetData, id: &CategoryId) -> Option<&'a Category> {
	data.categories.get(id).filter(|row| !row.tombstone)
}

fn is_live_account(data: &BudgetData, id: &AccountId) -> bool {
	data.accounts.get(id).is_some_and(|row| !row.tombstone)
}

fn goals(data: &BudgetData) -> impl Iterator<Item = &Goal> {
	data.goals
		.values()
		.filter(|goal| live_category(data, &goal.category).is_some())
}

fn category_metas(data: &BudgetData) -> impl Iterator<Item = (&Category, &CategoryMeta)> {
	data.category_meta
		.iter()
		.filter_map(|(id, meta)| Some((live_category(data, id)?, meta)))
}

fn has_kind(data: &BudgetData, kind: CategoryKind) -> bool {
	category_metas(data)
		.any(|(category, meta)| CategoryKind::effective(category.is_income, meta.kind).0 == kind)
}

fn account_metas(data: &BudgetData) -> impl Iterator<Item = &AccountMeta> {
	data.account_meta
		.iter()
		.filter(|(id, _)| is_live_account(data, id))
		.map(|(_, meta)| meta)
}

fn identities(data: &BudgetData) -> impl Iterator<Item = &AccountIdentity> {
	data.account_identities
		.iter()
		.filter(|(id, _)| is_live_account(data, id))
		.map(|(_, shown)| shown)
}

fn carried_over(data: &BudgetData) -> impl Iterator<Item = &Category> {
	data.budget_cells
		.values()
		.filter(|cell| cell.carryover)
		.filter_map(|cell| live_category(data, &cell.category))
}

/// In an envelope budget, Actual's carryover flag on an income category holds
/// that month's income for the next one (`server/budget/envelope.ts:162-180`).
fn holds_its_income(data: &BudgetData, category: &Category) -> bool {
	category.is_income && data.budget_type == BudgetType::Envelope
}

fn deleted_note_ids(data: &BudgetData) -> BTreeSet<String> {
	let categories = data
		.categories
		.values()
		.filter(|row| row.tombstone)
		.map(|row| row.id.to_string());
	let groups = data
		.category_groups
		.values()
		.filter(|row| row.tombstone)
		.map(|row| row.id.to_string());
	let accounts = data
		.accounts
		.values()
		.filter(|row| row.tombstone)
		.map(|row| format!("account-{}", row.id));
	categories.chain(groups).chain(accounts).collect()
}

fn has_emoji(data: &BudgetData) -> bool {
	data.category_emoji
		.iter()
		.any(|(id, chosen)| chosen.emoji.is_some() && live_category(data, id).is_some())
		|| identities(data).any(|shown| shown.emoji.is_some())
}

/// Bank logos and uploaded pictures.
fn has_pictures(data: &BudgetData) -> bool {
	identities(data).any(|shown| shown.logo.is_some() || shown.image.is_some())
}

fn cards(data: &BudgetData) -> impl Iterator<Item = &Card> {
	data.cards.values().filter(|card| {
		card.account
			.as_ref()
			.is_none_or(|account| is_live_account(data, account))
	})
}

/// A number or PIN is never in a [`BudgetData`], so this can't say whether one
/// was saved, only that there is a card that could have one.
fn has_cards_with_numbers(data: &BudgetData) -> bool {
	cards(data).any(|card| !card.kind.is_face())
}

/// WAL-6.3 and WAL-6.3a.
fn left_off_cards(data: &BudgetData, words: &str) -> Option<Loss> {
	has_cards_with_numbers(data).then(|| Loss::new(LossKind::LeftOut, 1, words))
}

/// What a JSON export leaves off cards, then what goes along to whoever gets
/// it. Veritas can't open the file again, so no line may say it can.
pub(crate) fn json_review(data: &BudgetData, can_revert: bool, holds_original: bool) -> Vec<Loss> {
	let earlier = can_revert.then_some("the earlier versions kept for Revert Upgrade");
	let mut shared = goes_along(data, earlier);
	if holds_original {
		shared.push("a copy of the Actual file this budget came from".to_owned());
	}
	let mut lines = Vec::new();
	lines.extend(left_off_cards(
		data,
		"Gift and transit card numbers, PINs and pictures aren't in the file, not even encrypted.",
	));
	if !shared.is_empty() {
		lines.push(Loss::new(
			LossKind::GoesAlong,
			shared.len(),
			format!(
				"Anyone you give this file to also gets {}.",
				joined(&shared)
			),
		));
	}
	lines
}

/// In the order the list names them. Notes go last because their words have
/// commas of their own.
const CSV: [Part; 20] = [
	Part::Rules,
	Part::Bills,
	Part::ScheduledTransactions,
	Part::Goals,
	Part::WhatIfs,
	Part::Reports,
	Part::StatementPackets,
	Part::Suggestions,
	Part::Cards,
	Part::Carryover,
	Part::HeldMoney,
	Part::SavingsAndDebtPaydown,
	Part::TaxBuckets,
	Part::AccountGroups,
	Part::AccountTypes,
	Part::LoanTerms,
	Part::TagColors,
	Part::EmojiAndPictures,
	Part::Pins,
	Part::Notes,
];

/// XL1 and XL8 already say budgets can't go, so what a budget month holds
/// isn't named again.
const YNAB_AND_OFX: [Part; 18] = [
	Part::Rules,
	Part::Bills,
	Part::ScheduledTransactions,
	Part::Goals,
	Part::WhatIfs,
	Part::Reports,
	Part::StatementPackets,
	Part::Suggestions,
	Part::Cards,
	Part::SavingsAndDebtPaydown,
	Part::TaxBuckets,
	Part::AccountGroups,
	Part::AccountTypes,
	Part::LoanTerms,
	Part::TagColors,
	Part::EmojiAndPictures,
	Part::Pins,
	Part::Notes,
];

/// "a", "a and b", "a, b and c". A comma goes before the last "and" when an
/// item has an "and" of its own.
fn joined(items: &[String]) -> String {
	match items {
		[] => String::new(),
		[only] => only.clone(),
		[first @ .., last] => {
			let comma = if items.iter().any(|item| item.contains(" and ")) {
				","
			} else {
				""
			};
			format!("{}{comma} and {last}", first.join(", "))
		}
	}
}

fn counted(count: usize, one: &str, many: &str) -> Option<String> {
	match count {
		0 => None,
		1 => Some(format!("1 {one}")),
		_ => Some(format!("{count} {many}")),
	}
}

/// "A CSV export leaves out rules and goals. It also leaves out tag colors.
/// An Actual export doesn't." No word in it agrees with the number of things
/// named, so one item reads as well as eighteen.
fn left_out(
	data: &BudgetData,
	filings: &BTreeSet<Filing>,
	parts: &[Part],
	export: &str,
) -> Option<Loss> {
	let (set_up, details): (Vec<Part>, Vec<Part>) = parts
		.iter()
		.copied()
		.filter(|part| part.is_in(data, filings))
		.partition(|part| part.is_set_up());
	let count = set_up.len() + details.len();
	if count == 0 {
		return None;
	}
	let mut lead = format!("{export} leaves out");
	let mut sentences = Vec::new();
	for group in [set_up, details].iter().filter(|group| !group.is_empty()) {
		let words: Vec<String> = group
			.iter()
			.map(|part| part.words(data, filings).to_owned())
			.collect();
		sentences.push(format!("{lead} {}.", joined(&words)));
		lead = "It also leaves out".to_owned();
	}
	let actual = if has_cards_with_numbers(data) {
		"An Actual export doesn't, though gift and transit card numbers, PINs and pictures stay out of it too."
	} else {
		"An Actual export doesn't."
	};
	sentences.push(actual.to_owned());
	Some(Loss::new(LossKind::LeftOut, count, sentences.join(" ")))
}

pub(crate) fn left_out_of_csv(data: &BudgetData, filings: &BTreeSet<Filing>) -> Option<Loss> {
	left_out(data, filings, &CSV, "A CSV export")
}

pub(crate) fn left_out_of_ynab(data: &BudgetData, filings: &BTreeSet<Filing>) -> Option<Loss> {
	left_out(data, filings, &YNAB_AND_OFX, "A YNAB export")
}

pub(crate) fn left_out_of_ofx(data: &BudgetData, filings: &BTreeSet<Filing>) -> Option<Loss> {
	left_out(data, filings, &YNAB_AND_OFX, "An OFX export")
}

fn has_interest_settings(data: &BudgetData) -> bool {
	let rates = data.account_rates.keys().map(|(account, _)| account);
	rates
		.chain(data.account_interest.keys())
		.any(|account| is_live_account(data, account))
}

/// XL14 and XL15.
pub(crate) fn interest_left_out(data: &BudgetData, waiting: usize) -> Vec<Loss> {
	let settings = has_interest_settings(data).then(|| {
		Loss::new(
			LossKind::LeftOut,
			1,
			"Interest rates and settings aren't in this file, but the interest already recorded is.",
		)
	});
	let waiting = match waiting {
		0 => None,
		1 => Some("1 interest entry is waiting and isn't in this file.".to_owned()),
		n => Some(format!(
			"{n} interest entries are waiting and aren't in this file."
		)),
	}
	.map(|words| Loss::new(LossKind::LeftOut, waiting, words));
	settings.into_iter().chain(waiting).collect()
}

/// "goal targets, dates, icons, colors and history", or only those any goal
/// has. A target Actual can show, or a note line gives, isn't named.
fn goal_details(data: &BudgetData, lines: &NoteLines) -> Option<String> {
	let is_told = |goal: &Goal| {
		goal.status != GoalStatus::Closed && lines.contains_key(goal.category.as_str())
	};
	let details: Vec<String> = [
		(
			goals(data).any(|goal| {
				goal.status != GoalStatus::Closed
					&& !is_told(goal)
					&& !is_target_in_actual(data, goal)
			}),
			"targets",
		),
		(
			goals(data).any(|goal| goal.target_date.is_some() && !is_told(goal)),
			"dates",
		),
		(goals(data).any(|goal| goal.icon.is_some()), "icons"),
		(goals(data).any(|goal| goal.color.is_some()), "colors"),
		(
			goals(data).any(|goal| goal.reached_month.is_some() || goal.closed_month.is_some()),
			"history",
		),
	]
	.into_iter()
	.filter(|(is_there, _)| *is_there)
	.map(|(_, word)| word.to_owned())
	.collect();
	(!details.is_empty()).then(|| format!("goal {}", joined(&details)))
}

/// "bill names and icons", "bill names" or "bill icons". A name Actual had
/// none for is filled in there, so only one that differs is named.
fn bill_details(data: &BudgetData) -> Option<&'static str> {
	let metas = || {
		data.schedule_meta
			.iter()
			.filter(|(id, _)| data.schedules.get(*id).is_some_and(|row| !row.tombstone))
			.map(|(_, meta)| meta)
	};
	match (
		data.schedules.values().any(|row| {
			!row.tombstone
				&& row.name.as_deref().is_some_and(|own| {
					let shown = data.schedule_meta.get(&row.id);
					shown
						.and_then(|meta| meta.display_name.as_deref())
						.is_some_and(|shown| shown.trim() != own.trim())
				})
		}),
		metas().any(|meta| meta.icon.is_some()),
	) {
		(true, true) => Some("bill names and icons"),
		(true, false) => Some("bill names"),
		(false, true) => Some("bill icons"),
		(false, false) => None,
	}
}

/// Only Veritas has these. A dashboard's first five aren't stored until a card
/// or a page is changed, and every budget has those.
fn has_report_cards(data: &BudgetData) -> bool {
	data.report_cards.values().any(|card| !card.tombstone)
}

fn has_chosen_filing(data: &BudgetData) -> bool {
	data.schedules
		.values()
		.filter(|row| !row.tombstone)
		.filter_map(|row| data.schedule_meta.get(&row.id))
		.any(|meta| meta.filed_as.is_some())
}

/// Emoji and bank logos. Uploaded pictures are counted with what goes along.
fn marks(data: &BudgetData) -> Option<&'static str> {
	let logos = identities(data).any(|shown| shown.logo.is_some());
	match (has_emoji(data), logos) {
		(true, true) => Some("emoji and bank logos"),
		(true, false) => Some("emoji"),
		(false, true) => Some("bank logos"),
		(false, false) => None,
	}
}

/// Goals come first because their words have commas of their own.
fn unseen_in_actual(data: &BudgetData, lines: &NoteLines) -> Vec<String> {
	// None of these is a kind of schedule.
	let filings = BTreeSet::new();
	let part = |part: Part| {
		part.is_in(data, &filings)
			.then(|| part.words(data, &filings).to_owned())
	};
	let is_told = |category: &Category| lines.contains_key(category.id.as_str());
	let has_untold_bucket = category_metas(data).any(|(category, meta)| {
		meta.tax_bucket.is_some() && !(is_told(category) && bucket_words(meta).is_some())
	});
	let has_untold_kind = category_metas(data)
		.any(|(category, meta)| kind_words(category, meta).is_some() && !is_told(category));
	let has_untold_loan = data.account_meta.iter().any(|(id, meta)| {
		data.accounts.get(id).is_some_and(|account| {
			!account.tombstone
				&& has_loan_terms(meta)
				&& !(lines.contains_key(&account_note_id(id))
					&& loan_words_say_it_all(account, meta))
		})
	});
	[
		goal_details(data, lines),
		if has_untold_bucket {
			Some("tax buckets".to_owned())
		} else {
			(!data.tax_tags.is_empty()).then(|| "which tags count toward a tax bucket".to_owned())
		},
		has_untold_kind.then(|| Part::SavingsAndDebtPaydown.words(data, &filings).to_owned()),
		if has_untold_loan {
			Some("loan details".to_owned())
		} else {
			data.loan_payment_parts
				.values()
				.any(|row| !row.tombstone)
				.then(|| "loan payment parts like interest and escrow".to_owned())
		},
		part(Part::AccountTypes),
		part(Part::WhatIfs),
		has_report_cards(data).then(|| "Veritas's own report cards".to_owned()),
		part(Part::StatementPackets),
		part(Part::Pins),
		bill_details(data).map(str::to_owned),
		has_chosen_filing(data).then(|| "what you chose under File As".to_owned()),
		marks(data).map(str::to_owned),
		part(Part::Cards),
		data.settings
			.contains_key(&SettingKey::EntityName)
			.then(|| "the name on your statements".to_owned()),
	]
	.into_iter()
	.flatten()
	.collect()
}

/// Actual has no savings or debt paydown, so what leaves the budget accounts
/// through either is spending there (`server/budget/base.ts:121`, `:182`).
fn counted_as_spending(data: &BudgetData) -> Option<&'static str> {
	match (
		has_kind(data, CategoryKind::Savings),
		has_kind(data, CategoryKind::DebtPrincipal),
	) {
		(true, true) => Some(
			"Actual counts money you move off budget through a savings or debt paydown envelope as spending.",
		),
		(true, false) => {
			Some("Actual counts money you move off budget through a savings envelope as spending.")
		}
		(false, true) => Some(
			"Actual counts money you move off budget through a debt paydown envelope as spending.",
		),
		(false, false) => None,
	}
}

/// Pausing completes the schedule in Actual, and only Veritas knows it isn't over.
fn paused(data: &BudgetData) -> usize {
	data.schedules
		.values()
		.filter(|row| !row.tombstone && row.completed)
		.filter(|row| {
			data.schedule_meta
				.get(&row.id)
				.is_some_and(|meta| meta.paused)
		})
		.count()
}

/// `earlier` names what Revert Upgrade needs, when it's offered.
fn goes_along(data: &BudgetData, earlier: Option<&str>) -> Vec<String> {
	let of_accounts = data
		.account_identities
		.values()
		.filter(|shown| shown.image.is_some());
	let of_bills = data
		.schedule_meta
		.values()
		.filter(|meta| meta.image.is_some());
	let of_cards = data
		.cards
		.values()
		.filter(|card| card.shareable_picture().is_some());
	let pictures = of_accounts.count() + of_bills.count() + of_cards.count();
	let has_digits = data.cards.values().any(|card| card.last_four.is_some());
	let has_names = data.cards.values().any(|card| card.name_on_card.is_some());
	let printed = match (has_digits, has_names) {
		(true, true) => Some("the last four digits and names on your cards"),
		(true, false) => Some("the last four digits of your cards"),
		(false, true) => Some("the names printed on your cards"),
		(false, false) => None,
	};
	let has_mappings = data
		.settings
		.get(&SettingKey::CsvMappings)
		.is_some_and(|stored| stored.trim() != "[]");
	[
		counted(
			data.ai_proposals.len(),
			"suggestion from your AI app",
			"suggestions from your AI app",
		),
		counted(pictures, "picture you uploaded", "pictures you uploaded"),
		(!data.statement_packets.is_empty()).then(|| "your statement packets".to_owned()),
		printed.map(str::to_owned),
		has_mappings.then(|| "your saved CSV mappings".to_owned()),
		earlier.map(str::to_owned),
	]
	.into_iter()
	.flatten()
	.collect()
}

/// What the budget's own data doesn't say.
#[derive(Clone, Copy, Debug, Default)]
pub struct OutsideTheBudget {
	/// The app keeps statement pages for this budget on this Mac.
	pub has_statement_pages: bool,
	/// Revert Upgrade is offered for at least one item.
	pub can_revert: bool,
	/// A transfer only Actual will post, because the other account is closed
	/// (bills.md BL-6 rule 11).
	pub actual_posts_to_closed: bool,
	/// The same with a deleted account.
	pub actual_posts_to_deleted: bool,
	/// XL16: bills that pay a loan, which Actual posts as one transfer.
	pub loan_bills: usize,
	/// XL17: dates still owed a rest, which Actual reads as paid.
	pub part_paid_dates: usize,
	/// XL18: dates to come with an amount of their own.
	pub own_amount_dates: usize,
}

const LOAN_BILLS: &str = "When Actual posts a bill that pays a loan, it doesn't split out interest or escrow, so they come off the loan's balance too.";
const PART_PAID: &str = "When you've paid part of a bill or received part of a paycheck, Actual counts that date as finished and doesn't show what's left. If another app rebuilds the file, importing it here keeps the payments and next dates but loses what's left, so that date reads as finished in Veritas too.";
const OWN_AMOUNTS: &str =
	"For a coming date you gave its own amount, Actual shows and posts the usual amount instead.";

/// The `Veritas:` lines an export will write, by note id. Empty when the
/// person turned them off.
pub type NoteLines = BTreeMap<String, String>;

/// "goals, savings envelopes and loans": what the note lines are about.
fn told_in_notes(data: &BudgetData, lines: &NoteLines) -> Vec<String> {
	let told = |has: fn(&Category, &CategoryMeta) -> bool| {
		category_metas(data)
			.any(|(category, meta)| lines.contains_key(category.id.as_str()) && has(category, meta))
	};
	let savings = told(|category, meta| kind_words(category, meta) == Some("savings"));
	let debt = told(|category, meta| kind_words(category, meta) == Some("debt paydown"));
	[
		goals(data)
			.filter(|goal| goal_words(data, goal).is_some())
			.any(|goal| lines.contains_key(goal.category.as_str()))
			.then_some("goals"),
		match (savings, debt) {
			(true, true) => Some("savings and debt paydown envelopes"),
			(true, false) => Some("savings envelopes"),
			(false, true) => Some("debt paydown envelopes"),
			(false, false) => None,
		},
		told(|_, meta| bucket_words(meta).is_some()).then_some("envelopes in a tax bucket"),
		data.account_meta
			.keys()
			.any(|id| lines.contains_key(&account_note_id(id)))
			.then_some("loans"),
	]
	.into_iter()
	.flatten()
	.map(str::to_owned)
	.collect()
}

/// EXA-13: what to know before an Actual export is saved. Everything the core
/// stores is in the file except what's left off cards, so these lines say what Actual won't show or shows
/// another way, what goes along to whoever gets the file, and what never left
/// this Mac. Like the lists above, no word agrees with the number of things named.
pub fn actual_export_review(
	data: &BudgetData,
	outside: OutsideTheBudget,
	note_lines: &NoteLines,
) -> Vec<Loss> {
	let unseen = unseen_in_actual(data, note_lines);
	let earlier = outside
		.can_revert
		.then_some("the earlier versions that Revert Upgrade can put back");
	let shared = goes_along(data, earlier);
	let mut lines = Vec::new();
	if !unseen.is_empty() {
		lines.push(Loss::new(
			LossKind::NotShownInActual,
			unseen.len(),
			format!(
				"Actual won't show {}. All of it stays in the file and comes back when you import it into Veritas.",
				joined(&unseen)
			),
		));
	}
	// Right after the line it narrows, which says all of it stays in the file.
	lines.extend(left_off_cards(
		data,
		"Gift and transit card numbers, PINs and pictures aren't in the file, not even encrypted, so after you import it into Veritas, add back any you'd saved.",
	));
	if has_interest_settings(data) {
		lines.push(Loss::new(
			LossKind::NotShownInActual,
			1,
			"Actual doesn't show rate history or interest settings and won't add interest, but they come back when you import the file here.",
		));
	}
	let estimates = data.estimated_interest().len();
	if estimates > 0 {
		let words = match estimates {
			1 => "1 interest entry is an estimate. Check it in Actual before syncing your bank."
				.to_owned(),
			n => format!(
				"{n} interest entries are estimates. Check them in Actual before syncing your bank."
			),
		};
		lines.push(Loss::new(
			LossKind::ReadsDifferentlyInActual,
			estimates,
			words,
		));
	}
	let told = told_in_notes(data, note_lines);
	if !told.is_empty() {
		lines.push(Loss::new(
			LossKind::AddedForActual,
			note_lines.len(),
			format!(
				"We add a line starting with \"Veritas:\" to the notes on {}, so you can read those details in Actual. If the file comes back to Veritas untouched, we take the line out again, and if you edit it in Actual, it becomes your own text and we stop adding one to that note.",
				joined(&told)
			),
		));
	}
	let unnamed = schedule_names(data).kept_back.len();
	if unnamed > 0 {
		lines.push(Loss::new(
			LossKind::ReadsDifferentlyInActual,
			unnamed,
			format!(
				"Actual shows {unnamed} of your bills, paychecks and scheduled transactions without a name, because another one there already has that name or a budget template uses it."
			),
		));
	}
	if let Some(words) = counted_as_spending(data) {
		lines.push(Loss::new(LossKind::ReadsDifferentlyInActual, 1, words));
	}
	let paused = paused(data);
	if paused > 0 {
		lines.push(Loss::new(
			LossKind::ReadsDifferentlyInActual,
			paused,
			"Actual shows a bill, paycheck or scheduled transaction you've paused as completed, as if it had ended. It comes back paused when you import the file into Veritas.",
		));
	}
	let by_actual = match (
		outside.actual_posts_to_closed,
		outside.actual_posts_to_deleted,
	) {
		(true, true) => Some(
			"We skip a transfer that posts by itself while the account on its other side is closed or deleted, but Actual doesn't. It adds both sides when that account is closed and only one side when it's deleted, on the transfer's date, or as soon as it opens the file if that date has passed.",
		),
		(true, false) => Some(
			"We skip a transfer that posts by itself while the account on its other side is closed, but Actual adds both sides, one of them in the closed account. It does that on the transfer's date, or as soon as it opens the file if that date has passed.",
		),
		(false, true) => Some(
			"We skip a transfer that posts by itself once the account on its other side is deleted, but Actual adds only one side, so money leaves or enters an account with nothing on the other side. It does that on the transfer's date, or as soon as it opens the file if that date has passed.",
		),
		(false, false) => None,
	};
	if let Some(words) = by_actual {
		lines.push(Loss::new(LossKind::ReadsDifferentlyInActual, 1, words));
	}
	for (count, words) in [
		(outside.loan_bills, LOAN_BILLS),
		(outside.part_paid_dates, PART_PAID),
		(outside.own_amount_dates, OWN_AMOUNTS),
	] {
		if count > 0 {
			lines.push(Loss::new(LossKind::ReadsDifferentlyInActual, count, words));
		}
	}
	if !shared.is_empty() {
		lines.push(Loss::new(
			LossKind::GoesAlong,
			shared.len(),
			format!(
				"Anyone you give this file to also gets {}. If your Actual syncs to a server, importing the file sends it there too.",
				joined(&shared)
			),
		));
	}
	if outside.has_statement_pages {
		lines.push(Loss::new(
			LossKind::StaysOnThisMac,
			1,
			"Your statement packets aren't in the file, and neither are the settings kept on this Mac, like the backup folder and what your AI app can see.",
		));
	}
	lines
}

#[cfg(test)]
mod tests {
	use super::*;

	fn list(items: &[&str]) -> String {
		joined(
			&items
				.iter()
				.map(|item| (*item).to_owned())
				.collect::<Vec<_>>(),
		)
	}

	#[test]
	fn a_list_reads_as_a_sentence() {
		assert_eq!(list(&["rules"]), "rules");
		assert_eq!(list(&["rules", "goals"]), "rules and goals");
		assert_eq!(
			list(&["rules", "goals", "reports"]),
			"rules, goals and reports"
		);
		assert_eq!(
			list(&["rules", "bills and paychecks", "goals"]),
			"rules, bills and paychecks, and goals"
		);
	}
}
