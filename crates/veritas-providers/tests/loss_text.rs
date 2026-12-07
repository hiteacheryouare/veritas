//! The loss lines in docs/finance/import-export.md (IMP-9) and the ones the
//! review writes are one text. Each line the review can write for a count of
//! several rows must appear in the spec with `{n}` for the count.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::{Account, AccountId, BudgetData, BudgetType, CivilDate, Money};
use veritas_providers::{
	ProviderId, ReviewContext, StagedAccount, StagedAccountKind, StagedTransaction,
	StagedTransactions, review,
};

type Flag = fn(&mut StagedTransaction);

fn day(d: u32) -> CivilDate {
	CivilDate::new(2026, 1, d).unwrap()
}

fn row(n: u32, change: impl Fn(&mut StagedTransaction)) -> StagedTransaction {
	let mut staged = StagedTransaction {
		account: 0,
		external_id: Some(format!("id-{n}")),
		date: day(n),
		amount: Money::from_minor(-100 * i64::from(n)),
		payee: Some(format!("Shop {n}")),
		memo: None,
		check_number: None,
		category_hint: None,
		transfer_hint: None,
		splits: Vec::new(),
		split_mismatch: false,
		type_mismatch: false,
		other_type: false,
		extra_fields: false,
		original_currency: false,
		correction: None,
		csv: None,
	};
	change(&mut staged);
	staged
}

fn spec() -> String {
	std::fs::read_to_string(
		std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../docs/finance/import-export.md"),
	)
	.unwrap()
	.replace("\r\n", "\n")
}

#[test]
fn every_review_loss_line_is_in_the_spec_word_for_word() {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	data.accounts.insert(
		AccountId::new("checking"),
		Account {
			id: AccountId::new("checking"),
			name: "Checking".to_owned(),
			off_budget: false,
			closed: false,
			group: None,
			sort_order: 0.0,
			tombstone: false,
			last_reconciled: None,
		},
	);
	let flags: [(&str, Flag); 8] = [
		("type mismatch", |r| r.type_mismatch = true),
		("category", |r| r.category_hint = Some("Food".to_owned())),
		("transfer", |r| r.transfer_hint = Some("Savings".to_owned())),
		("split", |r| r.split_mismatch = true),
		("future", |r| r.date = CivilDate::new(2027, 1, 1).unwrap()),
		("currency", |r| r.original_currency = true),
		("other type", |r| r.other_type = true),
		("extra fields", |r| r.extra_fields = true),
	];
	let text = spec();
	for (name, flag) in flags {
		let plan = StagedTransactions {
			accounts: vec![StagedAccount::new(
				"Checking".to_owned(),
				StagedAccountKind::Bank,
			)],
			transactions: (1..=3).map(|n| row(n, flag)).collect(),
		};
		let shown = review(
			&ReviewContext {
				data: &data,
				target: &AccountId::new("checking"),
				provider: ProviderId::OFX,
				today: day(31),
			},
			&plan,
			0,
		);
		assert_eq!(shown.losses.len(), 1, "{name}: {:?}", shown.losses);
		let line = shown.losses[0].message.replacen("3 ", "{n} ", 1);
		assert!(
			text.contains(&format!("\"{line}\"")),
			"{name}: the spec has no line `{line}`"
		);
	}
}
