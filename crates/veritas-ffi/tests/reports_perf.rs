#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! R-PERF-4 through the exported API on perf-100k: a typical report within
//! 100 ms and a year-long Sankey within 500 ms. Each report is timed the two
//! ways the app meets it: right after an edit that makes the session classify
//! the whole budget again (a category rename, as after opening or a category,
//! account, payee or mapping edit), and right after a transaction edit, which
//! updates the classification in place. Neither a transaction edit nor a
//! budget edit may cost classifying the whole budget again. The dashboards
//! are timed twice: perf-100k has no bills, goals or loans, so a second case
//! adds some and reads a month that has transactions.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;
use std::time::{Duration, Instant};

use veritas_ffi::{
	BillAmount, BillDate, BillDraft, BillFrequency, BillRepeat, BillRepeatEnd, CancelToken,
	CategoryKind, Command, EntityKind, Month, NewAccount, NewAccountKind, Session,
	TransactionDraft,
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

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

const TYPICAL: Duration = Duration::from_millis(100);
const YEAR_SANKEY: Duration = Duration::from_millis(500);

fn month(year: i32, month: u32) -> Month {
	Month { year, month }
}

/// The fastest of five runs of `report`, each right after `before`.
fn fastest(mut before: impl FnMut(), mut report: impl FnMut()) -> Duration {
	(0..5)
		.map(|_| {
			before();
			let started = Instant::now();
			report();
			started.elapsed()
		})
		.min()
		.unwrap()
}

/// Two loans paid every month to `latest`, 12 monthly bills with this month's
/// payment, a bill for each loan, four scheduled transactions and three goals,
/// all from `account`.
fn add_loans_bills_and_goals(session: &Session, account: &str, latest: &str) {
	let this_month = month(latest[..4].parse().unwrap(), latest[5..7].parse().unwrap());
	let sheet = session.budget_month(this_month, latest.to_owned()).unwrap();
	let envelopes: Vec<String> = sheet
		.groups
		.into_iter()
		.filter(|group| !group.is_income)
		.flat_map(|group| group.envelopes)
		.map(|envelope| envelope.id)
		.collect();
	let day = |months_back: u32, day: u32| {
		let months = u32::try_from(this_month.year).unwrap() * 12 + this_month.month - 1;
		let then = months - months_back;
		format!("{}-{:02}-{day:02}", then / 12, then % 12 + 1)
	};
	let add =
		|account: &str, date: String, amount: i64, payee: Option<&str>, category: Option<&str>| {
			let transaction = TransactionDraft {
				id: None,
				account_id: account.to_owned(),
				date,
				amount,
				payee_id: payee.map(str::to_owned),
				payee_name: None,
				category_id: category.map(str::to_owned),
				notes: None,
				cleared: false,
				splits: Vec::new(),
			};
			session
				.perform(Command::AddTransaction { transaction })
				.unwrap();
		};

	let principal = session
		.perform(Command::CreateKindCategory {
			kind: CategoryKind::DebtPrincipal,
			name: "Loan principal".to_owned(),
			unhide_group: true,
		})
		.unwrap()
		.entities
		.into_iter()
		.find(|entity| entity.kind == EntityKind::Category)
		.unwrap()
		.id
		.unwrap();
	let mut loans = Vec::new();
	for (name, category) in [("Car loan", &principal), ("Boat loan", &envelopes[0])] {
		session
			.perform(Command::CreateAccount {
				account: NewAccount {
					name: name.to_owned(),
					kind: NewAccountKind::Loan,
					starting_balance: 0,
					loan: None,
					savings_rate: None,
				},
			})
			.unwrap();
		let loan = session
			.accounts()
			.unwrap()
			.accounts
			.into_iter()
			.find(|account| account.name == name)
			.unwrap()
			.id;
		let payee = session
			.payees()
			.unwrap()
			.into_iter()
			.find(|payee| payee.transfer_account_id.as_ref() == Some(&loan))
			.unwrap()
			.id;
		add(&loan, day(7, 1), -900_000, None, None);
		for back in 0..6 {
			add(account, day(back, 5), -20_000, Some(&payee), Some(category));
		}
		loans.push(payee);
	}

	let payees: Vec<String> = session
		.payees()
		.unwrap()
		.into_iter()
		.filter(|payee| payee.transfer_account_id.is_none())
		.map(|payee| payee.id)
		.collect();
	let add_bill = |id: String, payee: &str, amount: i64, date: BillDate, envelope: &str| {
		session
			.perform(Command::CreateBill {
				bill_id: Some(id.clone()),
				bill: BillDraft {
					name: Some(id),
					payee_id: Some(payee.to_owned()),
					account_id: Some(account.to_owned()),
					amount: BillAmount::Exact { amount },
					date,
					category_id: Some(envelope.to_owned()),
					auto_post: false,
					extras: None,
					filed_as: None,
					icon: None,
					lines: None,
					parties: None,
				},
			})
			.unwrap();
	};
	let monthly = || BillDate::Repeat {
		repeat: BillRepeat {
			start: day(0, 8),
			interval: 1,
			frequency: BillFrequency::Monthly,
			patterns: Vec::new(),
			weekend: None,
			end: BillRepeatEnd::Never,
		},
	};
	for (index, (payee, envelope)) in payees
		.iter()
		.zip(envelopes.iter().cycle())
		.take(12)
		.enumerate()
	{
		let amount = -1_000 * (i64::try_from(index).unwrap() + 1);
		let bill_id = format!("bill-{index}");
		add_bill(bill_id.clone(), payee, amount, monthly(), envelope);
		let occurrence = session
			.bill(bill_id.clone(), latest.to_owned())
			.unwrap()
			.bill
			.next_date
			.unwrap();
		session
			.perform(Command::PayBill {
				payment: veritas_ffi::BillPayment {
					bill_id,
					occurrence,
					amount,
					date: day(0, 8),
					showed: None,
					rest: veritas_ffi::BillRest::ThatsAll,
					lines: None,
					sides: Vec::new(),
					budget_principal: false,
				},
			})
			.unwrap();
	}
	for (index, payee) in loans.iter().enumerate() {
		add_bill(
			format!("loan-{index}"),
			payee,
			-20_000,
			monthly(),
			&principal,
		);
	}
	for (index, payee) in payees.iter().take(4).enumerate() {
		add_bill(
			format!("scheduled-{index}"),
			payee,
			-5_000,
			BillDate::Once {
				date: latest.to_owned(),
			},
			&envelopes[0],
		);
	}

	for name in ["New roof", "Holiday", "Piano"] {
		session
			.perform(Command::CreateGoal {
				name: name.to_owned(),
				target: 500_000,
				target_date: None,
				icon: None,
				color: None,
			})
			.unwrap();
	}
	assert_eq!(
		session
			.bills_overview(latest.to_owned())
			.unwrap()
			.paid_cards
			.len(),
		12
	);
	assert_eq!(session.goals(latest.to_owned()).unwrap().goals.len(), 3);
	let scheduled = session.automations_overview(latest.to_owned()).unwrap();
	assert_eq!(scheduled.needs_you.len() + scheduled.coming_up.len(), 4);
}

#[test]
#[cfg_attr(
	debug_assertions,
	ignore = "R-PERF-4 budgets are for release builds: cargo test --release -p veritas-ffi --test reports_perf"
)]
fn reports_on_perf_100k_meet_r_perf_4_right_after_an_edit() {
	let scratch = Scratch(
		Path::new(env!("CARGO_TARGET_TMPDIR"))
			.join(format!("ffi-reports-perf-{}", std::process::id())),
	);
	let _ = std::fs::remove_dir_all(&scratch.0);
	std::fs::create_dir_all(&scratch.0).unwrap();
	let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/perf-100k.zip");
	let session = block_on(Session::import_actual_zip(
		zip.display().to_string(),
		scratch.0.join("budget").display().to_string(),
		"2026-11-18".to_owned(),
		CancelToken::new(),
	))
	.unwrap();
	// The open check (integrity and audit) runs in the background right after
	// an import. R-PERF-4 times reports in a session that's open, so wait for
	// it instead of timing reports against it for the CPU.
	let opened = Instant::now();
	while session.state().unwrap().checking {
		assert!(
			opened.elapsed() < Duration::from_secs(120),
			"the open check never finished"
		);
		std::thread::sleep(Duration::from_millis(20));
	}
	let account = session.accounts().unwrap().accounts[0].id.clone();
	let latest = session
		.register(
			veritas_ffi::RegisterScope::All,
			veritas_ffi::RegisterFilter::default(),
			veritas_ffi::RegisterSort {
				key: veritas_ffi::RegisterSortKey::Date,
				ascending: false,
			},
			0,
			1,
		)
		.unwrap()
		.rows[0]
		.date
		.clone();
	let year: i32 = latest[..4].parse::<i32>().unwrap() - 1;
	let today = format!("{}-12-31", year + 1);
	session
		.budget_month(month(year, 12), today.clone())
		.unwrap();
	let category = session
		.budget_month(month(year, 12), today.clone())
		.unwrap()
		.groups
		.into_iter()
		.find(|g| !g.is_income)
		.unwrap()
		.envelopes[0]
		.id
		.clone();

	let mut n = 0;
	let mut edit = || {
		n += 1;
		let draft = TransactionDraft {
			id: Some(format!("perf-{n}")),
			account_id: account.clone(),
			date: format!("{year}-06-15"),
			amount: -1_000 - n,
			payee_id: None,
			payee_name: None,
			category_id: Some(category.clone()),
			notes: None,
			cleared: false,
			splits: Vec::new(),
		};
		session
			.perform(Command::AddTransaction { transaction: draft })
			.unwrap();
	};
	let first = format!("{year}-01-01");
	let last = format!("{year}-12-31");
	let token = CancelToken::new;
	let mut renames = 0;
	let mut reclassify = || {
		renames += 1;
		session
			.perform(Command::RenameCategory {
				category_id: category.clone(),
				name: format!("Renamed {renames}"),
			})
			.unwrap();
	};
	let mut timings = Vec::new();
	{
		let mut time = |name: &str, budget: Duration, report: &dyn Fn()| {
			let after_reclassifying = fastest(&mut reclassify, report);
			let after_edit = fastest(&mut edit, report);
			eprintln!(
				"{name}: {after_reclassifying:?} after classifying again, {after_edit:?} after a transaction edit"
			);
			timings.push((name.to_owned(), budget, after_reclassifying, after_edit));
		};

		time("net profit, 12 months", TYPICAL, &|| {
			block_on(session.net_profit(month(year, 1), month(year, 12), token())).unwrap();
		});
		time("net worth, 12 months", TYPICAL, &|| {
			block_on(session.net_worth(month(year, 1), month(year, 12), token())).unwrap();
		});
		time("cash flow, 12 months", TYPICAL, &|| {
			block_on(session.cash_flow(month(year, 1), month(year, 12), token())).unwrap();
		});
		time("balance sheet", TYPICAL, &|| {
			block_on(session.balance_sheet(last.clone(), token())).unwrap();
		});
		time("owner's equity, a year", TYPICAL, &|| {
			block_on(session.owners_equity(first.clone(), last.clone(), token())).unwrap();
		});
		time("tax summary, a year", TYPICAL, &|| {
			block_on(session.tax_summary(year, token())).unwrap();
		});
		time("dashboards", TYPICAL, &|| {
			block_on(session.dashboards(today.clone(), 1, token())).unwrap();
		});
		time("Sankey, a year", YEAR_SANKEY, &|| {
			block_on(session.sankey(first.clone(), last.clone(), token())).unwrap();
		});
	}

	let after_edit = fastest(&mut edit, || {
		block_on(session.net_profit(month(year, 6), month(year, 6), token())).unwrap();
	});
	let mut amount = 0;
	let after_budget_edit = fastest(
		|| {
			amount += 100;
			session
				.perform(Command::SetBudget {
					month: month(year, 12),
					category_id: category.clone(),
					amount,
				})
				.unwrap();
		},
		|| {
			block_on(session.net_profit(month(year, 6), month(year, 6), token())).unwrap();
		},
	);
	let after_reclassifying = fastest(&mut reclassify, || {
		block_on(session.net_profit(month(year, 6), month(year, 6), token())).unwrap();
	});
	eprintln!(
		"one month after an edit: {after_edit:?}, after a budget edit: {after_budget_edit:?}, after a category rename (classifying again): {after_reclassifying:?}"
	);

	add_loans_bills_and_goals(&session, &account, &latest);
	let dashboards = || {
		block_on(session.dashboards(latest.clone(), 1, token())).unwrap();
	};
	let name = "dashboards with loans, bills and goals";
	let full_after_reclassifying = fastest(&mut reclassify, dashboards);
	let full_after_edit = fastest(&mut edit, dashboards);
	eprintln!(
		"{name}: {full_after_reclassifying:?} after classifying again, {full_after_edit:?} after a transaction edit"
	);
	timings.push((
		name.to_owned(),
		TYPICAL,
		full_after_reclassifying,
		full_after_edit,
	));
	for (name, budget, after_reclassifying, after_edit) in &timings {
		assert!(
			after_reclassifying <= budget,
			"{name} took {after_reclassifying:?} after classifying again, over {budget:?}"
		);
		assert!(
			after_edit <= budget,
			"{name} took {after_edit:?} after a transaction edit, over {budget:?}"
		);
	}
	assert!(
		after_edit * 3 < after_reclassifying,
		"a transaction edit updated the classification in place, so the next report skips classifying"
	);
	assert!(
		after_budget_edit * 3 < after_reclassifying,
		"a budget edit kept the classification, so the next report skips classifying"
	);
	session.close().unwrap();
}
