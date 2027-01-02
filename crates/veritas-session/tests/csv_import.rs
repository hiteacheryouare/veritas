//! docs/finance/csv-import.md through a real session: CSV-E6 to E9, E11, E12,
//! E14 and E15, the row-count identity (CSV-12), a CSV against an OFX of the
//! same period (CSV-11), saved mappings (CSV-6) and the transfer pairs of
//! CSV-10.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

mod support;

use std::collections::BTreeSet;
use std::path::Path;

use support::TempDir;
use veritas_actual::Store;
use veritas_domain::{
	AccountId, AccountMeta, AccountMetaRow, BudgetData, CategoryGroupId, CategoryId, CategoryKind,
	CivilDate, CoreError, ImportSource, Money, NewAccount, NewAccountKind, NewBudget, NumberFormat,
	NumberStyle, Row, Transaction, TransactionId, ValuationSource, YearMonth,
};
use veritas_providers::csv_import::{
	self, DateFormat, Delimiter, MapperInput, Mapping, Options, Preset, Role, SavedMapping,
};
use veritas_providers::{DecimalMark, RowAction};
use veritas_reports::{Period, classify, net_profit};
use veritas_session::csv_import::{
	AccountChoice, CategoryChoice, CsvImport, GroupChoice, MarkKey, Prepared, Spec, Summary,
	TransferPair, delete_mapping, discard_unreadable_mappings, marked_rows, prepare,
	readable_saved_mappings, save_mapping, saved_mappings, saved_mappings_unreadable, summary,
	transfer_pairs,
};
use veritas_session::import::{Choice, Source, TransactionImport, VALUED_WARNING};
use veritas_session::kinds::set_kind;
use veritas_session::make_transfer::{make_transfer, make_transfers};
use veritas_session::valuations::{ValueEntry, set_value};
use veritas_session::{PlannedRows, Session, SessionOptions, UndoName};

type Live = Session<Store>;

const NOW_MS: f64 = 1_800_000_000_000.0;

fn date(text: &str) -> CivilDate {
	let parts: Vec<u32> = text.split('-').map(|p| p.parse().unwrap()).collect();
	CivilDate::new(i32::try_from(parts[0]).unwrap(), parts[1], parts[2]).unwrap()
}

fn today() -> CivilDate {
	date("2026-12-07")
}

struct World {
	_dir: TempDir,
	path: std::path::PathBuf,
	session: Live,
}

fn open_world(accounts: &[(&str, NewAccountKind)]) -> World {
	let dir = TempDir::new("csv");
	let path = dir.path().join("Household");
	let budget = NewBudget {
		name: "Household".to_owned(),
		format: NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: true,
			symbol_space: false,
		},
		retirement_401k: false,
		hsa: false,
		accounts: accounts
			.iter()
			.map(|(name, kind)| NewAccount {
				name: (*name).to_owned(),
				kind: *kind,
				starting_balance: Money::ZERO,
				loan: None,
			})
			.collect(),
	};
	let session = Live::create_budget(&path, &budget, SessionOptions::default()).unwrap();
	World {
		_dir: dir,
		path,
		session,
	}
}

impl World {
	fn data(&self) -> &BudgetData {
		self.session.data().unwrap()
	}

	fn account(&self, name: &str) -> AccountId {
		self.data()
			.accounts
			.values()
			.find(|account| !account.tombstone && account.name == name)
			.unwrap_or_else(|| panic!("no account {name}"))
			.id
			.clone()
	}

	fn rows(&self, name: &str) -> Vec<Transaction> {
		let id = self.account(name);
		let mut rows: Vec<Transaction> = self
			.data()
			.transactions
			.values()
			.filter(|row| !row.tombstone && row.account == id)
			.cloned()
			.collect();
		rows.sort_by_key(|row| (row.date, row.amount.minor(), row.id.clone()));
		rows
	}

	fn balance(&self, name: &str) -> i64 {
		self.rows(name).iter().map(|row| row.amount.minor()).sum()
	}

	fn group(&mut self, name: &str) -> CategoryGroupId {
		let (rows, id) = veritas_session::categories::create_group(self.data(), name).unwrap();
		self.write(rows);
		id
	}

	fn category(&mut self, group: &CategoryGroupId, name: &str) -> CategoryId {
		let (rows, id) =
			veritas_session::categories::create_category(self.data(), group, name).unwrap();
		self.write(rows);
		id
	}

	fn named_category(&self, name: &str) -> CategoryId {
		self.data()
			.categories
			.values()
			.find(|category| !category.tombstone && category.name == name)
			.unwrap_or_else(|| panic!("no category {name}"))
			.id
			.clone()
	}

	fn write(&mut self, rows: Vec<Row>) {
		self.session
			.perform(&PlannedRows {
				name: UndoName::ImportTransactions,
				rows,
			})
			.unwrap();
	}

	fn hand_entered(&mut self, account: &str, day: &str, minor: i64) -> TransactionId {
		self.entered(account, day, minor, false)
	}

	fn starting_balance(&mut self, account: &str, day: &str, minor: i64) -> TransactionId {
		self.entered(account, day, minor, true)
	}

	fn entered(
		&mut self,
		account: &str,
		day: &str,
		minor: i64,
		starting_balance: bool,
	) -> TransactionId {
		let id = TransactionId::new(format!("hand-{day}-{minor}"));
		let row = Transaction {
			id: id.clone(),
			account: self.account(account),
			date: date(day),
			amount: Money::from_minor(minor),
			payee: None,
			imported_payee: None,
			category: None,
			notes: None,
			cleared: false,
			reconciled: false,
			split: veritas_domain::SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance,
			sort_order: 0.0,
			tombstone: false,
			split_error: None,
		};
		self.write(vec![Row::Transaction(row)]);
		id
	}

	fn prepared(&self, file: &str, spec: &Spec) -> Prepared {
		self.prepared_result(file, spec).unwrap()
	}

	fn prepared_result(&self, file: &str, spec: &Spec) -> Result<Prepared, CoreError> {
		prepare(
			self.data(),
			file.as_bytes(),
			"file.csv",
			spec,
			today(),
			NOW_MS,
		)
	}

	fn command(&self, file: &str, spec: &Spec, choices: Vec<Choice>, batch: &str) -> CsvImport {
		CsvImport {
			bytes: file.as_bytes().to_vec(),
			file_name: "file.csv".to_owned(),
			spec: spec.clone(),
			choices,
			mark_cleared: false,
			today: today(),
			now_ms: NOW_MS,
			batch: batch.to_owned(),
			value: None,
			cancel: veritas_session::CancelToken::default(),
		}
	}

	fn import(&mut self, file: &str, spec: &Spec, batch: &str) -> Result<(), CoreError> {
		let command = self.command(file, spec, Vec::new(), batch);
		self.session.perform(&command).map(|_| ())
	}

	fn summary(&self, file: &str, spec: &Spec, choices: &[Choice]) -> Summary {
		summary(&self.prepared(file, spec), choices).unwrap()
	}

	fn reopen(self) -> World {
		let World {
			_dir,
			path,
			session,
		} = self;
		drop(session);
		let session = Live::open(&path, SessionOptions::default()).unwrap();
		World {
			_dir,
			path,
			session,
		}
	}
}

fn bank(roles: &[Option<Role>], format: DateFormat) -> Mapping {
	Mapping {
		delimiter: Some(Delimiter::Comma),
		roles: roles.to_vec(),
		date_format: Some(format),
		..Mapping::default()
	}
}

fn spec(mapping: Mapping, target: Option<AccountId>) -> Spec {
	Spec {
		mapping,
		tag_excluded: true,
		target,
		accounts: Vec::new(),
		categories: Vec::new(),
	}
}

fn date_payee_amount() -> Mapping {
	bank(
		&[Some(Role::Date), Some(Role::Payee), Some(Role::Amount)],
		DateFormat::YearMonthDay,
	)
}

fn fixture(name: &str) -> String {
	let path = Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic/providers/csv")
		.join(name);
	String::from_utf8(std::fs::read(path).unwrap()).unwrap()
}

fn mapper_proposal(file: &str, saved: &[SavedMapping], target: Option<&str>) -> Mapping {
	csv_import::preview(MapperInput {
		bytes: file.as_bytes(),
		mapping: None,
		saved,
		expected: None,
		target_account: target,
		options: Options {
			today: today(),
			tag_excluded: true,
		},
	})
	.unwrap()
	.mapping
}

fn loss_texts(prepared: &Prepared) -> Vec<String> {
	prepared
		.losses
		.iter()
		.map(|loss| loss.message.clone())
		.collect()
}

fn month_totals(data: &BudgetData, month: &str) -> (i64, i64) {
	let classification = classify(data);
	let report = net_profit(
		data,
		&classification,
		Period::month(YearMonth::parse(month).unwrap()),
	)
	.unwrap();
	(
		report.expenses.total.minor(),
		report.net_profit.total.minor(),
	)
}

fn income_total(data: &BudgetData, month: &str) -> i64 {
	let classification = classify(data);
	net_profit(
		data,
		&classification,
		Period::month(YearMonth::parse(month).unwrap()),
	)
	.unwrap()
	.income
	.total
	.minor()
}

fn pairs_of(data: &BudgetData, batch: &str, marked: &BTreeSet<MarkKey>) -> Vec<TransferPair> {
	transfer_pairs(data, batch, marked, today()).unwrap()
}

const FILE_A: &str = "Date,Payee,Amount\n2026-01-30,Coffee Co,-4.50\n2026-01-31,COFFEE CO,-4.50\n2026-01-31,Market,-12.00\n";
const FILE_B: &str = "Date,Payee,Amount\n2026-01-31,Coffee Co,-4.50\n2026-01-31,Coffee Co,-4.50\n2026-01-31,Market,-12.00\n2026-02-02,Payroll,\"2,500.00\"\n";

#[test]
fn csv_e6_an_overlapping_range_adds_only_the_new_rows() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let spec = spec(date_payee_amount(), Some(chk));
	world.import(FILE_A, &spec, "a").unwrap();
	assert_eq!(world.balance("CHK"), -2100);

	let before = world.summary(FILE_B, &spec, &[]);
	assert_eq!(
		(before.rows_in_file, before.added, before.imported_before),
		(4, 2, 2)
	);
	assert_eq!(before.terms(), before.rows_in_file);
	assert_eq!((before.money_in, before.money_out), (250_000, 450));

	world.import(FILE_B, &spec, "b").unwrap();
	assert_eq!(world.balance("CHK") - -2100, -450 + 250_000);

	let again = world.summary(FILE_B, &spec, &[]);
	assert_eq!((again.added, again.imported_before), (0, 4));
	let error = world.import(FILE_B, &spec, "c").unwrap_err();
	assert!(error.to_string().contains("Nothing is selected"), "{error}");
}

#[test]
fn an_import_is_one_undo_step_with_a_snapshot_and_undoing_it_restores_the_budget() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let spec = spec(date_payee_amount(), Some(chk));
	world.import(FILE_A, &spec, "a").unwrap();
	assert_eq!(
		world.session.undo_name(),
		Some(UndoName::ImportTransactions)
	);
	assert!(
		world
			.session
			.snapshots()
			.unwrap()
			.iter()
			.any(|snapshot| snapshot.reason == veritas_session::SnapshotReason::Import)
	);
	world.session.undo().unwrap();
	assert_eq!(world.balance("CHK"), 0);
	assert!(world.rows("CHK").is_empty());
}

const APP_FILE: &str = "Date,Payee,Amount,Id,Account\n\
2026-03-01,Shop,-10.00,a1,Checking\n\
2026-03-01,Shop,-10.00,a1,Checking\n\
2026-03-02,Old,-20.00,a2,Checking\n\
2026-03-03,Elsewhere,-30.00,b1,Savings\n\
2026-03-04,Broken,abc,b2,Checking\n\
2026-03-05,Match,-50.00,a3,Checking\n\
2026-03-09,Chosen away,-5.00,a4,Checking\n\
2026-03-10,Fresh,-7.00,a5,Checking\n";

fn app_mapping() -> Mapping {
	bank(
		&[
			Some(Role::Date),
			Some(Role::Payee),
			Some(Role::Amount),
			Some(Role::Id),
			Some(Role::Account),
		],
		DateFormat::YearMonthDay,
	)
}

#[test]
fn csv_12_every_row_of_the_file_is_in_exactly_one_term() {
	let mut world = open_world(&[
		("Checking", NewAccountKind::Checking),
		("Savings", NewAccountKind::Savings),
	]);
	let chk = world.account("Checking");
	let mut spec = spec(app_mapping(), None);
	spec.accounts = vec![AccountChoice::Existing(chk), AccountChoice::LeaveOut];
	// a2 was imported before, from an earlier file.
	let earlier = "Date,Payee,Amount,Id,Account\n2026-03-02,Old,-20.00,a2,Checking\n";
	world.import(earlier, &spec, "earlier").unwrap();
	world.hand_entered("Checking", "2026-03-06", -5000);

	let chosen_away = Choice {
		row: 5,
		action: RowAction::Skip,
		existing: None,
		toward: None,
	};
	let prepared = world.prepared(APP_FILE, &spec);
	let shown = summary(&prepared, std::slice::from_ref(&chosen_away)).unwrap();
	assert_eq!(shown.rows_in_file, 8);
	assert_eq!(shown.repeated_ids, 1, "the identical id repeat");
	assert_eq!(shown.imported_before, 1, "a2");
	assert_eq!(
		shown.not_imported, 2,
		"the Savings row and the broken amount"
	);
	assert_eq!(shown.matched_left_out, 1, "the row typed by hand");
	assert_eq!(shown.not_selected, 1, "the row the user chose to leave out");
	assert_eq!(shown.added, 2, "a1 and a5");
	assert_eq!(shown.terms(), shown.rows_in_file);
	assert_eq!((shown.money_in, shown.money_out), (0, 1700));
	assert!(loss_texts(&prepared).contains(
		&"1 row belongs to an account you chose not to import and was left out.".to_owned()
	));
}

#[test]
fn csv_e7_a_hand_entered_row_is_offered_and_attaching_adds_nothing() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let hand = world.hand_entered("CHK", "2026-03-10", -5000);
	let spec = spec(date_payee_amount(), Some(chk));
	let file = "Date,Payee,Amount\n2026-03-12,Rent,-50.00\n";

	let default = world.summary(file, &spec, &[]);
	assert_eq!((default.added, default.matched_left_out), (0, 1));

	let attach = Choice {
		row: 0,
		action: RowAction::Attach,
		existing: Some(hand.clone()),
		toward: None,
	};
	let shown = world.summary(file, &spec, std::slice::from_ref(&attach));
	assert_eq!((shown.added, shown.linked), (0, 1));
	let command = world.command(file, &spec, vec![attach], "attach");
	world.session.perform(&command).unwrap();
	assert_eq!(world.rows("CHK").len(), 1, "attaching adds no row");
	assert!(world.data().import_sources.contains_key(&hand));

	let again = world.summary(file, &spec, &[]);
	assert_eq!(
		(again.added, again.matched_left_out, again.imported_before),
		(0, 0, 1),
		"a row with an import source is never matched again"
	);
}

const DINING: &str = "Date,Payee,Amount,Category\n2026-02-03,A,-45.00,Dining\n2026-02-05,B,-15.00,Dining\n2026-02-07,C,10.00,Dining\n2026-02-09,Boss,2500.00,Paycheck\n";

fn category_mapping() -> Mapping {
	bank(
		&[
			Some(Role::Date),
			Some(Role::Payee),
			Some(Role::Amount),
			Some(Role::Category),
		],
		DateFormat::YearMonthDay,
	)
}

#[test]
fn csv_e8_a_category_step_assigns_by_click_and_warns_about_refunds() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let food = world.group("Eating Out");
	let dining = world.category(&food, "Dining");
	let income = world
		.data()
		.category_groups
		.values()
		.find(|group| group.is_income)
		.unwrap()
		.id
		.clone();

	let mut spec = spec(category_mapping(), Some(chk));
	let lines = csv_import::open(DINING.as_bytes(), &spec.mapping)
		.map(|file| {
			csv_import::analyze(
				&file,
				&spec.mapping,
				&Options {
					today: today(),
					tag_excluded: true,
				},
			)
			.unwrap()
			.category_lines()
		})
		.unwrap();
	let line = lines.iter().find(|line| line.text == "Dining").unwrap();
	assert_eq!((line.rows, line.money_in, line.money_out), (3, 1000, 6000));

	spec.categories = vec![
		(
			"Dining".to_owned(),
			CategoryChoice::Existing(dining.clone()),
		),
		(
			"Paycheck".to_owned(),
			CategoryChoice::Create {
				name: "Paycheck".to_owned(),
				group: GroupChoice::Existing(income),
			},
		),
	];
	let prepared = world.prepared(DINING, &spec);
	let texts = loss_texts(&prepared);
	assert!(texts.contains(
		&"1 row enters the account and will reduce spending in Dining. Choose an income category if this is income."
			.to_owned()
	));
	assert!(texts.contains(&"1 category will be created.".to_owned()));
	assert!(
		!texts
			.iter()
			.any(|text| text.contains("reduce spending in Paycheck")),
		"an income category is not warned about"
	);

	world.import(DINING, &spec, "dining").unwrap();
	let rows = world.rows("CHK");
	let in_dining: i64 = rows
		.iter()
		.filter(|row| row.category.as_ref() == Some(&dining))
		.map(|row| row.amount.minor())
		.sum();
	assert_eq!(in_dining, -5000);
	let paycheck = world.named_category("Paycheck");
	assert_eq!(world.data().category_kind(&paycheck), CategoryKind::Income);
	assert!(
		rows.iter()
			.any(|row| row.category.as_ref() == Some(&paycheck))
	);

	world.session.undo().unwrap();
	assert!(
		!world
			.data()
			.categories
			.values()
			.any(|category| !category.tombstone && category.name == "Paycheck"),
		"undoing the import takes the category it created"
	);
}

#[test]
fn csv_e8_leaving_the_step_alone_imports_uncategorized_and_counts_the_hints() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let spec = spec(category_mapping(), Some(chk));
	let prepared = world.prepared(DINING, &spec);
	assert!(
		loss_texts(&prepared)
			.contains(&"4 rows had a category in the file that wasn't imported.".to_owned())
	);
	world.import(DINING, &spec, "plain").unwrap();
	assert!(world.rows("CHK").iter().all(|row| row.category.is_none()));
}

#[test]
fn csv_e8_a_source_category_changes_nothing_unless_the_user_assigns_it() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let spec = spec(category_mapping(), Some(chk));
	world.import(DINING, &spec, "plain").unwrap();
	let classified = classify(world.data());
	let kinds: Vec<_> = world
		.rows("CHK")
		.iter()
		.map(|row| classified.get(&row.id).unwrap().decision.table_row())
		.collect();

	let mut renamed = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = renamed.account("CHK");
	let spec = self::spec(category_mapping(), Some(chk));
	renamed
		.import(&DINING.replace("Paycheck", "Wages"), &spec, "plain")
		.unwrap();
	let classified = classify(renamed.data());
	let again: Vec<_> = renamed
		.rows("CHK")
		.iter()
		.map(|row| classified.get(&row.id).unwrap().decision.table_row())
		.collect();
	assert_eq!(kinds, again);
}

#[test]
fn csv_e9_starting_balances_is_never_a_target_and_never_created() {
	let world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let opening = world.named_category("Starting Balances");
	let income = world.data().categories.get(&opening).unwrap().group.clone();

	let mut spec = spec(category_mapping(), Some(chk));
	spec.categories = vec![(
		"Dining".to_owned(),
		CategoryChoice::Existing(opening.clone()),
	)];
	let refused = prepare(
		world.data(),
		DINING.as_bytes(),
		"file.csv",
		&spec,
		today(),
		NOW_MS,
	)
	.err()
	.expect("refused");
	assert!(refused.to_string().contains("can't be chosen"), "{refused}");

	spec.categories = vec![(
		"Dining".to_owned(),
		CategoryChoice::Create {
			name: "starting balances".to_owned(),
			group: GroupChoice::Existing(income),
		},
	)];
	let refused = prepare(
		world.data(),
		DINING.as_bytes(),
		"file.csv",
		&spec,
		today(),
		NOW_MS,
	)
	.err()
	.expect("refused");
	assert_eq!(
		refused.to_string(),
		"That name is kept for starting balances, so choose another one."
	);

	let mut mapped = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = mapped.account("CHK");
	let misc = mapped.named_category("Miscellaneous");
	let file = "Date,Payee,Amount,Category\n2026-02-03,Opening,5000.00,Starting Balances\n";
	let mut spec = self::spec(category_mapping(), Some(chk));
	spec.categories = vec![(
		"Starting Balances".to_owned(),
		CategoryChoice::Existing(misc.clone()),
	)];
	mapped.import(file, &spec, "opening").unwrap();
	let row = mapped.rows("CHK").remove(0);
	assert!(
		!row.starting_balance,
		"nothing sets the starting-balance flag"
	);
	assert_eq!(row.category, Some(misc));
}

#[test]
fn d4_a_new_group_named_imported_holds_every_created_category_and_is_reused_next_time() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let file = "Date,Payee,Amount,Category\n2026-02-03,A,-4.00,Tea\n2026-02-04,B,-5.00,Cake\n";
	let mut spec = spec(category_mapping(), Some(chk));
	let imported = |name: &str| {
		(
			name.to_owned(),
			CategoryChoice::Create {
				name: name.to_owned(),
				group: GroupChoice::New("Imported".to_owned()),
			},
		)
	};
	spec.categories = vec![imported("Tea"), imported("Cake")];
	let prepared = world.prepared(file, &spec);
	assert!(loss_texts(&prepared).contains(&"2 categories will be created.".to_owned()));
	world.import(file, &spec, "one").unwrap();
	let groups = |world: &World| {
		world
			.data()
			.category_groups
			.values()
			.filter(|group| !group.tombstone && group.name == "Imported")
			.count()
	};
	assert_eq!(groups(&world), 1);
	let group = world.data().categories[&world.named_category("Tea")]
		.group
		.clone();
	assert_eq!(
		world.data().categories[&world.named_category("Cake")].group,
		group
	);
	assert_eq!(
		world.data().category_kind(&world.named_category("Tea")),
		CategoryKind::Expense,
		"an ordinary category with its group's default kind"
	);

	let more = "Date,Payee,Amount,Category\n2026-02-10,C,-6.00,Pie\n";
	spec.categories = vec![imported("Pie")];
	world.import(more, &spec, "two").unwrap();
	assert_eq!(groups(&world), 1, "the next import reuses the group");
}

const MINT_JOINT: &str = "Date,Description,Original Description,Amount,Transaction Type,Category,Account Name,Labels,Notes\n\
8/1/2026,Deposit,DEP,100.00,credit,,Joint Savings,,\n\
8/2/2026,Fee,FEE,25.00,debit,,Joint Savings,,\n";

#[test]
fn csv_e12_a_created_account_has_no_starting_balance_and_the_import_is_undone_whole() {
	let mut world = open_world(&[("Checking", NewAccountKind::Checking)]);
	let mapping = mapper_proposal(MINT_JOINT, &[], None);
	assert_eq!(mapping.preset, Some(Preset::Mint));
	let mut spec = spec(
		Mapping {
			date_format: Some(DateFormat::MonthDayYear),
			..mapping
		},
		None,
	);
	spec.accounts = vec![AccountChoice::Create {
		name: "Joint Savings".to_owned(),
		kind: NewAccountKind::Savings,
	}];
	let prepared = world.prepared(MINT_JOINT, &spec);
	assert!(loss_texts(&prepared).contains(
		&"1 account will be created. Its balance is the sum of the imported rows until you reconcile it."
			.to_owned()
	));
	world.import(MINT_JOINT, &spec, "mint").unwrap();
	assert_eq!(world.balance("Joint Savings"), 7500);
	let account = world.account("Joint Savings");
	assert!(!world.data().accounts[&account].off_budget);
	assert!(
		world
			.rows("Joint Savings")
			.iter()
			.all(|row| !row.starting_balance),
		"the import never writes a balancing row"
	);
	world.session.undo().unwrap();
	assert!(
		!world
			.data()
			.accounts
			.values()
			.any(|account| !account.tombstone && account.name == "Joint Savings"),
		"undoing the import takes the account it created"
	);
}

#[test]
fn an_account_created_by_the_import_refuses_a_name_already_in_use() {
	let world = open_world(&[("Joint Savings", NewAccountKind::Savings)]);
	let mapping = mapper_proposal(MINT_JOINT, &[], None);
	let mut spec = spec(
		Mapping {
			date_format: Some(DateFormat::MonthDayYear),
			..mapping
		},
		None,
	);
	spec.accounts = vec![AccountChoice::Create {
		name: "Joint Savings".to_owned(),
		kind: NewAccountKind::Savings,
	}];
	assert!(
		prepare(
			world.data(),
			MINT_JOINT.as_bytes(),
			"m.csv",
			&spec,
			today(),
			NOW_MS
		)
		.is_err()
	);
}

fn ofx_row(id: &str, posted: &str, amount: &str, name: &str) -> String {
	format!(
		"<STMTTRN><TRNTYPE>DEBIT<DTPOSTED>{posted}<TRNAMT>{amount}<FITID>{id}<NAME>{name}</STMTTRN>\n"
	)
}

fn ofx(rows: &str) -> String {
	format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nSECURITY:NONE\nENCODING:USASCII\nCHARSET:1252\nCOMPRESSION:NONE\nOLDFILEUID:NONE\nNEWFILEUID:NONE\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>CHECKING</BANKACCTFROM><BANKTRANLIST>\n{rows}</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n"
	)
}

fn ofx_command(world: &World, file: &str, choices: Vec<Choice>, batch: &str) -> TransactionImport {
	TransactionImport {
		bytes: file.as_bytes().to_vec(),
		file_name: "bank.ofx".to_owned(),
		account: world.account("CHK"),
		statement: 0,
		options: veritas_providers::ImportOptions::default(),
		choices,
		mark_cleared: false,
		confirm_currency: false,
		today: today(),
		now_ms: NOW_MS,
		batch: batch.to_owned(),
		value: None,
		cancel: veritas_session::CancelToken::default(),
	}
}

fn ofx_import(world: &mut World, file: &str, batch: &str) -> Result<(), CoreError> {
	let command = ofx_command(world, file, Vec::new(), batch);
	world.session.perform(&command).map(|_| ())
}

fn ofx_review(world: &World, file: &str) -> veritas_session::import::Preview {
	veritas_session::import::preview(
		world.data(),
		Source {
			bytes: file.as_bytes(),
			file_name: "bank.ofx",
		},
		&world.account("CHK"),
		0,
		&veritas_providers::ImportOptions::default(),
		today(),
	)
	.unwrap()
}

fn link(row: usize, existing: &TransactionId) -> Choice {
	Choice {
		row,
		action: RowAction::Attach,
		existing: Some(existing.clone()),
		toward: None,
	}
}

/// CHK with one CSV row, -4250 on 01-10, and the mapping that read it.
fn fernwood() -> (World, Spec, TransactionId) {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let spec = spec(date_payee_amount(), Some(world.account("CHK")));
	world.import(FERNWOOD_A, &spec, "a").unwrap();
	let row = world.rows("CHK")[0].id.clone();
	(world, spec, row)
}

const FERNWOOD_A: &str = "Date,Payee,Amount\n2026-01-10,CARD PURCHASE FERNWOOD,-42.50\n";
const FERNWOOD_B: &str = "Date,Payee,Amount\n2026-01-10,Fernwood Market,-42.50\n";

#[test]
fn csv_11_a_csv_after_an_ofx_adds_no_row_the_ofx_brought() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let bank_file = ofx(&format!(
		"{}{}",
		ofx_row("f1", "20260110", "-12.00", "Market"),
		ofx_row("f2", "20260111", "-30.00", "ACME GAS #44")
	));
	ofx_import(&mut world, &bank_file, "ofx").unwrap();
	assert_eq!(world.rows("CHK").len(), 2);

	let chk = world.account("CHK");
	let spec = spec(date_payee_amount(), Some(chk));
	let file = "Date,Payee,Amount\n2026-01-10,MARKET,-12.00\n2026-01-11,Gas,-30.00\n";
	let shown = world.summary(file, &spec, &[]);
	assert_eq!(
		(shown.added, shown.imported_before, shown.imported_left_out),
		(0, 1, 1),
		"the payee the CSV spells differently is offered as a match"
	);
	assert_eq!(shown.matched_left_out, 0);
	assert_eq!(shown.terms(), shown.rows_in_file);
}

#[test]
fn imp_e12_a_reworded_payee_is_left_out_and_a_link_is_remembered() {
	let (mut world, spec, row) = fernwood();
	let shown = world.summary(FERNWOOD_B, &spec, &[]);
	assert_eq!((shown.added, shown.imported_left_out), (0, 1));

	let add = Choice {
		action: RowAction::Add,
		..link(0, &row)
	};
	let command = world.command(FERNWOOD_B, &spec, vec![add], "b");
	world.session.perform(&command).unwrap();
	assert_eq!(world.balance("CHK"), -8_500);
	world.session.undo().unwrap();

	let before = (world.rows("CHK"), world.data().import_sources.clone());
	let choice = link(0, &row);
	let shown = world.summary(FERNWOOD_B, &spec, std::slice::from_ref(&choice));
	assert_eq!((shown.linked, shown.linked_to_imported), (1, 1));
	assert_eq!(shown.terms(), shown.rows_in_file);
	let command = world.command(FERNWOOD_B, &spec, vec![choice], "b");
	world.session.perform(&command).unwrap();
	assert_eq!(world.balance("CHK"), -4_250);
	let again = world.prepared(FERNWOOD_B, &spec);
	assert!(again.already_imported().is_some());

	world.session.undo().unwrap();
	assert_eq!(
		(world.rows("CHK"), world.data().import_sources.clone()),
		before,
		"undo brings back the earlier record and every field"
	);
}

#[test]
fn imp_e13_an_ofx_after_a_csv_offers_the_overlap_and_links_it() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let spec = spec(date_payee_amount(), Some(world.account("CHK")));
	let file = "Date,Payee,Amount\n2026-01-10,Shop,-12.00\n2026-01-11,Shop,-12.00\n";
	world.import(file, &spec, "csv").unwrap();
	let bank_file = ofx(&format!(
		"{}{}",
		ofx_row("A", "20260110", "-12.00", "Shop"),
		ofx_row("B", "20260111", "-12.00", "Shop")
	));
	let error = ofx_import(&mut world, &bank_file, "ofx").unwrap_err();
	assert!(error.to_string().contains("Nothing is selected"), "{error}");

	let rows = world.rows("CHK");
	let choices = vec![link(0, &rows[0].id), link(1, &rows[1].id)];
	let command = ofx_command(&world, &bank_file, choices, "ofx");
	world.session.perform(&command).unwrap();
	assert_eq!(world.balance("CHK"), -2_400);
	assert!(ofx_review(&world, &bank_file).already_imported().is_some());
	assert_eq!(world.summary(file, &spec, &[]).imported_before, 2);
}

#[test]
fn imp_e19_an_ofx_linked_to_a_csv_row_keeps_both_files_recognized() {
	let (mut world, spec, row) = fernwood();
	let csv_print = world.data().import_sources[&row].fingerprint.clone();
	let bank_file = ofx(&ofx_row("F1", "20260110", "-42.50", "Fernwood Market"));
	let command = ofx_command(&world, &bank_file, vec![link(0, &row)], "ofx");
	world.session.perform(&command).unwrap();
	assert_eq!(
		world.data().import_sources[&row],
		ImportSource {
			provider: ImportSource::OFX.to_owned(),
			account: world.account("CHK"),
			external_id: Some("F1".to_owned()),
			fingerprint: csv_print,
			batch: "ofx".to_owned(),
		}
	);
	assert!(ofx_review(&world, &bank_file).already_imported().is_some());
	let csv_again = world.prepared(FERNWOOD_A, &spec);
	assert!(csv_again.already_imported().is_some());
	assert_eq!(world.balance("CHK"), -4_250);
}

#[test]
fn imp_e20_a_csv_linked_to_a_reconciled_ofx_row_changes_only_its_record() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let spec = spec(date_payee_amount(), Some(world.account("CHK")));
	let bank_file = ofx(&ofx_row(
		"F1",
		"20260110",
		"-42.50",
		"CARD PURCHASE FERNWOOD",
	));
	ofx_import(&mut world, &bank_file, "ofx").unwrap();
	let reconciled = Transaction {
		cleared: true,
		reconciled: true,
		..world.rows("CHK").remove(0)
	};
	world.write(vec![Row::Transaction(reconciled.clone())]);

	let command = world.command(FERNWOOD_B, &spec, vec![link(0, &reconciled.id)], "b");
	world.session.perform(&command).unwrap();
	assert_eq!(world.rows("CHK"), std::slice::from_ref(&reconciled));
	let record = &world.data().import_sources[&reconciled.id];
	assert_eq!(record.provider, ImportSource::OFX);
	assert_eq!(record.external_id.as_deref(), Some("F1"));
	assert!(ofx_review(&world, &bank_file).already_imported().is_some());
	let csv_again = world.prepared(FERNWOOD_B, &spec);
	assert!(csv_again.already_imported().is_some());
}

#[test]
fn imp_e21_of_two_files_without_ids_the_earlier_is_offered_again() {
	let (mut world, spec, row) = fernwood();
	let command = world.command(FERNWOOD_B, &spec, vec![link(0, &row)], "b");
	world.session.perform(&command).unwrap();
	let shown = world.summary(FERNWOOD_A, &spec, &[]);
	assert_eq!((shown.added, shown.imported_left_out), (0, 1));
	assert_eq!(world.balance("CHK"), -4_250);
}

/// The person moves a row to another account in the register.
fn moved(world: &mut World, row: &TransactionId, to: &AccountId) {
	let data = world.data();
	let mut draft = veritas_session::transactions::draft_of(data, row).unwrap();
	draft.account = to.clone();
	let rows = veritas_session::transactions::edit(data, row, &draft, None, NOW_MS).unwrap();
	world.write(rows);
}

fn into(world: &World, account: &str, command: TransactionImport) -> TransactionImport {
	TransactionImport {
		account: world.account(account),
		..command
	}
}

#[test]
fn imp_e26_a_moved_row_keeps_the_record_of_the_account_it_came_from() {
	let mut world = open_world(&[
		("CHK", NewAccountKind::Checking),
		("SAV", NewAccountKind::Savings),
	]);
	let checking = ofx(&ofx_row("C1", "20260110", "-42.50", "Shop"));
	let savings = ofx(&ofx_row("S7", "20260110", "-42.50", "Shop"));
	ofx_import(&mut world, &checking, "chk").unwrap();
	let row = world.rows("CHK")[0].id.clone();
	let to = world.account("SAV");
	moved(&mut world, &row, &to);
	assert_eq!((world.balance("CHK"), world.balance("SAV")), (0, -4_250));
	let record = world.data().import_sources[&row].clone();

	let command =
		|world: &World, choices| into(world, "SAV", ofx_command(world, &savings, choices, "sav"));
	let left_out = command(&world, Vec::new());
	assert!(
		world.session.perform(&left_out).is_err(),
		"offered and left out"
	);

	let noted = Transaction {
		notes: None,
		imported_payee: None,
		..world.rows("SAV").remove(0)
	};
	world.write(vec![Row::Transaction(noted)]);
	let linked = command(&world, vec![link(0, &row)]);
	world.session.perform(&linked).unwrap();
	assert_eq!(world.data().import_sources[&row], record);
	assert_eq!(world.rows("SAV")[0].imported_payee.as_deref(), Some("Shop"));

	assert!(ofx_review(&world, &checking).already_imported().is_some());
	assert!(world.session.perform(&left_out).is_err(), "offered again");
	let nothing = world.session.perform(&linked).unwrap_err();
	assert!(
		nothing.to_string().contains("Nothing is selected"),
		"{nothing}"
	);
	assert_eq!((world.balance("CHK"), world.balance("SAV")), (0, -4_250));
}

#[test]
fn a_file_imported_into_the_wrong_account_and_then_the_right_one_is_there_once() {
	let bank_file = ofx(&format!(
		"{}{}{}",
		ofx_row("A", "20260110", "-42.50", "Shop"),
		ofx_row("B", "20260111", "-12.00", "Cafe"),
		ofx_row("C", "20260111", "-12.00", "Cafe")
	));
	let csv = "Date,Payee,Amount\n2026-01-10,Shop,-42.50\n2026-01-11,Cafe,-12.00\n2026-01-11,Cafe,-12.00\n";
	for is_csv in [false, true] {
		let mut world = open_world(&[
			("CHK", NewAccountKind::Checking),
			("SAV", NewAccountKind::Savings),
		]);
		let import = |world: &mut World, account: &str| {
			if is_csv {
				let spec = spec(date_payee_amount(), Some(world.account(account)));
				world.import(csv, &spec, account)
			} else {
				let command = ofx_command(world, &bank_file, Vec::new(), account);
				let command = into(world, account, command);
				world.session.perform(&command).map(|_| ())
			}
		};
		import(&mut world, "CHK").unwrap();
		let to = world.account("SAV");
		for row in world.rows("CHK") {
			moved(&mut world, &row.id, &to);
		}
		for account in ["SAV", "CHK"] {
			let error = import(&mut world, account).unwrap_err();
			assert!(error.to_string().contains("Nothing is selected"), "{error}");
		}
		assert_eq!((world.balance("CHK"), world.balance("SAV")), (0, -6_650));
		assert_eq!(world.rows("SAV").len(), 3);
	}
}

#[test]
fn the_same_csv_twice_adds_nothing() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let spec = spec(date_payee_amount(), Some(chk));
	world.import(FILE_A, &spec, "a").unwrap();
	assert!(world.import(FILE_A, &spec, "again").is_err());
	assert_eq!(world.rows("CHK").len(), 3);
}

#[test]
fn an_import_preview_recognises_a_csv_and_points_at_the_mapper() {
	let world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	for name in ["statement.csv", "STATEMENT.CSV"] {
		let error = veritas_session::import::preview(
			world.data(),
			Source {
				bytes: FILE_A.as_bytes(),
				file_name: name,
			},
			&chk,
			0,
			&veritas_providers::ImportOptions::default(),
			today(),
		)
		.unwrap_err();
		assert_eq!(error.to_string(), veritas_session::import::CSV_FILE);
	}
	let error = veritas_session::import::preview(
		world.data(),
		Source {
			bytes: b"just notes",
			file_name: "notes.txt",
		},
		&chk,
		0,
		&veritas_providers::ImportOptions::default(),
		today(),
	)
	.unwrap_err();
	assert!(error.to_string().contains("OFX, QFX and QIF"), "{error}");
}

fn saved(
	file: &str,
	id: &str,
	name: &str,
	mapping: Mapping,
	account: Option<&str>,
) -> SavedMapping {
	let file = csv_import::open(file.as_bytes(), &mapping).unwrap();
	SavedMapping::new(
		id.to_owned(),
		name.to_owned(),
		file.signature().unwrap(),
		mapping,
		account.map(str::to_owned),
	)
}

#[test]
fn saved_mappings_survive_a_reopen_hold_no_row_value_and_live_outside_undo() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let mapping = Mapping {
		decimal_mark: DecimalMark::Comma,
		reverse_signs: true,
		..date_payee_amount()
	};
	let one = saved(
		FILE_A,
		"m1",
		"Everyday",
		mapping.clone(),
		Some(chk.as_str()),
	);
	let rows = save_mapping(world.data(), None, one.clone()).unwrap();
	world.session.write_outside_undo(rows).unwrap();
	let spec = spec(
		Mapping {
			decimal_mark: DecimalMark::Automatic,
			..date_payee_amount()
		},
		Some(chk),
	);
	world.import(FILE_A, &spec, "a").unwrap();
	world.session.undo().unwrap();

	let world = world.reopen();
	let all = saved_mappings(world.data()).unwrap();
	assert_eq!(
		all,
		vec![one.clone()],
		"an undone import never removes a mapping"
	);
	let raw = world
		.data()
		.settings
		.get(&veritas_domain::SettingKey::CsvMappings)
		.unwrap();
	for from_a_row in ["Coffee", "COFFEE", "Market", "4.50", "12.00", "2026-01-30"] {
		assert!(!raw.contains(from_a_row), "{from_a_row} is in {raw}");
	}
}

#[test]
fn saving_updates_by_choice_renames_cleanly_and_deleting_touches_no_row() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let first = saved(FILE_A, "m1", "Everyday", date_payee_amount(), None);
	world
		.session
		.write_outside_undo(save_mapping(world.data(), None, first.clone()).unwrap())
		.unwrap();
	let second = saved(FILE_A, "m2", "Savings", date_payee_amount(), Some("sav"));
	world
		.session
		.write_outside_undo(save_mapping(world.data(), None, second).unwrap())
		.unwrap();
	assert_eq!(saved_mappings(world.data()).unwrap().len(), 2);

	let changed = SavedMapping {
		mapping: Mapping {
			reverse_signs: true,
			..date_payee_amount()
		},
		name: "  Everyday card  ".to_owned(),
		..first.clone()
	};
	world
		.session
		.write_outside_undo(save_mapping(world.data(), Some("m1"), changed).unwrap())
		.unwrap();
	let all = saved_mappings(world.data()).unwrap();
	assert_eq!(all.len(), 2, "Update never adds a copy");
	assert_eq!(all[0].id, "m1");
	assert_eq!(all[0].name, "Everyday card");
	assert!(all[0].mapping.reverse_signs);

	assert!(save_mapping(world.data(), Some("missing"), first.clone()).is_err());
	assert!(
		save_mapping(
			world.data(),
			None,
			SavedMapping {
				name: "a\nb".to_owned(),
				..first
			}
		)
		.is_err()
	);

	let spec = spec(date_payee_amount(), Some(chk));
	world.import(FILE_A, &spec, "a").unwrap();
	let before = world.rows("CHK");
	world
		.session
		.write_outside_undo(delete_mapping(world.data(), "m1").unwrap())
		.unwrap();
	assert_eq!(saved_mappings(world.data()).unwrap().len(), 1);
	assert_eq!(world.rows("CHK"), before);
	assert!(delete_mapping(world.data(), "m1").is_err());
}

#[test]
fn csv_e14_a_saved_mapping_is_proposed_by_header_and_narrowed_by_account() {
	let everyday = saved(FILE_A, "m1", "Everyday", date_payee_amount(), None);
	let savings = saved(FILE_A, "m2", "Savings", date_payee_amount(), Some("sav"));
	let all = vec![everyday, savings];
	let shown = |file: &str, target: Option<&str>| {
		csv_import::preview(MapperInput {
			bytes: file.as_bytes(),
			mapping: None,
			saved: &all,
			expected: None,
			target_account: target,
			options: Options {
				today: today(),
				tag_excluded: true,
			},
		})
		.unwrap()
	};
	let for_sav = shown(FILE_A, Some("sav"));
	assert_eq!(
		for_sav.proposal,
		csv_import::Proposal::Saved {
			id: "m2".to_owned(),
			name: "Savings".to_owned()
		}
	);
	let for_chk = shown(FILE_A, Some("chk"));
	assert_eq!(
		for_chk.saved_matches.len(),
		2,
		"the user picks from the list"
	);
	assert!(!matches!(
		for_chk.proposal,
		csv_import::Proposal::Saved { .. }
	));

	let wider = shown(
		"Date,Payee,Amount,Extra\n2026-01-01,A,-1.00,x\n",
		Some("sav"),
	);
	assert!(
		wider.saved_matches.is_empty(),
		"a new last column matches neither"
	);
}

fn copilot_world() -> (World, Spec, String) {
	let world = open_world(&[
		("Checking", NewAccountKind::Checking),
		("Visa", NewAccountKind::CreditCard),
	]);
	let file = fixture("copilot.csv");
	let mapping = mapper_proposal(&file, &[], None);
	assert_eq!(mapping.preset, Some(Preset::Copilot));
	assert!(
		mapping.reverse_signs,
		"the preset turns Reverse the signs on"
	);
	let accounts = csv_import::open(file.as_bytes(), &mapping)
		.and_then(|opened| {
			csv_import::analyze(
				&opened,
				&mapping,
				&Options {
					today: today(),
					tag_excluded: true,
				},
			)
		})
		.unwrap()
		.accounts;
	let spec = Spec {
		mapping: Mapping {
			date_format: Some(DateFormat::YearMonthDay),
			..mapping
		},
		tag_excluded: true,
		target: None,
		accounts: accounts
			.iter()
			.map(|account| AccountChoice::Existing(world.account(&account.name)))
			.collect(),
		categories: Vec::new(),
	};
	(world, spec, file)
}

#[test]
fn csv_e15_excluded_and_recurring_rows_are_counted_and_still_imported() {
	let (world, spec, file) = copilot_world();
	let prepared = world.prepared(&file, &spec);
	let texts = loss_texts(&prepared);
	assert!(texts.contains(
		&"3 rows were marked excluded, with $35.00 going out. They're imported with the tag #excluded."
			.to_owned()
	), "{texts:#?}");
	assert!(texts.contains(&"2 rows were marked as recurring. The marker wasn't kept.".to_owned()));
	assert!(texts.contains(&"1 pending transaction was left out.".to_owned()));
	assert!(texts.contains(
		&"2 rows are marked as transfers in the file. They're imported as ordinary rows. After the import you can link obvious pairs with Make transfer."
			.to_owned()
	));
}

fn ynab_fixture(name: &str) -> String {
	let path = Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../fixtures/synthetic/providers/ynab")
		.join(name);
	String::from_utf8(std::fs::read(path).unwrap()).unwrap()
}

fn ynab_spec(world: &World, file: &str) -> Spec {
	let mapping = mapper_proposal(file, &[], None);
	assert_eq!(mapping.preset, Some(Preset::Ynab));
	assert!(!mapping.reverse_signs);
	let accounts = csv_import::open(file.as_bytes(), &mapping)
		.and_then(|opened| {
			csv_import::analyze(
				&opened,
				&mapping,
				&Options {
					today: today(),
					tag_excluded: true,
				},
			)
		})
		.unwrap()
		.accounts;
	Spec {
		mapping,
		tag_excluded: true,
		target: None,
		accounts: accounts
			.iter()
			.map(|account| AccountChoice::Existing(world.account(&account.name)))
			.collect(),
		categories: Vec::new(),
	}
}

fn ynab_world() -> World {
	open_world(&[
		("Checking", NewAccountKind::Checking),
		("Savings", NewAccountKind::Savings),
	])
}

#[test]
fn csv_9_7_a_ynab_register_counts_its_starting_balance_and_transfer_rows_and_changes_nothing() {
	let mut world = ynab_world();
	let file = ynab_fixture("checking-Register.csv");
	let spec = ynab_spec(&world, &file);
	let prepared = world.prepared(&file, &spec);
	let texts = loss_texts(&prepared);
	assert!(
		texts.contains(
			&"1 row has the payee Starting Balance. It's imported as an ordinary row, not as a starting balance, so it counts in Spending, or in Income under an income category."
				.to_owned()
		),
		"CL18: {texts:#?}"
	);
	assert!(
		texts.contains(
			&"2 rows are marked as transfers in the file. They're imported as ordinary rows. After the import you can link obvious pairs with Make transfer."
				.to_owned()
		),
		"CL11: {texts:#?}"
	);
	assert!(
		texts.contains(
			&"4 columns weren't imported: Flag, Category Group/Category, Category Group, Cleared."
				.to_owned()
		),
		"CL3: {texts:#?}"
	);
	assert!(
		!texts.iter().any(|text| text.contains("split")),
		"{texts:#?}"
	);
	world.import(&file, &spec, "ynab").unwrap();
	assert_eq!(
		income_total(world.data(), "2026-01"),
		0,
		"left uncategorized, a Starting Balance row is not income (CSV-7.1)"
	);
}

#[test]
fn csv_e16_the_figures_of_the_example_recompute() {
	let file = ynab_fixture("checking-Register.csv");
	let january = "2026-01";
	let february = "2026-02";

	let mut left = ynab_world();
	let spec = ynab_spec(&left, &file);
	let texts = loss_texts(&left.prepared(&file, &spec));
	assert!(
		texts.contains(
			&"4 columns weren't imported: Flag, Category Group/Category, Category Group, Cleared."
				.to_owned()
		),
		"CL3 in file order: {texts:#?}"
	);
	assert!(
		texts
			.iter()
			.any(|text| text.starts_with("1 row has the payee Starting Balance."))
	);
	assert!(
		texts
			.iter()
			.any(|text| text.starts_with("2 rows are marked as transfers"))
	);
	assert!(!texts.iter().any(|text| text.contains("split")));
	left.import(&file, &spec, "left").unwrap();
	assert_eq!(income_total(left.data(), january), 0);
	assert_eq!(
		month_totals(left.data(), january).0,
		8_412 - 250_000 - 320_000,
		"uncategorized (CLS-4 row 15): the grocer adds, both inflows reduce, the transfer legs net 0"
	);
	assert_eq!(month_totals(left.data(), february).0, 120_000);

	let mut misc = ynab_world();
	let group = misc.group("Everyday");
	let category = misc.category(&group, "Misc");
	let mut under_misc = ynab_spec(&misc, &file);
	under_misc.categories = vec![(
		"Ready to Assign".to_owned(),
		CategoryChoice::Existing(category),
	)];
	let texts = loss_texts(&misc.prepared(&file, &under_misc));
	assert!(texts.contains(
		&"2 rows enter the account and will reduce spending in Misc. Choose an income category if this is income."
			.to_owned()
	));
	misc.import(&file, &under_misc, "misc").unwrap();
	assert_eq!(income_total(misc.data(), january), 0);

	let mut income = ynab_world();
	let group = income
		.data()
		.category_groups
		.values()
		.find(|group| group.is_income)
		.unwrap()
		.id
		.clone();
	let mut as_income = ynab_spec(&income, &file);
	as_income.categories = vec![(
		"Ready to Assign".to_owned(),
		CategoryChoice::Create {
			name: "Ready to Assign".to_owned(),
			group: GroupChoice::Existing(group),
		},
	)];
	income.import(&file, &as_income, "income").unwrap();
	assert_eq!(income_total(income.data(), january), 250_000 + 320_000);
	assert_eq!(month_totals(income.data(), january).0, 8_412);

	let mut split = ynab_world();
	let file = ynab_fixture("split-Register.csv");
	let spec = ynab_spec(&split, &file);
	let texts = loss_texts(&split.prepared(&file, &spec));
	assert!(
		texts
			.iter()
			.any(|text| text.starts_with("2 rows look like parts of split"))
	);
	split.import(&file, &spec, "split").unwrap();
	assert_eq!(month_totals(split.data(), january).0, 7_000 + 3_000);
}

#[test]
fn csv_9_7_cl18_and_cl11_count_only_the_rows_that_will_be_added() {
	let mut world = ynab_world();
	let file = ynab_fixture("checking-Register.csv");
	let spec = ynab_spec(&world, &file);
	world.import(&file, &spec, "ynab").unwrap();
	let again = world.prepared(&file, &spec);
	let texts = loss_texts(&again);
	assert!(
		!texts
			.iter()
			.any(|text| text.contains("Starting Balance") || text.contains("marked as transfers")),
		"imported before, so not counted: {texts:#?}"
	);
}

#[test]
fn csv_9_7_the_split_parts_of_a_ynab_register_are_counted_and_the_sum_closes() {
	let mut world = ynab_world();
	let file = ynab_fixture("split-Register.csv");
	let spec = ynab_spec(&world, &file);
	let texts = loss_texts(&world.prepared(&file, &spec));
	assert!(
		texts.contains(
			&"2 rows look like parts of split transactions. They're imported as separate rows."
				.to_owned()
		),
		"CL19: {texts:#?}"
	);
	world.import(&file, &spec, "ynab").unwrap();
	assert_eq!(month_totals(world.data(), "2026-01").0, 10_000);
}

#[test]
fn csv_9_7_ready_to_assign_is_only_source_text_and_cl16_warns_when_it_is_filed_as_spending() {
	let file = ynab_fixture("checking-Register.csv");

	let untouched = ynab_world();
	let texts = loss_texts(&untouched.prepared(&file, &ynab_spec(&untouched, &file)));
	assert!(
		!texts.iter().any(|text| text.contains("reduce spending")),
		"nothing is assigned, so nothing is warned: {texts:#?}"
	);

	let mut world = ynab_world();
	let group = world.group("Everyday");
	let misc = world.category(&group, "Misc");
	let mut spec = ynab_spec(&world, &file);
	spec.categories = vec![("Ready to Assign".to_owned(), CategoryChoice::Existing(misc))];
	let texts = loss_texts(&world.prepared(&file, &spec));
	assert!(
		texts.contains(
			&"2 rows enter the account and will reduce spending in Misc. Choose an income category if this is income."
				.to_owned()
		),
		"the inflows filed under an expense category are a refund: {texts:#?}"
	);
	world.import(&file, &spec, "ynab").unwrap();
	assert_eq!(
		income_total(world.data(), "2026-01"),
		0,
		"Ready to Assign never made income"
	);

	let mut income = ynab_world();
	let group = income
		.data()
		.category_groups
		.values()
		.find(|group| group.is_income)
		.unwrap()
		.id
		.clone();
	let mut created = ynab_spec(&income, &file);
	created.categories = vec![(
		"Ready to Assign".to_owned(),
		CategoryChoice::Create {
			name: "Ready to Assign".to_owned(),
			group: GroupChoice::Existing(group),
		},
	)];
	income.import(&file, &created, "ynab").unwrap();
	assert_eq!(
		income_total(income.data(), "2026-01"),
		570_000,
		"only the user's own click files it as income, and the Starting Balance row goes with it (CL18)"
	);
}

#[test]
fn csv_9_7_the_ynab_transfers_come_in_unlinked_and_the_pair_step_offers_them() {
	let mut world = ynab_world();
	let file = ynab_fixture("checking-Register.csv");
	let spec = ynab_spec(&world, &file);
	world.import(&file, &spec, "ynab").unwrap();
	let analysis = csv_import::open(file.as_bytes(), &spec.mapping)
		.and_then(|opened| {
			csv_import::analyze(
				&opened,
				&spec.mapping,
				&Options {
					today: today(),
					tag_excluded: true,
				},
			)
		})
		.unwrap();
	let pairs = pairs_of(world.data(), "ynab", &marked_rows(&analysis));
	assert_eq!(pairs.len(), 1, "CSV-10.2: by structure, once");
	assert!(
		pairs[0].marked,
		"the YNAB marker orders the pair first (CSV-10.2)"
	);
	let amounts: BTreeSet<i64> = [pairs[0].first.clone(), pairs[0].second.clone()]
		.iter()
		.map(|id| world.data().transactions[id].amount.minor().abs())
		.collect();
	assert_eq!(amounts, BTreeSet::from([30_000]));
	assert!(
		world
			.data()
			.transactions
			.values()
			.all(|row| row.transfer.is_none()),
		"nothing is linked until the user chooses"
	);
}

#[test]
fn csv_e11_a_card_payment_across_a_month_end_is_offered_as_a_pair_and_linking_zeroes_both_months() {
	let (mut world, spec, file) = copilot_world();
	world.import(&file, &spec, "copilot").unwrap();
	assert_eq!(world.balance("Checking"), -30_000 - 2_000 - 1_500 + 500);
	assert_eq!(world.balance("Visa"), 30_000);
	assert!(
		world.rows("Checking").iter().any(|row| row
			.notes
			.as_deref()
			.is_some_and(|notes| notes.contains("#excluded"))),
		"excluded rows carry the tag"
	);

	let marked = {
		let mapping = &spec.mapping;
		let opened = csv_import::open(file.as_bytes(), mapping).unwrap();
		let analysis = csv_import::analyze(
			&opened,
			mapping,
			&Options {
				today: today(),
				tag_excluded: true,
			},
		)
		.unwrap();
		marked_rows(&analysis)
	};
	assert_eq!(marked.len(), 2);
	let pairs = pairs_of(world.data(), "copilot", &marked);
	assert_eq!(pairs.len(), 1);
	assert!(pairs[0].marked);
	assert_eq!(pairs[0].message, None, "neither row has a category");

	let october = month_totals(world.data(), "2026-10");
	let november = month_totals(world.data(), "2026-11");
	assert_eq!(october.0, 30_000, "unlinked, the payment is spending");
	assert_eq!(
		november.0,
		-30_000 + 3_000,
		"the card's side is a refund of 30000, and the file's other November rows spend 3000"
	);

	let rows = make_transfers(
		world.data(),
		&[[pairs[0].first.clone(), pairs[0].second.clone()]],
		date("2026-12-01"),
	)
	.unwrap();
	world
		.session
		.perform(&PlannedRows {
			name: UndoName::MakeTransfers,
			rows,
		})
		.unwrap();
	assert_eq!(world.balance("Visa"), 30_000, "balances do not move");
	assert_eq!(month_totals(world.data(), "2026-10"), (0, 0));
	assert_eq!(month_totals(world.data(), "2026-11").0, 3_000);
	assert!(
		pairs_of(world.data(), "copilot", &marked).is_empty(),
		"a linked pair is no longer offered"
	);
}

fn two_account_file(rows: &[(&str, &str, &str, &str)]) -> String {
	let mut text = "Date,Payee,Amount,Account\n".to_owned();
	for (day, payee, amount, account) in rows {
		text.push_str(&format!("{day},{payee},{amount},{account}\n"));
	}
	text
}

fn two_account_spec(world: &World, first: &str, second: &str) -> Spec {
	Spec {
		mapping: bank(
			&[
				Some(Role::Date),
				Some(Role::Payee),
				Some(Role::Amount),
				Some(Role::Account),
			],
			DateFormat::YearMonthDay,
		),
		tag_excluded: true,
		target: None,
		accounts: vec![
			AccountChoice::Existing(world.account(first)),
			AccountChoice::Existing(world.account(second)),
		],
		categories: Vec::new(),
	}
}

#[test]
fn csv_10_pairs_are_by_structure_only_and_a_row_with_two_partners_is_in_none() {
	let mut world = open_world(&[
		("CHK", NewAccountKind::Checking),
		("SAV", NewAccountKind::Savings),
	]);
	let file = two_account_file(&[
		("2026-03-01", "Move", "-100.00", "CHK"),
		("2026-03-02", "Whatever", "100.00", "SAV"),
		("2026-03-10", "Move", "-50.00", "CHK"),
		("2026-03-11", "Move", "50.00", "SAV"),
		("2026-03-12", "Move", "50.00", "SAV"),
		("2026-03-20", "Far", "-70.00", "CHK"),
		("2026-03-26", "Far", "70.00", "SAV"),
	]);
	let spec = two_account_spec(&world, "CHK", "SAV");
	world.import(&file, &spec, "pairs").unwrap();
	let pairs = pairs_of(world.data(), "pairs", &BTreeSet::new());
	assert_eq!(
		pairs.len(),
		1,
		"two partners and a gap of 6 days are in no pair"
	);
	assert!(!pairs[0].marked);
	let amounts: BTreeSet<i64> = [pairs[0].first.clone(), pairs[0].second.clone()]
		.iter()
		.map(|id| world.data().transactions[id].amount.minor().abs())
		.collect();
	assert_eq!(amounts, BTreeSet::from([10_000]));
	assert!(pairs_of(world.data(), "another batch", &BTreeSet::new()).is_empty());
}

#[test]
fn csv_10_pairs_the_file_marked_come_first_and_the_marker_never_makes_a_pair() {
	let mut world = open_world(&[
		("CHK", NewAccountKind::Checking),
		("SAV", NewAccountKind::Savings),
	]);
	let file = two_account_file(&[
		("2026-03-01", "Plain", "-100.00", "CHK"),
		("2026-03-01", "Plain", "100.00", "SAV"),
		("2026-03-15", "Marked", "-40.00", "CHK"),
		("2026-03-15", "Marked", "40.00", "SAV"),
		("2026-03-20", "Alone", "-9.00", "CHK"),
	]);
	let spec = two_account_spec(&world, "CHK", "SAV");
	world.import(&file, &spec, "pairs").unwrap();
	let marked: BTreeSet<_> = [
		(date("2026-03-15"), -4000, "marked".to_owned()),
		(date("2026-03-15"), 4000, "marked".to_owned()),
		(date("2026-03-20"), -900, "alone".to_owned()),
	]
	.into_iter()
	.collect();
	let pairs = pairs_of(world.data(), "pairs", &marked);
	assert_eq!(pairs.len(), 2, "a marked row with no partner is not a pair");
	let first = world.data().transactions[&pairs[0].first]
		.amount
		.minor()
		.abs();
	assert_eq!(
		first, 4000,
		"the marked pair is listed first although it is later"
	);
	assert!(pairs[0].marked && !pairs[1].marked);
}

#[test]
fn csv_10_linking_all_ticked_pairs_is_one_undo_step_or_nothing() {
	let mut world = open_world(&[
		("CHK", NewAccountKind::Checking),
		("SAV", NewAccountKind::Savings),
	]);
	let file = two_account_file(&[
		("2026-03-01", "A", "-100.00", "CHK"),
		("2026-03-01", "A", "100.00", "SAV"),
		("2026-03-15", "B", "-40.00", "CHK"),
		("2026-03-15", "B", "40.00", "SAV"),
	]);
	let spec = two_account_spec(&world, "CHK", "SAV");
	world.import(&file, &spec, "pairs").unwrap();
	let pairs = pairs_of(world.data(), "pairs", &BTreeSet::new());
	assert_eq!(pairs.len(), 2);
	let ids: Vec<[TransactionId; 2]> = pairs
		.iter()
		.map(|pair| [pair.first.clone(), pair.second.clone()])
		.collect();

	let stale = [
		ids[0].clone(),
		[ids[1][0].clone(), TransactionId::new("gone")],
	];
	assert!(make_transfers(world.data(), &stale, date("2026-12-01")).is_err());
	assert!(make_transfers(world.data(), &[], date("2026-12-01")).is_err());
	assert!(
		world.rows("CHK").iter().all(|row| row.transfer.is_none()),
		"a refused set links none"
	);

	let rows = make_transfers(world.data(), &ids, date("2026-12-01")).unwrap();
	world
		.session
		.perform(&PlannedRows {
			name: UndoName::MakeTransfers,
			rows,
		})
		.unwrap();
	assert!(world.rows("CHK").iter().all(|row| row.transfer.is_some()));
	world.session.undo().unwrap();
	assert!(world.rows("CHK").iter().all(|row| row.transfer.is_none()));
}

#[test]
fn an_on_budget_and_an_off_budget_pair_says_which_row_keeps_its_category() {
	let mut world = open_world(&[
		("CHK", NewAccountKind::Checking),
		("Brokerage", NewAccountKind::Investment),
	]);
	let file = two_account_file(&[
		("2026-10-31", "Out", "-300.00", "CHK"),
		("2026-11-02", "In", "300.00", "Brokerage"),
	]);
	let spec = two_account_spec(&world, "CHK", "Brokerage");
	world.import(&file, &spec, "mixed").unwrap();
	let pairs = pairs_of(world.data(), "mixed", &BTreeSet::new());
	assert_eq!(pairs[0].message, None, "CHK has no category to keep");
}

#[test]
fn a_closed_account_and_a_stale_category_are_refused_before_anything_is_written() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let mut spec = spec(category_mapping(), Some(chk));
	spec.categories = vec![(
		"Dining".to_owned(),
		CategoryChoice::Existing(CategoryId::new("not-there")),
	)];
	let before = world.data().transactions.len();
	assert!(world.import(DINING, &spec, "x").is_err());
	assert_eq!(world.data().transactions.len(), before);

	let none = self::spec(date_payee_amount(), None);
	let error = world.import(FILE_A, &none, "x").unwrap_err();
	assert!(error.to_string().contains("Choose the account"), "{error}");
}

fn categorized_two_accounts(
	world: &World,
	rows: &[(&str, &str, &str, &str, &str)],
) -> (String, Spec) {
	let mut file = "Date,Payee,Amount,Category,Account\n".to_owned();
	for (day, payee, amount, category, account) in rows {
		file.push_str(&format!("{day},{payee},{amount},{category},{account}\n"));
	}
	let spec = Spec {
		mapping: bank(
			&[
				Some(Role::Date),
				Some(Role::Payee),
				Some(Role::Amount),
				Some(Role::Category),
				Some(Role::Account),
			],
			DateFormat::YearMonthDay,
		),
		tag_excluded: true,
		target: None,
		accounts: {
			let mut seen: Vec<&str> = Vec::new();
			for (_, _, _, _, account) in rows {
				if !seen.contains(account) {
					seen.push(account);
				}
			}
			seen.iter()
				.map(|name| AccountChoice::Existing(world.account(name)))
				.collect()
		},
		categories: Vec::new(),
	};
	(file, spec)
}

fn on_and_off_budget_world() -> (World, CategoryId) {
	let mut world = open_world(&[
		("CHK", NewAccountKind::Checking),
		("SAV", NewAccountKind::Investment),
	]);
	let food = world.group("Eating Out");
	let dining = world.category(&food, "Dining");
	(world, dining)
}

const DINING_SPLIT: [(&str, &str, &str, &str, &str); 2] = [
	("2026-02-03", "Bistro", "-45.00", "Dining", "CHK"),
	("2026-02-04", "Bistro", "-20.00", "Dining", "SAV"),
];

#[test]
fn csv_e8_the_on_budget_row_keeps_its_category_and_counts_as_spending() {
	let (mut world, dining) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(&world, &DINING_SPLIT);
	spec.categories = vec![(
		"Dining".to_owned(),
		CategoryChoice::Existing(dining.clone()),
	)];
	world.import(&file, &spec, "split").unwrap();
	let chk = world.rows("CHK");
	assert_eq!(chk[0].category, Some(dining));
	assert_eq!(chk[0].amount.minor(), -4500);
	assert_eq!(month_totals(world.data(), "2026-02").0, 4500);
}

#[test]
fn csv_e8_the_off_budget_row_has_no_category_and_changes_no_spending() {
	let (mut world, dining) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(&world, &DINING_SPLIT);
	spec.categories = vec![("Dining".to_owned(), CategoryChoice::Existing(dining))];
	world.import(&file, &spec, "split").unwrap();
	let sav = world.rows("SAV");
	assert_eq!(sav.len(), 1);
	assert_eq!(sav[0].category, None);
	assert_eq!(world.balance("SAV"), -2000);
	assert_eq!(
		month_totals(world.data(), "2026-02").0,
		4500,
		"the off-budget row adds no spending"
	);
}

#[test]
fn cl17_counts_the_rows_whose_category_was_left_off() {
	let (world, dining) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(&world, &DINING_SPLIT);
	spec.categories = vec![(
		"Dining".to_owned(),
		CategoryChoice::Existing(dining.clone()),
	)];
	let one = "1 row goes into SAV, which is off budget and doesn't use categories. Its category was left off.";
	assert!(loss_texts(&world.prepared(&file, &spec)).contains(&one.to_owned()));

	let (file, _) = categorized_two_accounts(
		&world,
		&[
			("2026-02-03", "A", "-45.00", "Dining", "CHK"),
			("2026-02-04", "B", "-20.00", "Dining", "SAV"),
			("2026-02-05", "C", "-21.00", "Dining", "SAV"),
		],
	);
	assert!(loss_texts(&world.prepared(&file, &spec)).contains(
		&"2 rows go into SAV, which is off budget and doesn't use categories. Their categories were left off."
			.to_owned()
	));

	spec.categories = Vec::new();
	assert!(
		!loss_texts(&world.prepared(&file, &spec))
			.iter()
			.any(|text| text.contains("off-budget account")),
		"no category is mapped, so none is left off"
	);
}

#[test]
fn cl16_counts_only_the_rows_that_keep_their_category() {
	let (world, dining) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(
		&world,
		&[
			("2026-02-03", "Refund", "10.00", "Dining", "SAV"),
			("2026-02-04", "Refund", "12.00", "Dining", "SAV"),
		],
	);
	spec.categories = vec![(
		"Dining".to_owned(),
		CategoryChoice::Existing(dining.clone()),
	)];
	let texts = loss_texts(&world.prepared(&file, &spec));
	assert!(
		!texts.iter().any(|text| text.contains("reduce spending")),
		"rows that lose their category reduce nothing: {texts:#?}"
	);
	assert!(
		texts
			.iter()
			.any(|text| text.starts_with("2 rows go into SAV"))
	);

	let (file, mut spec) = categorized_two_accounts(
		&world,
		&[
			("2026-02-03", "Refund", "10.00", "Dining", "CHK"),
			("2026-02-04", "Refund", "12.00", "Dining", "SAV"),
		],
	);
	spec.categories = vec![("Dining".to_owned(), CategoryChoice::Existing(dining))];
	let texts = loss_texts(&world.prepared(&file, &spec));
	assert!(texts.contains(
		&"1 row enters the account and will reduce spending in Dining. Choose an income category if this is income."
			.to_owned()
	));
}

#[test]
fn the_account_step_counts_what_the_plan_and_the_report_count() {
	let (world, dining) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(
		&world,
		&[
			("2026-02-03", "A", "-45.00", "Dining", "CHK"),
			("2026-02-04", "B", "-20.00", "Dining", "SAV"),
			("2026-02-05", "C", "-21.00", "Dining", "SAV"),
			("2026-02-06", "D", "-9.00", "Other", "SAV"),
		],
	);
	spec.categories = vec![("Dining".to_owned(), CategoryChoice::Existing(dining))];
	let prepared = world.prepared(&file, &spec);
	let lines: Vec<(usize, usize)> = prepared
		.account_categories
		.iter()
		.map(|counts| (counts.categorized, counts.left_off))
		.collect();
	assert_eq!(
		lines,
		vec![(1, 0), (2, 2)],
		"'Other' is not mapped, so it isn't counted"
	);
	let left_off: usize = prepared.account_categories.iter().map(|c| c.left_off).sum();
	assert_eq!(left_off, 2);
	assert!(loss_texts(&prepared).contains(
		&"2 rows go into SAV, which is off budget and doesn't use categories. Their categories were left off."
			.to_owned()
	));
}

#[test]
fn the_category_step_splits_its_rows_and_creates_only_categories_an_on_budget_row_will_use() {
	let (mut world, _) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(
		&world,
		&[
			("2026-02-03", "A", "-4.00", "Tea", "CHK"),
			("2026-02-04", "B", "-5.00", "Tea", "SAV"),
			("2026-02-05", "C", "-6.00", "Cake", "SAV"),
		],
	);
	let create = |name: &str| {
		(
			name.to_owned(),
			CategoryChoice::Create {
				name: name.to_owned(),
				group: GroupChoice::New("Imported".to_owned()),
			},
		)
	};
	spec.categories = vec![create("Tea"), create("Cake")];
	let prepared = world.prepared(&file, &spec);
	assert_eq!(
		(
			prepared.category_rows["Tea"].on_budget,
			prepared.category_rows["Tea"].off_budget
		),
		(1, 1)
	);
	assert_eq!(
		(
			prepared.category_rows["Cake"].on_budget,
			prepared.category_rows["Cake"].off_budget
		),
		(0, 1)
	);
	let texts = loss_texts(&prepared);
	assert!(
		texts.contains(&"1 category will be created.".to_owned()),
		"{texts:#?}"
	);
	world.import(&file, &spec, "tea").unwrap();
	let created = |name: &str| {
		world
			.data()
			.categories
			.values()
			.any(|category| !category.tombstone && category.name == name)
	};
	assert!(created("Tea"));
	assert!(!created("Cake"), "no on-budget row would use it");
	assert!(world.rows("SAV").iter().all(|row| row.category.is_none()));
}

#[test]
fn a_created_line_no_on_budget_row_uses_counts_in_cl17_never_in_l3_and_makes_no_group() {
	let (mut world, _) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(
		&world,
		&[
			("2026-02-03", "A", "-4.00", "Cake", "SAV"),
			("2026-02-04", "B", "-5.00", "Cake", "SAV"),
			("2026-02-05", "C", "-6.00", "", "CHK"),
		],
	);
	spec.categories = vec![(
		"Cake".to_owned(),
		CategoryChoice::Create {
			name: "Cake".to_owned(),
			group: GroupChoice::New("Imported".to_owned()),
		},
	)];
	let prepared = world.prepared(&file, &spec);
	let texts = loss_texts(&prepared);
	assert!(
		texts.contains(
			&"2 rows go into SAV, which is off budget and doesn't use categories. Their categories were left off."
				.to_owned()
		),
		"{texts:#?}"
	);
	assert!(
		!texts.iter().any(|text| text.contains("wasn't imported")),
		"a row is never in both L3 and CL17: {texts:#?}"
	);
	assert!(!texts.iter().any(|text| text.contains("will be created")));
	let counts: Vec<(usize, usize)> = prepared
		.account_categories
		.iter()
		.map(|counts| (counts.categorized, counts.left_off))
		.collect();
	assert_eq!(
		counts,
		vec![(2, 2), (0, 0)],
		"SAV appears first in the file"
	);
	world.import(&file, &spec, "cake").unwrap();
	assert!(
		!world
			.data()
			.category_groups
			.values()
			.any(|group| !group.tombstone && group.name == "Imported"),
		"no empty group is created"
	);
}

#[test]
fn csv_14_an_off_budget_row_stores_no_category_cl17_counts_it_and_a_left_uncategorized_row_goes_to_l3()
 {
	let (mut world, dining) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(
		&world,
		&[
			("2026-02-04", "Bistro", "-20.00", "Dining", "SAV"),
			("2026-02-05", "Bakery", "-9.00", "Other", "SAV"),
		],
	);
	spec.categories = vec![("Dining".to_owned(), CategoryChoice::Existing(dining))];
	let texts = loss_texts(&world.prepared(&file, &spec));
	assert!(
		texts.contains(
			&"1 row goes into SAV, which is off budget and doesn't use categories. Its category was left off."
				.to_owned()
		),
		"{texts:#?}"
	);
	assert!(
		texts.contains(&"1 row had a category in the file that wasn't imported.".to_owned()),
		"{texts:#?}"
	);
	world.import(&file, &spec, "sav").unwrap();
	let rows = world.rows("SAV");
	assert_eq!(rows.len(), 2);
	assert!(rows.iter().all(|row| row.category.is_none()));
}

#[test]
fn cl17_names_the_account_only_when_every_row_goes_into_one() {
	let mut world = open_world(&[
		("SAV", NewAccountKind::Investment),
		("Pension", NewAccountKind::Investment),
	]);
	let food = world.group("Eating Out");
	let dining = world.category(&food, "Dining");
	let (file, mut spec) = categorized_two_accounts(
		&world,
		&[
			("2026-02-04", "A", "-20.00", "Dining", "SAV"),
			("2026-02-05", "B", "-9.00", "Dining", "Pension"),
		],
	);
	spec.categories = vec![("Dining".to_owned(), CategoryChoice::Existing(dining))];
	let texts = loss_texts(&world.prepared(&file, &spec));
	assert!(
		texts.contains(
			&"2 rows go into off-budget accounts, which don't use categories. Their categories were left off."
				.to_owned()
		),
		"{texts:#?}"
	);
}

fn pair_message(
	accounts: &[(&str, NewAccountKind)],
	rows: [(&str, &str, &str, &str, &str); 2],
) -> Option<String> {
	let mut world = open_world(accounts);
	let food = world.group("Eating Out");
	let dining = world.category(&food, "Dining");
	let (file, mut spec) = categorized_two_accounts(&world, &rows);
	spec.categories = vec![("Dining".to_owned(), CategoryChoice::Existing(dining))];
	world.import(&file, &spec, "pair").unwrap();
	let pairs = pairs_of(world.data(), "pair", &BTreeSet::new());
	assert_eq!(pairs.len(), 1);
	pairs[0].message.clone()
}

#[test]
fn the_link_message_says_only_what_the_click_changes() {
	use NewAccountKind::{Checking, Investment};
	let out = |account| ("2026-10-31", "Out", "-3.00", "Dining", account);
	let into = |account, category| ("2026-11-02", "In", "3.00", category, account);

	let on_on = [("CHK", Checking), ("CHK2", Checking)];
	assert_eq!(
		pair_message(&on_on, [out("CHK"), into("CHK2", "Dining")]).as_deref(),
		Some("Linking clears the envelope on both rows.")
	);
	assert_eq!(
		pair_message(&on_on, [out("CHK"), into("CHK2", "")]).as_deref(),
		Some("Linking clears the envelope on the CHK row.")
	);
	assert_eq!(
		pair_message(
			&on_on,
			[
				("2026-10-31", "Out", "-3.00", "", "CHK"),
				into("CHK2", "Dining")
			]
		)
		.as_deref(),
		Some("Linking clears the envelope on the CHK2 row.")
	);
	assert_eq!(
		pair_message(
			&on_on,
			[("2026-10-31", "Out", "-3.00", "", "CHK"), into("CHK2", "")]
		),
		None
	);

	let mixed = [("CHK", Checking), ("Brokerage", Investment)];
	assert_eq!(
		pair_message(&mixed, [out("CHK"), into("Brokerage", "Dining")]).as_deref(),
		Some("Linking keeps the envelope on the CHK row.")
	);
	assert_eq!(
		pair_message(
			&mixed,
			[
				("2026-10-31", "Out", "-3.00", "", "CHK"),
				into("Brokerage", "Dining")
			]
		),
		None
	);

	let off_off = [("Brokerage", Investment), ("Pension", Investment)];
	assert_eq!(
		pair_message(&off_off, [out("Brokerage"), into("Pension", "Dining")]),
		None
	);
}

/// The message for a deposit into CHK, after checking it against the envelope
/// the link then leaves the row in (LN-17).
fn deposit_message(
	from: NewAccountKind,
	filed: Option<&str>,
	kinds: &[(&str, CategoryKind)],
) -> Option<String> {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking), ("Other Side", from)]);
	let group = world.group("Pairs");
	for name in ["Dining", "Payoff", "Payoff Two", "Rainy Day"] {
		world.category(&group, name);
	}
	let income = world
		.data()
		.category_groups
		.values()
		.find(|group| group.is_income && !group.tombstone)
		.unwrap()
		.id
		.clone();
	world.category(&income, "Payday");
	let seeded: Vec<CategoryId> = world
		.data()
		.categories
		.values()
		.filter(|category| {
			let kind = world.data().category_kind(&category.id);
			matches!(kind, CategoryKind::DebtPrincipal | CategoryKind::Savings)
		})
		.map(|category| category.id.clone())
		.collect();
	for id in seeded {
		let rows = set_kind(world.data(), &id, CategoryKind::Expense).unwrap();
		world.write(rows);
	}
	for (name, kind) in kinds {
		let rows = set_kind(world.data(), &world.named_category(name), *kind).unwrap();
		world.write(rows);
	}
	let (file, mut spec) = categorized_two_accounts(
		&world,
		&[
			("2026-10-31", "Out", "-300.00", "", "Other Side"),
			(
				"2026-11-02",
				"In",
				"300.00",
				filed.unwrap_or_default(),
				"CHK",
			),
		],
	);
	spec.categories = filed
		.map(|name| {
			let choice = CategoryChoice::Existing(world.named_category(name));
			(name.to_owned(), choice)
		})
		.into_iter()
		.collect();
	world.import(&file, &spec, "pair").unwrap();
	let pairs = pairs_of(world.data(), "pair", &BTreeSet::new());
	let [pair] = &pairs[..] else {
		panic!("one pair: {pairs:?}");
	};
	let message = pair.message.clone();

	let ids = [pair.first.clone(), pair.second.clone()];
	let rows = make_transfer(world.data(), &ids, None, today()).unwrap();
	world.write(rows);
	let after = world.data().transactions[&pair.second]
		.category
		.as_ref()
		.map(|id| world.data().categories[id].name.clone());
	let promised = match (filed, &after) {
		(None, None) => None,
		(Some(old), Some(new)) if old == new => {
			Some("Linking keeps the envelope on the CHK row.".to_owned())
		}
		(Some(old), Some(new)) => Some(format!(
			"Linking moves the CHK row out of {old} and into {new}."
		)),
		(Some(old), None) => Some(format!(
			"Linking moves the CHK row out of {old} and leaves it Uncategorized."
		)),
		(None, Some(new)) => Some(format!("Linking puts the CHK row in {new}.")),
	};
	assert_eq!(message, promised, "what linking then does");
	message
}

#[test]
fn the_link_message_says_where_money_coming_into_the_budget_goes() {
	use CategoryKind::{DebtPrincipal, Savings};
	use NewAccountKind::{Investment, PersonalLoan, Property};
	let one = [("Payoff", DebtPrincipal), ("Rainy Day", Savings)];
	let two = [("Payoff", DebtPrincipal), ("Payoff Two", DebtPrincipal)];
	let says = |from, filed, kinds: &[_]| deposit_message(from, filed, kinds).unwrap_or_default();

	let to_debt = "Linking moves the CHK row out of Payday and into Payoff.";
	let to_savings = "Linking moves the CHK row out of Payday and into Rainy Day.";
	let to_none = "Linking moves the CHK row out of Payday and leaves it Uncategorized.";
	let keeps = "Linking keeps the envelope on the CHK row.";
	assert_eq!(says(PersonalLoan, Some("Payday"), &one), to_debt);
	assert_eq!(says(PersonalLoan, Some("Payday"), &two), to_none);
	assert_eq!(says(Property, Some("Payday"), &one), to_savings);
	assert_eq!(says(Property, Some("Payday"), &two), to_none);
	assert_eq!(says(PersonalLoan, Some("Dining"), &one), keeps);
	assert_eq!(says(Investment, Some("Payday"), &one), keeps);
	assert_eq!(
		says(PersonalLoan, None, &one),
		"Linking puts the CHK row in Payoff."
	);
	assert_eq!(says(PersonalLoan, None, &two), "");
	assert_eq!(says(Investment, None, &one), "");
}

#[test]
fn a_pair_lists_the_row_that_left_first_whichever_id_sorts_first() {
	let mut orders_seen = BTreeSet::new();
	for round in 0..24 {
		let mut world = open_world(&[
			("CHK", NewAccountKind::Checking),
			("SAV", NewAccountKind::Savings),
		]);
		let rows = [
			("2026-10-31", "Out", "-300.00", "CHK"),
			("2026-11-02", "In", "300.00", "SAV"),
		];
		let file = if round % 2 == 0 {
			two_account_file(&rows)
		} else {
			two_account_file(&[rows[1], rows[0]])
		};
		let spec = two_account_spec(&world, "CHK", "SAV");
		world.import(&file, &spec, "direction").unwrap();
		let pairs = pairs_of(world.data(), "direction", &BTreeSet::new());
		assert_eq!(pairs.len(), 1);
		let amount = |id: &TransactionId| world.data().transactions[id].amount.minor();
		assert_eq!(
			(amount(&pairs[0].first), amount(&pairs[0].second)),
			(-30_000, 30_000),
			"the row that left is first"
		);
		orders_seen.insert(pairs[0].first < pairs[0].second);
	}
	assert_eq!(
		orders_seen.len(),
		2,
		"the ids came in both orders, so the order is not the ids' order"
	);
}

fn link_all(world: &mut World, batch: &str) {
	let pairs = pairs_of(world.data(), batch, &BTreeSet::new());
	let ids: Vec<[TransactionId; 2]> = pairs
		.iter()
		.map(|pair| [pair.first.clone(), pair.second.clone()])
		.collect();
	let rows = make_transfers(world.data(), &ids, date("2026-12-01")).unwrap();
	world
		.session
		.perform(&PlannedRows {
			name: UndoName::MakeTransfers,
			rows,
		})
		.unwrap();
}

#[test]
fn csv_e11_on_and_off_budget_the_link_keeps_the_category_or_changes_no_spending() {
	let out = |category| ("2026-10-31", "Out", "-300.00", category, "CHK");
	let into = ("2026-11-02", "In", "300.00", "", "SAV");

	let (mut world, _) = on_and_off_budget_world();
	let (file, spec) = categorized_two_accounts(&world, &[out(""), into]);
	world.import(&file, &spec, "mixed").unwrap();
	assert_eq!(month_totals(world.data(), "2026-10").0, 30_000);
	link_all(&mut world, "mixed");
	assert_eq!(
		month_totals(world.data(), "2026-10").0,
		0,
		"with no category on CHK the pair is an internal transfer"
	);

	let (mut world, dining) = on_and_off_budget_world();
	let (file, mut spec) = categorized_two_accounts(&world, &[out("Dining"), into]);
	spec.categories = vec![(
		"Dining".to_owned(),
		CategoryChoice::Existing(dining.clone()),
	)];
	world.import(&file, &spec, "mixed").unwrap();
	assert_eq!(month_totals(world.data(), "2026-10").0, 30_000);
	link_all(&mut world, "mixed");
	assert_eq!(
		month_totals(world.data(), "2026-10").0,
		30_000,
		"the kept category leaves spending as it was"
	);
	assert_eq!(world.rows("CHK")[0].category, Some(dining));
	assert_eq!(world.rows("SAV")[0].category, None);
}

#[test]
fn csv_e8_a_paycheck_row_reduces_spending_unless_it_goes_into_an_income_category() {
	let file = "Date,Payee,Amount,Category\n2026-02-09,Boss,2500.00,Paycheck\n";
	let february = |world: &World| month_totals(world.data(), "2026-02");

	let mut left = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = left.account("CHK");
	left.import(file, &spec(category_mapping(), Some(chk)), "a")
		.unwrap();
	assert_eq!(february(&left).0, -250_000, "uncategorized: CLS-4 row 15");

	let mut misc = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = misc.account("CHK");
	let group = misc.group("Everyday");
	let category = misc.category(&group, "Misc");
	let mut mapped = spec(category_mapping(), Some(chk));
	mapped.categories = vec![("Paycheck".to_owned(), CategoryChoice::Existing(category))];
	misc.import(file, &mapped, "b").unwrap();
	assert_eq!(february(&misc).0, -250_000, "an expense category: a refund");

	let mut income = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = income.account("CHK");
	let group = income
		.data()
		.category_groups
		.values()
		.find(|group| group.is_income)
		.unwrap()
		.id
		.clone();
	let mut created = spec(category_mapping(), Some(chk));
	created.categories = vec![(
		"Paycheck".to_owned(),
		CategoryChoice::Create {
			name: "Paycheck".to_owned(),
			group: GroupChoice::Existing(group),
		},
	)];
	income.import(file, &created, "c").unwrap();
	assert_eq!(
		february(&income).0,
		0,
		"an income category adds income only"
	);
	assert_eq!(february(&income).1, 250_000);
}

#[test]
fn a_saved_mappings_value_that_cannot_be_read_is_no_mappings_and_can_be_discarded() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let good = saved(FILE_A, "m1", "Everyday", date_payee_amount(), None);
	let rows = save_mapping(world.data(), None, good.clone()).unwrap();
	world.session.write_outside_undo(rows).unwrap();
	world
		.session
		.write_outside_undo(vec![Row::Setting(veritas_domain::Setting {
			key: veritas_domain::SettingKey::CsvMappings,
			value: Some("{ not what was written".to_owned()),
		})])
		.unwrap();

	assert!(saved_mappings_unreadable(world.data()));
	assert!(readable_saved_mappings(world.data()).is_empty());
	assert!(save_mapping(world.data(), None, good.clone()).is_err());
	assert!(delete_mapping(world.data(), "m1").is_err());
	assert_eq!(
		mapper_proposal(FILE_A, &readable_saved_mappings(world.data()), None).preset,
		None
	);

	world
		.import(FILE_A, &spec(date_payee_amount(), Some(chk)), "a")
		.unwrap();
	assert_eq!(
		world.rows("CHK").len(),
		3,
		"an unreadable value blocks nothing"
	);

	let rows = discard_unreadable_mappings(world.data()).unwrap();
	world.session.write_outside_undo(rows).unwrap();
	assert!(!saved_mappings_unreadable(world.data()));
	assert!(saved_mappings(world.data()).unwrap().is_empty());
	let rows = save_mapping(world.data(), None, good.clone()).unwrap();
	world.session.write_outside_undo(rows).unwrap();
	assert_eq!(saved_mappings(world.data()).unwrap(), vec![good]);
	assert!(
		discard_unreadable_mappings(world.data())
			.unwrap()
			.is_empty(),
		"a value that reads fine is left alone"
	);
}

#[test]
fn l7_counts_the_rows_of_every_account_and_names_the_date_only_for_one() {
	let mut world = open_world(&[
		("CHK", NewAccountKind::Checking),
		("SAV", NewAccountKind::Savings),
	]);
	world.starting_balance("CHK", "2026-06-01", 100_000);
	world.starting_balance("SAV", "2026-06-01", 200_000);
	let spec = two_account_spec(&world, "CHK", "SAV");

	let both = two_account_file(&[
		("2026-05-10", "Old", "-5.00", "CHK"),
		("2026-05-12", "Older", "-6.00", "SAV"),
		("2026-06-10", "New", "-7.00", "SAV"),
	]);
	let texts = loss_texts(&world.prepared(&both, &spec));
	assert!(
		texts.contains(
			&"2 rows are dated before their account's starting balance, which may already include them, so they aren't selected."
				.to_owned()
		),
		"{texts:#?}"
	);

	let one = two_account_file(&[
		("2026-05-10", "Old", "-5.00", "CHK"),
		("2026-06-10", "New", "-7.00", "SAV"),
	]);
	let texts = loss_texts(&world.prepared(&one, &spec));
	assert!(
		texts.iter().any(
			|text| text.starts_with("1 row is dated before this account's starting balance on")
		),
		"{texts:#?}"
	);
}

#[test]
fn a_second_create_all_into_imported_reuses_the_group_and_the_categories() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let imported = |name: &str| {
		(
			name.to_owned(),
			CategoryChoice::Create {
				name: name.to_owned(),
				group: GroupChoice::New("Imported".to_owned()),
			},
		)
	};
	let mut spec = spec(category_mapping(), Some(chk));
	spec.categories = vec![imported("Tea")];
	let first = "Date,Payee,Amount,Category\n2026-02-03,A,-4.00,Tea\n";
	world.import(first, &spec, "one").unwrap();
	let again = "Date,Payee,Amount,Category\n2026-02-10,B,-6.00,Tea\n";
	let prepared = world.prepared(again, &spec);
	assert!(
		!loss_texts(&prepared)
			.iter()
			.any(|text| text.contains("will be created")),
		"nothing new is created"
	);
	world.import(again, &spec, "two").unwrap();
	let live = |name: &str| {
		world
			.data()
			.categories
			.values()
			.filter(|category| !category.tombstone && category.name == name)
			.count()
	};
	assert_eq!(live("Tea"), 1);
	assert_eq!(
		world
			.rows("CHK")
			.iter()
			.map(|row| row.category.clone())
			.collect::<BTreeSet<_>>()
			.len(),
		1,
		"both rows are in the one category"
	);
}

#[test]
fn a_new_group_named_like_a_hidden_one_is_refused_and_never_fills_it() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let hidden = world.group("Imported");
	let rows = veritas_session::categories::set_group_hidden(world.data(), &hidden, true).unwrap();
	world.write(rows);
	let mut spec = spec(category_mapping(), Some(chk));
	spec.categories = vec![(
		"Tea".to_owned(),
		CategoryChoice::Create {
			name: "Tea".to_owned(),
			group: GroupChoice::New("Imported".to_owned()),
		},
	)];
	let file = "Date,Payee,Amount,Category\n2026-02-03,A,-4.00,Tea\n";
	let error = world.import(file, &spec, "one").unwrap_err();
	assert!(error.to_string().contains("already a group"), "{error}");
	assert!(
		!world
			.data()
			.categories
			.values()
			.any(|category| !category.tombstone && category.name == "Tea"),
		"nothing went into the hidden group"
	);
	assert!(world.rows("CHK").is_empty());
}

#[test]
fn a_file_imported_again_counts_no_skipped_row_in_the_loss_lines() {
	let (mut world, spec, file) = copilot_world();
	let before = loss_texts(&world.prepared(&file, &spec));
	world.import(&file, &spec, "copilot").unwrap();
	let after = loss_texts(&world.prepared(&file, &spec));
	for marker in [
		"marked excluded",
		"marked as recurring",
		"marked as transfer",
	] {
		assert!(
			before.iter().any(|text| text.contains(marker)),
			"{marker} is counted the first time: {before:#?}"
		);
		assert!(
			!after.iter().any(|text| text.contains(marker)),
			"{marker} counts rows that were skipped as imported before: {after:#?}"
		);
	}
}

type DiningRow = (
	&'static str,
	&'static str,
	&'static str,
	&'static str,
	&'static str,
);

fn dining_file(world: &World, rows: &[DiningRow], dining: &CategoryId) -> (String, Spec) {
	let (file, mut spec) = categorized_two_accounts(world, rows);
	spec.categories = vec![(
		"Dining".to_owned(),
		CategoryChoice::Existing(dining.clone()),
	)];
	(file, spec)
}

const CL17_ONE_SAV: &str = "1 row goes into SAV, which is off budget and doesn't use categories. Its category was left off.";
const CL16_ONE: &str = "1 row enters the account and will reduce spending in Dining. Choose an income category if this is income.";

fn counts(prepared: &Prepared) -> Vec<(usize, usize)> {
	prepared
		.account_categories
		.iter()
		.map(|counts| (counts.categorized, counts.left_off))
		.collect()
}

#[test]
fn cl16_and_cl17_count_only_the_rows_that_will_be_added_after_a_partial_skip() {
	let (mut world, dining) = on_and_off_budget_world();
	let first: [DiningRow; 3] = [
		("2026-02-03", "Bistro", "-45.00", "Dining", "CHK"),
		("2026-02-04", "Bistro", "-20.00", "Dining", "SAV"),
		("2026-02-05", "Refund", "5.00", "Dining", "CHK"),
	];
	let (file, spec) = dining_file(&world, &first, &dining);
	let before = world.prepared(&file, &spec);
	assert!(loss_texts(&before).contains(&CL17_ONE_SAV.to_owned()));
	assert_eq!(counts(&before), vec![(2, 0), (1, 1)]);
	world.import(&file, &spec, "one").unwrap();

	let (file, spec) = dining_file(&world, &first, &dining);
	let again = world.prepared(&file, &spec);
	let texts = loss_texts(&again);
	assert!(
		!texts
			.iter()
			.any(|text| text.contains("off budget") || text.contains("reduce spending")),
		"{texts:#?}"
	);
	assert_eq!(counts(&again), vec![(0, 0), (0, 0)]);

	let more: [DiningRow; 5] = [
		first[0],
		first[1],
		first[2],
		("2026-02-10", "Cafe", "-10.00", "Dining", "SAV"),
		("2026-02-11", "Deli", "7.00", "Dining", "CHK"),
	];
	let (file, spec) = dining_file(&world, &more, &dining);
	let partial = world.prepared(&file, &spec);
	let texts = loss_texts(&partial);
	assert!(texts.contains(&CL17_ONE_SAV.to_owned()), "{texts:#?}");
	assert!(texts.contains(&CL16_ONE.to_owned()), "{texts:#?}");
	assert_eq!(counts(&partial), vec![(1, 0), (1, 1)]);
}

#[test]
fn a_row_that_matches_a_hand_entry_is_not_counted_in_cl16_or_cl17() {
	let (mut world, dining) = on_and_off_budget_world();
	world.hand_entered("SAV", "2026-02-12", -3_000);
	let rows: [DiningRow; 2] = [
		("2026-02-12", "Gas", "-30.00", "Dining", "SAV"),
		("2026-02-13", "Cafe", "-10.00", "Dining", "CHK"),
	];
	let (file, spec) = dining_file(&world, &rows, &dining);
	let prepared = world.prepared(&file, &spec);
	let texts = loss_texts(&prepared);
	assert!(
		!texts.iter().any(|text| text.contains("off budget")),
		"{texts:#?}"
	);
	assert_eq!(counts(&prepared), vec![(0, 0), (1, 0)]);
}

#[test]
fn a_hidden_category_with_the_same_name_is_refused_with_its_line_named() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let group = world.group("Imported");
	let tea = world.category(&group, "Tea");
	let rows = veritas_session::categories::set_category_hidden(world.data(), &tea, true).unwrap();
	world.write(rows);
	let mut spec = spec(category_mapping(), Some(chk));
	spec.categories = vec![(
		"Tea".to_owned(),
		CategoryChoice::Create {
			name: "Tea".to_owned(),
			group: GroupChoice::Existing(group),
		},
	)];
	let file = "Date,Payee,Amount,Category\n2026-02-03,A,-4.00,Tea\n";
	let Err(error) = world.prepared_result(file, &spec) else {
		panic!("a hidden category holds the name");
	};
	assert!(error.to_string().contains("Tea:"), "{error}");
}

#[test]
fn cl1_cl2_cl7_and_cl8_count_only_the_rows_that_will_be_added() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	let chk = world.account("CHK");
	let mapping = bank(
		&[
			Some(Role::Date),
			Some(Role::Payee),
			Some(Role::Amount),
			Some(Role::Tags),
			Some(Role::Owner),
			Some(Role::ParentCategory),
		],
		DateFormat::YearMonthDay,
	);
	let spec = spec(mapping, Some(chk));
	let head = "Date,Payee,Amount,Tags,Owner,Parent\n";
	let old = "2026-02-03,A,-1.00,\"Dinner Out, a#b\",Ann,Living\n";
	let new = "2026-02-04,B,-2.00,\"Dinner Out, a#b\",Ann,Living\n";
	let lines_of = |file: &str, world: &World| loss_texts(&world.prepared(file, &spec));
	let wanted = [
		"changed to fit",
		"couldn't be used and was left out",
		"owner that wasn't kept",
		"parent category",
	];

	let fresh = lines_of(&format!("{head}{old}"), &world);
	for part in wanted {
		assert!(
			fresh.iter().any(|text| text.contains(part)),
			"{part}: {fresh:#?}"
		);
	}
	world.import(&format!("{head}{old}"), &spec, "one").unwrap();

	let again = lines_of(&format!("{head}{old}"), &world);
	for part in wanted {
		assert!(
			!again.iter().any(|text| text.contains(part)),
			"{part}: {again:#?}"
		);
	}
	let partial = lines_of(&format!("{head}{old}{new}"), &world);
	for part in wanted {
		let line = partial
			.iter()
			.find(|text| text.contains(part))
			.unwrap_or_else(|| panic!("{part}: {partial:#?}"));
		assert!(line.starts_with("1 "), "{line}");
	}
}

fn balance_file(cells: &[(&str, &str)]) -> String {
	let mut out = "Date,Payee,Amount,Balance\n".to_owned();
	for (at, (amount, balance)) in cells.iter().enumerate() {
		out.push_str(&format!(
			"2026-01-{:02},Row {at},{amount},{balance}\n",
			at + 2
		));
	}
	out
}

fn balance_spec(target: AccountId) -> Spec {
	spec(
		bank(
			&[
				Some(Role::Date),
				Some(Role::Payee),
				Some(Role::Amount),
				Some(Role::Balance),
			],
			DateFormat::YearMonthDay,
		),
		Some(target),
	)
}

fn offered(prepared: &Prepared) -> Option<(i64, Option<CivilDate>)> {
	prepared.reviews[0]
		.as_ref()
		.unwrap()
		.ledger_balance
		.as_ref()
		.map(|balance| (balance.amount.minor(), balance.as_of))
}

const CL4_TEXT: &str = "The balance column doesn't agree";

#[test]
fn csv_d7_a_positive_balance_is_not_offered_for_a_card_and_cl20_says_why() {
	let world = open_world(&[
		("Visa", NewAccountKind::CreditCard),
		("CHK", NewAccountKind::Checking),
	]);
	let file = balance_file(&[("45.99", "45.99"), ("12.00", "57.99"), ("-50.00", "7.99")]);

	let card = world.prepared(&file, &balance_spec(world.account("Visa")));
	assert_eq!(offered(&card), None);
	assert!(
		loss_texts(&card).contains(&"The balance column shows $7.99 as a positive balance on Visa, which owes money, so we don't offer it as the statement balance.".to_owned()),
		"{:#?}",
		loss_texts(&card)
	);
	assert!(
		!loss_texts(&card).iter().any(|line| line.contains(CL4_TEXT)),
		"the pairs agree, so CL4 stays away"
	);

	let checking = world.prepared(&file, &balance_spec(world.account("CHK")));
	assert_eq!(offered(&checking), Some((799, Some(date("2026-01-04")))));
	assert!(
		!loss_texts(&checking)
			.iter()
			.any(|line| line.contains("as a positive balance"))
	);
}

#[test]
fn csv_d7_a_balance_shown_negative_on_a_card_is_offered_as_before() {
	let world = open_world(&[("Visa", NewAccountKind::CreditCard)]);
	let file = balance_file(&[
		("-45.99", "-45.99"),
		("-12.00", "-57.99"),
		("50.00", "-7.99"),
	]);
	let prepared = world.prepared(&file, &balance_spec(world.account("Visa")));
	assert_eq!(offered(&prepared), Some((-799, Some(date("2026-01-04")))));
	assert!(
		!loss_texts(&prepared)
			.iter()
			.any(|line| line.contains("as a positive balance") || line.contains(CL4_TEXT))
	);
}

#[test]
fn csv_d7_a_card_really_in_credit_gets_no_prefill_and_cl20_is_the_accepted_cost() {
	let world = open_world(&[("Visa", NewAccountKind::CreditCard)]);
	let file = balance_file(&[("100.00", "100.00"), ("-30.00", "70.00")]);
	let prepared = world.prepared(&file, &balance_spec(world.account("Visa")));
	assert_eq!(offered(&prepared), None);
	assert!(
		loss_texts(&prepared).contains(&"The balance column shows $70.00 as a positive balance on Visa, which owes money, so we don't offer it as the statement balance.".to_owned()),
		"{:#?}",
		loss_texts(&prepared)
	);
}

#[test]
fn csv_d7_disagreeing_pairs_on_a_card_show_cl4_and_not_cl20() {
	let world = open_world(&[("Visa", NewAccountKind::CreditCard)]);
	let file = balance_file(&[("45.99", "45.99"), ("12.00", "50.00")]);
	let prepared = world.prepared(&file, &balance_spec(world.account("Visa")));
	assert_eq!(offered(&prepared), None);
	let lines = loss_texts(&prepared);
	assert!(
		lines.iter().any(|line| line.contains(CL4_TEXT)),
		"{lines:#?}"
	);
	assert!(
		!lines
			.iter()
			.any(|line| line.contains("as a positive balance"))
	);
}

impl World {
	fn leave_kind_unset(&mut self, name: &str) {
		let account = self.account(name);
		self.write(vec![Row::AccountMeta(AccountMetaRow {
			account,
			meta: AccountMeta::default(),
		})]);
	}
}

#[test]
fn imp_8_4_a_valued_account_says_what_new_rows_do_to_its_balance() {
	let mut world = open_world(&[("House", NewAccountKind::Vehicle)]);
	let file = balance_file(&[("1.00", "1.00")]);
	let warned = |world: &World| {
		let prepared = world.prepared(&file, &balance_spec(world.account("House")));
		prepared.warnings.contains(&VALUED_WARNING.to_owned())
	};
	assert!(!warned(&world), "no value yet");
	let entry = ValueEntry {
		account: world.account("House"),
		date: date("2026-01-03"),
		value: Money::from_minor(500_000),
		note: None,
		source: ValuationSource::Manual,
	};
	let rows = set_value(world.data(), &entry, date("2026-02-01"), 0).unwrap();
	world.write(rows);
	assert!(warned(&world));
}

const D7_FILE: [(&str, &str); 3] = [("45.99", "45.99"), ("12.00", "57.99"), ("-50.00", "7.99")];

fn withheld(prepared: &Prepared) -> bool {
	offered(prepared).is_none()
		&& loss_texts(prepared)
			.iter()
			.any(|line| line.contains("as a positive balance"))
}

#[test]
fn csv_d7_an_overdrawn_account_with_no_kind_is_a_liability_by_its_balance_and_is_withheld() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	world.leave_kind_unset("CHK");
	world.hand_entered("CHK", "2026-01-01", -50_000);
	let prepared = world.prepared(&balance_file(&D7_FILE), &balance_spec(world.account("CHK")));
	assert!(withheld(&prepared), "{:#?}", loss_texts(&prepared));
}

#[test]
fn csv_d7_an_empty_account_with_no_kind_is_not_a_liability_so_the_balance_is_offered() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	world.leave_kind_unset("CHK");
	let prepared = world.prepared(&balance_file(&D7_FILE), &balance_spec(world.account("CHK")));
	assert_eq!(offered(&prepared), Some((799, Some(date("2026-01-04")))));
}

#[test]
fn csv_d7_placement_is_judged_as_of_today_so_a_future_row_does_not_flip_it() {
	let mut world = open_world(&[("CHK", NewAccountKind::Checking)]);
	world.leave_kind_unset("CHK");
	world.hand_entered("CHK", "2026-01-01", 10_000);
	world.hand_entered("CHK", "2027-01-01", -20_000);
	let prepared = world.prepared(&balance_file(&D7_FILE), &balance_spec(world.account("CHK")));
	assert_eq!(offered(&prepared), Some((799, Some(date("2026-01-04")))));
}

#[test]
fn csv_d7_the_off_budget_loan_warning_follows_the_balance_as_of_today() {
	let mut world = open_world(&[("Boat", NewAccountKind::Vehicle)]);
	world.leave_kind_unset("Boat");
	world.hand_entered("Boat", "2026-01-01", 10_000);
	world.hand_entered("Boat", "2027-01-01", -20_000);
	let file = balance_file(&[("1.00", "1.00")]);
	let loan = |prepared: &Prepared| {
		prepared
			.warnings
			.iter()
			.any(|line| line.starts_with("This account is a loan,"))
	};
	let prepared = world.prepared(&file, &balance_spec(world.account("Boat")));
	assert!(
		prepared
			.warnings
			.iter()
			.any(|line| line.starts_with("Rows imported into an off-budget account")),
		"{:#?}",
		prepared.warnings
	);
	assert!(!loan(&prepared), "a future row must not flip placement");

	world.hand_entered("Boat", "2026-02-01", -30_000);
	let overdrawn = world.prepared(&file, &balance_spec(world.account("Boat")));
	assert!(loan(&overdrawn), "{:#?}", overdrawn.warnings);
}
