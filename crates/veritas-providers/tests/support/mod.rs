#![allow(dead_code)]

use std::path::{Path, PathBuf};

use veritas_actual::{Access, ImportOutcome, Store, import_actual_zip};
use veritas_domain::{AccountIdentity, BudgetData, CategoryEmoji, ImportSource};
use veritas_providers::{
	ImportError, ImportInput, ImportOptions, ImportPlan, ImportProvider, OfxImport, PlanContent,
	QifImport, StagedTransactions,
};

pub fn fixture_path(relative: &str) -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic")
		.join(relative)
}

pub fn fixture_bytes(relative: &str) -> Vec<u8> {
	std::fs::read(fixture_path(relative)).unwrap()
}

pub fn parse_ofx(relative: &str) -> Result<ImportPlan, ImportError> {
	let bytes = fixture_bytes(relative);
	OfxImport.parse(
		&ImportInput {
			bytes: &bytes,
			file_name: relative,
		},
		&ImportOptions::default(),
	)
}

pub fn parse_qif(relative: &str, options: ImportOptions) -> Result<ImportPlan, ImportError> {
	let bytes = fixture_bytes(relative);
	QifImport.parse(
		&ImportInput {
			bytes: &bytes,
			file_name: relative,
		},
		&options,
	)
}

pub fn staged(plan: &ImportPlan) -> &StagedTransactions {
	match &plan.content {
		PlanContent::Transactions(staged) => staged,
		PlanContent::Budget { .. } => panic!("a transaction plan was expected"),
	}
}

/// A fixture budget, imported and loaded the way the app would.
pub fn load_fixture(name: &str) -> BudgetData {
	let dir = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
		"providers-{name}-{}-{:?}",
		std::process::id(),
		std::thread::current().id()
	));
	let _ = std::fs::remove_dir_all(&dir);
	std::fs::create_dir_all(&dir).unwrap();
	let outcome = import_actual_zip(&fixture_path(&format!("{name}.zip")), &dir.join("budget"));
	let data = match outcome.unwrap() {
		ImportOutcome::Imported(budget) => {
			let mut store = Store::open(&budget.db_path, Access::ReadWrite).unwrap();
			store.adopt().unwrap();
			store.load().unwrap().data
		}
		other => panic!("the fixture should import, got {other:?}"),
	};
	let _ = std::fs::remove_dir_all(&dir);
	data
}

/// The same budget with one of each Veritas-only row, so a test reaches them.
pub fn with_veritas_rows(mut data: BudgetData) -> BudgetData {
	let account = data.accounts.keys().next().unwrap().clone();
	let category = data.categories.keys().next().unwrap().clone();
	let transaction = data.transactions.keys().next().unwrap().clone();
	data.account_identities.insert(
		account.clone(),
		AccountIdentity {
			emoji: Some("\u{1F3E6}".to_owned()),
			logo: None,
			image: Some((0..=255u8).collect()),
		},
	);
	data.category_emoji.insert(
		category,
		CategoryEmoji {
			emoji: Some("\u{1F955}".to_owned()),
		},
	);
	data.import_sources.insert(
		transaction,
		ImportSource {
			provider: "ofx".to_owned(),
			account,
			external_id: Some("20260105-1".to_owned()),
			fingerprint: Some("v1|a|2026-01-05|-450|cafe|0".to_owned()),
			batch: "batch-1".to_owned(),
		},
	);
	data
}
