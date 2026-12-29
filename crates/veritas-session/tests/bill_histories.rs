//! docs/finance/loans.md LN-14: months of random part payments, skips, edits,
//! deletes, imports and undos on every kind of bill. No date is paid twice,
//! none is lost, and every cent is filed.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "integration tests fail by panicking"
)]

#[path = "support/book.rs"]
#[allow(dead_code, reason = "each test file uses its own part of the harness")]
mod book;
mod support;

use std::collections::{BTreeMap, BTreeSet};

use book::{Book, Lent, add_loan, bill, cents, exact, line, monthly, weekly};
use veritas_domain::{
	AccountId, AccountLabel, AccountMeta, BudgetData, CategoryId, CivilDate, CoreError, LiveRows,
	LoanPart, Money, PayeeId, ScheduleId, SplitRole, TransactionId,
};
use veritas_forecast::{Forecaster, Unforecast};
use veritas_providers::RowAction;
use veritas_rules::Rest::{StillDue, ThatsAll};
use veritas_rules::{Bill, Ledger, LinkedRows, PaidLine, PayRequest, RuleBook};
use veritas_session::bill_offers::TowardBill;
use veritas_session::import::Choice;
use veritas_session::{bills, transactions};

const BILLS: [(&str, i64); 6] = [
	("rent", -150_000),
	("cleaner", -8_000),
	("pay", 240_000),
	("phone", -14_000),
	("home", -204_000),
	("second", -204_000),
];
const OWED: i64 = 30_000_000;

struct Rng(u64);

impl Rng {
	fn below(&mut self, n: u64) -> u64 {
		self.0 = self
			.0
			.wrapping_mul(6_364_136_223_846_793_005)
			.wrapping_add(1_442_695_040_888_963_407);
		(self.0 >> 33) % n
	}

	fn index(&mut self, n: usize) -> usize {
		usize::try_from(self.below(u64::try_from(n).unwrap())).unwrap()
	}

	fn share(&mut self, of: i64) -> i64 {
		(of * i64::try_from(self.below(9) + 1).unwrap() / 10).max(1)
	}
}

fn later(date: CivilDate, days: u64) -> CivilDate {
	CivilDate::from(date.naive() + chrono::Days::new(days))
}

fn earlier(date: CivilDate, days: u64) -> CivilDate {
	CivilDate::from(date.naive() - chrono::Days::new(days))
}

fn household() -> Book {
	let mut book = Book::with("2027-01-01", |data| {
		add_loan(
			data,
			"home",
			OWED,
			Lent {
				rate_bps: Some(450),
				meta: AccountMeta {
					label: Some(AccountLabel::Mortgage.code().to_owned()),
					..AccountMeta::default()
				},
			},
		);
	});
	let rent = bill(exact(-150_000), monthly("2027-01-01"));
	book.add("rent", &rent);
	book.add(
		"cleaner",
		&Bill {
			posts_transaction: true,
			..bill(exact(-8_000), weekly("2027-01-05"))
		},
	);
	book.add("pay", &bill(exact(240_000), monthly("2027-01-15")));
	book.add_lines(
		"phone",
		&Bill {
			posts_transaction: true,
			..bill(exact(-14_000), monthly("2027-01-10"))
		},
		&[line(Some(6_000), "dues"), line(None, "bills")],
	);
	for (id, start) in [("home", "2027-01-01"), ("second", "2027-01-20")] {
		book.add(
			id,
			&Bill {
				payee: Some(PayeeId::new("to-home")),
				category: Some(CategoryId::new("principal")),
				posts_transaction: true,
				..bill(exact(-204_000), monthly(start))
			},
		);
	}
	book
}

/// What each bill's dates look like through today.
#[derive(Clone, Debug, Default, PartialEq)]
struct Dates {
	waiting: BTreeMap<CivilDate, i64>,
	settled: BTreeSet<CivilDate>,
	has_money: BTreeSet<CivilDate>,
}

fn dates(book: &Book, id: &str) -> Dates {
	let schedule = ScheduleId::new(id);
	let linked = LinkedRows::new(book.data());
	let ledger = Ledger::new(book.data(), &linked, &schedule);
	Dates {
		waiting: book
			.due(id, &book.today.to_string())
			.iter()
			.filter(|due| due.date <= book.today)
			.map(|due| (due.date, due.left.unwrap().high.minor()))
			.collect(),
		settled: ledger
			.shares()
			.iter()
			.map(|share| share.date)
			.filter(|date| ledger.settled(*date))
			.collect(),
		has_money: ledger.shares().iter().map(|share| share.date).collect(),
	}
}

fn everything(book: &Book) -> BTreeMap<&'static str, Dates> {
	BILLS.iter().map(|(id, _)| (*id, dates(book, id))).collect()
}

/// Every cent of every payment is on a date, in an envelope, and on the loan.
fn check_money(book: &Book) {
	let data = book.data();
	let linked = LinkedRows::new(data);
	for (id, _) in BILLS {
		let schedule = ScheduleId::new(id);
		let ledger = Ledger::new(data, &linked, &schedule);
		let mut by_row: BTreeMap<&TransactionId, i64> = BTreeMap::new();
		for share in ledger.shares() {
			assert!(share.amount > Money::ZERO);
			*by_row.entry(&share.row.id).or_default() += share.amount.minor();
		}
		for payment in data.bill_payments.values().filter(|p| p.bill == schedule) {
			let row = &data.transactions[&payment.transaction];
			if row.tombstone {
				continue;
			}
			assert_eq!(
				by_row.get(&row.id),
				Some(&row.amount.minor().abs()),
				"{id}: {row:?}"
			);
		}
	}
	let mut owed = OWED;
	for row in data.transactions.values().filter(|row| !row.tombstone) {
		match row.split {
			SplitRole::Parent => {
				let lines = transactions::children(data, &row.id);
				let sum: i64 = lines.iter().map(|line| line.amount.minor()).sum();
				assert_eq!(sum, row.amount.minor(), "{row:?}");
				assert!(row.category.is_none());
			}
			SplitRole::None | SplitRole::Child { .. } => {
				if row.account.as_str() == "checking" {
					assert!(row.category.is_some(), "no envelope: {row:?}");
				}
			}
		}
		if row.account.as_str() == "home" && !row.starting_balance {
			owed -= row.amount.minor();
			let other = &data.transactions[row.transfer.as_ref().unwrap()];
			assert_eq!(other.amount.minor(), -row.amount.minor());
			assert_eq!(other.category, Some(CategoryId::new("principal")));
		}
	}
	let principal: i64 = data
		.transactions
		.values()
		.filter(|row| !row.tombstone && row.category == Some(CategoryId::new("principal")))
		.map(|row| -row.amount.minor())
		.sum();
	assert_eq!(owed, OWED - principal);
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Did {
	Refused,
	/// Dates may stop waiting without being paid.
	LetGo,
	/// Paid dates may wait again, and a waiting one may ask for more.
	TookBack,
	/// A payment's date was corrected, which changes nothing it paid.
	Redated,
	/// Money went toward dates, or nothing about them changed.
	Paid,
}

fn mark_paid(book: &mut Book, rng: &mut Rng, id: &str, usual: i64) -> Did {
	let today = book.today.to_string();
	let due = book.due(id, &today);
	let Some(first) = due.iter().find(|due| due.date <= book.today).cloned() else {
		return Did::Refused;
	};
	let left = first.left.unwrap().high.minor();
	let amount = match rng.below(6) {
		0 | 1 => left,
		2 => left * 2,
		3 => usual.abs(),
		_ => rng.share(left),
	};
	let rest = if rng.below(4) == 0 {
		ThatsAll
	} else {
		StillDue
	};
	let request = PayRequest {
		occurrence: first.date,
		showed: first.left,
		amount: cents(amount * usual.signum()),
		date: earlier(book.today, rng.below(4)),
		rest,
		lines: None,
		sides: veritas_rules::Sides::new(),
	};
	let preview = bills::preview_pay(
		book.data(),
		&veritas_rules::LinkedRows::new(book.data()),
		&ScheduleId::new(id),
		&request,
		book.today,
	);
	let promised = preview.as_ref().ok().map(|preview| preview.payment.clone());
	let request = match preview {
		Ok(preview) if preview.lines.iter().any(|line| line.category.is_none()) => PayRequest {
			lines: Some(filled(&preview.lines)),
			..request
		},
		_ => request,
	};
	let mut expected = dates(book, id).waiting;
	match book.send(id, &request) {
		Ok(_) => {
			let promised = promised.expect("paid what the preview refused");
			for (date, share) in &promised.dates {
				let left = expected.remove(date).unwrap() - share.minor().abs();
				if left > 0 && rest == StillDue {
					expected.insert(*date, left);
				}
			}
			assert_eq!(
				dates(book, id).waiting,
				expected,
				"{id}: {request:?} promised {promised:?}"
			);
			assert!(
				matches!(book.send(id, &request), Err(CoreError::Invalid(_))),
				"{id}: the same press paid twice: {request:?}"
			);
			if rest == ThatsAll {
				Did::LetGo
			} else {
				Did::Paid
			}
		}
		Err(CoreError::Invalid(_)) => Did::Refused,
		Err(other) => panic!("{id}: {other}"),
	}
}

/// The person picks an envelope for each line that has none.
fn filled(lines: &[PaidLine]) -> Vec<PaidLine> {
	lines
		.iter()
		.map(|line| {
			let envelope = match line.part {
				Some(LoanPart::Interest) => "interest",
				Some(_) => "escrow",
				None => "principal",
			};
			PaidLine {
				category: line
					.category
					.clone()
					.or_else(|| Some(CategoryId::new(envelope))),
				..line.clone()
			}
		})
		.collect()
}

/// Ordered by what they pay, since ids are random and seeds aren't.
fn live_payments(book: &Book) -> Vec<TransactionId> {
	let mut payments: Vec<_> = book
		.data()
		.bill_payments
		.values()
		.filter(|payment| !book.row(&payment.transaction).tombstone)
		.collect();
	payments.sort_by_key(|payment| {
		let row = book.row(&payment.transaction);
		(payment.date, &payment.bill, row.date, row.amount)
	});
	payments
		.iter()
		.map(|payment| payment.transaction.clone())
		.collect()
}

fn import(book: &mut Book, rng: &mut Rng, usual: i64) -> Did {
	let date = earlier(book.today, rng.below(3)).to_string();
	let amount = rng.share(usual.abs()) * usual.signum();
	let mut file = book.bank_file(&[(&date, amount, "ACH 0042")]);
	let offers = book.offers(&file);
	let Some(offer) = offers.first() else {
		return Did::Refused;
	};
	let rest = if rng.below(3) == 0 {
		ThatsAll
	} else {
		StillDue
	};
	file.choices = vec![Choice {
		row: offer.row,
		action: RowAction::Add,
		existing: None,
		toward: Some(TowardBill {
			bill: offer.bill.clone(),
			date: offer.date,
			rest,
			sides: veritas_rules::Sides::new(),
		}),
	}];
	match book.bus.perform(&file) {
		Ok(_) if rest == ThatsAll => Did::LetGo,
		Ok(_) => Did::Paid,
		Err(CoreError::Invalid(_)) => Did::Refused,
		Err(other) => panic!("{other}"),
	}
}

fn step(book: &mut Book, rng: &mut Rng) -> Did {
	let (id, usual) = BILLS[rng.index(BILLS.len())];
	match rng.below(16) {
		0..=3 => mark_paid(book, rng, id, usual),
		4 => match book.skip(id) {
			Ok(()) => Did::LetGo,
			Err(CoreError::Invalid(_)) => Did::Refused,
			Err(other) => panic!("{other}"),
		},
		5 => {
			let waiting: Vec<CivilDate> = dates(book, id).waiting.keys().copied().collect();
			let Some(date) = waiting.first().copied() else {
				return Did::Refused;
			};
			let amount = (rng.below(5) != 0).then(|| rng.share(usual.abs() * 2));
			match book.give(id, &date.to_string(), amount) {
				Ok(()) => Did::TookBack,
				Err(CoreError::Invalid(_)) => Did::Refused,
				Err(other) => panic!("{other}"),
			}
		}
		6 | 7 => {
			let paid = live_payments(book);
			if paid.is_empty() {
				return Did::Refused;
			}
			let row = paid[rng.index(paid.len())].clone();
			book.delete(&row);
			Did::TookBack
		}
		8 => {
			let whole: Vec<TransactionId> = live_payments(book)
				.into_iter()
				.filter(|id| book.row(id).split == SplitRole::None)
				.filter(|id| book.row(id).transfer.is_none())
				.collect();
			if whole.is_empty() {
				return Did::Refused;
			}
			let row = whole[rng.index(whole.len())].clone();
			let amount = book.row(&row).amount.minor();
			book.set_amount(&row, rng.share(amount.abs()) * amount.signum());
			Did::TookBack
		}
		9 | 10 => import(book, rng, usual),
		11 => {
			let paid = live_payments(book);
			if paid.is_empty() {
				return Did::Refused;
			}
			let row = paid[rng.index(paid.len())].clone();
			let date = earlier(book.today, rng.below(12));
			book.act(|data, _, clock| {
				let mut draft = transactions::draft_of(data, &row)?;
				draft.date = date;
				transactions::edit(data, &row, &draft, None, clock)
			})
			.unwrap();
			Did::Redated
		}
		_ => {
			let today = later(book.today, rng.below(9)).to_string();
			book.run(&today);
			Did::Paid
		}
	}
}

/// What one step may change about a bill's dates.
fn check_dates(id: &str, did: Did, before: &Dates, after: &Dates, today: CivilDate) {
	let lost: Vec<_> = before
		.waiting
		.keys()
		.filter(|date| !after.waiting.contains_key(date) && !after.settled.contains(date))
		.collect();
	assert!(
		lost.len() <= usize::from(did == Did::LetGo),
		"{id} lost {lost:?} after {did:?} on {today}"
	);
	let again: Vec<_> = before
		.settled
		.intersection(&waiting(after))
		.copied()
		.collect();
	assert!(
		again.is_empty() || did == Did::TookBack,
		"{id} asks again for {again:?} after {did:?} on {today}"
	);
	if did == Did::Redated {
		assert_eq!(
			before, after,
			"{id}: a corrected date moved money on {today}"
		);
	}
	for (date, left) in &after.waiting {
		assert!(*left > 0, "{id} waits for nothing on {date}");
		if did != Did::TookBack
			&& let Some(was) = before.waiting.get(date)
		{
			assert!(left <= was, "{id} asks for more on {date} after {did:?}");
		}
	}
}

/// forecasting.md FC-2: the forecast's dates are the Bills page's.
fn check_forecast(book: &Book) {
	let through = later(book.today, 40);
	let forecast = Forecaster::new(book.data())
		.unwrap()
		.scheduled_flows(book.today, through)
		.unwrap();
	let mut agreed = 0;
	for (id, _) in BILLS {
		let is_listed = |left: &Unforecast| left.schedule == Some(ScheduleId::new(id));
		if forecast.unforecast.iter().any(is_listed) {
			continue;
		}
		agreed += 1;
		let expected: BTreeSet<CivilDate> = book
			.due(id, &through.to_string())
			.iter()
			.map(|due| due.date)
			.filter(|date| *date <= through)
			.collect();
		let found: BTreeSet<CivilDate> = forecast
			.flows
			.iter()
			.filter(|flow| flow.schedule == Some(ScheduleId::new(id)))
			.map(|flow| flow.date)
			.collect();
		assert_eq!(found, expected, "{id} on {}", book.today);
	}
	assert!(agreed >= 4, "only a loan's first payment can't be forecast");
}

fn waiting(dates: &Dates) -> BTreeSet<CivilDate> {
	dates.waiting.keys().copied().collect()
}

/// Undoing an added row leaves its tombstone, as Actual's undo does.
fn live(data: &BudgetData) -> BudgetData {
	let mut data = data.clone();
	data.transactions.retain(|_, row| !row.tombstone);
	data.loan_payment_parts.retain(|_, part| !part.tombstone);
	data.payees.retain(|_, payee| !payee.tombstone);
	data
}

#[test]
fn no_date_is_paid_twice_or_lost_and_undo_puts_everything_back() {
	let (mut paid, mut deleted, mut let_go) = (0, 0, 0);
	for seed in 0..60 {
		let mut rng = Rng(seed * 7_919 + 293);
		let mut book = household();
		for _ in 0..40 {
			let before = everything(&book);
			let data = book.data().clone();
			let today = book.today;
			let rows = data.transactions.len();
			let did = step(&mut book, &mut rng);
			if did == Did::Refused {
				assert!(
					*book.data() == data,
					"seed {seed}: a refusal wrote something"
				);
				continue;
			}
			check_money(&book);
			check_forecast(&book);
			let after = everything(&book);
			for (id, _) in BILLS {
				check_dates(id, did, &before[id], &after[id], book.today);
			}
			match did {
				Did::LetGo => let_go += 1,
				Did::TookBack => deleted += 1,
				_ => paid += usize::from(book.data().transactions.len() > rows),
			}
			if rng.below(4) == 0 && *book.data() != data {
				book.undo();
				assert!(
					live(book.data()) == live(&data),
					"seed {seed}: undo after {did:?}"
				);
				book.today = today;
			}
		}
	}
	assert!(
		paid > 250 && deleted > 150 && let_go > 100,
		"{paid} {deleted} {let_go}"
	);
}

/// `mark_paid` checks every date against what the preview promised.
#[test]
fn catching_up_in_random_parts_lowers_each_date_by_what_it_was_promised() {
	let mut caught_up = 0;
	for seed in 0..150 {
		let mut rng = Rng(seed);
		let mut book = household();
		book.today = later(book.today, 60);
		for (id, usual) in BILLS {
			for _ in 0..6 {
				let did = mark_paid(&mut book, &mut rng, id, usual);
				caught_up += usize::from(did == Did::Paid);
				check_money(&book);
			}
		}
	}
	assert!(caught_up > 1_500, "{caught_up}");
}

type Question<'a> = &'a dyn Fn(&LinkedRows) -> String;

/// Everything a page or a command asks about a bill. `ask` picks the rows each
/// question reads.
fn answers(
	data: &BudgetData,
	id: &str,
	today: CivilDate,
	ask: impl Fn(Question) -> String,
) -> Vec<String> {
	let id = &ScheduleId::new(id);
	let book = RuleBook::new(data);
	let next = data.schedules[id].next_date.unwrap_or(today);
	let request = PayRequest::in_full(next, cents(-10_000), today);
	let questions: [Question; 10] = [
		&|rows| {
			format!(
				"{:?}",
				veritas_rules::due_dates(data, rows, id, later(today, 40), today)
			)
		},
		&|rows| {
			format!(
				"{:?}",
				veritas_rules::waits_for(&book, data, rows, id, today)
			)
		},
		&|rows| {
			format!(
				"{:?}",
				veritas_rules::opening_amount(data, rows, id, next, today)
			)
		},
		&|rows| format!("{:?}", veritas_rules::last_paid(data, rows, id)),
		&|rows| format!("{:?}", veritas_rules::bill_status(data, rows, id, 7, today)),
		&|rows| format!("{:?}", veritas_rules::paying_lines(data, rows, id, today)),
		&|rows| format!("{:?}", veritas_rules::skip(data, rows, id)),
		&|rows| format!("{:?}", veritas_rules::restart(data, rows, id, today)),
		&|rows| {
			format!(
				"{:?}",
				veritas_session::filing::filing(data, rows, id, today)
			)
		},
		&|rows| format!("{:?}", bills::preview_pay(data, rows, id, &request, today)),
	];
	questions.map(ask).to_vec()
}

#[test]
fn rows_read_once_answer_like_rows_read_again_for_every_question() {
	let (mut skips, mut none_to_skip) = (0, 0);
	for seed in 0..12 {
		let mut rng = Rng(seed * 15_485_863 + 452);
		let mut book = household();
		for _ in 0..25 {
			step(&mut book, &mut rng);
			let (data, today) = (book.data(), book.today);
			let live = LiveRows::new(data);
			let (once, among) = (LinkedRows::new(data), LinkedRows::among(&live));
			for (id, _) in BILLS {
				let again = answers(data, id, today, |question| question(&LinkedRows::new(data)));
				for shared in [&once, &among] {
					assert_eq!(
						answers(data, id, today, |question| question(shared)),
						again,
						"seed {seed}: {id}"
					);
				}
				let id = ScheduleId::new(id);
				let moves = !veritas_rules::skip(data, &once, &id)
					.unwrap()
					.writes
					.is_empty();
				let can = veritas_rules::can_skip(data, &id).unwrap();
				assert_eq!(can, moves && !data.schedules[&id].completed);
				*(if can { &mut skips } else { &mut none_to_skip }) += 1;
			}
			for account in ["checking", "home"].map(AccountId::new) {
				for date in [earlier(today, 20), today] {
					let scanned = veritas_session::loans::balance_on(data, &account, date).unwrap();
					for shared in [&once, &among] {
						assert_eq!(shared.balance_on(&account, date).unwrap(), scanned);
					}
				}
			}
		}
	}
	assert!(skips > 1_000, "{skips} {none_to_skip}");
}

#[test]
fn the_daily_run_pays_each_date_once_in_full() {
	for seed in 0..60 {
		let mut rng = Rng(seed * 104_729 + 17);
		let mut book = household();
		for _ in 0..25 {
			step(&mut book, &mut rng);
		}
		let today = book.today.to_string();
		book.run(&today);
		let settled = book.data().clone();
		book.run(&today);
		assert!(*book.data() == settled, "seed {seed}: a second run posted");
		for id in ["cleaner", "phone"] {
			let next = book.data().schedules[&ScheduleId::new(id)]
				.next_date
				.unwrap();
			let now = dates(&book, id);
			assert!(
				next > book.today || (next == book.today && now.has_money.contains(&next)),
				"seed {seed}: {id} stopped at {next}"
			);
			assert!(
				now.waiting
					.keys()
					.all(|date| *date < next || now.has_money.contains(date)),
				"seed {seed}: {id} left a date it should have posted"
			);
		}
	}
}
