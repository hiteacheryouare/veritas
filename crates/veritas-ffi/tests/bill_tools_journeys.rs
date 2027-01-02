#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

//! The bill tools through the exported API (docs/finance/loans.md LN-2, LN-3,
//! LN-5, LN-16 and LN-17).

use std::future::Future;
use std::path::{Path, PathBuf};
use std::pin::pin;
use std::sync::Arc;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::task::{Context, Poll, Wake, Waker};
use std::thread::Thread;

use veritas_ffi::{
	BillAmount, BillCard, BillDate, BillDraft, BillEnvelopes, BillExtras, BillFigure, BillFiling,
	BillFrequency, BillHappens, BillLine, BillLineChange, BillParties, BillParty, BillPayment,
	BillRepeat, BillRepeatEnd, BillRest, BillStatus, BillWait, BillsOverview, CalendarState,
	CancelToken, CategoryKind, Change, Command, EntityKind, EnvelopeChange, FfiError, ImportChoice,
	ImportRequest, ImportRowAction, KindTarget, LoanPaymentPart, MoneyPurpose, Month, NewAccount,
	NewAccountKind, Session, TowardBill, TransactionDraft, change_bill_line, switch_bill,
};

const TODAY: &str = "2026-12-01";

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

struct Book {
	folder: PathBuf,
	session: Arc<Session>,
	checking: String,
}

impl Drop for Book {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.folder);
	}
}

fn created(change: &Change, kind: EntityKind) -> String {
	let mut made = change.entities.iter().filter(|e| e.kind == kind);
	made.find_map(|e| e.id.clone()).unwrap()
}

impl Book {
	fn new() -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let folder = Path::new(env!("CARGO_TARGET_TMPDIR")).join(format!(
			"ffi-bill-tools-{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, Ordering::Relaxed)
		));
		let _ = std::fs::remove_dir_all(&folder);
		std::fs::create_dir_all(&folder).unwrap();
		let zip = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures/synthetic/small.zip");
		let session = block_on(Session::import_actual_zip(
			zip.display().to_string(),
			folder.join("budget").display().to_string(),
			TODAY.to_owned(),
			CancelToken::new(),
		))
		.unwrap();
		let mut book = Book {
			folder,
			session,
			checking: String::new(),
		};
		book.checking = book.account("Joint checking", NewAccountKind::Checking, 900_000);
		book
	}

	fn act(&self, command: Command) -> Change {
		self.session.perform(command).unwrap()
	}

	fn account(&self, name: &str, kind: NewAccountKind, starting_balance: i64) -> String {
		let change = self.act(Command::CreateAccount {
			account: NewAccount {
				name: name.to_owned(),
				kind,
				starting_balance,
				loan: None,
				savings_rate: None,
			},
		});
		created(&change, EntityKind::Account)
	}

	fn transfer_payee(&self, account: &str) -> String {
		let mut payees = self.session.payees().unwrap().into_iter();
		payees
			.find(|payee| payee.transfer_account_id.as_deref() == Some(account))
			.unwrap()
			.id
	}

	fn draft(&self, name: &str, amount: i64) -> BillDraft {
		BillDraft {
			name: Some(name.to_owned()),
			payee_id: None,
			account_id: Some(self.checking.clone()),
			amount: BillAmount::Exact { amount },
			date: BillDate::Repeat {
				repeat: BillRepeat {
					start: TODAY.to_owned(),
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
		}
	}

	fn bill(&self, draft: BillDraft) -> String {
		let change = self.act(Command::CreateBill {
			bill_id: None,
			bill: draft,
		});
		created(&change, EntityKind::Schedule)
	}

	fn page(&self, today: &str) -> BillsOverview {
		self.session.bills_overview(today.to_owned()).unwrap()
	}

	fn card(&self, bill: &str, today: &str) -> BillCard {
		let page = self.page(today);
		let mut cards = page.needs_you.into_iter().chain(page.coming_up);
		cards.find(|card| card.bill_id == bill).unwrap()
	}
}

fn one(amount: i64) -> BillFigure {
	BillFigure {
		low: amount,
		high: amount,
		..BillFigure::default()
	}
}

fn paying(card: &BillCard, amount: i64) -> BillPayment {
	BillPayment {
		bill_id: card.bill_id.clone(),
		occurrence: card.date.clone(),
		showed: card.date_left,
		amount,
		date: TODAY.to_owned(),
		rest: BillRest::StillDue,
		lines: None,
		sides: Vec::new(),
		budget_principal: false,
	}
}

// LN-5.1, LN-5.2, LN-5.4 and LN-5.6.
#[test]
fn a_part_payment_shows_what_is_left_and_the_same_click_twice_pays_it_once() {
	let book = Book::new();
	let rent = book.bill(book.draft("Rent", -150_000));
	let card = book.card(&rent, TODAY);
	assert_eq!(
		(card.date_left, card.part_paid, card.divides),
		(Some(one(150_000)), None, false)
	);

	let part = paying(&card, -90_000);
	let shown = book
		.session
		.bill_payment_preview(part.clone(), TODAY.to_owned())
		.unwrap();
	assert_eq!((shown.pays[0].amount, shown.short), (90_000, Some(60_000)));
	assert!(shown.lines.is_empty() && shown.asks.is_empty() && shown.problem.is_none());

	book.act(Command::PayBill {
		payment: part.clone(),
	});
	let again = book.session.perform(Command::PayBill { payment: part });
	assert!(matches!(again, Err(FfiError::Invalid { .. })), "{again:?}");

	for today in [TODAY, "2026-12-20"] {
		let card = book.card(&rent, today);
		let paid = card.part_paid.unwrap();
		assert_eq!((paid.paid, paid.amount), (90_000, one(150_000)));
		assert_eq!((card.amount, card.status), (one(60_000), BillStatus::Due));
		assert!(card.can_skip);
		let page = book.page(today);
		assert!(page.needs_you.iter().any(|card| card.bill_id == rent));
		assert_eq!(page.paid_cards[0].still_due, Some(one(60_000)));
	}
	let month = Month {
		year: 2026,
		month: 12,
	};
	let calendar = book
		.session
		.bills_calendar(month, "2026-12-20".to_owned())
		.unwrap();
	let states: Vec<_> = calendar.days[0]
		.entries
		.iter()
		.map(|entry| (entry.state, entry.part_paid))
		.collect();
	assert_eq!(
		states,
		[
			(CalendarState::Due, book.card(&rent, "2026-12-20").part_paid),
			(CalendarState::Paid, None)
		]
	);
	assert!(states[0].1.is_some());

	let post = book.session.perform(Command::PostBillNow {
		bill_id: rent.clone(),
		occurrence: TODAY.to_owned(),
		showed: Some(one(150_000)),
		dated_today: true,
	});
	assert!(matches!(post, Err(FfiError::Invalid { .. })));

	book.act(Command::SkipBill {
		bill_id: rent.clone(),
		occurrence: Some(TODAY.to_owned()),
	});
	assert_eq!(
		book.session.state().unwrap().undo_name.as_deref(),
		Some("Skip the Rest")
	);
	let card = book.card(&rent, TODAY);
	assert_eq!(
		(card.date.as_str(), card.part_paid),
		("2027-01-01", None),
		"the rest is let go and January is next"
	);
	let stale = book.session.perform(Command::SkipBill {
		bill_id: rent,
		occurrence: Some(TODAY.to_owned()),
	});
	assert!(matches!(stale, Err(FfiError::Invalid { .. })));
}

// LN-5.9.
#[test]
fn one_coming_date_takes_its_own_amount_and_gives_it_back() {
	let book = Book::new();
	let rent = book.bill(book.draft("Rent", -150_000));
	let set = |amount| Command::SetBillDateAmount {
		bill_id: rent.clone(),
		date: TODAY.to_owned(),
		amount,
	};
	book.act(set(Some(120_000)));
	let card = book.card(&rent, TODAY);
	assert_eq!(
		(card.amount, card.usual, card.posts_amount),
		(one(120_000), Some(one(150_000)), Some(-120_000))
	);
	book.act(set(None));
	let card = book.card(&rent, TODAY);
	assert_eq!((card.amount, card.usual), (one(150_000), None));
}

// LN-5.4.
#[test]
fn several_missed_dates_open_on_their_total_and_name_what_an_amount_pays() {
	let book = Book::new();
	let rent = book.bill(book.draft("Rent", -150_000));
	let today = "2027-02-03";
	let card = book.card(&rent, today);
	assert_eq!(
		(card.missed_count, card.posts_amount, card.date_left),
		(3, Some(-450_000), Some(one(150_000)))
	);
	let shown = book
		.session
		.bill_payment_preview(
			BillPayment {
				date: today.to_owned(),
				..paying(&card, -300_000)
			},
			today.to_owned(),
		)
		.unwrap();
	let dates: Vec<_> = shown.pays.iter().map(|paid| paid.date.as_str()).collect();
	assert_eq!(dates, ["2026-12-01", "2027-01-01"]);
	assert_eq!(shown.short, None);
}

// LN-16.
#[test]
fn a_bills_lines_save_load_and_follow_the_amount_paid() {
	let book = Book::new();
	let line = |amount, notes: &str| BillLine {
		amount,
		payee_id: None,
		category_id: None,
		notes: Some(notes.to_owned()),
	};
	let lines = vec![line(Some(6_000), "phone"), line(None, "internet")];
	let bill = book.bill(BillDraft {
		lines: Some(lines.clone()),
		..book.draft("Phone and internet", -14_000)
	});
	let saved = || {
		let bills = book.session.bills(TODAY.to_owned()).unwrap();
		bills.into_iter().find(|found| found.id == bill).unwrap()
	};
	let summary = saved();
	let draft = summary.draft.clone().unwrap();
	assert_eq!(draft.lines, Some(lines.clone()));
	assert!(!summary.custom_rule && summary.custom_parts.is_empty());
	let extras = summary.extras.unwrap();
	assert!(
		extras.actions.is_empty(),
		"the lines aren't also extra actions"
	);

	book.act(Command::EditBill {
		bill_id: bill.clone(),
		bill: BillDraft {
			lines: None,
			extras: Some(BillExtras { ..extras }),
			..draft.clone()
		},
	});
	assert_eq!(
		saved().draft.unwrap().lines,
		Some(lines),
		"saving extras keeps the lines"
	);

	let card = book.card(&bill, TODAY);
	assert!(card.divides);
	let shown = book
		.session
		.bill_payment_preview(paying(&card, -15_000), TODAY.to_owned())
		.unwrap();
	let amounts = |lines: &[veritas_ffi::BillPaymentLine]| {
		lines.iter().map(|line| line.amount).collect::<Vec<_>>()
	};
	assert_eq!(amounts(&shown.lines), [-6_000, -9_000]);
	assert_eq!(shown.rest_line, Some(1));
	let typed = change_bill_line(
		shown.lines,
		shown.rest_line,
		-15_000,
		BillLineChange::Line {
			at: 0,
			amount: 7_000,
		},
	)
	.unwrap();
	assert_eq!(amounts(&typed), [-7_000, -8_000]);
	book.act(Command::PayBill {
		payment: BillPayment {
			lines: Some(typed),
			..paying(&card, -15_000)
		},
	});

	book.act(Command::EditBill {
		bill_id: bill.clone(),
		bill: BillDraft {
			lines: Some(Vec::new()),
			..draft
		},
	});
	assert_eq!(saved().draft.unwrap().lines, None, "an ordinary bill again");
}

// LN-2 and LN-3.
#[test]
fn a_loans_bill_asks_for_its_first_payment_and_leaves_once_it_is_paid_off() {
	let book = Book::new();
	let loan = book.account("Car loan", NewAccountKind::AutoLoan, 30_000);
	let payee = book.transfer_payee(&loan);
	let found = book
		.session
		.bill_form(
			None,
			BillDraft {
				payee_id: Some(payee.clone()),
				..book.draft("Car loan", -20_000)
			},
			TODAY.to_owned(),
		)
		.unwrap()
		.loan
		.unwrap();
	assert_eq!(
		(found.name.as_str(), found.has_payments_outside),
		("Car loan", false)
	);
	let bill = book.bill(BillDraft {
		payee_id: Some(payee),
		..book.draft("Car loan", -20_000)
	});
	let card = book.card(&bill, TODAY);
	assert!(card.divides && card.wait.is_some(), "{:?}", card.wait);
	let shown = book
		.session
		.bill_payment_preview(paying(&card, -20_000), TODAY.to_owned())
		.unwrap();
	let parts: Vec<_> = shown.lines.iter().map(|line| line.part).collect();
	assert_eq!(
		parts,
		[Some(LoanPaymentPart::Interest), None],
		"interest has a field at 0"
	);

	book.act(Command::AddTransaction {
		transaction: TransactionDraft {
			id: None,
			account_id: loan.clone(),
			date: TODAY.to_owned(),
			amount: 30_000,
			payee_id: None,
			payee_name: None,
			category_id: None,
			notes: None,
			cleared: false,
			splits: Vec::new(),
		},
	});
	let page = book.page(TODAY);
	let first = &page.coming_up[0];
	assert_eq!(
		(
			first.bill_id.as_str(),
			first.wait.clone(),
			first.paid_off_on.as_deref(),
			first.amount
		),
		(bill.as_str(), Some(BillWait::PaidOff), Some(TODAY), one(0))
	);
}

// LN-5.8.
#[test]
fn a_file_row_the_size_of_what_is_left_pays_the_bill_it_is_put_toward() {
	let book = Book::new();
	let rent = book.bill(book.draft("Rent", -150_000));
	let request = ImportRequest {
		file: b"!Type:Bank\nD12/01/2026\nT-1,500.00\nPOAK STREET HOMES\n^\n".to_vec(),
		file_name: "checking.qif".to_owned(),
		account_id: book.checking.clone(),
		statement: 0,
		date_order: None,
		today: TODAY.to_owned(),
	};
	let shown = block_on(
		book.session
			.import_preview(request.clone(), CancelToken::new()),
	)
	.unwrap();
	let offer = shown.rows[0].bill_offer.clone().unwrap();
	assert_eq!(
		(
			offer.bill_id.as_str(),
			offer.name.as_deref(),
			offer.left,
			offer.short
		),
		(rent.as_str(), Some("Rent"), 150_000, None)
	);
	book.act(Command::ImportTransactions {
		request,
		choices: vec![ImportChoice {
			row: shown.rows[0].index,
			action: ImportRowAction::Add,
			existing: None,
			toward: Some(TowardBill {
				bill_id: offer.bill_id,
				date: offer.date,
				rest: offer.rest,
				sides: Vec::new(),
			}),
		}],
		mark_cleared: true,
		confirm_currency: true,
		value: None,
	});
	assert_eq!(book.card(&rent, TODAY).date, "2027-01-01");
}

// LN-2.
#[test]
fn a_loans_bill_makes_its_principal_envelope_as_it_is_saved() {
	let book = Book::new();
	let loan = book.account("Car loan", NewAccountKind::Loan, -500_000);
	let draft = BillDraft {
		payee_id: Some(book.transfer_payee(&loan)),
		..book.draft("Car loan", -20_000)
	};
	let made = book.act(Command::SaveBillWithEnvelope {
		envelope: EnvelopeChange::CreateKind {
			kind: CategoryKind::DebtPrincipal,
			name: "Loan Principal".to_owned(),
			unhide_group: false,
		},
		bill_id: None,
		bill: draft.clone(),
	});
	let bill = created(&made, EntityKind::Schedule);
	let envelope = created(&made, EntityKind::Category);
	let stored = || {
		let bills = book.session.bills(TODAY.to_owned()).unwrap();
		let saved = bills.into_iter().find(|saved| saved.id == bill);
		saved.map(|saved| saved.category_id)
	};
	assert_eq!(stored(), Some(Some(envelope.clone())));

	book.act(Command::SaveBillWithEnvelope {
		envelope: EnvelopeChange::Existing {
			category_id: envelope.clone(),
		},
		bill_id: Some(bill.clone()),
		bill: BillDraft {
			amount: BillAmount::Exact { amount: -25_000 },
			..draft
		},
	});
	assert_eq!(stored(), Some(Some(envelope)));
	book.session.undo().unwrap();
	book.session.undo().unwrap();
	assert_eq!(
		stored(),
		None,
		"one undo takes back the bill and its envelope"
	);
	let target = book.session.kind_target(CategoryKind::DebtPrincipal);
	assert_eq!(target.unwrap(), KindTarget::None);
}

// LN-17.
#[test]
fn money_from_a_loan_asks_where_it_is_from_and_never_offers_income() {
	let book = Book::new();
	let loan = book.account("Student loan", NewAccountKind::StudentLoan, 0);
	let ask = |from: &str, to: &str| {
		book.session
			.transfer_question(from.to_owned(), to.to_owned(), None, false)
			.unwrap()
	};
	let asked = ask(&loan, &book.checking).unwrap();
	assert!(asked.incoming && !asked.income_offered);
	assert_eq!(asked.outside_name, "Student loan");
	assert_eq!(asked.answer, Some(MoneyPurpose::Debt));
	assert!(!ask(&book.checking, &loan).unwrap().incoming);
	let preview = book
		.session
		.transfer_preview(loan, book.checking.clone(), 40_000)
		.unwrap();
	assert_eq!(preview.question, Some(asked));
}

#[test]
fn joining_two_rows_can_make_the_envelope_the_money_goes_in_as_one_step() {
	let book = Book::new();
	let loan = book.account("Car loan", NewAccountKind::Loan, -500_000);
	let row = |id: &str, account: &str, amount| Command::AddTransaction {
		transaction: TransactionDraft {
			id: Some(id.to_owned()),
			account_id: account.to_owned(),
			date: TODAY.to_owned(),
			amount,
			payee_id: None,
			payee_name: None,
			category_id: None,
			notes: None,
			cleared: false,
			splits: Vec::new(),
		},
	};
	book.act(row("borrowed", &loan, -60_000));
	book.act(row("arrived", &book.checking, 60_000));
	let pair = vec!["borrowed".to_owned(), "arrived".to_owned()];
	let asked = book.session.linking_question(pair.clone()).unwrap();
	assert!(asked.is_some_and(|asked| asked.incoming && asked.borrowed));
	let envelope = || {
		let row = book.session.register_row("arrived".to_owned());
		row.unwrap().category_id
	};
	let taken = book.session.perform(Command::MakeTransfer {
		transaction_ids: pair.clone(),
		envelope: Some(EnvelopeChange::Existing {
			category_id: "nope".to_owned(),
		}),
	});
	assert!(taken.is_err());

	let made = book.act(Command::MakeTransfer {
		transaction_ids: pair.clone(),
		envelope: Some(EnvelopeChange::CreateKind {
			kind: CategoryKind::DebtPrincipal,
			name: "Loan Principal".to_owned(),
			unhide_group: false,
		}),
	});
	assert_eq!(envelope(), Some(created(&made, EntityKind::Category)));
	assert!(!book.session.can_make_transfer(pair.clone()).unwrap());

	book.session.undo().unwrap();
	assert_eq!(envelope(), None);
	assert!(book.session.can_make_transfer(pair).unwrap());
}

// BL-9 rules 1, 3, 10 and 11.
#[test]
fn a_payment_kept_on_its_loan_splits_off_the_interest_with_a_new_envelope_in_one_step() {
	let book = Book::new();
	let loan = book.account("Car loan", NewAccountKind::AutoLoan, 500_000);
	let kept = book.bill(BillDraft {
		account_id: Some(loan.clone()),
		payee_id: Some(book.transfer_payee(&book.checking)),
		..book.draft("Car loan", 20_000)
	});
	let saved = || {
		let mut bills = book.session.bills(TODAY.to_owned()).unwrap().into_iter();
		bills.find(|bill| bill.id == kept).unwrap()
	};
	let before = saved();
	let draft = before.draft.clone().unwrap();
	let form = |draft: &BillDraft| {
		book.session
			.bill_form(Some(kept.clone()), draft.clone(), TODAY.to_owned())
			.unwrap()
	};
	let opened = form(&draft);
	let account = |id: &str| {
		Some(BillParty::Account {
			account_id: id.to_owned(),
		})
	};
	assert_eq!(
		opened.parties,
		BillParties {
			happens: BillHappens::PaySomeone,
			from: account(&book.checking),
			to: account(&loan),
			splits_interest: false,
		}
	);
	assert_eq!(opened.envelopes, BillEnvelopes::Hidden);
	assert_eq!(opened.loan, None, "it's kept on the loan's side");
	assert!(opened.receives);
	assert!(!before.uses_envelope);
	let offer = opened.split.clone().unwrap();
	assert_eq!((offer.whole, offer.next, offer.asks), (20_000, None, true));

	let splitting = BillDraft {
		amount: BillAmount::Exact { amount: 20_000 },
		parties: Some(BillParties {
			splits_interest: true,
			..opened.parties
		}),
		..draft
	};
	assert!(form(&splitting).parties.splits_interest);
	let refused = book.session.perform(Command::EditBill {
		bill_id: kept.clone(),
		bill: splitting.clone(),
	});
	assert!(
		matches!(refused, Err(FfiError::Invalid { .. })),
		"{refused:?}"
	);
	assert_eq!(saved(), before);
	let made = book.act(Command::SaveBillWithEnvelope {
		envelope: EnvelopeChange::CreateKind {
			kind: CategoryKind::DebtPrincipal,
			name: "Car loan payment".to_owned(),
			unhide_group: false,
		},
		bill_id: Some(kept.clone()),
		bill: splitting,
	});
	let split = saved();
	assert_eq!(
		(split.account_id, split.scheduled_amount, split.category_id),
		(
			Some(book.checking.clone()),
			Some(-20_000),
			Some(created(&made, EntityKind::Category))
		)
	);
	assert_eq!(split.next_date, before.next_date);
	assert_eq!(
		book.session.state().unwrap().undo_name.as_deref(),
		Some("Split Off the Interest")
	);
	book.session.undo().unwrap();
	assert_eq!(saved(), before);
}

// BL-9 rule 4.
#[test]
fn an_envelope_no_side_of_a_bill_uses_is_kept_and_named_nowhere() {
	let book = Book::new();
	let savings = book.account("Rainy day", NewAccountKind::Savings, 100_000);
	let december = Month {
		year: 2026,
		month: 12,
	};
	let groups = book.session.budget_month(december, TODAY.to_owned());
	let mut groups = groups.unwrap().groups.into_iter();
	let envelope = groups.find(|group| !group.is_income).unwrap().envelopes[0]
		.id
		.clone();
	let someone = book.bill(BillDraft {
		category_id: Some(envelope.clone()),
		..book.draft("Piano lessons", -9_000)
	});
	let between = book.bill(BillDraft {
		category_id: Some(envelope.clone()),
		payee_id: Some(book.transfer_payee(&savings)),
		..book.draft("Set some aside", -4_000)
	});
	let bills = book.session.bills(TODAY.to_owned()).unwrap();
	let upcoming = book.session.upcoming(40, TODAY.to_owned()).unwrap();
	let forecast = book
		.session
		.forecast(TODAY.to_owned(), Vec::new(), CancelToken::new());
	let forecast = block_on(forecast).unwrap();
	for (id, uses) in [(someone, true), (between, false)] {
		let bill = bills.iter().find(|bill| bill.id == id).unwrap();
		assert_eq!(bill.category_id.as_ref(), Some(&envelope));
		assert_eq!(bill.uses_envelope, uses);
		let due = upcoming.iter().find(|due| due.bill_id == id).unwrap();
		assert_eq!(due.category_name.is_some(), uses);
		let flows = &forecast.known_flows;
		let flow = flows
			.iter()
			.find(|flow| flow.bill_id.as_ref() == Some(&id))
			.unwrap();
		assert_eq!(flow.category_name.is_some(), uses);
	}
}

// BL-9 rules 7 and 8.
#[test]
fn what_happens_saves_a_scheduled_transaction_the_other_way() {
	let book = Book::new();
	let someone = {
		let mut payees = book.session.payees().unwrap().into_iter();
		payees
			.find(|payee| payee.transfer_account_id.is_none())
			.unwrap()
	};
	let parties = BillParties {
		happens: BillHappens::PaySomeone,
		from: Some(BillParty::Account {
			account_id: book.checking.clone(),
		}),
		to: Some(BillParty::Payee {
			payee_id: someone.id.clone(),
		}),
		splits_interest: false,
	};
	let draft = BillDraft {
		account_id: None,
		filed_as: Some(BillFiling::Scheduled),
		parties: Some(parties.clone()),
		..book.draft("Roof", 50_000)
	};
	let roof = book.bill(draft.clone());
	let saved = || {
		let mut bills = book.session.bills(TODAY.to_owned()).unwrap().into_iter();
		let bill = bills.find(|bill| bill.id == roof).unwrap();
		(bill.account_id, bill.payee_id, bill.scheduled_amount)
	};
	let sides = |amount| {
		(
			Some(book.checking.clone()),
			Some(someone.id.clone()),
			Some(amount),
		)
	};
	assert_eq!(saved(), sides(-50_000));
	book.act(Command::EditBill {
		bill_id: roof.clone(),
		bill: BillDraft {
			parties: Some(switch_bill(parties, BillHappens::GetPaid)),
			..draft
		},
	});
	assert_eq!(saved(), sides(50_000));
}

/// CEL-1 rule 2: marking the bill that pays a loan Paid counts as paying it off.
#[test]
fn paying_the_last_bill_of_a_loan_pays_it_off() {
	let book = Book::new();
	let loan = book.account("Car loan", NewAccountKind::Loan, 15_000);
	let made = book.act(Command::SaveBillWithEnvelope {
		envelope: EnvelopeChange::CreateKind {
			kind: CategoryKind::DebtPrincipal,
			name: "Loan Principal".to_owned(),
			unhide_group: false,
		},
		bill_id: None,
		bill: BillDraft {
			payee_id: Some(book.transfer_payee(&loan)),
			..book.draft("Car loan", -15_000)
		},
	});
	let bill = created(&made, EntityKind::Schedule);
	let card = book.card(&bill, TODAY);
	let change = book.act(Command::PayBill {
		payment: paying(&card, -15_000),
	});
	assert_eq!(change.paid_off, [loan]);
}
