#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "a benchmark fails by panicking"
)]

//! R-PERF-1 (core portion: open a 100k-transaction budget until it takes
//! commands), R-PERF-2 (core portion: a budget cell edit, committed, then the
//! month as the Budget screen reads it) and R-PERF-5 (import and export of the
//! same budget as an Actual zip), and D85's save of the same budget as a
//! native document, on fixtures/synthetic/perf-100k. Measure on an idle machine:
//! `cargo bench -p veritas-session`.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::{Duration, Instant};

use criterion::{Criterion, criterion_group, criterion_main};
use veritas_domain::{
	BudgetData, CategoryId, CategoryMapping, CivilDate, CoreError, Money, PayeeMapping, Row,
	SplitRole, Transaction,
};
use veritas_engine::{BudgetEditor, EnvelopeSheet};
use veritas_session::register::{self, Filter, Scope, Sort};
use veritas_session::{Command, Session, SessionOptions, interest};

type BenchSession = Session<veritas_actual::Store>;

fn fixture() -> PathBuf {
	Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/perf-100k.zip")
}

fn scratch() -> PathBuf {
	static NEXT: AtomicUsize = AtomicUsize::new(0);
	let dir = Path::new(env!("CARGO_MANIFEST_DIR"))
		.join("../../target/tmp/bench")
		.join(format!(
			"{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
	let _ = std::fs::remove_dir_all(&dir);
	std::fs::create_dir_all(&dir).unwrap();
	dir
}

fn benches(c: &mut Criterion) {
	let root = scratch();
	let budget = root.join("budget");
	veritas_actual::import_actual_zip(&fixture(), &budget).unwrap();

	let mut group = c.benchmark_group("perf-100k");
	group.sample_size(10);
	group.measurement_time(Duration::from_secs(20));

	// Each iteration times one step, then waits for the background check and
	// deletes what it wrote outside the timing, so a run doesn't fill the disk
	// with 58 MB copies.
	group.bench_function("R-PERF-1 open until editable", |b| {
		b.iter_custom(|iters| {
			let mut total = Duration::ZERO;
			for _ in 0..iters {
				let started = Instant::now();
				let mut session = BenchSession::open(&budget, SessionOptions::default()).unwrap();
				total += started.elapsed();
				session.wait_for_open_check();
			}
			total
		});
	});

	group.bench_function("R-PERF-5 import an Actual zip", |b| {
		b.iter_custom(|iters| {
			let mut total = Duration::ZERO;
			for _ in 0..iters {
				let into = scratch();
				let started = Instant::now();
				veritas_actual::import_actual_zip(&fixture(), &into.join("budget")).unwrap();
				total += started.elapsed();
				std::fs::remove_dir_all(&into).unwrap();
			}
			total
		});
	});

	let mut session = BenchSession::open(&budget, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	let snapshots = budget.join(veritas_session::SNAPSHOTS_DIR);
	group.bench_function("R-PERF-5 export an Actual zip", |b| {
		b.iter_custom(|iters| {
			let mut total = Duration::ZERO;
			for _ in 0..iters {
				let to = root.join("export.zip");
				let started = Instant::now();
				session.export_actual_zip(&to).unwrap();
				total += started.elapsed();
				std::fs::remove_file(&to).unwrap();
				std::fs::remove_dir_all(&snapshots).unwrap();
			}
			total
		});
	});

	// The current month of the fixture's clock, so the edit lands in a month
	// with 100k transactions of history before it.
	let today = CivilDate::new(2026, 11, 15).unwrap();
	let category = session
		.with_sheet(today, |data, _| {
			Ok(data
				.categories
				.values()
				.find(|c| !c.tombstone && !c.is_income)
				.unwrap()
				.id
				.clone())
		})
		.unwrap();
	let mut amount = 0;
	group.bench_function(
		"R-PERF-2 budget cell edit until the month reads back",
		|b| {
			b.iter(|| {
				amount += 100;
				session
					.perform(&SetBudget {
						category: category.clone(),
						amount: Money::from_minor(amount),
					})
					.unwrap();
				session
					.with_sheet(today, |_, sheet| Ok(sheet.month(today.year_month())))
					.unwrap()
			});
		},
	);

	// R-PERF-3's core portion: one 100-row page of the busiest account, in
	// Actual's order and with a search, as the register asks while scrolling.
	let (scope, rows) = session
		.with_sheet(today, |data, _| {
			let mut counts = std::collections::BTreeMap::new();
			for row in data.transactions.values() {
				*counts.entry(row.account.clone()).or_insert(0usize) += 1;
			}
			let (busiest, rows) = counts.into_iter().max_by_key(|(_, n)| *n).unwrap();
			Ok((Scope::Account(busiest), rows))
		})
		.unwrap();
	let mut offset = 0;
	group.bench_function(
		format!("R-PERF-3 scrolling a register of {rows} rows"),
		|b| {
			b.iter(|| {
				offset = (offset + 100) % rows;
				session
					.register_page(&scope, &Filter::default(), Sort::DEFAULT, offset, 100)
					.unwrap()
			});
		},
	);
	group.bench_function("R-PERF-3 first page after a commit", |b| {
		b.iter(|| {
			session
				.with_sheet(today, |data, _| {
					register::page(data, &scope, &Filter::default(), Sort::DEFAULT, 0, 100)
				})
				.unwrap()
		});
	});
	let search = Filter {
		search: Some("gro".to_owned()),
		..Filter::default()
	};
	group.bench_function("R-PERF-3 first page of a search", |b| {
		b.iter(|| {
			session
				.with_sheet(today, |data, _| {
					register::page(data, &Scope::All, &search, Sort::DEFAULT, 0, 100)
				})
				.unwrap()
		});
	});

	// R-PERF-2 with valued accounts: every commit re-derives the value
	// updates over all 100k rows (D88, VAL-3.2) before it lands.
	let opened = CivilDate::new(2025, 1, 1).unwrap();
	for name in ["Valued brokerage", "Valued retirement", "Valued house"] {
		session
			.perform(&CreateValued {
				name: name.to_owned(),
				opened,
			})
			.unwrap();
	}
	let valued: Vec<veritas_domain::AccountId> = session
		.with_sheet(today, |data, _| {
			Ok(data
				.accounts
				.values()
				.filter(|account| {
					["Valued brokerage", "Valued retirement", "Valued house"]
						.contains(&account.name.as_str())
				})
				.map(|account| account.id.clone())
				.collect())
		})
		.unwrap();
	for (place, account) in valued.iter().enumerate() {
		for month in 0..22u32 {
			let (year, month) = (2025 + i32::try_from(month / 12).unwrap(), month % 12 + 1);
			let end = CivilDate::new(year, month, 1)
				.unwrap()
				.naive()
				.checked_add_months(chrono::Months::new(1))
				.and_then(|next| next.pred_opt())
				.map(CivilDate::from)
				.unwrap();
			session
				.perform(&Value(veritas_session::valuations::ValueEntry {
					account: account.clone(),
					date: end,
					value: Money::from_minor(10_000_000 + i64::from(month) * 1_000 + place as i64),
					note: None,
					source: veritas_domain::ValuationSource::Manual,
				}))
				.unwrap();
		}
	}
	group.bench_function("R-PERF-2 budget cell edit with valued accounts", |b| {
		b.iter(|| {
			amount += 100;
			session
				.perform(&SetBudget {
					category: category.clone(),
					amount: Money::from_minor(amount),
				})
				.unwrap();
			session
				.with_sheet(today, |_, sheet| Ok(sheet.month(today.year_month())))
				.unwrap()
		});
	});

	// The same with a transaction edit: the opening row of a valued account,
	// so every derived row after it moves (VAL-3.5).
	let opening = session
		.with_sheet(today, |data, _| {
			Ok(data
				.transactions
				.values()
				.find(|row| !row.tombstone && row.account == valued[0] && row.starting_balance)
				.unwrap()
				.id
				.clone())
		})
		.unwrap();
	let mut opened_with = 9_000_000;
	group.bench_function("R-PERF-2 transaction edit with valued accounts", |b| {
		b.iter(|| {
			opened_with += 100;
			session
				.perform(&EditAmount {
					id: opening.clone(),
					amount: Money::from_minor(opened_with),
				})
				.unwrap();
			session
				.with_sheet(today, |_, sheet| Ok(sheet.month(today.year_month())))
				.unwrap()
		});
	});

	let recent = session
		.with_sheet(today, |data, _| {
			Ok(since(data, CivilDate::new(2025, 5, 1)?))
		})
		.unwrap();
	drop(session);

	// R-PERF-2 with a loan: its rate and the unpaid interest typed for it
	// (INT-11.1) are followed on every command that writes a transaction.
	let owing = root.join("owing");
	veritas_actual::import_actual_zip(&fixture(), &owing).unwrap();
	let mut session = BenchSession::open(&owing, SessionOptions::default()).unwrap();
	session.wait_for_open_check();
	add_loan(&mut session, today);
	group.bench_function("R-PERF-2 budget cell edit with a loan", |b| {
		b.iter(|| {
			amount += 100;
			session
				.perform(&SetBudget {
					category: category.clone(),
					amount: Money::from_minor(amount),
				})
				.unwrap();
			session
				.with_sheet(today, |_, sheet| Ok(sheet.month(today.year_month())))
				.unwrap()
		});
	});
	drop(session);

	// The same for someone who has kept a budget for years: the newest 10,000
	// or so of its transactions.
	let new = veritas_domain::NewBudget {
		name: "Long-time".to_owned(),
		format: veritas_domain::NumberFormat {
			currency: None,
			style: veritas_domain::NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: true,
			symbol_space: false,
		},
		retirement_401k: false,
		hsa: false,
		accounts: Vec::new(),
	};
	let smaller = root.join("smaller");
	let mut session =
		BenchSession::create_budget(&smaller, &new, SessionOptions::default()).unwrap();
	session.perform(&recent).unwrap();
	let plain = add_loan(&mut session, today);
	let mut spent = plain.amount.minor();
	group.bench_function(
		"R-PERF-2 transaction edit with a loan and 10,000 transactions",
		|b| {
			b.iter(|| {
				spent -= 100;
				session
					.perform(&EditAmount {
						id: plain.id.clone(),
						amount: Money::from_minor(spent),
					})
					.unwrap();
				session
					.with_sheet(today, |_, sheet| Ok(sheet.month(today.year_month())))
					.unwrap()
			});
		},
	);

	let native = match veritas_actual::import_actual_zip_as_document(
		&fixture(),
		&root.join("native.veritas-wc"),
		CivilDate::new(2026, 11, 15).unwrap(),
	)
	.unwrap()
	{
		veritas_actual::DocumentImport::Imported(imported) => imported.working_copy,
		veritas_actual::DocumentImport::Refused(audit) => panic!("import refused: {audit:?}"),
	};
	group.bench_function("D85 save a native document", |b| {
		b.iter_custom(|iters| {
			let mut total = Duration::ZERO;
			for _ in 0..iters {
				let to = root.join("saved.veritas");
				let started = Instant::now();
				veritas_store::write_document(&native, &to, "bench").unwrap();
				total += started.elapsed();
				std::fs::remove_file(&to).unwrap();
			}
			total
		});
	});
	group.finish();
	drop(native);
	drop(session);
	std::fs::remove_dir_all(&root).unwrap();
}

/// The rows of a budget with only the transactions from `first` on.
fn since(data: &BudgetData, first: CivilDate) -> Copied {
	let mut rows: Vec<Row> = Vec::new();
	rows.extend(data.accounts.values().cloned().map(Row::Account));
	let groups = data.category_groups.values().cloned();
	rows.extend(groups.map(Row::CategoryGroup));
	rows.extend(data.categories.values().cloned().map(Row::Category));
	rows.extend(data.category_mapping.iter().map(|(from, to)| {
		Row::CategoryMapping(CategoryMapping {
			from: from.clone(),
			to: to.clone(),
		})
	}));
	rows.extend(data.payees.values().cloned().map(Row::Payee));
	rows.extend(data.payee_mapping.iter().map(|(from, to)| {
		Row::PayeeMapping(PayeeMapping {
			from: from.clone(),
			to: to.clone(),
		})
	}));
	let recent = data.transactions.values().filter(|row| row.date >= first);
	rows.extend(recent.cloned().map(Row::Transaction));
	let cells = data.budget_cells.values();
	let cells = cells.filter(|cell| cell.month >= first.year_month());
	rows.extend(cells.cloned().map(Row::BudgetCell));
	Copied(rows)
}

struct Copied(Vec<Row>);

impl Command for Copied {
	fn plan(&self, _: &BudgetData) -> Result<Vec<Row>, CoreError> {
		Ok(self.0.clone())
	}
}

/// Adds a loan with a rate and typed unpaid interest, and gives a row that has
/// nothing to do with it.
fn add_loan(session: &mut BenchSession, today: CivilDate) -> Transaction {
	let opened = CivilDate::new(2025, 1, 1).unwrap();
	session.perform(&CreateLoan { opened }).unwrap();
	session.perform(&TypeUnpaid { today }).unwrap();
	session
		.with_sheet(today, |data, _| {
			assert_eq!(data.unpaid_figures.len(), 1);
			let mut rows = data.transactions.values();
			let plain = rows.find(|row| {
				!row.tombstone
					&& row.split == SplitRole::None
					&& row.transfer.is_none()
					&& !data.accounts[&row.account].off_budget
			});
			Ok(plain.unwrap().clone())
		})
		.unwrap()
}

/// What the app's SetBudget command plans, without the FFI crate.
struct SetBudget {
	category: CategoryId,
	amount: Money,
}

impl Command for SetBudget {
	fn plan(&self, _: &BudgetData) -> Result<Vec<Row>, CoreError> {
		Err(CoreError::Internal("planned with the sheet".to_owned()))
	}

	fn reads_sheet(&self) -> bool {
		true
	}

	fn plan_with_sheet(
		&self,
		data: &BudgetData,
		sheet: &EnvelopeSheet,
	) -> Result<Vec<Row>, CoreError> {
		let editor = BudgetEditor::new(data, sheet);
		let writes = editor.set_budget(sheet.today().year_month(), &self.category, self.amount)?;
		Ok(veritas_session::writes::rows(data, &writes))
	}
}

/// An off-budget investment account opened with a balance, as Add Account makes it.
struct CreateValued {
	name: String,
	opened: CivilDate,
}

impl Command for CreateValued {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let new = veritas_domain::NewAccount {
			name: self.name.clone(),
			kind: veritas_domain::NewAccountKind::Investment,
			starting_balance: Money::from_minor(9_000_000),
			loan: None,
		};
		veritas_session::accounts::create_account(data, &new, self.opened, 0.0)
			.map(|(rows, _)| rows)
	}
}

const LOAN: &str = "Bench loan";

struct CreateLoan {
	opened: CivilDate,
}

impl Command for CreateLoan {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let new = veritas_domain::NewAccount {
			name: LOAN.to_owned(),
			kind: veritas_domain::NewAccountKind::Loan,
			starting_balance: Money::from_minor(1_200_000),
			loan: None,
		};
		veritas_session::accounts::create_account(data, &new, self.opened, 0.0)
			.map(|(rows, _)| rows)
	}
}

/// A rate, a last payment and what was unpaid after it, saved in Loan details.
struct TypeUnpaid {
	today: CivilDate,
}

impl Command for TypeUnpaid {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let mut accounts = data.accounts.values();
		let loan = accounts.find(|account| account.name == LOAN).unwrap();
		let mut details = interest::loan_form(data, &loan.id, self.today)?.details;
		details.rate_e8 = Some(6_800_000);
		details.last_payment = Some(CivilDate::new(2026, 11, 1)?);
		details.unpaid = Some(Money::from_minor(9_000));
		interest::save_loan(data, &loan.id, &details, self.today).map(|change| change.rows)
	}
}

/// A row's amount changed, as Edit Transaction writes it.
struct EditAmount {
	id: veritas_domain::TransactionId,
	amount: Money,
}

impl Command for EditAmount {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let mut row = data
			.transactions
			.get(&self.id)
			.cloned()
			.ok_or_else(|| CoreError::Internal("the row is gone".to_owned()))?;
		row.amount = self.amount;
		Ok(vec![Row::Transaction(row)])
	}
}

/// What the app's SetAssetValue command plans.
struct Value(veritas_session::valuations::ValueEntry);

impl Command for Value {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		veritas_session::valuations::set_value(data, &self.0, CivilDate::new(2026, 11, 15)?, 0)
	}
}

criterion_group!(open_import_export, benches);
criterion_main!(open_import_export);
