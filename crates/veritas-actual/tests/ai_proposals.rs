//! D87 section 2: the AI proposal inbox lives in Veritas-only tables. It
//! survives export and import, and Actual's own tables carry nothing of it.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod common;

use common::{Scratch, fixture, imported};
use veritas_actual::{Access, Store};
use veritas_actual::{
	ExportOutcome, canonical_dump_of_actual_tables, export_actual_zip, import_actual_zip,
};
use veritas_domain::{AiProposal, ProposalChangeKey, ProposalDecision, ProposalId, ProposalSource};

#[test]
fn the_inbox_survives_export_and_import_and_stays_out_of_actuals_tables() {
	let scratch = Scratch::new("ai-proposals");
	let budget = imported(import_actual_zip(
		&fixture("all-features"),
		&scratch.join("budget"),
	));
	let mut store = Store::open(&budget.db_path, Access::ReadWrite).unwrap();
	store.adopt().unwrap();

	let proposal = AiProposal {
		id: ProposalId::new("proposal-1"),
		source: ProposalSource::Bridge,
		received_at: 1_760_000_000_000,
		text: r#"{"changes":[{"id":"c1"},{"id":"c2"}]}"#.to_owned(),
	};
	let approved = ProposalChangeKey {
		proposal: proposal.id.clone(),
		change: "c1".to_owned(),
	};
	let rejected = ProposalChangeKey {
		proposal: proposal.id.clone(),
		change: "c2".to_owned(),
	};
	let mut writer = store.writer().unwrap();
	writer
		.put_ai_proposal(&proposal.id, None, Some(&proposal))
		.unwrap();
	writer
		.put_ai_decision(&approved, None, Some(ProposalDecision::Approved))
		.unwrap();
	writer
		.put_ai_decision(&rejected, None, Some(ProposalDecision::Approved))
		.unwrap();
	writer
		.put_ai_decision(
			&rejected,
			Some(ProposalDecision::Approved),
			Some(ProposalDecision::Rejected),
		)
		.unwrap();
	writer.commit().unwrap();

	let exported = scratch.join("exported.zip");
	match export_actual_zip(&store, &budget.metadata_path, &exported).unwrap() {
		ExportOutcome::Exported(audit) => assert!(audit.is_clean(), "{audit:?}"),
		refused => panic!("export refused: {refused:?}"),
	}
	let reimported = imported(import_actual_zip(&exported, &scratch.join("again")));
	assert!(reimported.audit.is_clean(), "{:?}", reimported.audit);
	let mut again = Store::open(&reimported.db_path, Access::ReadWrite).unwrap();
	again.adopt().unwrap();
	let back = again.load().unwrap().data;
	assert_eq!(back.ai_proposals.len(), 1);
	assert_eq!(back.ai_proposals[&proposal.id], proposal);
	assert_eq!(back.ai_decisions.len(), 2);
	assert_eq!(
		back.ai_decisions[&approved].decision,
		ProposalDecision::Approved
	);
	assert_eq!(
		back.ai_decisions[&rejected].decision,
		ProposalDecision::Rejected
	);

	let mut writer = again.writer().unwrap();
	writer
		.put_ai_decision(&approved, Some(ProposalDecision::Approved), None)
		.unwrap();
	writer.commit().unwrap();
	assert_eq!(again.load().unwrap().data.ai_decisions.len(), 1);

	let plain = imported(import_actual_zip(
		&fixture("all-features"),
		&scratch.join("plain"),
	));
	let mut plain_store = Store::open(&plain.db_path, Access::ReadWrite).unwrap();
	plain_store.adopt().unwrap();
	let plain_zip = scratch.join("plain.zip");
	match export_actual_zip(&plain_store, &plain.metadata_path, &plain_zip).unwrap() {
		ExportOutcome::Exported(audit) => assert!(audit.is_clean(), "{audit:?}"),
		refused => panic!("export refused: {refused:?}"),
	}
	assert_eq!(
		canonical_dump_of_actual_tables(&exported).unwrap(),
		canonical_dump_of_actual_tables(&plain_zip).unwrap()
	);
}
