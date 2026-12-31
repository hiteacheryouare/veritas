#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! docs/finance/interest.md through the exported API, the way Swift drives
//! it: setup, the daily run, answering, undo, a loan nobody pays, a rate
//! nobody knows, Update all values, and what an outside AI is given. Every
//! figure is the spec's.

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use serde_json::{Value, json};
use veritas_ffi::{
	AccountInterest, AccountRateAnswer, AiSnapshotAmounts, AiSnapshotOptions, BillAmount, BillDate,
	BillDraft, BillFrequency, BillLine, BillLineChange, BillPayment, BillPaymentLine,
	BillPaymentPreview, BillRepeat, BillRepeatEnd, BillRest, CancelToken, CategoryKind, Command,
	EntityKind, EnvelopeChange, FoundInterestRate, ImportInterestFigure, ImportRequest,
	ImportRowStatus, InterestAnswer, InterestArrives, InterestBalance, InterestBasis,
	InterestChange, InterestChanges, InterestCommand, InterestCompounds, InterestCountedElsewhere,
	InterestFigure, InterestHome, InterestPosting, InterestPreview, InterestRateDraft,
	InterestRateText, InterestReading, InterestRevision, InterestToPrincipal, LoanBillSwitch,
	LoanChargedOnAdded, LoanDetails, LoanDetailsPreview, LoanInterestMethod, LoanInterestTwice,
	LoanPaying, LoanPaymentDraft, LoanPaymentPart, LoanQuestion, LoanRateAnswer, LoanStretch,
	LoanStretchReason, Month, NewAccount, NewAccountKind, NumberStyle, RegisterFilter,
	RegisterScope, RegisterSort, RegisterSortKey, SavingsInterest, Session, SplitLineDraft,
	TransactionDraft, ai_snapshot_defaults, change_bill_line, interest_rate_apy,
	interest_rate_text, loan_rate_needs_confirming, read_interest_rate, read_loan_rate,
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

/// A budget with one more account, opened on December 31, 2026.
struct Books {
	session: Arc<Session>,
	account: String,
	today: String,
	_scratch: Scratch,
}

impl Books {
	fn with(kind: NewAccountKind, balance: i64) -> Books {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-interest-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
		let today = "2026-12-31".to_owned();
		let session = block_on(Session::import_actual_zip(
			zip.display().to_string(),
			path.join("budget").display().to_string(),
			today.clone(),
			CancelToken::new(),
		))
		.unwrap();
		let mut books = Books {
			session,
			account: String::new(),
			today,
			_scratch: Scratch(path),
		};
		books.account = books.new_account("Rainy day", kind, balance);
		books
	}

	fn new_account(&self, name: &str, kind: NewAccountKind, balance: i64) -> String {
		self.session.set_today(self.today.clone()).unwrap();
		let change = self
			.session
			.perform(Command::CreateAccount {
				account: NewAccount {
					name: name.to_owned(),
					kind,
					starting_balance: balance,
					loan: None,
					savings_rate: None,
				},
			})
			.unwrap();
		let account = change
			.entities
			.into_iter()
			.find(|entity| entity.kind == EntityKind::Account);
		account.and_then(|entity| entity.id).unwrap()
	}

	/// Opens it on a later day. Gives what the daily run added.
	fn on(&mut self, today: &str) -> Option<veritas_ffi::InterestAdded> {
		self.today = today.to_owned();
		self.session
			.maintain(today.to_owned())
			.unwrap()
			.interest_added
	}

	fn tell(&self, command: InterestCommand) {
		self.try_tell(command).unwrap();
	}

	fn changes(&self, command: &InterestCommand) -> Option<InterestChanges> {
		self.session
			.interest_changes(command.clone(), self.today.clone())
			.unwrap()
	}

	/// The command once the person agreed to what it changes.
	fn agreed(&self, command: InterestCommand) -> Command {
		let today = self.today.clone();
		let shown = self
			.session
			.interest_changes(command.clone(), today.clone());
		Command::Interest {
			command,
			today,
			shown: shown.ok().flatten(),
			previewed: None,
		}
	}

	/// What a change to the account's interest says it added.
	fn adds(&self, command: InterestCommand) -> Option<veritas_ffi::InterestAdded> {
		let agreed = self.agreed(command);
		self.session.perform(agreed).unwrap().interest_added
	}

	fn try_tell(&self, command: InterestCommand) -> Result<(), String> {
		self.session
			.perform(self.agreed(command))
			.map(|_| ())
			.map_err(|error| error.to_string())
	}

	fn shows(&self) -> AccountInterest {
		self.session
			.account_interest(self.account.clone(), self.today.clone())
			.unwrap()
	}

	fn balance(&self) -> i64 {
		self.session
			.accounts()
			.unwrap()
			.accounts
			.into_iter()
			.find(|account| account.id == self.account)
			.unwrap()
			.total
	}

	fn undo_name(&self) -> String {
		self.session.state().unwrap().undo_name.unwrap()
	}

	fn deposit(&self, account: &str, date: &str, amount: i64) {
		self.session
			.perform(Command::AddTransaction {
				transaction: TransactionDraft {
					id: None,
					account_id: account.to_owned(),
					date: date.to_owned(),
					amount,
					payee_id: None,
					payee_name: Some("Somebody".to_owned()),
					category_id: None,
					notes: None,
					cleared: false,
					splits: Vec::new(),
				},
			})
			.unwrap();
	}

	fn snapshot(&self, amounts: AiSnapshotAmounts) -> (Value, String) {
		let options = AiSnapshotOptions {
			amounts,
			transaction_months: Some(3),
			..ai_snapshot_defaults()
		};
		let as_of = format!("{}T14:02:11Z", self.today);
		let export = self
			.session
			.ai_snapshot(options, self.today.clone(), as_of)
			.unwrap();
		(serde_json::from_str(&export.json).unwrap(), export.markdown)
	}
}

fn apy(rate_e8: i64) -> InterestRateDraft {
	InterestRateDraft {
		from: None,
		rate_e8,
		basis: InterestBasis::Apy,
		forgives_unpaid: false,
	}
}

fn savings(posting: InterestPosting) -> SavingsInterest {
	SavingsInterest {
		is_on: true,
		posting,
		arrives: InterestArrives::EveryMonth,
		compounds: InterestCompounds::EveryDay,
		last_arrived: Some("2026-12-31".to_owned()),
		category_id: None,
		rate: Some(apy(4_400_000)),
	}
}

/// 1000000 off budget at 4.40% APY from January 1.
fn bank(posting: InterestPosting) -> Books {
	let books = Books::with(NewAccountKind::Investment, 1_000_000);
	assert_eq!(books.shows().home, InterestHome::Savings { usual: false });
	books.tell(InterestCommand::SaveSavings {
		account_id: books.account.clone(),
		interest: savings(posting),
	});
	assert_eq!(books.undo_name(), "Turn On Interest");
	books
}

/// 1200000 owed at 6.80%, not being paid from January 1 (INT-4.6).
fn student_loan() -> Books {
	let mut books = Books::with(NewAccountKind::Loan, 1_200_000);
	books.on("2027-01-01");
	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	assert!(!form.is_on && !form.has_payment && form.bill.is_none());
	books.tell(InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details: LoanDetails {
			rate_e8: Some(6_800_000),
			method: LoanInterestMethod::DailyOverAYearOf36525,
			paying: LoanPaying::No {
				since: "2027-01-01".to_owned(),
				is_building: true,
				starts_again: None,
				charged_on_added: LoanChargedOnAdded::NotYet,
			},
			..form.details
		},
	});
	assert_eq!(books.undo_name(), "Edit Loan Details");
	books
}

/// INT-6.14: the core says which rows of a long list to leave out.
#[test]
fn a_long_list_comes_with_what_to_leave_out() {
	let mut books = bank(InterestPosting::AskMe);
	books.on("2027-05-01");
	assert_eq!(books.shows().hidden, None);
	books.on("2027-08-01");
	books.tell(InterestCommand::SetRate {
		account_id: books.account.clone(),
		rate: InterestRateDraft {
			from: Some("2027-06-10".to_owned()),
			..apy(4_000_000)
		},
	});
	let shows = books.shows();
	let hidden = shows.hidden.unwrap();
	assert_eq!(shows.waiting.len(), 7);
	let rest = &shows.waiting[3..];
	let ends: Vec<_> = rest.iter().map(|entry| entry.end.clone()).collect();
	assert_eq!((hidden.count, &hidden.ends), (4, &ends));
	let total: i64 = rest.iter().map(|entry| entry.amount).sum();
	assert_eq!(hidden.total, total);
	let rates: Vec<_> = hidden.rates.iter().map(|rate| rate.rate_e8).collect();
	assert_eq!(rates, [4_400_000, 4_000_000]);
	let overview = books
		.session
		.interest_overview(books.today.clone())
		.unwrap();
	assert_eq!(overview.accounts[0].hidden.as_ref().unwrap().ends, ends);
	assert_eq!(overview.waiting, 7, "the sidebar counts them all");

	let mut loan = student_loan();
	for on in [
		"2027-02-01",
		"2027-03-01",
		"2027-04-01",
		"2027-05-01",
		"2027-06-01",
	] {
		loan.on(on);
	}
	loan.tell(InterestCommand::SetRate {
		account_id: loan.account.clone(),
		rate: InterestRateDraft {
			from: Some("2027-01-10".to_owned()),
			basis: InterestBasis::InterestRate,
			..apy(5_800_000)
		},
	});
	let shows = loan.shows();
	let rest = shows.hidden_revised.unwrap();
	assert_eq!((shows.revised.len(), rest.count), (5, 2));
	let sum = |of: fn(&InterestRevision) -> i64| shows.revised[3..].iter().map(of).sum::<i64>();
	assert_eq!(rest.recorded, sum(|one| one.recorded));
	assert_eq!(rest.now, sum(|one| one.now));
}

#[test]
fn a_month_waits_and_is_added_and_undone() {
	let mut books = bank(InterestPosting::AskMe);
	assert_eq!(books.on("2027-03-01"), None, "it asks");

	let shows = books.shows();
	assert!(shows.is_on && shows.loan.is_none());
	assert_eq!(shows.rate.as_ref().unwrap().rate_e8, 4_400_000);
	let waiting: Vec<_> = shows
		.waiting
		.iter()
		.map(|entry| (entry.start.as_str(), entry.end.as_str(), entry.amount))
		.collect();
	assert_eq!(
		waiting,
		[
			("2027-01-01", "2027-01-31", 3_664),
			("2027-02-01", "2027-02-28", 3_321),
		]
	);
	assert_eq!(shows.waiting[0].rates.len(), 1);
	assert_eq!((shows.can_add.entries, shows.can_add.months), (2, 2));
	let overview = books
		.session
		.interest_overview(books.today.clone())
		.unwrap();
	assert_eq!((overview.waiting, overview.can_add.months), (2, 2));
	assert_eq!(overview.can_add.month, None);
	assert_eq!(overview.can_add, shows.can_add, "it's the only account");

	let (account_id, end) = (books.account.clone(), "2027-02-28".to_owned());
	assert!(
		books
			.try_tell(InterestCommand::Add {
				account_id: account_id.clone(),
				end,
				unpaid_id: None,
			})
			.is_err(),
		"the oldest first"
	);
	books.tell(InterestCommand::Add {
		account_id: account_id.clone(),
		end: "2027-01-31".to_owned(),
		unpaid_id: None,
	});
	assert_eq!(books.balance(), 1_003_664);
	assert_eq!(books.undo_name(), "Add Interest");
	books.tell(InterestCommand::AddOwn {
		account_id: account_id.clone(),
		end: "2027-02-28".to_owned(),
		date: "2027-03-01".to_owned(),
		amount: 3_330,
		unpaid_id: None,
	});
	assert_eq!(books.balance(), 1_006_994);
	assert!(books.shows().waiting.is_empty());

	books.session.undo().unwrap();
	books.session.undo().unwrap();
	assert_eq!(books.balance(), 1_000_000);
	assert_eq!(books.shows().waiting.len(), 2);
	books.tell(InterestCommand::AddAll { account_id: None });
	assert_eq!(books.balance(), 1_006_985);
	books.session.undo().unwrap();
	books.tell(InterestCommand::Skip {
		account_id,
		end: "2027-01-31".to_owned(),
		unpaid_id: None,
	});
	assert_eq!(books.undo_name(), "Skip Interest");
	let left = books.shows().waiting;
	assert_eq!(left.len(), 1);
	assert_eq!(left[0].end, "2027-02-28");
}

#[test]
fn interest_added_without_asking_says_how_much_was_added() {
	let mut books = bank(InterestPosting::AddIt);
	let added = books.on("2027-02-01").unwrap();
	assert_eq!((added.entries, added.months), (1, 1));
	assert_eq!(added.month.as_deref(), Some("2027-01-31"));
	assert_eq!(books.on("2027-02-01"), None, "once");
	let added = books.on("2027-04-02").unwrap();
	assert_eq!((added.entries, added.months, added.month), (2, 2, None));

	books.session.undo().unwrap();
	assert_eq!(books.shows().waiting.len(), 2, "undone, they wait");
	assert_eq!(books.on("2027-04-03"), None);

	books.tell(InterestCommand::AddAll {
		account_id: Some(books.account.clone()),
	});
	books.tell(InterestCommand::SaveSavings {
		account_id: books.account.clone(),
		interest: SavingsInterest {
			is_on: false,
			rate: None,
			..savings(InterestPosting::AddIt)
		},
	});
	assert_eq!(books.undo_name(), "Turn Off Interest");
	let off = books.shows();
	assert!(!off.is_on && off.rate.is_some(), "Interest is off");
	assert_eq!(
		postings(&books),
		[(books.account.clone(), InterestPosting::AddIt)],
		"off, and it still has a rate"
	);
}

fn postings(books: &Books) -> Vec<(String, InterestPosting)> {
	let overview = books.session.interest_overview(books.today.clone());
	let savings = overview.unwrap().savings.into_iter();
	savings.map(|of| (of.account_id, of.posting)).collect()
}

#[test]
fn accounts_says_how_each_savings_account_adds_its_interest() {
	let mut books = bank(InterestPosting::AskMe);
	books.new_account("Everyday", NewAccountKind::Checking, 500_000);
	let asks = [(books.account.clone(), InterestPosting::AskMe)];
	assert_eq!(postings(&books), asks, "not the one with no rate");
	books.on("2027-02-01");
	books.tell(InterestCommand::Skip {
		account_id: books.account.clone(),
		end: "2027-01-31".to_owned(),
		unpaid_id: None,
	});
	assert_eq!(postings(&books), asks);
	assert_eq!(postings(&student_loan()), [], "not a loan");
}

#[test]
fn always_add_leaves_what_waits_and_adds_the_rest() {
	let mut books = bank(InterestPosting::AskMe);
	books.on("2027-02-01");
	books.tell(InterestCommand::AlwaysAdd {
		account_id: books.account.clone(),
	});
	let shows = books.shows();
	assert_eq!(shows.waiting.len(), 1);
	let form = shows.savings.unwrap();
	assert_eq!(form.interest.posting, InterestPosting::AddIt);
	assert_eq!((form.interest_day, form.has_rate), (31, true));
	books.tell(InterestCommand::AddAll { account_id: None });
	assert_eq!(books.on("2027-03-01").unwrap().entries, 1);
	assert_eq!(books.balance(), 1_006_985);
}

#[test]
fn a_later_rate_offers_to_change_what_was_added() {
	let mut books = bank(InterestPosting::AddIt);
	books.on("2027-02-01");
	books.tell(InterestCommand::SetRate {
		account_id: books.account.clone(),
		rate: InterestRateDraft {
			from: Some("2027-01-16".to_owned()),
			..apy(4_000_000)
		},
	});
	let revised = books.shows().revised;
	assert_eq!(revised.len(), 1);
	assert_eq!((revised[0].recorded, revised[0].now), (3_664, 3_495));
	books.tell(InterestCommand::UseNew {
		account_id: books.account.clone(),
		end: revised[0].end.clone(),
		unpaid_id: None,
	});
	assert_eq!(books.balance(), 1_003_495);
	assert_eq!(books.undo_name(), "Update Interest");

	let rates = books.session.interest_rates(books.account.clone()).unwrap();
	let days: Vec<_> = rates
		.rates
		.iter()
		.map(|rate| (rate.from.as_deref(), rate.until.as_deref(), rate.rate_e8))
		.collect();
	assert_eq!(
		days,
		[
			(Some("2027-01-16"), None, 4_000_000),
			(None, Some("2027-01-15"), 4_400_000),
		]
	);
	assert!(!rates.deleting_turns_off);
	books.tell(InterestCommand::DeleteRate {
		account_id: books.account.clone(),
		from: Some("2027-01-16".to_owned()),
	});
	let rates = books.session.interest_rates(books.account.clone()).unwrap();
	assert!(rates.deleting_turns_off);
}

#[test]
fn a_loan_nobody_pays_grows_and_stops_when_it_is_paid_again() {
	let mut books = student_loan();
	assert_eq!(books.balance(), -1_200_000);
	assert_eq!(books.on("2027-02-01").unwrap().entries, 1);
	assert_eq!(books.balance(), -1_206_926);
	assert_eq!(books.on("2027-03-15").unwrap().entries, 1);
	assert_eq!(books.balance(), -1_213_181);
	let loan = books.shows().loan.unwrap();
	assert_eq!(loan.owed, 1_213_181);
	assert_eq!(loan.with_interest, Some(1_216_309));
	assert_eq!(loan.not_paying.unwrap().added, 13_181);

	let rates = books.session.interest_rates(books.account.clone()).unwrap();
	assert_eq!(rates.stretches.len(), 1);
	assert_eq!(rates.stretches[0].added, 13_181);
	let figure = |date: &str, amount: i64| InterestFigure {
		date: date.to_owned(),
		amount,
		is_unpaid: false,
	};
	let gone = books.changes(&InterestCommand::SetStretch {
		account_id: books.account.clone(),
		old: Some("2027-01-01".to_owned()),
		stretch: None,
		to_principal: None,
	});
	let gone = gone.unwrap();
	let both = [figure("2027-01-31", 6_926), figure("2027-02-28", 6_255)];
	assert_eq!(gone.removed, both);
	assert_eq!(gone.net, -13_181);

	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	let paying = |first: &str| LoanDetails {
		paying: LoanPaying::Yes {
			first_payment: Some(first.to_owned()),
		},
		bill: LoanBillSwitch::Leave,
		..form.details.clone()
	};
	let preview = |first: &str| {
		books
			.session
			.loan_details_preview(books.account.clone(), paying(first), books.today.clone())
			.unwrap()
	};
	let later = preview("2027-05-10");
	assert_eq!(later.adds_through.as_deref(), Some("2027-04-30"));
	assert_eq!(later.changes, None);
	let earlier = preview("2027-02-20").changes.unwrap();
	assert_eq!(
		earlier.changed,
		[InterestChange {
			was: figure("2027-02-28", 6_255),
			now: figure("2027-02-19", 4_245),
		}]
	);
	assert_eq!(earlier.net, -2_010);
	assert_eq!(books.balance(), -1_213_181, "a preview writes nothing");
	books.tell(InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details: paying("2027-05-10"),
	});
	assert_eq!(books.on("2027-05-10").unwrap().entries, 2);
	assert!(books.shows().loan.unwrap().not_paying.is_none());
	assert_eq!(books.on("2027-06-10"), None);
}

/// INT-4.1g: what saving would add is said first, and none of it is added
/// when the balance has it.
#[test]
fn a_balance_that_includes_its_interest_gets_none_added() {
	let mut books = Books::with(NewAccountKind::Loan, 1_200_000);
	let opened = books.today.clone();
	let form = books
		.session
		.loan_details(books.account.clone(), opened.clone())
		.unwrap();
	assert!(!form.details.balance_includes_interest);
	let unpaid = |includes: bool| LoanDetails {
		rate_e8: Some(6_800_000),
		paying: LoanPaying::No {
			since: "2026-10-01".to_owned(),
			is_building: true,
			starts_again: None,
			charged_on_added: LoanChargedOnAdded::NotYet,
		},
		balance_includes_interest: includes,
		..form.details.clone()
	};
	let adds = |details: LoanDetails| {
		let preview =
			books
				.session
				.loan_details_preview(books.account.clone(), details, opened.clone());
		preview.unwrap().adds
	};
	let lacks = adds(unpaid(false)).unwrap();
	assert_eq!(
		(lacks.first.as_str(), lacks.last.as_str()),
		("2026-10-31", "2026-11-30")
	);
	assert_eq!(adds(unpaid(true)), None);
	assert_eq!(books.balance(), -1_200_000, "a preview writes nothing");

	let save = |books: &Books, includes: bool| {
		books.tell(InterestCommand::SaveLoanDetails {
			account_id: books.account.clone(),
			details: unpaid(includes),
		});
	};
	save(&books, true);
	assert_eq!(books.on(&opened), None);
	let rate = InterestCommand::SetRate {
		account_id: books.account.clone(),
		rate: InterestRateDraft {
			from: Some("2026-12-31".to_owned()),
			basis: InterestBasis::InterestRate,
			..apy(6_900_000)
		},
	};
	assert_eq!(books.adds(rate), None, "nothing was due");
	books.session.undo().unwrap();
	assert_eq!(books.balance(), -1_200_000);
	let form = books
		.session
		.loan_details(books.account.clone(), opened.clone())
		.unwrap();
	assert!(form.details.balance_includes_interest);

	save(&books, false);
	assert_eq!(books.balance(), -1_200_000 - lacks.total);
	assert_eq!(books.on(&opened), None, "saving added it");
	assert_eq!(books.undo_name(), "Edit Loan Details");
	books.session.undo().unwrap();
	assert_eq!(books.balance(), -1_200_000);
	assert_eq!(books.on(&opened), None, "undo took back what made it due");
	books.session.redo().unwrap();
	assert_eq!(books.balance(), -1_200_000 - lacks.total);
}

/// INT-6.1: a change that makes interest due adds it in its own step.
#[test]
fn a_change_that_makes_interest_due_adds_it_in_the_same_step() {
	let check = |books: &mut Books, command: InterestCommand, amount: i64, months: u32| {
		let (before, today) = (books.balance(), books.today.clone());
		let case = format!("{command:?}");
		assert_eq!(books.on(&today), None, "{case}");
		let added = books.adds(command).unwrap();
		assert_eq!((added.entries, added.months), (months, months), "{case}");
		assert_eq!(books.balance() - before, amount, "{case}");
		assert_eq!(books.on(&today), None, "{case}");
		books.session.undo().unwrap();
		assert_eq!(books.balance(), before, "{case}");
		assert_eq!(books.on(&today), None, "{case}");
		books.session.redo().unwrap();
		assert_eq!(books.balance() - before, amount, "{case}");
	};
	let not_paying = |rate: i64, is_building: bool| {
		let books = Books::with(NewAccountKind::Loan, 1_200_000);
		let form = books
			.session
			.loan_details(books.account.clone(), books.today.clone())
			.unwrap();
		let details = LoanDetails {
			rate_e8: Some(rate),
			paying: LoanPaying::No {
				since: "2026-11-01".to_owned(),
				is_building,
				starts_again: None,
				charged_on_added: LoanChargedOnAdded::NotYet,
			},
			..form.details
		};
		(books, details)
	};
	let save = |books: &Books, details: LoanDetails| InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details,
	};

	let (mut books, details) = not_paying(0, true);
	books.tell(save(&books, details));
	let rate = InterestCommand::SetRate {
		account_id: books.account.clone(),
		rate: InterestRateDraft {
			from: Some("2026-11-01".to_owned()),
			basis: InterestBasis::InterestRate,
			..apy(6_800_000)
		},
	};
	check(&mut books, rate, -6_707, 1);

	let (mut books, details) = not_paying(6_800_000, false);
	books.tell(save(&books, details));
	let (_, building) = not_paying(6_800_000, true);
	let building = save(&books, building);
	check(&mut books, building, -6_707, 1);

	let mut books = Books::with(NewAccountKind::Loan, 1_200_000);
	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	let paid = LoanDetails {
		rate_e8: Some(6_800_000),
		..form.details
	};
	books.tell(save(&books, paid));
	books.on("2027-03-10");
	let stretch = |old: Option<&str>, from: &str| InterestCommand::SetStretch {
		account_id: books.account.clone(),
		old: old.map(str::to_owned),
		stretch: Some(LoanStretch {
			from: from.to_owned(),
			until: None,
			reason: LoanStretchReason::NotPaying,
			charged_from: None,
			added: 0,
		}),
		to_principal: None,
	};
	let (added, moved) = (
		stretch(None, "2027-02-01"),
		stretch(Some("2027-02-01"), "2027-01-15"),
	);
	check(&mut books, added, -13_414, 1);
	check(&mut books, moved, 0, 1);

	let mut books = bank(InterestPosting::AskMe);
	books.on("2027-03-10");
	let by_itself = InterestCommand::SaveSavings {
		account_id: books.account.clone(),
		interest: SavingsInterest {
			last_arrived: Some("2027-01-31".to_owned()),
			..savings(InterestPosting::AddIt)
		},
	};
	check(&mut books, by_itself, 3_309, 1);
}

/// INT-6.15: what a change says it adds is what saving it then adds.
#[test]
fn what_a_change_would_add_is_what_it_adds() {
	let save = |books: &Books, change: &dyn Fn(&mut LoanDetails)| {
		let form = books
			.session
			.loan_details(books.account.clone(), books.today.clone());
		let mut details = form.unwrap().details;
		change(&mut details);
		books.tell(InterestCommand::SaveLoanDetails {
			account_id: books.account.clone(),
			details,
		});
	};
	let paid = || {
		let books = Books::with(NewAccountKind::Loan, 1_200_000);
		save(&books, &|details| details.rate_e8 = Some(6_800_000));
		books
	};
	let stretch = |books: &Books, old: Option<&str>, from: &str, until: Option<&str>, reason| {
		InterestCommand::SetStretch {
			account_id: books.account.clone(),
			old: old.map(str::to_owned),
			stretch: Some(LoanStretch {
				from: from.to_owned(),
				until: until.map(str::to_owned),
				reason,
				charged_from: None,
				added: 0,
			}),
			to_principal: None,
		}
	};
	let entries = |books: &Books| {
		let page = books.session.register(
			RegisterScope::Account {
				account_id: books.account.clone(),
			},
			RegisterFilter::default(),
			RegisterSort {
				key: RegisterSortKey::Date,
				ascending: true,
			},
			0,
			100,
		);
		let rows = page.unwrap().rows.into_iter();
		rows.map(|row| (row.date, row.amount)).collect::<Vec<_>>()
	};
	let check = |books: &Books, command: InterestCommand, count: usize| {
		let case = format!("{command:?}");
		let before = entries(books);
		assert_eq!(books.changes(&command), None, "{case}");
		let read = books
			.session
			.interest_to_add(command.clone(), books.today.clone())
			.unwrap();
		assert_eq!(entries(books), before, "a read writes nothing: {case}");
		let added = books.adds(command);
		let mut new = entries(books);
		for old in &before {
			let place = new.iter().position(|row| row == old).unwrap();
			new.remove(place);
		}
		assert_eq!(new.len(), count, "{case}");
		assert_eq!(
			added.map_or(0, |added| added.entries as usize),
			count,
			"{case}"
		);
		let wrote = new.first().zip(new.last()).map(|(first, last)| {
			let total = -new.iter().map(|(_, amount)| amount).sum::<i64>();
			(first.0.clone(), last.0.clone(), total)
		});
		assert_eq!(
			read.map(|read| (read.first, read.last, read.total)),
			wrote,
			"{case}"
		);
	};

	let not_paying = LoanStretchReason::NotPaying;
	let mut books = paid();
	books.on("2027-04-10");
	let ended = stretch(&books, None, "2027-01-15", Some("2027-01-31"), not_paying);
	check(&books, ended, 1);
	let longer = stretch(
		&books,
		Some("2027-01-15"),
		"2027-01-15",
		Some("2027-03-31"),
		not_paying,
	);
	check(&books, longer, 2);
	let same = stretch(
		&books,
		Some("2027-01-15"),
		"2027-01-15",
		Some("2027-03-31"),
		not_paying,
	);
	check(&books, same, 0);

	let mut books = paid();
	books.on("2027-03-10");
	let whole = LoanStretchReason::WholePayments;
	let kept = stretch(&books, None, "2027-01-15", None, whole);
	check(&books, kept, 2);

	let found = |books: &Books, method| InterestCommand::UseFoundRate {
		account_id: books.account.clone(),
		rate: FoundInterestRate {
			rate_e8: 6_800_000,
			basis: InterestBasis::InterestRate,
			method: Some(method),
			is_high: false,
		},
	};
	let mut books = Books::with(NewAccountKind::Loan, 1_200_000);
	books.on("2027-03-10");
	save(&books, &|details| {
		details.rate_e8 = Some(6_800_000);
		details.payment_day = Some(5);
		details.paying = LoanPaying::No {
			since: "2027-03-01".to_owned(),
			is_building: true,
			starts_again: None,
			charged_on_added: LoanChargedOnAdded::NotYet,
		};
	});
	check(&books, found(&books, LoanInterestMethod::Daily), 0);
	check(&books, found(&books, LoanInterestMethod::Monthly), 1);
}

/// INT-4.1a, example Y.
#[test]
fn a_payment_that_moves_a_loans_start_says_what_it_added() {
	let mut books = Books::with(NewAccountKind::Loan, 24_000_000);
	books.on("2027-01-01");
	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	let details = LoanDetails {
		rate_e8: Some(5_125_000),
		method: LoanInterestMethod::Monthly,
		payment_day: Some(1),
		last_payment: Some("2026-12-31".to_owned()),
		paying: LoanPaying::No {
			since: "2026-11-15".to_owned(),
			is_building: true,
			starts_again: None,
			charged_on_added: LoanChargedOnAdded::NotYet,
		},
		..form.details
	};
	books.tell(InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details,
	});
	let before = books.balance();
	let (checking, principal, interest) = pays_loans(&books, 1);
	let pay = |date: &str, total: i64| {
		let payment = LoanPaymentDraft {
			id: None,
			from_account_id: checking.clone(),
			loan_account_id: books.account.clone(),
			date: date.to_owned(),
			total,
			interest: 0,
			escrow: 0,
			fees: 0,
			principal_category_id: principal.clone(),
			interest_category_id: Some(interest.clone()),
			escrow_category_id: None,
			fees_category_id: None,
			notes: None,
			cleared: false,
			fund_principal: false,
			sides: Vec::new(),
		};
		let change = books
			.session
			.perform(Command::RecordLoanPayment { payment });
		change.unwrap().interest_added
	};
	let added = pay("2026-12-31", 5_000).unwrap();
	assert_eq!((added.entries, added.months), (1, 1));
	assert_eq!(added.month.as_deref(), Some("2026-12-01"));
	assert_eq!(books.balance() - before, 5_000 - 102_500);

	books.session.undo().unwrap();
	assert_eq!(books.balance(), before, "undone with the payment");
	assert_eq!(pay("2027-01-01", 5_000), None);
}

/// INT-6.15: interest already on a loan changes only as the person was shown.
#[test]
fn a_setup_change_saves_only_what_was_shown() {
	let mut books = student_loan();
	books.on("2027-02-01");
	books.on("2027-03-15");
	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	let by_month = InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details: LoanDetails {
			method: LoanInterestMethod::Monthly,
			..form.details
		},
	};
	let moved = InterestCommand::SetStretch {
		account_id: books.account.clone(),
		old: Some("2027-01-01".to_owned()),
		stretch: Some(LoanStretch {
			from: "2027-01-11".to_owned(),
			until: None,
			reason: LoanStretchReason::NotPaying,
			charged_from: None,
			added: 0,
		}),
		to_principal: None,
	};
	let found = InterestCommand::UseFoundRate {
		account_id: books.account.clone(),
		rate: FoundInterestRate {
			rate_e8: 6_800_000,
			basis: InterestBasis::InterestRate,
			method: Some(LoanInterestMethod::Monthly),
			is_high: false,
		},
	};
	let save = |command: &InterestCommand, shown: Option<InterestChanges>| {
		books.session.perform(Command::Interest {
			command: command.clone(),
			today: books.today.clone(),
			shown,
			previewed: None,
		})
	};
	for command in [by_month.clone(), moved, found] {
		let before = books.balance();
		let shown = books.changes(&command);
		assert!(shown.is_some(), "{command:?}");
		let mut other = shown.clone().unwrap();
		other.net += 1;
		for wrong in [None, Some(other)] {
			let refused = save(&command, wrong).unwrap_err().to_string();
			assert!(refused.contains("we saved nothing"), "{refused}");
			assert_eq!(books.balance(), before, "{command:?}");
		}
		let list = shown.clone().unwrap();
		let net = list.net;
		let said = save(&command, shown).unwrap();
		let entries = |said: Option<veritas_ffi::InterestAdded>| said.map(|said| said.entries);
		let new = (!list.added.is_empty()).then_some(list.added.len() as u32);
		let moved = (list.changed.len() + list.removed.len()) as u32;
		assert_eq!(entries(said.interest_added), new, "{command:?}");
		assert_eq!(
			entries(said.interest_changed),
			new.is_none().then_some(moved),
			"{command:?}"
		);
		assert_eq!(before - books.balance(), net, "{command:?}");
		books.session.undo().unwrap();
		assert_eq!(books.balance(), before);
	}

	// A payment made while the list was open.
	let shown = books.changes(&by_month);
	books.deposit(&books.account, "2027-01-20", 50_000);
	assert!(save(&by_month, shown).is_err());
	let shown = books.changes(&by_month);
	save(&by_month, shown.clone()).unwrap();

	// Saved from somewhere else, so there's nothing left to change.
	assert_eq!(books.changes(&by_month), None);
	let refused = save(&by_month, shown).unwrap_err().to_string();
	assert!(
		refused.contains("Saving now won't change any interest"),
		"{refused}"
	);
	save(&by_month, None).unwrap();
}

/// What Loan details says beside Save is what saving does, even when the loan
/// changed after it was read.
#[test]
fn a_save_that_only_adds_interest_is_held_to_what_it_said() {
	let mut books = Books::with(NewAccountKind::Loan, 1_200_000);
	books.on("2027-02-10");
	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	let details = LoanDetails {
		rate_e8: Some(6_800_000),
		paying: LoanPaying::No {
			since: "2026-11-01".to_owned(),
			is_building: true,
			starts_again: None,
			charged_on_added: LoanChargedOnAdded::NotYet,
		},
		..form.details
	};
	let preview = |books: &Books| {
		books
			.session
			.loan_details_preview(books.account.clone(), details.clone(), books.today.clone())
			.unwrap()
	};
	let save = |books: &Books, previewed| {
		books.session.perform(Command::Interest {
			command: InterestCommand::SaveLoanDetails {
				account_id: books.account.clone(),
				details: details.clone(),
			},
			today: books.today.clone(),
			shown: None,
			previewed: Some(InterestPreview::LoanDetails { preview: previewed }),
		})
	};
	let read = preview(&books);
	assert_eq!(read.changes, None);
	books.deposit(&books.account, "2026-11-20", 200_000);
	let before = books.balance();
	let refused = save(&books, read.clone()).unwrap_err().to_string();
	assert!(refused.contains("Check the new figures"), "{refused}");
	assert_eq!(books.balance(), before);
	let now = preview(&books);
	let total = |read: &LoanDetailsPreview| read.adds.as_ref().unwrap().total;
	assert!(total(&now) < total(&read));
	save(&books, now.clone()).unwrap();
	assert_eq!(before - books.balance(), total(&now));
}

/// A stretch or a found rate adds what the screen said it does, or nothing.
#[test]
fn a_stretch_or_a_found_rate_is_held_to_what_the_screen_said_it_adds() {
	let mut books = Books::with(NewAccountKind::Loan, 1_200_000);
	books.on("2027-03-10");
	let found = InterestCommand::UseFoundRate {
		account_id: books.account.clone(),
		rate: FoundInterestRate {
			rate_e8: 6_800_000,
			basis: InterestBasis::InterestRate,
			method: Some(LoanInterestMethod::Monthly),
			is_high: false,
		},
	};
	let adds = |books: &Books, command: &InterestCommand, today: &str| {
		books
			.session
			.interest_to_add(command.clone(), today.to_owned())
			.unwrap()
	};
	let save = |books: &Books, command: &InterestCommand, today: &str, adds| {
		books.session.perform(Command::Interest {
			command: command.clone(),
			today: today.to_owned(),
			shown: None,
			previewed: Some(InterestPreview::Adds { adds }),
		})
	};
	let refused = |books: &Books, command: &InterestCommand, today: &str, said| {
		let before = books.balance();
		let why = save(books, command, today, said).unwrap_err().to_string();
		assert!(why.contains("Check the new figures"), "{why}");
		assert_eq!(books.balance(), before);
	};
	let today = books.today.clone();

	// A daily loan adds nothing before its month ends, and a monthly one on its day.
	let form = books
		.session
		.loan_details(books.account.clone(), today.clone())
		.unwrap();
	let not_paying = LoanPaying::No {
		since: "2027-03-01".to_owned(),
		is_building: true,
		starts_again: None,
		charged_on_added: LoanChargedOnAdded::NotYet,
	};
	books.tell(InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details: LoanDetails {
			rate_e8: Some(6_800_000),
			payment_day: Some(5),
			paying: not_paying,
			..form.details
		},
	});
	let said = adds(&books, &found, &today);
	assert!(said.is_some());
	refused(&books, &found, &today, None);
	// Another month is due by now.
	refused(&books, &found, "2027-04-06", said.clone());
	// An earlier payment came in.
	books.deposit(&books.account, "2027-02-04", 200_000);
	refused(&books, &found, &today, said);
	let now = adds(&books, &found, &today);
	let before = books.balance();
	save(&books, &found, &today, now.clone()).unwrap();
	assert_eq!(before - books.balance(), now.unwrap().total);

	let mut books = Books::with(NewAccountKind::Loan, 1_200_000);
	books.on("2027-02-10");
	let stretch = InterestCommand::SetStretch {
		account_id: books.account.clone(),
		old: None,
		stretch: Some(LoanStretch {
			from: "2026-11-01".to_owned(),
			until: None,
			charged_from: None,
			reason: LoanStretchReason::WholePayments,
			added: 0,
		}),
		to_principal: None,
	};
	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	books.tell(InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details: LoanDetails {
			rate_e8: Some(6_800_000),
			paying: LoanPaying::Yes {
				first_payment: None,
			},
			..form.details
		},
	});
	let today = books.today.clone();
	let said = adds(&books, &stretch, &today);
	assert!(said.is_some());
	refused(&books, &stretch, &today, None);
	// Midnight passed, and another month is due.
	refused(&books, &stretch, "2027-03-01", said.clone());
	let before = books.balance();
	save(&books, &stretch, &today, said.clone()).unwrap();
	assert_eq!(before - books.balance(), said.unwrap().total);
}

/// A figure left as it was is about the last payment before, so it isn't held
/// against what the balance has at the new one.
#[test]
fn a_new_last_payment_doesnt_compare_the_unpaid_figure_it_opened_with() {
	let mut books = student_loan();
	books.on("2027-02-01");
	books.on("2027-03-15");
	let read = |last: &str, unpaid: Option<i64>| {
		let form = books
			.session
			.loan_details(books.account.clone(), books.today.clone())
			.unwrap();
		let details = LoanDetails {
			last_payment: Some(last.to_owned()),
			unpaid: unpaid.or(form.details.unpaid),
			..form.details
		};
		books
			.session
			.loan_details_preview(books.account.clone(), details, books.today.clone())
			.unwrap()
			.in_balance
	};
	let has = read("2027-03-02", None);
	assert!(has.interest > 0);
	assert_eq!(has.more, None);
	assert_eq!(read("2027-03-02", Some(1)).more, Some(has.interest - 1));
}

/// A row says it is an estimate until the bank confirms it.
#[test]
fn interest_we_added_reads_as_an_estimate_until_it_is_cleared() {
	let mut books = student_loan();
	books.on("2027-02-01");
	let added = |books: &Books| {
		let scope = RegisterScope::Account {
			account_id: books.account.clone(),
		};
		let sort = RegisterSort {
			key: RegisterSortKey::Date,
			ascending: false,
		};
		let filter = RegisterFilter::default();
		let page = books.session.register(scope, filter, sort, 0, 10).unwrap();
		let rows = page.rows.into_iter().map(|row| {
			assert_eq!(row.is_interest, !row.starting_balance);
			(row.id, row.is_unconfirmed_estimate)
		});
		rows.collect::<Vec<_>>()
	};
	let rows = added(&books);
	let estimates: Vec<bool> = rows.iter().map(|(_, estimate)| *estimate).collect();
	assert_eq!(
		estimates,
		[true, false],
		"the interest, and the balance it was added with"
	);
	books
		.session
		.perform(Command::SetCleared {
			transaction_ids: vec![rows[0].0.clone()],
			cleared: true,
		})
		.unwrap();
	assert!(!added(&books)[0].1);
}

/// INT-6.12: with nothing recorded yet, the interest still needs somewhere to go.
#[test]
fn moving_savings_on_budget_asks_where_its_interest_goes() {
	let books = bank(InterestPosting::AskMe);
	let preview = || {
		books
			.session
			.off_budget_flip_preview(books.account.clone(), books.today.clone())
			.unwrap()
	};
	let flip = preview();
	let interest = flip.interest.unwrap();
	assert_eq!((interest.rows, interest.amount), (0, 0));
	assert_eq!(interest.category_id, None);
	assert!(flip.needs_confirm);
	let move_on = |category: Option<String>| {
		books.session.perform(Command::SetAccountOffBudget {
			account_id: books.account.clone(),
			off_budget: false,
			interest_category_id: category,
		})
	};
	assert!(move_on(None).is_err());
	move_on(Some(income(&books))).unwrap();
	assert!(books.shows().is_on);
}

fn income(books: &Books) -> String {
	let january = Month {
		year: 2027,
		month: 1,
	};
	let month = books.session.budget_month(january, books.today.clone());
	let groups = month.unwrap().groups.into_iter();
	let mut incomes = groups.filter(|group| group.is_income);
	incomes.next().unwrap().envelopes[0].id.clone()
}

/// INT-6.7: an entry that waits is answered first.
#[test]
fn an_account_closes_or_moves_once_its_interest_is_answered() {
	let mut books = bank(InterestPosting::AskMe);
	books.on("2027-02-01");
	let to = books.new_account("Second", NewAccountKind::Checking, 0);
	let close = || {
		books.session.perform(Command::CloseAccount {
			account_id: books.account.clone(),
			transfer_to_account_id: Some(to.clone()),
			category_id: None,
			final_interest: None,
		})
	};
	let move_on = || {
		books.session.perform(Command::SetAccountOffBudget {
			account_id: books.account.clone(),
			off_budget: false,
			interest_category_id: Some(income(&books)),
		})
	};
	let preview = || {
		books
			.session
			.off_budget_flip_preview(books.account.clone(), books.today.clone())
	};
	for refused in [
		close().map(|_| ()),
		move_on().map(|_| ()),
		preview().map(|_| ()),
	] {
		let said = refused.unwrap_err().to_string();
		assert_eq!(said, "Add or skip the oldest month's interest first.");
	}
	books.tell(InterestCommand::AddAll { account_id: None });
	preview().unwrap();
	move_on().unwrap();
	let move_off = Command::SetAccountOffBudget {
		account_id: books.account.clone(),
		off_budget: true,
		interest_category_id: None,
	};
	books.session.perform(move_off.clone()).unwrap();
	books.session.undo().unwrap();
	books.on("2027-03-01");
	assert!(books.session.perform(move_off).is_err());
	let books = &books;
	books.tell(InterestCommand::Skip {
		account_id: books.account.clone(),
		end: "2027-02-28".to_owned(),
		unpaid_id: None,
	});
	books
		.session
		.perform(Command::CloseAccount {
			account_id: books.account.clone(),
			transfer_to_account_id: Some(to),
			category_id: None,
			final_interest: None,
		})
		.unwrap();
}

/// INT-4.1b: interest typed where it's counted already is warned about.
#[test]
fn interest_typed_twice_is_warned_about() {
	let mut books = student_loan();
	let checking = books.new_account("Everyday", NewAccountKind::Checking, 500_000);
	let payees = books.session.payees().unwrap();
	let to_loan = payees
		.into_iter()
		.find(|payee| payee.transfer_account_id.as_ref() == Some(&books.account))
		.unwrap()
		.id;
	books.on("2027-02-01");
	let typed = |account: &str, date: &str, amount: i64, payee: &str| TransactionDraft {
		id: None,
		account_id: account.to_owned(),
		date: date.to_owned(),
		amount,
		payee_id: None,
		payee_name: Some(payee.to_owned()),
		category_id: None,
		notes: None,
		cleared: false,
		splits: Vec::new(),
	};
	let line = |amount: i64, payee: Option<&str>, notes: Option<&str>| SplitLineDraft {
		id: None,
		amount,
		payee_id: payee.map(str::to_owned),
		payee_name: None,
		category_id: None,
		notes: notes.map(str::to_owned),
	};
	let payment = |date: &str, notes: Option<&str>| TransactionDraft {
		payee_name: None,
		splits: vec![
			line(-4_000, Some(&to_loan), None),
			line(-6_000, None, notes),
		],
		..typed(&checking, date, -10_000, "")
	};
	let warns = |draft: TransactionDraft, editing: Option<String>| {
		books
			.session
			.interest_counted_elsewhere(draft, editing)
			.unwrap()
	};
	let loan = books.account.as_str();
	let in_payments = Some(InterestCountedElsewhere::InPayments);
	// Its interest is added from January 1.
	let row = |date: &str, amount: i64| typed(loan, date, amount, "INTEREST CHARGE");
	assert_eq!(warns(row("2026-12-31", -6_800), None), in_payments);
	assert_eq!(warns(row("2027-01-31", -6_800), None), None);
	assert_eq!(warns(row("2026-12-31", 6_800), None), None);
	let fee = typed(loan, "2026-12-31", -2_500, "Late fee");
	assert_eq!(warns(fee, None), None);
	let undo = books.undo_name();
	// 14 days of February had built 3128, and January is in the balance.
	assert_eq!(
		warns(payment("2027-02-15", Some("Interest")), None),
		Some(InterestCountedElsewhere::Added {
			interest: 6_000,
			twice: LoanInterestTwice {
				amount: 2_872,
				through: "2027-01-31".to_owned(),
				new_interest: 3_128,
				later_payments: Vec::new(),
			},
		})
	);
	assert_eq!(warns(payment("2027-02-15", Some("Escrow")), None), None);
	assert_eq!(warns(payment("2027-01-15", Some("Interest")), None), None);
	assert_eq!(warns(payment("2026-12-31", Some("Interest")), None), None);
	assert_eq!(books.undo_name(), undo, "asking writes nothing");

	let savings = typed(&checking, "2027-01-15", -100, "Interest charge");
	assert_eq!(warns(savings, None), None, "no loan is in it");
}

/// INT-10.7: only savings on budget are said to be missing from the totals.
#[test]
fn tax_says_what_waits_only_when_it_would_be_counted() {
	let mut books = bank(InterestPosting::AskMe);
	let on_budget = books.new_account("Everyday savings", NewAccountKind::Savings, 1_000_000);
	books.on("2027-02-01");
	assert_eq!(books.shows().waiting.len(), 1);
	let waiting = |books: &Books| {
		let summary = block_on(books.session.tax_summary(2027, CancelToken::new())).unwrap();
		let waiting = summary.waiting_interest.into_iter();
		waiting.map(|entry| entry.account_id).collect::<Vec<_>>()
	};
	assert!(waiting(&books).is_empty());
	books.tell(InterestCommand::SaveSavings {
		account_id: on_budget.clone(),
		interest: SavingsInterest {
			category_id: Some(income(&books)),
			..savings(InterestPosting::AskMe)
		},
	});
	assert_eq!(waiting(&books), [on_budget]);
}

fn last_id(change: veritas_ffi::Change, kind: EntityKind) -> String {
	let mut made = change.entities.into_iter().filter(|made| made.kind == kind);
	made.next().and_then(|made| made.id).unwrap()
}

/// A bill of 10000 on March 15 that pays `books`' loan, with a line for each of
/// `shares` and one for the rest.
fn loan_bill(books: &Books, shares: &[i64]) -> String {
	let checking = books.new_account("Everyday", NewAccountKind::Checking, 500_000);
	let mut payees = books.session.payees().unwrap().into_iter();
	let to_loan = payees
		.find(|payee| payee.transfer_account_id.as_ref() == Some(&books.account))
		.map(|payee| payee.id);
	let bill = BillDraft {
		name: Some("Student loan".to_owned()),
		payee_id: to_loan.clone(),
		account_id: Some(checking),
		amount: BillAmount::Exact { amount: -10_000 },
		date: BillDate::Repeat {
			repeat: BillRepeat {
				start: "2027-03-15".to_owned(),
				interval: 1,
				frequency: BillFrequency::Monthly,
				patterns: Vec::new(),
				weekend: None,
				end: BillRepeatEnd::Never,
			},
		},
		category_id: None,
		auto_post: false,
		extras: None,
		filed_as: None,
		icon: None,
		lines: None,
		parties: None,
	};
	let made = books
		.session
		.perform(Command::SaveBillWithEnvelope {
			envelope: EnvelopeChange::CreateKind {
				kind: CategoryKind::DebtPrincipal,
				name: "Loan Principal".to_owned(),
				unhide_group: false,
			},
			bill_id: None,
			bill: bill.clone(),
		})
		.unwrap();
	let principal = last_id(made.clone(), EntityKind::Category);
	let id = last_id(made, EntityKind::Schedule);
	if !shares.is_empty() {
		let line = |amount: Option<i64>| BillLine {
			amount,
			payee_id: to_loan.clone(),
			category_id: Some(principal.clone()),
			notes: None,
		};
		let lines = shares.iter().copied().map(Some).chain([None]).map(line);
		let edited = books.session.perform(Command::EditBill {
			bill_id: id.clone(),
			bill: BillDraft {
				category_id: Some(principal.clone()),
				lines: Some(lines.collect()),
				..bill
			},
		});
		edited.unwrap();
	}
	id
}

fn spending(books: &Books) -> String {
	let january = Month {
		year: 2027,
		month: 1,
	};
	let month = books.session.budget_month(january, books.today.clone());
	let mut groups = month.unwrap().groups.into_iter();
	let found = groups.find(|group| !group.is_income && !group.envelopes.is_empty());
	found.unwrap().envelopes[0].id.clone()
}

/// The payment with `interest` typed on its interest lines, in order.
fn paid_with(
	books: &Books,
	bill: &str,
	(date, amount): (&str, i64),
	interest: &[i64],
) -> (BillPayment, BillPaymentPreview) {
	let mut payment = BillPayment {
		bill_id: bill.to_owned(),
		occurrence: "2027-03-15".to_owned(),
		showed: None,
		amount: -amount,
		date: date.to_owned(),
		rest: BillRest::ThatsAll,
		lines: None,
		sides: Vec::new(),
		budget_principal: false,
	};
	let mut shown = previewed(books, &payment);
	for line in &mut shown.lines {
		if line.part == Some(LoanPaymentPart::Interest) {
			line.category_id = Some(spending(books));
		}
	}
	for (nth, amount) in interest.iter().enumerate() {
		let is_interest =
			|(_, line): &(usize, &BillPaymentLine)| line.part == Some(LoanPaymentPart::Interest);
		let at = shown.lines.iter().enumerate().filter(is_interest).nth(nth);
		let change = BillLineChange::Line {
			at: at.unwrap().0.try_into().unwrap(),
			amount: *amount,
		};
		let lines = change_bill_line(shown.lines, shown.rest_line, payment.amount, change);
		payment.lines = Some(lines.unwrap());
		shown = previewed(books, &payment);
	}
	(payment, shown)
}

fn previewed(books: &Books, payment: &BillPayment) -> BillPaymentPreview {
	let today = books.today.clone();
	books
		.session
		.bill_payment_preview(payment.clone(), today)
		.unwrap()
}

/// 13181 added through February 28 and paid again from March 1.
fn paid_again() -> Books {
	let mut books = student_loan();
	books.on("2027-03-01");
	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	books.tell(InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details: LoanDetails {
			paying: LoanPaying::Yes {
				first_payment: Some("2027-03-01".to_owned()),
			},
			..form.details
		},
	});
	books.on("2027-03-15");
	assert_eq!(books.balance(), -1_213_181);
	books
}

/// INT-4.1h: a bill paid while its loan's interest is added is warned about only
/// above what built since the last row.
#[test]
fn a_bill_paid_while_its_loans_interest_is_added_is_warned_about() {
	let mut books = student_loan();
	let bill = loan_bill(&books, &[]);
	books.on("2027-03-01");
	let on = ("2027-02-15", 10_000);
	for (typed, amount) in [
		(vec![], None),
		(vec![3_000], None),
		(vec![6_000], Some(2_872)),
	] {
		let (_, shown) = paid_with(&books, &bill, on, &typed);
		let twice = shown.counted_twice.first().map(|found| found.twice.amount);
		assert_eq!(twice, amount, "{typed:?}");
		assert_eq!(shown.lines_without.is_some(), amount.is_some(), "{typed:?}");
	}
}

/// INT-4.1e: Mark Paid warns about interest that was already added, over all of
/// a bill's lines, and Use leaves nothing to warn about.
#[test]
fn a_bill_paid_with_interest_already_added_is_warned_about() {
	let march = |amount: i64| ("2027-03-15", amount);
	for (shares, (date, amount), typed, warned) in [
		(vec![], march(10_000), vec![], None),
		(vec![], march(10_000), vec![3_128], None),
		(
			vec![],
			march(10_000),
			vec![9_000],
			Some((9_000, 5_872, 3_128)),
		),
		(
			vec![],
			("2027-03-01", 10_000),
			vec![3_000],
			Some((3_000, 3_000, 0)),
		),
		(
			vec![],
			march(20_000),
			vec![16_400],
			Some((16_400, 13_181, 3_128)),
		),
		(
			vec![],
			march(20_000),
			vec![20_000],
			Some((20_000, 13_181, 3_128)),
		),
		(vec![1_000], march(10_000), vec![], None),
		(
			vec![1_000],
			march(10_000),
			vec![3_128, 3_128],
			Some((6_256, 3_128, 3_128)),
		),
		// Typing one line's figure on the other is typing it.
		(
			vec![1_000],
			march(10_000),
			vec![2_128, 2_128],
			Some((4_256, 1_128, 3_128)),
		),
		(
			vec![1_000],
			march(10_000),
			vec![1_000, 6_000],
			Some((7_000, 3_872, 3_128)),
		),
		(
			vec![1_000],
			march(10_000),
			vec![4_000, 4_000],
			Some((8_000, 4_872, 3_128)),
		),
	] {
		let case = format!("{shares:?} {date} {typed:?}");
		let books = paid_again();
		let bill = loan_bill(&books, &shares);
		let (mut payment, shown) = paid_with(&books, &bill, (date, amount), &typed);
		let found = shown.counted_twice.iter().map(|found| {
			assert_eq!(found.loan_name, "Rainy day");
			assert_eq!(found.twice.through, "2027-02-28");
			let twice = &found.twice;
			(found.interest, twice.amount, twice.new_interest)
		});
		assert_eq!(found.collect::<Vec<_>>(), Vec::from_iter(warned), "{case}");
		assert_eq!(books.balance(), -1_213_181, "a preview writes nothing");
		assert_eq!(shown.lines_without.is_some(), warned.is_some(), "{case}");

		let Some((.., new)) = warned else { continue };
		payment.lines = shown.lines_without;
		let used = previewed(&books, &payment);
		assert_eq!(used.counted_twice, [], "{case}");
		assert_eq!(used.problem, None, "{case}");
		books.session.perform(Command::PayBill { payment }).unwrap();
		assert_eq!(books.balance(), -1_213_181 + amount - new, "{case}");
	}
}

/// INT-4.1e's rounding and payoffs. 13181 was added in two rows, so 2 cents
/// over what is new is rounding.
#[test]
fn a_payment_that_reaches_nothing_owed_counts_nothing_twice() {
	for (amount, typed, warned, owed) in [
		(1_216_312, 3_131, None, 0),
		(1_216_309, 16_309, Some((13_181, 3_128)), 0),
		(1_216_312, 16_312, Some((13_181, 3_131)), 0),
		(30_000, 3_130, None, 1_213_181 - 26_870),
		(30_000, 3_131, Some((3, 3_128)), 1_213_181 - 26_872),
		(20_000, 20_000, Some((13_181, 3_128)), 1_213_181 - 16_872),
		(1_220_000, 16_309, Some((9_490, 6_819)), 0),
	] {
		let case = format!("{amount} with {typed}");
		let books = paid_again();
		let bill = loan_bill(&books, &[]);
		let (mut payment, shown) = paid_with(&books, &bill, ("2027-03-15", amount), &[typed]);
		let found = shown.counted_twice.iter();
		let found = found.map(|found| (found.twice.amount, found.twice.new_interest));
		assert_eq!(found.collect::<Vec<_>>(), Vec::from_iter(warned), "{case}");
		if let Some(without) = shown.lines_without {
			payment.lines = Some(without);
			let used = previewed(&books, &payment);
			assert_eq!(used.counted_twice, [], "{case}: Use settles it");
		}
		books.session.perform(Command::PayBill { payment }).unwrap();
		assert_eq!(books.balance(), -owed, "{case}");
	}
}

/// One step adds the account and turns its interest on, and one undoes both.
#[test]
fn a_savings_account_can_be_added_with_its_rate() {
	let mut books = Books::with(NewAccountKind::Checking, 0);
	let add = |kind: NewAccountKind| {
		books.session.perform(Command::CreateAccount {
			account: NewAccount {
				name: "Nest egg".to_owned(),
				kind,
				starting_balance: 1_000_000,
				loan: None,
				savings_rate: Some(apy(4_400_000)),
			},
		})
	};
	books.session.set_today(books.today.clone()).unwrap();
	assert!(add(NewAccountKind::CreditCard).is_err());
	let count = books.session.accounts().unwrap().accounts.len();
	let change = add(NewAccountKind::Savings).unwrap();
	let made = change
		.entities
		.iter()
		.find(|entity| entity.kind == EntityKind::Account);
	books.account = made.unwrap().id.clone().unwrap();
	let shows = books.shows();
	assert!(shows.is_on);
	assert_eq!(shows.rate.unwrap().rate_e8, 4_400_000);
	assert_eq!(books.on("2027-02-01"), None, "it asks first");
	let ends: Vec<_> = books
		.shows()
		.waiting
		.into_iter()
		.map(|entry| entry.end)
		.collect();
	assert_eq!(ends, ["2026-12-31", "2027-01-31"]);
	books.session.undo().unwrap();
	assert_eq!(books.session.accounts().unwrap().accounts.len(), count);
}

/// The bank's line for a month nobody added yet comes with our figure for it.
#[test]
fn an_imported_interest_line_shows_what_we_work_out() {
	let mut books = bank(InterestPosting::AskMe);
	books.on("2027-02-03");
	let line =
		"<STMTTRN><TRNTYPE>INT<DTPOSTED>20270131<TRNAMT>36.71<FITID>1<NAME>INTEREST PAID</STMTTRN>";
	let file = format!(
		"OFXHEADER:100\nDATA:OFXSGML\nVERSION:102\nSECURITY:NONE\nENCODING:USASCII\nCHARSET:1252\nCOMPRESSION:NONE\nOLDFILEUID:NONE\nNEWFILEUID:NONE\n\n<OFX><BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>USD<BANKACCTFROM><BANKID>1<ACCTID>2<ACCTTYPE>SAVINGS</BANKACCTFROM><BANKTRANLIST>\n{line}\n</BANKTRANLIST></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>\n"
	);
	let found = |books: &Books| {
		let request = ImportRequest {
			file: file.clone().into_bytes(),
			file_name: "bank.ofx".to_owned(),
			account_id: books.account.clone(),
			statement: 0,
			date_order: None,
			today: books.today.clone(),
		};
		let preview = block_on(books.session.import_preview(request, CancelToken::new())).unwrap();
		match preview.rows[0].status.clone() {
			ImportRowStatus::Interest { interest } => (interest.figure, interest.estimate),
			other => panic!("{other:?}"),
		}
	};
	assert_eq!(found(&books), (ImportInterestFigure::Missing, Some(3_664)));
	books.tell(InterestCommand::Add {
		account_id: books.account.clone(),
		end: "2027-01-31".to_owned(),
		unpaid_id: None,
	});
	assert_eq!(found(&books), (ImportInterestFigure::Estimate, None));
}

/// A checking account, and envelopes for a loan payment's principal and its
/// interest.
fn pays_loans(books: &Books, month: u32) -> (String, String, String) {
	let checking = books.new_account("Payments", NewAccountKind::Checking, 100_000);
	let envelope = |command: Command| {
		let made = books.session.perform(command).unwrap().entities;
		let mut made = made.into_iter();
		let made = made.find(|entity| entity.kind == EntityKind::Category);
		made.unwrap().id.unwrap()
	};
	let shown = books
		.session
		.budget_month(Month { year: 2027, month }, books.today.clone());
	let mut groups = shown.unwrap().groups.into_iter();
	let interest = envelope(Command::CreateCategory {
		group_id: groups.find(|group| !group.is_income).unwrap().id,
		name: "Loan Interest".to_owned(),
	});
	let principal = envelope(Command::CreateKindCategory {
		kind: CategoryKind::DebtPrincipal,
		name: "Loan Principal".to_owned(),
		unhide_group: false,
	});
	(checking, principal, interest)
}

/// INT-4.1a: a payment after a stretch with interest the stretch already added
/// says how much, and that part can go to principal in the same step.
#[test]
fn interest_paid_for_a_stretchs_days_goes_to_principal() {
	let mut books = student_loan();
	books.on("2027-03-15");
	let (checking, principal, interest) = pays_loans(&books, 3);
	let stretch = |until: &str| LoanStretch {
		from: "2027-01-01".to_owned(),
		until: Some(until.to_owned()),
		charged_from: None,
		reason: LoanStretchReason::NotPaying,
		added: 0,
	};
	let set = |until: &str, to_principal: Option<InterestToPrincipal>| {
		books.tell(InterestCommand::SetStretch {
			account_id: books.account.clone(),
			old: Some("2027-01-01".to_owned()),
			stretch: Some(stretch(until)),
			to_principal,
		});
	};
	set("2027-01-31", None);
	books
		.session
		.perform(Command::RecordLoanPayment {
			payment: LoanPaymentDraft {
				id: None,
				from_account_id: checking,
				loan_account_id: books.account.clone(),
				date: "2027-03-10".to_owned(),
				total: 20_000,
				interest: 9_000,
				escrow: 0,
				fees: 0,
				principal_category_id: principal,
				interest_category_id: Some(interest),
				escrow_category_id: None,
				fees_category_id: None,
				notes: None,
				cleared: false,
				fund_principal: false,
				sides: Vec::new(),
			},
		})
		.unwrap();
	let overlap = || {
		let overlap = books.session.loan_stretch_overlap(
			books.account.clone(),
			Some("2027-01-01".to_owned()),
			Some(stretch("2027-02-28")),
			books.today.clone(),
		);
		overlap.unwrap()
	};
	let twice = overlap().unwrap();
	// 9 days on 1200000 at 6.8%, over 365.25.
	assert_eq!((twice.interest, twice.built), (9_000, 2_011));
	assert_eq!(twice.counted_twice, 6_989);
	set(
		"2027-02-28",
		Some(InterestToPrincipal {
			transaction_id: twice.transaction_id.unwrap(),
			amount: twice.counted_twice,
		}),
	);
	assert_eq!(overlap(), None);
}

/// ST-9.10: a loan paid past zero says by how much, as of today.
#[test]
fn an_overpaid_loan_says_by_how_much() {
	let mut books = Books::with(NewAccountKind::Loan, 100_000);
	books.on("2027-03-15");
	let figures = |books: &Books| {
		let loan = books.shows().loan.unwrap();
		(loan.owed, loan.overpaid, loan.with_interest)
	};
	assert_eq!(figures(&books), (100_000, None, None));
	books.deposit(&books.account, "2027-03-16", 105_000);
	assert_eq!(figures(&books), (100_000, None, None), "it is tomorrow's");
	books.on("2027-03-16");
	assert_eq!(figures(&books), (0, Some(5_000), None));
	books.deposit(&books.account, "2027-03-16", -5_000);
	assert_eq!(figures(&books), (0, None, None));
}

#[test]
fn a_quiet_loan_is_asked_about_and_its_rate_is_checked() {
	let mut books = Books::with(NewAccountKind::Loan, 2_000_000);
	let form = books
		.session
		.loan_details(books.account.clone(), books.today.clone())
		.unwrap();
	books.tell(InterestCommand::SaveLoanDetails {
		account_id: books.account.clone(),
		details: LoanDetails {
			rate_e8: Some(7_250_000),
			check_months: Some(3),
			..form.details
		},
	});
	books.on("2027-03-30");
	assert_eq!(books.shows().loan.unwrap().question, None);
	books.on("2027-03-31");
	let overview = books
		.session
		.interest_overview(books.today.clone())
		.unwrap();
	assert_eq!(overview.waiting, 0);
	let row = &overview.accounts[0];
	assert_eq!(
		row.question,
		Some(LoanQuestion::StillPaying { last_paid: None })
	);
	assert_eq!(row.rate_check.as_ref().unwrap().rate_e8, Some(7_250_000));

	books.tell(InterestCommand::StillPaying {
		account_id: books.account.clone(),
	});
	let answer = |answer| {
		books
			.session
			.perform(Command::UpdateAssetValues {
				values: Vec::new(),
				today: books.today.clone(),
				rates: vec![AccountRateAnswer {
					account_id: books.account.clone(),
					answer,
				}],
			})
			.unwrap();
		assert_eq!(books.undo_name(), "Check Rates");
	};
	answer(LoanRateAnswer::Still);
	let quiet = books
		.session
		.interest_overview(books.today.clone())
		.unwrap();
	assert!(quiet.accounts.is_empty(), "{quiet:?}");
	answer(LoanRateAnswer::New { rate_e8: 6_990_000 });
	assert_eq!(books.shows().rate.unwrap().rate_e8, 6_990_000);
	answer(LoanRateAnswer::NeverAsk);
	books.on("2028-03-31");
	let later = books
		.session
		.interest_overview(books.today.clone())
		.unwrap();
	assert!(
		later.accounts.iter().all(|row| row.rate_check.is_none()),
		"{later:?}"
	);
}

#[test]
fn a_rate_nobody_knows_is_found_from_two_balances() {
	let mut books = Books::with(NewAccountKind::Investment, 1_000_000);
	assert!(
		books
			.session
			.can_find_interest_rate(books.account.clone(), books.today.clone())
			.unwrap()
	);
	let ask_on = books
		.session
		.interest_ask_date(
			books.account.clone(),
			books.today.clone(),
			books.today.clone(),
		)
		.unwrap();
	books.tell(InterestCommand::StartFinding {
		account_id: books.account.clone(),
		balance: InterestBalance {
			balance: 1_000_000,
			on: "2026-12-31".to_owned(),
		},
		ask_on: ask_on.clone(),
	});
	let finding = books.shows().finding.unwrap();
	assert_eq!((finding.ask_on, finding.is_due), (ask_on, false));

	books.on("2027-02-01");
	let overview = books
		.session
		.interest_overview(books.today.clone())
		.unwrap();
	let due = overview.accounts[0].balance_due.as_ref().unwrap();
	assert_eq!(due.balance, 1_000_000);
	assert_eq!(overview.waiting, 0);
	let found = books
		.session
		.find_interest_rate(
			books.account.clone(),
			InterestReading {
				balance: InterestBalance {
					balance: 1_003_664,
					on: "2027-02-01".to_owned(),
				},
				interest: None,
			},
			books.today.clone(),
		)
		.unwrap();
	let InterestAnswer::Rate { interest, rate } = found else {
		panic!("{found:?}");
	};
	assert_eq!(
		(interest, rate.rate_e8, rate.is_high),
		(3_664, 4_400_000, false)
	);
	assert!(books.shows().rate.is_none(), "nothing is saved yet");
	books.tell(InterestCommand::UseFoundRate {
		account_id: books.account.clone(),
		rate,
	});
	assert_eq!(books.undo_name(), "Turn On Interest");
	let shows = books.shows();
	assert!(shows.is_on && shows.finding.is_none());
	assert_eq!(shows.rate.unwrap().basis, InterestBasis::Apy);
}

#[test]
fn rates_are_read_and_written_as_the_budget_writes_numbers() {
	let read = |text: &str| read_interest_rate(text.to_owned());
	assert_eq!(
		read("4.625%"),
		InterestRateText::Rate { rate_e8: 4_625_000 }
	);
	assert_eq!(read("4,4"), InterestRateText::Rate { rate_e8: 4_400_000 });
	assert_eq!(read("101"), InterestRateText::OutOfRange);
	assert_eq!(read("4.123456"), InterestRateText::TooManyDecimals);
	assert_eq!(read("about 4"), InterestRateText::NotANumber);
	let loan = |text: &str| read_loan_rate(text.to_owned());
	assert_eq!(
		loan("400"),
		InterestRateText::Rate {
			rate_e8: 400_000_000
		}
	);
	assert_eq!(loan("1000.01"), InterestRateText::OutOfRange);
	assert!(!loan_rate_needs_confirming(100_000_000));
	assert!(loan_rate_needs_confirming(100_000_010));
	assert_eq!(interest_rate_text(4_400_000, NumberStyle::CommaDot), "4.40");
	assert_eq!(
		interest_rate_text(4_625_000, NumberStyle::DotComma),
		"4,625"
	);
	let monthly = InterestArrives::EveryMonth;
	let of = |rate, compounds| interest_rate_apy(rate, compounds, monthly).unwrap();
	assert_eq!(of(4_306_203, InterestCompounds::EveryDay), 4_400_000);
	assert_eq!(of(4_313_684, InterestCompounds::WhenPaid), 4_400_000);
}

fn listed<'a>(snapshot: &'a Value, id: &str) -> &'a Value {
	let accounts = snapshot["accounts"].as_array().unwrap();
	accounts.iter().find(|account| account["id"] == id).unwrap()
}

fn says(snapshot: &Value, start: &str) -> bool {
	let lines = snapshot["conventions"].as_array().unwrap();
	lines
		.iter()
		.any(|line| line.as_str().unwrap().starts_with(start))
}

const RATE_LINE: &str = "An account with interest shows its rate";
const ESTIMATE_LINE: &str = "A row or line with estimate true";

/// docs/finance/snapshot.md SNAP-1.3's example, a savings account's half.
#[test]
fn an_ai_reads_savings_interest_as_an_estimate_beside_the_balance() {
	let mut books = bank(InterestPosting::AskMe);
	books.on("2027-02-01");
	books.tell(InterestCommand::AddAll { account_id: None });
	books.on("2027-03-15");
	let (exact, markdown) = books.snapshot(AiSnapshotAmounts::Exact);
	let account = listed(&exact, &books.account);
	assert_eq!(account["balance"], "10036.64");
	assert_eq!(
		account["interest"],
		json!({
			"basis": "apy",
			"estimatedOn": "2027-03-15",
			"posting": "ask",
			"rate": "4.40",
			"waitingEstimates": [{ "amountEstimate": "33.21", "date": "2027-02-28" }],
		})
	);
	assert!(says(&exact, RATE_LINE) && says(&exact, ESTIMATE_LINE));
	let rows = exact["transactions"]["rows"].as_array().unwrap();
	let estimates: Vec<_> = rows
		.iter()
		.filter(|row| row.get("estimate").is_some())
		.collect();
	assert_eq!(estimates.len(), 1);
	assert_eq!(estimates[0]["estimate"], true);
	assert_eq!(estimates[0]["adjustment"], "offbudget_interest");
	assert!(markdown.contains("### Interest\n"));
	assert!(markdown.contains("33.21") && markdown.contains("estimate"));

	let (rounded, _) = books.snapshot(AiSnapshotAmounts::RoundTo10);
	let interest = &listed(&rounded, &books.account)["interest"];
	assert_eq!(interest["waitingEstimates"][0]["amountEstimate"], "30");
	assert_eq!(interest["rate"], "4.40");
	let (percent, markdown) = books.snapshot(AiSnapshotAmounts::Percent);
	let interest = &listed(&percent, &books.account)["interest"];
	assert_eq!(
		interest["waitingEstimates"],
		json!([{ "date": "2027-02-28" }])
	);
	assert!(!markdown.contains("33.21"));
}

/// The student loan's half, with N-5's sum in the months it was added.
#[test]
fn an_ai_reads_interest_added_to_a_loan_as_an_expense_with_no_cash() {
	let mut books = student_loan();
	books.on("2027-03-15");
	let (exact, markdown) = books.snapshot(AiSnapshotAmounts::Exact);
	let account = listed(&exact, &books.account);
	assert_eq!(account["balance"], "-12131.81");
	assert_eq!(
		account["interest"],
		json!({
			"basis": "apr",
			"estimatedOn": "2027-03-15",
			"paying": false,
			"rate": "6.80",
			"unpaidEstimate": "31.28",
		})
	);
	let months = exact["netProfit"].as_array().unwrap();
	let of = |month: &str| months.iter().find(|row| row["month"] == month).unwrap();
	assert_eq!(of("2027-01")["interestAdded"], "69.26");
	assert_eq!(of("2027-01")["expenses"], "69.26");
	assert_eq!(of("2027-01")["netCashFlow"], "0.00");
	assert!(of("2027-03").get("interestAdded").is_none());
	assert!(markdown.contains("Interest added to loans (in Expenses, no money moved)"));
	let rows = exact["transactions"]["rows"].as_array().unwrap();
	let added = rows.iter().find(|row| row["date"] == "2027-01-31").unwrap();
	assert_eq!(added["kind"], "expense");
	assert_eq!(added["flags"], json!(["no_cash"]));

	let (percent, _) = books.snapshot(AiSnapshotAmounts::Percent);
	let interest = &listed(&percent, &books.account)["interest"];
	assert!(interest.get("unpaidEstimate").is_none());
	assert_eq!(interest["rate"], "6.80");
}

#[test]
fn a_budget_that_tracks_no_interest_says_nothing_about_it() {
	let books = Books::with(NewAccountKind::Investment, 1_000_000);
	books.deposit(&books.account, "2026-12-31", 5_000);
	let (exact, markdown) = books.snapshot(AiSnapshotAmounts::Exact);
	assert!(!says(&exact, RATE_LINE) && !says(&exact, ESTIMATE_LINE));
	for word in ["\"interest\"", "estimate", "interestAdded"] {
		assert!(!exact["accounts"].to_string().contains(word), "{word}");
		assert!(!exact["netProfit"].to_string().contains(word), "{word}");
	}
	assert!(!markdown.contains("### Interest"));
	let overview = books
		.session
		.interest_overview(books.today.clone())
		.unwrap();
	assert!(overview.accounts.is_empty());
	assert_eq!(books.session.lost_loan_interest().unwrap(), 0);
}

/// INT-11.1, the example: 1200000 at 6.8% nobody pays from November 1, with
/// 2000 of principal paid on December 16.
struct TypedUnpaid {
	books: Books,
	payment: LoanPaymentDraft,
}

impl TypedUnpaid {
	fn new() -> Self {
		let mut books = Books::with(NewAccountKind::Loan, 1);
		let (checking, principal, interest) = pays_loans(&books, 1);
		books.today = "2026-11-01".to_owned();
		books.account = books.new_account("Car", NewAccountKind::AutoLoan, 1_200_000);
		let form = books.details();
		books.tell(InterestCommand::SaveLoanDetails {
			account_id: books.account.clone(),
			details: LoanDetails {
				rate_e8: Some(6_800_000),
				method: LoanInterestMethod::Daily,
				paying: LoanPaying::No {
					since: "2026-11-01".to_owned(),
					is_building: true,
					starts_again: None,
					charged_on_added: LoanChargedOnAdded::NotYet,
				},
				..form.details
			},
		});
		books.on("2026-12-16");
		let mut payment = LoanPaymentDraft {
			id: None,
			from_account_id: checking,
			loan_account_id: books.account.clone(),
			date: "2026-12-16".to_owned(),
			total: 2_000,
			interest: 0,
			escrow: 0,
			fees: 0,
			principal_category_id: principal,
			interest_category_id: Some(interest),
			escrow_category_id: None,
			fees_category_id: None,
			notes: None,
			cleared: false,
			fund_principal: false,
			sides: Vec::new(),
		};
		let recorded = Command::RecordLoanPayment {
			payment: payment.clone(),
		};
		books.session.perform(recorded).unwrap();
		books.on("2027-01-05");
		let paid = books.rows().into_iter().find(|row| row.amount == 2_000);
		let paid = paid.unwrap();
		payment.id = paid.counterpart_parent_id.or(paid.counterpart_id);
		TypedUnpaid { books, payment }
	}

	fn typing(&self, unpaid: i64) -> LoanDetails {
		LoanDetails {
			unpaid: Some(unpaid),
			..self.books.details().details
		}
	}

	fn preview(&self, unpaid: i64) -> LoanDetailsPreview {
		let (account, today) = (self.books.account.clone(), self.books.today.clone());
		let preview = self
			.books
			.session
			.loan_details_preview(account, self.typing(unpaid), today);
		preview.unwrap()
	}

	fn save(&self, unpaid: i64) -> Option<veritas_ffi::InterestAdded> {
		self.books.adds(InterestCommand::SaveLoanDetails {
			account_id: self.books.account.clone(),
			details: self.typing(unpaid),
		})
	}
}

impl Books {
	fn details(&self) -> veritas_ffi::LoanDetailsForm {
		let details = self
			.session
			.loan_details(self.account.clone(), self.today.clone());
		details.unwrap()
	}

	fn rows(&self) -> Vec<veritas_ffi::RegisterRow> {
		let scope = RegisterScope::Account {
			account_id: self.account.clone(),
		};
		let sort = RegisterSort {
			key: RegisterSortKey::Date,
			ascending: true,
		};
		let page = self
			.session
			.register(scope, RegisterFilter::default(), sort, 0, 100);
		page.unwrap().rows
	}
}

/// The rest of a figure typed as unpaid is an entry of its own, which says so
/// everywhere it is added, and is compared only while it is typed.
#[test]
fn typed_unpaid_interest_is_added_as_an_entry_of_its_own() {
	let typed = TypedUnpaid::new();
	let books = &typed.books;
	let opened = books.details();
	assert_eq!(opened.details.unpaid, Some(8_060));
	assert_eq!(opened.in_balance.about.as_deref(), Some("2026-12-16"));
	let compared = |has: &veritas_ffi::LoanUnpaidInBalance| (has.more, has.short.is_some());
	assert_eq!(compared(&opened.in_balance), (None, false));
	assert_eq!(
		compared(&typed.preview(8_000).in_balance),
		(Some(60), false)
	);
	let back = typed.preview(8_060);
	assert_eq!(
		(compared(&back.in_balance), back.adds),
		((None, false), None)
	);

	let before = books.balance();
	let adds = typed.preview(9_000).adds.unwrap();
	assert_eq!((adds.first.as_str(), adds.total), ("2026-12-16", 940));
	let added = typed.save(9_000).unwrap();
	assert_eq!((added.entries, added.months, added.month), (1, 0, None));
	assert_eq!(added.unpaid_on, ["2026-12-16"]);
	assert_eq!(books.balance(), before - 940);
	let now = books.details();
	assert_eq!(now.details.unpaid, Some(9_000));
	assert_eq!(compared(&now.in_balance), (None, false));
	let row = books.rows().into_iter().find(|row| row.amount == -940);
	let row = row.unwrap();
	assert!(row.is_interest);
	assert_eq!(
		row.notes.as_deref(),
		Some("Unpaid interest to match Loan details")
	);
}

/// The caption says what the register's entries hold now, whatever is typed and
/// whatever waits.
#[test]
fn what_is_in_the_balance_is_only_what_the_register_has() {
	let typed = TypedUnpaid::new();
	let books = &typed.books;
	assert_eq!(books.details().in_balance.interest, 8_060);
	for unpaid in [0, 8_000, 9_000, 9_500, 20_000] {
		assert_eq!(typed.preview(unpaid).in_balance.interest, 8_060, "{unpaid}");
	}
	typed.save(9_000).unwrap();
	assert_eq!(books.details().in_balance.interest, 9_000);
	assert_eq!(typed.preview(9_500).in_balance.interest, 9_000);

	let mut waits = Books::with(NewAccountKind::Loan, 1);
	waits.today = "2026-12-31".to_owned();
	waits.account = waits.new_account("Car", NewAccountKind::AutoLoan, 1_200_000);
	let reconcile = Command::FinishReconcile {
		account_id: waits.account.clone(),
		statement_balance: waits.balance(),
	};
	waits.session.perform(reconcile).unwrap();
	let details = |unpaid: i64| LoanDetails {
		rate_e8: Some(6_800_000),
		method: LoanInterestMethod::Daily,
		last_payment: Some("2026-12-16".to_owned()),
		unpaid: Some(unpaid),
		paying: LoanPaying::No {
			since: "2026-12-16".to_owned(),
			is_building: true,
			starts_again: None,
			charged_on_added: LoanChargedOnAdded::NotYet,
		},
		..waits.details().details
	};
	waits.tell(InterestCommand::SaveLoanDetails {
		account_id: waits.account.clone(),
		details: details(9_000),
	});
	assert_eq!(waits.shows().waiting[0].amount, 9_000);
	assert!(waits.rows().iter().all(|row| !row.is_interest));
	assert_eq!(waits.details().details.unpaid, Some(9_000));
	assert_eq!(waits.details().in_balance.interest, 0);
	let preview = waits.session.loan_details_preview(
		waits.account.clone(),
		details(9_500),
		waits.today.clone(),
	);
	assert_eq!(preview.unwrap().in_balance.interest, 0);
}

/// A payment moved takes its figure along. The entry's date follows at once,
/// and its amount is offered under its own id.
#[test]
fn typed_unpaid_interest_follows_its_payment() {
	let typed = TypedUnpaid::new();
	typed.save(9_000);
	let books = &typed.books;
	let moved = books.session.perform(Command::RecordLoanPayment {
		payment: LoanPaymentDraft {
			date: "2026-12-18".to_owned(),
			..typed.payment.clone()
		},
	});
	assert_eq!(
		moved.unwrap().unpaid_moved_to.as_deref(),
		Some("2026-12-18")
	);
	let mut revised = books.shows().revised;
	let offer = revised.remove(0);
	assert_eq!(revised, []);
	assert_eq!(
		(offer.end.as_str(), offer.recorded, offer.now),
		("2026-12-18", 940, 492)
	);
	let use_new = |unpaid_id: Option<String>| InterestCommand::UseNew {
		account_id: books.account.clone(),
		end: offer.end.clone(),
		unpaid_id,
	};
	assert!(offer.unpaid_id.is_some());
	assert!(books.try_tell(use_new(None)).is_err());
	assert!(books.try_tell(use_new(Some("another".to_owned()))).is_err());
	books.tell(use_new(offer.unpaid_id.clone()));
	assert_eq!(books.shows().revised, []);
	assert_eq!(books.details().details.unpaid, Some(9_000));
}

/// An entry for days already reconciled waits, and is answered by its id.
#[test]
fn typed_unpaid_interest_from_reconciled_days_waits() {
	let typed = TypedUnpaid::new();
	let books = &typed.books;
	let rows = books.rows().into_iter().map(|row| row.id);
	let cleared = Command::SetCleared {
		transaction_ids: rows.collect(),
		cleared: true,
	};
	books.session.perform(cleared).unwrap();
	let finished = Command::FinishReconcile {
		account_id: books.account.clone(),
		statement_balance: books.balance(),
	};
	books.session.perform(finished).unwrap();
	assert_eq!(typed.save(9_000), None);
	let mut waiting = books.shows().waiting;
	let entry = waiting.remove(0);
	assert_eq!(waiting, []);
	assert_eq!(
		(entry.start.as_str(), entry.end.as_str()),
		("2026-12-16", "2026-12-16")
	);
	assert_eq!(
		(entry.amount, entry.rates.len(), entry.no_rate),
		(940, 0, None)
	);
	assert!(entry.reconciled_past.is_some());

	let add = |end: &str, unpaid_id: Option<String>| InterestCommand::Add {
		account_id: books.account.clone(),
		end: end.to_owned(),
		unpaid_id,
	};
	let id = entry.unpaid_id.clone();
	assert!(id.is_some());
	assert!(books.try_tell(add("2026-12-16", None)).is_err());
	assert!(books.try_tell(add("2026-12-17", id.clone())).is_err());
	let before = books.balance();
	books.tell(add("2026-12-16", id));
	assert_eq!(
		(books.balance(), books.shows().waiting),
		(before - 940, vec![])
	);
}
