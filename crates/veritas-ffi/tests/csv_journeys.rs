#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! The CSV import journey as the Mac app walks it (docs/finance/csv-import.md,
//! contract v48): map, review, import, link transfers, undo, saved mappings.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	CancelToken, Command, CsvAccountChoice, CsvCategoryChoice, CsvCategoryEntry, CsvDateFormat,
	CsvDateProof, CsvGroupChoice, CsvImportRequest, CsvMapperRequest, CsvNotice, CsvPairsRequest,
	CsvPreset, CsvProposal, CsvRole, CsvSaveMappingRequest, FfiError, NewAccount, NewAccountKind,
	NewBudgetOptions, NumberFormat, NumberStyle, RegisterFilter, RegisterScope, RegisterSort,
	RegisterSortKey, Session, TransferPairIds,
};

struct Unpark(Thread);

impl Wake for Unpark {
	fn wake(self: Arc<Self>) {
		self.0.unpark();
	}
}

fn block_on<F: Future>(future: F) -> F::Output {
	let waker = Waker::from(Arc::new(Unpark(std::thread::current())));
	let mut context = Context::from_waker(&waker);
	let mut future = pin!(future);
	loop {
		if let Poll::Ready(output) = future.as_mut().poll(&mut context) {
			return output;
		}
		std::thread::park();
	}
}

struct Scratch(PathBuf);

impl Scratch {
	fn new() -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-csv-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

const TODAY: &str = "2026-12-07";

fn fixture(name: &str) -> Vec<u8> {
	std::fs::read(
		Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../fixtures/synthetic/providers/csv")
			.join(name),
	)
	.unwrap()
}

fn budget(scratch: &Scratch, accounts: &[(&str, NewAccountKind)]) -> Arc<Session> {
	block_on(Session::create_budget(
		"Household".to_owned(),
		scratch.0.join("Household").display().to_string(),
		NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		},
		NewBudgetOptions {
			retirement_401k: false,
			hsa: false,
			accounts: accounts
				.iter()
				.map(|(name, kind)| NewAccount {
					name: (*name).to_owned(),
					kind: *kind,
					starting_balance: 0,
					loan: None,
					savings_rate: None,
				})
				.collect(),
		},
		TODAY.to_owned(),
		CancelToken::new(),
	))
	.unwrap()
}

fn account_id(session: &Session, name: &str) -> String {
	session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|account| account.name == name)
		.unwrap()
		.id
}

fn total(session: &Session, name: &str) -> i64 {
	session
		.accounts()
		.unwrap()
		.accounts
		.into_iter()
		.find(|account| account.name == name)
		.unwrap()
		.total
}

fn mapper(
	session: &Session,
	file: &[u8],
	mapping: Option<veritas_ffi::CsvMapping>,
) -> veritas_ffi::CsvMapperView {
	block_on(session.csv_mapper(
		CsvMapperRequest {
			file: file.to_vec(),
			mapping,
			start_from_saved_id: None,
			expected_preset: None,
			target_account_id: None,
			tag_excluded: true,
			today: TODAY.to_owned(),
		},
		CancelToken::new(),
	))
	.unwrap()
}

fn request(file: &[u8], mapping: veritas_ffi::CsvMapping) -> CsvImportRequest {
	CsvImportRequest {
		file: file.to_vec(),
		file_name: "export.csv".to_owned(),
		mapping,
		tag_excluded: true,
		target_account_id: None,
		accounts: Vec::new(),
		categories: Vec::new(),
		today: TODAY.to_owned(),
	}
}

fn preview(
	session: &Session,
	request: &CsvImportRequest,
) -> Result<veritas_ffi::CsvImportPreview, FfiError> {
	block_on(session.csv_import_preview(request.clone(), Vec::new(), CancelToken::new()))
}

#[test]
fn a_copilot_export_is_mapped_reviewed_imported_linked_and_undone() {
	let scratch = Scratch::new();
	let session = budget(
		&scratch,
		&[
			("Checking", NewAccountKind::Checking),
			("Visa", NewAccountKind::CreditCard),
		],
	);
	let file = fixture("copilot.csv");

	let shown = mapper(&session, &file, None);
	assert_eq!(
		shown.proposal,
		CsvProposal::Preset {
			preset: CsvPreset::Copilot
		}
	);
	assert!(shown.mapping.reverse_signs);
	assert_eq!(
		shown.date.proof,
		CsvDateProof::Proven {
			format: CsvDateFormat::YearMonthDay
		}
	);
	assert!(shown.ready, "{:?}", shown.problems);
	assert_eq!(shown.unreadable, 0);

	let mut import = request(&file, shown.mapping.clone());
	let first_look = preview(&session, &import).unwrap();
	assert_eq!(first_look.accounts.len(), 2);
	let checking = first_look
		.accounts
		.iter()
		.find(|line| line.name == "Checking")
		.unwrap();
	assert_eq!(
		checking.proposed.as_ref().map(|p| p.name.as_str()),
		Some("Checking"),
		"an exact name is proposed, not chosen"
	);
	assert_eq!(
		first_look.summary.added, 0,
		"every account starts as Not imported"
	);
	assert_eq!(first_look.summary.rows_in_file, 6);

	import.accounts = first_look
		.accounts
		.iter()
		.map(|line| CsvAccountChoice::Existing {
			account_id: account_id(&session, &line.name),
		})
		.collect();
	let review = preview(&session, &import).unwrap();
	let summary = &review.summary;
	assert_eq!(summary.rows_in_file, 6);
	assert_eq!(summary.added, 5);
	assert_eq!(summary.not_imported, 1, "the pending row");
	assert_eq!(
		summary.rows_in_file,
		summary.added
			+ summary.imported_before
			+ summary.repeated_ids
			+ summary.matched_left_out
			+ summary.imported_left_out
			+ summary.linked
			+ summary.not_selected
			+ summary.not_imported
	);
	assert!(
		review
			.losses
			.iter()
			.any(|line| line.contains("marked excluded")),
		"{:?}",
		review.losses
	);

	assert!(
		review
			.accounts
			.iter()
			.all(|line| line.categories_left_off == 0)
	);
	assert!(
		review
			.categories
			.iter()
			.all(|line| line.off_budget_rows == 0)
	);
	assert_eq!(
		review
			.categories
			.iter()
			.map(|line| line.on_budget_rows)
			.sum::<u32>(),
		3,
		"Fitness once and Food twice, all into on-budget Checking"
	);
	let before = total(&session, "Checking");
	session
		.perform(Command::ImportCsv {
			request: import.clone(),
			choices: Vec::new(),
			mark_cleared: false,
			batch: "batch-1".to_owned(),
			value: None,
		})
		.unwrap();
	assert_ne!(total(&session, "Checking"), before);
	assert_eq!(total(&session, "Visa"), 30_000);

	let pairs = block_on(session.csv_transfer_pairs(
		CsvPairsRequest {
			batch: "batch-1".to_owned(),
			file: file.clone(),
			mapping: import.mapping.clone(),
			tag_excluded: true,
			today: TODAY.to_owned(),
		},
		CancelToken::new(),
	))
	.unwrap();
	assert_eq!(pairs.len(), 1);
	assert!(pairs[0].marked);
	assert_eq!(pairs[0].amount, 30_000);
	assert_eq!(pairs[0].message, None, "neither row has a category");

	assert!(
		session
			.perform(Command::MakeTransfers {
				pairs: vec![TransferPairIds {
					first: pairs[0].first.transaction_id.clone(),
					second: "gone".to_owned(),
				}],
			})
			.is_err(),
		"a stale pair links nothing"
	);
	session
		.perform(Command::MakeTransfers {
			pairs: vec![TransferPairIds {
				first: pairs[0].first.transaction_id.clone(),
				second: pairs[0].second.transaction_id.clone(),
			}],
		})
		.unwrap();
	session.undo().unwrap();
	session.undo().unwrap();
	assert_eq!(total(&session, "Checking"), before);
	assert_eq!(total(&session, "Visa"), 0);
}

#[test]
fn the_category_step_creates_categories_in_one_group_and_one_undo_removes_them() {
	let scratch = Scratch::new();
	let session = budget(&scratch, &[("Checking", NewAccountKind::Checking)]);
	let file =
		b"Date,Payee,Amount,Category\n2026-02-03,A,-45.00,Tea\n2026-02-05,B,-15.00,Cake\n".to_vec();
	let shown = mapper(&session, &file, None);
	let mut mapping = shown.mapping.clone();
	mapping.date_format = Some(CsvDateFormat::YearMonthDay);
	assert_eq!(
		mapping.roles[3], None,
		"a category column is a hint until the user maps it"
	);
	mapping.roles[3] = Some(CsvRole::Category);
	let mut import = request(&file, mapping);
	import.target_account_id = Some(account_id(&session, "Checking"));
	let all_tea = |name: &str| CsvCategoryEntry {
		text: name.to_owned(),
		choice: CsvCategoryChoice::Create {
			name: name.to_owned(),
			group: CsvGroupChoice::New {
				name: "Imported".to_owned(),
			},
		},
	};
	import.categories = vec![all_tea("Tea"), all_tea("Cake")];
	let review = preview(&session, &import).unwrap();
	assert_eq!(review.categories.len(), 2);
	assert!(review.categories.iter().all(|line| line.proposed.is_none()));
	assert!(
		review
			.losses
			.contains(&"2 categories will be created.".to_owned())
	);

	session
		.perform(Command::ImportCsv {
			request: import,
			choices: Vec::new(),
			mark_cleared: false,
			batch: "batch-2".to_owned(),
			value: None,
		})
		.unwrap();
	let page = session
		.register(
			RegisterScope::All,
			RegisterFilter::default(),
			RegisterSort {
				key: RegisterSortKey::Date,
				ascending: true,
			},
			0,
			50,
		)
		.unwrap();
	assert_eq!(page.total, 2);
	session.undo().unwrap();
	let page = session
		.register(
			RegisterScope::All,
			RegisterFilter::default(),
			RegisterSort {
				key: RegisterSortKey::Date,
				ascending: true,
			},
			0,
			50,
		)
		.unwrap();
	assert_eq!(page.total, 0);
}

#[test]
fn the_sign_switch_notice_and_date_ambiguity_come_from_the_core() {
	let scratch = Scratch::new();
	let session = budget(&scratch, &[("Checking", NewAccountKind::Checking)]);
	let file = b"Date,Amount\n01/02/2026,12.00\n03/04/2026,3.00\n".to_vec();
	let shown = mapper(&session, &file, None);
	assert!(
		matches!(shown.date.proof, CsvDateProof::Ambiguous { .. }),
		"{:?}",
		shown.date.proof
	);
	assert!(shown.mapping.date_format.is_none());
	assert!(!shown.ready);
	assert_eq!(shown.date.samples[0].text, "01/02/2026");
	let mut mapping = shown.mapping.clone();
	mapping.date_format = Some(CsvDateFormat::MonthDayYear);
	let again = mapper(&session, &file, Some(mapping));
	assert!(again.ready, "{:?}", again.problems);
	assert!(again.notices.contains(&CsvNotice::AllOneSign));
	assert_eq!((again.money_in, again.money_out), (1500, 0));
}

#[test]
fn a_ynab_register_is_proposed_its_preset_and_the_notice_pointing_at_the_ynab_import() {
	let scratch = Scratch::new();
	let session = budget(&scratch, &[("Checking", NewAccountKind::Checking)]);
	let file = std::fs::read(
		Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../fixtures/synthetic/providers/ynab/checking-Register.csv"),
	)
	.unwrap();
	let shown = mapper(&session, &file, None);
	assert_eq!(shown.preset, Some(veritas_ffi::CsvPreset::Ynab));
	assert!(shown.notices.contains(&CsvNotice::YnabRegister));
	assert!(shown.ready, "{:?}", shown.problems);
	let plain = mapper(&session, &fixture("mint.csv"), None);
	assert!(!plain.notices.contains(&CsvNotice::YnabRegister));
}

#[test]
fn saved_mappings_are_listed_updated_and_deleted_outside_undo() {
	let scratch = Scratch::new();
	let session = budget(&scratch, &[("Checking", NewAccountKind::Checking)]);
	let file = b"Date,Payee,Amount\n2026-02-03,A,-45.00\n".to_vec();
	let mut mapping = mapper(&session, &file, None).mapping;
	mapping.date_format = Some(CsvDateFormat::YearMonthDay);
	session
		.save_csv_mapping(CsvSaveMappingRequest {
			replace_id: None,
			name: "Everyday".to_owned(),
			file: Some(file.clone()),
			mapping: mapping.clone(),
			account_id: Some(account_id(&session, "Checking")),
		})
		.unwrap();
	let saved = session.csv_saved_mappings().unwrap();
	assert_eq!(saved.len(), 1);
	assert_eq!(saved[0].column_count, 3);
	assert!(saved[0].summary.contains(&"Dates Y M D".to_owned()));

	let proposed = mapper(&session, &file, None);
	assert_eq!(
		proposed.proposal,
		CsvProposal::Saved {
			id: saved[0].id.clone(),
			name: "Everyday".to_owned()
		}
	);

	let mut changed = saved[0].mapping.clone();
	changed.reverse_signs = true;
	session
		.save_csv_mapping(CsvSaveMappingRequest {
			replace_id: Some(saved[0].id.clone()),
			name: "Everyday card".to_owned(),
			file: None,
			mapping: changed,
			account_id: None,
		})
		.unwrap();
	let saved = session.csv_saved_mappings().unwrap();
	assert_eq!(saved.len(), 1);
	assert_eq!(saved[0].name, "Everyday card");
	assert!(saved[0].summary.contains(&"Signs reversed".to_owned()));
	assert_eq!(
		saved[0].mapping.roles, mapping.roles,
		"roles stay without a file"
	);

	let mut import = request(&file, saved[0].mapping.clone());
	import.target_account_id = Some(account_id(&session, "Checking"));
	session
		.perform(Command::ImportCsv {
			request: import,
			choices: Vec::new(),
			mark_cleared: false,
			batch: "batch-3".to_owned(),
			value: None,
		})
		.unwrap();
	session.undo().unwrap();
	assert_eq!(
		session.csv_saved_mappings().unwrap().len(),
		1,
		"undoing an import never removes a mapping"
	);
	assert!(!session.csv_mappings_unreadable().unwrap());
	session.discard_unreadable_csv_mappings().unwrap();
	assert_eq!(
		session.csv_saved_mappings().unwrap().len(),
		1,
		"a value that reads fine is not discarded"
	);
	session.delete_csv_mapping(saved[0].id.clone()).unwrap();
	assert!(session.csv_saved_mappings().unwrap().is_empty());
	assert!(session.delete_csv_mapping("gone".to_owned()).is_err());
}

#[test]
fn a_reimport_counts_categories_over_the_rows_to_be_added_and_keeps_each_lines_file_rows() {
	let scratch = Scratch::new();
	let session = budget(
		&scratch,
		&[
			("Checking", NewAccountKind::Checking),
			("Brokerage", NewAccountKind::Investment),
		],
	);
	let first = b"Date,Payee,Amount,Category,Account\n2026-02-03,Bistro,-45.00,Dining,Checking\n2026-02-04,Bistro,-20.00,Dining,Brokerage\n".to_vec();
	let shown = mapper(&session, &first, None);
	let mut mapping = shown.mapping.clone();
	mapping.date_format = Some(CsvDateFormat::YearMonthDay);
	mapping.roles[3] = Some(CsvRole::Category);
	mapping.roles[4] = Some(CsvRole::Account);
	let build = |file: &[u8]| {
		let mut import = request(file, mapping.clone());
		import.accounts = ["Checking", "Brokerage"]
			.iter()
			.map(|name| CsvAccountChoice::Existing {
				account_id: account_id(&session, name),
			})
			.collect();
		import.categories = vec![CsvCategoryEntry {
			text: "Dining".to_owned(),
			choice: CsvCategoryChoice::Create {
				name: "Dining".to_owned(),
				group: CsvGroupChoice::New {
					name: "Imported".to_owned(),
				},
			},
		}];
		import
	};
	let counts = |file: &[u8]| {
		let review = preview(&session, &build(file)).unwrap();
		review
			.accounts
			.iter()
			.map(|line| (line.rows, line.categorized_rows, line.categories_left_off))
			.collect::<Vec<_>>()
	};
	assert_eq!(counts(&first), vec![(1, 1, 0), (1, 1, 1)]);
	assert_eq!(
		preview(&session, &build(&first)).unwrap().already_imported,
		None
	);
	let left_out = {
		let mut import = build(&first);
		import.accounts = vec![CsvAccountChoice::LeaveOut, CsvAccountChoice::LeaveOut];
		preview(&session, &import).unwrap()
	};
	assert_eq!(
		left_out
			.accounts
			.iter()
			.map(|line| (line.categorized_rows, line.categories_left_off))
			.collect::<Vec<_>>(),
		vec![(1, 0), (1, 0)],
		"a line left out still counts the file's categorized rows"
	);
	assert_eq!(left_out.already_imported, None);

	session
		.perform(Command::ImportCsv {
			request: build(&first),
			choices: Vec::new(),
			mark_cleared: false,
			batch: "batch-reimport".to_owned(),
			value: None,
		})
		.unwrap();
	assert_eq!(counts(&first), vec![(1, 0, 0), (1, 0, 0)]);
	assert_eq!(
		preview(&session, &build(&first))
			.unwrap()
			.already_imported
			.as_deref(),
		Some("This file is already imported. Every row in it is in the budget.")
	);

	let mut more = first.clone();
	more.extend_from_slice(b"2026-02-10,Cafe,-10.00,Dining,Brokerage\n");
	assert_eq!(counts(&more), vec![(1, 0, 0), (2, 1, 1)]);
	assert_eq!(
		preview(&session, &build(&more)).unwrap().already_imported,
		None
	);
}
